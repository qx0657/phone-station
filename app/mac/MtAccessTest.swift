import Foundation

private final class MemorySecrets: MtSecretStore {
    var values: [String: String] = [:]
    var failWrite = false
    var failDelete = false
    func read(account: String) throws -> String? { values[account] }
    func write(account: String, token: String) throws {
        if failWrite { throw MtStoreError() }
        values[account] = token
    }
    func delete(account: String) throws {
        if failDelete { throw MtStoreError() }
        values[account] = nil
    }
}

private final class MemoryPasteboard: MtPasteboard {
    var text = ""
    var concealed = false
    func write(_ text: String, conceal: Bool) {
        self.text = text
        concealed = conceal
    }
}

private final class ScriptTransport: MtTransport {
    var steps: [Result<MtExchange, Error>]
    var seen: [(url: URL, headers: [String: String], body: Data)] = []
    init(_ steps: [Result<MtExchange, Error>]) { self.steps = steps }
    func post(url: URL, headers: [String: String], body: Data) async throws -> MtExchange {
        seen.append((url, headers, body))
        guard !steps.isEmpty else { throw MtTransportError.unreachable }
        return try steps.removeFirst().get()
    }
}

private final class SwitchTransport: MtTransport {
    var onFirst: @MainActor () -> Void = {}
    private var calls = 0
    func post(url: URL, headers: [String: String], body: Data) async throws -> MtExchange {
        calls += 1
        if calls == 1 { await MainActor.run { onFirst() } }
        let text = String(data: body, encoding: .utf8) ?? ""
        if text.contains("\"method\":\"notifications/initialized\"") {
            return MtExchange(status: 202, headers: [:], body: Data())
        }
        if text.contains("\"method\":\"initialize\"") { return Self.greeting }
        return Self.tools
    }
    static let greeting = MtExchange(status: 200, headers: ["mcp-session-id": "sid"], body: json([
        "jsonrpc": "2.0", "id": 1, "result": ["protocolVersion": "2025-03-26", "capabilities": [String: String]()]
    ]))
    static let tools = MtExchange(status: 200, headers: [:], body: json([
        "jsonrpc": "2.0", "id": 2, "result": ["tools": [["name": "mt_file_list"]]]
    ]))
}

private func json(_ object: [String: Any]) -> Data {
    try! JSONSerialization.data(withJSONObject: object)
}

private final class ReadyTransport: MtTransport {
    enum Mode { case up, http500 }
    var mode: Mode = .up
    func post(url: URL, headers: [String: String], body: Data) async throws -> MtExchange {
        let text = String(data: body, encoding: .utf8) ?? ""
        if text.contains("\"method\":\"notifications/initialized\"") {
            return MtExchange(status: 202, headers: [:], body: Data())
        }
        if mode == .http500 { return MtExchange(status: 500, headers: [:], body: Data("no".utf8)) }
        if text.contains("\"method\":\"initialize\"") {
            return MtExchange(status: 200, headers: [:], body: json([
                "jsonrpc": "2.0", "id": 1, "result": ["protocolVersion": "2025-03-26"]
            ]))
        }
        return MtExchange(status: 200, headers: [:], body: json([
            "jsonrpc": "2.0", "id": 2, "result": ["tools": [[String: String](), [String: String]()]]
        ]))
    }
}

private struct Fixture {
    let access: MtAccessSession
    let suite: String
    let defaults: UserDefaults
    let secrets: MemorySecrets
    let pasteboard: MemoryPasteboard
    func close() { defaults.removePersistentDomain(forName: suite) }
}

@MainActor
private func wait(_ session: MtAccessSession) async {
    for _ in 0..<200 where session.phase == .checking { await Task.yield() }
    precondition(session.phase != .checking)
}

@MainActor
private func open(defaults: UserDefaults? = nil, suite: String? = nil, secrets: MemorySecrets = MemorySecrets(),
                  transport: MtTransport = ScriptTransport([]), pasteboard: MemoryPasteboard = MemoryPasteboard()) -> Fixture {
    let name = suite ?? "MtAccessTest.\(UUID().uuidString)"
    let store = defaults ?? UserDefaults(suiteName: name)!
    if defaults == nil { store.removePersistentDomain(forName: name) }
    return Fixture(access: MtAccessSession(defaults: store, secrets: secrets, transport: transport, pasteboard: pasteboard),
                   suite: name, defaults: store, secrets: secrets, pasteboard: pasteboard)
}

@main
enum MtAccessTest {
    @MainActor
    static func main() async {
        addresses()
        phones()
        snippets()
        await savesAndKeepsAddress()
        await probeShape()
        await switchDropsInflight()
        await suggestsAndKeepsFailures()
        print("MtAccessTest passed")
    }

    static func addresses() {
        precondition(MtAddress.parse("192.168.5.20:8787").map(\.absoluteString) == .success("http://192.168.5.20:8787/mcp"))
        precondition(MtAddress.parse("http://192.168.5.20:8787/mcp/").map(\.absoluteString) == .success("http://192.168.5.20:8787/mcp"))
        precondition(MtAddress.parse("http://Phone.LAN:8787/mcp").map(\.absoluteString) == .success("http://phone.lan:8787/mcp"))
        precondition(MtAddress.parse("http://10.1.2.3/mcp").map(\.absoluteString) == .success("http://10.1.2.3/mcp"))
        expect("http://127.0.0.1:8787/mcp", .loopback)
        expect("http://127.0.0.2:8787/mcp", .loopback)
        expect("http://localhost:8787/mcp", .loopback)
        expect("http://[::1]:8787/mcp", .loopback)
        precondition(MtLanHost.first(in: ["USB123", "172.19.0.1:5555", "127.0.0.1:5555", "192.168.1.20:39473"]) == "192.168.1.20")
        precondition(MtLanHost.first(in: ["adb-phone._adb-tls-connect._tcp"]) == nil)
        precondition(MtLanHost.replacingHost(in: "http://192.168.1.20:8790/mcp", with: "10.0.0.8") == "http://10.0.0.8:8790/mcp")
        precondition(MtLanHost.replacingHost(in: "http://10.0.0.8:8787/mcp", with: "10.0.0.8") == nil)
        expect("https://192.168.5.20:8787/mcp", .secure)
        expect("http://user:pass@192.168.5.20:8787/mcp", .decorated)
        expect("http://192.168.5.20:8787/mcp?x=1", .decorated)
        expect("http://192.168.5.20:8787/mcp#a", .decorated)
        expect("http://192.168.5.20:8787/sdcard", .malformed)
        expect("   ", .malformed)
        expect("ftp://192.168.5.20/mcp", .malformed)
        precondition(MtToken.normalize(" abc ") == "abc")
        precondition(MtToken.normalize("has space") == nil)
        precondition(MtToken.normalize("") == nil)
    }

    static func expect(_ raw: String, _ problem: MtAddressProblem) {
        guard case .failure(let got) = MtAddress.parse(raw) else {
            preconditionFailure("accepted \(raw)")
        }
        precondition(got == problem, raw)
    }

    static func phones() {
        precondition(MtPhoneKey.resolve(serial: "ABC", remembered: "OTHER") == "ABC")
        precondition(MtPhoneKey.resolve(serial: nil, remembered: "OTHER") == "OTHER")
        precondition(MtPhoneKey.resolve(serial: "  ", remembered: nil) == nil)
        precondition(MtPhoneKey.resolve(serial: "不是序列号", remembered: "OK") == "OK")
        precondition(MtPhoneKey.resolve(serial: nil, remembered: nil) == nil)
    }

    static func snippets() {
        let both = MtClientSnippet.json(stationEndpoint: "http://127.0.0.1:18765/mcp", stationToken: "station-secret",
                                        mtEndpoint: "http://192.168.1.8:8787/mcp", mtToken: "mt-secret")!
        let parsed = try! JSONSerialization.jsonObject(with: Data(both.utf8)) as! [String: Any]
        let servers = parsed["mcpServers"] as! [String: Any]
        precondition(Set(servers.keys) == ["phonestation", "mt"])
        precondition(!both.contains("\"tools\""))
        let mt = servers["mt"] as! [String: Any]
        precondition(mt["url"] as? String == "http://192.168.1.8:8787/mcp")
        precondition((mt["headers"] as? [String: Any])?["Authorization"] as? String == "Bearer mt-secret")
        let station = servers["phonestation"] as! [String: Any]
        precondition((station["headers"] as? [String: Any])?["Authorization"] as? String == "Bearer station-secret")
        let open = MtClientSnippet.json(stationEndpoint: "http://127.0.0.1:18765/mcp", stationToken: "",
                                        mtEndpoint: "http://192.168.1.8:8787/mcp", mtToken: "")!
        precondition(!open.contains("Authorization"))
        precondition(MtClientSnippet.json(stationEndpoint: " ", stationToken: "x", mtEndpoint: "", mtToken: "y") == nil)
        let stationOnly = MtClientSnippet.station(endpoint: "http://127.0.0.1:18765/mcp", token: "station-secret")!
        let stationServers = (try! JSONSerialization.jsonObject(with: Data(stationOnly.utf8)) as! [String: Any])["mcpServers"] as! [String: Any]
        precondition(Set(stationServers.keys) == ["phonestation"])
        precondition(stationOnly.contains("Bearer station-secret") && !stationOnly.contains("\"mt\""))
        let mtOnly = MtClientSnippet.mt(endpoint: "http://192.168.1.8:8787/mcp", token: "")!
        let mtServers = (try! JSONSerialization.jsonObject(with: Data(mtOnly.utf8)) as! [String: Any])["mcpServers"] as! [String: Any]
        precondition(Set(mtServers.keys) == ["mt"] && !mtOnly.contains("Authorization"))
        precondition(MtClientSnippet.station(endpoint: " ", token: "x") == nil)
        precondition(MtClientSnippet.mt(endpoint: "", token: "y") == nil)
    }

    @MainActor
    static func savesAndKeepsAddress() async {
        let secrets = MemorySecrets()
        let transport = ReadyTransport()
        let first = open(secrets: secrets, transport: transport)
        defer { first.close() }
        let access = first.access
        access.draftAddress = "http://10.0.0.8:8787/mcp"
        access.draftToken = "keep-me"
        access.save()
        precondition(access.notice == "先识别到这台手机，再保存 MT 地址。")
        precondition(secrets.values.isEmpty)

        access.notePhone(serial: nil, remembered: nil)
        access.draftAddress = "http://10.0.0.8:8787/mcp"
        access.notePhone(serial: "PHONE-A", remembered: nil)
        precondition(access.phoneReady && access.draftAddress == "http://10.0.0.8:8787/mcp")

        access.draftToken = "bad token"
        access.save()
        precondition(access.notice == "这个令牌不能用。")
        precondition(access.savedAddress == nil && secrets.values.isEmpty)

        access.draftAddress = "http://127.0.0.1:8787/mcp"
        access.draftToken = ""
        access.save()
        precondition(access.notice == "这是电脑自己的地址。请粘贴 MT 显示的局域网地址。")

        secrets.failWrite = true
        access.draftAddress = "10.0.0.8:8787"
        access.draftToken = "keep-me"
        access.save()
        precondition(access.notice == "无法写入 Mac 钥匙串。")
        precondition(access.savedAddress == nil)

        secrets.failWrite = false
        access.save()
        await wait(access)
        precondition(access.savedAddress == "http://10.0.0.8:8787/mcp")
        precondition(access.draftToken.isEmpty)
        precondition(secrets.values["PHONE-A"] == "keep-me")
        precondition(access.hasToken)
        precondition(access.phase == .up(tools: 2, more: false))
        let isolated = open(defaults: first.defaults, suite: first.suite, secrets: secrets, transport: transport)
        isolated.access.notePhone(serial: "PHONE-B", remembered: "PHONE-A")
        precondition(isolated.access.savedAddress == nil && !isolated.access.hasToken)

        access.draftToken = ""
        access.save()
        await wait(access)
        precondition(secrets.values["PHONE-A"] == "keep-me")

        transport.mode = .http500
        let again = open(defaults: first.defaults, suite: first.suite, secrets: secrets, transport: transport)
        again.access.notePhone(serial: "PHONE-A", remembered: nil)
        precondition(again.access.savedAddress == "http://10.0.0.8:8787/mcp" && again.access.hasToken && again.access.phase == .idle)
        again.access.check()
        await wait(again.access)
        precondition(again.access.phase == .down(.http(500)) && again.access.savedAddress == "http://10.0.0.8:8787/mcp")

        let board = MemoryPasteboard()
        let copying = open(defaults: first.defaults, suite: first.suite, secrets: secrets, transport: transport, pasteboard: board)
        copying.access.notePhone(serial: "PHONE-A", remembered: nil)
        copying.access.copyAddress()
        precondition(board.text == "http://10.0.0.8:8787/mcp" && !board.concealed)
        copying.access.copyAuthorization()
        precondition(board.concealed && board.text == "Authorization: Bearer keep-me")
        copying.access.copyConfig(stationEndpoint: "http://127.0.0.1:18765/mcp", stationToken: "")
        precondition(board.concealed && board.text.contains("phonestation") && board.text.contains("keep-me"))
        copying.access.copyMtConfig()
        precondition(board.concealed && board.text.contains("\"mt\"") && !board.text.contains("phonestation"))

        copying.access.clearToken()
        precondition(!copying.access.hasToken && copying.access.savedAddress == "http://10.0.0.8:8787/mcp" && secrets.values["PHONE-A"] == nil)
        transport.mode = .up
        copying.access.draftToken = "next"
        copying.access.save()
        await wait(copying.access)
        precondition(secrets.values["PHONE-A"] == "next")
        secrets.failDelete = true
        copying.access.clearAccess()
        precondition(copying.access.notice == "无法写入 Mac 钥匙串。")
        precondition(copying.access.savedAddress == "http://10.0.0.8:8787/mcp")
        secrets.failDelete = false
        copying.access.clearAccess()
        precondition(copying.access.savedAddress == nil && secrets.values["PHONE-A"] == nil && copying.access.phase == .idle)

        let other = open(defaults: first.defaults, suite: first.suite, secrets: secrets, transport: transport)
        other.access.notePhone(serial: "PHONE-B", remembered: "PHONE-A")
        precondition(other.access.savedAddress == nil && !other.access.hasToken)
    }

    @MainActor
    static func probeShape() async {
        let token = "mt-token-value"
        let initBody = json(["jsonrpc": "2.0", "id": 1, "result": ["protocolVersion": "2025-03-26"]])
        let page1 = json(["jsonrpc": "2.0", "id": 2, "result": ["tools": [["name": "a"], ["name": "b"]], "nextCursor": "p2"]])
        let page2 = json(["jsonrpc": "2.0", "id": 3, "result": ["tools": [["name": "c"]]]])
        let script = ScriptTransport([
            .success(MtExchange(status: 200, headers: ["mcp-session-id": "sid"], body: initBody)),
            .success(MtExchange(status: 202, headers: [:], body: Data())),
            .success(MtExchange(status: 200, headers: [:], body: page1)),
            .success(MtExchange(status: 200, headers: [:], body: page2))
        ])
        let held = open(transport: script)
        defer { held.close() }
        let access = held.access
        let secrets = held.secrets
        access.notePhone(serial: "PHONE-A", remembered: nil)
        access.draftAddress = "http://192.168.8.8:8787/mcp"
        access.draftToken = token
        access.save()
        await wait(access)
        precondition(access.phase == .up(tools: 3, more: false))
        precondition(script.seen.count == 4)
        precondition(script.seen[0].headers["Mcp-Session-Id"] == nil)
        precondition(script.seen[0].headers["MCP-Protocol-Version"] == nil)
        precondition(script.seen[0].headers["Authorization"] == "Bearer \(token)")
        precondition(script.seen[2].headers["Mcp-Session-Id"] == "sid")
        precondition(script.seen[2].headers["MCP-Protocol-Version"] == "2025-03-26")
        let last = String(data: script.seen[3].body, encoding: .utf8)!
        precondition(last.contains("p2"))
        for call in script.seen {
            precondition(!call.url.absoluteString.contains(token))
            precondition(!(String(data: call.body, encoding: .utf8) ?? "").contains(token))
        }
        precondition(secrets.values["PHONE-A"] == token)

        let denied = ScriptTransport([.success(MtExchange(status: 401, headers: [:], body: Data()))])
        let deniedHeld = open(transport: denied)
        defer { deniedHeld.close() }
        let rejected = deniedHeld.access
        rejected.notePhone(serial: "PHONE-A", remembered: nil)
        rejected.draftAddress = "http://192.168.8.8:8787"
        rejected.save()
        await wait(rejected)
        precondition(rejected.phase == .down(.rejected) && denied.seen.count == 1)
        precondition(rejected.savedAddress == "http://192.168.8.8:8787/mcp")

        let timed = ScriptTransport([.failure(MtTransportError.timeout)])
        let slowHeld = open(transport: timed)
        defer { slowHeld.close() }
        let slow = slowHeld.access
        slow.notePhone(serial: "PHONE-A", remembered: nil)
        slow.draftAddress = "http://192.168.8.8:8787/mcp"
        slow.save()
        await wait(slow)
        precondition(slow.phase == .down(.timeout) && slow.savedAddress != nil)

        let sseInit = Data("event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"protocolVersion\":\"2025-06-18\"}}\n\n".utf8)
        let sseTools = Data("data: {\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"tools\":[{},{}]}}\n\n".utf8)
        let stream = ScriptTransport([
            .success(MtExchange(status: 200, headers: ["content-type": "text/event-stream"], body: sseInit)),
            .success(MtExchange(status: 202, headers: [:], body: Data())),
            .success(MtExchange(status: 200, headers: ["content-type": "text/event-stream"], body: sseTools))
        ])
        let eventHeld = open(transport: stream)
        defer { eventHeld.close() }
        let events = eventHeld.access
        events.notePhone(serial: "PHONE-A", remembered: nil)
        events.draftAddress = "http://192.168.8.8:8787/mcp"
        events.save()
        await wait(events)
        precondition(events.phase == .up(tools: 2, more: false))
        precondition(stream.seen[2].headers["MCP-Protocol-Version"] == "2025-06-18")
        precondition(stream.seen[2].headers["Mcp-Session-Id"] == nil)

        let rpcDenied = json(["jsonrpc": "2.0", "id": 1, "error": ["code": 401, "message": "no"]])
        let coded = ScriptTransport([.success(MtExchange(status: 200, headers: [:], body: rpcDenied))])
        let codedHeld = open(transport: coded)
        defer { codedHeld.close() }
        let codedAccess = codedHeld.access
        codedAccess.notePhone(serial: "PHONE-A", remembered: nil)
        codedAccess.draftAddress = "http://192.168.8.8:8787/mcp"
        codedAccess.save()
        await wait(codedAccess)
        precondition(codedAccess.phase == .down(.rejected))
    }

    @MainActor
    static func switchDropsInflight() async {
        let transport = SwitchTransport()
        let held = open(transport: transport)
        defer { held.close() }
        let access = held.access
        let secrets = held.secrets
        access.notePhone(serial: "PHONE-A", remembered: nil)
        access.draftAddress = "http://192.168.8.8:8787/mcp"
        access.draftToken = "keep-me"
        transport.onFirst = { access.notePhone(serial: "PHONE-B", remembered: nil) }
        access.save()
        await wait(access)
        precondition(access.phoneReady)
        precondition(access.savedAddress == nil && access.phase == .idle)
        precondition(secrets.values["PHONE-A"] == "keep-me")
        access.notePhone(serial: "PHONE-A", remembered: nil)
        precondition(access.savedAddress == "http://192.168.8.8:8787/mcp" && access.hasToken && access.phase == .idle)
    }

    @MainActor
    static func suggestsAndKeepsFailures() async {
        let up = ReadyTransport()
        let held = open(transport: up)
        defer { held.close() }
        let access = held.access
        access.notePhone(serial: "PHONE-A", remembered: nil)
        access.editAddress("http://10.2.2.2:8787/mcp")
        access.noteLanHost("192.168.1.20")
        precondition(access.draftAddress == "http://10.2.2.2:8787/mcp")

        let fresh = ReadyTransport()
        let suggested = open(transport: fresh)
        defer { suggested.close() }
        let fill = suggested.access
        fill.notePhone(serial: "PHONE-A", remembered: nil)
        fill.noteLanHost("192.168.1.20")
        precondition(fill.draftAddress == "http://192.168.1.20:8787/mcp" && fill.savedAddress == nil)
        precondition(fill.showsSuggestionNote && fill.draftSaved == false && fill.checkIsPrimary)
        fill.show()
        await wait(fill)
        precondition(fill.savedAddress == "http://192.168.1.20:8787/mcp")
        precondition(fill.phase == .up(tools: 2, more: false))
        precondition(fill.draftSaved == true && !fill.checkIsPrimary && !fill.showsSuggestionNote)
        fill.hide()

        let down = ReadyTransport()
        down.mode = .http500
        let missed = open(transport: down)
        defer { missed.close() }
        let guess = missed.access
        guess.notePhone(serial: "PHONE-A", remembered: nil)
        guess.noteLanHost("10.0.0.8")
        guess.editAddress("http://192.168.1.20:8790/mcp")
        guess.save()
        await wait(guess)
        precondition(guess.savedAddress == "http://192.168.1.20:8790/mcp")
        precondition(guess.phase == .down(.http(500)))
        precondition(guess.draftSaved == true && guess.checkIsPrimary)
        precondition(guess.lanReplacement == "http://10.0.0.8:8790/mcp")
        guess.useCurrentLanHost()
        await wait(guess)
        precondition(guess.savedAddress == "http://192.168.1.20:8790/mcp")
        precondition(guess.draftAddress == "http://10.0.0.8:8790/mcp")

        let denied = ReadyTransport()
        denied.mode = .http500
        let unsaved = open(transport: denied)
        defer { unsaved.close() }
        let openGuess = unsaved.access
        openGuess.notePhone(serial: "PHONE-A", remembered: nil)
        openGuess.noteLanHost("192.168.1.20")
        openGuess.show()
        await wait(openGuess)
        precondition(openGuess.savedAddress == nil)
        precondition(openGuess.draftAddress == "http://192.168.1.20:8787/mcp")
        precondition(openGuess.phase == .down(.http(500)))
        precondition(!openGuess.showsSuggestionNote && openGuess.draftSaved == false && !openGuess.checkIsPrimary)
        openGuess.editAddress("http://192.168.1.20:8787/mcp")
        precondition(!openGuess.checkIsPrimary && openGuess.draftSaved == false)
        openGuess.editAddress("http://192.168.1.21:8787/mcp")
        precondition(openGuess.checkIsPrimary && openGuess.draftSaved == false)

        let rejectedGuess = ScriptTransport([.success(MtExchange(status: 401, headers: [:], body: Data()))])
        let rejectedHeld = open(transport: rejectedGuess)
        defer { rejectedHeld.close() }
        let rejected = rejectedHeld.access
        rejected.notePhone(serial: "PHONE-A", remembered: nil)
        rejected.noteLanHost("192.168.1.20")
        rejected.show()
        await wait(rejected)
        precondition(rejected.savedAddress == nil && rejected.phase == .down(.rejected) && rejected.tokenOpen)
        precondition(rejected.checkIsPrimary && rejected.draftSaved == false)
    }
}
