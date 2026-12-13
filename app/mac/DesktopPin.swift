import Foundation

/// 把非空分组逐个放到桌面。下一组要等上一组更新完成，或确认结束。
@MainActor
enum DesktopPin {
    struct Reply: Equatable, Sendable {
        var state: String
        var proceed: Bool
        var clicked: Bool
        var kept: Int
        var total: Int
    }

    struct Outcome: Equatable, Sendable {
        var name: String
        var reply: Reply?
    }

    struct Line: Equatable {
        var template: String
        var arguments: [String]
    }

    static func targets(_ names: [String], _ members: [String: [String]]) -> [String] {
        names.filter { $0 != "未分组" && !(members[$0] ?? []).isEmpty }
    }

    static func run(_ names: [String], _ members: [String: [String]],
                    progress: (Int, Int) -> Void,
                    pin: (String) async throws -> Reply) async throws -> [Outcome] {
        let chosen = targets(names, members)
        var outcomes: [Outcome] = []
        for (offset, name) in chosen.enumerated() {
            progress(offset + 1, chosen.count)
            let reply = try await pin(name)
            outcomes.append(Outcome(name: name, reply: reply))
            if !reply.proceed {
                for rest in chosen.dropFirst(offset + 1) {
                    outcomes.append(Outcome(name: rest, reply: nil))
                }
                break
            }
        }
        return outcomes
    }

    static func lines(_ outcomes: [Outcome]) -> [Line] {
        if outcomes.isEmpty {
            return [Line(template: "没有可以放到桌面的分组。", arguments: [])]
        }
        let sent = outcomes.filter { $0.reply != nil }
        let unsent = outcomes.filter { $0.reply == nil }.map(\.name)
        var parts: [Line] = []
        let placed = !sent.isEmpty && sent.allSatisfy { item in
            item.reply?.state == "updated" || item.reply?.state == "added"
        }
        if placed && unsent.isEmpty {
            let clicked = sent.contains { $0.reply?.clicked == true }
            parts.append(Line(template: clicked ? "已自动点了添加。" : "全部分组已在桌面。", arguments: []))
        }
        let tap = sent.filter { $0.reply?.state == "requested" && $0.reply?.proceed == false }.map(\.name)
        if !tap.isEmpty {
            parts.append(Line(template: "请在手机上点添加：{0}。", arguments: [tap.joined(separator: "、")]))
        }
        if !unsent.isEmpty {
            parts.append(Line(template: "还没发送：{0}。", arguments: [unsent.joined(separator: "、")]))
        }
        let missed = sent.filter { $0.reply?.state == "requested" && $0.reply?.proceed == true }.map(\.name)
        if !missed.isEmpty {
            parts.append(Line(template: "没有留在桌面：{0}。", arguments: [missed.joined(separator: "、")]))
        }
        for item in sent {
            guard let reply = item.reply, reply.kept < reply.total else { continue }
            parts.append(Line(template: "{0} 放进了 {1}/{2} 个应用。",
                              arguments: [item.name, String(reply.kept), String(reply.total)]))
        }
        return parts.isEmpty ? [Line(template: "没有可以放到桌面的分组。", arguments: [])] : parts
    }

    static func summary(_ outcomes: [Outcome]) -> String {
        lines(outcomes).map(render).joined()
    }

    private static func render(_ line: Line) -> String {
        var text = line.template
        for (index, argument) in line.arguments.enumerated() {
            text = text.replacingOccurrences(of: "{\(index)}", with: argument)
        }
        return text
    }
}
