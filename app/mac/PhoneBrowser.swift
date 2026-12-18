import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class PhoneFilesModel: ObservableObject {
    enum Pane { case phone, received, trash }
    @Published var pane = Pane.phone
    @Published var phonePath = FileShare.phoneHome
    /// Bumped when a transfer finishes moving into the folder the page is showing.
    @Published var revision = 0
    var rememberedOwner: LibraryCacheKey?
    func open(_ path: String) {
        guard FileShare.browseAllowed(path) else { return }
        pane = .phone
        phonePath = path
    }
    func noteChange() { revision += 1 }
}

struct PhoneEntry: Identifiable {
    let name: String
    let path: String
    let directory: Bool
    let size: Int64
    let modified: Int64
    var isParent = false
    var id: String { isParent ? ".." : path }
    var symbol: String {
        if isParent { return "arrow.turn.up.left" }
        if directory { return "folder.fill" }
        switch (name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "webp", "gif": return "photo"
        case "mov", "mp4", "mkv": return "film"
        case "apk": return "shippingbox"
        case "zip", "gz", "rar": return "doc.zipper"
        case "mp3", "m4a", "flac": return "music.note"
        default: return "doc.text"
        }
    }
    /// 列表首行。存储根没有上一级；上一级本身不可浏览时也不给入口。
    static func parentDirectory(in folder: String) -> PhoneEntry? {
        guard folder != FileShare.phoneHome else { return nil }
        let parent = (folder as NSString).deletingLastPathComponent
        guard parent != folder, FileShare.browseAllowed(parent) else { return nil }
        return PhoneEntry(name: "...", path: parent, directory: true, size: 0, modified: 0, isParent: true)
    }
    static func listing(_ reply: [String: Any], at folder: String) throws -> [PhoneEntry] {
        guard reply["path"] as? String == folder, let entries = reply["entries"] as? [[String: Any]] else {
            throw ClipboardRPC.Failure(message: "无法读取目录列表，请刷新。")
        }
        return entries.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty, !name.contains("/"),
                  name != ".", name != "..", let type = item["type"] as? String, ["directory", "file"].contains(type)
            else { return nil }
            let path = folder + "/" + name
            guard FileShare.browseAllowed(path) else { return nil }
            return PhoneEntry(name: name, path: path, directory: type == "directory",
                              size: (item["size"] as? NSNumber)?.int64Value ?? 0,
                              modified: (item["mtime"] as? NSNumber)?.int64Value ?? 0)
        }
    }

    static func syncEntries(_ rows: [AdbDirectory.Row], at folder: String) -> [PhoneEntry] {
        AdbDirectory.visible(rows, in: folder).map { row in
            PhoneEntry(name: row.name, path: folder + "/" + row.name, directory: row.directory,
                       size: row.size, modified: row.modified)
        }
    }

    init(name: String, path: String, directory: Bool, size: Int64, modified: Int64, isParent: Bool = false) {
        self.name = name
        self.path = path
        self.directory = directory
        self.size = size
        self.modified = modified
        self.isParent = isParent
    }

    init(snapshot: FolderSnapshot, folder: String) {
        self.init(name: snapshot.name, path: folder + "/" + snapshot.name, directory: snapshot.directory,
                  size: snapshot.size, modified: snapshot.modified)
    }

    var snapshot: FolderSnapshot {
        FolderSnapshot(name: name, directory: directory, size: size, modified: modified)
    }
}

struct FilesWorkspace: View {
    @ObservedObject var station: Station
    var body: some View { PhoneBrowser(station: station, model: station.phoneFiles, route: station.workstationReadRoute) }
}

struct PhoneBrowser: View {
    @ObservedObject var station: Station
    @ObservedObject var model: PhoneFilesModel
    @ObservedObject private var folders: LibraryStore<String, [PhoneEntry]>
    @StationViewState private var selected = Set<String>()
    @StationViewState private var query = ""
    @AppStorage("browserShowsHidden") private var showHidden = false
    @StationViewState private var sort = [KeyPathComparator(\PhoneEntry.name, comparator: .localizedStandard)]
    @StationViewState private var notice = ""
    @StationViewState private var busy = false
    @StationViewState private var mutation: Task<Void, Never>?
    @StationViewState private var pending: PendingFile?
    @StationViewState private var trashTargets: [PhoneEntry] = []
    @StationViewState private var showQueue = false
    @StationViewState private var renaming: String?
    @StationViewState private var renameText = ""
    @StationViewState private var makingFolder = false
    @StationViewState private var folderName = ""
    @StationViewState private var claimed = Set<String>()
    @StationViewState private var highlighted: String?
    @StationViewState private var dragNote = ""
    @StationViewState private var dragSent: Int64 = 0
    @StationViewState private var dragTotal: Int64 = 0
    @StationViewState private var segmentWidths: [CGFloat] = []
    @StationViewState private var inboxRevision = 0
    @StationViewState private var preview: PreviewImage?
    @FocusState private var focusedField: Field?
    @FocusState private var searchFocused: Bool
    /// 文件页内容区宽度。窄于这个值时「发送到手机」只留图标。
    private static let sendTitleMinWidth: CGFloat = 860

    private enum Field: Hashable { case rename, newFolder }
    struct PendingFile {
        let entry: PhoneEntry
        let copy: Bool
        let version: String
    }
    struct PreviewImage: Identifiable {
        let id = UUID()
        let name: String
        let image: NSImage
    }
    static var receivedFolder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(FileShare.stationFolder, isDirectory: true)
    }
    let route: WorkstationReadRoute
    init(station: Station, model: PhoneFilesModel, route: WorkstationReadRoute) {
        self.station = station
        self.model = model
        self.route = route
        folders = station.library.folders
        restoreListed(model.phonePath)
    }
    private var owner: LibraryCacheKey {
        FolderOpen.owner(connected: route.available, current: route.cacheKey, remembered: model.rememberedOwner)
    }
    private var slot: LibraryStore<String, [PhoneEntry]>.Slot {
        folders.slot(model.phonePath, owner: owner)
    }
    private var entries: [PhoneEntry] { slot.value ?? [] }
    private var visible: [PhoneEntry] {
        let matches = entries.filter { (showHidden || !$0.name.hasPrefix(".")) &&
            (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
        let ordered = matches.sorted(using: sort)
        return ordered.filter(\.directory) + ordered.filter { !$0.directory }
    }
    /// 搜索时不插入「...」，避免它占住不匹配的结果。空目录仍保留这一行，用来离开当前文件夹。
    private var rows: [PhoneEntry] {
        guard query.isEmpty, let parent = PhoneEntry.parentDirectory(in: model.phonePath) else { return visible }
        return [parent] + visible
    }
    private var selectedEntries: [PhoneEntry] { rows.filter { !$0.isParent && selected.contains($0.id) } }
    private var selectedEntry: PhoneEntry? { selectedEntries.count == 1 ? selectedEntries[0] : nil }
    private var folderLoadID: String {
        "\(model.phonePath)|\(route.available)|\(route.device ?? "")|\(route.endpoint)|\(model.revision)"
    }
    private var inboxRoot: String { Self.receivedFolder.path }

    var body: some View {
        GeometryReader { geo in
            browser(showSendTitle: geo.size.width >= Self.sendTitleMinWidth)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    private func browser(showSendTitle: Bool) -> some View {
        VStack(alignment: .leading, spacing: StationSpace.sm) {
            HStack {
                Picker(StationL10n.text("文件位置"), selection: $model.pane) {
                    Text(StationL10n.text("手机存储")).tag(PhoneFilesModel.Pane.phone)
                    Text(StationL10n.text("Mac 收件夹")).tag(PhoneFilesModel.Pane.received)
                    Text(StationL10n.text("最近删除")).tag(PhoneFilesModel.Pane.trash)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .background { SegmentWidths { segmentWidths = $0 } }
                .overlay {
                    if highlighted == "segment-phone" || highlighted == "segment-inbox" {
                        segmentHighlight
                    }
                }
                .onDrop(of: [.fileURL, .phoneStationFile, .macInboxGroup], delegate: SegmentDrop(
                    widths: segmentWidths, inboxRoot: inboxRoot, highlighted: $highlighted,
                    perform: { index, providers, paths, modifiers in
                        dropOnSegment(index, providers: providers, externalPaths: paths, modifiers: modifiers)
                    }))
                Spacer(minLength: StationSpace.xxs)
                if !station.transfers.items.isEmpty {
                    LibraryButton(title: "传送队列", symbol: "arrow.left.arrow.right", iconOnly: true) { showQueue.toggle() }
                        .popover(isPresented: $showQueue) {
                            ScrollView { TransferList(queue: station.transfers).padding(StationSpace.md) }.frame(width: StationMetrics.controlCenterWidth, height: 240)
                        }
                }
                if model.pane == .received {
                    LibraryButton(title: "发送到手机", symbol: "square.and.arrow.up") { chooseUploads() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!route.available)
                        .help(StationL10n.text("发送到手机 Download/手机工位"))
                }
            }
            switch model.pane {
            case .phone: phonePane(showSendTitle: showSendTitle)
            case .received: ReceivedFiles(folder: Self.receivedFolder, revision: inboxRevision,
                                           highlighted: $highlighted, inboxRoot: inboxRoot,
                                           notice: $notice, dragNote: $dragNote, dragSent: $dragSent, dragTotal: $dragTotal,
                                           onDrop: { providers, paths, modifiers, folder in
                                               handleDrop(providers: providers, externalPaths: paths, modifiers: modifiers, phoneRow: nil, macFolder: folder)
                                           })
            case .trash: TrashBrowser(station: station)
            }
            StationOperationFeedback(station: station)
        }
        .libraryPageInsets()
        .onChange(of: model.phonePath) { _, _ in
            selected = []
            query = ""
            notice = ""
            renaming = nil
            makingFolder = false
        }
        .onChange(of: model.pane) { _, _ in notice = ""; selected = [] }
        .onAppear { installExporter(); station.phoneVolume.retry() }
        .sheet(item: $preview) { item in
            VStack(alignment: .leading, spacing: StationSpace.sm) {
                Text(item.name)
                    .stationText(.sectionTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(nsImage: item.image).resizable().scaledToFit().frame(maxWidth: 720, maxHeight: 640)
                HStack {
                    Spacer()
                    Button(StationL10n.text("关闭")) { preview = nil }.keyboardShortcut(.cancelAction)
                }
            }
            .padding(StationSpace.lg)
            .frame(minWidth: 360, minHeight: 240)
        }
        .alert(StationL10n.text("移入回收站？"), isPresented: Binding(get: { !trashTargets.isEmpty }, set: { if !$0 { trashTargets = [] } })) {
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("移入回收站"), role: .destructive) {
                let entries = trashTargets
                trashTargets = []
                perform({ try await trash(entries) }, deadline: FolderOpen.mutationTimeout)
            }
        } message: {
            if trashTargets.count == 1, let name = trashTargets.first?.name {
                Text(StationL10n.format("“{0}”可以从最近删除中恢复。", name))
            } else {
                Text(StationL10n.format("{0} 个项目可以从最近删除中恢复。", String(trashTargets.count)))
            }
        }
    }

    private func phonePane(showSendTitle: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: StationSpace.xs) {
                breadcrumbTrail.frame(maxWidth: .infinity, alignment: .leading)
                placeShortcuts
                LibrarySearch(prompt: "搜索当前文件夹", text: $query, searchFocused: $searchFocused)
                    .frame(maxWidth: 200)
                LibraryButton(title: "发送到手机", symbol: "square.and.arrow.up", iconOnly: !showSendTitle) {
                    chooseUploads()
                }
                .disabled(!route.available)
                .help(StationL10n.text("发送到手机 Download/手机工位"))
                .background(PhoneToolbarMarkView(title: "发送到手机"))
                LibraryButton(title: "安装 APK", symbol: "plus.rectangle.on.rectangle", iconOnly: !showSendTitle) {
                    chooseInstall()
                }
                .disabled(!route.available)
                .help(StationL10n.text("安装 APK"))
                .background(PhoneToolbarMarkView(title: "安装 APK"))
                LibraryButton(title: "新建文件夹", symbol: "folder.badge.plus", iconOnly: true) {
                    makingFolder = true
                    folderName = ""
                    focusedField = .newFolder
                }
                .disabled(!route.available || busy)
                .background(PhoneToolbarMarkView(title: "新建文件夹"))
                LibraryButton(title: "刷新", symbol: "arrow.clockwise", iconOnly: true) { refresh() }
                    .background(PhoneToolbarMarkView(title: "刷新"))
                LibraryButton(title: showHidden ? "当前显示隐藏项目" : "当前不显示隐藏项目",
                              symbol: showHidden ? "eye.slash" : "eye", iconOnly: true) { showHidden.toggle() }
                    .background(PhoneToolbarMarkView(title: showHidden ? "当前显示隐藏项目" : "当前不显示隐藏项目"))
            }
            .padding(.horizontal, StationSpace.sm)
            .padding(.vertical, StationSpace.xs)
            .frame(minHeight: 44)
            .overlay(alignment: .topLeading) {
                RefreshShortcut(enabled: !searchFocused && focusedField == nil, action: refresh)
                    .frame(width: 1, height: 1)
            }
            if makingFolder {
                HStack(spacing: StationSpace.xs) {
                    Image(systemName: "folder.badge.plus").foregroundStyle(.secondary)
                    TextField(StationL10n.text("文件夹名称"), text: $folderName)
                        .textFieldStyle(.plain)
                        .stationText(.body)
                        .focused($focusedField, equals: .newFolder)
                        .onSubmit { commitFolder() }
                        .onExitCommand { makingFolder = false; folderName = "" }
                    Button(StationL10n.text("创建")) { commitFolder() }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(!route.available || busy)
                    Button(StationL10n.text("取消")) { makingFolder = false; folderName = "" }
                        .controlSize(.small)
                }
                .padding(.horizontal, StationSpace.sm)
                .padding(.bottom, StationSpace.xs)
            }
            StationRows.groupDivider
            folderBody
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            statusStrip
            StationRows.groupDivider
            actionBar
        }
        .librarySurface()
        .task(id: folderLoadID) { readFolder(model.phonePath, force: false) }
    }

    @ViewBuilder private var folderBody: some View {
        if !route.available && slot.value == nil {
            LibraryConnection(station: station, detail: "连接后可以浏览手机共享存储。")
        } else if slot.waiting {
            LibraryMessage(symbol: "folder", title: "正在读取文件夹", loading: true)
        } else if !slot.blockingFailure.isEmpty {
            LibraryReadError(station: station, message: slot.blockingFailure) { refresh() }
        } else if rows.isEmpty {
            LibraryMessage(symbol: "folder", title: query.isEmpty ? "没有可见项目" : "没有匹配的文件",
                           actionTitle: query.isEmpty ? nil : "清除搜索") { query = "" }
                .fileDrop(target: .phone, inboxRoot: inboxRoot, highlightKey: "phone-list", highlighted: $highlighted) { providers, paths, modifiers in
                    handleDrop(providers: providers, externalPaths: paths, modifiers: modifiers, phoneRow: nil, macFolder: nil)
                }
        } else {
            Table(of: PhoneEntry.self, selection: $selected, sortOrder: $sort) {
                TableColumn(StationL10n.text("名称"), value: \.name) { entry in
                    nameCell(entry).fileDrop(target: .phone, inboxRoot: inboxRoot,
                                              highlightKey: entry.directory ? entry.id : "phone-list", highlighted: $highlighted) { providers, paths, modifiers in
                        handleDrop(providers: providers, externalPaths: paths, modifiers: modifiers, phoneRow: entry, macFolder: nil)
                    }
                }
                TableColumn(StationL10n.text("修改时间"), value: \.modified) { entry in
                    Group {
                        if entry.modified > 0 {
                            Text(Date(timeIntervalSince1970: Double(entry.modified) / 1000), format: .dateTime.month().day().hour().minute())
                                .stationText(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .fileDrop(target: .phone, inboxRoot: inboxRoot,
                              highlightKey: entry.directory ? entry.id : "phone-list", highlighted: $highlighted) { providers, paths, modifiers in
                        handleDrop(providers: providers, externalPaths: paths, modifiers: modifiers, phoneRow: entry, macFolder: nil)
                    }
                }.width(min: 90, ideal: 128, max: 160)
                TableColumn(StationL10n.text("大小"), value: \.size) { entry in
                    Text(entry.directory ? "—" : TransferBytes.text(entry.size))
                        .stationText(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .fileDrop(target: .phone, inboxRoot: inboxRoot,
                                  highlightKey: entry.directory ? entry.id : "phone-list", highlighted: $highlighted) { providers, paths, modifiers in
                            handleDrop(providers: providers, externalPaths: paths, modifiers: modifiers, phoneRow: entry, macFolder: nil)
                        }
                }.width(min: 52, ideal: 70, max: 95)
            } rows: {
                ForEach(rows) { entry in
                    TableRow(entry)
                        .itemProvider {
                            guard !entry.isParent else { return nil }
                            let item = dragItem(entry)
                            FileDragHandoff.beginPhone(item)
                            return PhoneDragExporter.provider(item)
                        }
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first, let entry = rows.first(where: { $0.id == id }) {
                    if entry.isParent { Button(StationL10n.text("上一级")) { model.open(entry.path) } }
                    else { actions(entry) }
                }
            } primaryAction: { ids in
                if let id = ids.first, let entry = rows.first(where: { $0.id == id }) { openEntry(entry) }
            }
            .fileDrop(target: .phone, inboxRoot: inboxRoot, highlightKey: "phone-list", highlighted: $highlighted) { providers, paths, modifiers in
                handleDrop(providers: providers, externalPaths: paths, modifiers: modifiers, phoneRow: nil, macFolder: nil)
            }
            .modifier(FileDragOperations())
            .overlay {
                if highlighted == "phone-list" {
                    RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var segmentHighlight: some View {
        let index = highlighted == "segment-inbox" ? 1 : 0
        let widths = segmentWidths
        let offset = widths.prefix(index).reduce(0, +)
        let width = index < widths.count ? widths[index] : 0
        return HStack(spacing: 0) {
            Color.clear.frame(width: offset)
            RoundedRectangle(cornerRadius: StationRadius.xs, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .frame(width: max(width, 1))
            Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
    }

    private func nameCell(_ entry: PhoneEntry) -> some View {
        HStack(spacing: StationSpace.xs) {
            Image(systemName: entry.symbol)
                .frame(width: StationMetrics.rowIconWidth)
                .foregroundStyle(entry.isParent || !entry.directory ? Color.secondary : Color.accentColor)
            if renaming == entry.path {
                TextField(StationL10n.text("名称"), text: $renameText)
                    .textFieldStyle(.plain)
                    .stationText(.body)
                    .focused($focusedField, equals: .rename)
                    .onSubmit { commitRename(entry) }
                    .onExitCommand { renaming = nil }
            } else {
                Text(entry.isParent ? "..." : entry.name)
                    .stationText(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, StationSpace.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if highlighted == entry.id {
                RoundedRectangle(cornerRadius: StationRadius.xs, style: .continuous)
                    .fill(Color.accentColor.opacity(0.18))
            }
        }
        .accessibilityLabel(entry.isParent ? StationL10n.text("上一级") : entry.name)
    }

    private var crumbs: [String] {
        var paths = [FileShare.phoneHome]
        guard model.phonePath.hasPrefix(FileShare.phoneHome) else { return paths }
        var built = FileShare.phoneHome
        for part in model.phonePath.dropFirst(FileShare.phoneHome.count).split(separator: "/") where !part.isEmpty {
            built += "/" + part
            guard FileShare.browseAllowed(built) else { break }
            paths.append(built)
        }
        return paths
    }

    private var breadcrumbTrail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: StationSpace.xxs) {
                ForEach(Array(crumbs.enumerated()), id: \.element) { index, path in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    let title = path == FileShare.phoneHome ? StationL10n.text("手机存储") : (path as NSString).lastPathComponent
                    if path == model.phonePath {
                        Text(title)
                            .stationText(.label)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, StationSpace.xxs)
                    } else {
                        Button(title) { model.open(path) }
                            .buttonStyle(.plain)
                            .stationText(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, StationSpace.xxs)
                            .padding(.vertical, 2)
                            .background { HoverWash(radius: StationRadius.xs) }
                            .help(title)
                    }
                }
            }
        }
        .frame(height: 24)
        .help(model.phonePath)
    }

    private var placeShortcuts: some View {
        HStack(spacing: StationSpace.xxs) {
            placeShortcut("下载", FileShare.phoneHome + "/Download")
            placeShortcut("相机", FileShare.phoneHome + "/DCIM/Camera")
            placeShortcut("截图", FileShare.phoneHome + "/Pictures/Screenshots")
            placeShortcut("微信", FileShare.phoneHome + "/Pictures/WeiXin")
        }
    }

    private func placeShortcut(_ title: String, _ path: String) -> some View {
        Button(StationL10n.text(title)) { model.open(path) }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(busy)
    }

    private var statusStrip: some View {
        let items = station.transfers.items
        let running = items.contains { $0.state == .queued || $0.state == .sending }
        let active = items.last { $0.state == .sending } ?? items.last { $0.state == .queued }
        let failed = items.filter { $0.state == .failed }.map(\.displayName)
        let show = (!route.available && slot.value != nil) || !slot.refreshFailure.isEmpty || !notice.isEmpty
            || pending != nil || running || !failed.isEmpty || busy || slot.refreshing || !dragNote.isEmpty
        return VStack(alignment: .leading, spacing: StationSpace.xxs) {
            if !route.available && slot.value != nil {
                Text(StationL10n.text("未连接")).foregroundStyle(StationPalette.caution)
            }
            if !slot.refreshFailure.isEmpty {
                Text(StationL10n.text(slot.refreshFailure)).foregroundStyle(StationPalette.caution)
            }
            if !notice.isEmpty {
                Text(notice).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let pending {
                HStack(spacing: StationSpace.xs) {
                    Text(pending.entry.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: StationSpace.xxs)
                    Button(StationL10n.text(pending.copy ? "复制到这里" : "移动到这里")) { paste(pending) }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(!route.available || busy)
                    Button(StationL10n.text("取消")) { self.pending = nil }.controlSize(.small)
                }
            }
            if !dragNote.isEmpty {
                HStack(spacing: StationSpace.xs) {
                    ProgressView(value: dragTotal > 0 ? Double(dragSent) / Double(dragTotal) : nil)
                        .controlSize(.small)
                    Text(dragNote).lineLimit(1).truncationMode(.middle)
                    Text("\(TransferBytes.text(dragSent)) / \(TransferBytes.text(dragTotal))")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            } else if running, let active {
                HStack(spacing: StationSpace.xs) {
                    ProgressView(value: active.total > 0 ? Double(active.sent) / Double(active.total) : nil)
                        .controlSize(.small)
                    Text(active.displayName).lineLimit(1).truncationMode(.middle)
                    Text("\(TransferBytes.text(active.sent)) / \(TransferBytes.text(active.total))")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            } else if !failed.isEmpty {
                Text(StationL10n.format("未完成：{0}", failed.joined(separator: "、")))
                    .foregroundStyle(StationPalette.caution).textSelection(.enabled)
            } else if busy || slot.refreshing {
                HStack(spacing: StationSpace.xs) {
                    ProgressView().controlSize(.small).accessibilityLabel(StationL10n.text("正在更新"))
                    if busy {
                        Button(StationL10n.text("取消")) { cancelMutation() }.controlSize(.small)
                    }
                }
            }
        }
        .stationText(.caption)
        .padding(.horizontal, show ? StationSpace.sm : 0)
        .padding(.vertical, show ? StationSpace.xs : 0)
        .frame(maxWidth: .infinity, alignment: show ? .leading : .center)
    }

    private var actionBar: some View {
        HStack(spacing: StationSpace.xs) {
            if selected == [".."], let parent = rows.first(where: \.isParent) {
                Text(StationL10n.text("上一级")).lineLimit(1)
                Spacer(minLength: StationSpace.xxs)
                LibraryButton(title: "上一级", symbol: "arrow.up") { model.open(parent.path) }
                    .controlSize(.small).disabled(busy)
            } else if selectedEntries.count > 1 {
                Text(StationL10n.format("{0} 个项目", String(selectedEntries.count))).foregroundStyle(.secondary)
                Spacer(minLength: StationSpace.xxs)
                if selectedEntries.allSatisfy({ !$0.directory }) {
                    LibraryButton(title: "送到 Mac", symbol: "square.and.arrow.down") { download(selectedEntries) }
                        .controlSize(.small).disabled(busy || !route.available)
                }
                LibraryButton(title: "移入回收站", symbol: "trash") { trashTargets = selectedEntries }
                    .controlSize(.small).disabled(busy || !route.available)
            } else if let entry = selectedEntry {
                Image(systemName: entry.symbol).foregroundStyle(entry.directory ? Color.accentColor : .secondary)
                Text(entry.name).lineLimit(1).truncationMode(.middle)
                if !entry.directory {
                    Text(TransferBytes.text(entry.size)).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: StationSpace.xxs)
                LibraryButton(title: "打开", symbol: entry.directory ? "folder" : "eye") { openEntry(entry) }
                    .buttonStyle(.borderedProminent).controlSize(.small).disabled(busy)
                if !entry.directory && entry.name.lowercased().hasSuffix(".apk") {
                    LibraryButton(title: "安装到手机", symbol: "square.and.arrow.down.on.square") {
                        station.installPhonePackage(path: entry.path)
                    }
                    .controlSize(.small).disabled(busy || !route.available)
                }
                if !entry.directory {
                    LibraryButton(title: "送到 Mac", symbol: "square.and.arrow.down") { download([entry]) }
                        .controlSize(.small).disabled(busy || !route.available)
                }
                LibraryButton(title: "重命名", symbol: "pencil") { beginRename(entry) }
                    .controlSize(.small).disabled(busy || !route.available)
                LibraryButton(title: "移动", symbol: "arrow.right.doc.on.clipboard") { stage(entry, copy: false) }
                    .controlSize(.small).disabled(busy || !route.available)
                LibraryButton(title: "移入回收站", symbol: "trash") { trashTargets = [entry] }
                    .controlSize(.small).disabled(busy || !route.available)
            } else {
                Text(slot.value != nil && slot.blockingFailure.isEmpty ? StationL10n.format("{0} 个项目", String(visible.count)) : "—")
                    .foregroundStyle(.secondary)
            }
        }
        .stationText(.caption)
        .padding(.horizontal, StationSpace.sm)
        .frame(minHeight: StationMetrics.rowMinHeight)
    }

    @ViewBuilder private func actions(_ entry: PhoneEntry) -> some View {
        Group {
            Button(StationL10n.text("打开")) { openEntry(entry) }
            if !entry.directory && entry.name.lowercased().hasSuffix(".apk") {
                Button(StationL10n.text("安装到手机")) { station.installPhonePackage(path: entry.path) }
            }
            if !entry.directory { Button(StationL10n.text("送到 Mac")) { download([entry]) } }
            Divider()
            Button(StationL10n.text("重命名")) { beginRename(entry) }
            if !entry.directory { Button(StationL10n.text("复制到…")) { stage(entry, copy: true) } }
            Button(StationL10n.text("移动")) { stage(entry, copy: false) }
            Divider()
            Button(StationL10n.text("移入回收站"), role: .destructive) { trashTargets = [entry] }
        }.disabled(!route.available || busy)
    }

    private func refresh() { readFolder(model.phonePath, force: true) }

    private func changedFiles() {
        station.library.phoneFilesChanged(route.cacheKey, except: model.phonePath)
        readFolder(model.phonePath, force: true)
    }

    private func restoreListed(_ folder: String) {
        if route.available { model.rememberedOwner = route.cacheKey }
        let owner = FolderOpen.owner(connected: route.available, current: route.cacheKey, remembered: model.rememberedOwner)
        guard folders.slot(folder, owner: owner).value == nil else { return }
        let device = FolderCache.resolvedDevice(device: owner.device ?? route.device, endpoint: owner.endpoint)
        guard let rows = FolderCache.load(directory: FolderCache.supportDirectory, device: device, path: folder) else { return }
        folders.present(folder, owner: owner, rows.map { PhoneEntry(snapshot: $0, folder: folder) })
    }

    /// A cached list is drawn before the phone is checked. Disconnect keeps that list and says 未连接.
    private func readFolder(_ folder: String, force: Bool) {
        if route.available { model.rememberedOwner = route.cacheKey }
        let owner = FolderOpen.owner(connected: route.available, current: route.cacheKey, remembered: model.rememberedOwner)
        let device = FolderCache.resolvedDevice(device: owner.device ?? route.device, endpoint: owner.endpoint)
        if folders.slot(folder, owner: owner).value == nil,
           let cached = FolderCache.load(directory: FolderCache.supportDirectory, device: device, path: folder) {
            folders.present(folder, owner: owner, cached.map { PhoneEntry(snapshot: $0, folder: folder) })
        }
        let hasCache = folders.slot(folder, owner: owner).value != nil
        switch FolderOpen.plan(hasCache: hasCache, connected: route.available) {
        case .showOffline, .offlineEmpty:
            return
        case .showThenVerify, .wait:
            break
        }
        let session = route
        let reader = station
        let endpoint = AdbDeviceStream.Endpoint.configured(ProcessInfo.processInfo.environment)
        let directory = FolderCache.supportDirectory
        let budget = hasCache ? FolderOpen.shownCheckTimeout : 45
        let fetch: @MainActor () async throws -> [PhoneEntry] = {
            try await FolderOpen.within(budget) {
                let listed = try await PhoneDirectory.list(folder: folder, serial: session.device, endpoint: endpoint, page: { offset in
                    try await reader.libraryCall(session, "files_list", [
                        "path": folder, "offset": offset, "limit": FileShare.browserPage
                    ], timeout: budget)
                }, reveal: { shown in
                    Task { @MainActor in folders.reveal(folder, owner: owner, shown) }
                })
                try? FolderCache.save(directory: directory, device: device, path: folder, rows: listed.map(\.snapshot))
                FolderCache.rememberDevice(device)
                return listed
            }
        }
        if force { folders.reload(folder, owner: owner, session: session, fetch: fetch) }
        else { folders.ensure(folder, owner: owner, session: session, fetch: fetch) }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void, deadline: TimeInterval? = nil) {
        guard !busy, route.available else { return }
        busy = true
        notice = ""
        let task = Task { @MainActor in
            defer { busy = false; mutation = nil }
            do {
                if let deadline { try await FolderOpen.within(deadline) { try await work() } }
                else { try await work() }
            } catch is CancellationError {}
            catch { notice = StationL10n.text(error.localizedDescription) }
        }
        mutation = task
    }

    private func cancelMutation() {
        mutation?.cancel()
    }

    private func installExporter() {
        PhoneDragExporter.pull = { [weak station] item in
            guard let station else { throw CocoaError(.fileReadNoSuchFile) }
            return try await station.exportDragged(item)
        }
    }

    private func dragItem(_ entry: PhoneEntry) -> PhoneDragItem {
        let ids = FileDrop.draggedIDs(anchor: entry.id, selected: selected, ordered: rows.map(\.id))
        let paths = ids.compactMap { id in rows.first { $0.id == id }?.path }
        return PhoneDragItem(path: entry.path, name: entry.name, directory: entry.directory, group: paths.isEmpty ? [entry.path] : paths)
    }

    private func claim(_ paths: [String]) -> [String] {
        var fresh: [String] = []
        for path in paths where !path.isEmpty && claimed.insert(path).inserted { fresh.append(path) }
        return fresh
    }

    private func dropOnSegment(_ index: Int, providers: [NSItemProvider], externalPaths: [String], modifiers: FileDragModifiers) {
        guard !busy else { return }
        let stored = index == 0 && modifiers.contains(.command) ? FileDragStage.hold(externalPaths) : externalPaths
        busy = true
        let handed = FileDragHandoff.consume(providers: providers)
        let task = Task { @MainActor in
            let payload = await FileDrag.load(providers, externalPaths: stored, inboxPaths: handed.inbox, phone: handed.phone)
            let source = payloadSource(payload)
            guard let target = FileDrop.segmentTarget(index: index, source: source) else {
                stored.forEach(FileDragStage.abandon)
                busy = false
                return
            }
            busy = false
            if target == .phone {
                handleDrop(providers: providers, externalPaths: stored, modifiers: modifiers, phoneRow: nil, macFolder: nil, loaded: payload)
            } else {
                stored.forEach(FileDragStage.abandon)
                handleDrop(providers: providers, externalPaths: externalPaths, modifiers: modifiers, phoneRow: nil, macFolder: Self.receivedFolder, loaded: payload)
            }
        }
        mutation = task
    }

    private func handleDrop(providers: [NSItemProvider], externalPaths: [String], modifiers: FileDragModifiers, phoneRow: PhoneEntry?, macFolder: URL?,
                            loaded: FileDragPayload? = nil) {
        if loaded == nil, let macFolder, FileDragHandoff.leaveForChild(providers: providers, folder: macFolder) {
            return
        }
        guard !busy else { return }
        let handed = loaded == nil ? FileDragHandoff.consume(providers: providers) : (inbox: [String](), phone: PhoneDragItem?.none)
        let stored = loaded == nil && macFolder == nil && modifiers.contains(.command) ? FileDragStage.hold(externalPaths) : externalPaths
        busy = true
        notice = ""
        dragNote = ""
        dragSent = 0
        dragTotal = 0
        let task = Task { @MainActor in
            var cancelled = false
            defer {
                busy = false
                mutation = nil
                dragNote = ""
                dragSent = 0
                dragTotal = 0
                if cancelled { notice = StationL10n.text("已取消") }
            }
            let payload: FileDragPayload
            if let loaded { payload = loaded }
            else { payload = await FileDrag.load(providers, externalPaths: stored, inboxPaths: handed.inbox, phone: handed.phone) }
            if Task.isCancelled { cancelled = true; return }
            let failed: [String]
            if let macFolder {
                failed = await dropOnMac(payload, folder: macFolder, modifiers: modifiers)
                inboxRevision += 1
            } else {
                guard let dest = dropFolder(phoneRow) else { return }
                failed = await dropOnPhone(payload, folder: dest, modifiers: modifiers)
            }
            if Task.isCancelled { cancelled = true; return }
            if !failed.isEmpty { notice = StationL10n.format("未完成：{0}", failed.joined(separator: "、")) }
        }
        mutation = task
    }

    private func payloadSource(_ payload: FileDragPayload) -> FileDragSide {
        if !payload.phone.isEmpty { return .phone }
        let paths = payload.inboxPaths + payload.urls.map(\.path)
        if !paths.isEmpty, paths.allSatisfy({ FileDrop.side(path: $0, inboxRoot: inboxRoot) == .macInbox }) {
            return .macInbox
        }
        return .finder
    }

    private func dropOnPhone(_ payload: FileDragPayload, folder: String, modifiers: FileDragModifiers) async -> [String] {
        var failed: [String] = []
        var phones = payload.phone
        var files: [URL] = payload.inboxPaths.map { URL(fileURLWithPath: $0) }
        for url in payload.urls {
            if let item = PhoneDragExporter.exported[url.path] { phones.append(item) }
            else { files.append(url) }
        }
        if !phones.isEmpty {
            var paths: [String] = []
            for item in phones {
                for path in (item.group.isEmpty ? [item.path] : item.group) where !paths.contains(path) { paths.append(path) }
            }
            failed.append(contentsOf: await moveOnPhone(paths, to: folder))
        }
        let locals = files.filter { !FinderJunk.ignored($0.lastPathComponent) }
        let packages = locals.filter { $0.pathExtension.lowercased() == "apk" }
        let uploads = locals.filter { $0.pathExtension.lowercased() != "apk" }
        if !locals.isEmpty {
            guard route.available else {
                notice = StationL10n.text("手机未连接")
                return failed + locals.map(\.lastPathComponent)
            }
        }
        for url in packages {
            FileDragStage.abandon(url.path)
            if station.enqueueInstall(url) == nil { failed.append(url.lastPathComponent) }
        }
        if !uploads.isEmpty {
            failed.append(contentsOf: await upload(uploads, to: folder, modifiers: modifiers))
        }
        return failed
    }

    private func dropOnMac(_ payload: FileDragPayload, folder: URL, modifiers: FileDragModifiers) async -> [String] {
        var failed: [String] = []
        var local = payload.inboxPaths
        var phones = payload.phone
        for url in payload.urls {
            if let item = PhoneDragExporter.exported[url.path] { phones.append(item) }
            else if FileDrop.side(path: url.path, inboxRoot: inboxRoot) == .macInbox { local.append(url.path) }
        }
        if !local.isEmpty {
            let effect = FileDrop.effect(from: .macInbox, onto: .macInbox, modifiers: modifiers) ?? .move
            failed.append(contentsOf: MacFolderTransfer.apply(paths: local, to: folder, effect: effect))
        }
        if !phones.isEmpty {
            failed.append(contentsOf: await savePhones(phones, to: folder, modifiers: modifiers))
        }
        return failed
    }

    private func moveOnPhone(_ paths: [String], to folder: String) async -> [String] {
        let fresh = claim(paths)
        guard !fresh.isEmpty else { return [] }
        defer { claimed.subtract(fresh) }
        guard route.available else {
            notice = StationL10n.text("手机未连接")
            return fresh.map { ($0 as NSString).lastPathComponent }
        }
        var failed: [String] = []
        for path in fresh {
            if Task.isCancelled { break }
            let name = (path as NSString).lastPathComponent
            guard let dest = Self.child(name, in: folder) else { failed.append(name); continue }
            if dest == path { continue }
            if dest.hasPrefix(path + "/") { failed.append(name); continue }
            do {
                let version = try await station.libraryStat(route, path: path, timeout: FolderOpen.mutationTimeout).version
                _ = try await station.libraryCall(route, "files_manage", [
                    "action": "move", "path": path, "to": dest, "targetVersion": version
                ], timeout: FolderOpen.mutationTimeout)
            } catch {
                failed.append(name)
            }
        }
        changedFiles()
        return failed
    }

    private func upload(_ files: [URL], to folder: String, modifiers: FileDragModifiers) async -> [String] {
        var failed: [String] = []
        var changed = false
        for url in files {
            if Task.isCancelled { break }
            let name = url.lastPathComponent
            let source = FileDrop.side(path: url.path, inboxRoot: inboxRoot)
            guard let effect = FileDrop.effect(from: source, onto: .phone, modifiers: modifiers),
                  let dest = Self.child(name, in: folder) else {
                FileDragStage.abandon(url.path)
                failed.append(name)
                continue
            }
            let scoped = FileDragAccess.begin(url)
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true, let size = values?.fileSize,
                  Int64(size) >= 0, Int64(size) <= FileShare.maxShareBytes else {
                failed.append(name)
                continue
            }
            switch await phoneFileExists(dest) {
            case .some(true):
                FileDragStage.abandon(url.path)
                failed.append(name)
                continue
            case nil:
                FileDragStage.abandon(url.path)
                failed.append(name)
                continue
            case .some(false):
                break
            }
            dragNote = name
            dragTotal = Int64(size)
            dragSent = 0
            var started = false
            do {
                started = true
                try await FileChannelWriter.put(file: url, phonePath: dest, size: Int64(size), call: { tool, args in
                    try await station.libraryCall(route, tool, args, timeout: 45)
                }, progress: { sent in
                    dragSent = sent
                })
                let stat = try await station.libraryStat(route, path: dest, timeout: 45)
                guard stat.size == Int64(size) else { throw CocoaError(.fileReadCorruptFile) }
                changed = true
            } catch is CancellationError {
                FileDragStage.abandon(url.path)
                if started { await trashPhone(dest) }
                break
            } catch {
                FileDragStage.abandon(url.path)
                if started { await trashPhone(dest) }
                failed.append(name)
                continue
            }
            if effect == .move {
                if FileDragStage.isStaged(url.path) {
                    if let left = FileDragStage.completeMove(url.path) { failed.append(left) }
                } else if url.deletingLastPathComponent().lastPathComponent.hasPrefix("phonestation-drag-") {
                    failed.append(name)
                } else {
                    do { try FileManager.default.removeItem(at: url) }
                    catch { failed.append(name) }
                }
            } else {
                FileDragStage.abandon(url.path)
            }
        }
        if changed { changedFiles() }
        return failed
    }

    private func savePhones(_ items: [PhoneDragItem], to folder: URL, modifiers: FileDragModifiers) async -> [String] {
        guard let effect = FileDrop.effect(from: .phone, onto: .macInbox, modifiers: modifiers) else { return [] }
        guard route.available else {
            notice = StationL10n.text("手机未连接")
            return items.map(\.name)
        }
        var paths: [String] = []
        var directories = Set<String>()
        for item in items {
            for path in (item.group.isEmpty ? [item.path] : item.group) where !paths.contains(path) { paths.append(path) }
            if item.directory { directories.insert(item.path) }
        }
        let fresh = claim(paths)
        defer { claimed.subtract(fresh) }
        guard !fresh.isEmpty else { return [] }
        var failed: [String] = []
        var keptCopy = false
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for path in fresh {
            if Task.isCancelled { break }
            let name = (path as NSString).lastPathComponent
            if directories.contains(path) { failed.append(name); continue }
            let dest = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: dest.path) { failed.append(name); continue }
            do {
                let reply = try await station.libraryCall(route, "files_stat", ["path": path], timeout: 45)
                guard reply["type"] as? String == "file", let version = reply["targetVersion"] as? String, !version.isEmpty,
                      let size = (reply["size"] as? NSNumber)?.int64Value, size >= 0, size <= FileShare.maxShareBytes else {
                    failed.append(name)
                    continue
                }
                dragNote = name
                dragTotal = size
                dragSent = 0
                let outcome = await station.deliverFile(path: path, version: version, size: size, route: route,
                                                         to: dest, move: false, collision: .conflict)
                guard case .saved = outcome else { failed.append(name); continue }
                dragSent = size
                if effect == .move { keptCopy = true }
            } catch {
                failed.append(name)
            }
        }
        changedFiles()
        if keptCopy && failed.isEmpty {
            notice = StationL10n.text("已保存副本，手机上的文件还在。")
        }
        return failed
    }

    /// `true` when a regular file is already there. `false` when the phone says it is missing.
    private func phoneFileExists(_ path: String) async -> Bool? {
        do {
            _ = try await station.libraryStat(route, path: path, timeout: 20)
            return true
        } catch {
            if error.localizedDescription.contains("没有这个文件") { return false }
            return nil
        }
    }

    private func trashPhone(_ path: String) async {
        guard let stat = try? await station.libraryStat(route, path: path, timeout: 20) else { return }
        _ = try? await station.libraryCall(route, "trash_put", ["path": path, "targetVersion": stat.version], timeout: 20)
    }

    private func dropFolder(_ row: PhoneEntry?) -> String? {
        FileDrop.destination(current: model.phonePath, rowPath: row?.path,
                             rowIsDirectory: row?.directory ?? false, rowIsParent: row?.isParent ?? false)
    }

    private func openEntry(_ entry: PhoneEntry) {
        if entry.isParent || entry.directory {
            model.open(entry.path)
            return
        }
        if Self.isImage(entry.name) {
            previewImage(entry)
            return
        }
        // Opening the volume URL faccessat's this process's own WebDAV server. Save a local copy instead.
        download([entry], openAfter: true)
    }

    private func previewImage(_ entry: PhoneEntry) {
        perform {
            let stat = try await station.libraryStat(route, path: entry.path)
            guard stat.size >= 0, stat.size <= FileShare.maxShareBytes else { throw FileTransfer.Failure.refused }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("phonestation-preview-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let outcome = await station.deliverFile(path: entry.path, version: stat.version, size: stat.size, route: route,
                                                     to: folder.appendingPathComponent("preview"), move: false, collision: .conflict)
            guard case .saved(let url, _) = outcome, let image = PreviewFit.image(at: url), image.isValid else {
                if case .notSaved(let code) = outcome { throw DeliveryFailure(code: code) }
                throw FileTransfer.Failure.incomplete
            }
            preview = PreviewImage(name: entry.name, image: image)
        }
    }

    private func beginRename(_ entry: PhoneEntry) {
        guard !entry.isParent else { return }
        renaming = entry.path
        renameText = entry.name
        focusedField = .rename
    }

    private func commitRename(_ entry: PhoneEntry) {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        guard name != entry.name else { return }
        let folder = model.phonePath
        perform({
            guard let dest = Self.child(name, in: folder) else { throw ClipboardRPC.Failure(message: "这个名字不能用") }
            let version = try await station.libraryStat(route, path: entry.path, timeout: FolderOpen.mutationTimeout).version
            _ = try await station.libraryCall(route, "files_manage", [
                "action": "move", "path": entry.path, "to": dest, "targetVersion": version
            ], timeout: FolderOpen.mutationTimeout)
            selected = [dest]
            changedFiles()
        }, deadline: FolderOpen.mutationTimeout)
    }

    private func commitFolder() {
        let name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        makingFolder = false
        folderName = ""
        guard !name.isEmpty else { return }
        let folder = model.phonePath
        perform({
            guard let dest = Self.child(name, in: folder) else { throw ClipboardRPC.Failure(message: "这个名字不能用") }
            _ = try await station.libraryCall(route, "files_manage", ["action": "mkdir", "path": dest], timeout: FolderOpen.mutationTimeout)
            selected = [dest]
            changedFiles()
        }, deadline: FolderOpen.mutationTimeout)
    }

    private func stage(_ entry: PhoneEntry, copy: Bool) {
        guard !entry.isParent else { return }
        perform({
            let stat = try await station.libraryStat(route, path: entry.path, timeout: FolderOpen.mutationTimeout)
            pending = PendingFile(entry: entry, copy: copy, version: stat.version)
            notice = StationL10n.text("打开目标文件夹，然后在列表下方确认。")
        }, deadline: FolderOpen.mutationTimeout)
    }

    private func paste(_ file: PendingFile) {
        let folder = model.phonePath
        guard let dest = Self.child(file.entry.name, in: folder) else { return }
        if dest == file.entry.path {
            pending = nil
            notice = StationL10n.format("“{0}”已在这个文件夹里，没有覆盖。", file.entry.name)
            return
        }
        perform({
            _ = try await station.libraryCall(route, "files_manage", [
                "action": file.copy ? "copy" : "move", "path": file.entry.path, "to": dest, "targetVersion": file.version
            ], timeout: FolderOpen.mutationTimeout)
            pending = nil
            selected = [dest]
            changedFiles()
            notice = StationL10n.text("完成")
        }, deadline: FolderOpen.mutationTimeout)
    }

    private func trash(_ entries: [PhoneEntry]) async throws {
        var failed: [String] = []
        for entry in entries where !entry.isParent {
            do {
                let version = try await station.libraryStat(route, path: entry.path, timeout: FolderOpen.mutationTimeout).version
                _ = try await station.libraryCall(route, "trash_put", ["path": entry.path, "targetVersion": version], timeout: FolderOpen.mutationTimeout)
                selected.remove(entry.id)
            } catch {
                failed.append(entry.name)
            }
        }
        changedFiles()
        if failed.isEmpty, let name = entries.count == 1 ? entries.first?.name : nil {
            notice = StationL10n.format("“{0}”已移入回收站。", name)
        } else if !failed.isEmpty {
            notice = StationL10n.format("未完成：{0}", failed.joined(separator: "、"))
        }
    }

    private func chooseUploads() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.message = StationL10n.text("发送到手机 Download/手机工位")
        if panel.runModal() == .OK { for url in panel.urls { _ = station.acceptDroppedFile(url, purpose: .place) } }
    }

    private func chooseInstall() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "apk") ?? .data]
        panel.message = StationL10n.text("安装 APK")
        if panel.runModal() == .OK { for url in panel.urls { _ = station.enqueueInstall(url) } }
    }

    private func download(_ entries: [PhoneEntry], openAfter: Bool = false) {
        let files = entries.filter { !$0.isParent && !$0.directory }
        guard !files.isEmpty else { return }
        if files.count == 1, let entry = files.first {
            var destination = Self.receivedFolder.appendingPathComponent(entry.name)
            if FileManager.default.fileExists(atPath: destination.path) {
                let panel = NSSavePanel()
                panel.directoryURL = Self.receivedFolder
                let ext = destination.pathExtension
                panel.nameFieldStringValue = destination.deletingPathExtension().lastPathComponent + "-2" + (ext.isEmpty ? "" : "." + ext)
                guard panel.runModal() == .OK, let url = panel.url else { return }
                destination = url
            }
            let dest = destination
            perform {
                let saved = try await save(entry, to: dest)
                if openAfter { NSWorkspace.shared.open(saved) }
                else { notice = StationL10n.format("已保存到 {0}", saved.path) }
            }
            return
        }
        perform {
            var failed: [String] = []
            for entry in files {
                let dest = Self.uniqueReceived(entry.name)
                do { try await save(entry, to: dest) }
                catch { failed.append(entry.name) }
            }
            if failed.isEmpty { notice = StationL10n.format("已保存到 {0}", Self.receivedFolder.path) }
            else { notice = StationL10n.format("未完成：{0}", failed.joined(separator: "、")) }
        }
    }

    private func save(_ entry: PhoneEntry, to dest: URL) async throws -> URL {
        let stat = try await station.libraryStat(route, path: entry.path)
        guard stat.size >= 0, stat.size <= FileShare.maxShareBytes else { throw FileTransfer.Failure.refused }
        let outcome = await station.deliverFile(path: entry.path, version: stat.version, size: stat.size, route: route,
                                                 to: dest, move: false, collision: .conflict)
        switch outcome {
        case .saved(let url, _):
            return url
        case .notSaved(let code):
            throw DeliveryFailure(code: code)
        }
    }

    static func uniqueReceived(_ name: String) -> URL {
        let folder = receivedFolder
        var dest = folder.appendingPathComponent(name)
        let base = dest.deletingPathExtension().lastPathComponent
        let ext = dest.pathExtension
        var number = 2
        while FileManager.default.fileExists(atPath: dest.path), number < 1000 {
            let suffix = ext.isEmpty ? "" : "." + ext
            dest = folder.appendingPathComponent(base + "-\(number)" + suffix)
            number += 1
        }
        return dest
    }

    static func isImage(_ name: String) -> Bool {
        ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp"].contains((name as NSString).pathExtension.lowercased())
    }

    static func child(_ name: String, in folder: String) -> String? {
        let path = folder + "/" + name
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !name.contains("/"), name != ".", name != "..",
              FileShare.browseAllowed(path) else { return nil }
        return path
    }
}

private struct ReceivedFiles: View {
    let folder: URL
    let revision: Int
    @Binding var highlighted: String?
    let inboxRoot: String
    @Binding var notice: String
    @Binding var dragNote: String
    @Binding var dragSent: Int64
    @Binding var dragTotal: Int64
    var onDrop: ([NSItemProvider], [String], FileDragModifiers, URL) -> Void

    /// Keyboard selection keeps the system selected trait and a bold name.
    /// Row drag and per-row drop stay on the existing modifiers.
    @StationViewState private var board = InboxBoard()
    @StationViewState private var session = InboxScanSession()
    @StationViewState private var ticket: Task<Void, Never>?
    @StationViewState private var request = UUID()
    @StationViewState private var localNotice = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: StationSpace.xs) {
                Label(folder.abbreviatedPath, systemImage: "tray.and.arrow.down")
                    .stationText(.bodyStrong)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                LibraryButton(title: "在访达中打开", symbol: "folder") {
                    do {
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(folder)
                    } catch { localNotice = error.localizedDescription }
                }
                LibraryButton(title: "刷新", symbol: "arrow.clockwise", iconOnly: true) { reload() }
            }
            .padding(.horizontal, StationSpace.sm)
            .padding(.vertical, StationSpace.xs)
            .frame(minHeight: 44)
            StationRows.groupDivider
            Group {
                if board.blocked != nil {
                    LibraryMessage(symbol: "folder.badge.questionmark", title: InboxCopy.accessFailed,
                                   actionTitle: "刷新", action: reload)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if board.rows.isEmpty {
                    LibraryMessage(symbol: "tray", title: "收件夹是空的", detail: "从手机送到 Mac 的文件会出现在这里。可以把文件拖到这里。")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(board.rows) { item in row(item) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fileDrop(target: .macInbox, inboxRoot: inboxRoot, highlightKey: "inbox-list", highlighted: $highlighted) { providers, paths, modifiers in
                onDrop(providers, paths, modifiers, folder)
            }
            .modifier(FileDragOperations())
            .overlay {
                if highlighted == "inbox-list" {
                    RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                InboxKeyMonitor { chord, editing in
                    guard let action = InboxKeys.command(chord, rows: board.rows, selected: board.selected,
                                                          anchor: board.anchor, cursor: board.cursor, editing: editing) else {
                        return false
                    }
                    switch action {
                    case .select(let selected, let anchor, let cursor):
                        board.selected = selected
                        board.anchor = anchor
                        board.cursor = cursor
                    case .open(let urls):
                        for url in urls { NSWorkspace.shared.open(url) }
                    case .refresh:
                        reload()
                    }
                    return true
                }
                .frame(width: 1, height: 1)
            }
            if !dragNote.isEmpty || !notice.isEmpty || !localNotice.isEmpty || board.stale {
                StationRows.groupDivider
                VStack(alignment: .leading, spacing: StationSpace.xxs) {
                    if !dragNote.isEmpty {
                        HStack(spacing: StationSpace.xs) {
                            ProgressView(value: dragTotal > 0 ? Double(dragSent) / Double(dragTotal) : nil)
                                .controlSize(.small)
                            Text(dragNote).lineLimit(1).truncationMode(.middle)
                            Text("\(TransferBytes.text(dragSent)) / \(TransferBytes.text(dragTotal))")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    if !notice.isEmpty {
                        Text(notice).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if board.stale {
                        Label(StationL10n.text(board.notice), systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                            .foregroundStyle(StationPalette.caution)
                            .accessibilityLabel(StationL10n.text(board.notice))
                    }
                    if !localNotice.isEmpty {
                        Text(localNotice).foregroundStyle(StationPalette.caution).textSelection(.enabled)
                    }
                }
                .stationText(.caption)
                .padding(.horizontal, StationSpace.sm)
                .padding(.vertical, StationSpace.xs)
            }
        }
        .librarySurface()
        .onAppear { reload() }
        .onChange(of: revision) { _, _ in reload() }
        .onDisappear {
            ticket?.cancel()
            ticket = nil
        }
    }

    private func row(_ item: InboxRow) -> some View {
        let chosen = board.selected.contains(item.id)
        let directory = board.directories.contains(item.id)
        return HStack(spacing: StationSpace.sm) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.id.path))
                .resizable()
                .frame(width: StationMetrics.rowIconWidth, height: StationMetrics.rowIconWidth)
                .accessibilityHidden(true)
            Text(item.displayName)
                .stationText(.body, weight: chosen ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: StationSpace.xs)
            if let date = item.modified {
                Text(date, format: .dateTime.month().day().hour().minute())
                    .stationText(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Text(StationL10n.text(InboxCopy.unknown))
                    .stationText(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(directory ? "—" : (item.size.map(TransferBytes.text) ?? StationL10n.text(InboxCopy.unknown)))
                .stationText(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 64, alignment: .trailing)
            LibraryButton(title: "在访达中显示", symbol: "magnifyingglass", iconOnly: true) {
                NSWorkspace.shared.activateFileViewerSelecting([item.id])
            }.controlSize(.small)
        }
        .padding(.horizontal, StationSpace.sm)
        .padding(.vertical, StationSpace.xs)
        .frame(minHeight: StationMetrics.rowMinHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .background {
            if highlighted == item.id.path {
                RoundedRectangle(cornerRadius: StationRadius.xs, style: .continuous).fill(Color.accentColor.opacity(0.18))
            } else if chosen {
                RoundedRectangle(cornerRadius: StationRadius.xs, style: .continuous).fill(Color.accentColor.opacity(0.10))
            } else {
                HoverWash(radius: 0)
            }
        }
        .contextMenu {
            Button(StationL10n.text("打开")) { NSWorkspace.shared.open(item.id) }
            Button(StationL10n.text("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([item.id]) }
        }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.id) }
        .onTapGesture { choose(item.id) }
        .onDrag {
            let anchor = item.id.path
            let selectedPaths = Set(board.selected.map(\.path))
            let ordered = board.rows.map(\.id.path)
            let ids = FileDrop.draggedIDs(anchor: anchor, selected: selectedPaths, ordered: ordered)
            FileDragHandoff.beginInbox(ids)
            return FileDrag.inboxProvider(ids)
        }
        .modifier(FileDragOperations())
        .fileDrop(target: .macInbox, inboxRoot: inboxRoot,
                  highlightKey: directory ? item.id.path : "inbox-list", highlighted: $highlighted) { providers, paths, modifiers in
            onDrop(providers, paths, modifiers, directory ? item.id : folder)
        }
    }

    private func choose(_ id: URL) {
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.shift), let anchor = board.anchor,
           let start = board.rows.firstIndex(where: { $0.id == anchor }),
           let end = board.rows.firstIndex(where: { $0.id == id }) {
            board.selected = Set(board.rows[min(start, end)...max(start, end)].map(\.id))
            board.cursor = id
        } else if flags.contains(.command) {
            if board.selected.contains(id) { board.selected.remove(id) } else { board.selected.insert(id) }
            board.anchor = id
            board.cursor = id
        } else {
            board.selected = [id]
            board.anchor = id
            board.cursor = id
        }
    }

    private func reload() {
        ticket?.cancel()
        let id = UUID()
        request = id
        let folder = folder
        let queue = session.queue
        ticket = Task { @MainActor in
            do {
                let page = try await queue.load(folder, requestID: id)
                guard !Task.isCancelled, request == id else { return }
                board.apply(page)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, request == id else { return }
                board.noteRefreshFailure()
            }
        }
    }
}

/// Arrow, Shift range, ⌘A, ⌘O, and ⌘R belong to the inbox. A text editor keeps the key.
private struct InboxKeyMonitor: NSViewRepresentable {
    var handle: (InboxChord, Bool) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(handle: handle) }

    func makeNSView(context: Context) -> NSView {
        let view = RefreshShortcutView(frame: .zero)
        context.coordinator.install(on: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.handle = handle
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.remove() }

    final class Coordinator {
        var handle: (InboxChord, Bool) -> Bool
        private var monitor: Any?
        init(handle: @escaping (InboxChord, Bool) -> Bool) { self.handle = handle }

        func install(on view: NSView) {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak view] event in
                guard let self, let view, event.window === view.window else { return event }
                guard let chord = Self.chord(event) else { return event }
                if Self.editing(event.window) { return event }
                return self.handle(chord, false) ? nil : event
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        static func editing(_ window: NSWindow?) -> Bool {
            guard let responder = window?.firstResponder else { return false }
            return responder is NSTextView || responder is NSTextField
        }

        static func chord(_ event: NSEvent) -> InboxChord? {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased()
            if flags == .command {
                switch chars {
                case "a": return InboxChord(key: .selectAll, shift: false)
                case "o": return InboxChord(key: .open, shift: false)
                case "r": return InboxChord(key: .refresh, shift: false)
                default: return nil
                }
            }
            guard flags.isEmpty || flags == .shift else { return nil }
            if event.keyCode == 126 { return InboxChord(key: .up, shift: flags.contains(.shift)) }
            if event.keyCode == 125 { return InboxChord(key: .down, shift: flags.contains(.shift)) }
            return nil
        }
    }
}

private extension URL {
    var abbreviatedPath: String { (path as NSString).abbreviatingWithTildeInPath }
}

/// Carries the toolbar button's name into the AppKit view. SwiftUI draws the title instead of
/// setting `NSButton.title`, so a layout test reads this mark.
final class PhoneToolbarMark: NSView {
    var title = ""
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct PhoneToolbarMarkView: NSViewRepresentable {
    var title: String
    func makeNSView(context: Context) -> PhoneToolbarMark { PhoneToolbarMark(frame: .zero) }
    func updateNSView(_ view: PhoneToolbarMark, context: Context) {
        view.title = title
        var current: NSView? = view
        while let node = current {
            if let button = node as? NSButton {
                if (button.accessibilityLabel() ?? "").isEmpty { button.setAccessibilityLabel(title) }
                return
            }
            current = node.superview
        }
    }
}

private final class RefreshShortcutView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Command-R refreshes phone storage only while this pane is on screen and no text field is focused.
private struct RefreshShortcut: NSViewRepresentable {
    var enabled: Bool
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(enabled: enabled, action: action) }

    func makeNSView(context: Context) -> NSView {
        let view = RefreshShortcutView(frame: .zero)
        context.coordinator.install(on: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.action = action
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.remove() }

    final class Coordinator {
        var enabled: Bool
        var action: () -> Void
        private var monitor: Any?
        init(enabled: Bool, action: @escaping () -> Void) {
            self.enabled = enabled
            self.action = action
        }
        func install(on view: NSView) {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak view] event in
                guard let self, let view, self.enabled, event.window === view.window else { return event }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                guard flags == .command, event.charactersIgnoringModifiers?.lowercased() == "r" else { return event }
                self.action()
                return nil
            }
        }
        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
