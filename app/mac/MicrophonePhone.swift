import CryptoKit
import Foundation
import OSLog

enum MicrophoneIssue: String, Error, Equatable {
    case wireless = "等待本地无线 adb 连接"
    case selectPhone = "请在菜单栏右键选择手机"
    case otherPhone = "请关闭应用中的麦克风后再切换手机"
    case unsupported = "此机型或 Android 版本尚未验证麦克风共享"
    case updatePhone = "请更新手机工位 Android 应用"
    case disabled = "请在手机功能管理中允许电脑使用麦克风"
    case paused = "手机工位已暂停"
    case muted = "请在手机上允许系统使用麦克风"
    case inUse = "这台手机的麦克风正在共享"
    case unavailable = "未收到手机麦克风音频"
    case missingAssets = "Mac 应用缺少麦克风组件，请重新构建或安装"
}

/// What the phone sends while a Mac app is reading the virtual input.
/// `included` is the platform microphone, speaker bleed and all. `reduced`
/// selects Android's voice-communication capture so the device can run its
/// echo canceler. The choice is stored on this Mac and sent as a fixed token.
enum MicrophoneCaptureMode: String, CaseIterable {
    case included = "mic"
    case reduced = "voice"

    static let defaultsKey = "microphoneCaptureMode"

    var title: String {
        switch self {
        case .included: return "原样收音"
        case .reduced: return "抑制外放"
        }
    }

    var detail: String {
        switch self {
        case .included: return "保留麦克风听到的声音，包括手机外放。"
        case .reduced: return "启用通话回声消除，降低扬声器漏收。媒体声不一定完全消失。"
        }
    }

    static func remembered(_ defaults: UserDefaults) -> MicrophoneCaptureMode {
        guard let raw = defaults.string(forKey: defaultsKey), let mode = MicrophoneCaptureMode(rawValue: raw) else {
            return .included
        }
        return mode
    }

    /// The session is 32 lowercase hex digits. The mode token is only `mic` or `voice`.
    static func recorderArguments(session: String, mode: MicrophoneCaptureMode) -> String? {
        guard session.count == 32, session.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        return session + " " + mode.rawValue
    }
}

enum MicrophonePhone {
    static let authority = "content://dev.phonestation.adbkeep.microphone"
    private static let cache = "/data/local/tmp/phone-station-microphone"
    private static let logger = Logger(subsystem: "com.qx0657.phonestation", category: "microphone")

    struct Address: Equatable, Hashable {
        let ip: String
        let port: UInt16

        init?(_ ip: String, _ port: String) {
            let octets = ip.split(separator: ".", omittingEmptySubsequences: false)
            guard octets.count == 4, octets.allSatisfy({ UInt8($0) != nil }),
                  let first = UInt8(octets[0]), first > 0, first != 127, first < 224,
                  let number = UInt16(port), number > 0 else { return nil }
            self.ip = ip
            self.port = number
        }
    }

    enum Transport: Equatable {
        case address(Address)
        case mdns(String)

        init?(_ serial: String) {
            let values = serial.split(separator: ":", omittingEmptySubsequences: false)
            if values.count == 2, let address = Address(String(values[0]), String(values[1])) {
                self = .address(address)
                return
            }
            let suffix = "._adb-tls-connect._tcp"
            let name = serial.hasSuffix(".") ? String(serial.dropLast()) : serial
            guard name.hasSuffix(suffix), name.count > suffix.count, name.utf8.count < 256,
                  !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            self = .mdns(String(name.dropLast(suffix.count)))
        }
    }

    struct Target: Equatable {
        let adb: URL
        let serial: String
        let phoneID: String
        let address: Address
        let advertised: Bool

        var shell: [String] { ["-s", serial, "shell", "-e", "none", "-T"] }

        var verify: String {
            let portMatches = "test \"$tls_port\" = \(address.port)"
            let tls = advertised ? "(\(portMatches) || test -z \"$tls_port\")" : portMatches
            return "tls_port=$(getprop service.adb.tls.port); test \"$(getprop ro.serialno)\" = \(phoneID) && " +
                "test \"$(settings get global adb_wifi_enabled)\" = 1 && \(tls)"
        }
    }

    struct Probe {
        let target: Target
        let issue: MicrophoneIssue?
    }

    final class AdvertisementCache: @unchecked Sendable {
        private let lock = NSLock()
        private var verified: [Address: Date] = [:]
        private let ttl: TimeInterval

        init(ttl: TimeInterval = 60) {
            self.ttl = ttl
        }

        func contains(_ address: Address, now: Date = Date()) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard let expires = verified[address] else { return false }
            if expires <= now {
                verified.removeValue(forKey: address)
                return false
            }
            return true
        }

        func remember(_ address: Address, now: Date = Date()) {
            lock.lock()
            defer { lock.unlock() }
            verified[address] = now.addingTimeInterval(ttl)
        }

        func clear() {
            lock.lock()
            defer { lock.unlock() }
            verified.removeAll()
        }
    }

    private static let verifiedAds = AdvertisementCache(ttl: 60)

    static func clearAdvertisementCache() {
        verifiedAds.clear()
    }

    static func candidates(_ phones: [PhoneRoster.Seat], preferred: String?) -> Result<[String], MicrophoneIssue> {
        let chosen: PhoneRoster.Seat
        if let first = phones.first, phones.count == 1 {
            chosen = first
        } else if let preferred, let explicit = phones.first(where: { $0.serial == preferred || $0.aliases.contains(preferred) }) {
            chosen = explicit
        } else {
            return .failure(phones.isEmpty ? .wireless : .selectPhone)
        }
        let wireless = chosen.aliases.filter { Transport($0) != nil }
        return wireless.isEmpty ? .failure(.wireless) : .success(wireless)
    }

    static func isLocalRoute(_ description: String) -> Bool {
        let lines = description.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let interface = lines.first(where: { $0.hasPrefix("interface:") })?.split(whereSeparator: \.isWhitespace).last,
              interface.hasPrefix("en"), !interface.dropFirst(2).isEmpty, interface.dropFirst(2).allSatisfy(\.isNumber),
              let flags = lines.first(where: { $0.hasPrefix("flags:") }) else { return false }
        return !flags.contains("GATEWAY") && !flags.contains("REJECT") && !flags.contains("BLACKHOLE")
    }

    static func reachable(_ address: Address) -> Bool {
        let route = StationRunner.capture(URL(fileURLWithPath: "/sbin/route"), ["-n", "get", address.ip], timeout: 2)
        if !route.succeeded || !isLocalRoute(route.output) {
            logger.notice("Wireless route rejected for \(address.ip, privacy: .public):\(address.port, privacy: .public)")
            return false
        }
        return true
    }

    static func readProbe(_ output: String, port: UInt16, advertised: Bool = false) throws -> (String, MicrophoneIssue?) {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard lines.count >= 4 else { throw MicrophoneIssue.wireless }
        guard lines[0].replacingOccurrences(of: "_", with: "-") == "PGT-AN20", lines[1] == "35" else {
            throw MicrophoneIssue.unsupported
        }
        let phoneID = lines[2]
        guard !phoneID.isEmpty, phoneID != "unknown", phoneID.utf8.count <= 128,
              phoneID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) }),
              UInt16(lines[3]) == port || (advertised && lines[3].isEmpty) else { throw MicrophoneIssue.wireless }
        let status = lines.dropFirst(4).first
        switch status {
        case "Result: Bundle[{phone_station_microphone=ready}]": return (phoneID, nil)
        case "Result: Bundle[{phone_station_microphone=busy}]": return (phoneID, .inUse)
        case "Result: Bundle[{phone_station_microphone=disabled}]": return (phoneID, .disabled)
        case "Result: Bundle[{phone_station_microphone=paused}]": return (phoneID, .paused)
        case "Result: Bundle[{phone_station_microphone=muted}]": return (phoneID, .muted)
        case "Result: Bundle[{phone_station_microphone=wireless}]": return (phoneID, .wireless)
        case "Result: Bundle[{phone_station_microphone=unsupported}]": return (phoneID, .unsupported)
        default:
            let missing = lines.dropFirst(4).contains { $0.contains("Could not find provider") }
            return (phoneID, missing ? .updatePhone : .unavailable)
        }
    }

    static func inspect(_ aliases: [String]) throws -> Probe {
        guard let endpoint = AdbDeviceStream.Endpoint.configured(StationRunner.environment),
              ["127.0.0.1", "localhost", "::1"].contains(endpoint.host),
              let adb = StationRunner.executable("adb") else { throw MicrophoneIssue.wireless }
        var advertisements: [Advertisement]?
        func announced() -> [Advertisement] {
            if let advertisements { return advertisements }
            let values = discover()
            advertisements = values
            return values
        }
        var failure: MicrophoneIssue = .wireless
        for serial in aliases {
            guard let transport = Transport(serial) else { continue }
            let address: Address
            let namedAdvertisement: Bool
            switch transport {
            case let .address(ip):
                address = ip
                namedAdvertisement = false
            case let .mdns(name):
                guard let announcement = announced().first(where: { $0.name == name }) else { continue }
                address = announcement.address
                namedAdvertisement = true
            }
            guard reachable(address) else { continue }
            let probe = StationRunner.capture(adb, ["-s", serial, "shell", "-n", "-T",
                "getprop ro.product.model; getprop ro.build.version.sdk; getprop ro.serialno; getprop service.adb.tls.port; " +
                "content call --uri \(authority) --method status"], timeout: 3)
            if probe.timedOut {
                logger.notice("Microphone probe timed out for \(serial, privacy: .public)")
                continue
            }
            // Some Android builds (including PGT-AN20) leave the TLS port
            // property empty. Require the exact endpoint's TLS advertisement.
            let lines = probe.output.split(separator: "\n", omittingEmptySubsequences: false)
            let needsAdvertisement = lines.count >= 4 && lines[3].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let advertised: Bool
            if namedAdvertisement {
                advertised = true
            } else if needsAdvertisement {
                if verifiedAds.contains(address) {
                    advertised = true
                } else if verifyAdvertisement(address) || announced().contains(where: { $0.address == address }) {
                    verifiedAds.remember(address)
                    advertised = true
                } else {
                    logger.notice("mDNS TLS endpoint check missed \(address.ip, privacy: .public):\(address.port, privacy: .public)")
                    advertised = false
                }
            } else {
                advertised = false
            }
            do {
                let (phoneID, issue) = try readProbe(probe.output, port: address.port, advertised: advertised)
                return Probe(target: Target(adb: adb, serial: serial, phoneID: phoneID, address: address,
                                            advertised: advertised), issue: issue)
            } catch let issue as MicrophoneIssue {
                failure = issue
            }
        }
        throw failure
    }

    struct Advertisement: Equatable {
        let name: String
        let address: Address
    }

    static func parseDiscovery(_ output: String) -> [Advertisement] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 4, fields[0] == "use",
                  let address = Address(String(fields[2]), String(fields[3])) else { return nil }
            return Advertisement(name: String(fields[1]), address: address)
        }
    }

    private static func verifyAdvertisement(_ address: Address) -> Bool {
        guard let python = StationRunner.executable("python3"),
              let resources = Bundle.main.resourceURL else { return false }
        let check = StationRunner.capture(python, [
            resources.appendingPathComponent("phone-station/lib/adb_mdns.py").path,
            "verify", address.ip, String(address.port), "1.2",
        ], timeout: 4)
        return check.succeeded
    }

    private static func discover() -> [Advertisement] {
        guard let python = StationRunner.executable("python3"),
              let resources = Bundle.main.resourceURL else { return [] }
        let discovery = StationRunner.capture(python, [
            resources.appendingPathComponent("phone-station/lib/adb_mdns.py").path, "list", "connect", "1.2",
        ], timeout: 6)
        return parseDiscovery(discovery.output)
    }

    private struct Asset {
        let local: URL
        let remoteName: String
        let digest: String

        init(_ directory: URL, _ name: String) throws {
            local = directory.appendingPathComponent(name)
            remoteName = name
            digest = SHA256.hash(data: try Data(contentsOf: local)).map { String(format: "%02x", $0) }.joined()
        }
    }

    private static let assets: [Asset]? = {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("phone-station/lib/microphone") else { return nil }
        return try? [Asset(directory, "recorder"), Asset(directory, "scrcpy-server.jar")]
    }()

    // Shell-owned cache. Each file is published by rename after checking both
    // digests. A later use rechecks the pair, including after a partial upload.
    static func prepare(_ target: Target) throws -> String {
        guard let assets else { throw MicrophoneIssue.missingAssets }
        let directory = cache + "/" + assets.map(\.digest).joined(separator: "-")
        let checksums = assets.map { "\($0.digest)  \($0.remoteName)" }.joined(separator: "\\n")
        let verifyFiles = "printf '%b\\n' '\(checksums)' | sha256sum -c - >/dev/null"
        let probe = "test -x \(directory)/recorder && test -r \(directory)/scrcpy-server.jar && " +
            "(cd \(directory) && \(verifyFiles))"
        func shell(_ command: String, timeout: Int = 3) -> CommandResult {
            StationRunner.capture(target.adb, target.shell + [target.verify + " && " + command], timeout: timeout)
        }
        if shell(probe).succeeded { return directory + "/recorder" }
        let stage = cache + "/.incoming-" + sessionID()
        guard shell("umask 077 && mkdir -p \(cache) && chmod 700 \(cache) && mkdir \(stage)").succeeded else {
            throw MicrophoneIssue.unavailable
        }
        var installed = false
        defer {
            if !installed {
                _ = shell("rm -f \(stage)/recorder \(stage)/scrcpy-server.jar && rmdir \(stage)")
            }
        }
        for asset in assets {
            let result = StationRunner.capture(target.adb,
                ["-s", target.serial, "push", asset.local.path, stage + "/" + asset.remoteName], timeout: 10)
            guard result.succeeded else { throw MicrophoneIssue.unavailable }
        }
        let prune = "for old in \(cache)/* \(cache)/.incoming-*; do [ \"$old\" = \"\(directory)\" ] || [ ! -e \"$old\" ] || rm -rf \"$old\"; done"
        let publish = "(cd \(stage) && \(verifyFiles)) && " +
            "chmod 500 \(stage)/recorder && chmod 400 \(stage)/scrcpy-server.jar && " +
            "umask 077 && mkdir -p \(directory) && mv -f \(stage)/recorder \(directory)/recorder && " +
            "mv -f \(stage)/scrcpy-server.jar \(directory)/scrcpy-server.jar && rmdir \(stage) && \(probe) && (\(prune) || true)"
        guard shell(publish, timeout: 5).succeeded else { throw MicrophoneIssue.unavailable }
        installed = true
        return directory + "/recorder"
    }

    static func sessionID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

/// The adb pipe is a byte stream and may split anywhere, including within a sample.
struct MicrophonePCM {
    private var bytes = Data()
    private var receivedHeader = false
    static let stereoBlock = 480 * 4

    mutating func push(_ next: Data) throws -> [Data] {
        bytes.append(next)
        if !receivedHeader {
            guard bytes.count >= 4 else { return [] }
            guard bytes.prefix(4) == Data("PSM1".utf8) else { throw MicrophoneIssue.unavailable }
            receivedHeader = true
            bytes.removeFirst(4)
        }
        var blocks: [Data] = []
        while bytes.count >= Self.stereoBlock {
            let mono = bytes.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                var mono = Data(count: Self.stereoBlock / 2)
                mono.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
                    for frame in 0..<480 {
                        let offset = 4 * frame
                        let left = Int16(bitPattern: UInt16(source[offset]) | UInt16(source[offset + 1]) << 8)
                        let right = Int16(bitPattern: UInt16(source[offset + 2]) | UInt16(source[offset + 3]) << 8)
                        let sample = UInt16(bitPattern: Int16((Int32(left) + Int32(right)) / 2))
                        out[2 * frame] = UInt8(truncatingIfNeeded: sample)
                        out[2 * frame + 1] = UInt8(truncatingIfNeeded: sample >> 8)
                    }
                }
                return mono
            }
            blocks.append(mono)
            bytes.removeFirst(Self.stereoBlock)
        }
        return blocks
    }
}
