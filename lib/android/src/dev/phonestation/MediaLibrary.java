package dev.phonestation;

import dev.phonestation.link.LinkFlow;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.function.Supplier;
import java.util.function.ToLongFunction;
import java.util.zip.CRC32;
import java.util.zip.Deflater;

/** 照片和视频。手机从 MediaStore 按页读取；没有图库时测试夹具才扫描目录。不进入 Android/data、Android/obb 和回收站。 */
final class MediaLibrary {
    static final int MAX_EDGE = 160;
    static final int MAX_ITEMS = 200;
    static final int MAX_VISITS = 20000;
    /** Later pages in one visit reuse the library snapshot. A refresh drops it. */
    static final long SNAPSHOT_MS = 10 * 60 * 1000L;
    private static final byte[] PNG_MAGIC = new byte[] {(byte) 137, 80, 78, 71, 13, 10, 26, 10};

    interface Thumbnailer {
        byte[] thumbnail(Path file) throws IOException;
    }

    /** Bytes already cached by the platform. A non-empty result skips the original-file decoder. */
    interface ThumbSource {
        byte[] thumbnail(Path file) throws IOException;
    }

    interface Index {
        Scan collect(Path home);
    }

    /** One album summary, or one page. A null result means the gallery could not be read. */
    interface Library {
        Json albums(Path home);

        Json items(Path home, String album, int offset, int limit);
    }

    static volatile Index index;
    static volatile Library library;
    /** New gallery session. The shared default needs one; a missing session is unavailable and does not use the old reader. */
    static volatile GalleryContract.Reader session;
    /** Production reads use the shared index. A test may select LEGACY_ONLY or OPT_IN. Version 2 is refused only while a test sets LEGACY_ONLY. */
    static volatile GalleryContract.Mode toolMode = GalleryContract.Mode.SHARED;
    /** Fixture tests walk directories. The phone turns this off so a missing library cannot scan shared storage. */
    static volatile boolean directoryWalk = true;
    static volatile Thumbnailer thumbnailer;
    static volatile Thumbnailer jpegThumbnailer;
    /** Platform thumbnail cache. A list page does not embed it; one thumbnail is read on its own. */
    static volatile ThumbSource systemThumbnails;
    /** Original-file decoder. The page grid does not call it. */
    static volatile ThumbSource originalDecoder;
    /** Negative uses the wall clock. Tests pin a moment so the snapshot stays fresh. */
    static volatile long clockMillis = -1;
    static int scans;
    private static Scan snapshot;
    private static String snapshotHome = "";
    private static long snapshotAt = Long.MIN_VALUE;
    private static final Object libraryLock = new Object();
    private static long libraryEpoch;
    private static Json libraryAlbumsJson;
    private static String libraryHome = "";
    private static long libraryAt = Long.MIN_VALUE;
    private static final Map<String, Json> libraryPages = new LinkedHashMap<>();

    private MediaLibrary() {}

    /** Registers the page cache and the original-file decoder. The host calls this at startup. */
    static void installPageSources(ThumbSource cached, ThumbSource original) {
        systemThumbnails = cached;
        originalDecoder = original;
    }

    static Json albums(Path home) {
        return albums(home, false);
    }

    /**
     * Both gallery reads. The arguments are checked before any snapshot is dropped.
     * The production default is SHARED: both versions read the new index and do not fall back.
     * LEGACY_ONLY refuses version 2 and keeps version 1 on the old reader. OPT_IN serves version 2 only.
     */
    static Json serve(String tool, Json arguments, Path home, ToLongFunction<Json> meter) {
        boolean albums = "station_media_albums".equals(tool);
        if (!albums && !"station_media_items".equals(tool)) {
            throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
        }
        GalleryWire.Checked checked = GalleryWire.inspect(arguments, albums);
        if (checked.version == GalleryContract.Version.V2
                && toolMode != GalleryContract.Mode.OPT_IN
                && toolMode != GalleryContract.Mode.SHARED) {
            throw new GalleryContract.Fault(GalleryContract.Code.UNSUPPORTED_GALLERY_VERSION);
        }
        if (checked.version == GalleryContract.Version.V2 || toolMode == GalleryContract.Mode.SHARED) {
            if (!(session instanceof GallerySession live) || meter == null) {
                throw new GalleryContract.Fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
            }
            GalleryWire wire = new GalleryWire(live, meter, toolMode);
            GalleryContract.Budget budget = MediaPages.legacyBudget();
            return albums ? wire.albums(home, arguments, budget) : wire.items(home, arguments, budget);
        }
        if (albums) {
            return albums(home, checked.fresh);
        }
        if (checked.fresh) {
            dropSnapshot();
        }
        return items(home, checked.album, checked.offset, checked.limit, checked.includeAlbums);
    }

    /** Production entry before the link is switched. A missing session is not an empty library. */
    static Json productionAlbums(Path home) {
        if (session == null) {
            throw new GalleryContract.Fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
        }
        return albums(home, false);
    }

    static Json albums(Path home, boolean fresh) {
        if (fresh) { dropSnapshot(); }
        if (library != null || !directoryWalk) {
            return libraryAlbums(home);
        }
        return albumResult(home, collect(home));
    }

    private static Json albumResult(Path home, Scan scan) {
        Map<String, Album> albums = new LinkedHashMap<>();
        albums.put("all", new Album("all", "全部", ""));
        for (Item item : scan.items) {
            albums.get("all").add(item.bytes);
            Album album = albums.computeIfAbsent(item.album, key -> new Album(key, albumLeaf(key), key));
            album.add(item.bytes);
        }
        Json rows = Json.arr();
        for (Album album : albums.values()) {
            rows.add(album.json(home));
        }
        return Json.obj().put("albums", rows).put("truncated", scan.truncated);
    }

    static Json items(Path home, String album) {
        return items(home, album, 0, MAX_ITEMS, false);
    }

    static Json items(Path home, String album, int offset, int limit, boolean includeAlbums) {
        if (MediaPages.onWorker()) {
            return itemsBody(home, album, offset, limit, includeAlbums);
        }
        try {
            return MediaPages.call(MediaPages.legacyBudget(), () -> itemsBody(home, album, offset, limit, includeAlbums));
        } catch (GalleryContract.Fault fault) {
            throw new FileFailure("照片页没有完成");
        }
    }

    private static Json itemsBody(Path home, String album, int offset, int limit, boolean includeAlbums) {
        if (offset < 0 || limit < 1 || limit > MAX_ITEMS) { throw new FileFailure("分页范围无效"); }
        String selected = album == null ? "all" : album;
        if (selected.contains("..") || privateRelative(selected)) {
            throw new FileFailure("这个相册不能浏览");
        }
        if (library != null || !directoryWalk) {
            return libraryItems(home, selected, offset, limit, includeAlbums);
        }
        Scan scan = collect(home);
        scan.items.sort(Comparator.comparingLong((Item item) -> item.modified).reversed().thenComparing(item -> item.path.toString()));
        Json rows = Json.arr();
        int matched = 0;
        for (Item item : scan.items) {
            if (!"all".equals(selected) && !selected.equals(item.album)) {
                continue;
            }
            matched++;
            if (matched <= offset || rows.array().size() >= limit) {
                continue;
            }
            rows.add(item.json());
        }
        Json result = Json.obj().put("album", selected).put("items", rows).put("count", matched)
                .put("offset", offset).put("hasMore", (long) offset + rows.array().size() < matched)
                .put("truncated", scan.truncated || matched > (long) offset + limit);
        if (includeAlbums) { result.put("albums", albumResult(home, scan).get("albums")); }
        return bound(result);
    }

    /** System cache only. A missing thumbnail stays empty so the page does not decode the original. */
    static Json pageThumbnail(Path file) {
        ThumbSource system = systemThumbnails;
        if (system != null) {
            try {
                byte[] cached = system.thumbnail(file);
                if (cached != null && cached.length > 0) {
                    return thumbJson(cached, "system");
                }
            } catch (IOException ignored) {
                return Json.obj().put("decoded", false);
            }
        }
        return Json.obj().put("decoded", false);
    }

    private static Json thumbJson(byte[] bytes, String source) {
        return Json.obj()
                .put("mime", "image/jpeg")
                .put("decoded", true)
                .put("source", source)
                .put("base64", Base64.getEncoder().encodeToString(bytes));
    }

    static void dropSnapshot() {
        GalleryContract.Reader reader;
        synchronized (libraryLock) {
            libraryEpoch++;
            snapshot = null;
            snapshotHome = "";
            snapshotAt = Long.MIN_VALUE;
            libraryAlbumsJson = null;
            libraryHome = "";
            libraryAt = Long.MIN_VALUE;
            libraryPages.clear();
            reader = session;
        }
        if (reader != null) {
            reader.invalidate(GalleryContract.Reason.FILE_CHANGE);
        }
    }

    private static Json libraryAlbums(Path home) {
        long seen;
        boolean walk;
        Library source;
        synchronized (libraryLock) {
            seen = libraryEpoch;
            walk = directoryWalk;
            source = library;
            long at = now();
            if (libraryAlbumsJson != null && viewMatches(home, at, walk, source)) {
                return libraryAlbumsJson;
            }
        }
        Json result = askLibrary(home, null, 0, 0, true);
        synchronized (libraryLock) {
            if (!cacheable(seen, home, walk, source)) {
                MediaPages.abandon();
                return result;
            }
            rememberLibrary(home, now());
            libraryAlbumsJson = result;
            return result;
        }
    }

    private static Json libraryItems(Path home, String album, int offset, int limit, boolean includeAlbums) {
        long seen;
        boolean walk;
        Library source;
        String key = home + "\0" + album + "\0" + offset + "\0" + limit;
        Json cached;
        synchronized (libraryLock) {
            seen = libraryEpoch;
            walk = directoryWalk;
            source = library;
            long at = now();
            cached = viewMatches(home, at, walk, source) ? libraryPages.get(key) : null;
        }
        if (cached != null) {
            return bound(present(cached, home, includeAlbums));
        }
        Json page = bound(withoutThumbnails(askLibrary(home, album, offset, limit, false)));
        synchronized (libraryLock) {
            if (cacheable(seen, home, walk, source)) {
                rememberLibrary(home, now());
                libraryPages.put(key, page);
            } else {
                MediaPages.abandon();
            }
        }
        return bound(present(page, home, includeAlbums));
    }

    private static boolean viewMatches(Path home, long at, boolean walk, Library source) {
        return walk == directoryWalk && source == library && libraryFresh(home, at);
    }

    private static boolean cacheable(long seen, Path home, boolean walk, Library source) {
        if (seen != libraryEpoch || walk != directoryWalk || source != library || !MediaPages.accepting()) {
            return false;
        }
        return libraryHome.isEmpty() || libraryHome.equals(home.toString());
    }

    private static Json askLibrary(Path home, String album, int offset, int limit, boolean albums) {
        Library current = library;
        if (current == null) {
            throw new FileFailure("系统图库暂时读不出来。");
        }
        try {
            Json result = albums ? current.albums(home) : current.items(home, album, offset, limit);
            if (result == null) {
                throw new FileFailure("系统图库暂时读不出来。");
            }
            return result;
        } catch (FileFailure error) {
            throw error;
        } catch (RuntimeException error) {
            throw new FileFailure(CallFailure.text(error));
        }
    }

    private static boolean libraryFresh(Path home, long at) {
        return home.toString().equals(libraryHome) && at >= libraryAt && at - libraryAt < SNAPSHOT_MS;
    }

    private static void rememberLibrary(Path home, long at) {
        String id = home.toString();
        if (!id.equals(libraryHome)) {
            libraryPages.clear();
            libraryAlbumsJson = null;
        }
        libraryHome = id;
        libraryAt = at;
    }

    /** A list row is metadata. A thumbnail that rode along is dropped before the page is cached. */
    private static Json withoutThumbnails(Json page) {
        if (page == null || !page.isObject()) {
            return page;
        }
        Json items = page.get("items");
        if (items == null || !items.isArray()) {
            return page;
        }
        boolean embedded = false;
        for (Json row : items.array()) {
            if (row.isObject() && row.get("thumbnail") != null) {
                embedded = true;
                break;
            }
        }
        if (!embedded) {
            return page;
        }
        Json rows = Json.arr();
        for (Json row : items.array()) {
            rows.add(copyWithout(row, "thumbnail"));
        }
        Json copy = Json.obj();
        for (String key : page.keys()) {
            copy.put(key, "items".equals(key) ? rows : page.get(key));
        }
        return copy;
    }

    private static Json copyWithout(Json row, String drop) {
        if (!row.isObject() || row.get(drop) == null) {
            return row;
        }
        Json copy = Json.obj();
        for (String key : row.keys()) {
            if (!drop.equals(key)) {
                copy.put(key, row.get(key));
            }
        }
        return copy;
    }

    /**
     * The link wraps this JSON as base64 inside one result message.
     * A page that would exceed that frame is refused here, as Chinese, before it is written.
     */
    static Json bound(Json page) {
        byte[] body = page.emit().getBytes(StandardCharsets.UTF_8);
        if (framedResultBytes(body) > LinkFlow.MAX_MESSAGE) {
            throw new FileFailure("这一页太大，读不出来。");
        }
        return page;
    }

    /** Bytes of {@code {"type":"result","op":"<32 hex>","state":"complete","result":"<base64>"}}. */
    static int framedResultBytes(byte[] body) {
        int base64 = ((body.length + 2) / 3) * 4;
        return 88 + base64;
    }

    private static Json present(Json page, Path home, boolean includeAlbums) {
        Json copy = Json.obj();
        for (String key : page.keys()) {
            if (!"albums".equals(key)) {
                copy.put(key, page.get(key));
            }
        }
        if (includeAlbums) {
            Json albums = libraryAlbums(home).get("albums");
            if (albums != null) {
                copy.put("albums", albums);
            }
        }
        return copy;
    }

    static long now() {
        return clockMillis >= 0 ? clockMillis : System.currentTimeMillis();
    }

    static Json thumbnail(Path home, String input) {
        Item item = requireMedia(home, input);
        byte[] png = null;
        boolean decoded = false;
        Thumbnailer current = thumbnailer;
        if (current != null) {
            try {
                png = current.thumbnail(item.path);
                decoded = png != null && png.length >= 8;
            } catch (IOException error) {
                png = null;
            }
        }
        if (png == null) {
            png = png(1, 1, new byte[] {0, 0, 0});
            decoded = false;
        }
        if (png.length < 8 || png[0] != PNG_MAGIC[0] || png[1] != PNG_MAGIC[1]) {
            throw new FileFailure("缩略图不是 PNG");
        }
        return Json.obj()
                .put("path", item.path.toString())
                .put("mime", "image/png")
                .put("decoded", decoded)
                .put("bytes", png.length)
                .put("png", Base64.getEncoder().encodeToString(png));
    }

    static Json preview(Path home, String input) {
        Item item = requireMedia(home, input);
        byte[] jpeg = null;
        try {
            if (jpegThumbnailer != null) { jpeg = jpegThumbnailer.thumbnail(item.path); }
        } catch (IOException ignored) { }
        Json result = Json.obj().put("path", item.path.toString()).put("mime", "image/jpeg").put("decoded", jpeg != null);
        if (jpeg != null) { result.put("base64", Base64.getEncoder().encodeToString(jpeg)); }
        return result;
    }

    static Json delete(FileOps files, String input) {
        requireMedia(files.home(), input);
        Json trashed = files.trashPut(input);
        dropSnapshot();
        return trashed.put("undoable", true).put("permanent", false);
    }

    private static Scan collect(Path home) {
        long at = now();
        long seen;
        boolean walk;
        synchronized (libraryLock) {
            seen = libraryEpoch;
            walk = directoryWalk;
            Scan cached = snapshot;
            if (cached != null && home.toString().equals(snapshotHome) && at >= snapshotAt && at - snapshotAt < SNAPSHOT_MS && walk == directoryWalk) {
                return cached;
            }
        }
        scans++;
        Index current = index;
        Scan scan = null;
        if (current != null) {
            scan = current.collect(home);
        }
        if (scan == null) {
            scan = new Scan();
            int[] visits = new int[1];
            walk(home, home, scan, visits);
        }
        synchronized (libraryLock) {
            if (seen != libraryEpoch || walk != directoryWalk || !MediaPages.accepting()) {
                MediaPages.abandon();
                return scan;
            }
            snapshot = scan;
            snapshotHome = home.toString();
            snapshotAt = at;
        }
        return scan;
    }

    private static void walk(Path home, Path dir, Scan scan, int[] visits) {
        if (visits[0] >= MAX_VISITS) {
            scan.truncated = true;
            return;
        }
        visits[0]++;
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(dir)) {
            for (Path child : stream) {
                if (Files.isSymbolicLink(child)) {
                    continue;
                }
                String relative = home.relativize(child).toString().replace('\\', '/');
                if (privateRelative(relative)) {
                    continue;
                }
                if (Files.isDirectory(child, LinkOption.NOFOLLOW_LINKS)) {
                    walk(home, child, scan, visits);
                } else if (Files.isRegularFile(child, LinkOption.NOFOLLOW_LINKS)) {
                    String kind = kind(child.getFileName().toString());
                    if (kind == null) {
                        continue;
                    }
                    long size = Files.size(child);
                    long modified = Files.getLastModifiedTime(child).toMillis();
                    String album = child.getParent() == null ? "" : home.relativize(child.getParent()).toString().replace('\\', '/');
                    if (".".equals(album)) {
                        album = "";
                    }
                    scan.items.add(new Item(child, kind, size, modified, album));
                }
            }
        } catch (IOException error) {
            scan.truncated = true;
        }
    }

    private static Item requireMedia(Path home, String input) {
        if (input == null || input.isEmpty() || input.contains("..")) {
            throw new FileFailure("这个文件不能浏览");
        }
        Path path = Path.of(input);
        if (!path.isAbsolute()) {
            path = home.resolve(input);
        }
        path = path.normalize();
        if (!path.startsWith(home)) {
            throw new FileFailure("这个文件不能浏览");
        }
        String relative = home.relativize(path).toString().replace('\\', '/');
        if (privateRelative(relative) || linkedComponent(home, path)) {
            throw new FileFailure("这个文件不能浏览");
        }
        String kind = path.getFileName() == null ? null : kind(path.getFileName().toString());
        if (kind == null || !Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS)) {
            throw new FileFailure("这不是照片或视频");
        }
        try {
            return new Item(path, kind, Files.size(path), Files.getLastModifiedTime(path).toMillis(), "");
        } catch (IOException error) {
            throw new FileFailure("这不是照片或视频");
        }
    }

    private static boolean linkedComponent(Path home, Path path) {
        for (Path node = path; !node.equals(home); node = node.getParent()) {
            if (Files.isSymbolicLink(node)) { return true; }
        }
        return false;
    }

    static boolean privateRelative(String relative) {
        return relative.equals("Android") || relative.startsWith("Android/")
                || relative.equals(".phonestation-trash") || relative.startsWith(".phonestation-trash/");
    }

    static String kind(String name) {
        String lower = name.toLowerCase(Locale.ROOT);
        if (lower.endsWith(".jpg") || lower.endsWith(".jpeg") || lower.endsWith(".png")
                || lower.endsWith(".gif") || lower.endsWith(".webp") || lower.endsWith(".heic") || lower.endsWith(".heif")) {
            return "photo";
        }
        if (lower.endsWith(".mp4") || lower.endsWith(".mkv") || lower.endsWith(".webm")
                || lower.endsWith(".mov") || lower.endsWith(".3gp")) {
            return "video";
        }
        return null;
    }

    static byte[] png(int width, int height, byte[] rgb) {
        if (rgb.length != width * height * 3) {
            throw new FileFailure("缩略图尺寸不对");
        }
        byte[] raw = new byte[(width * 3 + 1) * height];
        for (int y = 0; y < height; y++) {
            raw[y * (width * 3 + 1)] = 0;
            System.arraycopy(rgb, y * width * 3, raw, y * (width * 3 + 1) + 1, width * 3);
        }
        byte[] compressed = deflate(raw);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try {
            out.write(PNG_MAGIC);
            byte[] ihdr = new byte[13];
            writeInt(ihdr, 0, width);
            writeInt(ihdr, 4, height);
            ihdr[8] = 8;
            ihdr[9] = 2;
            chunk(out, "IHDR", ihdr);
            chunk(out, "IDAT", compressed);
            chunk(out, "IEND", new byte[0]);
        } catch (IOException error) {
            throw new FileFailure("缩略图不是 PNG");
        }
        return out.toByteArray();
    }

    private static byte[] deflate(byte[] raw) {
        Deflater deflater = new Deflater();
        deflater.setInput(raw);
        deflater.finish();
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buffer = new byte[1024];
        while (!deflater.finished()) {
            out.write(buffer, 0, deflater.deflate(buffer));
        }
        deflater.end();
        return out.toByteArray();
    }

    private static void chunk(ByteArrayOutputStream out, String type, byte[] data) throws IOException {
        byte[] name = type.getBytes(java.nio.charset.StandardCharsets.US_ASCII);
        writeInt(out, data.length);
        out.write(name);
        out.write(data);
        CRC32 crc = new CRC32();
        crc.update(name);
        crc.update(data);
        writeInt(out, (int) crc.getValue());
    }

    private static void writeInt(ByteArrayOutputStream out, int value) throws IOException {
        out.write((value >>> 24) & 0xff);
        out.write((value >>> 16) & 0xff);
        out.write((value >>> 8) & 0xff);
        out.write(value & 0xff);
    }

    private static void writeInt(byte[] out, int offset, int value) {
        out[offset] = (byte) ((value >>> 24) & 0xff);
        out[offset + 1] = (byte) ((value >>> 16) & 0xff);
        out[offset + 2] = (byte) ((value >>> 8) & 0xff);
        out[offset + 3] = (byte) (value & 0xff);
    }

    static String albumLeaf(String relative) {
        int slash = relative.lastIndexOf('/');
        String name = slash < 0 ? relative : relative.substring(slash + 1);
        if ("Camera".equals(name)) {
            return "相机";
        }
        if ("Screenshots".equals(name)) {
            return "截图";
        }
        return name.isEmpty() ? "全部" : name;
    }

    static final class Scan {
        final List<Item> items = new ArrayList<>();
        boolean truncated;
    }

    static final class Item {
        private final Path path;
        private final String kind;
        private final long bytes;
        private final long modified;
        private final String album;
        private final long duration;

        Item(Path path, String kind, long bytes, long modified, String album) {
            this(path, kind, bytes, modified, album, 0);
        }

        Item(Path path, String kind, long bytes, long modified, String album, long duration) {
            this.path = path;
            this.kind = kind;
            this.bytes = bytes;
            this.modified = modified;
            this.album = album;
            this.duration = Math.max(0, duration);
        }

        private Json json() {
            Json row = Json.obj().put("path", path.toString()).put("name", path.getFileName().toString())
                    .put("kind", kind).put("bytes", bytes).put("modified", modified).put("album", album);
            if (duration > 0) { row.put("duration", duration); }
            return row;
        }
    }

    private static final class Album {
        private final String id;
        private final String name;
        private final String relative;
        private int count;
        private long bytes;

        private Album(String id, String name, String relative) {
            this.id = id;
            this.name = name;
            this.relative = relative;
        }

        private void add(long size) {
            count++;
            bytes += size;
        }

        private Json json(Path home) {
            Json row = Json.obj().put("id", id).put("name", name).put("count", count).put("bytes", bytes);
            if (!relative.isEmpty()) {
                row.put("path", home.resolve(relative).toString());
            }
            return row;
        }
    }

    /** Permission signature shared by the old library and the gallery source. */
    static final class Access {
        enum Kind { MANAGE_ALL, MEDIA_READ, LEGACY_STORAGE, DENIED }

        private Access() {}

        static Kind classify(int sdk, boolean manageAll, boolean images, boolean video, boolean legacy) {
            if (sdk >= 30 && manageAll) {
                return Kind.MANAGE_ALL;
            }
            if (sdk >= 33 && images && video) {
                return Kind.MEDIA_READ;
            }
            if (sdk >= 33) {
                return Kind.DENIED;
            }
            if (legacy) {
                return Kind.LEGACY_STORAGE;
            }
            return Kind.DENIED;
        }

        static boolean allows(Kind kind) {
            return kind != null && kind != Kind.DENIED;
        }

        static String visibility(Kind kind) {
            if (kind == Kind.MANAGE_ALL) {
                return "manage";
            }
            if (kind == Kind.MEDIA_READ) {
                return "media";
            }
            if (kind == Kind.LEGACY_STORAGE) {
                return "legacy";
            }
            return null;
        }
    }

    /** Columns and filters for one MediaStore generation. Duration is optional and refill-only. */
    static final class Projection {
        private Projection() {}

        static String selection(int sdk) {
            String media = "media_type IN (1,3)";
            if (sdk >= 30) {
                return media + " AND is_pending=0 AND is_trashed=0";
            }
            if (sdk >= 29) {
                return media + " AND is_pending=0";
            }
            return media;
        }

        static String[] columns(boolean refill, boolean duration, int sdk) {
            ArrayList<String> names = new ArrayList<>();
            names.add("_id");
            names.add("date_modified");
            names.add("_size");
            names.add("_data");
            names.add("relative_path");
            names.add("_display_name");
            names.add("bucket_display_name");
            names.add("media_type");
            names.add("mime_type");
            if (sdk >= 29) {
                names.add("is_pending");
            }
            if (sdk >= 30) {
                names.add("is_trashed");
            }
            if (refill && duration) {
                names.add("duration");
            }
            return names.toArray(String[]::new);
        }
    }

    /** Same application keeps the healthy session. A different one replaces it. */
    static final class Ports {
        private Object app;
        private GalleryContract.Reader session;

        GalleryContract.Reader bind(Object app, Supplier<GalleryContract.Reader> factory) {
            if (app == null || factory == null) {
                throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
            }
            if (app == this.app && session != null) {
                return session;
            }
            this.app = app;
            session = factory.get();
            return session;
        }
    }

    /** Invalidate, submit the scan, then invalidate again when the last path settles. */
    static final class Notices {
        interface Done {
            void settle(boolean ok);
        }

        interface Submit {
            void submit(List<String> paths, Done done);
        }

        void changed(List<String> paths, Submit submit, Runnable invalidate) {
            if (paths == null || paths.isEmpty()) {
                return;
            }
            if (submit == null || invalidate == null) {
                throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
            }
            invalidate.run();
            int total = paths.size();
            int[] done = new int[1];
            submit.submit(paths, ok -> {
                boolean last;
                synchronized (done) {
                    done[0]++;
                    last = done[0] == total;
                }
                if (last) {
                    invalidate.run();
                }
            });
        }
    }
}
