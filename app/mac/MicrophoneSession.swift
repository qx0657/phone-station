import AppKit
import CoreAudio
import Network
import OSLog

@MainActor
protocol MicrophoneNetworkMonitor: AnyObject {
    var onChange: () -> Void { get set }
    func start()
    func stop()
}

@MainActor
final class SystemMicrophoneNetworkMonitor: MicrophoneNetworkMonitor {
    private struct Signature: Equatable {
        let status: NWPath.Status
        let interfaces: [String]
        let gateways: [String]

        init(_ path: NWPath) {
            status = path.status
            interfaces = path.availableInterfaces.map(\.name).sorted()
            gateways = path.gateways.map(\.debugDescription).sorted()
        }
    }

    var onChange: () -> Void = {}
    private let queue = DispatchQueue(label: "com.qx0657.phonestation.microphone.network", qos: .utility)
    private var monitor: NWPathMonitor?
    private var lastSignature: Signature?

    func start() {
        guard monitor == nil else { return }
        lastSignature = nil
        let pathMonitor = NWPathMonitor()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let signature = Signature(path)
            Task { @MainActor [weak self] in
                guard let self, self.monitor === pathMonitor else { return }
                if let previous = self.lastSignature {
                    guard previous != signature else { return }
                    self.lastSignature = signature
                    self.onChange()
                } else {
                    self.lastSignature = signature
                }
            }
        }
        monitor = pathMonitor
        pathMonitor.start(queue: queue)
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        lastSignature = nil
    }
}

@MainActor
final class MicrophoneSession: ObservableObject {
    enum Status: Equatable {
        case install, updateDriver, checking, waiting, connecting, receiving
        case issue(MicrophoneIssue)
    }

    private struct StartupTiming {
        let demandedAt: UInt64
        var fastStart: Bool = false
        var probeMs: Int = 0
        var mdnsMs: Int = 0
        var mdnsCached: Bool = false
        var prepareMs: Int = 0
        var launchAt: UInt64 = 0
    }

    @Published private(set) var status: Status = .install
    @Published private(set) var mode: MicrophoneCaptureMode
    @Published private(set) var phoneForSettings: String?
    private let defaults: UserDefaults
    private let audio: MicrophoneAudioBridge
    private let network: MicrophoneNetworkMonitor
    private let inspectPhone: @Sendable ([String]) throws -> MicrophonePhone.Probe
    private let preparePhone: @Sendable (MicrophonePhone.Target) throws -> String
    private let checkReachable: @Sendable (MicrophonePhone.Address) -> Bool
    private let clearCache: () -> Void
    private let prewarmPhone: @Sendable ([String]) -> Void
    private let fastStartTarget: @Sendable ([String]) -> MicrophonePhone.FastTarget?
    private let captureFactory: (MicrophonePhone.Target, String, AudioObjectID, MicrophoneCaptureMode, @escaping @Sendable (MicrophoneCapture.Event) -> Void) -> MicrophoneCaptureHandle
    private let fastCaptureFactory: (MicrophonePhone.FastTarget, String?, AudioObjectID, MicrophoneCaptureMode, @escaping @Sendable (MicrophoneCapture.Event) -> Void) -> MicrophoneCaptureHandle
    private let modeSwitchDelayNs: UInt64
    private let quietBusyDelayNs: UInt64
    private let idleRetrySeconds: UInt64
    private let routeWatchIntervalNs: UInt64
    private let prewarmDebounceNs: UInt64
    private let logger = Logger(subsystem: "com.qx0657.phonestation", category: "microphone")
    private var routes: Result<[String], MicrophoneIssue> = .failure(.wireless)
    private var pinnedPhone: String?
    private var target: MicrophonePhone.Target?
    private var activeFastTarget: MicrophonePhone.FastTarget?
    private var generation: UInt64 = 0
    private var work: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var routeWatch: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private var capture: MicrophoneCaptureHandle?
    private var retrySeconds: UInt64 = 1
    private var observers: [NSObjectProtocol] = []
    private var started = false
    private var visible = false
    private var sleeping = false
    private var inactiveUser = false
    private var lastDriverReady = false
    private var bypassFastStartOnce = false
    private var quietBusyRemaining = 0
    private var lastStopAt: Date?
    private var startupTiming: StartupTiming?

    init(
        defaults: UserDefaults = .standard,
        audio: MicrophoneAudioBridge? = nil,
        networkMonitor: MicrophoneNetworkMonitor? = nil,
        inspectPhone: @escaping @Sendable ([String]) throws -> MicrophonePhone.Probe = { try MicrophonePhone.inspect($0) },
        preparePhone: @escaping @Sendable (MicrophonePhone.Target) throws -> String = { try MicrophonePhone.prepare($0) },
        checkReachable: @escaping @Sendable (MicrophonePhone.Address) -> Bool = { MicrophonePhone.reachable($0) },
        clearCache: @escaping () -> Void = { MicrophonePhone.clearAdvertisementCache() },
        prewarmPhone: @escaping @Sendable ([String]) -> Void = { MicrophonePhone.prewarm($0) },
        fastStartTarget: @escaping @Sendable ([String]) -> MicrophonePhone.FastTarget? = { MicrophonePhone.fastTarget($0) },
        captureFactory: @escaping (MicrophonePhone.Target, String, AudioObjectID, MicrophoneCaptureMode, @escaping @Sendable (MicrophoneCapture.Event) -> Void) -> MicrophoneCaptureHandle = { target, recorder, device, mode, report in
            MicrophoneCapture(target: target, recorder: recorder, device: device, mode: mode, report: report)
        },
        fastCaptureFactory: @escaping (MicrophonePhone.FastTarget, String?, AudioObjectID, MicrophoneCaptureMode, @escaping @Sendable (MicrophoneCapture.Event) -> Void) -> MicrophoneCaptureHandle = { fast, pinned, device, mode, report in
            MicrophoneCapture(fastTarget: fast, pinnedPhone: pinned, device: device, mode: mode, report: report)
        },
        modeSwitchDelayNs: UInt64 = 150_000_000,
        quietBusyDelayNs: UInt64 = 350_000_000,
        idleRetrySeconds: UInt64 = 5,
        routeWatchIntervalNs: UInt64 = 2_000_000_000,
        prewarmDebounceNs: UInt64 = 250_000_000
    ) {
        self.defaults = defaults
        self.audio = audio ?? MicrophoneAudio()
        self.network = networkMonitor ?? SystemMicrophoneNetworkMonitor()
        self.inspectPhone = inspectPhone
        self.preparePhone = preparePhone
        self.checkReachable = checkReachable
        self.clearCache = clearCache
        self.prewarmPhone = prewarmPhone
        self.fastStartTarget = fastStartTarget
        self.captureFactory = captureFactory
        self.fastCaptureFactory = fastCaptureFactory
        self.modeSwitchDelayNs = modeSwitchDelayNs
        self.quietBusyDelayNs = quietBusyDelayNs
        self.idleRetrySeconds = idleRetrySeconds
        self.routeWatchIntervalNs = routeWatchIntervalNs
        self.prewarmDebounceNs = prewarmDebounceNs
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

    /// Page tests draw a ready driver without loading Core Audio. Production leaves this nil.
    private var forcedDriverReady: Bool?
    var driverReady: Bool {
        if let forcedDriverReady { return forcedDriverReady }
        if case .ready = audio.state { return true }
        return false
    }

    func testingPresent(status: Status, driverReady: Bool) {
        forcedDriverReady = driverReady
        self.status = status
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
            let wasDriverReady = self.lastDriverReady
            self.cancelWork()
            if wasHolding { self.lastStopAt = Date() }
            if !self.reading {
                self.pinnedPhone = nil
                self.startupTiming = nil
            }
            switch state {
            case .missing:
                self.lastDriverReady = false
                self.cancelPrewarm()
                self.show(.install)
            case .incompatible:
                self.lastDriverReady = false
                self.cancelPrewarm()
                self.show(.updateDriver)
            case let .ready(_, demanded):
                self.lastDriverReady = true
                if demanded {
                    self.startupTiming = StartupTiming(demandedAt: DispatchTime.now().uptimeNanoseconds)
                    if let last = self.lastStopAt, Date().timeIntervalSince(last) < 1.5 {
                        self.quietBusyRemaining = 4
                    }
                }
                if demanded || self.visible {
                    self.show(demanded ? .connecting : .checking)
                } else {
                    self.show(self.idleFallbackStatus)
                }
                if !wasDriverReady && !demanded && !self.visible {
                    self.schedulePrewarm()
                }
            }
            self.check()
        }
        network.onChange = { [weak self] in
            self?.noteNetworkChanged()
        }
        network.start()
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
        lastDriverReady = false
        cancelPrewarm()
        cancelWork(synchronous: synchronous)
        network.stop()
        audio.stop()
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
    }

    func notePhones(_ phones: [PhoneRoster.Seat], preferred: String?) {
        let next = MicrophonePhone.candidates(phones, preferred: preferred)
        guard routes != next else { return }
        routes = next
        clearCache()
        cancelPrewarm()
        if let target, case let .success(aliases) = next, aliases.contains(target.serial), capture != nil {
            schedulePrewarm()
            return
        }
        phoneForSettings = nil
        retrySeconds = 1
        cancelWork()
        check()
        if work == nil && capture == nil {
            schedulePrewarm()
        }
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
        } else if work == nil {
            schedulePrewarm()
        }
    }

    private func noteNetworkChanged() {
        guard started, !sleeping, !inactiveUser else { return }
        logger.notice("Microphone network path changed; clearing mDNS cache")
        clearCache()
        if capture == nil && work == nil {
            schedulePrewarm(delayNs: prewarmDebounceNs)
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
            cancelPrewarm()
            cancelWork()
            if reading { show(.issue(.wireless)) }
        } else {
            clearCache()
            retrySeconds = 1
            audio.refresh()
            check()
            if work == nil && capture == nil {
                schedulePrewarm(delayNs: prewarmDebounceNs)
            }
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
            if demanded && startupTiming == nil {
                startupTiming = StartupTiming(demandedAt: DispatchTime.now().uptimeNanoseconds)
            }
            let allowFastStart = demanded && !bypassFastStartOnce
            bypassFastStartOnce = false
            let epoch = generation
            let fastLookup = fastStartTarget
            let inspect = inspectPhone
            work = Task { [weak self] in
                if allowFastStart {
                    let fast = await Task.detached(priority: .userInitiated) {
                        fastLookup(aliases)
                    }.value
                    guard let self, !Task.isCancelled, self.generation == epoch, self.reading else { return }
                    if let fast {
                        self.work = nil
                        self.phoneForSettings = fast.serial
                        self.activeFastTarget = fast
                        self.startupTiming?.fastStart = true
                        self.startupTiming?.mdnsCached = true
                        self.startupTiming?.launchAt = DispatchTime.now().uptimeNanoseconds
                        self.show(.connecting)
                        let capture = self.fastCaptureFactory(fast, self.pinnedPhone, device, self.mode) { [weak self] event in
                            Task { @MainActor in self?.captureEvent(event, epoch: epoch) }
                        }
                        self.capture = capture
                        capture.start()
                        self.watchRoute(fast.address, epoch: epoch)
                        return
                    }
                }
                let probe = await Task.detached(priority: .userInitiated) {
                    Result { try inspect(aliases) }
                }.value
                guard let self, !Task.isCancelled, self.generation == epoch else { return }
                switch probe {
                case let .success(probe):
                    self.phoneForSettings = probe.target.serial
                    if demanded {
                        self.startupTiming?.probeMs = probe.probeMs
                        self.startupTiming?.mdnsMs = probe.mdnsMs
                        self.startupTiming?.mdnsCached = probe.mdnsCached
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
        let prepareStart = DispatchTime.now().uptimeNanoseconds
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
            let now = DispatchTime.now().uptimeNanoseconds
            startupTiming?.prepareMs = Int((now - prepareStart) / 1_000_000)
            startupTiming?.launchAt = now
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
        case let .identified(phoneID):
            if let pinned = pinnedPhone, pinned != phoneID {
                cancelWork()
                show(.issue(.otherPhone))
                scheduleRetry()
                return
            }
            pinnedPhone = phoneID
            if let fast = activeFastTarget {
                target = fast.target(phoneID: phoneID)
            }
        case .receiving:
            quietBusyRemaining = 0
            retrySeconds = 1
            if let timing = startupTiming {
                let now = DispatchTime.now().uptimeNanoseconds
                let totalMs = Int((now - timing.demandedAt) / 1_000_000)
                let launchMs = timing.launchAt > 0 ? Int((now - timing.launchAt) / 1_000_000) : 0
                logger.notice("Microphone capture receiving audio (total=\(totalMs)ms fast=\(timing.fastStart) probe=\(timing.probeMs)ms mdns=\(timing.mdnsMs)ms cached=\(timing.mdnsCached) prepare=\(timing.prepareMs)ms launch=\(launchMs)ms)")
                startupTiming = nil
            } else {
                logger.notice("Microphone capture receiving audio")
            }
            show(.receiving)
        case let .needsPrepare(phoneID):
            let fast = activeFastTarget
            let preservedTiming = startupTiming
            cancelWork()
            startupTiming = preservedTiming
            startupTiming?.fastStart = false
            if let fast, let phoneID, case let .ready(device, true) = audio.state {
                let resolvedTarget = fast.target(phoneID: phoneID)
                let nextEpoch = generation
                work = Task { [weak self] in
                    await self?.connect(resolvedTarget, device: device, epoch: nextEpoch)
                }
            } else {
                bypassFastStartOnce = true
                check()
            }
        case let .failed(issue):
            if issue == .inUse && quietBusyRemaining > 0 {
                let remaining = quietBusyRemaining - 1
                cancelWork()
                quietBusyRemaining = remaining
                complete(.connecting, retryDelayNs: quietBusyDelayNs)
                return
            }
            cancelWork()
            show(.issue(issue))
            scheduleRetry()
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
                    self.clearCache()
                    self.cancelWork()
                    self.show(.issue(.wireless))
                    self.scheduleRetry()
                    return
                }
            }
        }
    }

    private func schedulePrewarm(delayNs: UInt64 = 0) {
        cancelPrewarm()
        guard started, !sleeping, !inactiveUser, driverReady,
              case let .success(aliases) = routes,
              aliases.contains(where: {
                  if case .address = MicrophonePhone.Transport($0) { return true }
                  return false
              }) else { return }
        let prewarm = prewarmPhone
        prewarmTask = Task { [weak self] in
            if delayNs > 0 {
                do { try await Task.sleep(nanoseconds: delayNs) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                prewarm(aliases)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.prewarmTask = nil
        }
    }

    private func cancelPrewarm() {
        prewarmTask?.cancel()
        prewarmTask = nil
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
        activeFastTarget = nil
    }

    private func show(_ next: Status) {
        if status != next { status = next }
    }
}
