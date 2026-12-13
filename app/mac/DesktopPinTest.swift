import Foundation

@main
enum DesktopPinTest {
    @MainActor static func main() async throws {
        let members = ["未分组": ["com.loose"], "工作": ["com.work"], "空": [String](), "生活": ["com.life"]]
        precondition(DesktopPin.targets(["未分组", "空", "工作", "生活"], members) == ["工作", "生活"], "skip empty")
        precondition(DesktopPin.targets(["未分组"], ["未分组": ["com.loose"]]) == [], "ungrouped only")

        let gate = Gate()
        let marks = Marks()
        let task = Task { @MainActor in
            try await DesktopPin.run(["未分组", "工作", "空", "生活"], members, progress: { done, total in
                marks.events.append("progress:\(done)/\(total)")
            }) { name in
                marks.events.append("start:\(name)")
                if name == "工作" { await gate.enter() }
                marks.events.append("end:\(name)")
                return DesktopPin.Reply(state: "updated", proceed: true, clicked: false, kept: 1, total: 1)
            }
        }
        var spins = 0
        while marks.events != ["progress:1/2", "start:工作"] {
            await Task.yield()
            spins += 1
            precondition(spins < 1_000, "first group did not start: \(marks.events)")
        }
        precondition(!marks.events.contains("start:生活"), "next group started early")
        await gate.openGate()
        let updated = try await task.value
        precondition(updated.map(\.name) == ["工作", "生活"], "both groups")
        precondition(marks.events == [
            "progress:1/2", "start:工作", "end:工作", "progress:2/2", "start:生活", "end:生活"
        ], "order \(marks.events)")
        precondition(DesktopPin.summary(updated) == "全部分组已在桌面。", DesktopPin.summary(updated))

        var calls: [String] = []
        let waiting = try await DesktopPin.run(["工作", "生活"], members, progress: { _, _ in }) { name in
            calls.append(name)
            return DesktopPin.Reply(state: "requested", proceed: false, clicked: false, kept: 1, total: 1)
        }
        precondition(calls == ["工作"], "stopped before the next request")
        precondition(waiting[1].reply == nil, "second was not sent")
        precondition(DesktopPin.summary(waiting) == "请在手机上点添加：工作。还没发送：生活。", DesktopPin.summary(waiting))

        calls = []
        let finished = try await DesktopPin.run(["工作", "生活"], members, progress: { _, _ in }) { name in
            calls.append(name)
            if name == "工作" {
                return DesktopPin.Reply(state: "requested", proceed: true, clicked: true, kept: 1, total: 3)
            }
            return DesktopPin.Reply(state: "added", proceed: true, clicked: true, kept: 1, total: 1)
        }
        precondition(calls == ["工作", "生活"], "dialog finished before the next group")
        precondition(DesktopPin.summary(finished) == "没有留在桌面：工作。工作 放进了 1/3 个应用。", DesktopPin.summary(finished))

        let tapped = DesktopPin.Reply(state: "added", proceed: true, clicked: true, kept: 2, total: 2)
        precondition(DesktopPin.summary([DesktopPin.Outcome(name: "工作", reply: tapped)]) == "已自动点了添加。")
        precondition(DesktopPin.summary([]) == "没有可以放到桌面的分组。")
        print("DesktopPinTest ok")
    }
}

private actor Gate {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        if open { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            waiters.append(cont)
        }
    }

    func openGate() {
        open = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

private final class Marks {
    var events: [String] = []
}
