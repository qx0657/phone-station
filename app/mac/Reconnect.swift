import Foundation

/// 菜单栏在没有在线设备时要不要再跑 `connect.sh`。
/// 第一次马上找。没找到之后隔 5 秒、15 秒、30 秒，再往后每 60 秒。
/// 远程或局域网刚恢复时，清掉这次退避，一分钟内改为每 5 秒。
/// 已经在找时不会再开一次。`holdOffline` 为真时不自动找，手动连接会清掉。
struct ReconnectDecision {
    enum Reading {
        case online
        case reconnectable
        case idle
    }

    private(set) var holdOffline = false
    private(set) var isInFlight = false
    var delayScale: Double = 1
    private var failures = 0
    private var nextAttempt = Date.distantPast
    private var burstUntil = Date.distantPast

    static func retryDelay(failures: Int) -> TimeInterval {
        switch failures {
        case ...1: return 5
        case 2: return 15
        case 3: return 30
        default: return 60
        }
    }

    /// 手机工位的远程或局域网刚恢复、本地 adb 还没有时调用。用户要求保持断开时不动。
    mutating func noteAwake(now: Date) {
        guard !holdOffline else { return }
        failures = 0
        nextAttempt = now
        burstUntil = now.addingTimeInterval(60 * delayScale)
    }

    func wait(afterFailureAt now: Date) -> TimeInterval {
        let base = now < burstUntil ? 5 : Self.retryDelay(failures: failures)
        return base * delayScale
    }

    mutating func hold() {
        holdOffline = true
    }

    mutating func release() {
        holdOffline = false
    }

    /// 该自动开一次时返回 true，并把这一次标成进行中。
    mutating func consider(_ reading: Reading, now: Date) -> Bool {
        if reading == .online {
            failures = 0
            nextAttempt = .distantPast
            burstUntil = .distantPast
            return false
        }
        guard reading == .reconnectable, !holdOffline, !isInFlight, now >= nextAttempt else {
            return false
        }
        isInFlight = true
        return true
    }

    /// 还在退避时，距离下一次允许再找的秒数。没有等待返回 nil。
    func pendingDelay(now: Date) -> TimeInterval? {
        guard !holdOffline, !isInFlight else { return nil }
        let wait = nextAttempt.timeIntervalSince(now)
        guard wait > 0 else { return nil }
        return wait
    }

    /// 清掉暂停。已经在连接时返回 false，调用方沿用那一次。
    mutating func beginManual() -> Bool {
        holdOffline = false
        if isInFlight { return false }
        isInFlight = true
        return true
    }

    mutating func finish(success: Bool, cancelled: Bool, now: Date) {
        isInFlight = false
        if cancelled { return }
        if success {
            failures = 0
            nextAttempt = .distantPast
            burstUntil = .distantPast
        } else {
            failures += 1
            nextAttempt = now.addingTimeInterval(wait(afterFailureAt: now))
        }
    }
}

/// 上次连上的无线地址。只认 IPv4 和端口，不认 mDNS 实例名，也不认手机页上的 VPN 地址。
enum WirelessEndpoint {
    static let defaultsKey = "phonestation.lastWirelessEndpoint"

    static func parse(_ serial: String) -> String? {
        guard let colon = serial.lastIndex(of: ":"), colon > serial.startIndex else { return nil }
        let host = String(serial[..<colon])
        let portText = String(serial[serial.index(after: colon)...])
        guard let port = Int(portText), (1...65535).contains(port), portText == String(port) else { return nil }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, host != "172.19.0.1" else { return nil }
        guard parts.allSatisfy({ part in
            guard let value = Int(part), (0...255).contains(value) else { return false }
            return String(value) == String(part)
        }) else { return nil }
        return "\(host):\(port)"
    }

    static func remembered(defaults: UserDefaults = .standard) -> String? {
        guard let stored = defaults.string(forKey: defaultsKey) else { return nil }
        return parse(stored)
    }

    static func remember(_ serial: String, defaults: UserDefaults = .standard) {
        guard let endpoint = parse(serial), remembered(defaults: defaults) != endpoint else { return }
        defaults.set(endpoint, forKey: defaultsKey)
    }
}
