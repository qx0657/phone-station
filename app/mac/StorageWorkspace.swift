import SwiftUI

struct TrashRow: Identifiable {
    let id: String
    let name: String
    let original: String
    let bytes: Int64
    let expired: Bool
    let trashedAt: Int64
    init?(_ row: [String: Any]) {
        guard let id = row["id"] as? String, let name = row["name"] as? String, let original = row["original"] as? String else { return nil }
        self.id = id; self.name = name; self.original = original
        bytes = (row["bytes"] as? NSNumber)?.int64Value ?? 0
        expired = row["expired"] as? Bool == true
        trashedAt = (row["trashedAt"] as? NSNumber)?.int64Value ?? 0
    }
}

struct TrashBrowser: View {
    @ObservedObject var station: Station
    @ObservedObject private var store: LibraryStore<String, [TrashRow]>
    @StationViewState private var notice = ""
    @StationViewState private var purge: TrashRow?
    @StationViewState private var busy = false
    private let route: WorkstationReadRoute
    init(station: Station) {
        self.station = station
        route = station.workstationReadRoute
        store = station.library.trash
    }
    private var slot: LibraryStore<String, [TrashRow]>.Slot { store.slot("list", owner: route.cacheKey) }
    private var items: [TrashRow] { slot.value ?? [] }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(StationL10n.text("最近删除"), systemImage: "trash").font(.headline)
                Spacer()
                Text(StationL10n.text("保留 30 天")).foregroundStyle(.secondary)
                if slot.refreshing { ProgressView().controlSize(.small).accessibilityLabel(StationL10n.text("正在更新")) }
                LibraryButton(title: "刷新", symbol: "arrow.clockwise", iconOnly: true) { reload(force: true) }.disabled(!route.available || busy)
            }.padding(12)
            Divider()
            if !route.available { LibraryConnection(station: station, detail: "连接后可恢复手机上删除的项目。") }
            else if slot.waiting { LibraryMessage(symbol: "trash", title: "正在读取回收站", loading: true) }
            else if !slot.blockingFailure.isEmpty { LibraryReadError(station: station, message: slot.blockingFailure) { reload(force: true) } }
            else if items.isEmpty { LibraryMessage(symbol: "trash", title: "回收站是空的", detail: "删除的文件和照片可以在这里恢复到原位置。") }
            else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            HStack(spacing: 10) {
                                Image(systemName: "doc").foregroundStyle(.secondary).frame(width: 20)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name).lineLimit(1).truncationMode(.middle)
                                    Text(item.original).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                if item.expired {
                                    Text(StationL10n.text("已过保留期"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(StationPalette.caution)
                                }
                                Text(TransferBytes.text(item.bytes)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                Button(StationL10n.text("恢复")) { act(item, permanent: false) }.controlSize(.small)
                                LibraryButton(title: "彻底删除", symbol: "trash.slash", iconOnly: true) { purge = item }.controlSize(.small)
                            }
                            .disabled(busy)
                            .padding(.horizontal, 13).padding(.vertical, 9)
                            .contentShape(Rectangle())
                            .background { HoverWash(radius: 0) }
                            if item.id != items.last?.id { Divider().padding(.leading, 43) }
                        }
                    }
                }
                if !slot.refreshFailure.isEmpty { Text(StationL10n.text(slot.refreshFailure)).foregroundStyle(StationPalette.caution).padding(12) }
                if !notice.isEmpty { Text(notice).foregroundStyle(StationPalette.caution).padding(12) }
            }
        }.librarySurface()
        .task { reload(force: false) }
        .alert(StationL10n.text("彻底删除？"), isPresented: Binding(get: { purge != nil }, set: { if !$0 { purge = nil } }), presenting: purge) { row in
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("彻底删除"), role: .destructive) { act(row, permanent: true) }
        } message: { Text(StationL10n.format("“{0}”将无法恢复。", $0.name)) }
    }
    private func reload(force: Bool) {
        guard route.available else { return }
        let owner = route.cacheKey
        let session = route
        let reader = station
        let fetch: @MainActor () async throws -> [TrashRow] = {
            let result = try await reader.libraryCall(session, "trash_list")
            guard let rows = result["items"] as? [[String: Any]] else { throw ClipboardRPC.Failure(message: "手机返回的数据不完整") }
            try Task.checkCancellation()
            return rows.compactMap(TrashRow.init).sorted { $0.trashedAt > $1.trashedAt }
        }
        if force { store.reload("list", owner: owner, session: session, fetch: fetch) }
        else { store.ensure("list", owner: owner, session: session, fetch: fetch) }
    }
    private func act(_ row: TrashRow, permanent: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                _ = try await station.libraryCall(route, permanent ? "trash_purge" : "trash_restore",
                                                   permanent ? ["id": row.id, "confirm": true] : ["id": row.id])
                store.edit("list", owner: route.cacheKey) { rows in rows.removeAll { $0.id == row.id } }
                station.library.phoneFilesChanged(route.cacheKey)
                reload(force: true)
                notice = ""
            } catch { notice = StationL10n.text(error.localizedDescription) }
        }
    }
}

struct StorageReport {
    struct Category: Identifiable {
        let id: String
        let bytes: Int64
        var title: String { ["photos": "照片", "videos": "视频", "audio": "音频", "documents": "文档", "apps": "应用", "cache": "缓存"][id] ?? "其他" }
        var color: Color { ["photos": .orange, "videos": .indigo, "audio": .pink, "documents": .blue, "apps": .teal, "cache": .brown][id] ?? .secondary }
    }
    struct Candidate: Identifiable {
        let paths: [String]
        let modified: [Int64]
        let bytes: Int64
        var id: String { paths.joined(separator: "\n") }
        init(paths: [String], modified: [Int64] = [], bytes: Int64) {
            self.paths = paths
            self.modified = modified.count == paths.count ? modified : Array(repeating: 0, count: paths.count)
            self.bytes = bytes
        }
        /// 时间相同则保留路径字符串较后的一份，不随目录枚举顺序变。
        var newest: String {
            guard !paths.isEmpty else { return "" }
            var best = 0
            for index in paths.indices {
                let later = modified[index] > modified[best]
                let tie = modified[index] == modified[best] && paths[index] > paths[best]
                if later || tie { best = index }
            }
            return paths[best]
        }
        func keeper(using map: [String: String]) -> String {
            for path in paths {
                if let kept = map[path], paths.contains(kept) { return kept }
            }
            return newest
        }
    }
    struct TrashItem: Equatable {
        let path: String
        let name: String
        let bytes: Int64
    }
    struct Suggestion: Identifiable {
        let id: String
        let title: String
        let bytes: Int64
        let count: Int
        let items: [Candidate]
        var mark: String {
            ["large": "doc", "apk": "shippingbox", "longVideo": "film", "duplicate": "square.on.square"][id] ?? "folder"
        }
        var groups: Bool { id == "duplicate" }
        var listingSource: String {
            if groups && count > items.count { return "共 {0} 组，列出 {1} 组" }
            if groups { return "列出 {0} 组" }
            if count > items.count { return "共 {0} 项，列出 {1} 项" }
            return "列出 {0} 项"
        }
        func listing() -> String {
            if count > items.count {
                return StationL10n.format(listingSource, String(count), String(items.count))
            }
            return StationL10n.format(listingSource, String(items.count))
        }
        func defaultSelection() -> (checked: Set<String>, keepers: [String: String]) {
            if !groups { return (Set(items.flatMap(\.paths)), [:]) }
            var checked: Set<String> = []
            var map: [String: String] = [:]
            for item in items {
                let kept = item.newest
                for path in item.paths {
                    map[path] = kept
                    if path != kept { checked.insert(path) }
                }
            }
            return (checked, map)
        }
        func trashable(_ keepers: [String: String]) -> [String] {
            if !groups { return items.flatMap(\.paths) }
            return items.flatMap { item in
                let kept = item.keeper(using: keepers)
                return item.paths.filter { $0 != kept }
            }
        }
        func plan(checked: Set<String>, keepers: [String: String]) -> [TrashItem] {
            trashable(keepers).filter { checked.contains($0) && FileShare.browseAllowed($0) }.map { path in
                let size = items.first { $0.paths.contains(path) }?.bytes ?? 0
                let name = (path as NSString).lastPathComponent
                return TrashItem(path: path, name: name, bytes: size)
            }
        }
        func reclaim(checked: Set<String>, keepers: [String: String]) -> Int64 {
            plan(checked: checked, keepers: keepers).reduce(0) { $0 + $1.bytes }
        }
    }
    static func unfinished(_ names: [String], succeeded: [Bool]) -> [String] {
        zip(names, succeeded).compactMap { name, ok in ok ? nil : name }
    }
    static func cacheNeedsOwnAppOnly(_ message: String) -> Bool {
        message.contains("需要增强模式")
    }
    let total: Int64
    let free: Int64
    let partial: Bool
    let categories: [Category]
    let suggestions: [Suggestion]
    init(_ object: [String: Any]) throws {
        guard let total = (object["totalBytes"] as? NSNumber)?.int64Value, total > 0,
              let free = (object["freeBytes"] as? NSNumber)?.int64Value, (0...total).contains(free),
              let categories = object["categories"] as? [[String: Any]], let raw = object["suggestions"] as? [[String: Any]] else {
            throw ClipboardRPC.Failure(message: "手机返回的数据不完整")
        }
        self.total = total; self.free = free; partial = object["truncated"] as? Bool == true
        self.categories = categories.compactMap {
            guard let kind = $0["kind"] as? String, let bytes = $0["bytes"] as? NSNumber, bytes.int64Value > 0 else { return nil }
            return Category(id: kind, bytes: bytes.int64Value)
        }
        suggestions = raw.compactMap { row in
            guard let kind = row["kind"] as? String, kind != "cache", let title = row["title"] as? String else { return nil }
            let items = (row["items"] as? [[String: Any]] ?? []).compactMap { (item) -> Candidate? in
                let found = Self.copies(in: item)
                guard !found.isEmpty else { return nil }
                if kind == "duplicate" && found.count < 2 { return nil }
                return Candidate(paths: found.map(\.path), modified: found.map(\.modified),
                                 bytes: Self.fileSize(kind: kind, item: item, copies: found.count))
            }
            return Suggestion(id: kind, title: title, bytes: (row["bytes"] as? NSNumber)?.int64Value ?? 0,
                              count: (row["count"] as? NSNumber)?.intValue ?? items.count, items: items)
        }.sorted { $0.bytes > $1.bytes }
    }

    init(total: Int64, free: Int64, partial: Bool, categories: [Category], suggestions: [Suggestion]) {
        self.total = total
        self.free = free
        self.partial = partial
        self.categories = categories
        self.suggestions = suggestions
    }

    /// Drop one trashed path from the suggestions already on screen. Capacity numbers stay until the next scan.
    func removing(_ path: String) -> StorageReport {
        let next = suggestions.compactMap { group -> Suggestion? in
            var items: [Candidate] = []
            var bytes = group.bytes
            var count = group.count
            var changed = false
            for item in group.items {
                guard item.paths.contains(path) else { items.append(item); continue }
                changed = true
                if group.id == "duplicate" {
                    let fileBytes = item.bytes
                    let keptPairs = zip(item.paths, item.modified).filter { $0.0 != path }
                    if keptPairs.count >= 2 {
                        bytes = max(0, bytes - fileBytes)
                        items.append(Candidate(paths: keptPairs.map(\.0), modified: keptPairs.map(\.1), bytes: fileBytes))
                    } else {
                        bytes = max(0, bytes - fileBytes * Int64(max(0, item.paths.count - 1)))
                        count = max(0, count - 1)
                    }
                } else {
                    bytes = max(0, bytes - item.bytes)
                    count = max(0, count - 1)
                }
            }
            guard changed else { return group }
            guard count > 0 else { return nil }
            return Suggestion(id: group.id, title: group.title, bytes: bytes, count: count, items: items)
        }.sorted { $0.bytes > $1.bytes }
        return StorageReport(total: total, free: free, partial: partial, categories: categories, suggestions: next)
    }

    private static func copies(in item: [String: Any]) -> [(path: String, modified: Int64)] {
        if let rows = item["paths"] as? [[String: Any]] {
            let found = rows.compactMap(copy)
            if !found.isEmpty { return found }
        }
        if let rows = item["paths"] as? [Any] {
            var found: [(path: String, modified: Int64)] = []
            for row in rows {
                if let text = row as? String, FileShare.browseAllowed(text) {
                    found.append((text, 0))
                } else if let fields = row as? [String: Any], let one = copy(fields) {
                    found.append(one)
                }
            }
            if !found.isEmpty { return found }
        }
        if let path = item["path"] as? String, FileShare.browseAllowed(path) {
            return [(path, (item["modified"] as? NSNumber)?.int64Value ?? 0)]
        }
        return []
    }

    private static func copy(_ fields: [String: Any]) -> (path: String, modified: Int64)? {
        guard let path = fields["path"] as? String, FileShare.browseAllowed(path) else { return nil }
        return (path, (fields["modified"] as? NSNumber)?.int64Value ?? 0)
    }

    private static func fileSize(kind: String, item: [String: Any], copies: Int) -> Int64 {
        if let size = (item["fileBytes"] as? NSNumber)?.int64Value { return size }
        let bytes = (item["bytes"] as? NSNumber)?.int64Value ?? 0
        let extras = Int64(copies - 1)
        if kind == "duplicate", extras > 0, bytes >= 0, bytes % extras == 0 { return bytes / extras }
        return bytes
    }
}

private struct CacheItem: Identifiable {
    let id: String
    let bytes: Int64
}

struct CleanupPage: View {
    @ObservedObject var station: Station
    @ObservedObject private var clean: CleanSession
    @ObservedObject private var scans: LibraryStore<String, StorageReport>
    private let route: WorkstationReadRoute
    @StationViewState private var notice = ""
    @StationViewState private var expanded: String?
    @StationViewState private var cacheMode = "standard"
    @StationViewState private var previewedMode = "standard"
    @StationViewState private var cacheLimited = false
    @StationViewState private var cache: [CacheItem]?
    @StationViewState private var checked: Set<String> = []
    @StationViewState private var busy = false
    @StationViewState private var confirming = false
    @StationViewState private var picked: [String: Set<String>] = [:]
    @StationViewState private var keepers: [String: String] = [:]
    @StationViewState private var preparedScan: Date?
    @StationViewState private var pending: [StorageReport.TrashItem]?
    init(station: Station) {
        self.station = station
        _clean = ObservedObject(wrappedValue: station.clean)
        route = station.workstationReadRoute
        scans = station.library.storage
    }
    private var slot: LibraryStore<String, StorageReport>.Slot { scans.slot("report", owner: route.cacheKey) }
    private var report: StorageReport? { slot.value }
    private var reading: Bool { route.available && slot.value == nil && slot.failure.isEmpty }
    private var scanFailure: String { slot.blockingFailure }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Label(StationL10n.text("手机存储"), systemImage: "internaldrive").stationFont(size: 17, weight: .semibold)
                    Spacer()
                    if slot.refreshing {
                        ProgressView().controlSize(.small).accessibilityLabel(StationL10n.text("正在更新"))
                    }
                    if let at = slot.loadedAt, slot.value != nil {
                        Text(StationL10n.format("扫描于 {0}", at.formatted(date: .omitted, time: .shortened)))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    LibraryButton(title: "重新扫描", symbol: "arrow.clockwise") { rescan() }
                        .disabled(!route.available || slot.loading || busy)
                }
                if !route.available {
                    LibraryConnection(station: station, detail: "连接后自动统计占用空间并查找可整理的文件。").frame(minHeight: 130).librarySurface()
                } else if reading {
                    LibraryMessage(symbol: "internaldrive", title: "正在扫描手机存储", detail: "正在统计文件大小和重复内容。", loading: true)
                        .frame(minHeight: 130).librarySurface()
                } else if !scanFailure.isEmpty {
                    LibraryReadError(station: station, message: scanFailure) { rescan() }.librarySurface()
                } else if let report {
                    capacity(report)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(StationL10n.text("可整理的文件")).stationFont(size: 17, weight: .semibold)
                        VStack(spacing: 0) {
                            ForEach(report.suggestions) { suggestion in
                                suggestionRow(suggestion)
                                if suggestion.id != report.suggestions.last?.id { Divider() }
                            }
                        }.librarySurface()
                        if report.partial { Text(StationL10n.text("统计仅包含本次可扫描的项目。")).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if route.available { cacheSection }
                shortcuts
                if !slot.refreshFailure.isEmpty {
                    Text(StationL10n.text(slot.refreshFailure)).foregroundStyle(StationPalette.caution).textSelection(.enabled)
                }
                if !notice.isEmpty { Text(notice).foregroundStyle(.secondary).textSelection(.enabled) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 6)
        }
        .libraryPageInsets()
        .task { loadScan(force: false) }
        .onAppear {
            prepareIfNeeded()
            if clean.batchEnabled { station.syncCleanAccess() }
        }
        .onChange(of: slot.loadedAt) { _, _ in prepareIfNeeded() }
        .alert(StationL10n.text("清理所选缓存？"), isPresented: $confirming) {
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("清理缓存"), role: .destructive) { clearCache() }
        } message: {
            let bytes = cache?.filter { checked.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes } ?? 0
            Text(StationL10n.format("清理 {0} 个应用的缓存，约 {1}，不清除应用数据，无法恢复。",
                                     String(checked.count), TransferBytes.text(bytes)))
        }
        .alert(StationL10n.text("移入回收站？"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { items in
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("移入回收站"), role: .destructive) { trash(items) }
        } message: { items in
            let bytes = items.reduce(Int64(0)) { $0 + $1.bytes }
            Text(StationL10n.format("将 {0} 项移入回收站，约 {1}。可以从「最近删除」恢复。",
                                     String(items.count), TransferBytes.text(bytes)))
        }
    }
    private func capacity(_ result: StorageReport) -> some View {
        let used = result.total - result.free
        let otherUsed = max(Int64(0), used - result.categories.reduce(Int64(0)) { $0 + $1.bytes })
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(StationL10n.format("已用 {0}", TransferBytes.text(used))).stationFont(size: 22, weight: .semibold)
                Spacer()
                Text(StationL10n.format("可用 {0} / 共 {1}", TransferBytes.text(result.free), TransferBytes.text(result.total)))
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.06))
                    HStack(spacing: 0) {
                        ForEach(result.categories) { c in
                            c.color.frame(width: geo.size.width * min(1, Double(c.bytes) / Double(result.total)))
                        }
                        Color.secondary.opacity(0.45)
                    }
                    .frame(width: geo.size.width * Double(used) / Double(result.total), alignment: .leading).clipped()
                }.clipShape(Capsule())
            }.frame(height: 12).accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(result.categories) { c in
                    HStack(spacing: 6) {
                        Circle().fill(c.color).frame(width: 7, height: 7)
                        Text(StationL10n.text(c.title))
                        Text(TransferBytes.text(c.bytes)).monospacedDigit().foregroundStyle(.secondary)
                    }.font(.callout)
                }
                if otherUsed > 0 {
                    HStack(spacing: 6) {
                        Circle().fill(Color.secondary.opacity(0.45)).frame(width: 7, height: 7)
                        Text(StationL10n.text("其他已用"))
                        Text(TransferBytes.text(otherUsed)).monospacedDigit().foregroundStyle(.secondary)
                    }.font(.callout)
                }
            }
        }.padding(18).librarySurface()
    }
    private func suggestionRow(_ group: StorageReport.Suggestion) -> some View {
        let choice = live(group)
        let plan = group.plan(checked: choice.checked, keepers: choice.keepers)
        let trashable = group.trashable(choice.keepers)
        let allOn = !trashable.isEmpty && trashable.allSatisfy { choice.checked.contains($0) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(get: { allOn }, set: { selectAll(group, on: $0) })) {
                    Text(StationL10n.text("全选"))
                }
                .toggleStyle(.checkbox).labelsHidden()
                .accessibilityLabel(StationL10n.format("全选 {0}", StationL10n.text(group.title)))
                .disabled(group.items.isEmpty || busy || slot.loading)
                Button {
                    expanded = expanded == group.id ? nil : group.id
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: group.mark).foregroundStyle(.secondary).frame(width: 22)
                        Text(StationL10n.text(group.title)).fontWeight(.medium)
                        Text(group.listing()).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(StationL10n.format("将释放 {0}", TransferBytes.text(group.reclaim(checked: choice.checked, keepers: choice.keepers))))
                            .monospacedDigit()
                        Image(systemName: expanded == group.id ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(group.items.isEmpty || busy || slot.loading)
                Button(StationL10n.text("移入回收站")) { pending = plan }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(plan.isEmpty || busy || slot.loading)
            }.padding(.horizontal, 14).padding(.vertical, 10).background { HoverWash(radius: 0) }
            if expanded == group.id {
                Divider().padding(.leading, 48)
                ForEach(Array(group.items.enumerated()), id: \.element.id) { groupIdx, item in
                    let keeper = item.keeper(using: choice.keepers)
                    ForEach(Array(item.paths.enumerated()), id: \.element) { _, path in
                        HStack(spacing: 8) {
                            if group.groups && path == keeper {
                                Image(systemName: "checkmark.circle").foregroundStyle(.secondary).frame(width: 18)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text((path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Text((path as NSString).deletingLastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Text(StationL10n.text("保留")).font(.caption).foregroundStyle(.secondary)
                            } else {
                                Toggle(isOn: Binding(get: { choice.checked.contains(path) }, set: { toggle(path, in: group, on: $0) })) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text((path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                        Text((path as NSString).deletingLastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    }
                                }.toggleStyle(.checkbox).disabled(busy || slot.loading)
                            }
                            Spacer(minLength: 8)
                            if group.groups && path != keeper {
                                Button(StationL10n.text("保留这份")) { keep(path, in: item, group: group) }
                                    .controlSize(.small).disabled(busy || slot.loading)
                            }
                            Text(TransferBytes.text(item.bytes)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }.padding(.leading, 48).padding(.trailing, 14).padding(.vertical, 7)
                    }
                    if group.groups && groupIdx < group.items.count - 1 {
                        Divider().padding(.leading, 48)
                    }
                }
            }
        }
    }
    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(StationL10n.text("更多整理")).stationFont(size: 17, weight: .semibold)
            HStack(spacing: 10) {
                LibraryButton(title: "本机检查照片", symbol: "photo.on.rectangle") {
                    station.pendingPhotoReview = true
                    station.showWorkspace(.photos)
                }
                LibraryButton(title: "查看最近删除", symbol: "trash") {
                    station.phoneFiles.pane = .trash; station.showWorkspace(.files)
                }
            }
        }
    }
    private var cacheSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(StationL10n.text("应用缓存")).stationFont(size: 17, weight: .semibold)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Picker(StationL10n.text("缓存范围"), selection: $cacheMode) {
                        Text(StationL10n.text("手机工位")).tag("standard")
                        Text(StationL10n.text("其他应用 · Shizuku")).tag("enhanced")
                    }.labelsHidden().fixedSize()
                        .disabled(busy || (clean.batchEnabled && (clean.actionsHidden || clean.receipt != nil)))
                        .onChange(of: cacheMode) { _, _ in
                            cache = nil; checked = []; notice = ""; cacheLimited = false
                            if clean.batchEnabled { clean.discardUnsentPreview() }
                        }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Button(StationL10n.text("预览缓存")) { previewCache() }.disabled(busy || (clean.batchEnabled && clean.actionsHidden))
                }.padding(.horizontal, 14).padding(.vertical, 11)
                Divider()
                if let cache {
                    if cache.isEmpty {
                        Text(StationL10n.text("没有可清理的缓存")).font(.callout).foregroundStyle(.secondary).padding(14)
                    } else {
                        VStack(spacing: 0) {
                            Toggle(isOn: Binding(get: { cache.allSatisfy { checked.contains($0.id) } }, set: { on in
                                checked = on ? Set(cache.map(\.id)) : []
                            })) {
                                Text(StationL10n.text("全选"))
                            }
                            .toggleStyle(.checkbox)
                            .disabled(busy || (clean.batchEnabled && (clean.readOnly || clean.actionsHidden || clean.receipt != nil)))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            Divider().padding(.leading, 36)
                            ForEach(cache) { item in
                                Toggle(isOn: Binding(get: { checked.contains(item.id) }, set: { value in
                                    if value { checked.insert(item.id) } else { checked.remove(item.id) }
                                })) {
                                    HStack {
                                        Text(item.id).lineLimit(1).truncationMode(.middle)
                                        if clean.batchEnabled, let step = clean.receipt?.items.first(where: { $0.package == item.id }) {
                                            Text(StationL10n.text(cacheStepTitle(step.state))).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(TransferBytes.text(item.bytes)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                }.disabled(busy || (clean.batchEnabled && (clean.readOnly || clean.actionsHidden || clean.receipt != nil)))
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                if item.id != cache.last?.id { Divider().padding(.leading, 36) }
                            }
                        }
                        if !checked.isEmpty {
                            Divider()
                            HStack {
                                Text(StationL10n.format("已选 {0} 项", String(checked.count))).font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                Button(StationL10n.format("清理所选缓存 · {0}", TransferBytes.text(cache.filter { checked.contains($0.id) }.reduce(0) { $0 + $1.bytes }))) {
                                    confirming = true
                                }.buttonStyle(.borderedProminent)
                                    .disabled(busy || (clean.batchEnabled && (clean.readOnly || clean.actionsHidden)))
                            }.padding(.horizontal, 14).padding(.vertical, 10)
                        }
                    }
                } else {
                    Text(StationL10n.text("选择范围并点击预览缓存，确认后再清理。"))
                        .font(.callout).foregroundStyle(.secondary).padding(14)
                }
                if clean.batchEnabled, clean.receipt != nil || clean.flow == .unknown {
                    Divider()
                    HStack {
                        Text(StationL10n.format("已完成 {0}，未执行 {1}，待核实 {2}",
                                                String(clean.completedCount), String(clean.notRunCount), String(clean.unverifiedCount)))
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(StationL10n.text("核对")) {
                            run {
                                station.syncCleanAccess()
                                await clean.refreshStatus()
                                if let receipt = clean.receipt {
                                    cache = receipt.items.map { CacheItem(id: $0.package, bytes: $0.estimatedBytes) }
                                }
                            }
                        }.disabled(busy || clean.actionsHidden || !clean.connected)
                    }.padding(.horizontal, 14).padding(.vertical, 10)
                }
                if clean.batchEnabled, !clean.notice.isEmpty {
                    Text(StationL10n.text(clean.notice)).font(.callout).foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.bottom, 10).textSelection(.enabled)
                }
            }.librarySurface()
        }
    }
    private func rescan() { expanded = nil; loadScan(force: true) }
    private func loadScan(force: Bool) {
        guard route.available else { return }
        let owner = route.cacheKey
        let session = route
        let reader = station
        let fetch: @MainActor () async throws -> StorageReport = {
            try Task.checkCancellation()
            return try await StorageReport(reader.libraryCall(session, "storage_scan", timeout: 90))
        }
        if force { scans.reload("report", owner: owner, session: session, fetch: fetch) }
        else { scans.ensure("report", owner: owner, session: session, fetch: fetch) }
    }
    private func run(_ block: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; notice = ""
        Task {
            defer { busy = false }
            do { try await block() }
            catch { if !(error is CancellationError) { notice = StationL10n.text(error.localizedDescription) } }
        }
    }
    private func cacheStepTitle(_ state: CleanStepPhase) -> String {
        switch state {
        case .complete: return "已完成"
        case .failed, .skipped: return "未执行"
        case .pending, .running, .unknown: return "待核实"
        }
    }
    private func previewCache() {
        cacheLimited = false
        if clean.batchEnabled {
            run {
                station.syncCleanAccess()
                let wanted: CleanMode = cacheMode == "enhanced" ? .enhanced : .standard
                await clean.preview(mode: wanted)
                if wanted == .enhanced, clean.offer == nil, StorageReport.cacheNeedsOwnAppOnly(clean.notice) {
                    await clean.preview(mode: .standard)
                    cacheLimited = clean.offer != nil || (clean.readOnly && !clean.legacyRows.isEmpty)
                }
                showCachePreview()
                previewedMode = clean.offer?.mode.rawValue ?? (cacheLimited ? "standard" : cacheMode)
                if cacheLimited {
                    notice = StationL10n.text("没有 Shizuku，只清理了本应用缓存，其余没有清理。")
                }
            }
            return
        }
        cache = nil; checked = []
        run {
            let wanted = cacheMode
            do {
                cache = try await loadLegacyCache(wanted)
                previewedMode = wanted
            } catch {
                guard wanted == "enhanced", StorageReport.cacheNeedsOwnAppOnly(error.localizedDescription) else { throw error }
                cache = try await loadLegacyCache("standard")
                previewedMode = "standard"
                cacheLimited = true
                notice = StationL10n.text("没有 Shizuku，只清理了本应用缓存，其余没有清理。")
            }
            checked = Set(cache?.map(\.id) ?? [])
        }
    }
    private func showCachePreview() {
        if let offer = clean.offer, clean.flow == .preview || clean.flow == .confirming {
            cache = offer.targets.map { CacheItem(id: $0.package, bytes: $0.estimatedBytes) }
            checked = Set(cache?.map(\.id) ?? [])
        } else if clean.readOnly {
            cache = clean.legacyRows.map { CacheItem(id: $0.package, bytes: $0.estimatedBytes) }
            checked = Set(cache?.map(\.id) ?? [])
        }
    }
    private func loadLegacyCache(_ mode: String) async throws -> [CacheItem] {
        let reply = try await station.libraryCall(route, "storage_clean", ["action": "preview", "mode": mode], timeout: 60)
        guard let rows = reply["packages"] as? [[String: Any]] else { throw ClipboardRPC.Failure(message: "手机返回的数据不完整") }
        return rows.compactMap {
            guard let id = $0["package"] as? String, let size = $0["bytes"] as? NSNumber, size.int64Value > 0 else { return nil }
            return CacheItem(id: id, bytes: size.int64Value)
        }.sorted { $0.bytes > $1.bytes }
    }
    private func clearCache() {
        let selected = cache?.filter { checked.contains($0.id) }.map(\.id) ?? []
        guard !selected.isEmpty else { return }
        let limited = cacheLimited
        if clean.batchEnabled {
            run {
                station.syncCleanAccess()
                guard clean.stage(selected) else { return }
                await clean.confirm()
                if let receipt = clean.receipt {
                    cache = receipt.items.map { CacheItem(id: $0.package, bytes: $0.estimatedBytes) }
                }
                checked = []
                notice = cacheResultNotice(limited: limited)
                if clean.flow == .complete { rescan() }
            }
            return
        }
        let mode = previewedMode
        run {
            defer { cache = nil; checked = [] }
            let result = try await station.libraryCall(route, "storage_clean", ["action": "execute", "mode": mode, "packages": selected, "confirm": true], timeout: 90)
            guard let id = result["id"] as? String else { throw ClipboardRPC.Failure(message: "请刷新并核实清理结果") }
            if limited {
                notice = StationL10n.text("没有 Shizuku，只清理了本应用缓存，其余没有清理。")
            } else {
                notice = StationL10n.format("已清理所选缓存，回执 {0}", id)
            }
            rescan()
        }
    }
    private func cacheResultNotice(limited: Bool) -> String {
        if clean.flow == .unknown || clean.receipt == nil { return clean.notice }
        let missed = clean.receipt?.items.filter { $0.state != .complete }.map(\.package) ?? []
        if !missed.isEmpty { return StationL10n.format("其余没有清理：{0}", missed.joined(separator: "、")) }
        if limited { return StationL10n.text("没有 Shizuku，只清理了本应用缓存，其余没有清理。") }
        return clean.notice
    }
    private func live(_ group: StorageReport.Suggestion) -> (checked: Set<String>, keepers: [String: String]) {
        if preparedScan == slot.loadedAt, picked[group.id] != nil { return (picked[group.id] ?? [], keepers) }
        return group.defaultSelection()
    }
    private func prepareIfNeeded() {
        guard let report, let at = slot.loadedAt, preparedScan != at else { return }
        var next: [String: Set<String>] = [:]
        var map: [String: String] = [:]
        for group in report.suggestions {
            let defaults = group.defaultSelection()
            next[group.id] = defaults.checked
            map.merge(defaults.keepers) { _, new in new }
        }
        picked = next
        keepers = map
        pending = nil
        preparedScan = at
    }
    private func selectAll(_ group: StorageReport.Suggestion, on: Bool) {
        prepareIfNeeded()
        picked[group.id] = on ? Set(group.trashable(keepers)) : []
    }
    private func toggle(_ path: String, in group: StorageReport.Suggestion, on: Bool) {
        prepareIfNeeded()
        var set = picked[group.id] ?? group.defaultSelection().checked
        if on { set.insert(path) } else { set.remove(path) }
        if group.groups, let item = group.items.first(where: { $0.paths.contains(path) }), item.keeper(using: keepers) == path {
            set.remove(path)
        }
        picked[group.id] = set
    }
    private func keep(_ path: String, in item: StorageReport.Candidate, group: StorageReport.Suggestion) {
        prepareIfNeeded()
        let previous = item.keeper(using: keepers)
        for copy in item.paths { keepers[copy] = path }
        var set = picked[group.id] ?? []
        set.remove(path)
        if previous != path { set.insert(previous) }
        picked[group.id] = set
    }
    /// 一项失败继续处理其余项。Android/data 与 Android/obb 不在可移入的名单里。
    private func trash(_ items: [StorageReport.TrashItem]) {
        guard !items.isEmpty else { return }
        run {
            var names: [String] = []
            var succeeded: [Bool] = []
            var removed: [String] = []
            for item in items {
                names.append(item.name)
                guard FileShare.browseAllowed(item.path) else {
                    succeeded.append(false)
                    continue
                }
                do {
                    let stat = try await station.libraryStat(route, path: item.path)
                    guard stat.size == item.bytes else { throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。") }
                    _ = try await station.libraryCall(route, "trash_put", ["path": item.path, "targetVersion": stat.version])
                    removed.append(item.path)
                    succeeded.append(true)
                } catch {
                    succeeded.append(false)
                }
            }
            if !removed.isEmpty {
                scans.edit("report", owner: route.cacheKey) { current in
                    var next = current
                    for path in removed { next = next.removing(path) }
                    current = next
                }
                station.library.phoneFilesChanged(route.cacheKey)
                for path in removed {
                    for key in Array(picked.keys) {
                        if var set = picked[key] {
                            set.remove(path)
                            picked[key] = set
                        }
                    }
                    keepers[path] = nil
                }
            }
            let failed = StorageReport.unfinished(names, succeeded: succeeded)
            if failed.isEmpty, let only = items.count == 1 ? items.first?.name : nil {
                notice = StationL10n.format("“{0}”已移入回收站。", only)
            } else if failed.isEmpty {
                notice = StationL10n.format("已将 {0} 项移入回收站。", String(removed.count))
            } else {
                notice = StationL10n.format("未完成：{0}", failed.joined(separator: "、"))
            }
        }
    }
}
