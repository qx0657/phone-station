import Foundation

@main
enum ReconnectPolicyTest {
    static func main() {
        checkDelays()
        checkBackoff()
        checkOnlineResets()
        checkHold()
        checkInFlight()
        checkIdleDoesNotSkipTheWait()
        checkCancelledFinishDoesNotBackoff()
        checkPendingDelay()
        checkAwakeBurst()
        checkHeldAwakeDoesNotReset()
        checkWirelessEndpoint()
        print("reconnect policy ok")
    }

    private static func checkDelays() {
        precondition(ReconnectDecision.retryDelay(failures: 1) == 5)
        precondition(ReconnectDecision.retryDelay(failures: 2) == 15)
        precondition(ReconnectDecision.retryDelay(failures: 3) == 30)
        precondition(ReconnectDecision.retryDelay(failures: 4) == 60)
        precondition(ReconnectDecision.retryDelay(failures: 8) == 60)
    }

    private static func checkBackoff() {
        var decision = ReconnectDecision()
        var now = Date(timeIntervalSince1970: 0)
        for delay in [TimeInterval(5), 15, 30, 60, 60] {
            precondition(decision.consider(.reconnectable, now: now))
            decision.finish(success: false, cancelled: false, now: now)
            precondition(!decision.consider(.reconnectable, now: now.addingTimeInterval(delay - 0.1)))
            now = now.addingTimeInterval(delay)
        }
        precondition(decision.consider(.reconnectable, now: now))
    }

    private static func checkOnlineResets() {
        var decision = ReconnectDecision()
        let now = Date(timeIntervalSince1970: 0)
        precondition(decision.consider(.reconnectable, now: now))
        decision.finish(success: false, cancelled: false, now: now)
        precondition(!decision.consider(.online, now: now.addingTimeInterval(1)))
        precondition(decision.consider(.reconnectable, now: now.addingTimeInterval(1)))
    }

    private static func checkHold() {
        var decision = ReconnectDecision()
        let now = Date(timeIntervalSince1970: 0)
        decision.hold()
        precondition(!decision.consider(.reconnectable, now: now))
        precondition(decision.beginManual())
        precondition(!decision.holdOffline)
        decision.finish(success: false, cancelled: false, now: now)
        decision.hold()
        precondition(!decision.consider(.reconnectable, now: now.addingTimeInterval(5)))
        decision.release()
        precondition(decision.consider(.reconnectable, now: now.addingTimeInterval(5)))
    }

    private static func checkInFlight() {
        var decision = ReconnectDecision()
        let now = Date(timeIntervalSince1970: 0)
        precondition(decision.consider(.reconnectable, now: now))
        precondition(!decision.consider(.reconnectable, now: now.addingTimeInterval(10_000)))
        precondition(!decision.beginManual())
        precondition(!decision.holdOffline)
        decision.finish(success: true, cancelled: false, now: now)
        precondition(!decision.isInFlight)
    }

    private static func checkIdleDoesNotSkipTheWait() {
        var decision = ReconnectDecision()
        let now = Date(timeIntervalSince1970: 0)
        precondition(decision.consider(.reconnectable, now: now))
        decision.finish(success: false, cancelled: false, now: now)
        precondition(!decision.consider(.idle, now: now.addingTimeInterval(100)))
        precondition(decision.consider(.reconnectable, now: now.addingTimeInterval(5)))
    }

    private static func checkCancelledFinishDoesNotBackoff() {
        var decision = ReconnectDecision()
        let now = Date(timeIntervalSince1970: 0)
        precondition(decision.consider(.reconnectable, now: now))
        decision.hold()
        decision.finish(success: true, cancelled: true, now: now)
        precondition(!decision.isInFlight)
        precondition(!decision.consider(.reconnectable, now: now))
        decision.release()
        precondition(decision.consider(.reconnectable, now: now))
    }

    private static func checkPendingDelay() {
        var decision = ReconnectDecision()
        let now = Date(timeIntervalSince1970: 0)
        precondition(decision.pendingDelay(now: now) == nil)
        precondition(decision.consider(.reconnectable, now: now))
        precondition(decision.pendingDelay(now: now) == nil)
        decision.finish(success: false, cancelled: false, now: now)
        let wait = decision.pendingDelay(now: now)
        precondition(wait != nil && abs(wait! - 5) < 0.001)
        decision.hold()
        precondition(decision.pendingDelay(now: now) == nil)
    }

    private static func checkAwakeBurst() {
        var decision = ReconnectDecision()
        var now = Date(timeIntervalSince1970: 0)
        for _ in 0..<4 {
            precondition(decision.consider(.reconnectable, now: now))
            decision.finish(success: false, cancelled: false, now: now)
            now = now.addingTimeInterval(decision.pendingDelay(now: now) ?? 0)
        }
        precondition(decision.wait(afterFailureAt: now) == 60)
        decision.noteAwake(now: now)
        precondition(decision.consider(.reconnectable, now: now))
        decision.finish(success: false, cancelled: false, now: now)
        precondition(abs((decision.pendingDelay(now: now) ?? 0) - 5) < 0.001)
        let later = now.addingTimeInterval(60)
        precondition(decision.consider(.reconnectable, now: later))
        decision.finish(success: false, cancelled: false, now: later)
        precondition(decision.wait(afterFailureAt: later) == 15)
    }

    private static func checkHeldAwakeDoesNotReset() {
        var decision = ReconnectDecision()
        let now = Date(timeIntervalSince1970: 0)
        precondition(decision.consider(.reconnectable, now: now))
        decision.finish(success: false, cancelled: false, now: now)
        decision.hold()
        decision.noteAwake(now: now.addingTimeInterval(1))
        decision.release()
        precondition(!decision.consider(.reconnectable, now: now.addingTimeInterval(1)))
        precondition(decision.consider(.reconnectable, now: now.addingTimeInterval(5)))
    }

    private static func checkWirelessEndpoint() {
        precondition(WirelessEndpoint.parse("192.168.0.100:43495") == "192.168.0.100:43495")
        precondition(WirelessEndpoint.parse("172.19.0.1:5555") == nil)
        precondition(WirelessEndpoint.parse("adb-ARMR023216000024-FinwQC._adb-tls-connect._tcp") == nil)
        precondition(WirelessEndpoint.parse("192.168.0.100:43495 (2)") == nil)
        precondition(WirelessEndpoint.parse("usb-serial") == nil)
        precondition(WirelessEndpoint.parse("192.168.0.100:0") == nil)
        precondition(WirelessEndpoint.parse("192.168.000.100:1") == nil)
        let defaults = UserDefaults(suiteName: "ReconnectPolicyTest.endpoint")!
        defaults.removePersistentDomain(forName: "ReconnectPolicyTest.endpoint")
        WirelessEndpoint.remember("192.168.0.100:43495", defaults: defaults)
        WirelessEndpoint.remember("not-an-address", defaults: defaults)
        precondition(WirelessEndpoint.remembered(defaults: defaults) == "192.168.0.100:43495")
        WirelessEndpoint.remember("192.168.0.100:38217", defaults: defaults)
        precondition(WirelessEndpoint.remembered(defaults: defaults) == "192.168.0.100:38217")
    }
}
