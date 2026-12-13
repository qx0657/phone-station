import Foundation

struct PhotoCleanupGroup: Identifiable {
    let kind: CleanupKind
    let reason: String
    let tiles: [PhotoTile]
    var id: String { tiles[0].path }
    var selectable: ArraySlice<PhotoTile> { kind == .similar ? tiles.dropFirst() : tiles[...] }
}

struct PhotoReviewResult {
    private(set) var groups: [PhotoCleanupGroup] = []
    private(set) var versions: [String: String] = [:]
    private(set) var sample: [PhotoTile] = []
    private(set) var unchecked: Set<PhotoTile> = []

    var selectable: Set<PhotoTile> { Set(groups.flatMap(\.selectable)) }

    func selected(_ checked: Set<PhotoTile>, current: [PhotoTile]) -> [PhotoTile] {
        let allowed = selectable.intersection(checked)
        return current.filter { allowed.contains($0) }
    }

    static func isScreenshot(_ tile: PhotoTile) -> Bool {
        guard tile.kind != "video" else { return false }
        let folders = (tile.path as NSString).deletingLastPathComponent.lowercased().split(separator: "/")
        let names = ["screenshot", "screen shot", "screen_shot", "screen-shot", "截屏", "截图", "屏幕快照", "屏幕截图"]
        return names.contains { marker in
            tile.name.lowercased().hasPrefix(marker) || folders.contains { $0 == marker || $0 == marker + "s" }
        }
    }

    /// Hash only size matches on the phone. Known duplicates and screenshots need no pixel analysis.
    @MainActor static func scan(_ images: [PhotoTile], hash: (PhotoTile) async throws -> [String: Any],
                                pixels: (PhotoTile) async throws -> [UInt8]?, progress: (Int) -> Void) async throws -> Self {
        var result = Self()
        let sizes = Dictionary(grouping: images, by: \.bytes)
        var hashes: [String: [PhotoTile]] = [:]
        for tile in images where tile.bytes > 0 && (sizes[tile.bytes]?.count ?? 0) > 1 {
            try Task.checkCancellation()
            do {
                let stat = try await hash(tile)
                guard stat["path"] as? String == tile.path,
                      let digest = stat["sha256"] as? String, digest.count == 64,
                      let version = stat["targetVersion"] as? String, !version.isEmpty,
                      (stat["size"] as? NSNumber)?.int64Value == tile.bytes,
                      (stat["mtime"] as? NSNumber).map({ $0.int64Value / 1000 }) == tile.modified / 1000
                else { result.unchecked.insert(tile); continue }
                hashes[digest, default: []].append(tile)
                result.versions[tile.path] = version
            } catch { try Task.checkCancellation(); result.unchecked.insert(tile) }
        }

        let exact = hashes.values.filter { $0.count > 1 }.sorted { $0[0].path < $1[0].path }
        var assigned = Set(exact.flatMap { $0 })
        for group in exact {
            result.groups.append(PhotoCleanupGroup(kind: .similar, reason: StationL10n.text("原文件的 SHA-256 相同。"), tiles: group))
        }
        let screenshots = images.filter { !assigned.contains($0) && isScreenshot($0) }
        if !screenshots.isEmpty {
            assigned.formUnion(screenshots)
            result.groups.append(PhotoCleanupGroup(kind: .screenshot, reason: StationL10n.text("文件名或相册路径含有截图标记。"), tiles: screenshots))
        }
        var samples: [PhotoTile: [UInt8]] = [:]
        for (index, tile) in images.enumerated() {
            try Task.checkCancellation()
            if !assigned.contains(tile) {
                do {
                    if let rgb = try await pixels(tile) { samples[tile] = rgb }
                    else { result.unchecked.insert(tile) }
                } catch { try Task.checkCancellation(); result.unchecked.insert(tile) }
            }
            progress(index + 1)
        }
        for (index, tile) in images.enumerated() where !assigned.contains(tile) {
            guard let left = samples[tile] else { continue }
            let matches = images.dropFirst(index + 1).filter { other in
                !assigned.contains(other) && samples[other].map { PhotoSignals.similar(left, $0) } == true
            }
            if !matches.isEmpty {
                let group = [tile] + matches
                assigned.formUnion(group)
                result.groups.append(PhotoCleanupGroup(kind: .similar, reason: StationL10n.text("缩略图的像素差异很小。"), tiles: group))
            }
        }
        let blurry = images.filter { tile in
            !assigned.contains(tile) && samples[tile].map { PhotoSignals.blurry($0, width: 16, height: 16) } == true
        }
        if !blurry.isEmpty {
            assigned.formUnion(blurry)
            result.groups.append(PhotoCleanupGroup(kind: .blurry, reason: StationL10n.text("缩略图缺少清晰边缘，建议打开核对。"), tiles: blurry))
        }
        result.sample = VisualReview.sample(images.filter { !assigned.contains($0) && samples[$0] != nil })
        return result
    }

    /// The model sees only opaque per-run IDs. Resolve replies only inside the batch that was sent.
    @MainActor func reviewSample(client: AIChatClient, thumbnail: (PhotoTile, String) async throws -> AIThumbnail?,
                                 progress: (Int) -> Void) async throws -> Self {
        var result = self
        let limit = AIChatClient.imageBatchLimit
        for start in stride(from: 0, to: sample.count, by: limit) {
            var batch: [AIThumbnail] = []
            var byID: [String: PhotoTile] = [:]
            let end = min(start + limit, sample.count)
            for index in start..<end {
                try Task.checkCancellation()
                let id = "p\(index + 1)"
                if let image = try await thumbnail(sample[index], id) {
                    batch.append(image); byID[id] = sample[index]
                } else { result.unchecked.insert(sample[index]) }
            }
            let suggestions = try await VisualReview.suggest(batch, client: client)
            for suggestion in suggestions {
                let tiles = suggestion.ids.compactMap { byID[$0] }
                guard !tiles.isEmpty else { continue }
                result.groups.append(PhotoCleanupGroup(kind: suggestion.kind, reason: suggestion.reason, tiles: tiles))
            }
            progress(end)
        }
        result.sample = []
        return result
    }
}
