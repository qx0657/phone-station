import CoreAudio
import Foundation

@MainActor
private final class FakeAudioBridge: MicrophoneAudioBridge {
    var state: MicrophoneAudio.State = .missing
    var onChange: (MicrophoneAudio.State) -> Void = { _ in }
    var started = false
    var stopped = false

    func start() {
        started = true
        onChange(state)
    }

    func stop() {
        stopped = true
    }

    func refresh() {}

    func emit(_ next: MicrophoneAudio.State) {
        state = next
        onChange(next)
    }
}

@MainActor
private final class FakeNetworkMonitor: MicrophoneNetworkMonitor {
    var onChange: () -> Void = {}
    var started = false
    var stopped = false

    func start() { started = true }
    func stop() { stopped = true }
    func emitChange() { onChange() }
}

private final class FakeCapture: MicrophoneCaptureHandle, @unchecked Sendable {
    let lock = NSLock()
    let mode: MicrophoneCaptureMode
    let report: @Sendable (MicrophoneCapture.Event) -> Void
    var started = false
    var stopped = false
    var stoppedSynchronously = false

    init(mode: MicrophoneCaptureMode, report: @escaping @Sendable (MicrophoneCapture.Event) -> Void) {
        self.mode = mode
        self.report = report
    }

    func start() {
        lock.lock()
        started = true
        lock.unlock()
    }

    func stop(synchronous: Bool) {
        lock.lock()
        stopped = true
        if synchronous { stoppedSynchronously = true }
        lock.unlock()
    }

    func emit(_ event: MicrophoneCapture.Event) {
        report(event)
    }
}

private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); defer { lock.unlock() }; _value = newValue }
    }
}

@MainActor
private func expectUntil(timeoutMs: Int = 1500, _ message: String = "", _ condition: () -> Bool) async {
    let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
    while Date() < deadline {
        if condition() { return }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    precondition(condition(), message)
}

@main enum MicrophoneSessionTest {
    @MainActor static func main() async {
        let suite = "PhoneStation.MicrophoneSessionTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let audio = FakeAudioBridge()
        let network = FakeNetworkMonitor()
        let phoneA = MicrophonePhone.Target(
            adb: URL(fileURLWithPath: "/usr/bin/true"),
            serial: "192.168.1.10:37001",
            phoneID: "PHONE_A",
            address: MicrophonePhone.Address("192.168.1.10", "37001")!,
            advertised: true
        )
        let phoneB = MicrophonePhone.Target(
            adb: URL(fileURLWithPath: "/usr/bin/true"),
            serial: "192.168.1.11:37002",
            phoneID: "PHONE_B",
            address: MicrophonePhone.Address("192.168.1.11", "37002")!,
            advertised: true
        )

        let seatA = PhoneRoster.Seat(serial: "USB_A", identity: "PHONE_A", transport: "USB 连接", aliases: ["USB_A", phoneA.serial])
        let seatB = PhoneRoster.Seat(serial: "USB_B", identity: "PHONE_B", transport: "USB 连接", aliases: ["USB_B", phoneB.serial])

        let probeResults = Box<[Result<MicrophonePhone.Probe, Error>]>([])
        let inspectCalls = Box<Int>(0)
        let reachableFlag = Box<Bool>(true)
        let captures = Box<[FakeCapture]>([])
        let cacheClears = Box<Int>(0)
        let prewarmCalls = Box<[[String]]>([])

        let session = MicrophoneSession(
            defaults: defaults,
            audio: audio,
            networkMonitor: network,
            inspectPhone: { aliases in
                inspectCalls.value += 1
                var queue = probeResults.value
                if !queue.isEmpty {
                    let next = queue.removeFirst()
                    probeResults.value = queue
                    return try next.get()
                }
                if aliases.contains(phoneB.serial) {
                    return MicrophonePhone.Probe(target: phoneB, issue: nil)
                }
                return MicrophonePhone.Probe(target: phoneA, issue: nil)
            },
            preparePhone: { _ in "/data/local/tmp/phone-station-microphone/recorder" },
            checkReachable: { _ in reachableFlag.value },
            clearCache: { cacheClears.value += 1 },
            prewarmPhone: { aliases in
                var list = prewarmCalls.value
                list.append(aliases)
                prewarmCalls.value = list
            },
            fastStartTarget: { _ in nil },
            captureFactory: { _, _, _, mode, report in
                let handle = FakeCapture(mode: mode, report: report)
                var list = captures.value
                list.append(handle)
                captures.value = list
                return handle
            },
            modeSwitchDelayNs: 20_000_000,
            quietBusyDelayNs: 20_000_000,
            idleRetrySeconds: 1,
            routeWatchIntervalNs: 40_000_000,
            prewarmDebounceNs: 20_000_000
        )

        // 1. Driver missing -> incompatible -> ready while panel closed never stalls at .checking
        //    and prewarms mDNS cache without spawning adb probes.
        session.start()
        precondition(network.started)
        precondition(session.status == .install && !session.driverReady)
        audio.emit(.incompatible)
        precondition(session.status == .updateDriver && !session.driverReady)

        session.notePhones([seatA], preferred: nil)
        precondition(prewarmCalls.value.isEmpty, "must not prewarm before audio driver is ready")
        audio.emit(.ready(42, reading: false))
        precondition(session.driverReady && session.status == .waiting, "idle hidden panel should show waiting, not checking")
        precondition(inspectCalls.value == 0, "hidden idle panel must not spawn adb probes")
        await expectUntil("ready driver prewarms mDNS for connected IP phone") { prewarmCalls.value == [[phoneA.serial]] }
        precondition(inspectCalls.value == 0, "prewarm must not spawn adb probes")

        // Network change while idle clears mDNS cache and re-prewarms.
        let clearsBeforeNet = cacheClears.value
        let prewarmsBeforeNet = prewarmCalls.value.count
        network.emitChange()
        precondition(cacheClears.value > clearsBeforeNet, "network change clears mDNS cache")
        await expectUntil("network change re-prewarms mDNS") { prewarmCalls.value.count > prewarmsBeforeNet }
        precondition(inspectCalls.value == 0, "network change prewarm must not spawn adb probes")

        // Link recovery while idle clears mDNS cache and re-prewarms.
        let prewarmsBeforeRecover = prewarmCalls.value.count
        session.noteLinkRecovered()
        await expectUntil("idle link recovery re-prewarms mDNS") { prewarmCalls.value.count > prewarmsBeforeRecover }

        // 2. Opening panel inspects and recovers from paused on idle retry
        probeResults.value = [
            .success(MicrophonePhone.Probe(target: phoneA, issue: .paused)),
            .success(MicrophonePhone.Probe(target: phoneA, issue: nil)),
        ]
        session.notePanel(true)
        await expectUntil("panel open surfaces paused issue") { session.status == .issue(.paused) }
        await expectUntil(timeoutMs: 2500, "open panel retries recoverable paused issue") { session.status == .waiting }

        // Closing panel stops idle probes
        session.notePanel(false)
        let countAfterClose = inspectCalls.value
        try? await Task.sleep(nanoseconds: 120_000_000)
        precondition(inspectCalls.value == countAfterClose)

        // 3. Mac app starts reading -> connects -> receives audio
        audio.emit(.ready(42, reading: true))
        await expectUntil("capture starts") { captures.value.count == 1 && captures.value[0].started }
        captures.value[0].emit(.receiving)
        await expectUntil("session enters receiving") { session.status == .receiving }

        // 4. Switching capture mode stops old stream, absorbs transient busy (Android 75 compat), and starts reduced mode
        probeResults.value = [
            .success(MicrophonePhone.Probe(target: phoneA, issue: .inUse)),
            .success(MicrophonePhone.Probe(target: phoneA, issue: nil)),
        ]
        session.setMode(.reduced)
        precondition(captures.value[0].stopped, "mode switch stops active capture")
        precondition(session.status == .connecting, "mode switch transitions to connecting")
        await expectUntil("reduced capture starts") { captures.value.count == 2 && captures.value[1].started }
        precondition(captures.value[1].mode == .reduced, "restarted capture uses reduced mode")
        captures.value[1].emit(.receiving)
        await expectUntil("reduced capture receiving") { session.status == .receiving }

        // 5. Switching to another phone while an app holds the mic blocks with .otherPhone
        session.notePhones([seatA, seatB], preferred: seatB.serial)
        await expectUntil("switching phone while reading reports otherPhone") { session.status == .issue(.otherPhone) }
        // Releasing the mic clears the pin and allows using phone B next
        audio.emit(.ready(42, reading: false))
        precondition(session.status == .waiting)
        audio.emit(.ready(42, reading: true))
        await expectUntil("capture switches to phone B after release") { captures.value.count == 3 && captures.value[2].started }
        captures.value[2].emit(.receiving)
        await expectUntil("phone B receiving") { session.status == .receiving }
        precondition(captures.value[1].stopped, "phone A capture stays stopped after the switch")
        captures.value[1].emit(.receiving)
        try? await Task.sleep(nanoseconds: 80_000_000)
        precondition(session.status == .receiving && captures.value[1].stopped,
                     "a stopped capture cannot change the new phone")

        // 6. Route watch detects loss and noteLinkRecovered accelerates recovery
        reachableFlag.value = false
        await expectUntil("route loss stops capture") { session.status == .issue(.wireless) && captures.value[2].stopped }
        reachableFlag.value = true
        let clearsBefore = cacheClears.value
        session.noteLinkRecovered()
        precondition(cacheClears.value > clearsBefore, "recovery flushes mDNS cache")
        await expectUntil("capture recovers after link recovery") { captures.value.count == 4 && captures.value[3].started }
        captures.value[3].emit(.receiving)
        await expectUntil("recovered capture receiving") { session.status == .receiving }

        // 7. Synchronous shutdown stops capture synchronously and stops network monitor
        session.stop(synchronous: true)
        precondition(captures.value[3].stoppedSynchronously && audio.stopped && network.stopped)

        // 8. Single-shot fast-start bypasses inspect & prepare when mDNS cache is warm,
        //    falls back to prepare on needPrepare, and surfaces denial/busy/otherPhone cleanly.
        let fastAudio = FakeAudioBridge()
        let fastNetwork = FakeNetworkMonitor()
        let fastInspects = Box<Int>(0)
        let fastPrepares = Box<Int>(0)
        let fastCaptures = Box<[(handle: FakeCapture, pinned: String?)]>([])
        let fallbackCaptures = Box<[FakeCapture]>([])
        let fastTarget = MicrophonePhone.FastTarget(
            adb: URL(fileURLWithPath: "/usr/bin/true"),
            serial: phoneA.serial,
            address: phoneA.address,
            agentDirectory: "/data/local/tmp/phone-station-microphone/digest",
            agentDigest: "digest"
        )
        let fastSession = MicrophoneSession(
            defaults: defaults,
            audio: fastAudio,
            networkMonitor: fastNetwork,
            inspectPhone: { _ in
                fastInspects.value += 1
                return MicrophonePhone.Probe(target: phoneA, issue: nil)
            },
            preparePhone: { _ in
                fastPrepares.value += 1
                return "/data/local/tmp/phone-station-microphone/digest/mic-agent.dex"
            },
            checkReachable: { _ in true },
            clearCache: {},
            prewarmPhone: { _ in },
            fastStartTarget: { aliases in aliases.contains(phoneA.serial) ? fastTarget : nil },
            captureFactory: { _, _, _, mode, report in
                let handle = FakeCapture(mode: mode, report: report)
                var list = fallbackCaptures.value
                list.append(handle)
                fallbackCaptures.value = list
                return handle
            },
            fastCaptureFactory: { _, pinned, _, mode, report in
                let handle = FakeCapture(mode: mode, report: report)
                var list = fastCaptures.value
                list.append((handle, pinned))
                fastCaptures.value = list
                return handle
            },
            modeSwitchDelayNs: 20_000_000,
            quietBusyDelayNs: 20_000_000,
            idleRetrySeconds: 1,
            routeWatchIntervalNs: 40_000_000,
            prewarmDebounceNs: 20_000_000
        )
        fastSession.start()
        fastSession.notePhones([seatA], preferred: nil)
        fastAudio.emit(.ready(42, reading: true))
        await expectUntil("fast capture starts directly without inspect/prepare") {
            fastCaptures.value.count == 1 && fastCaptures.value[0].handle.started
        }
        precondition(fastInspects.value == 0 && fastPrepares.value == 0, "fast-start must skip inspect and prepare")
        precondition(fastCaptures.value[0].pinned == nil)
        fastCaptures.value[0].handle.emit(.identified("PHONE_A"))
        fastCaptures.value[0].handle.emit(.receiving)
        await expectUntil("fast capture enters receiving") { fastSession.status == .receiving }

        // Mode switch uses fast-start with pinned phone and absorbs transient busy.
        fastSession.setMode(.included)
        await expectUntil("fast mode switch launches second capture with pin") {
            fastCaptures.value.count == 2 && fastCaptures.value[1].handle.started
        }
        precondition(fastCaptures.value[1].pinned == "PHONE_A", "pinned phone must be passed to fast-start")
        fastCaptures.value[1].handle.emit(.failed(.inUse))
        await expectUntil("transient busy triggers quiet retry") {
            fastCaptures.value.count == 3 && fastCaptures.value[2].handle.started
        }
        precondition(fastSession.status == .connecting)
        fastCaptures.value[2].handle.emit(.receiving)
        await expectUntil("fast capture recovers after transient busy") { fastSession.status == .receiving }

        // needPrepare falls back directly to prepare + standard capture without running inspect.
        fastAudio.emit(.ready(42, reading: false))
        fastAudio.emit(.ready(42, reading: true))
        await expectUntil("fourth fast capture starts") {
            fastCaptures.value.count == 4 && fastCaptures.value[3].handle.started
        }
        fastCaptures.value[3].handle.emit(.identified("PHONE_A"))
        fastCaptures.value[3].handle.emit(.needsPrepare("PHONE_A"))
        await expectUntil("needPrepare runs prepare and launches fallback capture") {
            fastPrepares.value == 1 && fallbackCaptures.value.count == 1 && fallbackCaptures.value[0].started
        }
        precondition(fastInspects.value == 0, "known phoneID needPrepare skips redundant inspect")
        fallbackCaptures.value[0].emit(.receiving)
        await expectUntil("fallback capture enters receiving") { fastSession.status == .receiving }

        // Explicit denial surfaces exact issue.
        fastAudio.emit(.ready(42, reading: false))
        fastAudio.emit(.ready(42, reading: true))
        await expectUntil("fifth fast capture starts") {
            fastCaptures.value.count == 5 && fastCaptures.value[4].handle.started
        }
        fastCaptures.value[4].handle.emit(.failed(.disabled))
        await expectUntil("fast denial surfaces disabled issue") { fastSession.status == .issue(.disabled) }

        fastSession.stop(synchronous: true)

        // 9. Real MicrophoneCapture process draining stderr on fast exit (both stderr-first and stdout-first EOF)
        let scriptDir = FileManager.default.temporaryDirectory.appendingPathComponent("mic-cap-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scriptDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scriptDir) }
        for (name, body, expected) in [
            ("stderr-first.sh", "#!/bin/sh\necho 'PS_ID:PHONE_A' >&2\necho 'PS_ERR:needPrepare' >&2\nexec 2>&-\nsleep 0.05\nexit 42\n",
             [MicrophoneCapture.Event.identified("PHONE_A"), .needsPrepare("PHONE_A")]),
            ("stdout-first.sh", "#!/bin/sh\nexec 1>&-\necho 'PS_ERR:disabled' >&2\nexit 1\n",
             [MicrophoneCapture.Event.failed(.disabled)]),
        ] {
            let script = scriptDir.appendingPathComponent(name)
            try? body.write(to: script, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            let seen = Box<[MicrophoneCapture.Event]>([])
            let realFast = MicrophonePhone.FastTarget(
                adb: script,
                serial: phoneA.serial,
                address: phoneA.address,
                agentDirectory: "/data/local/tmp/phone-station-microphone/digest",
                agentDigest: "digest"
            )
            let capture = MicrophoneCapture(fastTarget: realFast, pinnedPhone: nil, device: AudioObjectID(kAudioObjectUnknown), mode: .included) { event in
                var list = seen.value
                list.append(event)
                seen.value = list
            }
            capture.start()
            await expectUntil("real capture reports expected terminal event for \(name)") {
                seen.value.last == expected.last
            }
            for item in expected {
                precondition(seen.value.contains(item), "missing \(item) in \(seen.value)")
            }
        }

        print("MicrophoneSessionTest passed")
    }
}
