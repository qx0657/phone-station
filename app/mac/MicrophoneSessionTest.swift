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

        let session = MicrophoneSession(
            defaults: defaults,
            audio: audio,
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
            routeWatchIntervalNs: 40_000_000
        )

        // 1. Driver missing -> incompatible -> ready while panel closed never stalls at .checking
        session.start()
        precondition(session.status == .install && !session.driverReady)
        audio.emit(.incompatible)
        precondition(session.status == .updateDriver && !session.driverReady)

        session.notePhones([seatA], preferred: nil)
        audio.emit(.ready(42, reading: false))
        precondition(session.driverReady && session.status == .waiting, "idle hidden panel should show waiting, not checking")
        precondition(inspectCalls.value == 0, "hidden idle panel must not spawn adb probes")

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

        // 7. Synchronous shutdown stops capture synchronously
        session.stop(synchronous: true)
        precondition(captures.value[3].stoppedSynchronously && audio.stopped)
        print("MicrophoneSessionTest passed")
    }
}
