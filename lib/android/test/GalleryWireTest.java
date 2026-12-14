package dev.phonestation;

import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.LongSupplier;
import java.util.function.ToLongFunction;

/** Gallery wire samples, frame limits, and argument rejection. */
final class GalleryWireTest {
    private static final Path HOME = Path.of("/storage/emulated/0");
    private static final String SNAP = "0123456789abcdef0123456789abcdef";

    public static void main(String[] args) throws Exception {
        samples();
        frame();
        prefixes();
        reject();
        reread();
        modes();
        special();
        shrink();
        errors();
        entries();
        System.out.println("GalleryWireTest ok");
    }

    private static void samples() {
        Library library = new Library(sampleRows());
        Harness harness = new Harness(library, () -> SNAP);
        GalleryWire wire = harness.wire(GalleryContract.Mode.SHARED, GalleryWireTest::envelope);
        Json summary = wire.albums(HOME, Json.obj().put("galleryVersion", 2).put("fresh", true), harness.budget);
        expect(summary.emit().equals(sampleSummary().emit()), "sample summary fields");
        expect(library.scans == 1 && library.reads == 0, "sample summary scans once");
        expect(harness.session.born() == 0L, "sample born");

        Json first = wire.items(HOME, Json.obj()
                .put("galleryVersion", 2)
                .put("snapshot", SNAP)
                .put("album", "dir/DCIM/Camera")
                .put("limit", 1), harness.budget);
        expect(first.emit().equals(sampleFirst().emit()), "sample first page");
        expect(library.reads == 1, "sample first page refills once");

        Json second = wire.items(HOME, Json.obj()
                .put("galleryVersion", 2)
                .put("snapshot", SNAP)
                .put("album", "dir/DCIM/Camera")
                .put("cursor", SNAP + ".1.1")
                .put("limit", 1), harness.budget);
        expect(second.emit().equals(sampleSecond().emit()), "sample second page");
        expect(!second.emit().contains("duration") && second.get("nextCursor").isNull(), "photo omits duration and ends the cursor");

        Json legacy = wire.items(HOME, Json.obj()
                .put("album", "DCIM/Camera")
                .put("offset", 1)
                .put("limit", 36)
                .put("includeAlbums", false), harness.budget);
        expect(legacy.emit().equals(sampleLegacy().emit()), "sample v1 page");
        expect(legacy.get("galleryVersion") == null && legacy.get("snapshot") == null && legacy.get("nextCursor") == null, "v1 omits new keys");
        expect(library.scans == 1, "samples stay on one generation");
        long framed = GalleryWire.framed(envelope(legacy));
        expect(framed <= dev.phonestation.link.LinkFlow.MAX_MESSAGE, "sample page fits one frame");
    }

    private static void frame() {
        expect(GalleryWire.framed(786_366L) == 1_048_576L, "frame accepts 786366");
        expect(GalleryWire.framed(786_367L) == 1_048_580L, "frame rejects 786367");
        Json fit = padded(786_366);
        Json over = padded(786_367);
        expect(envelope(fit) == 786_366L && envelope(over) == 786_367L, "toolOk pad hits both boundaries");
        Harness harness = new Harness(new Library(sampleRows()), () -> SNAP);
        GalleryWire wire = harness.wire(GalleryContract.Mode.OPT_IN, GalleryWireTest::envelope);
        expect(wire.boundLegacy(fit) == fit, "legacy page at the limit is returned whole");
        must(GalleryContract.Code.RESULT_TOO_LARGE, () -> wire.boundLegacy(over));
        expect(libraryScans(harness) == 0, "legacy measurement does not scan");

        GalleryWire huge = harness.wire(GalleryContract.Mode.OPT_IN, payload -> 786_367L);
        must(GalleryContract.Code.RESULT_TOO_LARGE, () -> huge.albums(HOME, Json.obj().put("galleryVersion", 2).put("fresh", true), harness.budget));
        expect(!harness.session.published(), "an oversized summary does not publish");
        expect(harness.budget.claims == 0, "an oversized summary is not claimed");
    }

    private static void prefixes() {
        for (int allow = 0; allow <= 200; allow++) {
            for (int count = 0; count <= 200; count++) {
                int permitted = allow;
                int binary = GalleryWire.largestFit(count, size -> size <= permitted);
                if (binary != linear(count, allow)) {
                    throw new AssertionError("prefix " + count + " allow " + allow + " binary " + binary);
                }
            }
        }
        expect(GalleryWire.largestFit(4, size -> size == 4) == 4, "a last page is tried before its prefixes");
        expect(GalleryWire.largestFit(4, size -> false) == -1, "nothing fits");
        expect(GalleryWire.largestFit(0, size -> true) == 0, "an empty page can fit");
        expect(GalleryWire.largestFit(0, size -> false) == -1, "an empty page can miss the frame");
    }

    private static void reject() {
        Library library = new Library(sampleRows());
        Harness harness = new Harness(library, () -> SNAP);
        GalleryWire wire = harness.wire(GalleryContract.Mode.SHARED, GalleryWireTest::envelope);
        wire.albums(HOME, Json.obj().put("galleryVersion", 2), harness.budget);
        int scans = library.scans;
        int reads = library.reads;
        String snapshot = harness.session.snapshot();
        long born = harness.session.born();
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.albums(HOME, Json.obj().put("galleryVersion", 2).put("offset", 0), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.albums(HOME, Json.obj().put("galleryVersion", 2).put("fresh", Json.nul()), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.albums(HOME, Json.obj().put("galleryVersion", 2).put("includeAlbums", false), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("offset", 0), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("fresh", false), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("includeAlbums", false), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("snapshot", SNAP), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("cursor", "x"), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("limit", 0), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("limit", 201), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("offset", -1), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.albums(HOME, Json.parse("{\"galleryVersion\":true}"), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.albums(HOME, Json.parse("{\"galleryVersion\":2.0}"), harness.budget));
        must(GalleryContract.Code.UNSUPPORTED_GALLERY_VERSION, () -> wire.albums(HOME, Json.obj().put("galleryVersion", 3), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", "zz"), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2), harness.budget));
        must(GalleryContract.Code.INVALID_CURSOR, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("cursor", "x".repeat(65)), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("album", "a".repeat(1_025)), harness.budget));
        must(GalleryContract.Code.INVALID_REQUEST, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("album", ""), harness.budget));
        must(GalleryContract.Code.INVALID_CURSOR, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("cursor", SNAP + ".01.1"), harness.budget));
        must(GalleryContract.Code.INVALID_CURSOR, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("cursor", SNAP + ".1.0"), harness.budget));
        must(GalleryContract.Code.INVALID_CURSOR, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("album", "dir/DCIM/Camera").put("cursor", SNAP + ".1.9"), harness.budget));
        expect(library.scans == scans && library.reads == reads, "rejected arguments do not query");
        expect(snapshot.equals(harness.session.snapshot()) && harness.session.born() == born, "rejected arguments keep the generation");
    }

    private static void reread() {
        Library library = new Library(sampleRows());
        Harness harness = new Harness(library, () -> SNAP);
        GalleryWire wire = harness.wire(GalleryContract.Mode.SHARED, GalleryWireTest::envelope);
        wire.albums(HOME, Json.obj().put("galleryVersion", 2), harness.budget);
        Json arguments = Json.obj()
                .put("galleryVersion", 2)
                .put("snapshot", SNAP)
                .put("album", "dir/DCIM/Camera")
                .put("cursor", SNAP + ".1.1")
                .put("limit", 1);
        Json first = wire.items(HOME, arguments, harness.budget);
        long born = harness.session.born();
        List<GalleryContract.Raw> before = List.copyOf(library.rows);
        Json second = wire.items(HOME, arguments, harness.budget);
        expect(first.emit().equals(second.emit()), "the same cursor returns the same page");
        expect(harness.session.born() == born, "reread keeps born");
        expect(sameRows(before, library.rows), "reread leaves the source rows unchanged");
    }

    private static void modes() {
        expect(GalleryWire.PRODUCTION_MODE == GalleryContract.Mode.OPT_IN, "production stays opt-in");
        expect(GalleryWire.PRODUCTION_MODE != GalleryContract.Mode.SHARED, "production does not enable shared");
        Library blocked = new Library(sampleRows());
        Harness legacy = new Harness(blocked, () -> SNAP);
        GalleryWire old = legacy.wire(GalleryContract.Mode.LEGACY_ONLY, GalleryWireTest::envelope);
        must(GalleryContract.Code.UNSUPPORTED_GALLERY_VERSION, () -> old.albums(HOME, Json.obj().put("galleryVersion", 2), legacy.budget));
        expect(blocked.scans == 0 && !legacy.session.published(), "legacy mode does not scan for v2");

        Library opted = new Library(sampleRows());
        Harness opt = new Harness(opted, () -> SNAP);
        GalleryWire wire = opt.wire(GalleryWire.PRODUCTION_MODE, GalleryWireTest::envelope);
        Json summary = wire.albums(HOME, Json.obj().put("galleryVersion", 2), opt.budget);
        expect(summary.get("galleryVersion").longValue() == 2L && opted.scans == 1, "opt-in serves v2");
        int scans = opted.scans;
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> wire.items(HOME, Json.obj().put("album", "DCIM/Camera"), opt.budget));
        expect(opted.scans == scans, "opt-in v1 does not scan");

        Library shared = new Library(aliasRows());
        Harness both = new Harness(shared, () -> SNAP);
        GalleryWire aliases = both.wire(GalleryContract.Mode.SHARED, GalleryWireTest::envelope);
        Json listed = aliases.albums(HOME, Json.obj().put("galleryVersion", 1), both.budget);
        expect(ids(listed).equals(List.of("all", "./all", ".", "DCIM/Camera")), "v1 album aliases");
        Json root = aliases.items(HOME, Json.obj().put("album", ".").put("limit", 36), both.budget);
        expect(root.get("album").string().equals(".") && root.get("items").array().get(0).get("name").string().equals("root.jpg"), "v1 root alias");
        Json literal = aliases.items(HOME, Json.obj().put("album", "./all").put("limit", 36), both.budget);
        expect(literal.get("album").string().equals("./all") && literal.get("items").array().get(0).get("name").string().equals("x.jpg"), "v1 literal all");
        Json missing = aliases.items(HOME, Json.obj().put("album", "No/Such").put("limit", 36), both.budget);
        expect(missing.get("count").longValue() == 0L && missing.get("items").array().isEmpty() && !missing.get("hasMore").boolValue(), "unknown v1 album is empty");
        Json defaults = aliases.items(HOME, Json.obj().put("album", Json.nul()).put("limit", Json.nul()), both.budget);
        expect(defaults.get("album").string().equals("all") && defaults.get("items").array().size() == 3, "v1 nulls use the old defaults");
    }

    private static void special() {
        String display = "说\"明\n.jpg";
        String bucket = "相\"机\n\\卷";
        Library library = new Library(List.of(row(1L, 1_700_000_000L, 11L, "DCIM/Camera", display, bucket, 1, "image/jpeg", null)));
        Harness harness = new Harness(library, () -> SNAP);
        GalleryWire wire = harness.wire(GalleryContract.Mode.OPT_IN, GalleryWireTest::envelope);
        Json summary = wire.albums(HOME, Json.obj().put("galleryVersion", 2), harness.budget);
        Json page = wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("album", "dir/DCIM/Camera").put("limit", 1), harness.budget);
        Json parsed = Json.parse(page.emit());
        Json item = parsed.get("items").array().get(0);
        expect(item.get("name").string().equals(display), "name keeps quotes, newline, and Chinese");
        expect(Json.parse(summary.emit()).get("albums").array().get(1).get("name").string().equals(bucket), "album name keeps a backslash");
        expect(!page.emit().contains("thumbnail"), "pages do not carry thumbnails");
    }

    private static void shrink() {
        Library library = new Library(sampleRows());
        Harness harness = new Harness(library, () -> SNAP);
        AtomicInteger measures = new AtomicInteger();
        GalleryWire shrinking = harness.wire(GalleryContract.Mode.SHARED, payload -> {
            measures.incrementAndGet();
            int items = payload.get("items") == null ? 0 : payload.get("items").array().size();
            return items >= 2 ? 786_367L : 200L;
        });
        shrinking.albums(HOME, Json.obj().put("galleryVersion", 2), harness.budget);
        Json page = shrinking.items(HOME, Json.obj()
                .put("galleryVersion", 2)
                .put("snapshot", SNAP)
                .put("album", "dir/DCIM/Camera")
                .put("limit", 2), harness.budget);
        expect(page.get("items").array().size() == 1 && page.get("hasMore").boolValue(), "a wide page keeps the longest prefix");
        expect(page.get("nextCursor").string().equals(SNAP + ".1.1"), "the cursor advances by the kept rows");
        expect(!page.get("truncated").boolValue(), "a lossless shrink stays untruncated");

        measures.set(0);
        Json withAlbums = shrinking.items(HOME, Json.obj()
                .put("album", "DCIM/Camera")
                .put("offset", 0)
                .put("limit", 2)
                .put("includeAlbums", true), harness.budget);
        expect(withAlbums.get("items").array().size() == 1, "an album page shrinks items");
        expect(ids(withAlbums).equals(List.of("all", "DCIM/Camera")), "shrink keeps every album");

        Harness single = new Harness(new Library(sampleRows()), () -> SNAP);
        AtomicInteger once = new AtomicInteger();
        GalleryWire tooWide = single.wire(GalleryContract.Mode.SHARED, payload -> {
            once.incrementAndGet();
            return 786_367L;
        });
        must(GalleryContract.Code.RESULT_TOO_LARGE, () -> tooWide.items(HOME, Json.obj().put("album", "DCIM/Camera").put("limit", 1), single.budget));
        expect(once.get() == 1 && !single.session.published(), "one row that does not fit is measured once and not published");

        Harness kept = new Harness(library, () -> SNAP);
        GalleryWire first = kept.wire(GalleryContract.Mode.OPT_IN, GalleryWireTest::envelope);
        Json published = first.albums(HOME, Json.obj().put("galleryVersion", 2), kept.budget);
        GalleryWire second = kept.wire(GalleryContract.Mode.OPT_IN, payload -> 786_367L);
        must(GalleryContract.Code.RESULT_TOO_LARGE, () -> second.albums(HOME, Json.obj().put("galleryVersion", 2), kept.budget));
        expect(kept.session.published() && published.get("snapshot").string().equals(kept.session.snapshot()), "a later oversized summary keeps the published generation");
    }

    /** The tool entry rejects version 2 until a test injects opt-in, and then uses the real envelope meter. */
    private static void entries() throws Exception {
        GalleryContract.Reader previousSession = MediaLibrary.session;
        GalleryContract.Mode previousMode = MediaLibrary.toolMode;
        try {
            Library blocked = new Library(sampleRows());
            Harness legacy = new Harness(blocked, () -> SNAP);
            ToLongFunction<Json> meter = payload -> McpProtocol.toolOk(payload).emit().getBytes(StandardCharsets.UTF_8).length;
            GalleryWire direct = new GalleryWire(legacy.session, meter, GalleryContract.Mode.OPT_IN);
            Json published = direct.albums(HOME, Json.obj().put("galleryVersion", 2), legacy.budget);
            expect(legacy.session.published() && blocked.scans == 1, "fixture published");
            MediaLibrary.session = legacy.session;
            MediaLibrary.toolMode = GalleryContract.Mode.LEGACY_ONLY;
            FileOps files = new FileOps(HOME);
            byte[] rejected = McpProtocol.invokeTool("media_albums",
                    "{\"galleryVersion\":2,\"fresh\":true}".getBytes(StandardCharsets.UTF_8), files, null);
            Json body = Json.parse(Json.parse(new String(rejected, StandardCharsets.UTF_8)).get("content").array().get(0).get("text").string());
            expect("UNSUPPORTED_GALLERY_VERSION".equals(body.get("code").string()), "tool legacy rejects v2");
            expect(blocked.scans == 1 && legacy.session.published(), "rejection keeps the generation");
            expect(legacy.session.snapshot().equals(published.get("snapshot").string()), "snapshot id unchanged");

            Library opted = new Library(sampleRows());
            Harness opt = new Harness(opted, () -> SNAP);
            MediaLibrary.session = opt.session;
            MediaLibrary.toolMode = GalleryContract.Mode.OPT_IN;
            byte[] served = McpProtocol.invokeTool("media_albums",
                    "{\"galleryVersion\":2}".getBytes(StandardCharsets.UTF_8), files, null);
            Json servedPayload = Json.parse(Json.parse(new String(served, StandardCharsets.UTF_8)).get("content").array().get(0).get("text").string());
            GalleryWire same = new GalleryWire(opt.session, meter, GalleryContract.Mode.OPT_IN);
            Json again = same.albums(HOME, Json.obj().put("galleryVersion", 2), opt.budget);
            expect(servedPayload.emit().equals(again.emit()), "tool uses the wrapped meter");
            expect(opted.scans == 1, "opt-in tool scans once");
        } finally {
            MediaLibrary.session = previousSession;
            MediaLibrary.toolMode = previousMode;
            MediaLibrary.dropSnapshot();
        }
    }

    private static void errors() {
        Json failure = GalleryWire.failure(GalleryContract.Code.SNAPSHOT_EXPIRED);
        String text = Json.obj().put("error", "图库已变化，请重新读取。").put("code", "SNAPSHOT_EXPIRED").emit();
        Json expected = Json.obj()
                .put("content", Json.arr().add(Json.obj().put("type", "text").put("text", text)))
                .put("isError", true);
        expect(failure.emit().equals(expected.emit()), "snapshot error envelope");
        expect(McpProtocol.toolError(new GalleryContract.Fault(GalleryContract.Code.SNAPSHOT_EXPIRED)).emit().equals(failure.emit()), "tool error uses the gallery envelope");
        expect(GalleryWire.message(GalleryContract.Code.UNSUPPORTED_GALLERY_VERSION).equals("当前手机暂不支持这个图库版本。"), "unsupported");
        expect(GalleryWire.message(GalleryContract.Code.INVALID_REQUEST).equals("图库请求无效，请刷新后再试。"), "invalid request");
        expect(GalleryWire.message(GalleryContract.Code.INVALID_CURSOR).equals("读取位置无效，请重新读取。"), "invalid cursor");
        expect(GalleryWire.message(GalleryContract.Code.PERMISSION_DENIED).equals("没有读取照片和视频的权限。"), "permission");
        expect(GalleryWire.message(GalleryContract.Code.SOURCE_UNAVAILABLE).equals("系统图库暂时读不出来。"), "source");
        expect(GalleryWire.message(GalleryContract.Code.INDEX_LIMIT).equals("图库超过当前读取容量。"), "index");
        expect(GalleryWire.message(GalleryContract.Code.RESULT_TOO_LARGE).equals("这一页太大，读不出来。"), "too large");
        expect(GalleryWire.message(GalleryContract.Code.BUSY).equals("图库正在忙，请稍后再试。"), "busy");
        expect(GalleryWire.message(GalleryContract.Code.TIMEOUT).equals("读取超时，可以再试。"), "timeout");
        expect(GalleryWire.message(GalleryContract.Code.CANCELLED).equals("这次已经取消。"), "cancelled");
        expect(GalleryWire.message(null).equals("读取照片和视频没有完成。"), "unknown code");
        for (GalleryContract.Code code : GalleryContract.Code.values()) {
            Json encoded = GalleryWire.failure(code);
            expect(encoded.get("isError").boolValue(), code.name());
            Json body = Json.parse(encoded.get("content").array().get(0).get("text").string());
            expect(body.get("code").string().equals(code.name()) && body.get("error").string().equals(GalleryWire.message(code)), code.name());
        }

        Library library = new Library(sampleRows());
        Harness harness = new Harness(library, () -> SNAP);
        GalleryWire wire = harness.wire(GalleryContract.Mode.OPT_IN, GalleryWireTest::envelope);
        wire.albums(HOME, Json.obj().put("galleryVersion", 2), harness.budget);
        int scans = library.scans;
        harness.clock.nanos = GallerySession.LIFETIME_NANOS;
        must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> wire.items(HOME, Json.obj().put("galleryVersion", 2).put("snapshot", SNAP).put("limit", 1), harness.budget));
        expect(library.scans == scans && library.reads == 0, "an expired snapshot does not scan");
    }

    private static int linear(int count, int allow) {
        if (count <= allow) {
            return count;
        }
        int best = -1;
        for (int size = 1; size < count; size++) {
            if (size <= allow) {
                best = size;
            }
        }
        return best;
    }

    private static long envelope(Json payload) {
        return McpProtocol.toolOk(payload).emit().getBytes(StandardCharsets.UTF_8).length;
    }

    private static Json padded(int target) {
        Json probe = Json.obj().put("album", "all").put("items", Json.arr()).put("pad", "");
        int extra = target - (int) envelope(probe);
        Json payload = Json.obj().put("album", "all").put("items", Json.arr()).put("pad", "a".repeat(extra));
        if (envelope(payload) != target) {
            throw new AssertionError("pad " + envelope(payload));
        }
        return payload;
    }

    private static Json sampleSummary() {
        return Json.obj()
                .put("galleryVersion", 2)
                .put("snapshot", SNAP)
                .put("truncated", false)
                .put("albums", Json.arr()
                        .add(album("all", "全部", 2, 3096, null))
                        .add(album("dir/DCIM/Camera", "相机", 2, 3096, "/storage/emulated/0/DCIM/Camera")));
    }

    private static Json sampleFirst() {
        return Json.obj()
                .put("galleryVersion", 2)
                .put("snapshot", SNAP)
                .put("album", "dir/DCIM/Camera")
                .put("start", 0)
                .put("count", 2)
                .put("hasMore", true)
                .put("truncated", false)
                .put("items", Json.arr().add(video()))
                .put("nextCursor", SNAP + ".1.1");
    }

    private static Json sampleSecond() {
        return Json.obj()
                .put("galleryVersion", 2)
                .put("snapshot", SNAP)
                .put("album", "dir/DCIM/Camera")
                .put("start", 1)
                .put("count", 2)
                .put("hasMore", false)
                .put("truncated", false)
                .put("items", Json.arr().add(photoItem("dir/DCIM/Camera")))
                .put("nextCursor", Json.nul());
    }

    private static Json sampleLegacy() {
        return Json.obj()
                .put("album", "DCIM/Camera")
                .put("offset", 1)
                .put("count", 2)
                .put("hasMore", false)
                .put("truncated", false)
                .put("items", Json.arr().add(photoItem("DCIM/Camera")));
    }

    private static Json album(String id, String name, long count, long bytes, String path) {
        Json encoded = Json.obj().put("id", id).put("name", name).put("count", count).put("bytes", bytes);
        if (path != null) {
            encoded.put("path", path);
        }
        return encoded;
    }

    private static Json video() {
        return Json.obj()
                .put("path", "/storage/emulated/0/DCIM/Camera/b.mp4")
                .put("name", "b.mp4")
                .put("kind", "video")
                .put("bytes", 2048)
                .put("modified", 1_700_000_000_000L)
                .put("album", "dir/DCIM/Camera")
                .put("duration", 7500);
    }

    private static Json photoItem(String album) {
        return Json.obj()
                .put("path", "/storage/emulated/0/DCIM/Camera/a.jpg")
                .put("name", "a.jpg")
                .put("kind", "photo")
                .put("bytes", 1048)
                .put("modified", 1_700_000_000_000L)
                .put("album", album);
    }

    private static List<String> ids(Json payload) {
        List<String> names = new ArrayList<>();
        for (Json album : payload.get("albums").array()) {
            names.add(album.get("id").string());
        }
        return names;
    }

    private static List<GalleryContract.Raw> sampleRows() {
        return List.of(
                row(2L, 1_700_000_000L, 2048L, "DCIM/Camera", "b.mp4", "相机", 3, "video/mp4", 7500L),
                row(1L, 1_700_000_000L, 1048L, "DCIM/Camera", "a.jpg", "相机", 1, "image/jpeg", null));
    }

    private static List<GalleryContract.Raw> aliasRows() {
        return List.of(
                row(3L, 30L, 3L, "all", "x.jpg", "全部照片", 1, "image/jpeg", null),
                row(2L, 20L, 2L, "", "root.jpg", null, 1, "image/jpeg", null),
                row(1L, 10L, 1L, "DCIM/Camera", "a.jpg", null, 1, "image/jpeg", null));
    }

    private static GalleryContract.Raw row(long id, long seconds, long bytes, String relative, String display, String bucket,
                                           int mediaType, String mime, Long duration) {
        return new GalleryContract.Raw(id, seconds, bytes, null, relative, display, bucket, mediaType, mime, duration, false, false);
    }

    private static boolean sameRows(List<GalleryContract.Raw> before, List<GalleryContract.Raw> after) {
        if (before.size() != after.size()) {
            return false;
        }
        for (int index = 0; index < before.size(); index++) {
            GalleryContract.Raw left = before.get(index);
            GalleryContract.Raw right = after.get(index);
            if (left.id() != right.id() || left.bytes() != right.bytes() || !left.display().equals(right.display())) {
                return false;
            }
        }
        return true;
    }

    private static int libraryScans(Harness harness) {
        return harness.library.scans;
    }

    private static void must(GalleryContract.Code code, Thunk thunk) {
        try {
            thunk.run();
        } catch (GalleryContract.Fault error) {
            if (error.code == code) {
                return;
            }
            throw new AssertionError(error.code + " expected " + code);
        } catch (RuntimeException error) {
            throw new AssertionError(error);
        }
        throw new AssertionError("expected " + code);
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private interface Thunk { void run(); }

    private static final class Clock implements LongSupplier {
        long nanos;

        public long getAsLong() {
            return nanos;
        }
    }

    private static final class Budget implements GalleryContract.Budget {
        int claims;

        public long deadlineNanos() {
            return 0L;
        }

        public void check() {}

        public void claimSuccess() {
            claims++;
        }

        public GalleryContract.Registration onCancel(Runnable action) {
            return () -> { };
        }
    }

    private static final class Harness {
        final Library library;
        final Clock clock = new Clock();
        final Budget budget = new Budget();
        final GallerySession session;

        Harness(Library library, java.util.function.Supplier<String> snapshots) {
            this.library = library;
            this.session = new GallerySession(library, clock, snapshots);
        }

        GalleryWire wire(GalleryContract.Mode mode, ToLongFunction<Json> envelopeBytes) {
            return new GalleryWire(session, envelopeBytes, mode);
        }
    }

    private static final class Library implements GalleryContract.Source {
        final List<GalleryContract.Raw> rows;
        final Map<Long, GalleryContract.Raw> byId = new HashMap<>();
        int scans;
        int reads;

        Library(List<GalleryContract.Raw> rows) {
            this.rows = new ArrayList<>(rows);
            for (GalleryContract.Raw row : rows) {
                byId.put(row.id(), row);
            }
        }

        public GalleryContract.Scope scope(Path home) {
            return new GalleryContract.Scope(home, "external_primary", "readable");
        }

        public void scan(GalleryContract.Scope scope, GalleryContract.Budget budget, GalleryContract.Sink sink) {
            scans++;
            for (GalleryContract.Raw row : rows) {
                sink.accept(row);
            }
        }

        public void read(GalleryContract.Scope scope, List<Long> ids, GalleryContract.Budget budget, GalleryContract.Sink sink) {
            reads++;
            for (Long id : ids) {
                GalleryContract.Raw raw = byId.get(id);
                if (raw != null) {
                    sink.accept(raw);
                }
            }
        }
    }
}
