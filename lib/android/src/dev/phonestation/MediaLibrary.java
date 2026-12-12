package dev.phonestation;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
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
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.zip.CRC32;
import java.util.zip.Deflater;

/** 共享存储里的照片和视频。不进入 Android/data、Android/obb 和回收站。 */
final class MediaLibrary {
    static final int MAX_EDGE = 160;
    static final int MAX_ITEMS = 200;
    static final int MAX_VISITS = 20000;
    /** A repeat page inside this window reuses the previous library snapshot. */
    static final long SNAPSHOT_MS = 4_000;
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

    static volatile Index index;
    static volatile Thumbnailer thumbnailer;
    static volatile Thumbnailer jpegThumbnailer;
    /** Platform thumbnail cache. A non-empty result is the page thumbnail. */
    static volatile ThumbSource systemThumbnails;
    /** Original-file decoder used only when the system thumbnail is missing. */
    static volatile ThumbSource originalDecoder;
    /** Negative uses the wall clock. Tests pin a moment so the snapshot stays fresh. */
    static volatile long clockMillis = -1;
    static int scans;
    private static Scan snapshot;
    private static String snapshotHome = "";
    private static long snapshotAt = Long.MIN_VALUE;

    /** Page thumbnails run here, not on the link read loop and not under the file lock. */
    static final ExecutorService pageExecutor = Executors.newSingleThreadExecutor(runnable -> {
        Thread thread = new Thread(runnable, "media-page");
        thread.setDaemon(true);
        return thread;
    });


    private MediaLibrary() {}

    /** Registers the page cache and the original-file decoder. The host calls this at startup. */
    static void installPageSources(ThumbSource cached, ThumbSource original) {
        systemThumbnails = cached;
        originalDecoder = original;
    }

    static Json albums(Path home) {
        return albumResult(home, collect(home));
    }

    private static Json albumResult(Path home, Scan scan) {
        Map<String, Album> albums = new LinkedHashMap<>();
        albums.put("all", new Album("all", "全部", ""));
        for (Item item : scan.items) {
            albums.get("all").add(item.bytes);
            Album album = albums.computeIfAbsent(item.album, key -> new Album(key, leaf(key), key));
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
        if ("media-page".equals(Thread.currentThread().getName())) {
            return itemsBody(home, album, offset, limit, includeAlbums);
        }
        try {
            return pageExecutor.submit(() -> itemsBody(home, album, offset, limit, includeAlbums)).get();
        } catch (ExecutionException error) {
            Throwable cause = error.getCause();
            if (cause instanceof FileFailure failure) { throw failure; }
            if (cause instanceof RuntimeException runtime) { throw runtime; }
            throw new FileFailure("照片页没有完成");
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            throw new FileFailure("照片页没有完成");
        }
    }

    private static Json itemsBody(Path home, String album, int offset, int limit, boolean includeAlbums) {
        if (offset < 0 || limit < 1 || limit > MAX_ITEMS) { throw new FileFailure("分页范围无效"); }
        String selected = album == null ? "all" : album;
        if (selected.contains("..") || privateRelative(selected)) {
            throw new FileFailure("这个相册不能浏览");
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
            Json row = item.json();
            row.put("thumbnail", pageThumbnail(item.path));
            rows.add(row);
        }
        Json result = Json.obj().put("album", selected).put("items", rows).put("count", matched)
                .put("offset", offset).put("hasMore", (long) offset + rows.array().size() < matched)
                .put("truncated", scan.truncated || matched > (long) offset + limit);
        if (includeAlbums) { result.put("albums", albumResult(home, scan).get("albums")); }
        return result;
    }

    /** System cache first. The original file is decoded only when that cache is empty. */
    static Json pageThumbnail(Path file) {
        ThumbSource system = systemThumbnails;
        if (system != null) {
            try {
                byte[] cached = system.thumbnail(file);
                if (cached != null && cached.length > 0) {
                    return thumbJson(cached, "system");
                }
            } catch (IOException ignored) {
                // Fall through to the original-file decoder.
            }
        }
        if (originalDecoder != null) {
            try {
                byte[] decoded = originalDecoder.thumbnail(file);
                if (decoded != null && decoded.length > 0) { return thumbJson(decoded, "file"); }
            } catch (IOException ignored) {
                return Json.obj().put("decoded", false);
            }
        }
        Thumbnailer jpeg = jpegThumbnailer;
        if (jpeg == null) {
            return Json.obj().put("decoded", false);
        }
        try {
            byte[] decoded = jpeg.thumbnail(file);
            if (decoded == null || decoded.length == 0) {
                return Json.obj().put("decoded", false);
            }
            return thumbJson(decoded, "file");
        } catch (IOException error) {
            return Json.obj().put("decoded", false);
        }
    }

    private static Json thumbJson(byte[] bytes, String source) {
        return Json.obj()
                .put("mime", "image/jpeg")
                .put("decoded", true)
                .put("source", source)
                .put("base64", Base64.getEncoder().encodeToString(bytes));
    }

    static void dropSnapshot() {
        snapshot = null;
        snapshotHome = "";
        snapshotAt = Long.MIN_VALUE;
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
        Scan cached = snapshot;
        if (cached != null && home.toString().equals(snapshotHome) && at >= snapshotAt && at - snapshotAt < SNAPSHOT_MS) {
            return cached;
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
        snapshot = scan;
        snapshotHome = home.toString();
        snapshotAt = at;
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

    private static String leaf(String relative) {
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

        Item(Path path, String kind, long bytes, long modified, String album) {
            this.path = path;
            this.kind = kind;
            this.bytes = bytes;
            this.modified = modified;
            this.album = album;
        }

        private Json json() {
            return Json.obj().put("path", path.toString()).put("name", path.getFileName().toString())
                    .put("kind", kind).put("bytes", bytes).put("modified", modified).put("album", album);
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
}
