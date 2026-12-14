import Foundation

@main
enum AppUninstallTest {
    @MainActor static func main() async throws {
        precondition(AppUninstall.confirmImpact(direct: true, count: 1) == "将直接从这台手机卸载此应用及其数据。")
        precondition(AppUninstall.confirmImpact(direct: false, count: 1) == "下一步在手机的系统弹窗中确认卸载。")
        precondition(AppUninstall.confirmImpact(direct: true, count: 3) == "将直接从这台手机依次卸载这些应用及其数据。")
        precondition(AppUninstall.confirmImpact(direct: false, count: 2) == "下一步在手机的系统弹窗中确认卸载。")

        var calls: [String] = []
        let done = try await AppUninstall.run(["转转", "示例"]) { name in
            calls.append(name)
            return AppUninstall.Reply(removed: true, impact: "已卸载。")
        }
        precondition(calls == ["转转", "示例"], "both removed \(calls)")
        precondition(done.allSatisfy { $0.reply?.removed == true })
        precondition(AppUninstall.notice(done) == "已卸载。")

        calls = []
        let waiting = try await AppUninstall.run(["转转", "示例", "另一个"]) { name in
            calls.append(name)
            if name == "转转" {
                return AppUninstall.Reply(removed: false, impact: "手机还在等确认。")
            }
            return AppUninstall.Reply(removed: true, impact: "已卸载。")
        }
        precondition(calls == ["转转"], "stopped before the next uninstall \(calls)")
        precondition(waiting[1].reply == nil && waiting[2].reply == nil, "later apps were not sent")
        precondition(AppUninstall.notice(waiting) == "手机还在等确认。")

        calls = []
        let partial = try await AppUninstall.run(["转转", "示例", "另一个"]) { name in
            calls.append(name)
            if name == "示例" {
                return AppUninstall.Reply(removed: false, impact: "没有卸掉。")
            }
            return AppUninstall.Reply(removed: true, impact: "已卸载。")
        }
        precondition(calls == ["转转", "示例"], "continued only after a removal \(calls)")
        precondition(partial[2].reply == nil, "third was not sent")
        precondition(AppUninstall.notice(partial) == "已卸载。没有卸掉。")

        let system = try await AppUninstall.run(["示例"]) { _ in
            AppUninstall.Reply(removed: false, impact: "已打开系统确认，还没有卸载。")
        }
        precondition(AppUninstall.notice(system) == "已打开系统确认，还没有卸载。")
        precondition(AppUninstall.notice([]) == "")
        print("AppUninstallTest ok")
    }
}
