import Foundation

/// 一次确认之后按顺序卸载。没卸掉就停，避免系统确认窗叠起来。
@MainActor
enum AppUninstall {
    struct Reply: Equatable, Sendable {
        var removed: Bool
        var impact: String
    }

    struct Outcome: Equatable, Sendable {
        var name: String
        var reply: Reply?
    }

    static func confirmImpact(direct: Bool, count: Int) -> String {
        if count > 1 {
            return direct
                ? "将直接从这台手机依次卸载这些应用及其数据。"
                : "下一步在手机的系统弹窗中确认卸载。"
        }
        return direct
            ? "将直接从这台手机卸载此应用及其数据。"
            : "下一步在手机的系统弹窗中确认卸载。"
    }

    static func run(_ names: [String], _ step: (String) async throws -> Reply) async throws -> [Outcome] {
        var outcomes: [Outcome] = []
        for (offset, name) in names.enumerated() {
            let reply = try await step(name)
            outcomes.append(Outcome(name: name, reply: reply))
            if !reply.removed {
                for rest in names.dropFirst(offset + 1) {
                    outcomes.append(Outcome(name: rest, reply: nil))
                }
                break
            }
        }
        return outcomes
    }

    static func notice(_ outcomes: [Outcome]) -> String {
        let done = outcomes.contains { $0.reply?.removed == true }
        if let stop = outcomes.first(where: { $0.reply != nil && $0.reply?.removed != true })?.reply {
            return done ? "已卸载。" + stop.impact : stop.impact
        }
        return done ? "已卸载。" : ""
    }
}
