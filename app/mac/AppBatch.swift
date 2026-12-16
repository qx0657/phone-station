import Foundation

struct AppBatchItem: Equatable, Sendable {
    var package: String
    var label: String
    var system: Bool
    var enabled: Bool?
    var updated: Bool
    var guardReason: String

    var frozen: Bool { enabled == false }
}

enum AppBatchAction: Equatable, Sendable {
    case freeze, unfreeze, stop, clear, uninstall, uninstallUpdates

    var needsShell: Bool {
        switch self {
        case .freeze, .unfreeze, .stop, .clear: return true
        case .uninstall, .uninstallUpdates: return false
        }
    }
}

struct AppBatchPlan: Equatable, Sendable {
    var action: AppBatchAction
    var targets: [AppBatchItem]
    var skipped: [AppBatchItem]
    var title: String
    var impact: String
    var confirms: Bool
    var blockedReason: String?

    var skippedLabels: [String] { skipped.map(\.label) }

    var emptyNotice: String {
        if skipped.isEmpty {
            switch action {
            case .freeze: return "没有可以冻结的应用"
            case .unfreeze: return "没有可以解冻的应用"
            case .stop: return "没有可以停止的应用"
            case .clear: return "没有可以清除数据的应用"
            case .uninstall, .uninstallUpdates: return "没有可以卸载的应用"
            }
        }
        let line = "已跳过关键应用：\(skippedLabels.joined(separator: "、"))。"
        if skipped.count == 1, !skipped[0].guardReason.isEmpty { return line + skipped[0].guardReason }
        return line
    }
}

struct AppBatchUpdateRun: Equatable, Sendable {
    var done: Int
    var stopped: String?
}

/// 多选时一次确认，再按可见顺序处理。打开不在这里。关键包跳过并点名。
@MainActor
enum AppBatch {
    static func plan(clicked: AppBatchItem, selected: Set<String>, visible: [AppBatchItem],
                     action: AppBatchAction, shellReady: Bool, shellReason: String) -> AppBatchPlan {
        var targets: [AppBatchItem] = []
        var skipped: [AppBatchItem] = []
        for item in candidates(clicked: clicked, selected: selected, visible: visible) {
            if !item.guardReason.isEmpty {
                skipped.append(item)
            } else if accepts(item, action) {
                targets.append(item)
            }
        }
        let blocked = action.needsShell && !shellReady && !targets.isEmpty
            ? (shellReason.isEmpty ? "需要已授权的 Shizuku" : shellReason) : nil
        let count = targets.count
        let confirms = blocked == nil && count > 0 && (action != .unfreeze || count > 1)
        return AppBatchPlan(action: action, targets: targets, skipped: skipped,
                             title: title(action, count: count),
                             impact: impact(action, count: count, shellReady: shellReady),
                             confirms: confirms, blockedReason: blocked)
    }

    static func candidates(clicked: AppBatchItem, selected: Set<String>, visible: [AppBatchItem]) -> [AppBatchItem] {
        if selected.contains(clicked.package) {
            let ordered = visible.filter { selected.contains($0.package) }
            if !ordered.isEmpty { return ordered }
        }
        return [clicked]
    }

    static func title(_ action: AppBatchAction, count: Int) -> String {
        guard count > 1 else {
            switch action {
            case .freeze: return "冻结应用？"
            case .unfreeze: return "解冻应用？"
            case .stop: return "强行停止？"
            case .clear: return "清除数据？"
            case .uninstall: return "卸载应用？"
            case .uninstallUpdates: return "卸载更新？"
            }
        }
        let n = String(count)
        switch action {
        case .freeze: return "冻结这 \(n) 个应用？"
        case .unfreeze: return "解冻这 \(n) 个应用？"
        case .stop: return "强行停止这 \(n) 个应用？"
        case .clear: return "清除这 \(n) 个应用的数据？"
        case .uninstall: return "卸载这 \(n) 个应用？"
        case .uninstallUpdates: return "卸载这 \(n) 个应用的更新？"
        }
    }

    static func impact(_ action: AppBatchAction, count: Int, shellReady: Bool) -> String {
        if count > 1 {
            switch action {
            case .freeze: return "这 \(count) 个应用会停用，之后可以再解冻。"
            case .unfreeze: return "这 \(count) 个应用会恢复使用。"
            case .stop: return "这 \(count) 个应用会立刻停止。"
            case .clear: return "这 \(count) 个应用的数据会被清掉，不能恢复。"
            case .uninstall: return AppUninstall.confirmImpact(direct: shellReady, count: count)
            case .uninstallUpdates: return "只卸掉这 \(count) 个系统应用的更新，保留系统版本。"
            }
        }
        switch action {
        case .freeze: return "此应用会停用，之后可以再解冻。"
        case .unfreeze: return "此应用会恢复使用。"
        case .stop: return "此应用会立刻停止。"
        case .clear: return "此应用的数据会被清掉，不能恢复。"
        case .uninstall: return AppUninstall.confirmImpact(direct: shellReady, count: 1)
        case .uninstallUpdates: return "只卸掉系统应用的更新，保留系统版本。"
        }
    }

    static func isWaiting(_ impact: String) -> Bool {
        impact.contains("还在等确认") || impact.contains("还没有卸载")
    }

    static func appendSkipped(_ text: String, _ skipped: [String]) -> String {
        guard !skipped.isEmpty else { return text }
        let line = "已跳过关键应用：\(skipped.joined(separator: "、"))。"
        return text.isEmpty ? line : text + line
    }

    static func outcome(action: AppBatchAction, done: Int, singleImpact: String? = nil,
                        firstError: String?, skipped: [String]) -> String {
        var parts: [String] = []
        if done > 0 {
            if done == 1, let singleImpact, !singleImpact.isEmpty, firstError == nil {
                parts.append(singleImpact)
            } else {
                parts.append(doneLine(action, done))
            }
        }
        if let firstError, !firstError.isEmpty { parts.append(firstError) }
        return appendSkipped(parts.joined(), skipped)
    }

    static func doneLine(_ action: AppBatchAction, _ done: Int) -> String {
        let n = String(done)
        switch action {
        case .freeze: return done == 1 ? "已冻结。" : "已冻结 \(n) 个。"
        case .unfreeze: return done == 1 ? "已解冻。" : "已解冻 \(n) 个。"
        case .stop: return done == 1 ? "已强行停止。" : "已强行停止 \(n) 个。"
        case .clear: return done == 1 ? "已清除数据。" : "已清除 \(n) 个应用的数据。"
        case .uninstall: return done == 1 ? "已卸载。" : "已卸载 \(n) 个。"
        case .uninstallUpdates: return "已卸载 \(n) 个应用的更新。"
        }
    }

    /// 卸载更新的回执 removed 恒为 false。只在手机还在等确认时停下，避免确认窗叠起来。
    static func runUpdates(_ packages: [String], _ step: (String) async throws -> String) async -> AppBatchUpdateRun {
        var done = 0
        for package in packages {
            let impact: String
            do { impact = try await step(package) } catch {
                return AppBatchUpdateRun(done: done, stopped: error.localizedDescription)
            }
            if isWaiting(impact) { return AppBatchUpdateRun(done: done, stopped: impact) }
            done += 1
        }
        return AppBatchUpdateRun(done: done, stopped: nil)
    }

    static func updateNotice(done: Int, stopped: String?, skipped: [String]) -> String {
        var parts: [String] = []
        if done > 0 { parts.append("已卸载 \(done) 个应用的更新。") }
        if let stopped, !stopped.isEmpty { parts.append(stopped) }
        return appendSkipped(parts.joined(), skipped)
    }

    private static func accepts(_ item: AppBatchItem, _ action: AppBatchAction) -> Bool {
        switch action {
        case .freeze: return !item.frozen
        case .unfreeze: return item.frozen
        case .stop, .clear: return true
        case .uninstall: return !item.system
        case .uninstallUpdates: return item.system && item.updated
        }
    }
}
