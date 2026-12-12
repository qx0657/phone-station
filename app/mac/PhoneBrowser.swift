import AppKit
import SwiftUI

@MainActor
final class PhoneFilesModel: ObservableObject {
    enum Pane { case phone, received, trash }
    @Published var pane = Pane.phone
    @Published var phonePath = FileShare.phoneHome
    func open(_ path: String) {
        guard FileShare.browseAllowed(path) else { return }
        pane = .phone
        phonePath = path
    }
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
        case "jpg", "jpeg", "png", "heic", "webp": return "photo"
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
}

struct FilesWorkspace: View {
    @ObservedObject var station: Station
    var body: some View { PhoneBrowser(station: station, model: station.phoneFiles, route: station.workstationReadRoute) }
}

struct PhoneBrowser: View {
    @ObservedObject var station: Station
    @ObservedObject var model: PhoneFilesModel
    @ObservedObject private var folders: LibraryStore<String, [PhoneEntry]>
    @StationViewState private var selected: String?
    @StationViewState private var query = ""
    @AppStorage("browserShowsHidden") private var showHidden = false
    @StationViewState private var sort = [KeyPathComparator(\PhoneEntry.name, comparator: .localizedStandard)]
    @StationViewState private var notice = ""
    @StationViewState private var busy = false
    @StationViewState private var namePrompt: NamePrompt?
    @StationViewState private var pending: PendingFile?
    @StationViewState private var trashTarget: PhoneEntry?
    @StationViewState private var showQueue = false

    struct NamePrompt: Identifiable {
        let id = UUID()
        let folder: String
        let entry: PhoneEntry?
    }
    struct PendingFile {
        let entry: PhoneEntry
        let copy: Bool
        let version: String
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
    }
    private var slot: LibraryStore<String, [PhoneEntry]>.Slot {
        folders.slot(model.phonePath, owner: route.cacheKey)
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
    private var selectedEntry: PhoneEntry? { rows.first { $0.id == selected } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker(StationL10n.text("文件位置"), selection: $model.pane) {
                    Text(StationL10n.text("手机存储")).tag(PhoneFilesModel.Pane.phone)
                    Text(StationL10n.text("Mac 收件夹")).tag(PhoneFilesModel.Pane.received)
                    Text(StationL10n.text("最近删除")).tag(PhoneFilesModel.Pane.trash)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 4)
                if !station.transfers.items.isEmpty {
                    LibraryButton(title: "传送队列", symbol: "arrow.left.arrow.right", iconOnly: true) { showQueue.toggle() }
                        .popover(isPresented: $showQueue) {
                            ScrollView { TransferList(queue: station.transfers).padding(16) }.frame(width: 360, height: 240)
                        }
                }
                LibraryButton(title: "发送到手机", symbol: "square.and.arrow.up") { chooseUploads() }
                    .disabled(!route.available).help(StationL10n.text("发送到手机 Download/手机工位"))
            }
            switch model.pane {
            case .phone: phonePane
            case .received: ReceivedFiles(folder: Self.receivedFolder)
            case .trash: TrashBrowser(station: station)
            }
            if !notice.isEmpty { Text(notice).foregroundStyle(.secondary).textSelection(.enabled) }
            StationOperationFeedback(station: station)
        }
        .libraryPageInsets()
        .stationFileDrop(station)
        .onChange(of: model.phonePath) { _, _ in selected = nil; query = ""; notice = "" }
        .onChange(of: model.pane) { _, _ in notice = ""; selected = nil }
        .sheet(item: $namePrompt) { prompt in
            FileNameEditor(title: prompt.entry == nil ? "新建文件夹" : "重命名", initial: prompt.entry?.name ?? "") { name in
                perform { try await changeName(prompt, name) }
            }
        }
        .alert(StationL10n.text("移入回收站？"), isPresented: Binding(get: { trashTarget != nil }, set: { if !$0 { trashTarget = nil } }),
               presenting: trashTarget) { entry in
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("移入回收站"), role: .destructive) { perform { try await trash(entry) } }
        } message: { Text(StationL10n.format("“{0}”可以从最近删除中恢复。", $0.name)) }
    }

    private var phonePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if model.phonePath != FileShare.phoneHome {
                    breadcrumbTrail
                }
                Spacer(minLength: 4)
                LibrarySearch(prompt: "搜索当前文件夹", text: $query).frame(maxWidth: 200)
                LibraryButton(title: "新建文件夹", symbol: "folder.badge.plus", iconOnly: true) {
                    namePrompt = NamePrompt(folder: model.phonePath, entry: nil)
                }.disabled(!route.available || busy)
                Menu {
                    Toggle(StationL10n.text("显示隐藏项目"), isOn: $showHidden)
                    Button(StationL10n.text("刷新")) { refresh() }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(StationL10n.text("显示与位置"))
                    .accessibilityLabel(StationL10n.text("显示与位置"))
            }.padding(.horizontal, 12).padding(.vertical, 10)
            Divider()
            if !route.available {
                LibraryConnection(station: station, detail: "连接后可以浏览手机共享存储。")
            } else if slot.waiting {
                LibraryMessage(symbol: "folder", title: "正在读取文件夹", loading: true)
            } else if !slot.blockingFailure.isEmpty {
                LibraryReadError(station: station, message: slot.blockingFailure) { refresh() }
            } else if rows.isEmpty {
                LibraryMessage(symbol: "folder", title: query.isEmpty ? "没有可见项目" : "没有匹配的文件",
                               actionTitle: query.isEmpty ? nil : "清除搜索") { query = "" }
            } else {
                Table(rows, selection: $selected, sortOrder: $sort) {
                    TableColumn(StationL10n.text("名称"), value: \.name) { entry in
                        Label { Text(entry.name).lineLimit(1).truncationMode(.middle) } icon: {
                            Image(systemName: entry.symbol).foregroundStyle(entry.isParent || !entry.directory ? Color.secondary : Color.accentColor)
                        }
                        .padding(.vertical, 3)
                        .accessibilityLabel(entry.isParent ? StationL10n.text("上一级") : entry.name)
                    }
                    TableColumn(StationL10n.text("修改时间"), value: \.modified) { entry in
                        if entry.modified > 0 { Text(Date(timeIntervalSince1970: Double(entry.modified) / 1000), format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary) }
                    }.width(min: 90, ideal: 128, max: 160)
                    TableColumn(StationL10n.text("大小"), value: \.size) { entry in
                        Text(entry.directory ? "—" : TransferBytes.text(entry.size)).monospacedDigit().foregroundStyle(.secondary)
                    }.width(min: 52, ideal: 70, max: 95)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: String.self) { paths in
                    if let id = paths.first, let entry = rows.first(where: { $0.id == id }) {
                        if entry.isParent {
                            Button(StationL10n.text("上一级")) { model.open(entry.path) }
                        } else {
                            actions(entry)
                        }
                    }
                } primaryAction: { paths in
                    if let id = paths.first, let entry = rows.first(where: { $0.id == id }) {
                        if entry.isParent { model.open(entry.path) }
                        else if entry.directory { model.open(entry.path) }
                        else { download(entry) }
                    }
                }
            }
            if !slot.refreshFailure.isEmpty {
                Text(StationL10n.text(slot.refreshFailure))
                    .font(.callout).foregroundStyle(StationPalette.caution)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            Divider()
            HStack(spacing: 8) {
                if busy || slot.refreshing {
                    ProgressView().controlSize(.small).accessibilityLabel(StationL10n.text("正在更新"))
                }
                if let pending {
                    Image(systemName: pending.copy ? "doc.on.doc" : "folder").foregroundStyle(.secondary)
                    Text(pending.entry.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(StationL10n.text(pending.copy ? "复制到这里" : "移动到这里")) { paste(pending) }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(!route.available || busy)
                    Button(StationL10n.text("取消")) { self.pending = nil }.controlSize(.small)
                } else if let entry = selectedEntry, entry.isParent {
                    Image(systemName: entry.symbol).foregroundStyle(.secondary)
                    Text(entry.name).lineLimit(1)
                    Spacer(minLength: 4)
                    LibraryButton(title: "上一级", symbol: "arrow.up") { model.open(entry.path) }
                        .controlSize(.small).disabled(busy || !route.available)
                } else if let entry = selectedEntry {
                    Image(systemName: entry.symbol).foregroundStyle(entry.directory ? Color.accentColor : .secondary)
                    Text(entry.name).lineLimit(1).truncationMode(.middle)
                    if !entry.directory {
                        Text(TransferBytes.text(entry.size)).monospacedDigit().foregroundStyle(.secondary).font(.caption)
                    }
                    Spacer(minLength: 4)
                    if entry.directory {
                        LibraryButton(title: "打开文件夹", symbol: "folder") { model.open(entry.path) }.controlSize(.small).disabled(busy || !route.available)
                    } else {
                        LibraryButton(title: "送到 Mac", symbol: "square.and.arrow.down") { download(entry) }.controlSize(.small).disabled(busy || !route.available)
                    }
                    LibraryButton(title: "重命名…", symbol: "pencil", iconOnly: true) {
                        namePrompt = NamePrompt(folder: model.phonePath, entry: entry)
                    }.controlSize(.small).disabled(busy || !route.available)
                    if !entry.directory {
                        LibraryButton(title: "复制到…", symbol: "doc.on.doc", iconOnly: true) { stage(entry, copy: true) }.controlSize(.small).disabled(busy || !route.available)
                    }
                    LibraryButton(title: "移动到…", symbol: "arrow.right.doc.on.clipboard", iconOnly: true) { stage(entry, copy: false) }.controlSize(.small).disabled(busy || !route.available)
                    LibraryButton(title: "移入回收站", symbol: "trash", iconOnly: true) { trashTarget = entry }.controlSize(.small).disabled(busy || !route.available)
                } else {
                    Text(slot.value != nil && route.available && slot.blockingFailure.isEmpty ? StationL10n.format("{0} 个项目", String(visible.count)) : "—")
                        .foregroundStyle(.secondary)
                }
            }.font(.callout).padding(.horizontal, 13).frame(minHeight: 40)
        }
        .librarySurface()
        .task(id: model.phonePath) { readFolder(model.phonePath, force: false) }
    }
    private var ancestors: [String] {
        var paths = [String](), path = model.phonePath
        while path != FileShare.phoneHome {
            path = (path as NSString).deletingLastPathComponent
            guard FileShare.browseAllowed(path) else { break }
            paths.append(path)
        }
        return paths
    }
    private var breadcrumbTrail: some View {
        let trail = (ancestors.reversed() + [model.phonePath]).suffix(3)
        return HStack(spacing: 3) {
            if ancestors.count >= 3 {
                Text("…").foregroundStyle(.tertiary)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
            }
            ForEach(Array(trail.enumerated()), id: \.element) { idx, path in
                if idx > 0 {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                }
                let title = path == FileShare.phoneHome ? StationL10n.text("手机存储") : (path as NSString).lastPathComponent
                if path == model.phonePath {
                    Text(title).foregroundStyle(.primary).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                } else {
                    Button(title) { model.open(path) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .font(.callout)
        .lineLimit(1)
        .help(model.phonePath)
    }
    @ViewBuilder private func actions(_ entry: PhoneEntry) -> some View {
        Group {
            if entry.directory { Button(StationL10n.text("打开文件夹")) { model.open(entry.path) } }
            else { Button(StationL10n.text("送到 Mac")) { download(entry) } }
            Divider()
            Button(StationL10n.text("重命名…")) { namePrompt = NamePrompt(folder: model.phonePath, entry: entry) }
            if !entry.directory { Button(StationL10n.text("复制到…")) { stage(entry, copy: true) } }
            Button(StationL10n.text("移动到…")) { stage(entry, copy: false) }
            Divider()
            Button(StationL10n.text("移入回收站"), role: .destructive) { trashTarget = entry }
        }.disabled(!route.available || busy)
    }
    private func refresh() { readFolder(model.phonePath, force: true) }
    /// A confirmed change here also makes the other folders, the trash and the photo grid refresh on their next visit.
    private func changedFiles() {
        selected = nil
        station.library.phoneFilesChanged(route.cacheKey, except: model.phonePath)
        refresh()
    }
    private func readFolder(_ folder: String, force: Bool) {
        guard route.available else { return }
        let owner = route.cacheKey
        let session = route
        let reader = station
        let endpoint = AdbDeviceStream.Endpoint.configured(ProcessInfo.processInfo.environment)
        let fetch: @MainActor () async throws -> [PhoneEntry] = {
            if let serial = session.device, let endpoint {
                do {
                    let listed = try await AdbDirectory.list(serial: serial, path: folder, endpoint: endpoint) { rows in
                        let shown = PhoneEntry.syncEntries(rows, at: folder)
                        Task { @MainActor in folders.reveal(folder, owner: owner, shown) }
                    }
                    return PhoneEntry.syncEntries(listed, at: folder)
                } catch is CancellationError {
                    throw CancellationError()
                } catch AdbDirectory.Failure.tooBig {
                    throw AdbDirectory.Failure.tooBig
                } catch {
                    // sync 服务不可用时仍走原来的文件通道。
                }
            }
            let entries = try await DirectoryPages.collect { offset in
                let reply = try await reader.libraryCall(session, "files_list",
                                                          ["path": folder, "offset": offset, "limit": FileShare.browserPage])
                try Task.checkCancellation()
                return reply
            } onPage: { rows in
                if let listed = try? PhoneEntry.listing(["path": folder, "entries": rows], at: folder) {
                    folders.reveal(folder, owner: owner, listed)
                }
            }
            return try PhoneEntry.listing(["path": folder, "entries": entries], at: folder)
        }
        if force { folders.reload(folder, owner: owner, session: session, fetch: fetch) }
        else { folders.ensure(folder, owner: owner, session: session, fetch: fetch) }
    }
    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy, route.available else { return }
        busy = true; notice = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await work() }
            catch is CancellationError {}
            catch { notice = StationL10n.text(error.localizedDescription) }
        }
    }
    private func stage(_ entry: PhoneEntry, copy: Bool) {
        guard !entry.isParent else { return }
        perform {
            let stat = try await station.libraryStat(route, path: entry.path)
            pending = PendingFile(entry: entry, copy: copy, version: stat.version)
            notice = StationL10n.text("打开目标文件夹，然后在列表下方确认。")
        }
    }
    private func paste(_ file: PendingFile) {
        let folder = model.phonePath
        let dest = folder + "/" + file.entry.name
        if file.copy && file.entry.path == dest {
            namePrompt = NamePrompt(folder: folder, entry: file.entry)
            return
        }
        perform {
            _ = try await station.libraryCall(route, "files_manage", ["action": file.copy ? "copy" : "move", "path": file.entry.path,
                                                                    "to": dest, "targetVersion": file.version])
            pending = nil; changedFiles(); notice = StationL10n.text("完成")
        }
    }
    private func changeName(_ prompt: NamePrompt, _ name: String) async throws {
        guard let dest = Self.child(name, in: prompt.folder) else { throw ClipboardRPC.Failure(message: "这个名字不能用") }
        if let file = prompt.entry {
            let copying = pending?.copy == true && pending?.entry.path == file.path
            let version: String
            if copying, let pending { version = pending.version }
            else { version = try await station.libraryStat(route, path: file.path).version }
            _ = try await station.libraryCall(route, "files_manage", ["action": copying ? "copy" : "move", "path": file.path, "to": dest, "targetVersion": version])
            pending = nil
        } else {
            _ = try await station.libraryCall(route, "files_manage", ["action": "mkdir", "path": dest])
        }
        changedFiles()
    }
    static func child(_ name: String, in folder: String) -> String? {
        let path = folder + "/" + name
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !name.contains("/"), name != ".", name != "..",
              FileShare.browseAllowed(path) else { return nil }
        return path
    }
    private func trash(_ entry: PhoneEntry) async throws {
        guard !entry.isParent else { return }
        let version = try await station.libraryStat(route, path: entry.path).version
        _ = try await station.libraryCall(route, "trash_put", ["path": entry.path, "targetVersion": version])
        notice = StationL10n.format("“{0}”已移入回收站。", entry.name)
        changedFiles()
    }
    private func chooseUploads() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.message = StationL10n.text("发送到手机 Download/手机工位")
        if panel.runModal() == .OK { for url in panel.urls { _ = station.acceptDroppedFile(url) } }
    }
    private func download(_ entry: PhoneEntry) {
        guard !entry.isParent else { return }
        guard entry.size >= 0, entry.size <= FileShare.maxShareBytes else { notice = StationL10n.text("这个文件超过分享头能放的长度。"); return }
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
        let endpoint = route.endpoint
        let token = route.token
        perform {
            let stat = try await station.libraryStat(route, path: entry.path)
            guard stat.size == entry.size, stat.size <= FileShare.maxShareBytes else { throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。") }
            let data = try await FileTransfer.pull(path: entry.path, size: stat.size, endpoint: endpoint, token: token)
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: dest, options: .withoutOverwriting)
            notice = StationL10n.format("已保存到 {0}", dest.path)
        }
    }
}

struct FileNameEditor: View {
    let title: String
    @StationViewState private var name: String
    let submit: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    init(title: String, initial: String, submit: @escaping (String) -> Void) {
        self.title = title; _name = State(initialValue: initial); self.submit = submit
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(StationL10n.text(title)).font(.title3.bold())
            TextField(StationL10n.text("名称"), text: $name)
            HStack {
                Spacer()
                Button(StationL10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(StationL10n.text("确定")) { dismiss(); submit(name) }.keyboardShortcut(.defaultAction)
                    .disabled(PhoneBrowser.child(name, in: FileShare.phoneHome) == nil)
            }
        }.padding(22).frame(width: 340)
    }
}

private struct ReceivedFiles: View {
    let folder: URL
    @StationViewState private var items: [(url: URL, size: Int64, modified: Date?)] = []
    @StationViewState private var notice = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label(folder.abbreviatedPath, systemImage: "tray.and.arrow.down")
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                LibraryButton(title: "在访达中打开", symbol: "folder") {
                    do {
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(folder)
                    } catch { notice = error.localizedDescription }
                }
                LibraryButton(title: "刷新", symbol: "arrow.clockwise", iconOnly: true) { reload() }
            }.padding(.horizontal, 12).padding(.vertical, 10)
            Divider()
            if !notice.isEmpty { Text(notice).foregroundStyle(StationPalette.caution).padding(12) }
            if items.isEmpty {
                LibraryMessage(symbol: "tray", title: "收件夹是空的", detail: "从手机送到 Mac 的文件会出现在这里。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items, id: \.url) { item in
                            HStack(spacing: 10) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                                    .resizable().frame(width: 22, height: 22)
                                Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                if let date = item.modified {
                                    Text(date, format: .dateTime.month().day().hour().minute())
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                if item.size >= 0 {
                                    Text(TransferBytes.text(item.size))
                                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                        .frame(minWidth: 62, alignment: .trailing)
                                }
                                LibraryButton(title: "在访达中显示", symbol: "magnifyingglass", iconOnly: true) {
                                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                                }.controlSize(.small)
                            }
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .contentShape(Rectangle())
                            .background { HoverWash(radius: 0) }
                            .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
                            if item.url != items.last?.url { Divider().padding(.leading, 45) }
                        }
                    }
                }
            }
        }.librarySurface().onAppear { reload() }
    }
    private func reload() {
        do {
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
            let found = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            items = found.map { url in
                let values = try? url.resourceValues(forKeys: keys)
                let size = values?.isDirectory == true ? -1 : Int64(values?.fileSize ?? 0)
                return (url, size, values?.contentModificationDate)
            }
            notice = ""
        } catch { items = []; notice = (error as NSError).code == NSFileReadNoSuchFileError ? "" : error.localizedDescription }
    }
}
private extension URL {
    var abbreviatedPath: String { (path as NSString).abbreviatingWithTildeInPath }
}
