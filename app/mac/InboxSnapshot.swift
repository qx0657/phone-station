import Foundation

/// One file inside the Mac inbox. The URL is the stable id for the current directory.
struct InboxRow: Identifiable, Equatable, Sendable {
    let id: URL
    let displayName: String
    let modified: Date?
    let size: Int64?
}

enum InboxSnapshot: Sendable {
    case loaded(rows: [InboxRow], skipped: Int)
    case inaccessible(OperationCode)
}

protocol InboxScanning: Sendable {
    func scan(_ folder: URL, requestID: UUID) async throws -> InboxSnapshot
}

/// Folder membership sits beside the locked row so a directory can still accept a drop.
struct InboxListed: Sendable {
    var rows: [InboxRow]
    var directories: Set<URL>
    var skipped: Int
}

enum InboxRead: Sendable {
    case listed(InboxListed)
    case inaccessible(OperationCode)

    var snapshot: InboxSnapshot {
        switch self {
        case .listed(let page):
            return .loaded(rows: page.rows, skipped: page.skipped)
        case .inaccessible(let code):
            return .inaccessible(code)
        }
    }
}

struct InboxAttributes: Sendable {
    var size: Int64?
    var modified: Date?
    var directory: Bool
}

enum InboxScanError: Error, Equatable {
    /// Directory reads stay off the main thread. Callers hop before listing.
    case mainActorIO
}

enum InboxCopy {
    static let refreshKept = "刷新没有完成，仍显示上次的文件。"
    static let accessFailed = "这个文件夹现在列不出来。"
    static let unknown = "未知"
}

enum InboxListing {
    static let file: @Sendable (URL, UUID) async throws -> InboxRead = { folder, _ in
        try Task.checkCancellation()
        return try read(folder)
    }

    static func read(
        _ folder: URL,
        batch: Int = 64,
        list: (URL) throws -> [URL] = InboxListing.entries,
        attributes: (URL) -> InboxAttributes = InboxListing.attributes,
        cancelled: () -> Bool = { Task.isCancelled },
        probe: () -> Void = {}
    ) throws -> InboxRead {
        probe()
        if Thread.isMainThread { throw InboxScanError.mainActorIO }
        let urls: [URL]
        do {
            urls = try list(folder)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .inaccessible(code(error))
        }
        var rows: [InboxRow] = []
        var directories = Set<URL>()
        var skipped = 0
        rows.reserveCapacity(urls.count)
        let step = max(batch, 1)
        for (offset, url) in urls.enumerated() {
            if offset.isMultiple(of: step), cancelled() { throw CancellationError() }
            guard url.isFileURL, !url.lastPathComponent.isEmpty else {
                skipped += 1
                continue
            }
            let values = attributes(url)
            if values.directory { directories.insert(url) }
            rows.append(InboxRow(
                id: url,
                displayName: url.lastPathComponent,
                modified: values.modified,
                size: values.directory ? nil : values.size
            ))
        }
        if cancelled() { throw CancellationError() }
        rows.sort(by: newerFirst)
        return .listed(InboxListed(rows: rows, directories: directories, skipped: skipped))
    }

    static func entries(_ folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
    }

    static func attributes(_ url: URL) -> InboxAttributes {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else {
            return InboxAttributes(size: nil, modified: nil, directory: false)
        }
        let directory = values.isDirectory == true
        return InboxAttributes(
            size: directory ? nil : values.fileSize.map(Int64.init),
            modified: values.contentModificationDate,
            directory: directory
        )
    }

    static func code(_ error: Error) -> OperationCode {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError:
                return .denied
            case NSFileReadNoSuchFileError, NSFileNoSuchFileError:
                return .unavailable
            default:
                return .unknown
            }
        }
        if ns.domain == NSPOSIXErrorDomain {
            if ns.code == Int(EACCES) { return .denied }
            if ns.code == Int(ENOENT) { return .unavailable }
        }
        return .unknown
    }

    /// Newer modified dates come first. Missing dates stay after known ones, then the full path decides.
    static func newerFirst(_ lhs: InboxRow, _ rhs: InboxRow) -> Bool {
        switch (lhs.modified, rhs.modified) {
        case let (left?, right?) where left != right:
            return left > right
        case (.some, nil):
            return true
        case (nil, .some):
            return false
        default:
            return lhs.id.path < rhs.id.path
        }
    }
}

/// One running scan, plus at most one newer request. A third request replaces the waiter.
actor InboxScanQueue: InboxScanning {
    private let read: @Sendable (URL, UUID) async throws -> InboxRead
    private var active: UUID?
    private var waiter: (id: UUID, folder: URL)?
    private var worker: Task<Void, Never>?
    private var dropped: Set<UUID> = []
    private var waiting: [UUID: CheckedContinuation<InboxRead, Error>] = [:]
    private var admitted = 0
    private var newest: UUID?

    init(read: @escaping @Sendable (URL, UUID) async throws -> InboxRead) {
        self.read = read
    }

    func scan(_ folder: URL, requestID: UUID) async throws -> InboxSnapshot {
        try await load(folder, requestID: requestID).snapshot
    }

    func load(_ folder: URL, requestID: UUID) async throws -> InboxRead {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<InboxRead, Error>) in
                self.admit(folder, requestID, cont)
            }
        } onCancel: {
            Task { await self.abandon(requestID) }
        }
    }

    func waitingID() -> UUID? { waiter?.id }
    func admittedCount() -> Int { admitted }
    func newestID() -> UUID? { newest }

    private func admit(_ folder: URL, _ id: UUID, _ cont: CheckedContinuation<InboxRead, Error>) {
        let displaced = waiter?.id
        admitted += 1
        newest = id
        waiting[id] = cont
        if active == nil {
            waiter = nil
            begin(folder, id)
        } else {
            waiter = (id, folder)
            worker?.cancel()
        }
        if let displaced, displaced != id {
            reply(displaced, .failure(CancellationError()))
        }
    }

    private func begin(_ folder: URL, _ id: UUID) {
        active = id
        let read = self.read
        worker = Task.detached {
            let result: Result<InboxRead, Error>
            do {
                result = .success(try await read(folder, id))
            } catch {
                result = .failure(error)
            }
            await self.complete(id, result)
        }
    }

    private func complete(_ id: UUID, _ result: Result<InboxRead, Error>) {
        guard active == id else { return }
        let next = waiter
        let superseded = next != nil || dropped.contains(id)
        dropped.remove(id)
        waiter = nil
        active = nil
        worker = nil
        if superseded {
            reply(id, .failure(CancellationError()))
        } else {
            reply(id, result)
        }
        if active == nil, let next {
            begin(next.folder, next.id)
        }
    }

    private func abandon(_ id: UUID) {
        if waiter?.id == id {
            waiter = nil
            reply(id, .failure(CancellationError()))
            return
        }
        if active == id {
            dropped.insert(id)
            worker?.cancel()
        }
    }

    /// Resume off the actor so a caller's continuation cannot reorder the queue.
    private func reply(_ id: UUID, _ result: Result<InboxRead, Error>) {
        guard let cont = waiting.removeValue(forKey: id) else { return }
        Task.detached {
            switch result {
            case .success(let page):
                cont.resume(returning: page)
            case .failure(let error):
                cont.resume(throwing: error)
            }
        }
    }
}

final class InboxScanSession: @unchecked Sendable {
    let queue = InboxScanQueue(read: InboxListing.file)
}

enum InboxKey: Equatable, Sendable {
    case up, down, selectAll, open, refresh
}

struct InboxChord: Equatable, Sendable {
    var key: InboxKey
    var shift: Bool
}

enum InboxAction: Equatable, Sendable {
    case select(Set<URL>, anchor: URL?, cursor: URL?)
    case open([URL])
    case refresh
}

enum InboxKeys {
    static func keeping(_ selected: Set<URL>, rows: [InboxRow]) -> Set<URL> {
        let live = Set(rows.map(\.id))
        return selected.intersection(live)
    }

    static func command(
        _ chord: InboxChord,
        rows: [InboxRow],
        selected: Set<URL>,
        anchor: URL?,
        cursor: URL?,
        editing: Bool
    ) -> InboxAction? {
        if editing { return nil }
        let ids = rows.map(\.id)
        switch chord.key {
        case .refresh:
            return .refresh
        case .selectAll:
            return .select(Set(ids), anchor: anchor ?? ids.first, cursor: cursor ?? ids.first)
        case .open:
            let targets = openTargets(rows: rows, selected: selected, cursor: cursor)
            return targets.isEmpty ? nil : .open(targets)
        case .up, .down:
            return move(chord, ids: ids, anchor: anchor, cursor: cursor)
        }
    }

    static func openTargets(rows: [InboxRow], selected: Set<URL>, cursor: URL?) -> [URL] {
        let chosen = rows.map(\.id).filter { selected.contains($0) }
        if !chosen.isEmpty { return chosen }
        if let cursor, rows.contains(where: { $0.id == cursor }) { return [cursor] }
        return []
    }

    private static func move(_ chord: InboxChord, ids: [URL], anchor: URL?, cursor: URL?) -> InboxAction? {
        guard !ids.isEmpty else { return nil }
        let current = index(of: cursor, in: ids) ?? index(of: anchor, in: ids)
        let nextIndex: Int
        if let current {
            let delta = chord.key == .down ? 1 : -1
            nextIndex = min(max(current + delta, 0), ids.count - 1)
        } else {
            nextIndex = chord.key == .down ? 0 : ids.count - 1
        }
        let next = ids[nextIndex]
        if chord.shift {
            let origin = index(of: anchor, in: ids) ?? current ?? nextIndex
            let lower = min(origin, nextIndex)
            let upper = max(origin, nextIndex)
            return .select(Set(ids[lower...upper]), anchor: ids[origin], cursor: next)
        }
        return .select([next], anchor: next, cursor: next)
    }

    private static func index(of url: URL?, in ids: [URL]) -> Int? {
        guard let url else { return nil }
        return ids.firstIndex(of: url)
    }
}

struct InboxBoard: Sendable {
    var rows: [InboxRow] = []
    var directories: Set<URL> = []
    var skipped = 0
    var selected: Set<URL> = []
    var anchor: URL?
    var cursor: URL?
    var blocked: OperationCode?
    var stale = false
    var notice = ""

    mutating func apply(_ page: InboxRead) {
        switch page {
        case .listed(let listed):
            rows = listed.rows
            directories = listed.directories
            skipped = listed.skipped
            blocked = nil
            stale = false
            notice = ""
            selected = InboxKeys.keeping(selected, rows: rows)
            if let anchor, !rows.contains(where: { $0.id == anchor }) { self.anchor = nil }
            if let cursor, !rows.contains(where: { $0.id == cursor }) { self.cursor = nil }
        case .inaccessible:
            rows = []
            directories = []
            skipped = 0
            selected = []
            anchor = nil
            cursor = nil
            blocked = pageCode(page)
            stale = false
            notice = ""
        }
    }

    mutating func noteRefreshFailure() {
        stale = true
        notice = InboxCopy.refreshKept
    }

    private func pageCode(_ page: InboxRead) -> OperationCode? {
        if case .inaccessible(let code) = page { return code }
        return nil
    }
}

extension InboxBoard: Equatable {
    static func == (lhs: InboxBoard, rhs: InboxBoard) -> Bool {
        lhs.rows == rhs.rows
            && lhs.directories == rhs.directories
            && lhs.skipped == rhs.skipped
            && lhs.selected == rhs.selected
            && lhs.anchor == rhs.anchor
            && lhs.cursor == rhs.cursor
            && lhs.blocked?.rawValue == rhs.blocked?.rawValue
            && lhs.stale == rhs.stale
            && lhs.notice == rhs.notice
    }
}
