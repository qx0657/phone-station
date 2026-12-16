import Foundation

struct PhotoAlbumRef: Hashable {
    var id: String
    var name: String
    var count: Int
}

struct PhotoSourceItem: Hashable {
    var path: String
    var name: String
    var kind: String
    var modified: Int64
    var album: String
    var albumName: String
}

struct PhotoGroupPlan: Equatable {
    var id: String
    var title: String
    var count: Int
    var albums: [PhotoAlbumRef]
}

struct PhotoSection: Equatable {
    var id: String
    var title: String
    var items: [PhotoSourceItem]
}

enum PhotoFold {
    /// Same metrics as the photo grid's adaptive columns. A collapsed group shows this many cells times two rows.
    static let minimum = 125.0
    static let maximum = 210.0
    static let spacing = 10.0
    static let rows = 2

    static func columns(width: Double) -> Int {
        guard width > 0 else { return 1 }
        return max(1, Int((width + spacing) / (minimum + spacing)))
    }

    static func collapsedCount(columns: Int) -> Int {
        max(1, columns) * rows
    }

    /// Expanded shows every item already loaded. Collapsed keeps the first two rows.
    static func visibleCount(loaded: Int, expanded: Bool, columns: Int) -> Int {
        let folded = collapsedCount(columns: columns)
        if expanded { return max(0, loaded) }
        return min(max(0, loaded), folded)
    }

    static func canExpand(loaded: Int, total: Int, hasMore: Bool, columns: Int) -> Bool {
        if hasMore { return true }
        return max(loaded, total) > collapsedCount(columns: columns)
    }

    /// One group stays open. Tapping it again closes it. Tapping another replaces it.
    static func toggle(_ current: String?, _ group: String) -> String? {
        current == group ? nil : group
    }
}

enum PhotoGroups {
    /// Camera, then screenshots, then WeChat, then each remaining album by its phone name.
    static func plan(_ albums: [PhotoAlbumRef]) -> [PhotoGroupPlan] {
        var buckets: [String: (kind: Kind, albums: [PhotoAlbumRef], count: Int)] = [:]
        var order: [String] = []
        for album in albums where album.id != "all" && album.count > 0 {
            let kind = classify(id: album.id, name: album.name)
            if buckets[kind.id] == nil {
                order.append(kind.id)
                buckets[kind.id] = (kind, [], 0)
            }
            buckets[kind.id]?.albums.append(album)
            buckets[kind.id]?.count += album.count
        }
        return order.compactMap { key in
            guard let bucket = buckets[key], bucket.count > 0 else { return nil }
            return PhotoGroupPlan(id: bucket.kind.id, title: bucket.kind.title, count: bucket.count, albums: bucket.albums)
        }.sorted(by: comesBefore)
    }

    /// Same groups as `plan`. Empty groups are dropped. Inside a group, newer items come first.
    static func sections(_ items: [PhotoSourceItem]) -> [PhotoSection] {
        var buckets: [String: (kind: Kind, items: [PhotoSourceItem])] = [:]
        var order: [String] = []
        for item in items {
            let kind = classify(id: item.album, name: item.albumName)
            if buckets[kind.id] == nil {
                order.append(kind.id)
                buckets[kind.id] = (kind, [])
            }
            buckets[kind.id]?.items.append(item)
        }
        return order.compactMap { key in
            guard var bucket = buckets[key], !bucket.items.isEmpty else { return nil }
            bucket.items.sort { newer($0.modified, $0.path, than: $1.modified, $1.path) }
            return PhotoSection(id: bucket.kind.id, title: bucket.kind.title, items: bucket.items)
        }.sorted { comesBefore(leftCount: $0.items.count, leftTitle: $0.title, leftID: $0.id, rightCount: $1.items.count, rightTitle: $1.title, rightID: $1.id) }
    }

    /// Newer modified time first. Equal times use the path, ascending, so the order stays stable.
    static func newer(_ modified: Int64, _ path: String, than otherModified: Int64, _ otherPath: String) -> Bool {
        if modified != otherModified { return modified > otherModified }
        return path < otherPath
    }

    private struct Kind {
        var id: String
        var title: String
        var rank: Int
    }

    private static func classify(id: String, name: String) -> Kind {
        let parts = id.split { $0 == "/" || $0 == "\\" }.map(String.init)
        let leaf = parts.last ?? ""
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if isCamera(parts: parts, leaf: leaf, name: trimmed) { return Kind(id: "camera", title: "相机", rank: 0) }
        if isScreenshots(leaf: leaf, name: trimmed) { return Kind(id: "screenshots", title: "截图", rank: 1) }
        if isWeChat(parts: parts, name: trimmed) { return Kind(id: "wechat", title: "微信", rank: 2) }
        if id.isEmpty && trimmed.isEmpty { return Kind(id: "storage", title: "手机存储", rank: 3) }
        let title = trimmed.isEmpty ? (leaf.isEmpty ? "手机存储" : leaf) : trimmed
        return Kind(id: "other:" + title, title: title, rank: 3)
    }

    private static func isCamera(parts: [String], leaf: String, name: String) -> Bool {
        if parts.count >= 2 && parts[parts.count - 2] == "DCIM" && parts[parts.count - 1] == "Camera" { return true }
        return leaf == "相机" || leaf == "Camera" || name == "相机" || name == "Camera"
    }

    private static func isScreenshots(leaf: String, name: String) -> Bool {
        let names: Set<String> = ["Screenshots", "截图", "截屏"]
        return names.contains(leaf) || names.contains(name)
    }

    private static func isWeChat(parts: [String], name: String) -> Bool {
        if name == "微信" || wechatLatin.contains(name.lowercased()) { return true }
        return parts.contains { $0 == "微信" || wechatLatin.contains($0.lowercased()) }
    }

    private static let wechatLatin: Set<String> = ["weixin", "wechat", "micromsg"]

    private static func comesBefore(_ left: PhotoGroupPlan, _ right: PhotoGroupPlan) -> Bool {
        comesBefore(leftCount: left.count, leftTitle: left.title, leftID: left.id, rightCount: right.count, rightTitle: right.title, rightID: right.id)
    }

    private static func comesBefore(leftCount: Int, leftTitle: String, leftID: String, rightCount: Int, rightTitle: String, rightID: String) -> Bool {
        let leftRank = rank(leftID)
        let rightRank = rank(rightID)
        if leftRank != rightRank { return leftRank < rightRank }
        if leftCount != rightCount { return leftCount > rightCount }
        let order = leftTitle.localizedStandardCompare(rightTitle)
        if order != .orderedSame { return order == .orderedAscending }
        return leftID < rightID
    }

    private static func rank(_ id: String) -> Int {
        switch id {
        case "camera": return 0
        case "screenshots": return 1
        case "wechat": return 2
        default: return 3
        }
    }
}

enum PhotoDuration {
    /// Milliseconds to a short clock label. Zero and missing durations stay blank.
    static func label(ms: Int64) -> String? {
        guard ms > 0 else { return nil }
        let total = Int(ms / 1000)
        let seconds = total % 60
        let minutes = (total / 60) % 60
        let hours = total / 3600
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

enum PhotoRead {
    struct Decision: Equatable {
        var message: String
        var replacesPage: Bool
        var finished: Bool
    }

    /// A failed read keeps the items it was given. A timeout is not a finished failure.
    static func retain<T>(_ items: [T], error: Error) -> (items: [T], decision: Decision) {
        (items, decide(hasContent: !items.isEmpty, error: error))
    }

    static func decide(hasContent: Bool, error: Error) -> Decision {
        if isTimeout(error) {
            let message = hasContent ? "读取超时，已保留刚才的照片和视频。" : "读取超时，可以再试。"
            return Decision(message: message, replacesPage: false, finished: false)
        }
        let message = spoken(error.localizedDescription)
        if hasContent {
            return Decision(message: message, replacesPage: false, finished: false)
        }
        return Decision(message: message, replacesPage: true, finished: false)
    }

    static let permissionAction = "查看连接与权限"

    static func emptyTitle(searching: Bool) -> String {
        searching ? "没有匹配的照片或视频" : "没有照片或视频"
    }

    /// Protocol words and other English stay off the photo page. A Chinese sentence is kept.
    static func spoken(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "读取照片和视频没有完成。" }
        if trimmed.contains("没有读取照片") { return trimmed }
        if trimmed.lowercased().contains("permission") { return "没有读取照片和视频的权限。" }
        if protocolWord(trimmed.lowercased()) { return "读取照片和视频没有完成。" }
        if trimmed.unicodeScalars.contains(where: { $0.value > 127 }) { return trimmed }
        return "读取照片和视频没有完成。"
    }

    private static func protocolWord(_ lower: String) -> Bool {
        switch lower {
        case "failed", "failure", "error", "expired", "unknown", "canceled", "cancelled":
            return true
        default:
            return false
        }
    }

    static func isTimeout(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorTimedOut { return true }
        if let url = error as? URLError, url.code == .timedOut { return true }
        let message = error.localizedDescription
        if message.contains("超时") { return true }
        let lower = message.lowercased()
        return lower.contains("timed out") || lower.contains("timeout")
    }
}

enum PhotoScreen {
    struct Outcome: Equatable {
        var message: String
        var replacesPage: Bool
    }

    /// A later album failure keeps items already shown. The message stays Chinese.
    static func failure<T>(_ items: [T], error: Error) -> (items: [T], outcome: Outcome) {
        let kept = PhotoRead.retain(items, error: error)
        let replaces = items.isEmpty && kept.decision.replacesPage
        return (kept.items, Outcome(message: kept.decision.message, replacesPage: replaces))
    }
}
