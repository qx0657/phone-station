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

    static let agentFileName = "mic-agent.dex"

    struct FastTarget: Equatable {
        let adb: URL
        let serial: String
        let address: Address
        let agentDirectory: String
        let agentDigest: String

        var shell: [String] { ["-s", serial, "shell", "-e", "none", "-T"] }

        func target(phoneID: String) -> Target {
            Target(adb: adb, serial: serial, phoneID: phoneID, address: address, advertised: true)
        }

        func launchCommand(pinnedPhone: String?, session: String, mode: MicrophoneCaptureMode) -> String? {
            guard let arguments = MicrophoneCaptureMode.recorderArguments(session: session, mode: mode) else { return nil }
            let agentPath = agentDirectory + "/" + MicrophonePhone.agentFileName
            var pinGuard = ""
            if let pinnedPhone {
                guard MicrophonePhone.isValidPhoneID(pinnedPhone) else { return nil }
                pinGuard = "if [ \"$id\" != \(pinnedPhone) ]; then echo 'PS_ERR:otherPhone' >&2; exit 41; fi; "
            }
            let verifyDex = "test -r \(agentPath) && (cd \(agentDirectory) && printf '%s  \(MicrophonePhone.agentFileName)\\n' '\(agentDigest)' | sha256sum -c - >/dev/null)"
            return "m=$(getprop ro.product.model); s=$(getprop ro.build.version.sdk); id=$(getprop ro.serialno); " +
                "p=$(getprop service.adb.tls.port); w=$(settings get global adb_wifi_enabled); " +
                "case \"$m\" in PGT-AN20|PGT_AN20) ;; *) echo 'PS_ERR:unsupported' >&2; exit 41 ;; esac; " +
                "if [ \"$s\" != 35 ]; then echo 'PS_ERR:unsupported' >&2; exit 41; fi; " +
                "case \"$id\" in ''|unknown|*[!A-Za-z0-9_.-]*) echo 'PS_ERR:wireless' >&2; exit 41 ;; esac; " +
                "if [ \"$w\" != 1 ] || ([ \"$p\" != \(address.port) ] && [ -n \"$p\" ]); then echo 'PS_ERR:wireless' >&2; exit 41; fi; " +
                pinGuard +
                "echo \"PS_ID:$id\" >&2; " +
                "if ! (\(verifyDex)); then echo 'PS_ERR:needPrepare' >&2; exit 42; fi; " +
                "exec env CLASSPATH=\(agentPath) /system/bin/app_process / MicrophoneAgent \(arguments)"
        }
    }

    struct Probe {
        let target: Target
        let issue: MicrophoneIssue?
        let probeMs: Int
        let mdnsMs: Int
        let mdnsCached: Bool

        init(target: Target, issue: MicrophoneIssue?, probeMs: Int = 0, mdnsMs: Int = 0, mdnsCached: Bool = false) {
            self.target = target
            self.issue = issue
            self.probeMs = probeMs
            self.mdnsMs = mdnsMs
            self.mdnsCached = mdnsCached
        }
    }

    final class AdvertisementCache: @unchecked Sendable {
        private let lock = NSLock()
        private var verified: [Address: Date] = [:]
        private var inFlight: [Address: (generation: UInt64, waiters: [DispatchSemaphore])] = [:]
        private var generation: UInt64 = 0
        private let ttl: TimeInterval

        init(ttl: TimeInterval = 1800) {
            self.ttl = ttl
        }

        func contains(_ address: Address, now: Date = Date()) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return isFreshLocked(address, now: now)
        }

        func remember(_ address: Address, now: Date = Date()) {
            lock.lock()
            defer { lock.unlock() }
            verified[address] = now.addingTimeInterval(ttl)
        }

        func clear() {
            lock.lock()
            generation &+= 1
            verified.removeAll()
            let pending = inFlight.values.flatMap(\.waiters)
            inFlight.removeAll()
            lock.unlock()
            for waiter in pending { waiter.signal() }
        }

        /// Verifies `address` with at most one in-flight lookup per endpoint.
        /// If `clear()` occurs while a lookup is running, stale results are not cached
        /// and concurrent waiters re-check against the new generation.
        func verify(_ address: Address, now: () -> Date = Date.init, check: () -> Bool) -> Bool {
            while true {
                lock.lock()
                if isFreshLocked(address, now: now()) {
                    lock.unlock()
                    return true
                }
                let currentGen = generation
                if var entry = inFlight[address], entry.generation == currentGen {
                    let semaphore = DispatchSemaphore(value: 0)
                    entry.waiters.append(semaphore)
                    inFlight[address] = entry
                    lock.unlock()
                    semaphore.wait()
                    lock.lock()
                    let fresh = isFreshLocked(address, now: now())
                    let genChanged = generation != currentGen
                    lock.unlock()
                    if fresh { return true }
                    if !genChanged { return false }
                    continue
                }
                inFlight[address] = (generation: currentGen, waiters: [])
                lock.unlock()

                let ok = check()

                lock.lock()
                let sameGen = generation == currentGen
                if ok && sameGen {
                    verified[address] = now().addingTimeInterval(ttl)
                }
                let waiters = (inFlight[address]?.generation == currentGen)
                    ? (inFlight.removeValue(forKey: address)?.waiters ?? [])
                    : []
                lock.unlock()
                for waiter in waiters { waiter.signal() }
                return ok && sameGen
            }
        }

        private func isFreshLocked(_ address: Address, now: Date) -> Bool {
            guard let expires = verified[address] else { return false }
            if expires <= now {
                verified.removeValue(forKey: address)
                return false
            }
            return true
        }
    }

    private static let verifiedAds = AdvertisementCache(ttl: 1800)

    private static let knownProbeStatuses: Set<String> = [
        "Result: Bundle[{phone_station_microphone=ready}]",
        "Result: Bundle[{phone_station_microphone=busy}]",
        "Result: Bundle[{phone_station_microphone=disabled}]",
        "Result: Bundle[{phone_station_microphone=paused}]",
        "Result: Bundle[{phone_station_microphone=muted}]",
        "Result: Bundle[{phone_station_microphone=wireless}]",
        "Result: Bundle[{phone_station_microphone=unsupported}]",
    ]

    private static func splitLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
    }

    static func hasCompleteProbeReply(_ output: String) -> Bool {
        let lines = splitLines(output)
        guard lines.count >= 6 else { return false }
        return knownProbeStatuses.contains(lines[4].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func clearAdvertisementCache() {
        verifiedAds.clear()
    }

    static func prewarm(_ aliases: [String]) {
        for serial in aliases {
            guard case let .address(address) = Transport(serial) else { continue }
            guard reachable(address) else { continue }
            if verifiedAds.contains(address) { return }
            let start = DispatchTime.now().uptimeNanoseconds
            let ok = verifiedAds.verify(address) {
                verifyAdvertisement(address) || discover().contains(where: { $0.address == address })
            }
            let ms = elapsedMs(since: start)
            logger.notice("Microphone mDNS prewarm for \(address.ip, privacy: .public):\(address.port, privacy: .public) \(ok ? "ready" : "missed", privacy: .public) (\(ms)ms)")
            if ok { return }
        }
    }

    private static func elapsedMs(since start: UInt64) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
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

    static func isValidPhoneID(_ phoneID: String) -> Bool {
        !phoneID.isEmpty && phoneID != "unknown" && phoneID.utf8.count <= 128 &&
            phoneID.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) }
    }

    static func parseAgentError(_ code: String) -> MicrophoneIssue? {
        switch code {
        case "disabled": return .disabled
        case "paused": return .paused
        case "muted": return .muted
        case "busy": return .inUse
        case "wireless": return .wireless
        case "unsupported": return .unsupported
        case "updatePhone": return .updatePhone
        case "otherPhone": return .otherPhone
        case "unavailable": return .unavailable
        default: return nil
        }
    }

    static func launchCommand(target: Target, agentPath: String, session: String, mode: MicrophoneCaptureMode) -> String? {
        guard let arguments = MicrophoneCaptureMode.recorderArguments(session: session, mode: mode) else { return nil }
        return target.verify + " && exec env CLASSPATH=" + agentPath + " /system/bin/app_process / MicrophoneAgent " + arguments
    }

    static func fastTarget(_ aliases: [String]) -> FastTarget? {
        guard let asset = agentAsset,
              let endpoint = AdbDeviceStream.Endpoint.configured(StationRunner.environment),
              ["127.0.0.1", "localhost", "::1"].contains(endpoint.host),
              let adb = StationRunner.executable("adb") else { return nil }
        for serial in aliases {
            guard case let .address(address) = Transport(serial) else { continue }
            guard verifiedAds.contains(address), reachable(address) else { continue }
            return FastTarget(
                adb: adb,
                serial: serial,
                address: address,
                agentDirectory: cache + "/" + asset.digest,
                agentDigest: asset.digest
            )
        }
        return nil
    }

    static func readProbe(_ output: String, port: UInt16, advertised: Bool = false) throws -> (String, MicrophoneIssue?) {
        let lines = splitLines(output)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard lines.count >= 4 else { throw MicrophoneIssue.wireless }
        guard lines[0].replacingOccurrences(of: "_", with: "-") == "PGT-AN20", lines[1] == "35" else {
            throw MicrophoneIssue.unsupported
        }
        let phoneID = lines[2]
        guard isValidPhoneID(phoneID),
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
            let probeStart = DispatchTime.now().uptimeNanoseconds
            let probe = StationRunner.captureUntil(
                adb,
                ["-s", serial, "shell", "-n", "-T",
                 "getprop ro.product.model; getprop ro.build.version.sdk; getprop ro.serialno; getprop service.adb.tls.port; " +
                 "content call --uri \(authority) --method status"],
                timeout: 3,
                stopWhen: hasCompleteProbeReply
            )
            let probeMs = elapsedMs(since: probeStart)
            if probe.timedOut {
                logger.notice("Microphone probe timed out for \(serial, privacy: .public) after \(probeMs)ms")
                continue
            }
            // Some Android builds (including PGT-AN20) leave the TLS port
            // property empty. Require the exact endpoint's TLS advertisement.
            let lines = splitLines(probe.output)
            let needsAdvertisement = lines.count >= 4 && lines[3].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let advertised: Bool
            var mdnsMs = 0
            var mdnsCached = false
            if namedAdvertisement {
                advertised = true
            } else if needsAdvertisement {
                if verifiedAds.contains(address) {
                    advertised = true
                    mdnsCached = true
                } else {
                    let mdnsStart = DispatchTime.now().uptimeNanoseconds
                    advertised = verifiedAds.verify(address) {
                        verifyAdvertisement(address) || announced().contains(where: { $0.address == address })
                    }
                    mdnsMs = elapsedMs(since: mdnsStart)
                    if !advertised {
                        logger.notice("mDNS TLS endpoint check missed \(address.ip, privacy: .public):\(address.port, privacy: .public) (\(mdnsMs)ms)")
                    }
                }
            } else {
                advertised = false
            }
            do {
                let (phoneID, issue) = try readProbe(probe.output, port: address.port, advertised: advertised)
                return Probe(target: Target(adb: adb, serial: serial, phoneID: phoneID, address: address,
                                            advertised: advertised),
                             issue: issue, probeMs: probeMs, mdnsMs: mdnsMs, mdnsCached: mdnsCached)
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

    private static let agentAsset: Asset? = {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("phone-station/lib/microphone") else { return nil }
        return try? Asset(directory, agentFileName)
    }()

    // Shell-owned cache. The DEX is published by atomic rename after verifying its
    // SHA-256 digest. A later use rechecks the digest, including after a partial upload.
    static func prepare(_ target: Target) throws -> String {
        guard let asset = agentAsset else { throw MicrophoneIssue.missingAssets }
        let directory = cache + "/" + asset.digest
        let agentPath = directory + "/" + asset.remoteName
        let verifyFile = "printf '%s  \(asset.remoteName)\\n' '\(asset.digest)' | sha256sum -c - >/dev/null"
        let probe = "test -r \(agentPath) && (cd \(directory) && \(verifyFile))"
        func shell(_ command: String, timeout: Int = 3) -> CommandResult {
            StationRunner.capture(target.adb, target.shell + [target.verify + " && " + command], timeout: timeout)
        }
        if shell(probe).succeeded { return agentPath }
        let stage = cache + "/.incoming-" + sessionID()
        guard shell("umask 077 && mkdir -p \(cache) && chmod 700 \(cache) && mkdir \(stage)").succeeded else {
            throw MicrophoneIssue.unavailable
        }
        var installed = false
        defer {
            if !installed {
                _ = shell("rm -f \(stage)/\(asset.remoteName) && rmdir \(stage)")
            }
        }
        let result = StationRunner.capture(target.adb,
            ["-s", target.serial, "push", asset.local.path, stage + "/" + asset.remoteName], timeout: 10)
        guard result.succeeded else { throw MicrophoneIssue.unavailable }
        let prune = "for old in \(cache)/* \(cache)/.incoming-*; do [ \"$old\" = \"\(directory)\" ] || [ ! -e \"$old\" ] || rm -rf \"$old\"; done"
        let publish = "(cd \(stage) && \(verifyFile)) && " +
            "chmod 400 \(stage)/\(asset.remoteName) && " +
            "umask 077 && mkdir -p \(directory) && mv -f \(stage)/\(asset.remoteName) \(agentPath) && " +
            "rmdir \(stage) && \(probe) && (\(prune) || true)"
        guard shell(publish, timeout: 5).succeeded else { throw MicrophoneIssue.unavailable }
        installed = true
        return agentPath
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

enum AppMicrophoneChannel {
    static func endpoint() -> URL? {
        guard let url = URL(string: "ws://127.0.0.1:18765/__mic"),
              url.host == "127.0.0.1", url.scheme == "ws", url.path == "/__mic" else { return nil }
        return url
    }
}
