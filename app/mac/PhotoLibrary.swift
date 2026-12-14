import AppKit
import SwiftUI
import Vision

struct PhotoTile: Identifiable, Hashable {
    let path: String
    let name: String
    let kind: String
    let modified: Int64
    let bytes: Int64
    let album: String
    let albumName: String
    let duration: Int64
    var id: String { path }
    var date: Date { Date(timeIntervalSince1970: Double(modified) / 1000) }
    init?(_ row: [String: Any]) {
        guard let path = row["path"] as? String, FileShare.browseAllowed(path), let name = row["name"] as? String,
              let time = row["modified"] as? NSNumber else { return nil }
        self.path = path; self.name = name; kind = row["kind"] as? String ?? "photo"
        modified = time.int64Value; bytes = (row["bytes"] as? NSNumber)?.int64Value ?? 0
        album = row["album"] as? String ?? ""
        albumName = row["albumName"] as? String ?? ""
        duration = (row["duration"] as? NSNumber)?.int64Value ?? 0
    }
}

struct PhotoGroup: Identifiable, Equatable {
    var id: String
    var title: String
    var count: Int
    var items: [PhotoTile]
    var hasMore: Bool
    var loaded: Bool
}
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

enum AIThumbnailFit {
    static func chatImage(_ data: Data, mime: String) -> (data: Data, mime: String)? {
        guard ["image/jpeg", "image/png"].contains(mime), !data.isEmpty else { return nil }
        if mime == "image/jpeg", data.count <= 512 * 1024 { return (data, mime) }
        guard let image = NSImage(data: data) else { return nil }
        var scale: CGFloat = 1
        var quality = 0.72
        for _ in 0..<5 {
            let size = NSSize(width: max(32, image.size.width * scale), height: max(32, image.size.height * scale))
            guard let jpeg = jpegData(image, size: size, quality: quality) else { return nil }
            if jpeg.count <= 512 * 1024 { return (jpeg, "image/jpeg") }
            scale *= 0.7
            quality = max(0.4, quality - 0.1)
        }
        return nil
    }

    private static func jpegData(_ image: NSImage, size: NSSize, quality: CGFloat) -> Data? {
        let canvas = NSImage(size: size)
        canvas.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: size), from: NSRect(origin: .zero, size: image.size), operation: .copy, fraction: 1)
        canvas.unlockFocus()
        guard let tiff = canvas.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}

@MainActor
final class PhotoLibraryModel: ObservableObject {
    @Published var items: [PhotoTile] = []
    @Published var groups: [PhotoGroup] = []
    @Published var previews: [PhotoTile: PhotoPreview] = [:]
    @Published var unavailable: Set<PhotoTile> = []
    @Published var text: [PhotoTile: String] = [:]
    @Published var partial = false
    @Published var loading = true
    @Published var loadingMore = false
    @Published var refreshing = false
    @Published var failure = ""
    @Published var notice = ""
    @Published var hasLaterGroups = false
    /// True only when this read failed before anything was shown, so the page can show the error.
    @Published var replacesPage = false
    @Published private(set) var userScrolled = false
    private let thumbnailDirectory: URL
    init(thumbnailDirectory: URL) { self.thumbnailDirectory = thumbnailDirectory }

    private var epoch = UUID()
    private var activeThumbnails = 0
    private var thumbnailWaiters: [(id: UUID, continuation: CheckedContinuation<Void, Never>)] = []
    private var pendingPlans: [PhotoGroupPlan] = []
    private var cursors: [String: [AlbumCursor]] = [:]
    private var settled = false
    private var stale = false
    private var readID = 0
    private var pageID = 0
    private var busy = false
    private static let pageSize = 36
    private static let firstGroupCount = 3
    private static let readTimeout: TimeInterval = 60

    private struct AlbumCursor {
        var ref: PhotoAlbumRef
        var offset: Int
        var hasMore: Bool
    }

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

    /// Show the groups already kept for this phone. Read only when they are missing or a file change marked them stale.
    func ensure(station: Station, route: WorkstationReadRoute) {
        if busy { return }
        if settled && !stale { return }
        start(station: station, route: route, fresh: stale)
    }

    /// The user asked to refresh. Shown groups stay until the new read finishes.
    func reload(station: Station, route: WorkstationReadRoute) {
        start(station: station, route: route, fresh: true)
    }

    /// The phone's files changed elsewhere. The grid stays until the next visit reads behind it.
    func expire() { stale = true }

    /// The page was opened again at the top, so a later page waits for a new scroll.
    func armScroll() { userScrolled = false }

    func noteScrolled() {
        if !userScrolled { userScrolled = true }
    }

    /// Drop the in-flight read when this model is replaced by another phone's library.
    func cancel() {
        readID += 1
        pageID += 1
        epoch = UUID()
        busy = false
        loading = false
        refreshing = false
        loadingMore = false
    }

    func loadNextGroup(station: Station, route: WorkstationReadRoute) async {
        guard !busy, !loadingMore, let plan = pendingPlans.first else { return }
        loadingMore = true
        let page = pageID
        let generation = readID
        defer { if pageID == page, readID == generation { loadingMore = false } }
        do {
            let loaded = try await oneGroup(plan, existing: [], cursors: cursors(for: plan), station: station, route: route, generation: generation)
            guard pageID == page, readID == generation else { return }
            pendingPlans.removeFirst()
            hasLaterGroups = !pendingPlans.isEmpty
            if !loaded.group.items.isEmpty || loaded.group.hasMore {
                groups.append(loaded.group)
                cursors[plan.id] = loaded.cursors
                if loaded.partial { partial = true }
                publishItems(keepingPreviews: true)
            }
            failure = ""
            replacesPage = false
        } catch {
            guard pageID == page, readID == generation else { return }
            keepShown(error)
        }
    }

    func loadPage(_ groupID: String, station: Station, route: WorkstationReadRoute) async {
        guard userScrolled, !busy, !loadingMore, let current = cursors[groupID], current.contains(where: \.hasMore),
              let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        loadingMore = true
        let page = pageID
        let generation = readID
        let existing = groups[index].items
        let plan = PhotoGroupPlan(id: groups[index].id, title: groups[index].title, count: groups[index].count, albums: current.map(\.ref))
        defer { if pageID == page, readID == generation { loadingMore = false } }
        do {
            let loaded = try await oneGroup(plan, existing: existing, cursors: current, station: station, route: route, generation: generation)
            guard pageID == page, readID == generation, let idx = groups.firstIndex(where: { $0.id == groupID }) else { return }
            groups[idx].items = loaded.group.items
            groups[idx].hasMore = loaded.group.hasMore
            groups[idx].loaded = true
            cursors[groupID] = loaded.cursors
            if loaded.partial { partial = true }
            publishItems(keepingPreviews: true)
            failure = ""
            replacesPage = false
        } catch {
            guard pageID == page, readID == generation else { return }
            keepShown(error)
        }
    }

    private func start(station: Station, route: WorkstationReadRoute, fresh: Bool) {
        readID += 1
        pageID += 1
        let id = readID
        busy = true
        loadingMore = false
        userScrolled = false
        failure = ""
        replacesPage = false
        if items.isEmpty {
            loading = true
            refreshing = false
        } else {
            refreshing = true
            loading = false
        }
        Task { @MainActor [weak self] in
            await self?.finishRead(id: id, station: station, route: route, fresh: fresh)
        }
    }

    private func finishRead(id: Int, station: Station, route: WorkstationReadRoute, fresh: Bool) async {
        defer {
            if readID == id {
                loading = false
                refreshing = false
                loadingMore = false
                busy = false
            }
        }
        do {
            var albumArgs: [String: Any] = [:]
            if fresh { albumArgs["fresh"] = true }
            let albumPage = try await station.libraryCall(route, "media_albums", albumArgs, timeout: Self.readTimeout)
            try Task.checkCancellation()
            guard readID == id else { return }
            guard let raw = albumPage["albums"] as? [[String: Any]] else {
                throw ClipboardRPC.Failure(message: "手机没有返回相册内容，请检查手机版本。")
            }
            let albums = raw.compactMap { row -> PhotoAlbumRef? in
                guard let albumID = row["id"] as? String, let name = row["name"] as? String else { return nil }
                return PhotoAlbumRef(id: albumID, name: name, count: (row["count"] as? NSNumber)?.intValue ?? 0)
            }
            let plans = PhotoGroups.plan(albums)
            let albumTruncated = albumPage["truncated"] as? Bool == true
            let opened = OpenFlag()
            for (index, plan) in plans.prefix(Self.firstGroupCount).enumerated() {
                do {
                    let loaded = try await oneGroup(plan, existing: [], cursors: cursors(for: plan), station: station, route: route, generation: id) { snapshot in
                        guard self.readID == id else { return }
                        if !opened.value {
                            self.groups = []
                            self.cursors = [:]
                            self.partial = albumTruncated
                            opened.value = true
                            if self.items.isEmpty {
                                self.loading = false
                                self.loadingMore = true
                            }
                        }
                        self.show(plan, snapshot)
                    }
                    guard readID == id else { return }
                    if loaded.partial { partial = true }
                    if !loaded.group.items.isEmpty || loaded.group.hasMore {
                        if !opened.value {
                            groups = []
                            cursors = [:]
                            partial = albumTruncated
                            opened.value = true
                        }
                        show(plan, loaded)
                    }
                } catch {
                    guard readID == id else { return }
                    if error is CancellationError || Task.isCancelled { return }
                    if opened.value && !items.isEmpty {
                        keepShown(error)
                        pendingPlans = Array(plans.dropFirst(index + 1))
                        hasLaterGroups = !pendingPlans.isEmpty
                        settled = true
                        stale = false
                        return
                    }
                    throw error
                }
            }
            guard readID == id else { return }
            if !opened.value {
                groups = []
                cursors = [:]
                partial = albumTruncated
            }
            pendingPlans = Array(plans.dropFirst(Self.firstGroupCount))
            hasLaterGroups = !pendingPlans.isEmpty
            settled = true
            stale = false
            failure = ""
            replacesPage = false
            publishItems(keepingPreviews: true)
        } catch {
            guard readID == id else { return }
            if error is CancellationError || Task.isCancelled { return }
            let kept = PhotoScreen.failure(items, error: error)
            items = kept.items
            failure = kept.outcome.message
            replacesPage = kept.outcome.replacesPage
        }
    }

    private func cursors(for plan: PhotoGroupPlan) -> [AlbumCursor] {
        plan.albums.map { AlbumCursor(ref: $0, offset: 0, hasMore: true) }
    }

    private struct GroupLoad {
        var group: PhotoGroup
        var cursors: [AlbumCursor]
        var partial: Bool
    }

    private final class OpenFlag {
        var value = false
    }

    /// One page from each album that still has more, merged newest first. The first page can publish before the next album.
    private func oneGroup(_ plan: PhotoGroupPlan, existing: [PhotoTile], cursors: [AlbumCursor], station: Station, route: WorkstationReadRoute, generation: Int, afterAlbum: ((GroupLoad) -> Void)? = nil) async throws -> GroupLoad {
        var tiles = existing
        var known = Set(tiles.map(\.id))
        var next = cursors
        var partial = false
        for index in next.indices where next[index].hasMore {
            let ref = next[index].ref
            let page = try await station.libraryCall(route, "media_items", [
                "album": ref.id, "offset": next[index].offset, "limit": Self.pageSize, "includeAlbums": false
            ], timeout: Self.readTimeout)
            try Task.checkCancellation()
            guard readID == generation else { throw CancellationError() }
            guard let echoed = page["album"] as? String, echoed == ref.id, let rows = page["items"] as? [[String: Any]] else {
                throw ClipboardRPC.Failure(message: "手机没有返回相册内容，请检查手机版本。")
            }
            for row in rows {
                var copy = row
                if copy["album"] == nil { copy["album"] = ref.id }
                if (copy["albumName"] as? String)?.isEmpty != false { copy["albumName"] = ref.name }
                guard let tile = PhotoTile(copy), known.insert(tile.id).inserted else { continue }
                tiles.append(tile)
            }
            next[index].offset += rows.count
            next[index].hasMore = page["hasMore"] as? Bool == true && !rows.isEmpty
            if page["truncated"] as? Bool == true { partial = true }
            PhotoThumbCache.absorb(rows, directory: thumbnailDirectory)
            let snapshot = assembled(plan, tiles: tiles, cursors: next, partial: partial)
            if !snapshot.group.items.isEmpty || snapshot.group.hasMore {
                afterAlbum?(snapshot)
            }
        }
        return assembled(plan, tiles: tiles, cursors: next, partial: partial)
    }

    private func assembled(_ plan: PhotoGroupPlan, tiles: [PhotoTile], cursors: [AlbumCursor], partial: Bool) -> GroupLoad {
        let sorted = tiles.sorted { PhotoGroups.newer($0.modified, $0.path, than: $1.modified, $1.path) }
        let group = PhotoGroup(id: plan.id, title: plan.title, count: plan.count, items: sorted, hasMore: cursors.contains(where: \.hasMore), loaded: true)
        return GroupLoad(group: group, cursors: cursors, partial: partial)
    }

    private func show(_ plan: PhotoGroupPlan, _ loaded: GroupLoad) {
        if loaded.partial { partial = true }
        if let index = groups.firstIndex(where: { $0.id == plan.id }) {
            groups[index] = loaded.group
        } else {
            groups.append(loaded.group)
        }
        cursors[plan.id] = loaded.cursors
        publishItems(keepingPreviews: true)
    }

    private func publishItems(keepingPreviews: Bool) {
        let next = merged(groups)
        if keepingPreviews {
            let kept = Set(next.map(\.id))
            previews = previews.filter { kept.contains($0.key.id) }
            text = text.filter { kept.contains($0.key.id) }
            unavailable = unavailable.filter { kept.contains($0.id) }
        }
        items = next
        applyCachedPreviews(next)
    }

    private func merged(_ groups: [PhotoGroup]) -> [PhotoTile] {
        var result: [PhotoTile] = []
        var known = Set<String>()
        for group in groups {
            for tile in group.items where known.insert(tile.id).inserted { result.append(tile) }
        }
        result.sort { PhotoGroups.newer($0.modified, $0.path, than: $1.modified, $1.path) }
        return result
    }

    private func keepShown(_ error: Error) {
        if error is CancellationError || Task.isCancelled { return }
        let kept = PhotoScreen.failure(items, error: error)
        items = kept.items
        failure = kept.outcome.message
        replacesPage = false
    }

    private func applyCachedPreviews(_ tiles: [PhotoTile]) {
        for tile in tiles where previews[tile] == nil {
            guard let cached = PhotoThumbCache.load(key: PhotoThumbCache.Key(path: tile.path, modified: tile.modified, bytes: tile.bytes), directory: thumbnailDirectory),
                  let image = NSImage(data: cached.data) else { continue }
            previews[tile] = PhotoPreview(data: cached.data, mime: cached.mime, image: image)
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
        let fetch = PhotoThumbnailFetch(directory: thumbnailDirectory) { name, args in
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

    /// The grid paints a cached thumbnail and reads its text. It does not ask the phone to decode the original.
    func presentCached(_ tile: PhotoTile) async {
        let request = epoch
        if previews[tile] == nil,
           let cached = PhotoThumbCache.load(key: PhotoThumbCache.Key(path: tile.path, modified: tile.modified, bytes: tile.bytes), directory: thumbnailDirectory),
           let image = NSImage(data: cached.data) {
            previews[tile] = PhotoPreview(data: cached.data, mime: cached.mime, image: image)
        }
        guard let preview = previews[tile], text[tile] == nil, tile.kind != "video" else { return }
        let label = await PhotoText.read(preview.data)
        guard request == epoch, !Task.isCancelled, items.contains(where: { $0.id == tile.id }) else { return }
        text[tile] = label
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
        var next: [PhotoGroup] = []
        for var group in groups {
            let before = group.items.count
            group.items.removeAll { $0.id == tile.id }
            if group.items.count != before { group.count = max(0, group.count - 1) }
            if group.items.isEmpty && group.loaded && !group.hasMore { continue }
            next.append(group)
        }
        groups = next
        previews[tile] = nil
        text[tile] = nil
        unavailable.remove(tile)
        publishItems(keepingPreviews: true)
        notice = StationL10n.format("“{0}”已移入回收站。", tile.name)
        station.library.phoneFilesChanged(route.cacheKey)
    }
}

struct PhotosPage: View {
    @ObservedObject var station: Station
    @ObservedObject private var model: PhotoLibraryModel
    private let route: WorkstationReadRoute
    @StationViewState private var review: Bool
    @StationViewState private var query = ""
    @StationViewState private var removal: Removal?
    @StationViewState private var visualID: UUID?
    private struct Removal: Identifiable {
        let id = UUID()
        let tiles: [PhotoTile]
        let versions: [String: String]
    }
    @StationViewState private var inspection: InspectionContext?
    @StationViewState private var analysis: PhotoReviewResult?
    @StationViewState private var scanID: UUID?
    @StationViewState private var scanned = 0
    struct InspectionContext: Identifiable {
        let id = UUID()
        let initial: PhotoTile
        let tiles: [PhotoTile]
        let groupTitle: String?
        var localizeTitle = true
    }
    init(station: Station) {
        self.station = station
        route = station.workstationReadRoute
        let library = station.library
        _model = ObservedObject(wrappedValue: library.photos(for: route.cacheKey))
        _review = State(initialValue: station.pendingPhotoReview || (library.photoReview && station.aiProvider.active != nil))
    }
    private var visibleGroups: [PhotoGroup] {
        model.groups.compactMap { group in
            let items = group.items.filter { tile in
                query.isEmpty || tile.name.localizedCaseInsensitiveContains(query) || model.text[tile]?.localizedCaseInsensitiveContains(query) == true
            }
            if items.isEmpty { return nil }
            var copy = group
            copy.items = items
            if !query.isEmpty { copy.count = items.count }
            return copy
        }
    }
    private var candidates: [PhotoTile] { Array(model.items.lazy.filter { $0.kind != "video" }.prefix(120)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Picker(StationL10n.text("照片视图"), selection: Binding(get: { review }, set: { next in
                    if next && station.configuredAI() == nil { return }
                    review = next
                })) {
                    Text(StationL10n.text("图库")).tag(false)
                    Text(StationL10n.text("可清理")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 6)
                if !review {
                    LibrarySearch(prompt: "搜索名称或文字", text: $query)
                        .frame(maxWidth: 220)
                        .disabled(!route.available)
                }
                if route.available && !(model.loading && model.items.isEmpty) {
                    if model.refreshing || model.loadingMore {
                        ProgressView().controlSize(.small).accessibilityLabel(StationL10n.text("正在更新"))
                    }
                    Text(StationL10n.format("已载入 {0} 项", String(model.items.count))).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                LibraryButton(title: "刷新", symbol: "arrow.clockwise", iconOnly: true) {
                    model.reload(station: station, route: route)
                }.disabled(!route.available || reviewBusy)
            }
            if !route.available {
                LibraryConnection(station: station, detail: "连接后按来源显示手机上的照片和视频。").librarySurface()
            } else if model.loading && model.items.isEmpty {
                LibraryMessage(symbol: "photo", title: "正在读取照片和视频", loading: true).librarySurface()
            } else if model.items.isEmpty && (model.replacesPage || !model.failure.isEmpty) {
                LibraryReadError(station: station, message: model.failure) {
                    model.reload(station: station, route: route)
                }.librarySurface()
            } else if review {
                reviewPane
            } else if visibleGroups.isEmpty {
                LibraryMessage(symbol: "photo.on.rectangle", title: PhotoRead.emptyTitle(searching: !query.isEmpty),
                               actionTitle: query.isEmpty ? nil : "清除搜索") { query = "" }.librarySurface()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(visibleGroups) { group in
                            VStack(alignment: .leading, spacing: 9) {
                                groupHeader(group)
                                tiles(group.items, context: group.items, groupTitle: title(of: group))
                                if group.hasMore {
                                    Color.clear.frame(height: 24)
                                        .onAppear { loadMore(group.id) }
                                        .task(id: model.userScrolled) {
                                            guard model.userScrolled else { return }
                                            await model.loadPage(group.id, station: station, route: route)
                                        }
                                }
                            }
                        }
                        if query.isEmpty && model.hasLaterGroups {
                            Color.clear.frame(height: 1)
                                .onAppear { Task { await model.loadNextGroup(station: station, route: route) } }
                        }
                    }
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: PhotoScrollOffset.self, value: proxy.frame(in: .named("photo-groups")).minY)
                        }
                    }
                    .padding(.bottom, 6)
                }
                .coordinateSpace(name: "photo-groups")
                .onPreferenceChange(PhotoScrollOffset.self) { minY in
                    if minY < -24 { model.noteScrolled() }
                }
            }
            if model.partial { Text(StationL10n.text("手机仅返回了部分图库。")).font(.caption).foregroundStyle(.secondary) }
            if !model.failure.isEmpty && !model.items.isEmpty { Text(StationL10n.text(model.failure)).foregroundStyle(StationPalette.caution) }
            if !model.notice.isEmpty { Text(model.notice).foregroundStyle(.secondary) }
        }
        .libraryPageInsets()
        .onAppear {
            model.armScroll()
            if station.pendingPhotoReview {
                station.pendingPhotoReview = false
                review = true
            }
            station.library.photoReview = review
        }
        .onChange(of: review) { _, next in
            station.library.photoReview = next
            if !next { resetReview() }
        }
        .onChange(of: model.items) { _, _ in
            if removal == nil { resetReview() }
        }
        .task(id: route.available) {
            guard route.available else { return }
            model.ensure(station: station, route: route)
        }
        .sheet(item: $inspection) { context in
            PhotoInspector(station: station, model: model, route: route, initial: context.initial,
                           contextTiles: context.tiles, groupTitle: context.groupTitle,
                           localizeGroupTitle: context.localizeTitle, versions: analysis?.versions ?? [:]) {
                resetReview()
            }
        }
        .task(id: scanID) {
            guard let id = scanID else { return }
            do {
                let result = try await PhotoReviewResult.scan(candidates) { tile in
                    try await station.libraryCall(route, "files_stat", ["path": tile.path, "contentHash": true], timeout: 90)
                } pixels: { tile in
                    try await model.thumbnail(tile, station: station, route: route).flatMap { PhotoPixels.sample($0.data) }
                } progress: { scanned = $0 }
                if scanID == id && !Task.isCancelled { analysis = result }
            } catch { if scanID == id && !Task.isCancelled { model.notice = StationL10n.text(error.localizedDescription) } }
            if scanID == id { scanID = nil }
        }
        .task(id: visualID) {
            guard let id = visualID, let analysis, let provider = station.configuredAI() else { return }
            defer { if id == visualID { visualID = nil } }
            do {
                let client = try station.aiProvider.client(for: provider)
                let result = try await analysis.reviewSample(client: client) { tile, id in
                    guard model.items.contains(tile) else { throw CancellationError() }
                    return try await model.thumbnail(tile, station: station, route: route).flatMap {
                        AIThumbnailFit.chatImage($0.data, mime: $0.mime).map { AIThumbnail(id: id, data: $0.data, mime: $0.mime) }
                    }
                } progress: { scanned = $0 }
                try Task.checkCancellation()
                if id == visualID {
                    self.analysis = result
                    model.notice = StationL10n.format("缩略图识别已完成，新增 {0} 条建议。", String(result.groups.count - analysis.groups.count))
                }
            } catch { if !Task.isCancelled { model.notice = error.localizedDescription } }
        }
        .task(id: removal?.id) {
            guard let removal else { return }
            var moved = 0
            do {
                for tile in removal.tiles {
                    try Task.checkCancellation()
                    guard model.items.contains(tile) else { throw AIError("文件已变化，请刷新后再试。") }
                    try await model.remove(tile, station: station, route: route, expectedVersion: removal.versions[tile.path])
                    moved += 1
                }
                model.notice = StationL10n.format("已将 {0} 张照片移入回收站。", String(moved))
            } catch {
                model.expire()
                model.notice = StationL10n.format("已确认 {0} 张入回收站。请刷新后核对其余照片。{1}", String(moved), error.localizedDescription)
            }
            resetReview()
            self.removal = nil
        }
        .disabled(removal != nil)
    }
    private func groupHeader(_ group: PhotoGroup) -> some View {
        HStack(spacing: 7) {
            Text(title(of: group))
                .font(.system(size: 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(String(group.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Rectangle().fill(.primary.opacity(0.08)).frame(height: 1).padding(.leading, 3)
        }
        .padding(.horizontal, 7).padding(.top, 8).padding(.bottom, 3)
    }

    private func title(of group: PhotoGroup) -> String {
        switch group.id {
        case "camera", "screenshots", "wechat", "storage":
            return StationL10n.text(group.title)
        default:
            return group.title
        }
    }

    private func loadMore(_ groupID: String) {
        guard model.userScrolled else { return }
        Task { await model.loadPage(groupID, station: station, route: route) }
    }

    private func accessibilityName(_ tile: PhotoTile) -> String {
        guard tile.kind == "video" else { return tile.name }
        var parts = [tile.name, StationL10n.text("视频")]
        if let duration = PhotoDuration.label(ms: tile.duration) { parts.append(duration) }
        return parts.joined(separator: " ")
    }

    private func tiles(_ items: [PhotoTile], context: [PhotoTile], groupTitle: String?) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 125, maximum: 210), spacing: 10)], alignment: .leading, spacing: 12) {
            ForEach(items) { tile in
                Button { inspection = InspectionContext(initial: tile, tiles: context, groupTitle: groupTitle, localizeTitle: false) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Rectangle().fill(Color.secondary.opacity(0.10)).aspectRatio(1.25, contentMode: .fit)
                            .overlay {
                                if let preview = model.previews[tile] { Image(nsImage: preview.image).resizable().scaledToFill() }
                                else { Image(systemName: "photo").foregroundStyle(.secondary) }
                            }.clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.08)) }
                            .overlay(alignment: .bottomTrailing) {
                                if tile.kind == "video" {
                                    HStack(spacing: 3) {
                                        Image(systemName: "play.fill")
                                        if let duration = PhotoDuration.label(ms: tile.duration) {
                                            Text(duration).monospacedDigit()
                                        }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(.black.opacity(0.65), in: Capsule())
                                    .padding(5)
                                    .accessibilityHidden(true)
                                }
                            }
                        Text(tile.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help(tile.name + " · " + TransferBytes.text(tile.bytes))
                    .accessibilityLabel(accessibilityName(tile))
                    .task(id: tile.id) { await model.presentCached(tile) }
            }
        }
    }
    private var reviewBusy: Bool { scanID != nil || visualID != nil || removal != nil }

    private func resetReview() {
        scanID = nil
        visualID = nil
        analysis = nil
    }

    private var reviewPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(StationL10n.text("本机检查")).stationFont(size: 16, weight: .semibold)
                    Text(StationL10n.format("检查当前已载入的最近 {0} 张照片", String(candidates.count)))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if scanID != nil || visualID != nil {
                    let total = visualID == nil ? candidates.count : (analysis?.sample.count ?? 0)
                    ProgressView().controlSize(.small)
                    Text("\(scanned) / \(total)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Button(StationL10n.text("取消")) { visualID = nil; scanID = nil }
                } else {
                    Button(StationL10n.text(analysis == nil ? "开始检查" : "重新检查")) {
                        resetReview(); model.notice = ""; scanned = 0; scanID = UUID()
                    }.disabled(candidates.isEmpty || model.loadingMore || model.refreshing)
                }
            }
            if let provider = station.aiProvider.active {
                Text(StationL10n.format("按需识别时，抽样缩略图会发到 {0}，每次最多 {1} 张，每批最多 {2} 张。",
                                         provider.recipient, String(VisualReview.sampleLimit), String(AIChatClient.imageBatchLimit)))
                    .font(.callout).foregroundStyle(StationPalette.secondaryInk).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(StationL10n.text("本机检查不会上传照片。要识别画面，先配置模型服务。"))
                        .font(.callout).foregroundStyle(StationPalette.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    Button(StationL10n.text("打开 AI 接入")) { station.showAI(.model) }.buttonStyle(.bordered)
                }
            }
            if let result = analysis {
                if !result.sample.isEmpty, station.aiProvider.active != nil {
                    Button {
                        guard station.configuredAI() != nil else { return }
                        model.notice = ""; scanned = 0; visualID = UUID()
                    } label: {
                        Label(StationL10n.format("识别 {0} 张抽样缩略图", String(result.sample.count)), systemImage: "sparkles")
                    }.disabled(reviewBusy)
                }
                if !result.unchecked.isEmpty {
                    Text(StationL10n.format("{0} 张未能完成全部检查", String(result.unchecked.count)))
                        .font(.caption).foregroundStyle(StationPalette.caution)
                }
                if result.groups.isEmpty {
                    LibraryMessage(symbol: "checkmark.circle", title: "本次没有发现待整理的照片").librarySurface()
                } else {
                    PhotoCleanupChoices(groups: result.groups) { group, tile in
                        inspection = InspectionContext(initial: tile, tiles: group.tiles, groupTitle: group.kind.title)
                    } move: { checked in
                        guard !reviewBusy else { return }
                        let targets = result.selected(checked, current: model.items)
                        if !targets.isEmpty { removal = Removal(tiles: targets, versions: result.versions) }
                    }.disabled(reviewBusy)
                }
            } else if scanID == nil {
                Text(StationL10n.text("用文件名、路径、文件指纹和本机缩略图查找截图、模糊及相似照片。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16).librarySurface()
    }
}

private struct PhotoInspector: View {
    @ObservedObject var station: Station
    @ObservedObject var model: PhotoLibraryModel
    let route: WorkstationReadRoute
    let groupTitle: String?
    let localizeGroupTitle: Bool
    let versions: [String: String]
    let didRemove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @StationViewState private var list: [PhotoTile]
    @StationViewState private var tile: PhotoTile
    @StationViewState private var analyze = false
    @StationViewState private var confirm = false
    @StationViewState private var busy = false
    @StationViewState private var advice = ""
    @StationViewState private var notice = ""
    private var provider: AIProvider? { station.aiProvider.active }

    init(station: Station, model: PhotoLibraryModel, route: WorkstationReadRoute, initial: PhotoTile,
         contextTiles: [PhotoTile], groupTitle: String?, localizeGroupTitle: Bool = true, versions: [String: String], didRemove: @escaping () -> Void) {
        self.station = station
        self.model = model
        self.route = route
        self.groupTitle = groupTitle
        self.localizeGroupTitle = localizeGroupTitle
        self.versions = versions
        self.didRemove = didRemove
        let resolved = contextTiles.contains(initial) ? contextTiles : [initial]
        _list = State(initialValue: resolved)
        _tile = State(initialValue: initial)
    }

    private var currentIndex: Int { list.firstIndex(of: tile) ?? 0 }

    private var inspectorSubtitle: String {
        var parts = [tile.date.formatted(), TransferBytes.text(tile.bytes)]
        if tile.kind == "video" {
            parts.append(StationL10n.text("视频"))
            if let duration = PhotoDuration.label(ms: tile.duration) { parts.append(duration) }
        }
        return parts.joined(separator: "  ·  ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if let groupTitle {
                            Text(localizeGroupTitle ? StationL10n.text(groupTitle) : groupTitle)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(.primary.opacity(0.08), in: Capsule())
                        }
                        Text(tile.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    }
                    Text(inspectorSubtitle).font(.callout).foregroundStyle(.secondary)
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
                    LibraryButton(title: "AI 设置", symbol: "slider.horizontal.3", iconOnly: true) { openSettings() }
                        .disabled(busy)
                } else {
                    Button { openSettings() } label: {
                        Label(StationL10n.text("配置 AI 分析…"), systemImage: "sparkles")
                    }
                }
                Spacer()
                LibraryButton(title: "送到 Mac", symbol: "square.and.arrow.down") { saveOriginal() }
                    .disabled(busy || analyze || !route.available)
                if groupTitle == nil {
                    LibraryButton(title: "移入回收站", symbol: "trash") { confirm = true }.disabled(busy || analyze)
                }
            }
        }.padding(18).frame(minWidth: 480, idealWidth: 600, maxWidth: 660)
        .task(id: tile) { await model.showThumbnail(tile, station: station, route: route) }
        .task(id: analyze) {
            guard analyze, let provider, let preview = model.previews[tile] else { return }
            notice = ""; advice = ""
            do {
                let client = try station.aiProvider.client(for: provider)
                guard let image = AIThumbnailFit.chatImage(preview.data, mime: preview.mime) else { throw AIError("没有可分析的缩略图") }
                let response = try await client.analyze(AIThumbnail(id: "p1", data: image.data, mime: image.mime))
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

    private func openSettings() {
        dismiss()
        station.showAI(.model)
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

private struct PhotoScrollOffset: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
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
