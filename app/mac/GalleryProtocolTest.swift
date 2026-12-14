import Foundation

@main
enum GalleryProtocolTest {
    static let snap = "0123456789abcdef0123456789abcdef"
    static let cursor = "0123456789abcdef0123456789abcdef.1.1"
    static let camera = "/storage/emulated/0/DCIM/Camera"
    static let video = GalleryEntry(
        path: camera + "/b.mp4", name: "b.mp4", kind: .video, bytes: 2048, modified: 1_700_000_000_000,
        album: "dir/DCIM/Camera", duration: 7500)
    static let photo = GalleryEntry(
        path: camera + "/a.jpg", name: "a.jpg", kind: .photo, bytes: 1048, modified: 1_700_000_000_000,
        album: "dir/DCIM/Camera", duration: nil)
    static let v1Photo = GalleryEntry(
        path: camera + "/a.jpg", name: "a.jpg", kind: .photo, bytes: 1048, modified: 1_700_000_000_000,
        album: "DCIM/Camera", duration: nil)

    static func main() {
        requests()
        oldSuccess()
        samples()
        virtualIds()
        summaries()
        pages()
        errors()
        print("GalleryProtocolTest ok")
    }

    static func requests() {
        let legacy = GalleryRequest.albums(.legacy, fresh: false)
        precondition(keys(legacy).isEmpty, "legacy summary sends no fields")
        same(keys(GalleryRequest.albums(.legacy, fresh: true)), Set(["fresh"]))
        let prefer = GalleryRequest.albums(.preferV2, fresh: false)
        same(prefer.toolName, "media_albums")
        same(keys(prefer), Set(["galleryVersion"]))
        same(number(prefer, "galleryVersion"), "2")
        let refresh = GalleryRequest.albums(.preferV2, fresh: true)
        same(keys(refresh), Set(["fresh", "galleryVersion"]))
        same(bool(refresh, "fresh"), true)

        let v1 = GalleryRequest.items(GalleryPageRequest(album: "DCIM/Camera", position: .offset(1), limit: 36))
        same(v1.toolName, "media_items")
        same(keys(v1), Set(["album", "includeAlbums", "limit", "offset"]))
        same(text(v1, "album"), "DCIM/Camera")
        same(number(v1, "offset"), "1")
        same(number(v1, "limit"), "36")
        same(bool(v1, "includeAlbums"), false)

        let first = GalleryRequest.items(GalleryPageRequest(
            album: "dir/DCIM/Camera", position: .cursor(snapshot: snap, value: nil, expectedStart: 0), limit: 1))
        same(keys(first), Set(["album", "galleryVersion", "limit", "snapshot"]))
        same(text(first, "snapshot"), snap)
        same(number(first, "limit"), "1")
        precondition(encoded(first)["cursor"] == nil, "first page omits cursor")

        let second = GalleryRequest.items(GalleryPageRequest(
            album: "dir/DCIM/Camera", position: .cursor(snapshot: snap, value: cursor, expectedStart: 1), limit: 1))
        same(text(second, "cursor"), cursor)
        precondition(!json(second).contains("null"), json(second))
    }

    static func oldSuccess() {
        let summary = Data(#"{"albums":[{"id":"all","name":"全部","count":2,"bytes":3096},{"id":"DCIM/Camera","name":"相机","count":2,"bytes":3096,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":false}"#.utf8)
        let decoded = try! GalleryProtocol().summary(summary, preference: .legacy)
        same(decoded.version, .v1)
        precondition(!decoded.partial, "old summary is complete")
        same(decoded.albums.map(\.id), ["all", "DCIM/Camera"])
        precondition(decoded.albums[0].path == nil, "aggregate omits path")
        same(decoded.albums[1].path, camera as String?)
        let alsoV1 = try! GalleryProtocol().summary(summary, preference: .preferV2)
        same(alsoV1.version, .v1)

        let page = Data(#"{"album":"DCIM/Camera","items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"DCIM/Camera"},{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"DCIM/Camera","duration":7500}],"count":2,"offset":0,"hasMore":false,"truncated":false}"#.utf8)
        let album = GalleryAlbum(id: "DCIM/Camera", name: "相机", count: 2, bytes: 3096, path: camera)
        let request = GalleryPageRequest(album: "DCIM/Camera", position: .offset(0), limit: 36)
        let rows = try! GalleryProtocol().page(page, request: request, album: album)
        same(rows.rows.map(\.name), ["a.jpg", "b.mp4"])
        same(rows.rows[1].duration, Int64(7500) as Int64?)
        precondition(rows.next == nil && !rows.partial, "old page is the last full page")
    }

    static func samples() {
        let summary = Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","truncated":false,"albums":[{"id":"all","name":"全部","count":2,"bytes":3096},{"id":"dir/DCIM/Camera","name":"相机","count":2,"bytes":3096,"path":"/storage/emulated/0/DCIM/Camera"}]}"#.utf8)
        let decoded = try! GalleryProtocol().summary(summary, preference: .preferV2)
        same(decoded.version, .v2(snapshot: snap))
        same(decoded.albums[0].count, 2)
        same(decoded.albums[1].bytes, 3096)
        malformed({ _ = try GalleryProtocol().summary(summary, preference: .legacy) }, "legacy rejects v2")

        let album = GalleryAlbum(id: "dir/DCIM/Camera", name: "相机", count: 2, bytes: 3096, path: camera)
        let firstRequest = GalleryPageRequest(album: album.id, position: .cursor(snapshot: snap, value: nil, expectedStart: 0), limit: 1)
        let firstBody = Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":2,"hasMore":true,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"dir/DCIM/Camera","duration":7500}],"nextCursor":"0123456789abcdef0123456789abcdef.1.1"}"#.utf8)
        let first = try! GalleryProtocol().page(firstBody, request: firstRequest, album: album)
        same(first.rows, [video])
        same(first.next, .cursor(snapshot: snap, value: cursor, expectedStart: 1) as GalleryPosition?)
        guard case .cursor(_, let carried, let expectedStart) = first.next else { fail("missing cursor") }
        same(carried, cursor)
        let secondRequest = GalleryPageRequest(album: album.id, position: .cursor(snapshot: snap, value: carried, expectedStart: expectedStart), limit: 1)
        same(text(GalleryRequest.items(secondRequest), "cursor"), cursor)
        let secondBody = Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":1,"count":2,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"dir/DCIM/Camera"}],"nextCursor":null}"#.utf8)
        let second = try! GalleryProtocol().page(secondBody, request: secondRequest, album: album)
        same(second.rows, [photo])
        precondition(second.next == nil && !second.partial, "last page")

        let v1Body = Data(#"{"album":"DCIM/Camera","offset":1,"count":2,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"DCIM/Camera"}]}"#.utf8)
        let v1Album = GalleryAlbum(id: "DCIM/Camera", name: "相机", count: 2, bytes: 3096, path: camera)
        let v1 = try! GalleryProtocol().page(v1Body, request: GalleryPageRequest(album: "DCIM/Camera", position: .offset(1), limit: 36), album: v1Album)
        same(v1.rows, [v1Photo])
        precondition(v1.next == nil && !v1.partial, "v1 sample page")
    }

    /// Shared V1 aliases stay literal. A shortened page advances by the rows that arrived.
    static func virtualIds() {
        let summary = Data(#"{"albums":[{"id":"all","name":"全部","count":2,"bytes":2},{"id":"./all","name":"全部照片","count":1,"bytes":1,"path":"/storage/emulated/0/all"},{"id":".","name":"手机存储","count":1,"bytes":1}],"truncated":false}"#.utf8)
        for preference in [GalleryPreference.legacy, GalleryPreference.preferV2] {
            let decoded = try! GalleryProtocol().summary(summary, preference: preference)
            same(decoded.version, .v1)
            same(decoded.albums.map(\.id), ["all", "./all", "."])
            same(decoded.albums[1].path, "/storage/emulated/0/all" as String?)
            precondition(decoded.albums[2].path == nil, "root alias omits path")
        }
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":1,"albums":[{"id":"all","name":"全部","count":0,"bytes":0}],"truncated":false}"#.utf8), preference: .legacy) }, "v1 summary rejects version")
        let root = GalleryAlbum(id: ".", name: "手机存储", count: 2, bytes: 2, path: nil)
        let request = GalleryPageRequest(album: ".", position: .offset(0), limit: 36)
        let page = Data(#"{"album":".","offset":0,"count":2,"hasMore":true,"truncated":false,"items":[{"path":"/storage/emulated/0/root.jpg","name":"root.jpg","kind":"photo","bytes":1,"modified":1,"album":"."}]}"#.utf8)
        let decodedPage = try! GalleryProtocol().page(page, request: request, album: root)
        same(decodedPage.rows.map(\.album), ["."])
        same(decodedPage.next, .offset(1) as GalleryPosition?)
        precondition(text(GalleryRequest.items(request), "album") == ".")
        precondition(!keys(GalleryRequest.items(request)).contains("galleryVersion"), "v1 item request has no version")
        precondition(text(GalleryRequest.items(GalleryPageRequest(album: "./all", position: .offset(0), limit: 36)), "album") == "./all")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"album":".","offset":0,"count":1,"hasMore":false,"truncated":false,"galleryVersion":1,"items":[]}"#.utf8), request: request, album: root) }, "v1 page rejects version")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"album":".","offset":0,"count":1,"hasMore":false,"truncated":false,"snapshot":"0123456789abcdef0123456789abcdef","items":[]}"#.utf8), request: request, album: root) }, "v1 page rejects snapshot")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"album":".","offset":0,"count":1,"hasMore":false,"truncated":false,"start":0,"items":[]}"#.utf8), request: request, album: root) }, "v1 page rejects start")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"album":".","offset":0,"count":1,"hasMore":false,"truncated":false,"nextCursor":null,"items":[]}"#.utf8), request: request, album: root) }, "v1 page rejects cursor")
    }

    static func summaries() {
        let mismatched = Data(#"{"albums":[{"id":"all","name":"全部","count":9,"bytes":1},{"id":"DCIM/Camera","name":"相机","count":2,"bytes":3096,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":true}"#.utf8)
        let v1 = try! GalleryProtocol().summary(mismatched, preference: .legacy)
        same(v1.version, .v1)
        precondition(v1.partial, "v1 keeps truncated without forcing the sum")

        let root = Data(#"{"albums":[{"id":"","name":"","count":1,"bytes":10}],"truncated":false}"#.utf8)
        let emptyRoot = try! GalleryProtocol().summary(root, preference: .legacy)
        same(emptyRoot.albums[0].id, "")
        precondition(emptyRoot.version == .v1, "empty root stays v1")

        let emptyLibrary = Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","truncated":false,"albums":[{"id":"all","name":"全部","count":0,"bytes":0}]}"#.utf8)
        let empty = try! GalleryProtocol().summary(emptyLibrary, preference: .preferV2)
        same(empty.albums.count, 1)
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":3,"snapshot":"0123456789abcdef0123456789abcdef","truncated":false,"albums":[{"id":"all","name":"全部","count":0,"bytes":0}]}"#.utf8), preference: .preferV2) }, "unknown version")
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":true,"truncated":false,"albums":[]}"#.utf8), preference: .preferV2) }, "bool version")
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":null,"truncated":false,"albums":[{"id":"all","name":"全部","count":0,"bytes":0}]}"#.utf8), preference: .preferV2) }, "null version")
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"snapshot":null,"albums":[{"id":"all","name":"全部","count":0,"bytes":0}],"truncated":false}"#.utf8), preference: .preferV2) }, "null snapshot")
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","truncated":true,"albums":[{"id":"all","name":"全部","count":0,"bytes":0}]}"#.utf8), preference: .preferV2) }, "v2 truncated")
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":2,"snapshot":"0123456789ABCDEF0123456789ABCDEF","truncated":false,"albums":[{"id":"all","name":"全部","count":0,"bytes":0}]}"#.utf8), preference: .preferV2) }, "upper snapshot")
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","truncated":false,"albums":[{"id":"dir/DCIM/Camera","name":"相机","count":2,"bytes":3096,"path":"/storage/emulated/0/DCIM/Camera"},{"id":"all","name":"全部","count":2,"bytes":3096}]}"#.utf8), preference: .preferV2) }, "all is not first")
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","truncated":false,"albums":[{"id":"all","name":"全部","count":2,"bytes":3096},{"id":"dir/DCIM/Camera","name":"相机","count":0,"bytes":0,"path":"/storage/emulated/0/DCIM/Camera"}]}"#.utf8), preference: .preferV2) }, "real count")
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","truncated":false,"albums":[{"id":"all","name":"全部","count":1,"bytes":1},{"id":"dir/DCIM/Camera","name":"相机","count":2,"bytes":3096,"path":"/storage/emulated/0/DCIM/Camera"}]}"#.utf8), preference: .preferV2) }, "sum")
        let huge = String(Int.max)
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","truncated":false,"albums":[{"id":"all","name":"全部","count":0,"bytes":0},{"id":"dir/A","name":"A","count":\#(huge),"bytes":0,"path":"/storage/emulated/0/A"},{"id":"dir/B","name":"B","count":\#(huge),"bytes":0,"path":"/storage/emulated/0/B"}]}"#.utf8), preference: .preferV2) }, "count overflow")
        malformed({ _ = try GalleryProtocol().summary(Data(#"{"albums":[],"truncated":false}"#.utf8), preference: .legacy) }, "empty album list")
        malformed({ _ = try GalleryProtocol().summary(Data("{}".utf8), preference: .legacy) }, "missing keys")
    }

    static func pages() {
        let album = GalleryAlbum(id: "DCIM/Camera", name: "相机", count: 10, bytes: 3096, path: camera)
        let early = Data(#"{"album":"DCIM/Camera","offset":0,"count":99,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"DCIM/Camera"}]}"#.utf8)
        let partial = try! GalleryProtocol().page(early, request: GalleryPageRequest(album: album.id, position: .offset(0), limit: 36), album: album)
        precondition(partial.partial && partial.next == nil, "v1 short page is partial")

        let filled = Data(#"{"album":"DCIM/Camera","offset":0,"count":1,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000}]}"#.utf8)
        let one = GalleryAlbum(id: "DCIM/Camera", name: "相机", count: 1, bytes: 1048, path: camera)
        let row = try! GalleryProtocol().page(filled, request: GalleryPageRequest(album: one.id, position: .offset(0), limit: 36), album: one)
        same(row.rows, [v1Photo])

        let dup = Data(#"{"album":"DCIM/Camera","offset":0,"count":2,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"DCIM/Camera"},{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"DCIM/Camera"}]}"#.utf8)
        let deduped = try! GalleryProtocol().page(dup, request: GalleryPageRequest(album: one.id, position: .offset(0), limit: 36), album: one)
        same(deduped.rows, [v1Photo])
        precondition(deduped.partial, "v1 duplicate path marks partial")

        let allAlbum = GalleryAlbum(id: "all", name: "全部", count: 1, bytes: 1048, path: nil)
        let rooted = Data(#"{"album":"all","offset":0,"count":1,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":""}]}"#.utf8)
        let rootRow = try! GalleryProtocol().page(rooted, request: GalleryPageRequest(album: "all", position: .offset(0), limit: 36), album: allAlbum)
        same(rootRow.rows[0].album, "")

        let v2 = GalleryAlbum(id: "dir/DCIM/Camera", name: "相机", count: 2, bytes: 3096, path: camera)
        let request = GalleryPageRequest(album: v2.id, position: .cursor(snapshot: snap, value: nil, expectedStart: 0), limit: 1)
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/Other","start":0,"count":2,"hasMore":true,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"dir/DCIM/Camera","duration":7500}],"nextCursor":"0123456789abcdef0123456789abcdef.1.1"}"#.utf8), request: request, album: v2) }, "echo")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":1,"count":2,"hasMore":true,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"dir/DCIM/Camera","duration":7500}],"nextCursor":"0123456789abcdef0123456789abcdef.1.1"}"#.utf8), request: request, album: v2) }, "start")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"ffffffffffffffffffffffffffffffff","album":"dir/DCIM/Camera","start":0,"count":2,"hasMore":true,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"dir/DCIM/Camera","duration":7500}],"nextCursor":"0123456789abcdef0123456789abcdef.1.1"}"#.utf8), request: request, album: v2) }, "snapshot")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":2,"hasMore":true,"truncated":false,"items":[],"nextCursor":"0123456789abcdef0123456789abcdef.1.1"}"#.utf8), request: request, album: v2) }, "empty hasMore")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":1,"count":2,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"dir/DCIM/Camera"}]}"#.utf8), request: GalleryPageRequest(album: v2.id, position: .cursor(snapshot: snap, value: cursor, expectedStart: 1), limit: 1), album: v2) }, "missing null")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":1,"count":2,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"dir/DCIM/Camera"}],"nextCursor":""}"#.utf8), request: GalleryPageRequest(album: v2.id, position: .cursor(snapshot: snap, value: cursor, expectedStart: 1), limit: 1), album: v2) }, "empty cursor")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":"0","count":2,"hasMore":true,"truncated":false,"items":[],"nextCursor":null}"#.utf8), request: request, album: v2) }, "string start")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":2,"hasMore":1,"truncated":false,"items":[],"nextCursor":null}"#.utf8), request: request, album: v2) }, "numeric hasMore")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2.0,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":2,"hasMore":false,"truncated":false,"items":[],"nextCursor":null}"#.utf8), request: request, album: v2) }, "decimal version")
        let single = GalleryAlbum(id: v2.id, name: v2.name, count: 1, bytes: 1048, path: camera)
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":1,"hasMore":false,"truncated":false,"items":[{"path":"/etc/passwd","name":"passwd","kind":"photo","bytes":1,"modified":1,"album":"dir/DCIM/Camera"}],"nextCursor":null}"#.utf8), request: GalleryPageRequest(album: v2.id, position: .cursor(snapshot: snap, value: nil, expectedStart: 0), limit: 1), album: single) }, "outside root")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":1,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"b.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"dir/DCIM/Camera"}],"nextCursor":null}"#.utf8), request: GalleryPageRequest(album: v2.id, position: .cursor(snapshot: snap, value: nil, expectedStart: 0), limit: 1), album: single) }, "name")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":1,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"dir/DCIM"}],"nextCursor":null}"#.utf8), request: GalleryPageRequest(album: v2.id, position: .cursor(snapshot: snap, value: nil, expectedStart: 0), limit: 1), album: single) }, "parent")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":2,"hasMore":true,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"dir/DCIM/Camera","duration":7500},{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"dir/DCIM/Camera","duration":7500}],"nextCursor":"0123456789abcdef0123456789abcdef.1.2"}"#.utf8), request: GalleryPageRequest(album: v2.id, position: .cursor(snapshot: snap, value: nil, expectedStart: 0), limit: 2), album: v2) }, "duplicate path")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":2,"hasMore":true,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":-1,"modified":1700000000000,"album":"dir/DCIM/Camera"}],"nextCursor":"0123456789abcdef0123456789abcdef.1.1"}"#.utf8), request: request, album: v2) }, "negative bytes")
        malformed({ _ = try GalleryProtocol().page(Data(#"{"album":"all","offset":0,"count":1,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000}]}"#.utf8), request: GalleryPageRequest(album: "all", position: .offset(0), limit: 36), album: allAlbum) }, "aggregate missing album")
        malformed({ _ = try GalleryProtocol().page(Data("[".utf8), request: request, album: v2) }, "broken json")
    }

    static func errors() {
        let codes: [(GalleryCode, String)] = [
            (.unsupported, "当前手机暂不支持这个图库版本。"),
            (.invalidRequest, "图库请求无效，请刷新后再试。"),
            (.invalidCursor, "读取位置无效，请重新读取。"),
            (.expired, "图库已变化，请重新读取。"),
            (.permission, "没有读取照片和视频的权限。"),
            (.source, "系统图库暂时读不出来。"),
            (.limit, "图库超过当前读取容量。"),
            (.oversized, "这一页太大，读不出来。"),
            (.busy, "图库正在忙，请稍后再试。"),
            (.timeout, "读取超时，可以再试。"),
            (.cancelled, "这次已经取消。"),
        ]
        for (code, message) in codes {
            let text = #"{"error":"\#(message)","code":"\#(code.rawValue)"}"#
            let failure = ClipboardRPC.failure(fromToolText: text)
            precondition(failure.fromTool, code.rawValue)
            same(failure.rawCode, code.rawValue)
            same(failure.message, message)
            same(GalleryProtocol.failure(fromToolText: text), .remote(code))
            precondition(GalleryProtocol.allowsLegacyDowngrade(failure) == (code == .unsupported), code.rawValue)
            let envelope = #"{"content":[{"type":"text","text":\#(jsonString(text))}],"isError":true}"#
            let verdict = OperationReading.classify(tool: "media_albums", phase: "replied", input: "{}", reply: envelope)
            same(verdict.layer, "tool" as String?)
            same(verdict.rawCode, code.rawValue as String?)
            same(verdict.message, message)
        }
        let sample = #"{"content":[{"type":"text","text":"{\"error\":\"图库已变化，请重新读取。\",\"code\":\"SNAPSHOT_EXPIRED\"}"}],"isError":true}"#
        let expired = OperationReading.classify(tool: "media_items", phase: "replied", input: "{}", reply: sample)
        same(expired.rawCode, "SNAPSHOT_EXPIRED" as String?)
        same(expired.message, "图库已变化，请重新读取。")

        let unknown = ClipboardRPC.failure(fromToolText: #"{"error":"boom","code":"NOT_A_CODE"}"#)
        same(unknown.message, "请更新手机工位后重试")
        same(unknown.rawCode, "NOT_A_CODE" as String?)
        precondition(unknown.fromTool && !GalleryProtocol.allowsLegacyDowngrade(unknown), "unknown code")
        same(GalleryProtocol.failure(fromToolText: #"{"error":"boom","code":"NOT_A_CODE"}"#), .transport("请更新手机工位后重试"))

        let plain = ClipboardRPC.failure(fromToolText: "系统图库暂时读不出来。")
        precondition(plain.fromTool && plain.rawCode == nil, "plain text has no code")
        same(plain.message, "系统图库暂时读不出来。")
        same(GalleryProtocol.failure(fromToolText: "系统图库暂时读不出来。"), .transport("系统图库暂时读不出来。"))
        same(GalleryProtocol.failure(fromToolText: "connection reset by peer"), .transport("请更新手机工位后重试"))
        same(GalleryProtocol.display("java.lang.IllegalStateException: /storage/secret"), "请更新手机工位后重试")

        let rpc = ClipboardRPC.Failure(
            message: "当前手机暂不支持这个图库版本。", code: "UNSUPPORTED_GALLERY_VERSION",
            layer: .rpc, rawCode: "UNSUPPORTED_GALLERY_VERSION", fromTool: false)
        precondition(!GalleryProtocol.allowsLegacyDowngrade(rpc), "rpc code is not a tool refusal")
        let rpcBody = #"{"jsonrpc":"2.0","id":"1","error":{"code":-32000,"message":"当前手机暂不支持这个图库版本。","data":{"code":"UNSUPPORTED_GALLERY_VERSION"}}}"#
        let rpcVerdict = OperationReading.classify(tool: "media_albums", phase: "replied", input: "{}", reply: rpcBody)
        same(rpcVerdict.layer, "rpc" as String?)
        same(rpcVerdict.rawCode, "UNSUPPORTED_GALLERY_VERSION" as String?)
        same(rpcVerdict.code, "unsupported" as String?)
        let toolVerdict = OperationReading.classify(
            tool: "media_albums", phase: "replied", input: "{}",
            reply: #"{"content":[{"type":"text","text":"{\"error\":\"当前手机暂不支持这个图库版本。\",\"code\":\"UNSUPPORTED_GALLERY_VERSION\"}"}],"isError":true}"#)
        same(toolVerdict.layer, "tool" as String?)
        same(toolVerdict.code, "unsupported" as String?)
        same(toolVerdict.rawCode, "UNSUPPORTED_GALLERY_VERSION" as String?)
    }

    static func encoded(_ request: GalleryRequest) -> [String: JSONNode] {
        JSONParser(json(request)).parse()?.objectValue ?? [:]
    }

    static func json(_ request: GalleryRequest) -> String {
        let data = try! JSONSerialization.data(withJSONObject: request.arguments)
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func keys(_ request: GalleryRequest) -> Set<String> { Set(encoded(request).keys) }

    static func text(_ request: GalleryRequest, _ key: String) -> String {
        guard let value = encoded(request)[key]?.stringValue else { fail(key) }
        return value
    }

    static func number(_ request: GalleryRequest, _ key: String) -> String {
        guard let node = encoded(request)[key], case .number(let lex) = node.kind else { fail(key) }
        return lex
    }

    static func bool(_ request: GalleryRequest, _ key: String) -> Bool {
        guard let value = encoded(request)[key]?.boolValue else { fail(key) }
        return value
    }

    static func jsonString(_ text: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [text])
        let wrapped = String(data: data, encoding: .utf8)!
        return String(wrapped.dropFirst().dropLast())
    }

    static func malformed(_ body: () throws -> Void, _ label: String) {
        do {
            try body()
            fail(label)
        } catch GalleryFailure.malformed {
            return
        } catch {
            fail("\(label) \(error)")
        }
    }

    static func same<T: Equatable>(_ actual: T, _ expected: T, _ label: String = "") {
        precondition(actual == expected, "\(label) \(actual) != \(expected)")
    }

    static func fail(_ label: String) -> Never {
        preconditionFailure(label)
    }
}
