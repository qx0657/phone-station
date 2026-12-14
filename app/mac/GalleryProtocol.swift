import Foundation

enum GalleryPreference: Equatable { case legacy, preferV2 }
enum GalleryVersion: Equatable { case v1, v2(snapshot: String) }
enum GalleryKind: String, Decodable, Equatable { case photo, video }
enum GalleryCode: String, Decodable, Equatable {
    case unsupported = "UNSUPPORTED_GALLERY_VERSION"
    case invalidRequest = "INVALID_REQUEST"
    case invalidCursor = "INVALID_CURSOR"
    case expired = "SNAPSHOT_EXPIRED"
    case permission = "PERMISSION_DENIED"
    case source = "SOURCE_UNAVAILABLE"
    case limit = "INDEX_LIMIT"
    case oversized = "RESULT_TOO_LARGE"
    case busy = "BUSY"
    case timeout = "TIMEOUT"
    case cancelled = "CANCELLED"
}
enum GalleryFailure: Error, Equatable {
    case remote(GalleryCode)
    case transport(String)
    case malformed
    case routeChanged
}
struct GalleryAlbum: Decodable, Equatable {
    let id: String
    let name: String
    let count: Int
    let bytes: Int64
    let path: String?
}
struct GalleryEntry: Decodable, Equatable {
    let path: String
    let name: String
    let kind: GalleryKind
    let bytes: Int64
    let modified: Int64
    let album: String
    let duration: Int64?
}
struct GalleryWireSummary: Decodable, Equatable {
    let galleryVersion: Int?
    let snapshot: String?
    let albums: [GalleryAlbum]
    let truncated: Bool
}
struct GalleryWirePage: Decodable, Equatable {
    let galleryVersion: Int?
    let snapshot: String?
    let album: String
    let start: Int?
    let offset: Int?
    let count: Int
    let items: [GalleryEntry]
    let hasMore: Bool
    let nextCursor: String?
    let truncated: Bool
}
enum GalleryPosition: Equatable {
    case offset(Int)
    case cursor(snapshot: String, value: String?, expectedStart: Int)
}
struct GalleryPageRequest: Equatable {
    let album: String
    let position: GalleryPosition
    let limit: Int
}
enum GalleryRequest: Equatable {
    case albums(GalleryPreference, fresh: Bool)
    case items(GalleryPageRequest)
}
struct GallerySummary: Equatable {
    let version: GalleryVersion
    let albums: [GalleryAlbum]
    let partial: Bool
}
struct GalleryPage: Equatable {
    let request: GalleryPageRequest
    let rows: [GalleryEntry]
    let next: GalleryPosition?
    let partial: Bool
}
enum GalleryReply: Equatable {
    case albums(GallerySummary)
    case items(GalleryPage)
}
@MainActor protocol GalleryTransport {
    func send(_ request: GalleryRequest, timeout: TimeInterval) async throws -> Data
}
protocol GalleryDecoding {
    func summary(_ data: Data, preference: GalleryPreference) throws -> GallerySummary
    func page(_ data: Data, request: GalleryPageRequest, album: GalleryAlbum) throws -> GalleryPage
}

extension GalleryRequest {
    /// Public tool name. Omitted arguments are absent. Never `NSNull`.
    var toolName: String {
        switch self {
        case .albums: return "media_albums"
        case .items: return "media_items"
        }
    }

    var arguments: [String: Any] {
        switch self {
        case .albums(let preference, let fresh):
            var fields: [String: Any] = [:]
            if preference == .preferV2 { fields["galleryVersion"] = 2 }
            if fresh { fields["fresh"] = true }
            return fields
        case .items(let request):
            switch request.position {
            case .offset(let offset):
                return [
                    "album": request.album,
                    "offset": offset,
                    "limit": request.limit,
                    "includeAlbums": false,
                ]
            case .cursor(let snapshot, let value, _):
                var fields: [String: Any] = [
                    "galleryVersion": 2,
                    "snapshot": snapshot,
                    "album": request.album,
                    "limit": request.limit,
                ]
                if let value { fields["cursor"] = value }
                return fields
            }
        }
    }
}

/// Stateless decoder. Raw keys and JSON types are checked before values are copied onto the Decodable wire types.
/// `JSONDecoder` is not used: `decodeIfPresent` would treat a null version as an old response.
struct GalleryProtocol: GalleryDecoding {
    private static let generic = "请更新手机工位后重试"

    func summary(_ data: Data, preference: GalleryPreference) throws -> GallerySummary {
        let object = try GalleryJSON.object(data)
        if GalleryJSON.hasVersion(object) {
            if preference == .legacy { throw GalleryFailure.malformed }
            return try decodeV2Summary(object)
        }
        return try decodeV1Summary(object)
    }

    func page(_ data: Data, request: GalleryPageRequest, album: GalleryAlbum) throws -> GalleryPage {
        guard request.album == album.id, (1...200).contains(request.limit) else { throw GalleryFailure.malformed }
        let object = try GalleryJSON.object(data)
        switch request.position {
        case .offset(let offset):
            guard (0...GalleryJSON.offsetMax).contains(offset) else { throw GalleryFailure.malformed }
            return try decodeV1Page(object, request: request, album: album, offset: offset)
        case .cursor(let snapshot, let value, let expectedStart):
            guard GalleryJSON.snapshot(snapshot), (0...GalleryJSON.offsetMax).contains(expectedStart) else {
                throw GalleryFailure.malformed
            }
            if let value { guard GalleryJSON.cursor(value) else { throw GalleryFailure.malformed } }
            return try decodeV2Page(object, request: request, album: album, snapshot: snapshot, cursor: value, expectedStart: expectedStart)
        }
    }

    /// Only a tool-envelope version refusal may downgrade. JSON-RPC `error.data.code` has `fromTool == false`.
    static func allowsLegacyDowngrade(_ failure: ClipboardRPC.Failure) -> Bool {
        failure.fromTool && failure.rawCode == GalleryCode.unsupported.rawValue
    }

    static func failure(fromToolText text: String) -> GalleryFailure {
        let parsed = ClipboardRPC.failure(fromToolText: text)
        if let raw = parsed.rawCode, let code = GalleryCode(rawValue: raw) {
            return .remote(code)
        }
        return .transport(display(parsed.message))
    }

    static func display(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("\\"), !trimmed.contains("Exception") else {
            return generic
        }
        return trimmed.unicodeScalars.contains { $0.value > 127 } ? trimmed : generic
    }

    private func decodeV2Summary(_ object: [String: JSONNode]) throws -> GallerySummary {
        try GalleryJSON.only(object, ["galleryVersion", "snapshot", "albums", "truncated"])
        guard let version = GalleryJSON.int(object["galleryVersion"], 2...2),
              let snapshot = GalleryJSON.string(object["snapshot"]), GalleryJSON.snapshot(snapshot),
              GalleryJSON.bool(object["truncated"]) == false else { throw GalleryFailure.malformed }
        let albums = try decodeAlbums(object["albums"], v2: true)
        guard albums.first?.id == "all" else { throw GalleryFailure.malformed }
        try GalleryJSON.sameGeneration(albums)
        let wire = GalleryWireSummary(galleryVersion: version, snapshot: snapshot, albums: albums, truncated: false)
        return GallerySummary(version: .v2(snapshot: wire.snapshot ?? snapshot), albums: wire.albums, partial: false)
    }

    private func decodeV1Summary(_ object: [String: JSONNode]) throws -> GallerySummary {
        try GalleryJSON.reject(object, GalleryJSON.versionLeak.union(["items", "album", "offset", "count", "hasMore", "cursor"]))
        guard let truncated = GalleryJSON.bool(object["truncated"]) else { throw GalleryFailure.malformed }
        let albums = try decodeAlbums(object["albums"], v2: false)
        let wire = GalleryWireSummary(galleryVersion: nil, snapshot: nil, albums: albums, truncated: truncated)
        return GallerySummary(version: .v1, albums: wire.albums, partial: wire.truncated)
    }

    private func decodeAlbums(_ node: JSONNode?, v2: Bool) throws -> [GalleryAlbum] {
        guard let rows = node?.arrayValue, !rows.isEmpty else { throw GalleryFailure.malformed }
        var albums: [GalleryAlbum] = []
        var seen = Set<String>()
        for row in rows {
            guard let object = row.objectValue else { throw GalleryFailure.malformed }
            if v2 {
                try GalleryJSON.only(object, ["id", "name", "count", "bytes", "path"])
            } else {
                try GalleryJSON.reject(object, GalleryJSON.mediaLeak.union(GalleryJSON.versionLeak))
            }
            guard let id = GalleryJSON.string(object["id"]), let name = GalleryJSON.string(object["name"]),
                  let count = GalleryJSON.int(object["count"], 0...Int.max),
                  let bytes = GalleryJSON.int64(object["bytes"]) else { throw GalleryFailure.malformed }
            if v2, id.isEmpty { throw GalleryFailure.malformed }
            guard seen.insert(id).inserted else { throw GalleryFailure.malformed }
            let root = id == "all" || id.isEmpty || id == "dir/"
            if v2, !root, count <= 0 { throw GalleryFailure.malformed }
            let path = try albumPath(object, v2: v2, root: root)
            if v2, let path {
                let relative = String(path.dropFirst((FileShare.phoneHome + "/").count))
                guard id == "dir/" + relative else { throw GalleryFailure.malformed }
            }
            albums.append(GalleryAlbum(id: id, name: name, count: count, bytes: bytes, path: path))
        }
        return albums
    }

    private func albumPath(_ object: [String: JSONNode], v2: Bool, root: Bool) throws -> String? {
        guard let node = object["path"] else {
            if v2, !root { throw GalleryFailure.malformed }
            return nil
        }
        if !v2, GalleryJSON.isNull(node) { return nil }
        if root { throw GalleryFailure.malformed }
        guard let path = GalleryJSON.string(node), GalleryJSON.directory(path) else { throw GalleryFailure.malformed }
        return path
    }

    private func decodeV2Page(_ object: [String: JSONNode], request: GalleryPageRequest, album: GalleryAlbum, snapshot: String, cursor: String?, expectedStart: Int) throws -> GalleryPage {
        try GalleryJSON.only(object, ["galleryVersion", "snapshot", "album", "start", "count", "items", "hasMore", "nextCursor", "truncated"])
        guard GalleryJSON.int(object["galleryVersion"], 2...2) != nil,
              GalleryJSON.string(object["snapshot"]) == snapshot,
              GalleryJSON.string(object["album"]) == request.album,
              let start = GalleryJSON.int(object["start"], 0...GalleryJSON.offsetMax), start == expectedStart,
              let count = GalleryJSON.int(object["count"], 0...Int.max), count == album.count,
              let hasMore = GalleryJSON.bool(object["hasMore"]),
              GalleryJSON.bool(object["truncated"]) == false,
              object["nextCursor"] != nil else { throw GalleryFailure.malformed }
        let rows = try decodeRows(object["items"], request: request, v2: true)
        guard let advanced = GalleryJSON.add(start, rows.original) else { throw GalleryFailure.malformed }
        if advanced > count || hasMore != (advanced < count) || (hasMore && rows.original == 0) {
            throw GalleryFailure.malformed
        }
        let nextCursor = try GalleryJSON.nextCursor(object["nextCursor"], hasMore: hasMore, previous: cursor)
        let wire = GalleryWirePage(
            galleryVersion: 2, snapshot: snapshot, album: request.album, start: start, offset: nil,
            count: count, items: rows.kept, hasMore: hasMore, nextCursor: nextCursor, truncated: false)
        let next: GalleryPosition? = hasMore
            ? .cursor(snapshot: snapshot, value: wire.nextCursor, expectedStart: advanced)
            : nil
        return GalleryPage(request: request, rows: wire.items, next: next, partial: false)
    }

    private func decodeV1Page(_ object: [String: JSONNode], request: GalleryPageRequest, album: GalleryAlbum, offset: Int) throws -> GalleryPage {
        try GalleryJSON.reject(object, GalleryJSON.versionLeak.union(GalleryJSON.mediaLeak).union(["albums"]))
        guard GalleryJSON.string(object["album"]) == request.album,
              let responseOffset = GalleryJSON.int(object["offset"], 0...GalleryJSON.offsetMax), responseOffset == offset,
              GalleryJSON.int(object["count"], 0...Int.max) != nil,
              let hasMore = GalleryJSON.bool(object["hasMore"]),
              let truncated = GalleryJSON.bool(object["truncated"]) else { throw GalleryFailure.malformed }
        let rows = try decodeRows(object["items"], request: request, v2: false)
        if hasMore, rows.original == 0 { throw GalleryFailure.malformed }
        guard let advanced = GalleryJSON.add(offset, rows.original) else { throw GalleryFailure.malformed }
        let wire = GalleryWirePage(
            galleryVersion: nil, snapshot: nil, album: request.album, start: nil, offset: offset,
            count: album.count, items: rows.kept, hasMore: hasMore, nextCursor: nil, truncated: truncated)
        var partial = truncated || rows.dropped
        if !hasMore, advanced < album.count { partial = true }
        let next: GalleryPosition? = hasMore ? .offset(advanced) : nil
        return GalleryPage(request: request, rows: wire.items, next: next, partial: partial)
    }

    /// V1 may fill a missing row album from a non-aggregate request. V2 rejects the whole page on a repeated path.
    private func decodeRows(_ node: JSONNode?, request: GalleryPageRequest, v2: Bool) throws -> (kept: [GalleryEntry], original: Int, dropped: Bool) {
        guard let rows = node?.arrayValue else { throw GalleryFailure.malformed }
        let aggregate = request.album == "all" || (!v2 && request.album.isEmpty)
        var kept: [GalleryEntry] = []
        var seen = Set<String>()
        var dropped = false
        for row in rows {
            guard let object = row.objectValue else { throw GalleryFailure.malformed }
            let entry = try decodeEntry(object, request: request, v2: v2, aggregate: aggregate)
            if !seen.insert(entry.path).inserted {
                if v2 { throw GalleryFailure.malformed }
                dropped = true
                continue
            }
            if kept.count >= request.limit { throw GalleryFailure.malformed }
            kept.append(entry)
        }
        if rows.count > request.limit { throw GalleryFailure.malformed }
        return (kept, rows.count, dropped)
    }

    private func decodeEntry(_ object: [String: JSONNode], request: GalleryPageRequest, v2: Bool, aggregate: Bool) throws -> GalleryEntry {
        if v2 {
            try GalleryJSON.only(object, ["path", "name", "kind", "bytes", "modified", "album", "duration"])
        } else {
            try GalleryJSON.reject(object, GalleryJSON.mediaLeak.union(GalleryJSON.versionLeak).union(["id"]))
        }
        guard let path = GalleryJSON.string(object["path"]),
              let name = GalleryJSON.string(object["name"]),
              GalleryJSON.file(path, name: name),
              let kindName = GalleryJSON.string(object["kind"]), let kind = GalleryKind(rawValue: kindName),
              let bytes = GalleryJSON.int64(object["bytes"]),
              let modified = GalleryJSON.int64(object["modified"]) else { throw GalleryFailure.malformed }
        let album = try rowAlbum(object["album"], request: request, v2: v2, aggregate: aggregate)
        if v2 {
            guard album == GalleryJSON.v2Album(path) else { throw GalleryFailure.malformed }
            if !aggregate { guard album == request.album else { throw GalleryFailure.malformed } }
        } else if !aggregate {
            guard album == request.album else { throw GalleryFailure.malformed }
        }
        let duration = try rowDuration(object["duration"], v2: v2)
        return GalleryEntry(path: path, name: name, kind: kind, bytes: bytes, modified: modified, album: album, duration: duration)
    }

    private func rowAlbum(_ node: JSONNode?, request: GalleryPageRequest, v2: Bool, aggregate: Bool) throws -> String {
        if node == nil || (node != nil && GalleryJSON.isNull(node!)) {
            if !v2, !aggregate { return request.album }
            throw GalleryFailure.malformed
        }
        guard let album = node?.stringValue else { throw GalleryFailure.malformed }
        if v2, album.isEmpty || album == "all" { throw GalleryFailure.malformed }
        return album
    }

    private func rowDuration(_ node: JSONNode?, v2: Bool) throws -> Int64? {
        guard let node else { return nil }
        if GalleryJSON.isNull(node) {
            if v2 { throw GalleryFailure.malformed }
            return nil
        }
        guard let value = GalleryJSON.int64(node) else { throw GalleryFailure.malformed }
        return value
    }
}

private enum GalleryJSON {
    static let offsetMax = 2_147_483_647
    static let versionLeak: Set<String> = ["galleryVersion", "snapshot", "cursor", "nextCursor", "start"]
    static let mediaLeak: Set<String> = ["thumbnail", "image", "base64", "png"]

    static func object(_ data: Data) throws -> [String: JSONNode] {
        guard let text = String(data: data, encoding: .utf8), let value = JSONParser(text).parse()?.objectValue else {
            throw GalleryFailure.malformed
        }
        return value
    }

    static func hasVersion(_ object: [String: JSONNode]) -> Bool {
        object["galleryVersion"] != nil || object["snapshot"] != nil
    }

    static func only(_ object: [String: JSONNode], _ allowed: Set<String>) throws {
        guard object.keys.allSatisfy(allowed.contains) else { throw GalleryFailure.malformed }
    }

    static func reject(_ object: [String: JSONNode], _ banned: Set<String>) throws {
        guard object.keys.allSatisfy({ !banned.contains($0) }) else { throw GalleryFailure.malformed }
    }

    static func isNull(_ node: JSONNode) -> Bool {
        if case .null = node.kind { return true }
        return false
    }

    static func string(_ node: JSONNode?) -> String? { node?.stringValue }

    static func bool(_ node: JSONNode?) -> Bool? { node?.boolValue }

    static func int(_ node: JSONNode?, _ range: ClosedRange<Int>) -> Int? {
        guard let node, case .number(let lex) = node.kind, lexical(lex), let wide = Int64(lex),
              wide >= Int64(range.lowerBound), wide <= Int64(range.upperBound) else { return nil }
        return Int(wide)
    }

    static func int64(_ node: JSONNode?) -> Int64? {
        guard let node, case .number(let lex) = node.kind, lexical(lex) else { return nil }
        return Int64(lex)
    }

    static func lexical(_ lex: String) -> Bool {
        lex.range(of: #"^(0|[1-9][0-9]*)$"#, options: .regularExpression) != nil
    }

    static func snapshot(_ value: String) -> Bool {
        value.range(of: #"^[0-9a-f]{32}$"#, options: .regularExpression) != nil
    }

    static func cursor(_ value: String) -> Bool {
        let bytes = [UInt8](value.utf8)
        return !bytes.isEmpty && bytes.count <= 64 && bytes.allSatisfy { $0 >= 0x21 && $0 <= 0x7e }
    }

    static func add(_ left: Int, _ right: Int) -> Int? {
        let (sum, overflow) = left.addingReportingOverflow(right)
        return overflow ? nil : sum
    }

    static func directory(_ path: String) -> Bool {
        guard FileShare.browseAllowed(path), path == (path as NSString).standardizingPath else { return false }
        return path.hasPrefix(FileShare.phoneHome + "/")
    }

    static func file(_ path: String, name: String) -> Bool {
        guard directory(path), !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { return false }
        return (path as NSString).lastPathComponent == name
    }

    static func v2Album(_ path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        if parent == FileShare.phoneHome { return "dir/" }
        let relative = String(parent.dropFirst((FileShare.phoneHome + "/").count))
        return "dir/" + relative
    }

    static func sameGeneration(_ albums: [GalleryAlbum]) throws {
        var counts = 0
        var bytes: Int64 = 0
        for album in albums.dropFirst() {
            guard let next = add(counts, album.count) else { throw GalleryFailure.malformed }
            counts = next
            let (sum, overflow) = bytes.addingReportingOverflow(album.bytes)
            if overflow { throw GalleryFailure.malformed }
            bytes = sum
        }
        guard counts == albums[0].count, bytes == albums[0].bytes else { throw GalleryFailure.malformed }
    }

    /// The cursor stays opaque: length, ASCII, and a different successor. History belongs to the read state.
    static func nextCursor(_ node: JSONNode?, hasMore: Bool, previous: String?) throws -> String? {
        guard let node else { throw GalleryFailure.malformed }
        if hasMore {
            guard let value = node.stringValue, cursor(value), value != previous else { throw GalleryFailure.malformed }
            return value
        }
        guard isNull(node) else { throw GalleryFailure.malformed }
        return nil
    }
}
