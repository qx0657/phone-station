import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let macInboxGroup = UTType(importedAs: "com.phonestation.mac-inbox")
}

extension FileDragModifiers {
    static var current: FileDragModifiers {
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var value = FileDragModifiers()
        if flags.contains(.command) { value.insert(.command) }
        if flags.contains(.option) { value.insert(.option) }
        return value
    }
}

struct FileDragPayload {
    var phone: [PhoneDragItem] = []
    var inboxPaths: [String] = []
    var urls: [URL] = []
    var isEmpty: Bool { phone.isEmpty && inboxPaths.isEmpty && urls.isEmpty }
}

/// Paths captured when a drag starts. The item provider's data is read after the drag
/// session ends, and that load comes back empty. The drop reads this while the session is alive.
enum FileDragHandoff {
    private static var inboxPaths: [String] = []
    private static var phoneItem: PhoneDragItem?

    static func beginInbox(_ paths: [String]) {
        inboxPaths = paths
        phoneItem = nil
    }

    static func beginPhone(_ item: PhoneDragItem) {
        phoneItem = item
        inboxPaths = []
    }

    /// The inbox list sits behind its folder rows and would turn a drop on a folder into a same-folder no-op.
    static func leaveForChild(providers: [NSItemProvider], folder: URL) -> Bool {
        guard providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.macInboxGroup.identifier) }) else { return false }
        return FileDrop.sameParent(inboxPaths, folder: folder.path)
    }

    static func consume(providers: [NSItemProvider]) -> (inbox: [String], phone: PhoneDragItem?) {
        var inbox: [String] = []
        var phone: PhoneDragItem?
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.macInboxGroup.identifier) }) {
            inbox = inboxPaths
            inboxPaths = []
        }
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.phoneStationFile.identifier) }) {
            phone = phoneItem
            phoneItem = nil
        }
        return (inbox, phone)
    }
}

enum FileDragAccess {
    /// A path the process can already read does not need a security scope.
    /// Starting one for a Finder drag of `/tmp` asks to access a removable volume.
    static func begin(_ file: URL) -> Bool {
        if FileManager.default.isReadableFile(atPath: file.path) { return false }
        return file.startAccessingSecurityScopedResource()
    }
}

/// A move drop lets Finder delete the originals as soon as `performDrop` returns.
/// The copies are made first, so the upload still has the bytes.
enum FileDragStage {
    private static var originals: [String: String] = [:]
    private static let markerName = "source.path"

    static func hold(_ paths: [String]) -> [String] {
        var staged: [String] = []
        for path in paths {
            let source = URL(fileURLWithPath: path)
            let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("phonestation-drag-" + UUID().uuidString, isDirectory: true)
            let copy = directory.appendingPathComponent(source.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: source, to: copy)
                try Data(path.utf8).write(to: directory.appendingPathComponent(markerName))
                originals[FileDrop.sameFilePath(copy.path)] = path
                staged.append(copy.path)
            } catch {
                staged.append(path)
            }
        }
        return staged
    }

    static func isStaged(_ path: String) -> Bool {
        originals[FileDrop.sameFilePath(path)] != nil || readMarker(path) != nil
    }

    /// Deletes a leftover original, then the staged copy. A missing original was already removed by Finder.
    static func completeMove(_ staged: String) -> String? {
        let key = FileDrop.sameFilePath(staged)
        let original = originals.removeValue(forKey: key) ?? readMarker(staged)
        guard let original else { return nil }
        originals = originals.filter { FileDrop.sameFilePath($0.key) != key }
        let failed = deleteOriginal(original)
        removeStage(staged)
        return failed
    }

    /// Drops a staged copy when the original is still in place. Keeps it when Finder already deleted the original.
    static func abandon(_ staged: String) {
        let key = FileDrop.sameFilePath(staged)
        let original = originals.removeValue(forKey: key) ?? readMarker(staged)
        guard let original else { return }
        if fileExists(original) { removeStage(staged) }
    }

    private static func readMarker(_ staged: String) -> String? {
        let marker = URL(fileURLWithPath: staged).deletingLastPathComponent().appendingPathComponent(markerName)
        guard FileManager.default.fileExists(atPath: marker.path),
              let text = try? String(contentsOf: marker, encoding: .utf8) else { return nil }
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
    }

    private static func fileExists(_ path: String) -> Bool {
        spellings(path).contains { FileManager.default.fileExists(atPath: $0) }
    }

    /// Removes whichever spelling still names the file. Returns the display name when one remains.
    private static func deleteOriginal(_ path: String) -> String? {
        let name = URL(fileURLWithPath: path).lastPathComponent
        for spelling in spellings(path) where FileManager.default.fileExists(atPath: spelling) {
            do { try FileManager.default.removeItem(atPath: spelling) }
            catch { return name }
        }
        return fileExists(path) ? name : nil
    }

    private static func spellings(_ path: String) -> [String] {
        var list: [String] = []
        func add(_ value: String) {
            if !value.isEmpty && !list.contains(value) { list.append(value) }
        }
        add(path)
        add(FileDrop.sameFilePath(path))
        add((path as NSString).resolvingSymlinksInPath)
        add(URL(fileURLWithPath: path).standardizedFileURL.path)
        if path.hasPrefix("/private/") { add(String(path.dropFirst("/private".count))) }
        else if path.hasPrefix("/") { add("/private" + path) }
        return list
    }

    private static func removeStage(_ staged: String) {
        for path in [staged, FileDrop.sameFilePath(staged)] {
            let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
            guard directory.lastPathComponent.hasPrefix("phonestation-drag-") else { continue }
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

enum FileDragPasteboard {
    /// Finder writes plain paths on `NSFilenamesPboardType`. Reading `NSURL` objects
    /// returns security-scoped URLs and asks to access a removable volume, even for `/tmp`.
    static func paths() -> [String] {
        let board = NSPasteboard(name: .drag)
        let type = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        guard let names = board.propertyList(forType: type) as? [String] else { return [] }
        return names.filter { !$0.isEmpty }
    }

    static func urls() -> [URL] {
        paths().map { URL(fileURLWithPath: $0) }
    }
}

enum FileDrag {
    static func inboxProvider(_ paths: [String]) -> NSItemProvider {
        let chosen = paths.filter { path in
            let name = (path as NSString).lastPathComponent
            return !path.isEmpty && !FinderJunk.ignored(name)
        }
        let provider = NSItemProvider()
        if let data = try? JSONEncoder().encode(chosen) {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.macInboxGroup.identifier, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
        }
        if let first = chosen.first {
            let url = URL(fileURLWithPath: first)
            provider.suggestedName = url.lastPathComponent
            provider.registerObject(url as NSURL, visibility: .all)
        }
        return provider
    }

    /// `externalPaths` must be read from the drag pasteboard before `performDrop` returns.
    /// The pasteboard is gone by the time this async load runs.
    static func load(_ providers: [NSItemProvider], externalPaths: [String], inboxPaths: [String] = [], phone: PhoneDragItem? = nil) async -> FileDragPayload {
        var payload = FileDragPayload()
        if let phone { payload.phone.append(phone) }
        payload.inboxPaths.append(contentsOf: inboxPaths)
        var external = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.phoneStationFile.identifier) {
                if payload.phone.isEmpty,
                   let data = await data(provider, UTType.phoneStationFile.identifier),
                   let item = try? JSONDecoder().decode(PhoneDragItem.self, from: data) {
                    payload.phone.append(item)
                }
                if !payload.phone.isEmpty { continue }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.macInboxGroup.identifier) {
                if payload.inboxPaths.isEmpty,
                   let data = await data(provider, UTType.macInboxGroup.identifier),
                   let paths = try? JSONDecoder().decode([String].self, from: data) {
                    payload.inboxPaths.append(contentsOf: paths)
                }
                if !payload.inboxPaths.isEmpty { continue }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                external = true
            }
        }
        if external || (payload.phone.isEmpty && payload.inboxPaths.isEmpty && !externalPaths.isEmpty) {
            for path in externalPaths where !payload.urls.contains(where: { $0.path == path }) {
                payload.urls.append(URL(fileURLWithPath: path))
            }
        }
        return payload
    }

    static func proposal(hasPhone: Bool, hasInbox: Bool, urls: [URL], target: FileDragSide, inboxRoot: String) -> DropProposal {
        let source = FileDrop.dragSource(hasPhone: hasPhone, hasInbox: hasInbox, urls: urls, inboxRoot: inboxRoot)
        guard let effect = FileDrop.effect(from: source, onto: target, modifiers: .current) else {
            return DropProposal(operation: .forbidden)
        }
        return DropProposal(operation: effect == .copy ? .copy : .move)
    }

    private static func data(_ provider: NSItemProvider, _ type: String) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

/// Writes one Mac file through `files_write`, the same channel the file page already uses.
enum FileChannelWriter {
    static let chunk = 32 * 1024

    @MainActor
    static func put(file: URL, phonePath: String, size: Int64,
                    call: (String, [String: Any]) async throws -> [String: Any],
                    progress: (Int64) -> Void) async throws {
        let scoped = FileDragAccess.begin(file)
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        if size == 0 {
            _ = try await call("files_write", ["action": "bytes", "path": phonePath, "hex": ""])
            progress(0)
            return
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sent: Int64 = 0
        var action = "bytes"
        var version: String?
        var created = false
        while sent < size {
            try Task.checkCancellation()
            let count = Int(min(Int64(chunk), size - sent))
            guard let data = try handle.read(upToCount: count), data.count == count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var args: [String: Any] = ["action": action, "path": phonePath, "hex": PhoneBytes.hex(data)]
            if action == "append-bytes" {
                guard let version else { throw CocoaError(.fileWriteUnknown) }
                args["targetVersion"] = version
            }
            let reply = try await call("files_write", args)
            created = true
            version = reply["targetVersion"] as? String ?? version
            if action == "append-bytes", (version ?? "").isEmpty { throw CocoaError(.fileWriteUnknown) }
            sent += Int64(data.count)
            progress(sent)
            action = "append-bytes"
        }
        if !created { throw CocoaError(.fileWriteUnknown) }
    }
}

/// Lets an in-app drag offer copy and move, so the cursor can follow the modifiers.
struct FileDragOperations: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.dragConfiguration(Self.configuration)
        } else {
            content
        }
    }

    @available(macOS 26.0, *)
    private static var configuration: DragConfiguration {
        var inside = DragConfiguration.OperationsWithinApp(allowCopy: true, allowMove: true)
        inside.allowAlias = false
        var outside = DragConfiguration.OperationsOutsideApp(allowCopy: true, allowMove: false)
        outside.allowAlias = false
        return DragConfiguration(operationsWithinApp: inside, operationsOutsideApp: outside)
    }
}

enum MacFolderTransfer {
    /// Moves or copies inside the Mac inbox. One name that fails does not stop the rest.
    static func apply(paths: [String], to folder: URL, effect: FileDragEffect) -> [String] {
        let manager = FileManager.default
        var failed: [String] = []
        var seen = Set<String>()
        for path in paths {
            let source = URL(fileURLWithPath: path).standardizedFileURL
            let name = source.lastPathComponent
            if name.isEmpty || FinderJunk.ignored(name) || !seen.insert(source.path).inserted { continue }
            let dest = folder.appendingPathComponent(name).standardizedFileURL
            if dest.path == source.path { continue }
            if isDirectory(source), dest.path.hasPrefix(source.path + "/") {
                failed.append(name)
                continue
            }
            if manager.fileExists(atPath: dest.path) {
                failed.append(name)
                continue
            }
            do {
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                if effect == .copy { try manager.copyItem(at: source, to: dest) }
                else { try manager.moveItem(at: source, to: dest) }
            } catch {
                failed.append(name)
            }
        }
        return failed
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
}

struct FilePageDrop: DropDelegate {
    var target: FileDragSide
    var inboxRoot: String
    var highlightKey: String
    var highlighted: Binding<String?>
    var perform: ([NSItemProvider], [String], FileDragModifiers) -> Void

    func dropEntered(info: DropInfo) { highlighted.wrappedValue = highlightKey }
    func dropExited(info: DropInfo) {
        if highlighted.wrappedValue == highlightKey { highlighted.wrappedValue = nil }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let proposal = Self.proposal(info: info, target: target, inboxRoot: inboxRoot)
        highlighted.wrappedValue = proposal.operation == .forbidden ? nil : highlightKey
        return proposal
    }
    func validateDrop(info: DropInfo) -> Bool {
        Self.proposal(info: info, target: target, inboxRoot: inboxRoot).operation != .forbidden
    }
    func performDrop(info: DropInfo) -> Bool {
        if highlighted.wrappedValue == highlightKey { highlighted.wrappedValue = nil }
        guard Self.proposal(info: info, target: target, inboxRoot: inboxRoot).operation != .forbidden else { return false }
        let providers = info.itemProviders(for: [.fileURL, .phoneStationFile, .macInboxGroup])
        let paths = FileDragPasteboard.paths()
        guard !providers.isEmpty || !paths.isEmpty else { return false }
        perform(providers, paths, .current)
        return true
    }

    static func proposal(info: DropInfo, target: FileDragSide, inboxRoot: String) -> DropProposal {
        FileDrag.proposal(hasPhone: info.hasItemsConforming(to: [.phoneStationFile]),
                          hasInbox: info.hasItemsConforming(to: [.macInboxGroup]),
                          urls: FileDragPasteboard.urls(), target: target, inboxRoot: inboxRoot)
    }
}

struct SegmentDrop: DropDelegate {
    var widths: [CGFloat]
    var inboxRoot: String
    var highlighted: Binding<String?>
    var perform: (Int, [NSItemProvider], [String], FileDragModifiers) -> Void

    func dropEntered(info: DropInfo) { _ = dropUpdated(info: info) }
    func dropExited(info: DropInfo) { highlighted.wrappedValue = nil }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let index = FileDrop.segmentIndex(x: info.location.x, widths: widths) else {
            highlighted.wrappedValue = nil
            return DropProposal(operation: .forbidden)
        }
        let source = FileDrop.dragSource(hasPhone: info.hasItemsConforming(to: [.phoneStationFile]),
                                          hasInbox: info.hasItemsConforming(to: [.macInboxGroup]),
                                          urls: FileDragPasteboard.urls(), inboxRoot: inboxRoot)
        guard let target = FileDrop.segmentTarget(index: index, source: source) else {
            highlighted.wrappedValue = nil
            return DropProposal(operation: .forbidden)
        }
        highlighted.wrappedValue = index == 0 ? "segment-phone" : "segment-inbox"
        return FileDrag.proposal(hasPhone: source == .phone, hasInbox: source == .macInbox,
                                 urls: FileDragPasteboard.urls(), target: target, inboxRoot: inboxRoot)
    }
    func validateDrop(info: DropInfo) -> Bool {
        dropUpdated(info: info)?.operation != .forbidden
    }
    func performDrop(info: DropInfo) -> Bool {
        guard let index = FileDrop.segmentIndex(x: info.location.x, widths: widths) else { return false }
        highlighted.wrappedValue = nil
        let providers = info.itemProviders(for: [.fileURL, .phoneStationFile, .macInboxGroup])
        let paths = FileDragPasteboard.paths()
        guard !providers.isEmpty || !paths.isEmpty else { return false }
        perform(index, providers, paths, .current)
        return true
    }
}

extension View {
    func fileDrop(target: FileDragSide, inboxRoot: String, highlightKey: String,
                  highlighted: Binding<String?>,
                  perform: @escaping ([NSItemProvider], [String], FileDragModifiers) -> Void) -> some View {
        onDrop(of: [.fileURL, .phoneStationFile, .macInboxGroup], delegate: FilePageDrop(
            target: target, inboxRoot: inboxRoot, highlightKey: highlightKey,
            highlighted: highlighted, perform: perform))
    }
}

/// Reads the real segment widths without taking clicks.
struct SegmentWidths: NSViewRepresentable {
    var onChange: ([CGFloat]) -> Void
    func makeNSView(context: Context) -> SegmentWidthProbe {
        let view = SegmentWidthProbe()
        view.onChange = onChange
        return view
    }
    func updateNSView(_ nsView: SegmentWidthProbe, context: Context) {
        nsView.onChange = onChange
        nsView.read()
    }
}

final class SegmentWidthProbe: NSView {
    var onChange: ([CGFloat]) -> Void = { _ in }
    private var last: [CGFloat] = []
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        read()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        read()
    }
    func read() {
        guard let control = Self.find(from: self) else { return }
        let values = Self.widths(of: control)
        guard values.count == control.segmentCount, values != last, values.contains(where: { $0 > 1 }) else { return }
        last = values
        onChange(values)
    }

    /// Segment frames are not a public cell API. Accessibility children match the drawn segments.
    static func widths(of control: NSSegmentedControl) -> [CGFloat] {
        let count = control.segmentCount
        guard count > 0, control.bounds.width > 1 else { return [] }
        let children = control.accessibilityChildren() ?? []
        var frames: [CGFloat] = []
        for child in children {
            let element = child as AnyObject
            let role = element.accessibilityRole?() as? NSAccessibility.Role
            guard role == .button || role == .radioButton || role == .checkBox else { continue }
            let frame = element.accessibilityFrame()
            if frame.width > 1 { frames.append(frame.width) }
        }
        if frames.count == count { return frames }
        let font = control.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        var text: [CGFloat] = []
        for index in 0..<count {
            let fixed = control.width(forSegment: index)
            if fixed > 1 {
                text.append(fixed)
                continue
            }
            let label = control.label(forSegment: index) ?? ""
            text.append(max((label as NSString).size(withAttributes: [.font: font]).width, 1))
        }
        let content = text.reduce(0, +)
        guard content > 0 else { return [] }
        let chrome = max(0, control.bounds.width - content) / CGFloat(count)
        return text.map { $0 + chrome }
    }

    /// The probe sits in the picker's background, so the control is a nearby sibling.
    private static func find(from view: NSView) -> NSSegmentedControl? {
        var current: NSView? = view
        while let node = current {
            if let parent = node.superview {
                for sibling in parent.subviews where sibling !== node {
                    if let found = search(sibling) { return found }
                }
            }
            current = node.superview
        }
        return nil
    }
    private static func search(_ view: NSView) -> NSSegmentedControl? {
        if let control = view as? NSSegmentedControl { return control }
        for child in view.subviews {
            if let found = search(child) { return found }
        }
        return nil
    }
}
