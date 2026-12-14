import Foundation

@main
enum InboxSnapshotTest {
    static func main() async {
        refuseMainActorIO()
        await syntheticTenThousand()
        await partialAndIdentity()
        await removedDirectory()
        await reverseAndRepeat()
        await selectionAndKeys()
        print("InboxSnapshotTest ok")
    }

    static func refuseMainActorIO() {
        let folder = URL(fileURLWithPath: "/tmp/inbox-main", isDirectory: true)
        var listed = false
        do {
            _ = try InboxListing.read(folder, list: { _ in
                listed = true
                return []
            })
            preconditionFailure("main thread listed a directory")
        } catch InboxScanError.mainActorIO {
            precondition(!listed, "directory I/O started on the main thread")
        } catch {
            preconditionFailure("unexpected \(error)")
        }
    }

    static func syntheticTenThousand() async {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("inbox-snapshot-\(UUID().uuidString)", isDirectory: true)
        let probe = MainFlag()
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let old = Date(timeIntervalSince1970: 1_700_000_000)
            let mid = Date(timeIntervalSince1970: 1_700_000_100)
            let newest = Date(timeIntervalSince1970: 1_700_000_200)
            for index in 0..<10_000 {
                let url = root.appendingPathComponent(String(format: "f-%05d.txt", index))
                FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
                let date = index == 2 ? newest : (index == 1 ? mid : old)
                try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            }
            let nest = root.appendingPathComponent("nest", isDirectory: true)
            try FileManager.default.createDirectory(at: nest, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: nest.path)
            FileManager.default.createFile(atPath: root.appendingPathComponent(".secret").path, contents: Data())
            let page = try await Task.detached {
                try InboxListing.read(root, probe: { probe.sawMain = Thread.isMainThread })
            }.value
            guard case .listed(let listed) = page else { preconditionFailure("10,000 files did not list") }
            precondition(probe.sawMain == false, "directory scan ran on the main thread")
            precondition(listed.rows.count == 10_001, "rows \(listed.rows.count)")
            precondition(listed.skipped == 0)
            precondition(listed.rows[0].displayName == "f-00002.txt")
            precondition(listed.rows[1].displayName == "f-00001.txt")
            precondition(listed.rows[2].displayName == "f-00000.txt")
            precondition(listed.rows[3].displayName == "f-00003.txt")
            precondition(!listed.rows.contains { $0.displayName == ".secret" })
            precondition(listed.directories.contains { $0.lastPathComponent == "nest" })
            precondition(listed.rows.first { $0.displayName == "nest" }?.size == nil)
        } catch {
            preconditionFailure("synthetic scan \(error)")
        }
        try? FileManager.default.removeItem(at: root)
    }

    static func partialAndIdentity() async {
        let folder = URL(fileURLWithPath: "/inbox", isDirectory: true)
        let readable = folder.appendingPathComponent("keep.txt")
        let missing = folder.appendingPathComponent("blur.txt")
        let remote = URL(string: "https://example.invalid/skip")!
        let left = URL(fileURLWithPath: "/inbox/a/note.txt")
        let right = URL(fileURLWithPath: "/inbox/b/note.txt")
        let when = Date(timeIntervalSince1970: 1_700_000_050)
        do {
            let page = try await offMain {
                try InboxListing.read(folder, list: { _ in [readable, missing, remote] }, attributes: { url in
                    if url.lastPathComponent == "blur.txt" {
                        return InboxAttributes(size: nil, modified: nil, directory: false)
                    }
                    return InboxAttributes(size: 4, modified: when, directory: false)
                })
            }
            guard case .listed(let listed) = page else { preconditionFailure("partial list failed") }
            precondition(listed.skipped == 1, "non-file entry is skipped")
            precondition(listed.rows.map(\.displayName).sorted() == ["blur.txt", "keep.txt"])
            let blur = listed.rows.first { $0.displayName == "blur.txt" }
            precondition(blur?.size == nil && blur?.modified == nil, "unreadable attributes stay on the row as unknown")
            precondition(listed.rows.first { $0.displayName == "keep.txt" }?.size == 4)

            let twins = try await offMain {
                try InboxListing.read(folder, list: { _ in [right, left] }, attributes: { _ in
                    InboxAttributes(size: 1, modified: nil, directory: false)
                })
            }
            guard case .listed(let sameName) = twins else { preconditionFailure("same name failed") }
            precondition(sameName.rows.map(\.id) == [left, right], "full path breaks the tie")
            precondition(InboxKeys.keeping([left], rows: sameName.rows) == [left])
            let denied = try await offMain {
                try InboxListing.read(folder, list: { _ in
                    throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
                })
            }
            guard case .inaccessible(let code) = denied else { preconditionFailure("permission became a list") }
            precondition(code.rawValue == OperationCode.denied.rawValue)
        } catch {
            preconditionFailure("partial \(error)")
        }
    }

    static func removedDirectory() async {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("inbox-gone-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.removeItem(at: root)
            let page = try await offMain { try InboxListing.read(root) }
            guard case .inaccessible(let code) = page else { preconditionFailure("removed directory still listed") }
            precondition(code.rawValue == OperationCode.unavailable.rawValue, "removed directory is unavailable")
        } catch {
            preconditionFailure("removed \(error)")
        }
    }

    static func reverseAndRepeat() async {
        let folder = URL(fileURLWithPath: "/inbox", isDirectory: true)
        let first = UUID()
        let second = UUID()
        let gate = InboxGate()
        let queue = InboxScanQueue { folder, id in
            if id == first {
                gate.started.signal()
                precondition(gate.go.wait(timeout: .now() + 5) == .success, "first scan was not released")
            }
            try Task.checkCancellation()
            return listed(folder, id)
        }
        let taskA = Task { try await queue.load(folder, requestID: first) }
        precondition(gate.started.wait(timeout: .now() + 5) == .success, "first scan did not start")
        let taskB = Task { try await queue.load(folder, requestID: second) }
        await waitUntil(seconds: 5) {
            let count = await queue.admittedCount()
            let newest = await queue.newestID()
            return count == 2 && newest == second
        }
        gate.go.signal()
        let older = await taskA.result
        let newer = await taskB.result
        guard case .failure(is CancellationError) = older else { preconditionFailure("stale scan published \(older)") }
        guard case .success(let page) = newer, case .listed(let rows) = page else {
            preconditionFailure("latest scan missing \(newer)")
        }
        precondition(rows.rows.map(\.displayName) == [second.uuidString], "only the latest request publishes")

        let ids = (0..<5).map { _ in UUID() }
        let repeatGate = InboxGate()
        let repeated = InboxScanQueue { folder, id in
            if id == ids[0] {
                repeatGate.started.signal()
                precondition(repeatGate.go.wait(timeout: .now() + 5) == .success)
            }
            try Task.checkCancellation()
            return listed(folder, id)
        }
        var tasks: [Task<InboxRead, Error>] = [Task { try await repeated.load(folder, requestID: ids[0]) }]
        precondition(repeatGate.started.wait(timeout: .now() + 5) == .success)
        for id in ids.dropFirst() {
            tasks.append(Task { try await repeated.load(folder, requestID: id) })
            let count = tasks.count
            await waitUntil(seconds: 5) { await repeated.admittedCount() == count }
        }
        let newest = await repeated.newestID()
        let waiting = await repeated.waitingID()
        precondition(newest == ids[4], "the newest refresh replaces the waiter")
        precondition(waiting == ids[4])
        repeatGate.go.signal()
        for (index, task) in tasks.enumerated() {
            let outcome = await task.result
            if index == 4 {
                guard case .success(let page) = outcome, case .listed(let rows) = page else {
                    preconditionFailure("repeat lost the latest \(outcome)")
                }
                precondition(rows.rows.map(\.displayName) == [ids[4].uuidString], "repeat refresh keeps only the latest")
            } else if case .failure(is CancellationError) = outcome {
            } else {
                preconditionFailure("repeat published \(index) \(outcome)")
            }
        }
    }

    static func selectionAndKeys() async {
        let folder = URL(fileURLWithPath: "/inbox", isDirectory: true)
        let stay = row(folder, "stay.txt")
        let gone = row(folder, "gone.txt")
        precondition(InboxKeys.keeping([stay.id, gone.id], rows: [stay]) == [stay.id])
        var board = InboxBoard()
        board.selected = [stay.id, gone.id]
        board.anchor = gone.id
        board.cursor = gone.id
        board.rows = [stay, gone]
        board.noteRefreshFailure()
        precondition(board.rows == [stay, gone] && board.stale && board.notice == InboxCopy.refreshKept,
                     "refresh failure keeps the previous rows")
        board.apply(.listed(InboxListed(rows: [stay], directories: [], skipped: 0)))
        precondition(board.selected == [stay.id] && board.anchor == nil && board.cursor == nil && !board.stale)
        board.selected = [stay.id]
        board.apply(.inaccessible(.unavailable))
        precondition(board.rows.isEmpty && board.selected.isEmpty && board.blocked?.rawValue == OperationCode.unavailable.rawValue)

        let rows = [row(folder, "a.txt"), row(folder, "b.txt"), row(folder, "c.txt")]
        let down = InboxKeys.command(InboxChord(key: .down, shift: false), rows: rows, selected: [], anchor: nil, cursor: nil, editing: false)
        precondition(down == .select([rows[0].id], anchor: rows[0].id, cursor: rows[0].id))
        let range = InboxKeys.command(InboxChord(key: .down, shift: true), rows: rows, selected: [rows[0].id],
                                       anchor: rows[0].id, cursor: rows[0].id, editing: false)
        precondition(range == .select([rows[0].id, rows[1].id], anchor: rows[0].id, cursor: rows[1].id))
        let all = InboxKeys.command(InboxChord(key: .selectAll, shift: false), rows: rows, selected: [], anchor: nil, cursor: nil, editing: false)
        precondition(all == .select(Set(rows.map(\.id)), anchor: rows[0].id, cursor: rows[0].id))
        let open = InboxKeys.command(InboxChord(key: .open, shift: false), rows: rows,
                                      selected: [rows[2].id, rows[0].id], anchor: nil, cursor: nil, editing: false)
        precondition(open == .open([rows[0].id, rows[2].id]))
        let refresh = InboxKeys.command(InboxChord(key: .refresh, shift: false), rows: rows, selected: [], anchor: nil, cursor: nil, editing: false)
        precondition(refresh == .refresh)
        precondition(InboxKeys.command(InboxChord(key: .selectAll, shift: false), rows: rows, selected: [], anchor: nil, cursor: nil, editing: true) == nil)
        precondition(InboxKeys.command(InboxChord(key: .refresh, shift: false), rows: rows, selected: [], anchor: nil, cursor: nil, editing: true) == nil)
        precondition(InboxKeys.command(InboxChord(key: .down, shift: false), rows: [], selected: [], anchor: nil, cursor: nil, editing: false) == nil)

        let ticks = TickCount()
        do {
            _ = try await offMain {
                try InboxListing.read(folder, batch: 64, list: { _ in
                    (0..<10_000).map { URL(fileURLWithPath: "/tmp/n-\($0).txt") }
                }, attributes: { _ in
                    InboxAttributes(size: nil, modified: nil, directory: false)
                }, cancelled: {
                    ticks.value += 1
                    return ticks.value > 3
                })
            }
            preconditionFailure("batch cancellation did not stop")
        } catch is CancellationError {
            precondition(ticks.value == 4, "cancellation checked too late \(ticks.value)")
        } catch {
            preconditionFailure("batch \(error)")
        }
    }

    static func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(operation: body).value
    }

    static func listed(_ folder: URL, _ id: UUID) -> InboxRead {
        let row = InboxRow(id: folder.appendingPathComponent(id.uuidString), displayName: id.uuidString, modified: nil, size: 1)
        return .listed(InboxListed(rows: [row], directories: [], skipped: 0))
    }

    static func row(_ folder: URL, _ name: String) -> InboxRow {
        InboxRow(id: folder.appendingPathComponent(name), displayName: name, modified: nil, size: 1)
    }

    static func waitUntil(seconds: Double, _ ready: () async -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while await ready() == false {
            precondition(Date() < deadline, "timed out waiting for the inbox queue")
            await Task.yield()
        }
    }
}

private final class MainFlag: @unchecked Sendable {
    var sawMain = true
}

private final class TickCount: @unchecked Sendable {
    var value = 0
}

private final class InboxGate: @unchecked Sendable {
    let started = DispatchSemaphore(value: 0)
    let go = DispatchSemaphore(value: 0)
}
