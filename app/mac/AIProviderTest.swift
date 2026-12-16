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

        try await grouping(client: client("groups"), failing: client("rejected"), naming: client("ai-group"))
        let unknown = AIAppInfo(label: "未知", package: "pkg0", system: false)
        await fails(containing: "JSON") { _ = try await SmartGrouping.classify([unknown], client: client("bad-content")) }
        let bounded = [
            AIAppInfo(label: "甲", package: "pkg0", system: false),
            AIAppInfo(label: "乙", package: "pkg1", system: false),
        ]
        let labels = try await SmartGrouping.classify(bounded, client: client("groups"))
        precondition(labels["pkg0"] == .tools && labels["pkg1"] == .tools, "in-batch packages stay")
        precondition(labels["pkg32"] == nil && labels["not.installed"] == nil && labels.count == 2,
                     "out-of-range suggestion ids are omitted")
        let manualSuite = "PhoneStation.Manual.\(UUID())"
        let manualDefaults = UserDefaults(suiteName: manualSuite)!
        defer { manualDefaults.removePersistentDomain(forName: manualSuite) }
        manualDefaults.set(["工具": [String]()], forKey: "phoneAppGroups")
        let manual = AppGroups(defaults: manualDefaults)
        manual.move(["pkg0"], to: "工具")
        precondition(manual.members["工具"] == ["pkg0"], "manual grouping works when the model is not used")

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

    @MainActor private static func grouping(client: AIChatClient, failing: AIChatClient, naming: AIChatClient) async throws {
        func app(_ package: String, _ label: String, system: Bool = false) -> AIAppInfo {
            AIAppInfo(label: label, package: package, system: system)
        }
        let suite = "PhoneStation.Grouping.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = ["工作": ["manual"], "工具": ["old.tool"]]
        defaults.set(original, forKey: "phoneAppGroups")
        defaults.set(["工作"], forKey: "phoneAppGroupsPinned")
        let groups = AppGroups(defaults: defaults)
        let local = app("com.tencent.mm", "京东")
        let alias = app("vendor.read", "微信读书")
        let unknown = (0..<34).map { app("pkg\($0)", "陌生\($0)") }
        let apps = [local, alias, app("android", "系统", system: true), app("manual", "微信")] + unknown
        precondition(AppCategory.local(local) == .social && AppCategory.local(alias) == .reading)
        precondition(AppCategory.local(app("com.tencent.mm.mini", "微信小工具")) == nil)
        precondition(AppCategory.local(app("com.MobileTicket", "App")) == .travel)
        precondition(AppCategory.local(app("com.niksoftware.snapseed", "App")) == .photography)
        precondition(AppCategory.local(app("com.mt.mtxx.mtxx", "美图秀秀")) == .photography)
        precondition(AppCategory.local(app("com.ss.android.ugc.aweme.lite", "其他")) == .video)
        precondition(AppCategory.local(app("com.dragon.read", "番茄免费小说")) == .reading)
        precondition(AppCategory.local(app("com.tencent.mm", "微信", system: true)) == nil)
        precondition(AppCategory.allCases.map(\.rawValue) == [
            "社交通讯", "人工智能", "购物", "支付理财", "出行地图", "美食生活", "视频", "音乐音频", "阅读资讯", "效率笔记", "工具", "游戏", "摄影图像"
        ])
        let stay: [(String, String, AppCategory)] = [
            ("com.lemon.lv", "剪映", .video),
            ("com.mt.mtxx.mtxx", "美图秀秀", .photography),
            ("com.niksoftware.snapseed", "Snapseed", .photography),
            ("com.adobe.lrmobile", "Lightroom", .photography),
            ("com.vsco.cam", "VSCO", .photography),
            ("com.eg.android.AlipayGphone", "支付宝", .finance),
            ("com.tencent.mm", "微信", .social),
            ("com.tencent.mobileqq", "QQ", .social),
            ("cn.wps.moffice_eng", "WPS", .tools),
        ]
        for item in stay { precondition(AppCategory.local(app(item.0, item.1)) == item.2, item.1) }
        let aiPackages = [
            "com.larus.nova", "com.aliyun.tongyi", "com.baidu.newapp", "com.moonshot.kimichat", "com.deepseek.chat",
            "com.zhipuai.qingyan", "com.tencent.hunyuan.app.chat", "com.iflytek.spark", "com.singularity.tiangong",
            "com.xproducer.yingshiai", "com.bytedance.dreamina", "com.lemon.dreamina", "kling.ai.video.chat",
            "com.qihoo.namiso", "com.metaso", "com.openai.chatgpt", "com.anthropic.claude", "com.google.android.apps.bard",
            "com.microsoft.copilot", "ai.perplexity.app.android", "com.poe.android", "ai.x.grok", "ai.x.grok.bot", "ai.character.app",
        ]
        for package in aiPackages { precondition(AppCategory.local(app(package, "App")) == .ai, package) }
        let aiLabels = [
            "豆包", "通义千问", "文心一言", "文小言", "Kimi", "DeepSeek", "智谱清言", "腾讯元宝", "讯飞星火", "天工",
            "海螺 AI", "海螺AI", "即梦", "即梦AI", "Dreamina", "可灵", "可灵AI", "纳米 AI 搜索", "纳米AI搜索",
            "秘塔 AI 搜索", "秘塔AI搜索", "ChatGPT", "Claude", "Gemini", "Microsoft Copilot", "Perplexity", "Poe",
            "Grok", "Grok Bot", "Grokbot", "WorkBuddy", "Character.AI", "Character AI",
        ]
        for label in aiLabels { precondition(AppCategory.local(app("vendor.\(label)", " \(label) ")) == .ai, label) }
        for label in ["AI", "智能", "助手", "GPT", "智能家居", "美图", "ChatGPT Plus", "海螺", "纳米", "Copilot", "元宝", "千问"] {
            precondition(AppCategory.local(app("vendor.generic.\(label)", label)) == nil, label)
        }
        precondition(AppCategory.local(app("com.hihonor.voice", "荣耀语音助手", system: true)) == nil)
        precondition(AppCategory.local(app("com.hihonor.yoyo", "YOYO", system: true)) == nil)
        precondition(AppCategory.local(app("vendor.yoyo", "YOYO")) == nil)
        precondition(AppCategory.local(app("vendor.honor", "荣耀语音助手")) == nil)
        precondition(AppCategory.local(app("com.larus.nova", "豆包", system: true)) == nil)
        precondition(AppCategory.local(app("vendor.workbuddy", "WorkBuddy")) == .ai)
        precondition(AppCategory.local(app("vendor.space", "Work Buddy")) == nil)
        precondition(AppCategory.local(app("notion.id", "App")) == .notes)
        precondition(AppCategory.local(app("vendor.notion", "Notion")) == .notes)
        precondition(AppCategory.local(app("com.yinxiang", "印象笔记")) == .notes)
        precondition(AppCategory.local(app("com.youdao.note", "有道云笔记")) == .notes)
        precondition(AppCategory.local(app("md.obsidian", "Obsidian")) == .notes)
        precondition(AppCategory.local(app("com.flomo.app", "flomo")) == .notes)
        precondition(AppCategory.local(app("vendor.flomo", "flomo浮墨笔记")) == .notes)
        precondition(AppCategory.local(app("com.presonus.notionmobile", "Notion: Music Notation & Tab")) == nil)
        precondition(AppCategory.local(app("vendor.random", "随便应用")) == nil)
        var requests: [[String]] = []
        let run = groups.organize(apps) { batch in
            if !requests.isEmpty {
                precondition(groups.members["工具"] == ["old.tool", "pkg0", "pkg31"])
                precondition(groups.progress == .init(processed: 35, total: 37))
            }
            requests.append(batch.map(\.package))
            return try await SmartGrouping.classify(batch, client: client)
        }
        precondition(groups.progress == .init(processed: 3, total: 37))
        precondition(groups.members["社交通讯"] == [local.package] && groups.members["阅读资讯"] == [alias.package])
        await run?.value
        precondition(requests == [Array(unknown[..<32]).map(\.package), Array(unknown[32...]).map(\.package)])
        precondition(groups.members == original.merging([
            "社交通讯": [local.package], "阅读资讯": [alias.package], "工具": ["old.tool", "pkg0", "pkg31", "pkg32", "pkg33"]
        ]) { _, new in new }, "reject unknown names, foreign IDs, ambiguous and unassigned answers")
        precondition(groups.failure.isEmpty && groups.progress == nil)
        let restored = AppGroups(defaults: defaults)
        precondition(restored.canUndo && restored.members == groups.members)
        restored.undo()
        precondition(restored.members == original && restored.pinnedTitle("工作") == "工作")
        let cached = restored.organize(apps) { _ in preconditionFailure("even an ungrouped answer is cached") }
        precondition(cached == nil && restored.members == groups.members)
        let changed = [app("pkg0", "淘宝"), app("pkg31", "新名字"), app("pkg1", "陌生1"), app("pkg34", "新应用")]
        await restored.organize(changed) { batch in
            precondition(batch.map(\.package) == ["pkg31", "pkg34"])
            precondition(!restored.members["工具"]!.contains("pkg31"))
            return ["pkg31": .tools]
        }?.value
        precondition(restored.members["购物"] == ["pkg0"], "local rules override a previous model placement")
        restored.rename("工作", to: "日常")
        precondition(!restored.canUndo && restored.pinnedTitle("日常") == "工作")
        restored.move(["pkg0", "pkg31"], to: "日常")
        precondition(restored.members["日常"] == ["manual", "pkg0", "pkg31"] && restored.members["购物"] == [])
        restored.move(["pkg0"], to: nil)
        restored.dissolve("日常")
        precondition(!restored.members.values.joined().contains("manual") && restored.pinnedTitle("日常") == nil)
        let parked = restored.organize([app("pkg0", "淘宝")]) { _ in preconditionFailure("a manual move to 未分组 stays there") }
        precondition(parked == nil && !restored.members.values.joined().contains("pkg0"))
        precondition(!restored.canName("") && !restored.canName("未分组") && !restored.canName("工具"))

        let beforeFailure = restored.members
        let fresh = (100..<170).map { app("pkg\($0)", "新\($0)") }
        var calls = 0
        await restored.organize([local] + fresh) { batch in
            calls += 1
            if calls == 1 { return [batch[0].package: .games] }
            return try await SmartGrouping.classify(batch, client: failing)
        }?.value
        precondition(calls == 2 && restored.failure.contains("401") && restored.members["游戏"] == ["pkg100"])
        restored.undo()
        precondition(restored.members == beforeFailure)
        calls = 0
        await restored.organize(fresh) { batch in
            calls += 1
            restored.cancel()
            return [batch[0].package: .shopping]
        }?.value
        precondition(calls == 1 && restored.progress == nil && restored.canUndo && restored.members["游戏"] == ["pkg100"])
        restored.undo()
        precondition(restored.members == beforeFailure)

        // A late batch cannot undo a user's move, nor restore the now-invalid undo point.
        await restored.organize([app("pending", "Pending")]) { _ in
            restored.create("手动", packages: ["pending"])
            return ["pending": .games]
        }?.value
        precondition(restored.members["手动"] == ["pending"] && restored.members["游戏"] == nil && !restored.canUndo)

        let named = try await SmartGrouping.classify([
            app("pkg.ai", "未知甲"), app("pkg.other", "未知乙")
        ], client: naming)
        precondition(named == ["pkg.ai": .ai], "an invented model name does not create a group")

        let quietSuite = "PhoneStation.Grouping.Quiet.\(UUID())"
        let quietDefaults = UserDefaults(suiteName: quietSuite)!
        defer { quietDefaults.removePersistentDomain(forName: quietSuite) }
        let quiet = AppGroups(defaults: quietDefaults)
        let quietRun = quiet.organize([app("com.tencent.mm", "微信")]) { _ in preconditionFailure("already local") }
        precondition(quietRun == nil && quiet.members["人工智能"] == nil && quiet.members["社交通讯"] == ["com.tencent.mm"])
        precondition(quiet.summary?.message == "新归入 1 个，本来就在组里 0 个，仍未分组 0 个。")
        let quietAgain = quiet.organize([app("com.tencent.mm", "微信")]) { _ in preconditionFailure("already local") }
        precondition(quietAgain == nil && quiet.summary?.message == "分组已是最新")
        precondition(!quiet.names.contains("人工智能") && !quiet.names.contains("效率笔记"))

        let againSuite = "PhoneStation.Grouping.Again.\(UUID())"
        let againDefaults = UserDefaults(suiteName: againSuite)!
        defer { againDefaults.removePersistentDomain(forName: againSuite) }
        let legacy: [String: [String]] = [
            "工作": ["com.moonshot.kimichat"],
            "工具": ["com.larus.nova", "vendor.spark", "old.tool", "cn.wps.moffice_eng"],
            "视频": ["com.lemon.lv"],
            "摄影图像": ["com.mt.mtxx.mtxx", "com.niksoftware.snapseed", "com.adobe.lrmobile", "com.vsco.cam"],
            "支付理财": ["com.eg.android.AlipayGphone"],
            "社交通讯": ["com.tencent.mm", "com.tencent.mobileqq"],
        ]
        againDefaults.set(legacy, forKey: "phoneAppGroups")
        let again = AppGroups(defaults: againDefaults)
        again.move(["com.openai.chatgpt"], to: nil)
        let againApps = [
            app("com.larus.nova", "豆包"), app("vendor.spark", "讯飞星火"), app("old.tool", "旧工具"),
            app("cn.wps.moffice_eng", "WPS"), app("com.lemon.lv", "剪映"),
            app("com.mt.mtxx.mtxx", "美图秀秀"), app("com.niksoftware.snapseed", "Snapseed"),
            app("com.adobe.lrmobile", "Lightroom"), app("com.vsco.cam", "VSCO"),
            app("com.eg.android.AlipayGphone", "支付宝"), app("com.tencent.mm", "微信"), app("com.tencent.mobileqq", "QQ"),
            app("com.moonshot.kimichat", "Kimi"), app("com.deepseek.chat", "DeepSeek"), app("com.openai.chatgpt", "ChatGPT"),
            app("com.hihonor.yoyo", "YOYO", system: true),
        ]
        let againRun = again.organize(againApps) { _ in preconditionFailure("these apps are already decided") }
        precondition(againRun == nil)
        precondition(again.members["人工智能"] == ["com.deepseek.chat", "com.larus.nova", "vendor.spark"])
        precondition(again.members["工具"] == ["old.tool", "cn.wps.moffice_eng"])
        precondition(again.members["视频"] == ["com.lemon.lv"])
        precondition(again.members["摄影图像"] == ["com.mt.mtxx.mtxx", "com.niksoftware.snapseed", "com.adobe.lrmobile", "com.vsco.cam"])
        precondition(again.members["支付理财"] == ["com.eg.android.AlipayGphone"])
        precondition(again.members["社交通讯"] == ["com.tencent.mm", "com.tencent.mobileqq"])
        precondition(again.members["工作"] == ["com.moonshot.kimichat"])
        precondition(!again.members.values.joined().contains("com.openai.chatgpt"))
        precondition(again.names == ["社交通讯", "人工智能", "支付理财", "视频", "工具", "摄影图像", "工作"])
        precondition(again.summary?.message == "新归入 3 个，本来就在组里 11 个，仍未分组 1 个。")
        precondition(again.summary?.message != "分组已是最新")
        precondition(!again.names.contains("效率笔记"))

        let bareSuite = "PhoneStation.Grouping.Bare.\(UUID())"
        let bareDefaults = UserDefaults(suiteName: bareSuite)!
        defer { bareDefaults.removePersistentDomain(forName: bareSuite) }
        let bare = AppGroups(defaults: bareDefaults)
        let unknownApps = [app("vendor.random", "随便应用"), app("vendor.other", "另一个")]
        let bareRun = bare.organize(unknownApps, modelConfigured: false) { _ in
            preconditionFailure("no model means local rules only")
        }
        precondition(bareRun == nil && bare.members["工具"] == nil)
        precondition(!bare.members.values.joined().contains("vendor.random"))
        precondition(bare.summary?.message == "分组已是最新。其余未分组是因为还没配置模型。")
        let mixedSuite = "PhoneStation.Grouping.Mixed.\(UUID())"
        let mixedDefaults = UserDefaults(suiteName: mixedSuite)!
        defer { mixedDefaults.removePersistentDomain(forName: mixedSuite) }
        let mixed = AppGroups(defaults: mixedDefaults)
        let mixedRun = mixed.organize([app("com.tencent.mm", "微信"), app("vendor.random", "随便应用")], modelConfigured: false) { _ in
            preconditionFailure("no model means local rules only")
        }
        precondition(mixedRun == nil && mixed.members["社交通讯"] == ["com.tencent.mm"] && mixed.members["工具"] == nil)
        precondition(mixed.summary?.message == "新归入 1 个，本来就在组里 0 个，仍未分组 1 个。其余未分组是因为还没配置模型。")

        let holdSuite = "PhoneStation.Grouping.Hold.\(UUID())"
        let holdDefaults = UserDefaults(suiteName: holdSuite)!
        defer { holdDefaults.removePersistentDomain(forName: holdSuite) }
        let hold = AppGroups(defaults: holdDefaults)
        var holdCalls = 0
        let holdRun = hold.organize([app("pkg.hold", "待定")]) { _ in
            holdCalls += 1
            try await Task.sleep(nanoseconds: 20_000_000)
            return [:]
        }
        let holdAgain = hold.organize([app("pkg.hold", "待定")]) { _ in
            preconditionFailure("正在整理时再点，不要重开一轮")
        }
        precondition(holdAgain != nil && hold.progress != nil)
        await holdRun?.value
        precondition(holdCalls == 1 && hold.progress == nil && hold.summary?.message == "分组已是最新")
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
