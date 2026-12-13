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

enum FileDragSide: Equatable {
    case finder
    case macInbox
    case phone
}

enum FileDragEffect: Equatable {
    case copy
    case move
}

struct FileDragModifiers: OptionSet, Equatable {
    let rawValue: Int
    static let command = FileDragModifiers(rawValue: 1 << 0)
    static let option = FileDragModifiers(rawValue: 1 << 1)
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

    /// True when every path is a direct child of `folder`. The list behind a folder row also sees that drop.
    static func sameParent(_ paths: [String], folder: String) -> Bool {
        guard !paths.isEmpty else { return false }
        let root = (folder as NSString).standardizingPath
        return paths.allSatisfy { path in
            let parent = ((path as NSString).standardizingPath as NSString).deletingLastPathComponent
            return parent == root
        }
    }

    /// `/var` and `/private/var` are one file. Bookkeeping has to use one spelling.
    static func sameFilePath(_ path: String) -> String {
        let resolved = (path as NSString).resolvingSymlinksInPath
        let standardized = (resolved as NSString).standardizingPath
        if standardized.hasPrefix("/private/") {
            let stripped = String(standardized.dropFirst("/private".count))
            if stripped.hasPrefix("/"), FileManager.default.fileExists(atPath: stripped) {
                return (stripped as NSString).standardizingPath
            }
        }
        return standardized
    }

    /// A path inside the Mac inbox is that volume. Anything else on the Mac is a Finder drag.
    static func side(path: String, inboxRoot: String) -> FileDragSide {
        let file = (path as NSString).standardizingPath
        let root = (inboxRoot as NSString).standardizingPath
        if file == root || file.hasPrefix(root + "/") { return .macInbox }
        return .finder
    }

    /// Finder-style effect. Same-volume inbox drags move unless Option is held.
    /// Drags onto the phone, and phone files onto the inbox, copy unless Command is held.
    /// Phone-to-phone stays a move. Option-Command does not make an alias.
    static func effect(from source: FileDragSide, onto target: FileDragSide, modifiers: FileDragModifiers) -> FileDragEffect? {
        switch (source, target) {
        case (.finder, .phone), (.macInbox, .phone):
            return modifiers.contains(.command) ? .move : .copy
        case (.macInbox, .macInbox):
            return modifiers.contains(.option) ? .copy : .move
        case (.phone, .macInbox):
            return modifiers.contains(.command) ? .move : .copy
        case (.phone, .phone):
            return .move
        default:
            return nil
        }
    }

    /// The segmented control is only the cross-pane target. Trash is not a drop target.
    static func segmentTarget(index: Int, source: FileDragSide) -> FileDragSide? {
        switch (index, source) {
        case (0, .finder), (0, .macInbox): return .phone
        case (1, .phone): return .macInbox
        default: return nil
        }
    }

    static func dragSource(hasPhone: Bool, hasInbox: Bool, urls: [URL], inboxRoot: String) -> FileDragSide {
        if hasPhone { return .phone }
        if hasInbox { return .macInbox }
        if !urls.isEmpty {
            if urls.allSatisfy({ side(path: $0.path, inboxRoot: inboxRoot) == .macInbox }) { return .macInbox }
            return .finder
        }
        return .finder
    }

    /// `x` is measured from the leading edge of the control. Widths come from the real segments.
    static func segmentIndex(x: CGFloat, widths: [CGFloat]) -> Int? {
        guard x >= 0, !widths.isEmpty else { return nil }
        var cursor: CGFloat = 0
        for (index, width) in widths.enumerated() {
            let next = cursor + width
            if x < next { return index }
            cursor = next
        }
        return nil
    }
}
