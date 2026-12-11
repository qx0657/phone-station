import SwiftUI

@MainActor
final class PhoneFilesModel: ObservableObject {
    @Published var phonePath = FileShare.phoneHome
    @Published var entries: [PhoneEntry] = []
    @Published var macFiles: [String] = []
    @Published var selected: String?
    @Published var draft = ""
    @Published var notice = ""
    @Published var conflict = ""
    @Published var trash: [TrashRow] = []
    @Published var trashStatus = ""
    @Published var confirming: String?
    @Published var scanSummary = ""
    @Published var suggestions: [CleanupSuggestion] = []
    @Published var cleanPackages: [CleanPackage] = []
    @Published var cleanStatus = ""
    @Published var cleanConfirm = false
    @Published var cleanMode = "standard"
}

struct PhoneEntry: Identifiable {
    let name: String
    let path: String
    let directory: Bool
    let size: Int64
    var id: String { path }

    static func listing(_ reply: [String: Any], at folder: String) throws -> [PhoneEntry] {
        guard reply["path"] as? String == folder, let entries = reply["entries"] as? [[String: Any]] else {
            throw ClipboardRPC.Failure(message: "无法读取目录列表，请刷新。")
        }
        return entries.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty, !name.contains("/"),
                  name != ".", name != ".." else { return nil }
            let path = folder + "/" + name
            guard FileShare.browseAllowed(path) else { return nil }
            return PhoneEntry(name: name, path: path, directory: item["type"] as? String == "directory",
                              size: (item["size"] as? NSNumber)?.int64Value ?? 0)
        }
    }
}

struct PhoneBrowser: View {
    @ObservedObject var station: Station
    @ObservedObject var model: PhoneFilesModel
    @StationViewState private var listingRequest = UUID()
    @StationViewState private var listingNotice = ""

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            column(StationL10n.text("手机"), phoneColumn)
            column(StationL10n.text("Mac"), macColumn)
        }
        .frame(minHeight: 260)
        .onAppear { reloadMac() }
        .task(id: station.workstationReadRoute) {
            model.entries = []
            model.selected = nil
            model.conflict = ""
            model.notice = ""
            await reloadPhone()
        }
    }

    private func column<Content: View>(_ title: String, _ content: Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var phoneColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.phonePath).font(.caption).lineLimit(1)
                Spacer()
                Button(StationL10n.text("上一级")) { goUp() }.buttonStyle(.bordered)
                    .disabled(model.phonePath == FileShare.phoneHome)
                Button(StationL10n.text("刷新")) { Task { await reloadPhone() } }.buttonStyle(.bordered).disabled(!ready)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !listingNotice.isEmpty {
                        Text(StationL10n.text(listingNotice)).font(.caption)
                            .foregroundStyle(StationPalette.secondaryInk).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(model.entries) { entry in
                        Button {
                            model.selected = entry.path
                            if entry.directory { open(entry.path) }
                        } label: {
                            HStack {
                                Text(entry.directory ? "\(entry.name)/" : entry.name)
                                Spacer()
                                if !entry.directory { Text(TransferBytes.text(entry.size)).foregroundStyle(.secondary) }
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 2)
                        .background(model.selected == entry.path ? Color.accentColor.opacity(0.15) : Color.clear)
                    }
                }
            }
            .frame(minHeight: 140, maxHeight: 220)
            TextField(StationL10n.text("名字"), text: $model.draft).textFieldStyle(.roundedBorder)
            ViewThatFits(in: .horizontal) {
                HStack { editActions }
                VStack(alignment: .leading) { editActions }
            }
            .buttonStyle(.bordered)
            HStack {
                Button(StationL10n.text("移入回收站")) { Task { await trashSelected() } }.buttonStyle(.bordered)
                    .disabled(!ready || model.selected == nil)
                Button(StationL10n.text("送到 Mac")) { Task { await pullSelected() } }.buttonStyle(.bordered)
                    .disabled(!ready || !model.entries.contains { $0.path == model.selected && !$0.directory })
            }
            if !model.notice.isEmpty {
                Text(StationL10n.text(model.notice)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !model.conflict.isEmpty {
                Text(model.conflict).font(.caption).fixedSize(horizontal: false, vertical: true)
                Button(StationL10n.text("另存为副本")) { Task { await saveCopy() } }.buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder private var editActions: some View {
        Button(StationL10n.text("新建目录")) { Task { await makeDirectory() } }
            .disabled(!ready || child(model.draft) == nil)
        Group {
            Button(StationL10n.text("重命名")) { Task { await renameSelected() } }
            Button(StationL10n.text("复制")) { Task { await transfer(copy: true) } }
            Button(StationL10n.text("移动")) { Task { await transfer(copy: false) } }
        }
        .disabled(!ready || model.selected == nil || child(model.draft) == nil)
    }

    private var macColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(macFolder.path).font(.caption).lineLimit(2)
            Text(StationL10n.text("把 Mac 文件拖到这一页，会送到手机的 Download/手机工位。这里只列出这个目录。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.macFiles, id: \.self) { name in
                        Text(name)
                    }
                }
            }
            .frame(minHeight: 140, maxHeight: 220)
            Button(StationL10n.text("刷新")) { reloadMac() }.buttonStyle(.bordered)
        }
    }

    private var macFolder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(FileShare.stationFolder, isDirectory: true)
    }

    private func goUp() {
        let parent = (model.phonePath as NSString).deletingLastPathComponent
        guard FileShare.browseAllowed(parent) else { return }
        open(parent)
    }

    private func open(_ path: String) {
        guard FileShare.browseAllowed(path) else {
            model.notice = "这个目录没有浏览入口"
            return
        }
        model.phonePath = path
        model.entries = []
        model.selected = nil
        Task { await reloadPhone() }
    }

    private func reloadPhone() async {
        let original = station.workstationReadRoute
        let request = UUID()
        listingRequest = request
        guard original.available else {
            model.entries = []
            model.selected = nil
            listingNotice = "连上手机后可以浏览共享存储"
            return
        }
        if !FileShare.browseAllowed(model.phonePath) { model.phonePath = FileShare.phoneHome }
        let folder = model.phonePath
        listingNotice = ""
        do {
            let result = try await tool("files_list", ["path": folder])
            guard listingRequest == request, folder == model.phonePath, original == station.workstationReadRoute, !Task.isCancelled else { return }
            model.entries = try PhoneEntry.listing(result, at: folder)
            if model.entries.isEmpty { listingNotice = "这个目录没有可浏览的项目。" }
            if !model.entries.contains(where: { $0.path == model.selected }) { model.selected = nil }
        } catch {
            guard listingRequest == request, folder == model.phonePath, original == station.workstationReadRoute, !Task.isCancelled else { return }
            model.entries = []
            model.selected = nil
            listingNotice = error.localizedDescription
        }
    }

    private func makeDirectory() async {
        guard let path = child(model.draft) else { model.notice = "这个名字不能用"; return }
        await run("files_manage", ["path": path, "action": "mkdir"])
    }

    private func renameSelected() async {
        guard let from = model.selected, let dest = child(model.draft), await present(from) else {
            if model.selected == nil || child(model.draft) == nil { model.notice = "先选一项，并写下新名字" }
            return
        }
        await run("files_manage", ["path": from, "action": "move", "to": dest])
    }

    private func transfer(copy: Bool) async {
        guard let from = model.selected, let dest = child(model.draft), await present(from) else {
            if model.selected == nil || child(model.draft) == nil { model.notice = "先选一项，并写下目标名字" }
            return
        }
        await run("files_manage", ["path": from, "action": copy ? "copy" : "move", "to": dest])
    }

    private func trashSelected() async {
        guard let path = model.selected else {
            model.notice = "先选一项"
            return
        }
        guard await present(path) else { return }
        model.conflict = ""
        await run("trash_put", ["path": path])
    }

    private func saveCopy() async {
        guard let from = model.selected else { return }
        let leaf = ((model.draft.isEmpty ? (from as NSString).lastPathComponent : model.draft) as NSString).deletingPathExtension
        let ext = (model.draft.isEmpty ? from : model.draft) as NSString
        let suffix = ext.pathExtension.isEmpty ? "" : ".\(ext.pathExtension)"
        model.draft = leaf + "-2" + suffix
        model.conflict = ""
        await transfer(copy: true)
    }

    private func pullSelected() async {
        guard let path = model.selected, let entry = model.entries.first(where: { $0.path == path }), !entry.directory else {
            model.notice = "先选一个文件"
            return
        }
        if entry.size > 8 * 1024 * 1024 {
            model.notice = "这份超过 8 MiB。拖放队列不会从半截续传，请在手机上分享到 Mac。"
            return
        }
        let dest = macFolder.appendingPathComponent(entry.name)
        if FileManager.default.fileExists(atPath: dest.path) {
            model.conflict = "Mac 上已经有 \(entry.name)（\(TransferBytes.text(entry.size))）。没有覆盖。"
            model.notice = "可以改名后再送到 Mac。"
            return
        }
        do {
            let original = station.workstationReadRoute
            let metadata = try await tool("files_stat", ["path": path])
            guard let version = metadata["targetVersion"] as? String, !version.isEmpty,
                  let size = (metadata["size"] as? NSNumber)?.int64Value, (0...8 * 1024 * 1024).contains(size) else {
                throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。")
            }
            var data = Data()
            var offset: Int64 = 0
            while offset < size {
                guard original == station.workstationReadRoute else { throw CancellationError() }
                let page = try await tool("files_read", ["path": path, "action": "bytes", "offset": offset, "length": 65536])
                guard page["targetVersion"] as? String == version, (page["offset"] as? NSNumber)?.int64Value == offset,
                      let hex = page["hex"] as? String, let chunk = Self.hex(hex), !chunk.isEmpty,
                      chunk.count <= size - offset, (page["length"] as? NSNumber)?.intValue == chunk.count else {
                    throw ClipboardRPC.Failure(message: "文件已变化或读取不完整，请刷新后再试。")
                }
                data.append(chunk)
                offset += Int64(chunk.count)
            }
            guard original == station.workstationReadRoute else { throw CancellationError() }
            try FileManager.default.createDirectory(at: macFolder, withIntermediateDirectories: true)
            try data.write(to: dest, options: .withoutOverwriting)
            model.notice = "已送到 \(dest.path)"
            model.conflict = ""
            reloadMac()
        } catch {
            model.notice = error.localizedDescription
        }
    }

    private func run(_ name: String, _ arguments: [String: Any]) async {
        do {
            _ = try await tool(name, arguments)
            model.notice = "完成"
            model.conflict = ""
            model.draft = ""
            await reloadPhone()
            reloadMac()
        } catch {
            model.notice = error.localizedDescription
            if model.notice.contains("目标已存在") {
                model.conflict = await difference()
            }
        }
    }

    private func difference() async -> String {
        guard let from = model.selected, let dest = child(model.draft) else { return "目标已存在，没有覆盖。" }
        do {
            let left = try await tool("files_read", ["path": from, "startLine": 1, "limit": 20])
            let right = try await tool("files_read", ["path": dest, "startLine": 1, "limit": 20])
            let one = left["text"] as? String ?? ""
            let two = right["text"] as? String ?? ""
            return "目标已存在，没有覆盖。" + FileShare.firstDifference(one, two)
        } catch {
            return "目标已存在，没有覆盖。两边的内容没有读成文本。"
        }
    }

    private func present(_ path: String) async -> Bool {
        do {
            let stat = try await tool("files_stat", ["path": path])
            if (stat["targetVersion"] as? String)?.isEmpty != false && (stat["type"] as? String) == "file" {
                model.notice = "这次没有读到 targetVersion"
                return false
            }
            return true
        } catch {
            model.notice = error.localizedDescription
            return false
        }
    }

    private func child(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("\\"), trimmed != ".", trimmed != ".." else { return nil }
        let path = model.phonePath == FileShare.phoneHome ? FileShare.phoneHome + "/" + trimmed : model.phonePath + "/" + trimmed
        return FileShare.browseAllowed(path) ? path : nil
    }

    private var ready: Bool {
        station.workstationReadRoute.available
    }

    private func tool(_ name: String, _ arguments: [String: Any]) async throws -> [String: Any] {
        let data = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                                    name: name, arguments: arguments)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func reloadMac() {
        let folder = macFolder
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        model.macFiles = names.filter { !$0.hasPrefix(".") }.sorted()
    }

    private static func hex(_ text: String) -> Data? {
        guard text.count.isMultiple(of: 2) else { return nil }
        var data = Data(capacity: text.count / 2)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
}
