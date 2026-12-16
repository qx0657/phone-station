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

enum PhotoFailureAction: Equatable {
    case retryPage
    case reread
    case permissions
    var title: String {
        switch self {
        case .retryPage: return "重试本页"
        case .reread: return "重新读取"
        case .permissions: return "查看连接与权限"
        }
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
    @Published var failureAction: PhotoFailureAction?
    @Published private(set) var userScrolled = false
    private let thumbnailDirectory: URL
    init(thumbnailDirectory: URL, preference: GalleryPreference = .preferV2, transport: (any GalleryTransport)? = nil, newID: @escaping () -> UUID = { UUID() }) {
        self.thumbnailDirectory = thumbnailDirectory
        self.preference = preference
        self.injected = transport
        self.newID = newID
    }

    private var epoch = UUID()
    private var activeThumbnails = 0
    private var thumbnailWaiters: [(id: UUID, continuation: CheckedContinuation<Void, Never>)] = []
    private let preference: GalleryPreference
    private let injected: (any GalleryTransport)?
    private let newID: () -> UUID
    private var read = GalleryReadState.initial
    private var reader: (any GalleryTransport)?
    private var readerRoute: WorkstationReadRoute?
    private var boundRoute: WorkstationReadRoute?
    private var routeID = UUID()
    private var loopID = UUID()
    private var driving = false
    private var knownPaths = Set<String>()
    private var albumNames: [String: String] = [:]
    private var tilesByGroup: [String: [PhotoTile]] = [:]
    private var generationTiles: [PhotoTile] = []
    private(set) var access: UUID?
    private static let readTimeout: TimeInterval = 60

    func openAccess() -> UUID {
        let token = newID()
        access = token
        return token
    }

    /// Only the access that started this visit can cancel it. A redraw does not get a new token.
    func closeAccess(_ token: UUID) {
        guard access == token else { return }
        access = nil
        loopID = UUID()
        _ = read.apply(.cancel, newID: newID)
        driving = false
        loading = false
        refreshing = false
        loadingMore = false
        userScrolled = false
        read.scrolled = false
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

    /// Show the groups already kept for this phone. Read only when they are missing, stale, or the route changed.
    func ensure(station: Station, route: WorkstationReadRoute) async {
        guard route.available else { return }
        remember(station, route)
        if boundRoute != route {
            boundRoute = route
            routeID = newID()
            await begin(fresh: false)
            return
        }
        if driving || read.active != nil { return }
        if read.phase == .stale || read.interrupted != nil || (read.failure.map(Self.canRetry) == true) {
            await perform(read.apply(.resume, newID: newID))
            return
        }
        if read.phase == .idle {
            await begin(fresh: false)
        }
    }

    /// The user asked to refresh. Shown groups stay until the new read replaces them or reports an empty library.
    func reload(station: Station, route: WorkstationReadRoute) async {
        guard route.available else { return }
        remember(station, route)
        if boundRoute != route {
            boundRoute = route
            routeID = newID()
        }
        failure = ""
        failureAction = nil
        await begin(fresh: true)
    }

    /// The phone's files changed elsewhere. The grid stays until the next visit reads behind it.
    func expire() {
        loopID = UUID()
        _ = read.apply(.expire, newID: newID)
        driving = false
        updateChrome()
    }

    /// The page was opened again at the top, so a later page waits for a new scroll.
    func armScroll() {
        userScrolled = false
        read.scrolled = false
    }

    func noteScrolled(station: Station, route: WorkstationReadRoute) {
        remember(station, route)
        if !userScrolled {
            userScrolled = true
            _ = read.apply(.scroll, newID: newID)
        }
        guard !driving, route.available else { return }
        Task { await self.loadNextGroup(station: station, route: route) }
    }

    /// Drop the in-flight read when this model is replaced by another phone's library.
    func cancel() {
        loopID = UUID()
        access = nil
        _ = read.apply(.cancel, newID: newID)
        epoch = UUID()
        driving = false
        loading = false
        refreshing = false
        loadingMore = false
        userScrolled = false
    }

    func loadNextGroup(station: Station, route: WorkstationReadRoute) async {
        guard route.available, userScrolled else { return }
        remember(station, route)
        let effects = read.aggregateLegacy
            ? read.apply(.loadMore("__legacy_all__"), newID: newID)
            : read.apply(.loadNextGroup, newID: newID)
        await perform(effects)
    }

    func loadPage(_ groupID: String, station: Station, route: WorkstationReadRoute) async {
        guard route.available, userScrolled else { return }
        remember(station, route)
        await perform(read.apply(.loadMore(groupID), newID: newID))
    }

    /// Legacy phones share one continuation. Newer reads page each group on its own.
    var readsOneList: Bool { read.aggregateLegacy }

    func groupContinues(_ groupID: String) -> Bool {
        if read.aggregateLegacy { return hasLaterGroups }
        return groups.first { $0.id == groupID }?.hasMore == true
    }

    /// One more page of the expanded group. A collapsed group does not call this.
    func requestFill(_ groupID: String, station: Station, route: WorkstationReadRoute) {
        guard route.available, failure.isEmpty, !driving, read.active == nil else { return }
        remember(station, route)
        let target = read.aggregateLegacy ? "__legacy_all__" : groupID
        let effects = read.apply(.fill(target), newID: newID)
        guard !effects.isEmpty else { return }
        updateChrome()
        Task { @MainActor in
            await self.perform(effects)
        }
    }

    /// The next group's first page, when the folded list still has room. This does not mark the page as scrolled.
    func requestReveal(station: Station, route: WorkstationReadRoute) {
        guard route.available, failure.isEmpty, !driving, read.active == nil, !read.aggregateLegacy else { return }
        remember(station, route)
        let effects = read.apply(.reveal, newID: newID)
        guard !effects.isEmpty else { return }
        updateChrome()
        Task { @MainActor in
            await self.perform(effects)
        }
    }

    func performFailure(station: Station, route: WorkstationReadRoute) async {
        guard route.available else { return }
        remember(station, route)
        if failureAction == .reread {
            await reload(station: station, route: route)
            return
        }
        guard failureAction == .retryPage else { return }
        await perform(read.apply(.retry, newID: newID))
    }

    private func begin(fresh: Bool) async {
        let effects = read.apply(.begin(revision: newID(), route: routeID, fresh: fresh, preference: preference), newID: newID)
        updateChrome()
        await perform(effects)
    }

    private func remember(_ station: Station, _ route: WorkstationReadRoute) {
        readerRoute = route
        if let injected {
            reader = injected
        } else {
            reader = StationGalleryTransport(station: station, route: route)
        }
    }

    private func perform(_ effects: [GalleryEffect]) async {
        guard !effects.isEmpty else { return }
        let id = UUID()
        loopID = id
        driving = true
        defer {
            if Task.isCancelled, loopID == id { _ = read.apply(.cancel, newID: newID) }
            if loopID == id { driving = false; updateChrome() }
        }
        var batch = effects
        while !batch.isEmpty && loopID == id && !Task.isCancelled {
            batch = await step(batch, id: id)
            if batch.isEmpty && loopID == id && !Task.isCancelled {
                batch = followScroll()
            }
        }
    }

    private func step(_ effects: [GalleryEffect], id: UUID) async -> [GalleryEffect] {
        var pending = effects
        while !pending.isEmpty {
            if loopID != id || Task.isCancelled { return [] }
            switch pending.removeFirst() {
            case .cancelActive:
                continue
            case .send(let ticket):
                guard let event = await fetch(ticket, id: id) else { return [] }
                guard loopID == id, read.active == ticket else { return [] }
                pending.append(contentsOf: read.apply(event, newID: newID))
            case .commit(let group, let page, let replaceOld):
                renderCommit(group, page, replaceOld)
            case .showEmpty:
                renderEmpty()
            case .report(let failure):
                renderFailure(failure)
            }
        }
        return []
    }

    private func followScroll() -> [GalleryEffect] {
        guard userScrolled, read.scrolled, read.active == nil, read.failure == nil, read.phase != .stale, read.phase != .blocked else { return [] }
        if read.aggregateLegacy {
            return read.apply(.loadMore("__legacy_all__"), newID: newID)
        }
        return read.apply(.loadNextGroup, newID: newID)
    }

    private func fetch(_ ticket: GalleryTicket, id: UUID) async -> GalleryEvent? {
        guard let transport = reader, let route = readerRoute, route.available else {
            return .failed(ticket, .routeChanged)
        }
        do {
            let data = try await transport.send(ticket.request, timeout: Self.readTimeout)
            guard loopID == id, read.active == ticket else { return nil }
            return try event(for: ticket, data: data)
        } catch is CancellationError {
            if loopID == id, read.active == ticket { _ = read.apply(.cancel, newID: newID) }
            return nil
        } catch {
            guard loopID == id, read.active == ticket else { return nil }
            return .failed(ticket, mapped(error))
        }
    }

    private func event(for ticket: GalleryTicket, data: Data) throws -> GalleryEvent {
        switch ticket.request {
        case .albums(let preference, _):
            let summary = try GalleryProtocol().summary(data, preference: preference)
            albumNames = Dictionary(summary.albums.map { ($0.id, $0.name) }, uniquingKeysWith: { _, last in last })
            let planned = GalleryReadState.plans(for: summary)
            return .summary(ticket, summary, planned.plans, aggregateLegacy: planned.aggregateLegacy)
        case .items(let request):
            guard let album = read.progress[request.album]?.album else { throw GalleryFailure.malformed }
            let page = try GalleryProtocol().page(data, request: request, album: album)
            return try vetted(ticket, page)
        }
    }

    /// A repeated path is malformed on V2. V1 keeps the page, drops the extra path, and marks a partial result.
    /// Paths from the previous generation are not duplicates of this one.
    private func vetted(_ ticket: GalleryTicket, _ page: GalleryPage) throws -> GalleryEvent {
        let baseline = read.hasCommittedContent ? knownPaths : Set<String>()
        var seen = Set<String>()
        var kept: [GalleryEntry] = []
        var dropped = false
        for entry in page.rows {
            if baseline.contains(entry.path) || !seen.insert(entry.path).inserted {
                if case .v2 = read.version { return .failed(ticket, .malformed) }
                dropped = true
                continue
            }
            kept.append(entry)
        }
        let vetted = GalleryPage(request: page.request, rows: kept, next: page.next, partial: page.partial || dropped)
        return .page(ticket, vetted)
    }

    private func mapped(_ error: Error) -> GalleryFailure {
        if let failure = error as? GalleryFailure { return failure }
        if PhotoRead.isTimeout(error) { return .remote(.timeout) }
        if let rpc = error as? ClipboardRPC.Failure {
            if GalleryProtocol.allowsLegacyDowngrade(rpc) { return .remote(.unsupported) }
            if rpc.fromTool, let raw = rpc.rawCode, let code = GalleryCode(rawValue: raw) { return .remote(code) }
            return .transport(GalleryProtocol.display(rpc.message))
        }
        return .transport(GalleryProtocol.display(error.localizedDescription))
    }

    private func renderCommit(_ group: String, _ page: GalleryPage, _ replaceOld: Bool) {
        if replaceOld {
            epoch = UUID()
            clearShown()
        }
        var added: [PhotoTile] = []
        for entry in page.rows {
            guard knownPaths.insert(entry.path).inserted, let tile = tile(from: entry) else { continue }
            added.append(tile)
        }
        if read.aggregateLegacy {
            generationTiles.append(contentsOf: added)
            rebuildAggregate()
        } else if let plan = read.plans.first(where: { $0.group == group }) {
            var existing = tilesByGroup[group] ?? []
            existing.append(contentsOf: added)
            existing.sort { PhotoGroups.newer($0.modified, $0.path, than: $1.modified, $1.path) }
            tilesByGroup[group] = existing
            let more = plan.albums.contains { read.progress[$0.id]?.next != nil }
            if existing.isEmpty && !more {
                groups.removeAll { $0.id == group }
            } else {
                let visible = PhotoGroup(id: plan.group, title: plan.title, count: plan.albums.reduce(0) { $0 + $1.count },
                                         items: existing, hasMore: more, loaded: true)
                if let index = groups.firstIndex(where: { $0.id == group }) { groups[index] = visible }
                else { groups.append(visible) }
                groups.sort { left, right in
                    let leftIndex = read.plans.firstIndex { $0.group == left.id } ?? 0
                    let rightIndex = read.plans.firstIndex { $0.group == right.id } ?? 0
                    return leftIndex < rightIndex
                }
            }
        }
        failure = ""
        failureAction = nil
        replacesPage = false
        publishItems(keepingPreviews: true)
        syncTail()
        updateChrome()
    }

    private func rebuildAggregate() {
        let sources = generationTiles.map {
            PhotoSourceItem(path: $0.path, name: $0.name, kind: $0.kind, modified: $0.modified, album: $0.album, albumName: $0.albumName)
        }
        groups = PhotoGroups.sections(sources).map { section in
            let tiles = section.items.compactMap { item in generationTiles.first { $0.path == item.path } }
            return PhotoGroup(id: section.id, title: section.title, count: tiles.count, items: tiles, hasMore: false, loaded: true)
        }
    }

    private func renderEmpty() {
        epoch = UUID()
        clearShown()
        failure = ""
        failureAction = nil
        replacesPage = false
        partial = false
        hasLaterGroups = false
        updateChrome()
    }

    private func renderFailure(_ failure: GalleryFailure) {
        switch failure {
        case .remote(.permission):
            epoch = UUID()
            clearShown()
            self.failure = "没有读取照片和视频的权限。"
            failureAction = .permissions
            replacesPage = true
        case .routeChanged:
            failureAction = nil
            self.failure = ""
            replacesPage = false
        default:
            let message: String
            switch failure {
            case .remote(.timeout):
                message = items.isEmpty ? "读取超时，可以再试。" : "读取超时，已保留刚才的照片和视频。"
            case .remote(.expired):
                message = "图库已变化，请重新读取。"
            case .remote(.invalidCursor):
                message = "读取位置无效，请重新读取。"
            case .remote(.busy):
                message = "图库正忙，请稍后再试。"
            case .remote(.source):
                message = "系统图库暂时读不出来。"
            case .transport(let text):
                message = text
            default:
                message = "读取照片和视频没有完成。"
            }
            self.failure = PhotoRead.spoken(message)
            replacesPage = items.isEmpty
            failureAction = Self.canRetry(failure) ? .retryPage : .reread
        }
        updateChrome()
    }

    private func clearShown() {
        groups = []
        items = []
        tilesByGroup = [:]
        generationTiles = []
        knownPaths = []
        previews = [:]
        text = [:]
        unavailable = []
    }

    private func tile(from entry: GalleryEntry) -> PhotoTile? {
        PhotoTile([
            "path": entry.path,
            "name": entry.name,
            "kind": entry.kind.rawValue,
            "modified": NSNumber(value: entry.modified),
            "bytes": NSNumber(value: entry.bytes),
            "album": entry.album,
            "albumName": albumNames[entry.album] ?? "",
            "duration": NSNumber(value: entry.duration ?? 0),
        ])
    }

    private func syncTail() {
        if read.aggregateLegacy {
            hasLaterGroups = read.progress.values.contains { $0.next != nil }
        } else {
            hasLaterGroups = !read.later.isEmpty
        }
        partial = read.partial
    }

    private func updateChrome() {
        switch read.phase {
        case .opening, .initial:
            if items.isEmpty { loading = true; refreshing = false }
            else { loading = false; refreshing = true }
            loadingMore = false
        case .paging:
            loading = false
            refreshing = false
            loadingMore = true
        case .ready, .idle, .blocked, .stale:
            loading = false
            refreshing = false
            loadingMore = false
        }
        partial = read.partial
    }

    private static func canRetry(_ failure: GalleryFailure) -> Bool {
        switch failure {
        case .remote(.source), .remote(.busy), .remote(.timeout), .transport: return true
        default: return false
        }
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

/// One list read stays on the route captured when the request was created.
@MainActor
private struct StationGalleryTransport: GalleryTransport {
    let station: Station
    let route: WorkstationReadRoute

    func send(_ request: GalleryRequest, timeout: TimeInterval) async throws -> Data {
        guard route.available, station.workstationReadRoute == route else { throw CancellationError() }
        return try await station.libraryCallData(route, request.toolName, request.arguments, timeout: timeout)
    }
}

struct PhotosPage: View {
    @ObservedObject var station: Station
    @ObservedObject private var model: PhotoLibraryModel
    private let route: WorkstationReadRoute
    @StationViewState private var review: Bool
    @StationViewState private var access: UUID?
    @StationViewState private var query = ""
    @StationViewState private var removal: Removal?
    @StationViewState private var visualID: UUID?
    private struct Removal: Identifiable {
        let id = UUID()
        let tiles: [PhotoTile]
        let versions: [String: String]
    }
    @StationViewState private var expandedGroup: String?
    @StationViewState private var tailVisible = false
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
            return copy
        }
    }

    private var fillKey: String {
        let id = expandedGroup ?? ""
        let count = model.groups.first { $0.id == id }?.items.count ?? 0
        return "\(id)|\(count)|\(model.groupContinues(id))|\(model.failure)|\(model.loading)|\(model.loadingMore)|\(model.refreshing)"
    }

    private var laterKey: String {
        "\(model.groups.count)|\(model.hasLaterGroups)|\(model.failure)|\(model.loading)|\(model.loadingMore)|\(tailVisible)"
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
                    Task { await model.reload(station: station, route: route) }
                }.disabled(!route.available || reviewBusy)
            }
            if !route.available {
                LibraryConnection(station: station, detail: "连接后按来源显示手机上的照片和视频。").librarySurface()
            } else if model.loading && model.items.isEmpty {
                LibraryMessage(symbol: "photo", title: "正在读取照片和视频", loading: true).librarySurface()
            } else if model.items.isEmpty && (model.replacesPage || !model.failure.isEmpty) {
                LibraryReadError(station: station, message: model.failure, actionTitle: model.failureAction?.title ?? "重新读取") {
                    if model.failureAction == .permissions { station.showSettings(.connection) }
                    else { Task { await model.performFailure(station: station, route: route) } }
                }.librarySurface()
            } else if review {
                reviewPane
            } else if visibleGroups.isEmpty {
                LibraryMessage(symbol: "photo.on.rectangle", title: PhotoRead.emptyTitle(searching: !query.isEmpty),
                               actionTitle: query.isEmpty ? nil : "清除搜索") { query = "" }.librarySurface()
            } else {
                GeometryReader { proxy in
                    let columns = PhotoFold.columns(width: Double(proxy.size.width))
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(visibleGroups) { group in
                                let expanded = expandedGroup == group.id
                                let shown = shownItems(group, columns: columns, expanded: expanded)
                                VStack(alignment: .leading, spacing: 9) {
                                    groupHeader(group, columns: columns, expanded: expanded)
                                    tiles(shown, context: shown, groupTitle: title(of: group))
                                }
                            }
                            if query.isEmpty && model.hasLaterGroups {
                                Color.clear.frame(height: 1)
                                    .onAppear {
                                        tailVisible = true
                                        revealLater()
                                    }
                                    .onDisappear { tailVisible = false }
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
                        if minY < -24 { model.noteScrolled(station: station, route: route) }
                    }
                }
                .task(id: fillKey) { fillExpanded() }
                .task(id: laterKey) {
                    guard tailVisible else { return }
                    revealLater()
                }
            }
            if model.partial { Text(StationL10n.text("手机仅返回了部分图库。")).font(.caption).foregroundStyle(.secondary) }
            if !model.failure.isEmpty && !model.items.isEmpty {
                HStack(spacing: 8) {
                    Text(StationL10n.text(model.failure)).foregroundStyle(StationPalette.caution)
                    if let action = model.failureAction {
                        Button(StationL10n.text(action.title)) {
                            if action == .permissions { station.showSettings(.connection) }
                            else { Task { await model.performFailure(station: station, route: route) } }
                        }.buttonStyle(.bordered)
                    }
                }
            }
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
        .task(id: route) {
            let token = model.openAccess()
            access = token
            guard route.available else {
                model.closeAccess(token)
                return
            }
            model.armScroll()
            await model.ensure(station: station, route: route)
        }
        .onDisappear {
            if let access { model.closeAccess(access) }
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
    private func groupHeader(_ group: PhotoGroup, columns: Int, expanded: Bool) -> some View {
        let continues = model.groupContinues(group.id)
        let canToggle = expanded || PhotoFold.canExpand(loaded: group.items.count, total: group.count, hasMore: continues, columns: columns)
        return HStack(spacing: 7) {
            Text(title(of: group))
                .font(.system(size: 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(String(group.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityLabel(StationL10n.format("{0} 项", String(group.count)))
            if canToggle {
                Button(StationL10n.text(expanded ? "收起" : "展开")) {
                    expandedGroup = PhotoFold.toggle(expandedGroup, group.id)
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityLabel(StationL10n.text(expanded ? "收起" : "展开") + " " + title(of: group))
            }
            Rectangle().fill(.primary.opacity(0.08)).frame(height: 1).padding(.leading, 3)
        }
        .padding(.horizontal, 7).padding(.top, 8).padding(.bottom, 3)
    }

    private func shownItems(_ group: PhotoGroup, columns: Int, expanded: Bool) -> [PhotoTile] {
        let count = PhotoFold.visibleCount(loaded: group.items.count, expanded: expanded, columns: columns)
        return Array(group.items.prefix(count))
    }

    private func fillExpanded() {
        guard let id = expandedGroup, model.failure.isEmpty, !model.loading, !model.loadingMore, !model.refreshing else { return }
        guard model.groupContinues(id) else { return }
        model.requestFill(id, station: station, route: route)
    }

    private func revealLater() {
        guard query.isEmpty, model.failure.isEmpty, !model.loading, !model.loadingMore else { return }
        if model.readsOneList {
            guard model.userScrolled else { return }
            Task { await model.loadNextGroup(station: station, route: route) }
            return
        }
        model.requestReveal(station: station, route: route)
    }

    private func title(of group: PhotoGroup) -> String {
        switch group.id {
        case "camera", "screenshots", "wechat", "storage":
            return StationL10n.text(group.title)
        default:
            return group.title
        }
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
        Task {
            defer { busy = false }
            do {
                let stat = try await station.libraryStat(route, path: target.path)
                guard stat.size == target.bytes else { throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。") }
                let folder = PhoneBrowser.receivedFolder
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let outcome = await station.deliverFile(path: target.path, version: stat.version, size: stat.size, route: route,
                                                         to: folder.appendingPathComponent(target.name), move: false, collision: .unique)
                switch outcome {
                case .saved(let url, _):
                    notice = StationL10n.format("已保存到 {0}", url.path)
                case .notSaved(let code):
                    throw DeliveryFailure(code: code)
                }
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
