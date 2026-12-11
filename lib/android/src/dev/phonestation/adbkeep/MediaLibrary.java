package dev.phonestation.adbkeep;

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
import java.util.zip.CRC32;
import java.util.zip.Deflater;

/** 共享存储里的照片和视频。不进入 Android/data、Android/obb 和回收站。 */
final class MediaLibrary {
    static final int MAX_EDGE = 160;
    static final int MAX_ITEMS = 200;
    static final int MAX_VISITS = 20000;
    private static final byte[] PNG_MAGIC = new byte[] {(byte) 137, 80, 78, 71, 13, 10, 26, 10};

    interface Thumbnailer {
        byte[] png(Path file) throws IOException;
    }

    static volatile Thumbnailer thumbnailer;

    private MediaLibrary() {}

    static Json albums(Path home) {
        Scan scan = collect(home);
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
        String selected = album == null || album.isEmpty() ? "all" : album;
        if (selected.contains("..") || privateRelative(selected)) {
            throw new FileFailure("这个相册不能浏览");
        }
        Scan scan = collect(home);
        scan.items.sort(Comparator.comparingLong((Item item) -> item.modified).reversed());
        Json rows = Json.arr();
        int matched = 0;
        for (Item item : scan.items) {
            if (!"all".equals(selected) && !selected.equals(item.album)) {
                continue;
            }
            matched++;
            if (rows.array().size() >= MAX_ITEMS) {
                continue;
            }
            rows.add(item.json());
        }
        return Json.obj().put("album", selected).put("items", rows).put("count", matched)
                .put("truncated", matched > MAX_ITEMS || scan.truncated);
    }

    static Json thumbnail(Path home, String input) {
        Item item = requireMedia(home, input);
        byte[] png = null;
        boolean decoded = false;
        Thumbnailer current = thumbnailer;
        if (current != null) {
            try {
                png = current.png(item.path);
                decoded = png != null && png.length >= 8;
            } catch (IOException error) {
                png = null;
            }
        }
        if (png == null) {
            png = sample(item.path);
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

    static Json delete(FileOps files, String input) {
        requireMedia(files.home(), input);
        Json trashed = files.trashPut(input);
        return trashed.put("undoable", true).put("permanent", false);
    }

    private static Scan collect(Path home) {
        Scan scan = new Scan();
        int[] visits = new int[1];
        walk(home, home, scan, visits);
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
        if (privateRelative(relative) || Files.isSymbolicLink(path)) {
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

    static boolean privateRelative(String relative) {
        return relative.equals("Android") || relative.startsWith("Android/")
                || relative.equals(".phonestation-trash") || relative.startsWith(".phonestation-trash/");
    }

    private static String kind(String name) {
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

    private static byte[] sample(Path path) {
        byte[] sample = new byte[16 * 16 * 3];
        try {
            byte[] data = Files.readAllBytes(path);
            if (data.length > 4096) {
                byte[] head = new byte[4096];
                System.arraycopy(data, 0, head, 0, 4096);
                data = head;
            }
            if (data.length == 0) {
                data = new byte[] {0};
            }
            for (int i = 0; i < sample.length; i++) {
                sample[i] = data[i % data.length];
            }
        } catch (IOException error) {
            throw new FileFailure("读不了缩略图");
        }
        return png(16, 16, sample);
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

    private static final class Scan {
        private final List<Item> items = new ArrayList<>();
        private boolean truncated;
    }

    private static final class Item {
        private final Path path;
        private final String kind;
        private final long bytes;
        private final long modified;
        private final String album;

        private Item(Path path, String kind, long bytes, long modified, String album) {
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
