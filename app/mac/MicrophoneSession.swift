import AppKit
import CoreAudio
import OSLog

@MainActor
final class MicrophoneSession: ObservableObject {
    enum Status: Equatable {
        case install, updateDriver, checking, waiting, connecting, receiving
        case issue(MicrophoneIssue)
    }

    @Published private(set) var status: Status = .install
    @Published private(set) var mode: MicrophoneCaptureMode
    @Published private(set) var phoneForSettings: String?
    private let defaults: UserDefaults
    private let audio: MicrophoneAudioBridge
    private let inspectPhone: @Sendable ([String]) throws -> MicrophonePhone.Probe
    private let preparePhone: @Sendable (MicrophonePhone.Target) throws -> String
    private let checkReachable: @Sendable (MicrophonePhone.Address) -> Bool
    private let clearCache: () -> Void
    private let captureFactory: (MicrophonePhone.Target, String, AudioObjectID, MicrophoneCaptureMode, @escaping @Sendable (MicrophoneCapture.Event) -> Void) -> MicrophoneCaptureHandle
    private let modeSwitchDelayNs: UInt64
    private let quietBusyDelayNs: UInt64
    private let idleRetrySeconds: UInt64
    private let routeWatchIntervalNs: UInt64
    private let logger = Logger(subsystem: "com.qx0657.phonestation", category: "microphone")
    private var routes: Result<[String], MicrophoneIssue> = .failure(.wireless)
    private var pinnedPhone: String?
    private var target: MicrophonePhone.Target?
    private var generation: UInt64 = 0
    private var work: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var routeWatch: Task<Void, Never>?
    private var capture: MicrophoneCaptureHandle?
    private var retrySeconds: UInt64 = 1
    private var observers: [NSObjectProtocol] = []
    private var started = false
    private var visible = false
    private var sleeping = false
    private var inactiveUser = false
    private var quietBusyRemaining = 0
    private var lastStopAt: Date?

    init(
        defaults: UserDefaults = .standard,
        audio: MicrophoneAudioBridge? = nil,
        inspectPhone: @escaping @Sendable ([String]) throws -> MicrophonePhone.Probe = { try MicrophonePhone.inspect($0) },
        preparePhone: @escaping @Sendable (MicrophonePhone.Target) throws -> String = { try MicrophonePhone.prepare($0) },
        checkReachable: @escaping @Sendable (MicrophonePhone.Address) -> Bool = { MicrophonePhone.reachable($0) },
        clearCache: @escaping () -> Void = { MicrophonePhone.clearAdvertisementCache() },
        captureFactory: @escaping (MicrophonePhone.Target, String, AudioObjectID, MicrophoneCaptureMode, @escaping @Sendable (MicrophoneCapture.Event) -> Void) -> MicrophoneCaptureHandle = { target, recorder, device, mode, report in
            MicrophoneCapture(target: target, recorder: recorder, device: device, mode: mode, report: report)
        },
        modeSwitchDelayNs: UInt64 = 150_000_000,
        quietBusyDelayNs: UInt64 = 350_000_000,
        idleRetrySeconds: UInt64 = 5,
        routeWatchIntervalNs: UInt64 = 2_000_000_000
    ) {
        self.defaults = defaults
        self.audio = audio ?? MicrophoneAudio()
        self.inspectPhone = inspectPhone
        self.preparePhone = preparePhone
        self.checkReachable = checkReachable
        self.clearCache = clearCache
        self.captureFactory = captureFactory
        self.modeSwitchDelayNs = modeSwitchDelayNs
        self.quietBusyDelayNs = quietBusyDelayNs
        self.idleRetrySeconds = idleRetrySeconds
        self.routeWatchIntervalNs = routeWatchIntervalNs
        mode = MicrophoneCaptureMode.remembered(defaults)
    }

    func setMode(_ next: MicrophoneCaptureMode) {
        guard next != mode else { return }
        mode = next
        defaults.set(next.rawValue, forKey: MicrophoneCaptureMode.defaultsKey)
        logger.notice("Microphone capture mode set to \(next.rawValue, privacy: .public)")
        guard started else { return }
        let held = capture != nil
        cancelWork()
        guard held, reading else { check(); return }
        // Android 76 releases leases immediately on pipe close / explicit release;
        // quietBusy absorbs up to ~1.5 s for older Android 75 builds.
        quietBusyRemaining = 4
        show(.connecting)
        let delay = modeSwitchDelayNs
        retry = Task { [weak self] in
            if delay > 0 {
                do { try await Task.sleep(nanoseconds: delay) } catch { return }
            }
            guard let self else { return }
            self.retry = nil
            self.check()
        }
    }

    var reading: Bool {
        if case .ready(_, true) = audio.state { return true }
        return false
    }

    var driverReady: Bool {
        if case .ready = audio.state { return true }
        return false
    }

    var subtitle: String {
        switch status {
        case .install: return "首次使用需要安装音频组件"
        case .updateDriver: return "请更新麦克风音频组件"
        case .checking: return "正在检查手机麦克风…"
        case .waiting: return "等待 Mac 应用使用"
        case .connecting: return "正在连接手机麦克风…"
        case .receiving: return "麦克风正在使用"
        case .issue(.wireless) where reading: return "无线连接不可用，麦克风已静音"
        case let .issue(issue): return issue.rawValue
        }
    }

    func start() {
        guard !started else { return }
        started = true
        audio.onChange = { [weak self] state in
            guard let self else { return }
            let wasHolding = self.capture != nil
            self.cancelWork()
            if wasHolding { self.lastStopAt = Date() }
            if !self.reading { self.pinnedPhone = nil }
            switch state {
            case .missing: self.show(.install)
            case .incompatible: self.show(.updateDriver)
            case let .ready(_, demanded):
                if demanded, let last = self.lastStopAt, Date().timeIntervalSince(last) < 1.5 {
                    self.quietBusyRemaining = 4
                }
                if demanded || self.visible {
                    self.show(demanded ? .connecting : .checking)
                } else {
                    self.show(self.idleFallbackStatus)
                }
            }
            self.check()
        }
        let events = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(events.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { self?.workspaceChanged(note.name) }
            })
        }
        audio.start()
    }

    func stop(synchronous: Bool = false) {
        started = false
        cancelWork(synchronous: synchronous)
        audio.stop()
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
    }

    func notePhones(_ phones: [PhoneRoster.Seat], preferred: String?) {
        let next = MicrophonePhone.candidates(phones, preferred: preferred)
        guard routes != next else { return }
        routes = next
        clearCache()
        if let target, case let .success(aliases) = next, aliases.contains(target.serial), capture != nil { return }
        phoneForSettings = nil
        retrySeconds = 1
        cancelWork()
        check()
    }

    /// Called when adb connectivity recovers or phone pause lifts so we do not sit on backoff.
    func noteLinkRecovered() {
        guard started, !sleeping, !inactiveUser, capture == nil, driverReady else { return }
        clearCache()
        retrySeconds = 1
        if work == nil && (reading || visible) {
            retry?.cancel()
            retry = nil
            check()
        }
    }

    func retryNow() {
        guard started, !sleeping, !inactiveUser else { return }
        clearCache()
        retrySeconds = 1
        cancelWork()
        audio.refresh()
        if driverReady {
            show(reading ? .connecting : .checking)
            check()
        }
    }

    func notePanel(_ open: Bool) {
        visible = open
        if open {
            audio.refresh()
            check()
        } else if !reading {
            cancelWork()
            if driverReady { show(idleFallbackStatus) }
        }
    }

    func openInstaller() {
        guard let package = Bundle.main.resourceURL?.appendingPathComponent("phone-station/PhoneStationMicrophone.pkg"),
              FileManager.default.fileExists(atPath: package.path), NSWorkspace.shared.open(package) else {
            show(.issue(.missingAssets))
            return
        }
    }

    func openSoundInput() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input") {
            NSWorkspace.shared.open(url)
        }
    }

    private var idleFallbackStatus: Status {
        switch routes {
        case let .failure(issue): return .issue(issue)
        case .success: return .waiting
        }
    }

    private func workspaceChanged(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.willSleepNotification: sleeping = true
        case NSWorkspace.didWakeNotification: sleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: inactiveUser = true
        case NSWorkspace.sessionDidBecomeActiveNotification: inactiveUser = false
        default: return
        }
        if sleeping || inactiveUser {
            logger.notice("Microphone paused due to workspace event \(name.rawValue, privacy: .public)")
            cancelWork()
            if reading { show(.issue(.wireless)) }
        } else {
            clearCache()
            retrySeconds = 1
            audio.refresh()
            check()
        }
    }

    private func check() {
        guard started, !sleeping, !inactiveUser, capture == nil, work == nil,
              case let .ready(device, demanded) = audio.state else { return }
        if !demanded { quietBusyRemaining = 0 }
        switch routes {
        case let .failure(issue): show(.issue(issue))
        case let .success(aliases):
            guard demanded || visible else {
                show(.waiting)
                return
            }
            let epoch = generation
            let inspect = inspectPhone
            work = Task { [weak self] in
                let probe = await Task.detached(priority: .userInitiated) {
                    Result { try inspect(aliases) }
                }.value
                guard let self, !Task.isCancelled, self.generation == epoch else { return }
                switch probe {
                case let .success(probe):
                    self.phoneForSettings = probe.target.serial
                    if demanded {
                        if let pinned = self.pinnedPhone, pinned != probe.target.phoneID {
                            self.complete(.issue(.otherPhone), retry: true)
                            return
                        }
                        self.pinnedPhone = probe.target.phoneID
                    }
                    if let issue = probe.issue {
                        if issue == .inUse && self.quietBusyRemaining > 0 {
                            self.quietBusyRemaining -= 1
                            self.complete(.connecting, retryDelayNs: self.quietBusyDelayNs)
                            return
                        }
                        self.quietBusyRemaining = 0
                        let recoverableIdle = self.visible && Self.isRecoverableIdleIssue(issue)
                        self.complete(.issue(issue), retry: demanded || recoverableIdle)
                    } else if demanded {
                        await self.connect(probe.target, device: device, epoch: epoch)
                    } else {
                        self.complete(.waiting)
                    }
                case let .failure(error):
                    let issue = error as? MicrophoneIssue ?? .unavailable
                    let recoverableIdle = self.visible && Self.isRecoverableIdleIssue(issue)
                    self.complete(.issue(issue), retry: demanded || recoverableIdle)
                }
            }
        }
    }

    private static func isRecoverableIdleIssue(_ issue: MicrophoneIssue) -> Bool {
        switch issue {
        case .disabled, .paused, .muted, .inUse, .unavailable: return true
        default: return false
        }
    }

    private func connect(_ target: MicrophonePhone.Target, device: AudioObjectID, epoch: UInt64) async {
        show(.connecting)
        let prepare = preparePhone
        let reachable = checkReachable
        let prepared = await Task.detached(priority: .userInitiated) {
            Result {
                let recorder = try prepare(target)
                guard reachable(target.address) else { throw MicrophoneIssue.wireless }
                return recorder
            }
        }.value
        guard !Task.isCancelled, generation == epoch, reading else { return }
        work = nil
        switch prepared {
        case let .success(recorder):
            self.target = target
            let capture = captureFactory(target, recorder, device, mode) { [weak self] event in
                Task { @MainActor in self?.captureEvent(event, epoch: epoch) }
            }
            self.capture = capture
            capture.start()
            watchRoute(target.address, epoch: epoch)
        case let .failure(error):
            logger.notice("Microphone prepare failed: \(String(describing: error), privacy: .public)")
            complete(.issue(error as? MicrophoneIssue ?? .unavailable), retry: true)
        }
    }

    private func captureEvent(_ event: MicrophoneCapture.Event, epoch: UInt64) {
        guard generation == epoch else { return }
        switch event {
        case .receiving:
            quietBusyRemaining = 0
            retrySeconds = 1
            logger.notice("Microphone capture receiving audio")
            show(.receiving)
        case .stopped:
            cancelWork()
            show(.issue(.unavailable))
            scheduleRetry()
        }
    }

    private func watchRoute(_ address: MicrophonePhone.Address, epoch: UInt64) {
        let interval = routeWatchIntervalNs
        let reachableCheck = checkReachable
        routeWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: interval) } catch { return }
                let reachable = await Task.detached(priority: .utility) { reachableCheck(address) }.value
                guard !Task.isCancelled, let self, self.generation == epoch else { return }
                if !reachable {
                    self.logger.notice("Microphone route lost for \(address.ip, privacy: .public):\(address.port, privacy: .public)")
                    self.cancelWork()
                    self.show(.issue(.wireless))
                    self.scheduleRetry()
                    return
                }
            }
        }
    }

    private func complete(_ result: Status, retry: Bool = false, retryDelayNs: UInt64? = nil) {
        work = nil
        show(result)
        if let retryDelayNs {
            scheduleRetry(afterNs: retryDelayNs)
        } else if retry {
            scheduleRetry()
        }
    }

    private func scheduleRetry(afterNs: UInt64? = nil) {
        retry?.cancel()
        let nanoseconds: UInt64
        if let afterNs {
            nanoseconds = afterNs
        } else {
            let seconds = reading ? retrySeconds : idleRetrySeconds
            if reading { retrySeconds = min(8, retrySeconds * 2) }
            nanoseconds = seconds * 1_000_000_000
        }
        retry = Task { [weak self] in
            if nanoseconds > 0 {
                do { try await Task.sleep(nanoseconds: nanoseconds) } catch { return }
            }
            self?.retry = nil
            self?.check()
        }
    }

    private func cancelWork(synchronous: Bool = false) {
        quietBusyRemaining = 0
        generation &+= 1
        work?.cancel(); work = nil
        retry?.cancel(); retry = nil
        routeWatch?.cancel(); routeWatch = nil
        if let active = capture {
            lastStopAt = Date()
            capture = nil
            active.stop(synchronous: synchronous)
        }
        target = nil
    }

    private func show(_ next: Status) {
        if status != next { status = next }
    }
}
