import Foundation

@main
enum OperationEnvelopeTest {
    static func main() {
        let root: URL
        if let env = ProcessInfo.processInfo.environment["PHONE_TEST_ROOT"], !env.isEmpty {
            root = URL(fileURLWithPath: env)
        } else {
            root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        }
        let file = root.appendingPathComponent("lib/android/testdata/operation-contract.json")
        let data = try! Data(contentsOf: file)
        let document = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(Set(document.keys) == ["schema", "cases"])
        precondition(document["schema"] as? Int == 1)
        let cases = document["cases"] as! [[String: Any]]
        let required: Set<String> = [
            "clean-interrupt-two", "clean-duplicate-packages", "clean-old-receipt",
            "install-exit-zero", "install-exit-nonzero", "install-empty", "install-null-timeout",
            "install-zero-timeout", "install-bool-exit", "tool-error-unsupported",
            "rpc-error-unsupported", "move-trash-lost", "unknown-response-code",
            "gallery-version-rejected", "audit-c-control-deadline", "malformed-reply"
        ]
        let keys: Set<String> = ["id", "tool", "inputText", "replyText", "phase", "expectedLayer", "expectedState", "expectedCode", "expectedDispatches"]
        var seen = Set<String>()
        for item in cases {
            precondition(Set(item.keys) == keys, "\(item["id"] ?? "")")
            let id = item["id"] as! String
            precondition(seen.insert(id).inserted)
            let reply = item["replyText"] as? String
            let verdict = ClipboardRPC.classify(tool: item["tool"] as! String, phase: item["phase"] as! String, input: item["inputText"] as! String, reply: reply)
            precondition(verdict.layer == (item["expectedLayer"] as? String), "\(id) layer \(verdict.layer ?? "nil")")
            precondition(verdict.state == item["expectedState"] as? String, "\(id) state \(verdict.state)")
            precondition(verdict.code == (item["expectedCode"] as? String), "\(id) code \(verdict.code ?? "nil")")
            precondition(verdict.dispatches == item["expectedDispatches"] as? Int, "\(id) dispatches \(verdict.dispatches)")
            precondition(verdict.bytes == (reply?.utf8.count ?? 0), "\(id) bytes")
            if item["expectedState"] as? String != "completed" {
                precondition(!verdict.completed, id)
            }
        }
        precondition(seen == required)

        let plain = ClipboardRPC.classify(tool: "storage_clean", phase: "replied", input: "{}", reply: "{\"content\":[{\"type\":\"text\",\"text\":\"没有这个文件\"}],\"isError\":true}")
        precondition(plain.layer == "tool" && plain.state == "rejected" && plain.code == nil && plain.message == "没有这个文件" && !plain.completed)
        let missing = ClipboardRPC.classify(tool: "app_install", phase: "replied", input: "{}", reply: "{\"content\":[],\"isError\":true}")
        precondition(missing.code == "badReply" && !missing.completed)
        let broken = ClipboardRPC.classify(tool: "app_install", phase: "replied", input: "{}", reply: "{")
        precondition(broken.code == "badReply" && !broken.completed)
        let albums = ClipboardRPC.classify(tool: "media_albums", phase: "replied", input: "{}", reply: "{\"albums\":[]}")
        precondition(albums.completed && albums.code == nil)
        let ping = ClipboardRPC.classify(tool: "meta.ping", phase: "replied", input: "{}", reply: "{}")
        precondition(ping.completed && ping.code == nil)
        for sample in ["{\"exitCode\":0.0,\"timedOut\":false}", "{\"exitCode\":1e1,\"timedOut\":false}", "{\"exitCode\":\"0\",\"timedOut\":false}", "{\"exitCode\":0,\"timedOut\":false}x"] {
            let got = ClipboardRPC.classify(tool: "app_install", phase: "replied", input: "{}", reply: sample)
            precondition(got.code == "badReply" && !got.completed, sample)
        }
        let spaced = ClipboardRPC.classify(tool: "app_install", phase: "replied", input: "{}", reply: "{\"exitCode\":0,\"timedOut\":false} ")
        precondition(spaced.completed)

        let tool = ClipboardRPC.failure(fromToolText: "{\"error\":\"不支持\",\"code\":\"unsupported\"}")
        let rpc = ClipboardRPC.Failure(message: "Method not found", code: "unsupported", layer: .rpc, rawCode: "unsupported", fromTool: false)
        precondition(tool.fromTool && tool.layer == .tool && tool.rawCode == "unsupported")
        precondition(!rpc.fromTool && rpc.layer == .rpc && rpc.code == "unsupported")
        let old = ClipboardRPC.Failure(message: "还没发出")
        precondition(old.code == nil && old.rawCode == nil && old.fromTool == false && old.layer == .local)
        let withCode = ClipboardRPC.Failure(message: "没有这个工具", code: "unknown_tool")
        precondition(withCode.code == "unknown_tool" && withCode.fromTool == false)
        let unknown = ClipboardRPC.failure(fromToolText: "{\"error\":\"Nope\",\"code\":\"totally_new\"}")
        precondition(unknown.rawCode == "totally_new" && unknown.message == "请更新手机工位后重试" && unknown.fromTool)
        let chinese = ClipboardRPC.failure(fromToolText: "{\"error\":\"未见过\",\"code\":\"totally_new\"}")
        precondition(chinese.message == "未见过" && chinese.rawCode == "totally_new")
        print("OperationEnvelopeTest ok")
    }
}
