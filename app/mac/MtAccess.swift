import AppKit
import Foundation
import Security

/// MT 管理器自己的 MCP。地址按当前手机记在这台 Mac，令牌只进钥匙串。
/// 检查只向用户粘贴的那个 URL 发 initialize 和 tools/list，不经手机工位网关。
enum MtAddress {
    struct Value: Equatable {
        let url: URL
        var absoluteString: String { url.absoluteString }
    }

    static func parse(_ raw: String) -> Result<Value, MtAddressProblem> {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 200, !text.contains(where: \.isWhitespace) else { return .failure(.malformed) }
        if !text.contains("://") { text = "http://" + text }
        guard let parts = URLComponents(string: text), let host = parts.host?.lowercased(), !host.isEmpty else {
            return .failure(.malformed)
        }
        if parts.scheme == "https" { return .failure(.secure) }
        guard parts.scheme == "http" else { return .failure(.malformed) }
        if parts.user != nil || parts.password != nil || parts.query != nil || parts.fragment != nil {
            return .failure(.decorated)
        }
        if isLoopback(host) { return .failure(.loopback) }
        var path = parts.path
        if path.isEmpty || path == "/" { path = "/mcp" }
        else if path == "/mcp/" { path = "/mcp" }
        guard path == "/mcp" else { return .failure(.malformed) }
        var built = URLComponents()
        built.scheme = "http"
        built.host = host
        built.port = parts.port
        built.path = path
        guard let url = built.url else { return .failure(.malformed) }
        return .success(Value(url: url))
    }

    private static func isLoopback(_ host: String) -> Bool {
        // URLComponents 读到的 IPv6 主机带着方括号，例如 [::1]。
        var name = host
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        if name == "localhost" || name.hasSuffix(".localhost") || name == "0.0.0.0" || name == "::1" || name == "0:0:0:0:0:0:0:1" {
            return true
        }
        let octets = host.split(separator: ".")
        guard octets.count == 4, let first = Int(octets[0]), first == 127 else { return false }
        return octets.allSatisfy { Int($0).map { (0...255).contains($0) } == true }
    }
}

enum MtAddressProblem: Error, Equatable {
    case malformed, secure, loopback, decorated

    var message: String {
        switch self {
        case .malformed: return "请粘贴 MT 显示的局域网地址，以 http 开头，路径是 /mcp。"
        case .secure: return "MT 的 MCP 使用明文 HTTP。请粘贴它显示的局域网地址。"
        case .loopback: return "这是电脑自己的地址。请粘贴 MT 显示的局域网地址。"
        case .decorated: return "地址里不要带账号或参数。"
        }
    }
}

enum MtLanHost {
    /// 从已经在线的 adb 序列号里取手机的局域网 IPv4。不扫描端口，也不接受回环和手机 VPN 地址。
    static func first(in serials: [String]) -> String? {
        for serial in serials {
            let head = serial.split(separator: ":", maxSplits: 1).first.map(String.init) ?? serial
            if let host = accept(head) { return host }
        }
        return nil
    }

    static func accept(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isUsable(host) else { return nil }
        return host
    }

    static func suggestion(_ host: String) -> String { "http://\(host):8787/mcp" }

    /// 只换主机，端口和路径留在原来的地址里。
    static func replacingHost(in address: String, with host: String) -> String? {
        guard let host = accept(host), case .success(let value) = MtAddress.parse(address),
              var parts = URLComponents(url: value.url, resolvingAgainstBaseURL: false),
              parts.host?.lowercased() != host else { return nil }
        parts.host = host
        return parts.url?.absoluteString
    }

    private static func isUsable(_ host: String) -> Bool {
        if host == "172.19.0.1" { return false }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets.allSatisfy({ Int($0).map { (0...255).contains($0) } == true }) else { return false }
        guard let first = Int(octets[0]), first != 0, first != 127 else { return false }
        return true
    }
}

enum MtPhoneKey {
    /// 有本机序列号用序列号，否则用菜单栏记住的那一台。还没有手机时不落盘。
    static func resolve(serial: String?, remembered: String?) -> String? {
        clean(serial) ?? clean(remembered)
    }

    private static func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128, trimmed.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { return nil }
        return trimmed
    }
}

enum MtToken {
    static func normalize(_ raw: String) -> String? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.count <= 512,
              token.allSatisfy({ $0.isASCII && !$0.isWhitespace && ($0.asciiValue.map { $0 >= 33 && $0 < 127 } == true) }) else { return nil }
        return token
    }
}

enum MtClientSnippet {
    /// 两个服务器各写各的地址。有令牌才放 Authorization，不合并工具列表。
    static func station(endpoint: String, token: String) -> String? {
        json(stationEndpoint: endpoint, stationToken: token, mtEndpoint: "", mtToken: "")
    }

    static func mt(endpoint: String, token: String) -> String? {
        json(stationEndpoint: "", stationToken: "", mtEndpoint: endpoint, mtToken: token)
    }

    static func json(stationEndpoint: String, stationToken: String, mtEndpoint: String, mtToken: String) -> String? {
        var servers: [String: Any] = [:]
        if let station = entry(url: stationEndpoint, token: stationToken) { servers["phonestation"] = station }
        if let mt = entry(url: mtEndpoint, token: mtToken) { servers["mt"] = mt }
        guard !servers.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: ["mcpServers": servers], options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    private static func entry(url: String, token: String) -> [String: Any]? {
        let url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return nil }
        var item: [String: Any] = ["url": url]
        if !token.isEmpty { item["headers"] = ["Authorization": "Bearer \(token)"] }
        return item
    }
}

struct MtExchange: Equatable {
    var status: Int
    var headers: [String: String]
    var body: Data
}

enum MtTransportError: Error {
    case unreachable, timeout, tooLarge
}

protocol MtTransport {
    func post(url: URL, headers: [String: String], body: Data) async throws -> MtExchange
}

enum MtDown: Equatable {
    case unreachable, timeout, http(Int), rejected, notMCP, tooLarge

    var message: String {
        switch self {
        case .unreachable: return "连不上这个地址。请在 MT 打开「侧栏 → 工具 → APK MCP」；改过端口就粘贴它显示的地址。"
        case .timeout: return "检查超时。请在 MT 打开「侧栏 → 工具 → APK MCP」；已填写的地址仍保留。"
        case .http: return "这个地址返回 HTTP {0}。地址仍保留。"
        case .rejected: return "这个地址拒绝了令牌。地址仍保留。"
        case .notMCP: return "这个地址没有返回 MCP 工具列表。地址仍保留。"
        case .tooLarge: return "应答过大，无法确认工具数量。地址仍保留。"
        }
    }
}

enum MtPhase: Equatable {
    case idle
    case checking
    case up(tools: Int, more: Bool)
    case down(MtDown)
}

enum MtProbe {
    static func run(url: URL, token: String, transport: MtTransport) async -> MtPhase {
        do {
            let opened = try await transport.post(url: url, headers: headers(token: token, session: nil, version: nil), body: encode(initialize))
            let greeting = MtReply.read(opened)
            if let problem = problem(of: opened, reply: greeting, requireTools: false) { return problem }
            guard let version = greeting.protocolVersion else { return .down(.notMCP) }
            let session = usable(greeting.sessionID, limit: 128)
            let spoken = usable(version, limit: 32) ?? "2025-03-26"
            _ = try? await transport.post(url: url, headers: headers(token: token, session: session, version: spoken), body: encode(initialized))
            var total = 0
            var cursor: String?
            for page in 0..<5 {
                let response = try await transport.post(url: url, headers: headers(token: token, session: session, version: spoken),
                                                        body: encode(toolsList(id: page + 2, cursor: cursor)))
                let reply = MtReply.read(response)
                if let problem = problem(of: response, reply: reply, requireTools: true) { return problem }
                guard let count = reply.toolCount else { return .down(.notMCP) }
                total += count
                guard let next = reply.cursor else { return .up(tools: total, more: false) }
                if next.count > 512 || page == 4 { return .up(tools: total, more: true) }
                cursor = next
            }
            return .up(tools: total, more: true)
        } catch MtTransportError.timeout {
            return .down(.timeout)
        } catch MtTransportError.tooLarge {
            return .down(.tooLarge)
        } catch {
            return .down(.unreachable)
        }
    }

    private static func problem(of exchange: MtExchange, reply: MtReply.Payload, requireTools: Bool) -> MtPhase? {
        if reply.rejected || exchange.status == 401 || exchange.status == 403 { return .down(.rejected) }
        guard (200..<300).contains(exchange.status) else { return .down(.http(exchange.status)) }
        if reply.failed { return .down(.notMCP) }
        if requireTools && reply.toolCount == nil { return .down(.notMCP) }
        return nil
    }

    private static func headers(token: String, session: String?, version: String?) -> [String: String] {
        var fields = ["Content-Type": "application/json", "Accept": "application/json, text/event-stream"]
        if !token.isEmpty { fields["Authorization"] = "Bearer \(token)" }
        if let session { fields["Mcp-Session-Id"] = session }
        if let version { fields["MCP-Protocol-Version"] = version }
        return fields
    }

    private static func usable(_ value: String?, limit: Int) -> String? {
        guard let value, !value.isEmpty, value.count <= limit, value.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { return nil }
        return value
    }

    private static func encode(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private static let initialize: [String: Any] = [
        "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": [
            "protocolVersion": "2025-03-26",
            "capabilities": [String: String](),
            "clientInfo": ["name": "phone-station", "version": "0"]
        ]
    ]
    private static let initialized: [String: Any] = ["jsonrpc": "2.0", "method": "notifications/initialized"]

    private static func toolsList(id: Int, cursor: String?) -> [String: Any] {
        var params: [String: Any] = [:]
        if let cursor { params["cursor"] = cursor }
        return ["jsonrpc": "2.0", "id": id, "method": "tools/list", "params": params]
    }
}

private enum MtReply {
    struct Payload {
        var protocolVersion: String?
        var toolCount: Int?
        var cursor: String?
        var sessionID: String?
        var rejected = false
        var failed = false
    }

    static func read(_ exchange: MtExchange) -> Payload {
        var payload = Payload()
        payload.sessionID = exchange.headers["mcp-session-id"] ?? exchange.headers["Mcp-Session-Id"]
        if exchange.status == 401 || exchange.status == 403 { payload.rejected = true }
        for data in bodies(exchange.body, contentType: exchange.headers["content-type"] ?? exchange.headers["Content-Type"] ?? "") {
            apply(data, to: &payload)
        }
        return payload
    }

    private static func bodies(_ body: Data, contentType: String) -> [Data] {
        guard !body.isEmpty, let text = String(data: body, encoding: .utf8) else { return [] }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let stream = contentType.lowercased().contains("text/event-stream") || trimmed.hasPrefix("data:") || trimmed.hasPrefix("event:")
        guard stream else { return [Data(trimmed.utf8)] }
        var events: [Data] = []
        var lines: [String] = []
        func flush() {
            guard !lines.isEmpty else { return }
            let joined = lines.joined(separator: "\n")
            lines = []
            if joined != "[DONE]", let data = joined.data(using: .utf8) { events.append(data) }
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw[...]
            if line.isEmpty { flush(); continue }
            if line.hasPrefix(":") { continue }
            guard line.hasPrefix("data:") else { continue }
            var value = line.dropFirst(5)
            if value.first == " " { value = value.dropFirst() }
            lines.append(String(value))
        }
        flush()
        return events
    }

    private static func apply(_ data: Data, to payload: inout Payload) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let error = object["error"] as? [String: Any] {
            payload.failed = true
            if let code = error["code"] as? Int, [401, 403, -32001].contains(code) { payload.rejected = true }
            return
        }
        guard let result = object["result"] as? [String: Any] else { return }
        if let version = result["protocolVersion"] as? String { payload.protocolVersion = version }
        if let tools = result["tools"] as? [Any] { payload.toolCount = tools.count }
        if let cursor = result["nextCursor"] as? String, !cursor.isEmpty { payload.cursor = cursor }
    }
}

protocol MtSecretStore {
    func read(account: String) throws -> String?
    func write(account: String, token: String) throws
    func delete(account: String) throws
}

struct MtStoreError: Error {}

struct MtKeychain: MtSecretStore {
    static let service = "com.qx0657.phonestation.mt-mcp"

    func read(account: String) throws -> String? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            throw MtStoreError()
        }
        return token
    }

    func write(account: String, token: String) throws {
        let data = Data(token.utf8)
        let status = SecItemUpdate(base(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var fields = base(account)
            fields[kSecValueData as String] = data
            fields[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(fields as CFDictionary, nil) == errSecSuccess else { throw MtStoreError() }
        } else if status != errSecSuccess {
            throw MtStoreError()
        }
    }

    func delete(account: String) throws {
        let status = SecItemDelete(base(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw MtStoreError() }
    }

    private func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
    }
}

struct MtAddressBook {
    let defaults: UserDefaults
    static let key = "mtMcpByPhone"

    func address(for phone: String) -> String? {
        guard let raw = map()[phone], case .success(let value) = MtAddress.parse(raw) else { return nil }
        return value.absoluteString
    }

    func set(_ address: String, for phone: String) {
        var values = map()
        values[phone] = address
        defaults.set(values, forKey: Self.key)
    }

    func remove(_ phone: String) {
        var values = map()
        values.removeValue(forKey: phone)
        defaults.set(values, forKey: Self.key)
    }

    private func map() -> [String: String] {
        guard let raw = defaults.dictionary(forKey: Self.key) else { return [:] }
        var values: [String: String] = [:]
        for (name, value) in raw {
            if let value = value as? String { values[name] = value }
        }
        return values
    }
}

protocol MtPasteboard {
    func write(_ text: String, conceal: Bool)
}

struct SystemMtPasteboard: MtPasteboard {
    func write(_ text: String, conceal: Bool) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        if conceal {
            board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        }
    }
}

/// 直连 MT 的明文 HTTP，不走系统代理，避免令牌经过本机代理。
final class MtURLTransport: MtTransport {
    private let delegate = RedirectStop()
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 8
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }()

    func post(url: URL, headers: [String: String], body: Data) async throws -> MtExchange {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.httpBody = body
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        do {
            let (data, response) = try await session.data(for: request)
            guard data.count <= 4_000_000 else { throw MtTransportError.tooLarge }
            guard let http = response as? HTTPURLResponse else { throw MtTransportError.unreachable }
            var fields: [String: String] = [:]
            if let sessionID = http.value(forHTTPHeaderField: "Mcp-Session-Id") { fields["mcp-session-id"] = sessionID }
            if let type = http.value(forHTTPHeaderField: "Content-Type") { fields["content-type"] = type }
            return MtExchange(status: http.statusCode, headers: fields, body: data)
        } catch let error as MtTransportError {
            throw error
        } catch let error as URLError where error.code == .timedOut {
            throw MtTransportError.timeout
        } catch {
            throw MtTransportError.unreachable
        }
    }

    private final class RedirectStop: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

enum MtCopied: Equatable { case address, authorization, config, mtConfig }

@MainActor
final class MtAccessSession: ObservableObject {
    @Published var draftAddress = ""
    @Published var draftToken = ""
    @Published private(set) var savedAddress: String?
    @Published private(set) var hasToken = false
    @Published private(set) var phoneReady = false
    @Published private(set) var phase: MtPhase = .idle
    @Published private(set) var notice = ""
    @Published private(set) var copied: MtCopied?
    @Published private(set) var suggested = false
    @Published private(set) var tokenOpen = false

    private let book: MtAddressBook
    private let secrets: MtSecretStore
    private let transport: MtTransport
    private let pasteboard: MtPasteboard
    private var phoneKey: String?
    private var ticket = 0
    private var copyTask: Task<Void, Never>?
    private var lanHost: String?
    private var userEdited = false
    private var visible = false
    private var checkedAddress: String?

    init(defaults: UserDefaults = .standard, secrets: MtSecretStore = MtKeychain(), transport: MtTransport = MtURLTransport(),
         pasteboard: MtPasteboard = SystemMtPasteboard()) {
        book = MtAddressBook(defaults: defaults)
        self.secrets = secrets
        self.transport = transport
        self.pasteboard = pasteboard
    }

    /// 有内容就能点检查，这样写错的地址也能看到原因。空字段不能检查。
    var canCheckDraft: Bool {
        guard phoneReady, phase != .checking else { return false }
        return !draftAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 草稿和已保存地址是否同一条。空着或还没有手机时不标注。
    var draftSaved: Bool? {
        guard phoneReady else { return nil }
        switch MtAddress.parse(draftAddress) {
        case .failure:
            return draftAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : false
        case .success(let value):
            return value.absoluteString == savedAddress
        }
    }

    /// 建议地址还没检查出结果时，说明它只是按局域网和 8787 填的。
    var showsSuggestionNote: Bool {
        suggested && savedAddress == nil && phoneReady && !showsResult
    }

    /// 已在听，或未保存的建议已经失败且令牌没被拒绝时，检查不再作为主按钮。
    var checkIsPrimary: Bool {
        guard canCheckDraft else { return false }
        guard showsResult else { return true }
        if case .up = phase { return false }
        if savedAddress == nil, case .down(let reason) = phase {
            if case .rejected = reason { return true }
            return false
        }
        return true
    }

    /// 当前草稿就是这次检查的那条地址时，状态才算数。
    var showsResult: Bool {
        guard let checkedAddress, case .success(let value) = MtAddress.parse(draftAddress) else { return false }
        return value.absoluteString == checkedAddress
    }

    /// 已保存的地址没应答，而这台手机现在有另一个局域网地址。只换主机。
    var lanReplacement: String? {
        guard showsResult, let lanHost, let savedAddress, case .down(let reason) = phase, reason != .rejected else { return nil }
        guard draftAddress == savedAddress else { return nil }
        return MtLanHost.replacingHost(in: savedAddress, with: lanHost)
    }

    func notePhone(serial: String?, remembered: String?) {
        let key = MtPhoneKey.resolve(serial: serial, remembered: remembered)
        guard key != phoneKey else { return }
        let keepDraft = phoneKey == nil && savedAddress == nil && !draftAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let typed = draftAddress
        let typedToken = draftToken
        phoneKey = key
        phoneReady = key != nil
        ticket += 1
        phase = .idle
        notice = ""
        copied = nil
        checkedAddress = nil
        tokenOpen = false
        reload()
        if keepDraft {
            draftAddress = typed
            draftToken = typedToken
            userEdited = true
            suggested = false
        } else {
            userEdited = false
            applySuggestion()
        }
        if visible { probeVisible() }
    }

    func noteLanHost(_ host: String?) {
        let next = MtLanHost.accept(host)
        guard next != lanHost else { return }
        lanHost = next
        let canFill = savedAddress == nil && !userEdited
        applySuggestion()
        guard visible, canFill else { return }
        if phase == .checking {
            ticket += 1
            phase = .idle
        }
        probeVisible()
    }

    func show() {
        let opened = !visible
        visible = true
        applySuggestion()
        guard opened else { return }
        probeVisible()
    }

    func hide() { visible = false }

    func editAddress(_ text: String) {
        userEdited = true
        suggested = false
        draftAddress = text
        notice = ""
    }

    func editToken(_ text: String) {
        draftToken = text
        notice = ""
    }

    func revealToken() { tokenOpen = true }

    func save() {
        guard let phoneKey else {
            notice = "先识别到这台手机，再保存 MT 地址。"
            return
        }
        switch MtAddress.parse(draftAddress) {
        case .failure(let problem):
            notice = problem.message
        case .success(let value):
            if !draftToken.isEmpty {
                guard let token = MtToken.normalize(draftToken) else {
                    notice = "这个令牌不能用。"
                    return
                }
                do { try secrets.write(account: phoneKey, token: token) }
                catch {
                    notice = "无法写入 Mac 钥匙串。"
                    return
                }
            }
            book.set(value.absoluteString, for: phoneKey)
            draftToken = ""
            savedAddress = value.absoluteString
            draftAddress = value.absoluteString
            suggested = false
            userEdited = false
            hasToken = storedToken() != nil
            notice = ""
            beginCheck(url: value.url, persistOnSuccess: nil)
        }
    }

    /// 检查输入框里的地址。成功后才写入；失败不改已保存的地址。
    func checkDraft() {
        guard let phoneKey else {
            notice = "先识别到这台手机，再保存 MT 地址。"
            return
        }
        switch MtAddress.parse(draftAddress) {
        case .failure(let problem):
            notice = problem.message
        case .success(let value):
            guard commitToken(phoneKey) else { return }
            notice = ""
            let persist = value.absoluteString == savedAddress ? nil : value.absoluteString
            beginCheck(url: value.url, persistOnSuccess: persist)
        }
    }

    func useCurrentLanHost() {
        guard let lanReplacement else { return }
        userEdited = false
        suggested = false
        draftAddress = lanReplacement
        checkDraft()
    }

    func check() {
        guard let savedAddress, let url = URL(string: savedAddress) else { return }
        beginCheck(url: url, persistOnSuccess: nil)
    }

    func clearToken() {
        guard let phoneKey else { return }
        do { try secrets.delete(account: phoneKey) }
        catch {
            notice = "无法写入 Mac 钥匙串。"
            return
        }
        draftToken = ""
        hasToken = false
        notice = ""
        tokenOpen = false
        checkedAddress = nil
        ticket += 1
        phase = .idle
    }

    func clearAccess() {
        guard let phoneKey else { return }
        do { try secrets.delete(account: phoneKey) }
        catch {
            notice = "无法写入 Mac 钥匙串。"
            return
        }
        book.remove(phoneKey)
        draftAddress = ""
        draftToken = ""
        savedAddress = nil
        hasToken = false
        suggested = false
        userEdited = false
        tokenOpen = false
        notice = ""
        copied = nil
        checkedAddress = nil
        ticket += 1
        phase = .idle
        applySuggestion()
        if visible { probeVisible() }
    }

    func copyAddress() {
        guard let savedAddress else { return }
        pasteboard.write(savedAddress, conceal: false)
        flash(.address)
    }

    func copyAuthorization() {
        guard let token = storedToken() else { return }
        pasteboard.write("Authorization: Bearer \(token)", conceal: true)
        flash(.authorization)
    }

    func copyConfig(stationEndpoint: String, stationToken: String) {
        let mtToken = storedToken() ?? ""
        guard let text = MtClientSnippet.json(stationEndpoint: stationEndpoint, stationToken: stationToken,
                                              mtEndpoint: savedAddress ?? "", mtToken: mtToken) else { return }
        pasteboard.write(text, conceal: text.contains("Authorization"))
        flash(.config)
    }

    func copyMtConfig() {
        guard let savedAddress else { return }
        let mtToken = storedToken() ?? ""
        guard let text = MtClientSnippet.mt(endpoint: savedAddress, token: mtToken) else { return }
        pasteboard.write(text, conceal: text.contains("Authorization"))
        flash(.mtConfig)
    }

    private func beginCheck(url: URL, persistOnSuccess: String?) {
        ticket += 1
        let current = ticket
        checkedAddress = url.absoluteString
        phase = .checking
        notice = ""
        let token = storedToken() ?? ""
        let transport = transport
        let persist = persistOnSuccess
        Task {
            let status = await MtProbe.run(url: url, token: token, transport: transport)
            guard current == self.ticket else { return }
            if case .up = status, let persist, let phoneKey {
                book.set(persist, for: phoneKey)
                savedAddress = persist
                draftAddress = persist
                suggested = false
                userEdited = false
                hasToken = storedToken() != nil
            }
            phase = status
            if case .down(.rejected) = status { tokenOpen = true }
        }
    }

    private func probeVisible() {
        guard phoneReady, phase != .checking, !userEdited else { return }
        if let savedAddress, draftAddress == savedAddress, let url = URL(string: savedAddress) {
            beginCheck(url: url, persistOnSuccess: nil)
            return
        }
        guard suggested, case .success(let value) = MtAddress.parse(draftAddress) else { return }
        beginCheck(url: value.url, persistOnSuccess: value.absoluteString)
    }

    private func applySuggestion() {
        guard savedAddress == nil, !userEdited, let lanHost else { return }
        let url = MtLanHost.suggestion(lanHost)
        draftAddress = url
        suggested = true
    }

    private func commitToken(_ phoneKey: String) -> Bool {
        if draftToken.isEmpty { return true }
        guard let token = MtToken.normalize(draftToken) else {
            notice = "这个令牌不能用。"
            return false
        }
        do { try secrets.write(account: phoneKey, token: token) }
        catch {
            notice = "无法写入 Mac 钥匙串。"
            return false
        }
        draftToken = ""
        hasToken = true
        return true
    }

    private func reload() {
        suggested = false
        guard let phoneKey else {
            savedAddress = nil
            hasToken = false
            return
        }
        savedAddress = book.address(for: phoneKey)
        draftAddress = savedAddress ?? ""
        draftToken = ""
        hasToken = storedToken() != nil
    }

    private func storedToken() -> String? {
        guard let phoneKey, let token = try? secrets.read(account: phoneKey), !token.isEmpty else { return nil }
        return token
    }

    private func flash(_ kind: MtCopied) {
        copied = kind
        copyTask?.cancel()
        copyTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self.copied = nil
        }
    }
}
