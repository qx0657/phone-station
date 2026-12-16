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

        func item(_ package: String, _ label: String, system: Bool = false, enabled: Bool? = true,
                  updated: Bool = false, guardReason: String = "") -> AppBatchItem {
            AppBatchItem(package: package, label: label, system: system, enabled: enabled, updated: updated, guardReason: guardReason)
        }
        let alpha = item("a.one", "甲")
        let beta = item("b.two", "乙")
        let gamma = item("c.three", "丙")
        let settings = item("com.android.settings", "设置", system: true, guardReason: "不能操作系统设置")
        let visible = [alpha, beta, gamma, settings]
        let selected: Set<String> = ["a.one", "b.two", "c.three"]
        let freeze = AppBatch.plan(clicked: alpha, selected: selected, visible: visible, action: .freeze,
                                    shellReady: true, shellReason: "需要已授权的 Shizuku")
        precondition(freeze.targets.map(\.package) == ["a.one", "b.two", "c.three"] && freeze.confirms)
        precondition(freeze.title == "冻结这 3 个应用？" && freeze.skipped.isEmpty)
        let outside = AppBatch.plan(clicked: gamma, selected: ["a.one", "b.two"], visible: visible, action: .freeze,
                                     shellReady: true, shellReason: "需要已授权的 Shizuku")
        precondition(outside.targets.map(\.package) == ["c.three"] && outside.title == "冻结应用？")
        let critical = AppBatch.plan(clicked: alpha, selected: ["a.one", "b.two", "com.android.settings"], visible: visible,
                                      action: .freeze, shellReady: true, shellReason: "需要已授权的 Shizuku")
        precondition(critical.targets.map(\.package) == ["a.one", "b.two"] && critical.title == "冻结这 2 个应用？")
        precondition(critical.skippedLabels == ["设置"])
        let onlyCritical = AppBatch.plan(clicked: settings, selected: ["com.android.settings"], visible: visible,
                                          action: .stop, shellReady: true, shellReason: "需要已授权的 Shizuku")
        precondition(onlyCritical.targets.isEmpty && !onlyCritical.confirms && onlyCritical.emptyNotice.contains("设置"))
        precondition(onlyCritical.emptyNotice.contains("已跳过关键应用"))
        let blocked = AppBatch.plan(clicked: alpha, selected: selected, visible: visible, action: .freeze,
                                     shellReady: false, shellReason: "需要已授权的 Shizuku")
        precondition(blocked.blockedReason == "需要已授权的 Shizuku" && !blocked.confirms && blocked.targets.count == 3)
        precondition(!AppBatch.outcome(action: .freeze, done: 0, firstError: blocked.blockedReason, skipped: []).contains("已冻结"))
        for action in [AppBatchAction.freeze, .stop, .clear] {
            let denied = AppBatch.plan(clicked: alpha, selected: selected, visible: visible, action: action,
                                        shellReady: false, shellReason: "需要已授权的 Shizuku")
            precondition(denied.blockedReason == "需要已授权的 Shizuku" && !denied.confirms, "\(action)")
        }
        let frozenVisible = [item("a.one", "甲", enabled: false), item("b.two", "乙", enabled: false), item("c.three", "丙", enabled: false)]
        let deniedUnfreeze = AppBatch.plan(clicked: frozenVisible[0], selected: selected, visible: frozenVisible,
                                            action: .unfreeze, shellReady: false, shellReason: "需要已授权的 Shizuku")
        precondition(deniedUnfreeze.blockedReason == "需要已授权的 Shizuku" && !deniedUnfreeze.confirms && deniedUnfreeze.targets.count == 3)
        let frozen = item("a.one", "甲", enabled: false)
        let oneUnfreeze = AppBatch.plan(clicked: frozen, selected: [], visible: [frozen], action: .unfreeze,
                                         shellReady: true, shellReason: "需要已授权的 Shizuku")
        precondition(!oneUnfreeze.confirms && oneUnfreeze.targets.count == 1 && oneUnfreeze.blockedReason == nil)
        let manyFrozen = [item("a.one", "甲", enabled: false), item("b.two", "乙", enabled: false)]
        let multiUnfreeze = AppBatch.plan(clicked: manyFrozen[0], selected: ["a.one", "b.two"], visible: manyFrozen,
                                           action: .unfreeze, shellReady: true, shellReason: "需要已授权的 Shizuku")
        precondition(multiUnfreeze.confirms && multiUnfreeze.title == "解冻这 2 个应用？")
        let failed = AppBatch.outcome(action: .freeze, done: 0, firstError: "需要已授权的 Shizuku", skipped: ["设置"])
        precondition(failed == "需要已授权的 Shizuku已跳过关键应用：设置。" && !failed.contains("已冻结。"))
        let partialFreeze = AppBatch.outcome(action: .freeze, done: 2, firstError: "没冻住。", skipped: ["设置"])
        precondition(partialFreeze == "已冻结 2 个。没冻住。已跳过关键应用：设置。")
        var updateCalls: [String] = []
        let waitingUpdate = await AppBatch.runUpdates(["设置", "系统界面"]) { name in
            updateCalls.append(name)
            return "已打开系统确认，还没有卸载更新。"
        }
        precondition(updateCalls == ["设置"] && waitingUpdate.done == 0)
        precondition(waitingUpdate.stopped == "已打开系统确认，还没有卸载更新。")
        let enhancedUpdate = await AppBatch.runUpdates(["甲", "乙"]) { _ in "增强模式已卸载更新。" }
        precondition(enhancedUpdate.done == 2 && enhancedUpdate.stopped == nil)
        precondition(AppBatch.updateNotice(done: 2, stopped: nil, skipped: ["设置"]) == "已卸载 2 个应用的更新。已跳过关键应用：设置。")
        precondition(!AppBatch.updateNotice(done: 0, stopped: "手机还在等确认。", skipped: []).contains("已卸载"))
        print("AppUninstallTest ok")
    }
}
