import Foundation

/// Names Finder writes beside a real file. They must not be created on the phone.
enum FinderJunk {
    static func ignored(_ name: String) -> Bool {
        if name == ".DS_Store" || name == ".localized" || name == ".apdisk" { return true }
        if name.hasPrefix("._") || name.hasPrefix(".sb-") { return true }
        let lower = name.lowercased()
        if lower.hasSuffix(".download") || lower.hasSuffix(".crdownload") || lower.hasSuffix(".part") { return true }
        return false
    }
}

/// Where a drop lands, and which names are worth sending.
enum FileDrop {
    /// A folder row receives the drop. A file row and the list background use the current directory.
    /// The parent row moves up. A path the browser cannot open is refused.
    static func destination(current: String, rowPath: String?, rowIsDirectory: Bool, rowIsParent: Bool) -> String? {
        guard FileShare.browseAllowed(current) else { return nil }
        if rowIsParent {
            guard let rowPath, FileShare.browseAllowed(rowPath) else { return nil }
            return rowPath
        }
        if rowIsDirectory, let rowPath, rowPath != current, FileShare.browseAllowed(rowPath) {
            return rowPath
        }
        return current
    }

    /// Finder clutter is not an upload. Other names stay, in the order they were dropped.
    static func uploadNames(_ names: [String]) -> [String] {
        names.filter { !$0.isEmpty && !FinderJunk.ignored($0) }
    }

    /// Dragging a selected row drags the whole selection, in list order. The parent row is never included.
    static func draggedIDs(anchor: String, selected: Set<String>, ordered: [String]) -> [String] {
        guard anchor != ".." else { return [] }
        let group = selected.contains(anchor) ? selected : [anchor]
        return ordered.filter { $0 != ".." && group.contains($0) }
    }
}
