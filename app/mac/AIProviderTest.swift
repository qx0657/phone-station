import Foundation

private final class MemoryKeys: AIKeyStorage {
    private var endpoint: URL?
    private var value: String?
    func key(for endpoint: URL) -> String? { endpoint == self.endpoint ? value : nil }
    func replace(_ key: String, for endpoint: URL) { self.endpoint = endpoint; value = key }
    func clear() { value = nil }
}

@main
enum AIProviderTest {
    @MainActor static func main() async throws {
        try configuration()
        let fixture = Process()
        fixture.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        fixture.arguments = ["python3", "lib/fixtures/ai_chat.py"]
        let output = Pipe()
        fixture.standardOutput = output
        try fixture.run()
        defer { fixture.terminate(); fixture.waitUntilExit() }
        let portData = output.fileHandleForReading.availableData
        let port = String(decoding: portData, as: UTF8.self).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        precondition(Int(port) != nil, "fixture port: \(port)")
        func client(_ model: String, key: String = "", timeout: TimeInterval = 8) -> AIChatClient {
            let provider = AIProvider(address: "http://127.0.0.1:\(port)/v1/", model: model)!
            return AIChatClient(provider: provider, key: key, timeout: timeout)
        }

        try await client("ok", key: "fixture-key").testConnection()
        try await client("keyless").testConnection()
        let listed = try await client("ignored", key: "fixture-key").listModels()
        precondition(listed == ["gemma", "llama", "authed"], "models \(listed)")
        let open = try await client("ignored").listModels()
        precondition(open == ["gemma", "llama"], "models \(open)")
        let empty = try await client("ignored", key: "empty-models").listModels()
        precondition(empty.isEmpty, "empty catalog \(empty)")
        await fails(containing: "401") { _ = try await client("ignored", key: "reject-models").listModels() }
        await fails(containing: "invalid api key") { _ = try await client("ignored", key: "reject-models").listModels() }
        await fails(containing: "307") { _ = try await client("ignored", key: "redirect-models").listModels() }
        await fails(containing: "401") { try await client("unauthorized").testConnection() }
        await fails(containing: "invalid api key") { try await client("rejected").testConnection() }
        await fails(containing: "307") { try await client("redirect").testConnection() }
        await fails(containing: StationL10n.text("连接超时，请检查服务后重试。")) {
            try await client("slow", timeout: 0.25).testConnection()
        }
        await fails(containing: "Chat Completions") { try await client("bad-envelope").testConnection() }

        let apps = (0..<34).map { AIAppInfo(label: "应用\($0)", package: "pkg\($0)", system: false) }
        var progress: [Int] = []
        let groups = try await SmartGrouping.suggest(apps, client: client("groups")) { progress.append($0) }
        precondition(progress == [32, 34])
        precondition(groups == [AIAppGroup(name: "常用工具", packages: ["pkg0", "pkg31", "pkg32", "pkg33"])])
        await fails(containing: "JSON") { _ = try await SmartGrouping.suggest(apps, client: client("bad-content")) { _ in } }

        let photos = (1...4).map { AIThumbnail(id: "p\($0)", data: Data("fixture pixels".utf8), mime: "image/jpeg") }
        let suggestions = try await VisualReview.suggest(photos, client: client("photos"))
        precondition(suggestions.count == 2 && suggestions[0].kind == .similar && suggestions[0].ids == ["p1", "p2"])
        precondition(suggestions[1].kind == .blurry && suggestions[1].ids == ["p4"])
        await fails(containing: "JSON") { _ = try await VisualReview.suggest(photos, client: client("bad-content")) }
        for invalid in [photos + photos, [AIThumbnail(id: "p1", data: Data([1]), mime: "image/gif")],
                        [AIThumbnail(id: "p1", data: Data(repeating: 0, count: 512 * 1024 + 1), mime: "image/jpeg")]] {
            do { _ = try client("photos").request(text: "review", images: invalid); preconditionFailure("invalid images accepted") }
            catch is AIError {}
        }
        print("AIProviderTest ok")
    }

    @MainActor private static func configuration() throws {
        for bad in ["http://example.com", "https://user:pw@example.com", "https://example.com/v1?q=x", "https://example.com/#frag"] {
            precondition(AIProvider(address: bad, model: "chat") == nil)
        }
        precondition(AIProvider(address: "https://example.com", model: " ") == nil)
        let stripped = AIProvider(address: "https://example.com/v1/chat/completions/", model: "chat")!
        precondition(stripped.baseURL.absoluteString == "https://example.com/v1")
        precondition(stripped.modelsURL.absoluteString == "https://example.com/v1/models")
        let loopback = AIProvider(address: "http://127.0.0.1:8317/v1/chat/completions", model: "grok-4.7")!
        precondition(loopback.modelsURL.absoluteString == "http://127.0.0.1:8317/v1/models")
        precondition(AIProvider.normalizedBaseURL(from: " http://localhost:11434/v1/chat/completions ")?.absoluteString == "http://localhost:11434/v1")
        precondition(AIProvider.normalizedBaseURL(from: "http://192.168.0.1/v1") == nil)
        let catalog = Data(#"{"data":[{"id":" b "},{"id":""},{"id":"b"},{"id":"a"},{"id":"b"},{"name":"x"},{"id":"   "}]}"#.utf8)
        precondition(AIModelCatalog.ids(in: catalog) == ["b", "a"])
        precondition(AIModelCatalog.ids(in: Data("{}".utf8)).isEmpty)
        precondition(AIModelCatalog.ids(in: Data("[]".utf8)).isEmpty)
        let bare = AIChatClient(provider: loopback, key: "").modelsRequest()
        precondition(bare.httpMethod == "GET" && bare.url == loopback.modelsURL)
        precondition(bare.value(forHTTPHeaderField: "Authorization") == nil)
        let authed = AIChatClient(provider: loopback, key: "fixture-key").modelsRequest()
        precondition(authed.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key")
        precondition(authed.url?.absoluteString.contains("fixture-key") != true)
        let suite = "AIProviderTest.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = MemoryKeys()
        let legacy = "https://example.com/vision/v1/chat/completions"
        defaults.set(legacy, forKey: "photoProviderAddress")
        defaults.set("vision", forKey: "photoProviderModel")
        keys.replace("old-key", for: URL(string: legacy)!)
        let store = AIProviderStore(defaults: defaults, keys: keys)
        precondition(store.hasKey && store.active?.endpoint.absoluteString == legacy)
        let old = store.active!
        precondition(old.baseURL.absoluteString == "https://example.com/vision/v1")
        let ollama = AIProvider(address: AIPreset.ollama.fields.address, model: AIPreset.ollama.fields.model, name: "本机")!
        let unsigned = try store.client(for: ollama).request(text: "draft")
        precondition(unsigned.value(forHTTPHeaderField: "Authorization") == nil)
        try store.save(ollama, replacement: "")
        precondition(!store.hasKey && store.active == ollama && keys.key(for: old.endpoint) == nil)
        try store.save(ollama, replacement: "fixture-key")
        try store.save(ollama, replacement: "")
        let restored = AIProviderStore(defaults: defaults, keys: keys)
        precondition(restored.saved == ollama && restored.hasKey && restored.saved?.name == "本机")
        let authorized = try restored.client(for: ollama).request(text: "test")
        precondition(authorized.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key")
        let savedList = try restored.listingClient(address: AIPreset.ollama.fields.address, replacement: "")!
        precondition(savedList.modelsRequest().value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key")
        let typedList = try restored.listingClient(address: "https://example.com/v1/chat/completions", replacement: "fixture-key")!
        precondition(typedList.provider.modelsURL.absoluteString == "https://example.com/v1/models")
        precondition(typedList.modelsRequest().value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key")
        let openList = try restored.listingClient(address: "https://example.com/v1", replacement: "")!
        precondition(openList.modelsRequest().value(forHTTPHeaderField: "Authorization") == nil)
        let rejectedList = try restored.listingClient(address: "http://example.com/v1", replacement: "")
        precondition(rejectedList == nil)
        precondition(!String(describing: defaults.persistentDomain(forName: suite)).contains("fixture-key"))
        try restored.clearKey()
        precondition(!restored.hasKey && restored.active != nil)
        let remote = AIProvider(address: AIPreset.openAI.fields.address, model: "chat")!
        try restored.save(remote, replacement: "")
        precondition(restored.active == nil)
        do { _ = try restored.client(for: remote); preconditionFailure("missing required key") } catch is AIError {}
        try restored.forget()
        precondition(restored.saved == nil && restored.active == nil)
    }

    private static func fails(containing expected: String, _ operation: () async throws -> Void) async {
        do { try await operation(); preconditionFailure("expected \(expected)") }
        catch { precondition(error.localizedDescription.contains(expected), "unexpected error: \(error)") }
    }
}
