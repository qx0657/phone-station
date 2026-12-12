import AppKit
import SwiftUI
import Vision

struct PhotoTile: Identifiable, Hashable {
    let path: String
    let name: String
    let kind: String
    let modified: Int64
    let bytes: Int64
    var id: String { path }
    var date: Date { Date(timeIntervalSince1970: Double(modified) / 1000) }
    init?(_ row: [String: Any]) {
        guard let path = row["path"] as? String, FileShare.browseAllowed(path), let name = row["name"] as? String,
              let time = row["modified"] as? NSNumber else { return nil }
        self.path = path; self.name = name; kind = row["kind"] as? String ?? "photo"
        modified = time.int64Value; bytes = (row["bytes"] as? NSNumber)?.int64Value ?? 0
    }
}
struct PhotoAlbum: Identifiable { let id: String; let name: String; let count: Int }
struct PhotoPreview {
    let data: Data
    let mime: String
    let image: NSImage
    static func decode(_ reply: [String: Any], for path: String) -> PhotoPreview? {
        guard reply["path"] as? String == path, reply["decoded"] as? Bool == true,
              let mime = reply["mime"] as? String, ["image/jpeg", "image/png"].contains(mime),
              let encoded = (reply["base64"] ?? reply["png"]) as? String, encoded.utf8.count <= 700_000,
              let data = Data(base64Encoded: encoded), let image = NSImage(data: data) else { return nil }
        return PhotoPreview(data: data, mime: mime, image: image)
    }
}

@MainActor
final class PhotoLibraryModel: ObservableObject {
    @Published var items: [PhotoTile] = []
    @Published var albums: [PhotoAlbum] = []
    @Published var previews: [PhotoTile: PhotoPreview] = [:]
    @Published var unavailable: Set<PhotoTile> = []
    @Published var text: [PhotoTile: String] = [:]
    @Published var hasMore = false
    @Published var partial = false
    @Published var loading = true
    @Published var loadingMore = false
    @Published var failure = ""
    @Published var notice = ""
    private var offset = 0
    private var epoch = UUID()
    private var activeThumbnails = 0
    private var thumbnailWaiters: [(id: UUID, continuation: CheckedContinuation<Void, Never>)] = []
    @Published var refreshing = false
    /// A loaded album stays on screen. Coming back within this age does not read the phone again.
    static let maxAge: TimeInterval = 30
    private var loadedAlbum: String?
    private var loadedAt: Date?
    private var readID = 0
    private var activeAlbum: String?
    private var activeRoute: WorkstationReadRoute?

    private func acquireThumbnailSlot() async throws {
        while activeThumbnails >= 2 {
            try Task.checkCancellation()
            let waiterID = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    if Task.isCancelled || activeThumbnails < 2 {
                        continuation.resume()
                        return
                    }
                    thumbnailWaiters.append((waiterID, continuation))
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    guard let self, let idx = self.thumbnailWaiters.firstIndex(where: { $0.id == waiterID }) else { return }
                    let waiter = self.thumbnailWaiters.remove(at: idx)
                    waiter.continuation.resume()
                }
            }
        }
        if Task.isCancelled {
            wakeThumbnailWaiter()
            throw CancellationError()
        }
        activeThumbnails += 1
    }

    private func wakeThumbnailWaiter() {
        if activeThumbnails < 2, !thumbnailWaiters.isEmpty {
            let next = thumbnailWaiters.removeFirst()
            next.continuation.resume()
        }
    }

    private func releaseThumbnailSlot() {
        activeThumbnails = max(0, activeThumbnails - 1)
        wakeThumbnailWaiter()
    }

    func load(station: Station, route: WorkstationReadRoute, album: String, more: Bool = false) async {
        if more {
            guard hasMore, !loadingMore, !loading, !refreshing else { return }
            loadingMore = true
        } else {
            epoch = UUID(); items = []; offset = 0; hasMore = false; partial = false
            previews = [:]; text = [:]; unavailable = []; loading = true; loadingMore = false
        }
        let request = epoch
        let generation = readID
        defer { if request == epoch, generation == readID { loading = false; loadingMore = false } }
        failure = ""
        do {
            let page = try await station.libraryCall(route, "media_items", ["album": album, "offset": offset, "limit": 36, "includeAlbums": !more], timeout: 60)
            guard request == epoch, generation == readID else { return }
            guard let rows = page["items"] as? [[String: Any]], page["album"] as? String == album else { throw ClipboardRPC.Failure(message: "手机没有返回相册内容，请检查手机版本。") }
            var known = Set(items.map(\.id))
            items += rows.compactMap(PhotoTile.init).filter { known.insert($0.id).inserted }
            items.sort { $0.modified != $1.modified ? $0.modified > $1.modified : $0.path < $1.path }
            offset += rows.count
            hasMore = page["hasMore"] as? Bool == true && !rows.isEmpty
            partial = !hasMore && page["truncated"] as? Bool == true
            rememberThumbnails(rows)
            loading = false
            if !more {
                let raw: [[String: Any]]?
                if let embedded = page["albums"] as? [[String: Any]] { raw = embedded }
                else {
                    let legacy = try await station.libraryCall(route, "media_albums", timeout: 60)
                    raw = legacy["albums"] as? [[String: Any]]
                }
                guard request == epoch, generation == readID else { return }
                albums = (raw ?? []).compactMap {
                    guard let id = $0["id"] as? String, let name = $0["name"] as? String else { return nil }
                    return PhotoAlbum(id: id, name: name, count: ($0["count"] as? NSNumber)?.intValue ?? 0)
                }
            }
        } catch { if request == epoch, generation == readID, !Task.isCancelled, !(error is CancellationError) { failure = error.localizedDescription } }
    }

    /// Show the album already loaded for this phone. Read only when it is missing or older than `maxAge`.
    func ensure(station: Station, route: WorkstationReadRoute, album: String) {
        if activeAlbum == album, activeRoute == route, loading || refreshing || loadingMore { return }
        if loadedAlbum == album, let loadedAt, Date().timeIntervalSince(loadedAt) < Self.maxAge { return }
        start(station: station, route: route, album: album, quiet: loadedAlbum == album)
    }

    /// The user asked to refresh. A loaded album updates behind the grid.
    func reload(station: Station, route: WorkstationReadRoute, album: String) {
        start(station: station, route: route, album: album, quiet: loadedAlbum == album)
    }

    /// The phone's files changed elsewhere. The grid stays until the next visit reads behind it.
    func expire() { loadedAt = nil }

    /// Drop the in-flight read when this model is replaced by another phone's library.
    func cancel() {
        readID += 1
        activeAlbum = nil
        activeRoute = nil
        epoch = UUID()
        loading = false
        refreshing = false
        loadingMore = false
    }

    private func start(station: Station, route: WorkstationReadRoute, album: String, quiet: Bool) {
        readID += 1
        let id = readID
        activeAlbum = album
        activeRoute = route
        if quiet {
            refreshing = true
            failure = ""
        } else {
            epoch = UUID()
            items = []
            offset = 0
            hasMore = false
            partial = false
            previews = [:]
            text = [:]
            unavailable = []
            loading = true
            loadingMore = false
            refreshing = false
            failure = ""
            notice = ""
            loadedAlbum = nil
            loadedAt = nil
        }
        Task { @MainActor [weak self] in
            await self?.finishRead(id: id, station: station, route: route, album: album, quiet: quiet)
        }
    }

    private func finishRead(id: Int, station: Station, route: WorkstationReadRoute, album: String, quiet: Bool) async {
        do {
            let page = try await station.libraryCall(route, "media_items", ["album": album, "offset": quiet ? 0 : offset, "limit": 36, "includeAlbums": true], timeout: 60)
            try Task.checkCancellation()
            guard readID == id else { return }
            guard let rows = page["items"] as? [[String: Any]], page["album"] as? String == album else {
                throw ClipboardRPC.Failure(message: "手机没有返回相册内容，请检查手机版本。")
            }
            let tiles = Self.uniqueTiles(rows)
            if quiet {
                let sameHead = items.prefix(tiles.count).map(\.id) == tiles.map(\.id)
                let hasMorePage = page["hasMore"] as? Bool == true && !rows.isEmpty
                let unchanged = sameHead && (items.count == tiles.count || (hasMorePage && tiles.count >= 36 && items.count >= tiles.count))
                if !unchanged {
                    let kept = Set(tiles.map(\.id))
                    previews = previews.filter { kept.contains($0.key.id) }
                    text = text.filter { kept.contains($0.key.id) }
                    unavailable = unavailable.filter { kept.contains($0.id) }
                    items = tiles
                    offset = rows.count
                    hasMore = page["hasMore"] as? Bool == true && !rows.isEmpty
                    partial = !hasMore && page["truncated"] as? Bool == true
                }
            } else {
                var known = Set(items.map(\.id))
                items += tiles.filter { known.insert($0.id).inserted }
                items.sort { $0.modified != $1.modified ? $0.modified > $1.modified : $0.path < $1.path }
                offset += rows.count
                hasMore = page["hasMore"] as? Bool == true && !rows.isEmpty
                partial = !hasMore && page["truncated"] as? Bool == true
                loading = false
            }
            rememberThumbnails(rows)
            try await applyAlbums(page, id: id, station: station, route: route)
            guard readID == id else { return }
            loadedAlbum = album
            loadedAt = Date()
            failure = ""
        } catch {
            guard readID == id else { return }
            if !(error is CancellationError), !Task.isCancelled { failure = error.localizedDescription }
        }
        if readID == id {
            loading = false
            refreshing = false
            activeAlbum = nil
            activeRoute = nil
        }
    }

    private static func uniqueTiles(_ rows: [[String: Any]]) -> [PhotoTile] {
        var known = Set<String>()
        return rows.compactMap(PhotoTile.init).filter { known.insert($0.id).inserted }
            .sorted { $0.modified != $1.modified ? $0.modified > $1.modified : $0.path < $1.path }
    }

    private func applyAlbums(_ page: [String: Any], id: Int, station: Station, route: WorkstationReadRoute) async throws {
        let raw: [[String: Any]]?
        if let embedded = page["albums"] as? [[String: Any]] { raw = embedded }
        else {
            let legacy = try await station.libraryCall(route, "media_albums", timeout: 60)
            guard readID == id else { return }
            raw = legacy["albums"] as? [[String: Any]]
        }
        guard readID == id else { return }
        albums = (raw ?? []).compactMap {
            guard let albumID = $0["id"] as? String, let name = $0["name"] as? String else { return nil }
            return PhotoAlbum(id: albumID, name: name, count: ($0["count"] as? NSNumber)?.intValue ?? 0)
        }
    }

    func thumbnail(_ tile: PhotoTile, station: Station, route: WorkstationReadRoute) async throws -> PhotoPreview? {
        if let preview = previews[tile] { return preview }
        if unavailable.contains(tile) { return nil }
        let request = epoch
        try await acquireThumbnailSlot()
        defer { releaseThumbnailSlot() }
        if let preview = previews[tile] { return preview }
        if unavailable.contains(tile) { return nil }
        guard request == epoch, items.contains(tile) else { throw CancellationError() }
        let fetch = PhotoThumbnailFetch(directory: PhotoThumbCache.folder) { name, args in
            try await station.libraryCall(route, name, args)
        }
        guard let loaded = try await fetch.load(path: tile.path, modified: tile.modified, bytes: tile.bytes),
              let image = NSImage(data: loaded.data) else {
            guard request == epoch, items.contains(tile) else { throw CancellationError() }
            unavailable.insert(tile)
            return nil
        }
        guard request == epoch, items.contains(tile) else { throw CancellationError() }
        let preview = PhotoPreview(data: loaded.data, mime: loaded.mime, image: image)
        if previews.count >= 300, let old = previews.keys.first { previews.removeValue(forKey: old) }
        previews[tile] = preview
        return preview
    }

    private func rememberThumbnails(_ rows: [[String: Any]]) {
        PhotoThumbCache.absorb(rows, directory: PhotoThumbCache.folder)
        for row in rows {
            guard let path = row["path"] as? String,
                  let tile = items.first(where: { $0.path == path }),
                  previews[tile] == nil,
                  let cached = PhotoThumbCache.load(key: PhotoThumbCache.Key(path: tile.path, modified: tile.modified, bytes: tile.bytes), directory: PhotoThumbCache.folder),
                  let image = NSImage(data: cached.data) else { continue }
            previews[tile] = PhotoPreview(data: cached.data, mime: cached.mime, image: image)
        }
    }
    func showThumbnail(_ tile: PhotoTile, station: Station, route: WorkstationReadRoute) async {
        let request = epoch
        do {
            if let preview = try await thumbnail(tile, station: station, route: route), text[tile] == nil, tile.kind != "video" {
                let label = await PhotoText.read(preview.data)
                if request == epoch, !Task.isCancelled { text[tile] = label }
            }
        } catch {
            if request == epoch, !(error is CancellationError), !Task.isCancelled { unavailable.insert(tile) }
        }
    }
    func remove(_ tile: PhotoTile, station: Station, route: WorkstationReadRoute, expectedVersion: String?) async throws {
        let stat = try await station.libraryStat(route, path: tile.path)
        guard stat.size == tile.bytes, stat.modified / 1000 == tile.modified / 1000,
              expectedVersion == nil || expectedVersion == stat.version else { throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。") }
        let reply = try await station.libraryCall(route, "media_delete", ["path": tile.path, "targetVersion": stat.version])
        guard reply["id"] as? String != nil else { throw ClipboardRPC.Failure(message: "请刷新并核实操作结果") }
        items.removeAll { $0 == tile }; offset = max(0, offset - 1)
        previews[tile] = nil; text[tile] = nil
        notice = StationL10n.format("“{0}”已移入回收站。", tile.name)
        station.library.phoneFilesChanged(route.cacheKey)
    }
}

struct PhotosPage: View {
    @ObservedObject var station: Station
    @ObservedObject private var model: PhotoLibraryModel
    private let route: WorkstationReadRoute
    @StationViewState private var album: String
    @StationViewState private var review: Bool
    @StationViewState private var query = ""
    @StationViewState private var settings = false
    @StationViewState private var configuredProvider = PhotoProvider.saved
    @StationViewState private var inspection: InspectionContext?
    @StationViewState private var analysis: PhotoReviewResult?
    @StationViewState private var scanID: UUID?
    @StationViewState private var scanned = 0
    struct InspectionContext: Identifiable {
        let id = UUID()
        let initial: PhotoTile
        let tiles: [PhotoTile]
        let groupTitle: String?
    }
    init(station: Station) {
        self.station = station
        route = station.workstationReadRoute
        let library = station.library
        _model = ObservedObject(wrappedValue: library.photos(for: route.cacheKey))
        _album = State(initialValue: library.photoAlbum)
        _review = State(initialValue: library.photoReview || station.pendingPhotoReview)
    }
    private var visible: [PhotoTile] {
        model.items.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || model.text[$0]?.localizedCaseInsensitiveContains(query) == true }
    }
    private var candidates: [PhotoTile] { Array(model.items.lazy.filter { $0.kind != "video" }.prefix(120)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Picker(StationL10n.text("照片视图"), selection: $review) {
                    Text(StationL10n.text("图库")).tag(false)
                    Text(StationL10n.text("整理照片")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 6)
                if !review {
                    LibrarySearch(prompt: "搜索名称或文字", text: $query)
                        .frame(maxWidth: 220)
                        .disabled(!route.available)
                }
                LibraryButton(title: "AI 设置", symbol: "sparkles") { settings = true }
                    .help(configuredProvider.map { "\($0.model) · \($0.endpoint.host ?? "")" } ?? StationL10n.text("照片 AI 设置"))
                LibraryButton(title: "刷新", symbol: "arrow.clockwise", iconOnly: true) {
                    model.reload(station: station, route: route, album: album)
                }.disabled(!route.available)
            }
            HStack(spacing: 10) {
                Picker(StationL10n.text("相册"), selection: $album) {
                    Text(StationL10n.text("最近项目")).tag("all")
                    ForEach(model.albums.filter { $0.id != "all" }) { a in
                        Text((a.id.isEmpty ? StationL10n.text("手机存储") : StationL10n.text(a.name)) + "  ·  " + String(a.count)).tag(a.id)
                    }
                }.labelsHidden().fixedSize(horizontal: false, vertical: true).frame(maxWidth: 260, alignment: .leading).disabled(!route.available)
                Spacer()
                if route.available && !(model.loading && model.items.isEmpty) {
                    if model.refreshing {
                        ProgressView().controlSize(.small).accessibilityLabel(StationL10n.text("正在更新"))
                    }
                    Text(StationL10n.format("已载入 {0} 项", String(model.items.count))).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if !route.available {
                LibraryConnection(station: station, detail: "连接后将按时间显示手机上最新的照片和视频。").librarySurface()
            } else if model.loading && model.items.isEmpty {
                LibraryMessage(symbol: "photo", title: "正在读取最近照片", loading: true).librarySurface()
            } else if !model.failure.isEmpty && model.items.isEmpty {
                LibraryReadError(station: station, message: model.failure) {
                    model.reload(station: station, route: route, album: album)
                }.librarySurface()
            } else if review {
                reviewPane
            } else if visible.isEmpty {
                LibraryMessage(symbol: "photo.on.rectangle", title: query.isEmpty ? "这个相册里没有照片或视频" : "没有匹配的照片",
                               actionTitle: query.isEmpty ? nil : "清除搜索") { query = "" }.librarySurface()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(days, id: \.date) { day in
                            VStack(alignment: .leading, spacing: 9) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(day.date, format: .dateTime.year().month(.wide).day()).stationFont(size: 15, weight: .semibold)
                                    Text(StationL10n.format("{0} 项", String(day.items.count))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                tiles(day.items, context: visible, groupTitle: nil)
                            }
                        }
                    }.padding(.bottom, 6)
                }
            }
            if model.hasMore {
                Button(StationL10n.text(model.loadingMore ? "正在载入…" : "载入更多照片")) {
                    Task { await model.load(station: station, route: route, album: album, more: true) }
                }.disabled(model.loadingMore || model.refreshing || scanID != nil)
            }
            if model.partial { Text(StationL10n.text("手机仅返回了部分图库。")).font(.caption).foregroundStyle(.secondary) }
            if !model.failure.isEmpty && !model.items.isEmpty { Text(StationL10n.text(model.failure)).foregroundStyle(StationPalette.caution) }
            if !model.notice.isEmpty { Text(model.notice).foregroundStyle(.secondary) }
        }
        .libraryPageInsets()
        .onAppear {
            configuredProvider = PhotoProvider.saved
            if station.pendingPhotoReview {
                station.pendingPhotoReview = false
                review = true
            }
            station.library.photoReview = review
        }
        .onChange(of: album) { _, next in
            station.library.rememberAlbum(next, owner: route.cacheKey)
            scanID = nil
            analysis = nil
            inspection = nil
        }
        .onChange(of: review) { _, next in station.library.photoReview = next }
        .task(id: album) {
            guard route.available else { return }
            model.ensure(station: station, route: route, album: album)
        }
        .sheet(isPresented: $settings, onDismiss: { configuredProvider = PhotoProvider.saved }) { PhotoProviderSettings() }
        .sheet(item: $inspection) { context in
            PhotoInspector(station: station, model: model, route: route, initial: context.initial,
                           contextTiles: context.tiles, groupTitle: context.groupTitle, versions: analysis?.versions ?? [:]) {
                analysis = nil
            }
        }
        .task(id: scanID) {
            guard let id = scanID else { return }
            do {
                let result = try await PhotoReviewResult.scan(candidates, model: model, station: station, route: route) { scanned = $0 }
                if scanID == id && !Task.isCancelled { analysis = result }
            } catch { if scanID == id && !Task.isCancelled { model.notice = StationL10n.text(error.localizedDescription) } }
            if scanID == id { scanID = nil }
        }
    }
    private var days: [(date: Date, items: [PhotoTile])] {
        let groups = Dictionary(grouping: visible) { Calendar.current.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }
    private func tiles(_ items: [PhotoTile], context: [PhotoTile], groupTitle: String?) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 125, maximum: 210), spacing: 10)], alignment: .leading, spacing: 12) {
            ForEach(items) { tile in
                Button { inspection = InspectionContext(initial: tile, tiles: context, groupTitle: groupTitle) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Rectangle().fill(Color.secondary.opacity(0.10)).aspectRatio(1.25, contentMode: .fit)
                            .overlay {
                                if let preview = model.previews[tile] { Image(nsImage: preview.image).resizable().scaledToFill() }
                                else { Image(systemName: model.unavailable.contains(tile) ? "eye.slash" : "photo").foregroundStyle(.secondary) }
                            }.clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.08)) }
                            .overlay(alignment: .bottomTrailing) {
                                if tile.kind == "video" { Image(systemName: "play.fill").font(.caption).foregroundStyle(.white).padding(5).background(.black.opacity(0.65), in: Circle()).padding(5) }
                            }
                        Text(tile.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help(tile.name + " · " + TransferBytes.text(tile.bytes))
                    .accessibilityLabel(tile.name)
                    .task(id: tile) { await model.showThumbnail(tile, station: station, route: route) }
            }
        }
    }
    private var reviewPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(StationL10n.text("本机检查")).stationFont(size: 16, weight: .semibold)
                            Text(StationL10n.format("检查当前已载入的最近 {0} 张照片", String(candidates.count))).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if scanID != nil {
                            ProgressView().controlSize(.small)
                            Text("\(scanned) / \(candidates.count)").monospacedDigit().foregroundStyle(.secondary)
                            Button(StationL10n.text("取消")) { scanID = nil }
                        } else {
                            Button(StationL10n.text(analysis == nil ? "查找重复与相似" : "重新检查")) {
                                scanned = 0; analysis = nil; scanID = UUID()
                            }.buttonStyle(.borderedProminent).disabled(candidates.isEmpty || model.loadingMore)
                        }
                    }
                    Divider()
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(.secondary)
                        if let provider = configuredProvider {
                            Text(StationL10n.format("已配置 AI 视觉分析：{0}", provider.model))
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        } else {
                            Text(StationL10n.text("可配置视觉模型，在照片对照中按需获取 AI 整理建议。"))
                                .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        Button(StationL10n.text(configuredProvider == nil ? "配置 AI 分析…" : "修改 AI 设置…")) { settings = true }
                            .controlSize(.small)
                    }
                }.padding(16).librarySurface()
                if let result = analysis {
                    if result.exact.isEmpty && result.similar.isEmpty && result.blurry.isEmpty {
                        LibraryMessage(symbol: "checkmark.circle", title: "本次没有发现待整理的照片").frame(minHeight: 160).librarySurface()
                    }
                    groups(result.exact, title: "内容重复", exact: true)
                    groups(result.similar, title: "画面相似", exact: false)
                    if !result.blurry.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(StationL10n.text("可能模糊")).stationFont(size: 15, weight: .semibold)
                                Text(StationL10n.format("{0} 项", String(result.blurry.count))).font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                if let first = result.blurry.first {
                                    Button(StationL10n.text("逐张查看")) {
                                        inspection = InspectionContext(initial: first, tiles: result.blurry, groupTitle: "可能模糊")
                                    }.controlSize(.small)
                                }
                            }
                            tiles(result.blurry, context: result.blurry, groupTitle: "可能模糊")
                        }.padding(14).librarySurface()
                    }
                    if result.unchecked > 0 {
                        Text(StationL10n.format("{0} 张未能完成全部检查", String(result.unchecked))).font(.caption).foregroundStyle(.secondary)
                    }
                } else if scanID == nil {
                    Text(StationL10n.text("重复按原文件内容核对，相似和模糊按缩略图筛选。点开照片可对照查看或请求 AI 建议。"))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 6)
        }
    }
    @ViewBuilder private func groups(_ groups: [[PhotoTile]], title: String, exact: Bool) -> some View {
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(StationL10n.text(title)).stationFont(size: 16, weight: .semibold)
                    Text(StationL10n.format("{0} 组", String(groups.count))).font(.callout).foregroundStyle(.secondary)
                }
                ForEach(groups, id: \.first?.id) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            if exact {
                                let reclaimable = group.dropFirst().reduce(Int64(0)) { $0 + $1.bytes }
                                Text(StationL10n.format("{0} 张内容相同 · 约可释放 {1}", String(group.count), TransferBytes.text(reclaimable)))
                                    .font(.callout).foregroundStyle(.secondary)
                            } else {
                                Text(StationL10n.format("{0} 张相似照片", String(group.count)))
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let first = group.first {
                                Button(StationL10n.text("对照查看")) {
                                    inspection = InspectionContext(initial: first, tiles: group, groupTitle: title)
                                }.controlSize(.small)
                            }
                        }
                        tiles(group, context: group, groupTitle: title)
                    }.padding(14).librarySurface()
                }
            }
        }
    }
}

struct PhotoReviewResult {
    var exact: [[PhotoTile]] = []
    var similar: [[PhotoTile]] = []
    var blurry: [PhotoTile] = []
    var versions: [String: String] = [:]
    var unchecked = 0

    @MainActor static func scan(_ images: [PhotoTile], model: PhotoLibraryModel, station: Station, route: WorkstationReadRoute,
                                progress: (Int) -> Void) async throws -> Self {
        var result = Self()
        let sizes = Dictionary(grouping: images, by: \.bytes)
        var byHash: [String: [PhotoTile]] = [:]
        var samples: [String: [UInt8]] = [:]
        for (index, tile) in images.enumerated() {
            try Task.checkCancellation()
            var incomplete = false
            if tile.bytes > 0 && (sizes[tile.bytes]?.count ?? 0) > 1 {
                let stat = try await station.libraryCall(route, "files_stat", ["path": tile.path, "contentHash": true], timeout: 90)
                if let digest = stat["sha256"] as? String, digest.count == 64,
                   let version = stat["targetVersion"] as? String, !version.isEmpty,
                   (stat["size"] as? NSNumber)?.int64Value == tile.bytes,
                   (stat["mtime"] as? NSNumber).map({ $0.int64Value / 1000 }) == tile.modified / 1000 {
                    byHash[digest, default: []].append(tile); result.versions[tile.path] = version
                } else { incomplete = true }
            }
            if let preview = try await model.thumbnail(tile, station: station, route: route), let sample = PhotoPixels.sample(preview.data) {
                samples[tile.path] = sample
                if PhotoSignals.blurry(sample, width: 16, height: 16) { result.blurry.append(tile) }
            } else { incomplete = true }
            if incomplete { result.unchecked += 1 }; progress(index + 1)
        }
        result.exact = byHash.values.filter { $0.count > 1 }.sorted { $0[0].modified > $1[0].modified }
        let extraCopies = Set(result.exact.flatMap { $0.dropFirst().map(\.id) })
        var assigned = extraCopies
        for (index, tile) in images.enumerated() where !assigned.contains(tile.id) {
            guard let left = samples[tile.id] else { continue }
            var group = [tile]
            for other in images.dropFirst(index + 1) where !assigned.contains(other.id) {
                if let right = samples[other.id], PhotoSignals.similar(left, right) {
                    group.append(other); assigned.insert(other.id)
                }
            }
            if group.count > 1 { result.similar.append(group) }
        }
        return result
    }
}

private struct PhotoInspector: View {
    @ObservedObject var station: Station
    @ObservedObject var model: PhotoLibraryModel
    let route: WorkstationReadRoute
    let groupTitle: String?
    let versions: [String: String]
    let didRemove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @StationViewState private var list: [PhotoTile]
    @StationViewState private var tile: PhotoTile
    @StationViewState private var analyze = false
    @StationViewState private var settings = false
    @StationViewState private var confirm = false
    @StationViewState private var busy = false
    @StationViewState private var advice = ""
    @StationViewState private var notice = ""
    @StationViewState private var provider = PhotoProvider.saved

    init(station: Station, model: PhotoLibraryModel, route: WorkstationReadRoute, initial: PhotoTile,
         contextTiles: [PhotoTile], groupTitle: String?, versions: [String: String], didRemove: @escaping () -> Void) {
        self.station = station
        self.model = model
        self.route = route
        self.groupTitle = groupTitle
        self.versions = versions
        self.didRemove = didRemove
        let resolved = contextTiles.contains(initial) ? contextTiles : [initial]
        _list = State(initialValue: resolved)
        _tile = State(initialValue: initial)
    }

    private var currentIndex: Int { list.firstIndex(of: tile) ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if let groupTitle {
                            Text(StationL10n.text(groupTitle))
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(.primary.opacity(0.08), in: Capsule())
                        }
                        Text(tile.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    }
                    Text(tile.date.formatted() + "  ·  " + TransferBytes.text(tile.bytes)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if list.count > 1 {
                    HStack(spacing: 4) {
                        LibraryButton(title: "上一张", symbol: "chevron.left", iconOnly: true) { step(-1) }
                            .keyboardShortcut(.leftArrow, modifiers: [])
                            .disabled(currentIndex <= 0 || busy)
                        Text("\(currentIndex + 1) / \(list.count)")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(minWidth: 42, alignment: .center)
                        LibraryButton(title: "下一张", symbol: "chevron.right", iconOnly: true) { step(1) }
                            .keyboardShortcut(.rightArrow, modifiers: [])
                            .disabled(currentIndex >= list.count - 1 || busy)
                    }
                }
                Button(StationL10n.text("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Group {
                if let preview = model.previews[tile] { Image(nsImage: preview.image).resizable().scaledToFit() }
                else if model.unavailable.contains(tile) { LibraryMessage(symbol: "eye.slash", title: "手机未能生成预览") }
                else { ProgressView() }
            }.frame(maxWidth: .infinity, minHeight: 170, idealHeight: 280, maxHeight: 340)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            if groupTitle != nil && list.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(list) { item in
                            Button { select(item) } label: {
                                VStack(spacing: 3) {
                                    Rectangle().fill(Color.secondary.opacity(0.12)).frame(width: 72, height: 54)
                                        .overlay {
                                            if let preview = model.previews[item] { Image(nsImage: preview.image).resizable().scaledToFill() }
                                            else { Image(systemName: "photo").foregroundStyle(.secondary) }
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 6)
                                                .strokeBorder(item == tile ? Color.accentColor : Color.primary.opacity(0.12),
                                                              lineWidth: item == tile ? 2 : 1)
                                        }
                                    Text(TransferBytes.text(item.bytes)).font(.caption2.monospacedDigit())
                                        .foregroundStyle(item == tile ? .primary : .secondary)
                                }
                            }.buttonStyle(.plain)
                                .help(item.name)
                                .task(id: item) { await model.showThumbnail(item, station: station, route: route) }
                        }
                    }.padding(.vertical, 2)
                }
            }
            Text((tile.path as NSString).deletingLastPathComponent).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2)
            if !advice.isEmpty {
                ScrollView {
                    Text(advice).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .frame(maxHeight: 110)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
            if !notice.isEmpty { Text(notice).foregroundStyle(StationPalette.caution) }
            HStack(spacing: 8) {
                if analyze {
                    ProgressView().controlSize(.small)
                    Button(StationL10n.text("取消分析")) { analyze = false }
                } else if let provider {
                    Button { analyze = true } label: {
                        Label(StationL10n.format("发送缩略图至 {0} 分析", provider.endpoint.host ?? ""), systemImage: "sparkles")
                    }.disabled(model.previews[tile] == nil || busy)
                    LibraryButton(title: "AI 设置", symbol: "slider.horizontal.3", iconOnly: true) { settings = true }
                        .disabled(busy)
                } else {
                    Button { settings = true } label: {
                        Label(StationL10n.text("配置 AI 分析…"), systemImage: "sparkles")
                    }
                }
                Spacer()
                LibraryButton(title: "送到 Mac", symbol: "square.and.arrow.down") { saveOriginal() }
                    .disabled(busy || analyze || !route.available)
                LibraryButton(title: "移入回收站", symbol: "trash") { confirm = true }.disabled(busy || analyze)
            }
        }.padding(18).frame(minWidth: 480, idealWidth: 600, maxWidth: 660)
        .task(id: tile) { await model.showThumbnail(tile, station: station, route: route) }
        .sheet(isPresented: $settings, onDismiss: { provider = PhotoProvider.saved }) { PhotoProviderSettings() }
        .task(id: analyze) {
            guard analyze, let provider, let preview = model.previews[tile] else { return }
            notice = ""; advice = ""
            do {
                let response = try await provider.analyze(image: preview.data, mime: preview.mime)
                try Task.checkCancellation(); advice = response
            } catch { if !Task.isCancelled { notice = error.localizedDescription } }
            if !Task.isCancelled { analyze = false }
        }
        .alert(StationL10n.text("移入回收站？"), isPresented: $confirm) {
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("移入回收站"), role: .destructive) {
                guard !busy else { return }
                busy = true
                let target = tile
                Task {
                    defer { busy = false }
                    do {
                        try await model.remove(target, station: station, route: route, expectedVersion: versions[target.path])
                        didRemove()
                        let oldIndex = list.firstIndex(of: target) ?? 0
                        list.removeAll { $0 == target }
                        if list.isEmpty { dismiss() }
                        else { select(list[min(oldIndex, list.count - 1)]) }
                    }
                    catch { notice = StationL10n.text(error.localizedDescription) }
                }
            }
        } message: { Text(StationL10n.format("“{0}”可以从最近删除中恢复。", tile.name)) }
    }

    private func saveOriginal() {
        guard !busy, route.available else { return }
        busy = true
        notice = ""
        let target = tile
        let endpoint = route.endpoint
        let token = route.token
        Task {
            defer { busy = false }
            do {
                let stat = try await station.libraryStat(route, path: target.path)
                guard stat.size == target.bytes else { throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。") }
                let data = try await PhotoOriginal.pull(path: target.path, size: stat.size, endpoint: endpoint, token: token)
                let folder = PhoneBrowser.receivedFolder
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var dest = folder.appendingPathComponent(target.name)
                if FileManager.default.fileExists(atPath: dest.path) {
                    let ext = dest.pathExtension
                    let base = dest.deletingPathExtension().lastPathComponent
                    dest = folder.appendingPathComponent(base + "-2" + (ext.isEmpty ? "" : "." + ext))
                }
                try data.write(to: dest, options: .withoutOverwriting)
                notice = StationL10n.format("已保存到 {0}", dest.path)
            } catch {
                if !Task.isCancelled { notice = StationL10n.text(error.localizedDescription) }
            }
        }
    }

    private func select(_ next: PhotoTile) {
        guard next != tile else { return }
        analyze = false
        advice = ""
        notice = ""
        tile = next
    }

    private func step(_ delta: Int) {
        let target = currentIndex + delta
        guard list.indices.contains(target) else { return }
        select(list[target])
    }
}

enum PhotoPixels {
    static func sample(_ data: Data, edge: Int = 16) -> [UInt8]? {
        guard let rep = NSBitmapImageRep(data: data), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
        var rgb = [UInt8](repeating: 0, count: edge * edge * 3)
        for y in 0..<edge {
            for x in 0..<edge {
                let sx = min(rep.pixelsWide - 1, x * rep.pixelsWide / edge)
                let sy = min(rep.pixelsHigh - 1, y * rep.pixelsHigh / edge)
                let color = (rep.colorAt(x: sx, y: sy) ?? .black).usingColorSpace(.sRGB) ?? .black
                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                let index = (y * edge + x) * 3
                rgb[index] = UInt8(max(0, min(255, Int(red * 255))))
                rgb[index + 1] = UInt8(max(0, min(255, Int(green * 255))))
                rgb[index + 2] = UInt8(max(0, min(255, Int(blue * 255))))
            }
        }
        return rgb
    }
}

enum PhotoText {
    /// Run Vision OCR strictly one at a time on a dedicated GCD queue outside Swift's cooperative thread pool.
    private static let queue = DispatchQueue(label: "com.qx0657.phonestation.photo-ocr", qos: .utility)

    static func read(_ data: Data) async -> String {
        guard !Task.isCancelled else { return "" }
        return await withCheckedContinuation { continuation in
            queue.async {
                let result = recognize(data)
                continuation.resume(returning: result)
            }
        }
    }

    static func recognize(_ data: Data) -> String {
        guard let rep = NSBitmapImageRep(data: data), let image = rep.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        return String(text.prefix(80))
    }
}
