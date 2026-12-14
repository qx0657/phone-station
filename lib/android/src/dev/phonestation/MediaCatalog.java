package dev.phonestation;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/** Album summaries and one page of photos and videos. Callers supply the rows; this class does not touch storage. */
final class MediaCatalog {
    static final class Row {
        final String path;
        final String albumId;
        final String albumName;
        final String kind;
        final long bytes;
        final long modified;
        final long duration;

        Row(String path, String albumId, String albumName, String kind, long bytes, long modified, long duration) {
            this.path = path;
            this.albumId = albumId;
            this.albumName = albumName;
            this.kind = kind;
            this.bytes = bytes;
            this.modified = modified;
            this.duration = Math.max(0, duration);
        }
    }

    static final class Album {
        final String id;
        final String name;
        final int count;
        final long bytes;

        Album(String id, String name, int count, long bytes) {
            this.id = id == null ? "" : id;
            this.name = name == null ? "" : name;
            this.count = count;
            this.bytes = bytes;
        }
    }

    private MediaCatalog() {}

    static String kindOf(int mediaType, String mime) {
        if (mediaType == 3 || (mime != null && mime.toLowerCase(Locale.ROOT).startsWith("video/"))) {
            return "video";
        }
        return "photo";
    }

    static String albumId(String relative) {
        if (relative == null) {
            return "";
        }
        String id = relative.replace('\\', '/').trim();
        while (id.startsWith("/")) {
            id = id.substring(1);
        }
        while (id.endsWith("/")) {
            id = id.substring(0, id.length() - 1);
        }
        return ".".equals(id) ? "" : id;
    }

    /** A MediaStore bucket name wins. Camera, screenshots, and WeChat are merged on the Mac. */
    static String albumName(String albumId, String bucketName) {
        if (bucketName != null && !bucketName.isBlank()) {
            return bucketName.trim();
        }
        String leaf = MediaLibrary.albumLeaf(albumId == null ? "" : albumId);
        if (leaf.isEmpty() || "全部".equals(leaf)) {
            return "手机存储";
        }
        return leaf;
    }

    static Json summarize(Path home, List<Row> rows, boolean truncated) {
        Map<String, int[]> counts = new LinkedHashMap<>();
        Map<String, Long> bytes = new LinkedHashMap<>();
        Map<String, String> names = new LinkedHashMap<>();
        if (rows != null) {
            for (Row row : rows) {
                if (hidden(home, row)) {
                    continue;
                }
                String id = albumId(row.albumId);
                if ("all".equals(id)) {
                    continue;
                }
                counts.computeIfAbsent(id, key -> new int[1])[0]++;
                bytes.merge(id, row.bytes, Long::sum);
                names.putIfAbsent(id, albumName(id, row.albumName));
            }
        }
        List<Album> albums = new ArrayList<>();
        for (Map.Entry<String, int[]> entry : counts.entrySet()) {
            albums.add(new Album(entry.getKey(), names.get(entry.getKey()), entry.getValue()[0], bytes.get(entry.getKey())));
        }
        return summaries(home, albums, truncated);
    }

    static Json summaries(Path home, List<Album> albums, boolean truncated) {
        int total = 0;
        long totalBytes = 0;
        List<Album> visible = new ArrayList<>();
        if (albums != null) {
            for (Album album : albums) {
                if (album == null || album.count <= 0 || "all".equals(album.id)) {
                    continue;
                }
                total += album.count;
                totalBytes += album.bytes;
                visible.add(album);
            }
        }
        Json rows = Json.arr();
        rows.add(albumJson(home, "all", "全部", total, totalBytes));
        for (Album album : visible) {
            rows.add(albumJson(home, album.id, album.name, album.count, album.bytes));
        }
        return Json.obj().put("albums", rows).put("truncated", truncated);
    }

    static Json select(Path home, List<Row> rows, String album, int offset, int limit) {
        String selected = album == null || album.isEmpty() ? "all" : album;
        List<Row> matched = new ArrayList<>();
        if (rows != null) {
            for (Row row : rows) {
                if (hidden(home, row)) {
                    continue;
                }
                if (!"all".equals(selected) && !selected.equals(albumId(row.albumId))) {
                    continue;
                }
                matched.add(row);
            }
        }
        matched.sort(Comparator.comparingLong((Row row) -> row.modified).reversed().thenComparing(row -> row.path == null ? "" : row.path));
        int from = Math.min(Math.max(offset, 0), matched.size());
        int to = Math.min(matched.size(), from + Math.max(limit, 0));
        return page(selected, matched.subList(from, to), matched.size(), offset, to < matched.size(), false);
    }

    static Json page(String album, List<Row> rows, int total, int offset, boolean hasMore, boolean truncated) {
        Json items = Json.arr();
        if (rows != null) {
            for (Row row : rows) {
                if (row != null) {
                    items.add(item(row));
                }
            }
        }
        return Json.obj()
                .put("album", album == null || album.isEmpty() ? "all" : album)
                .put("items", items)
                .put("count", total)
                .put("offset", offset)
                .put("hasMore", hasMore)
                .put("truncated", truncated);
    }

    private static boolean hidden(Path home, Row row) {
        if (row == null || row.path == null || row.path.isBlank() || home == null) {
            return true;
        }
        Path path = Path.of(row.path).normalize();
        if (!path.startsWith(home) || path.equals(home)) {
            return true;
        }
        String relative = home.relativize(path).toString().replace('\\', '/');
        String id = albumId(row.albumId);
        return MediaLibrary.privateRelative(relative) || MediaLibrary.privateRelative(id);
    }

    private static Json item(Row row) {
        Path path = Path.of(row.path);
        String name = path.getFileName() == null ? row.path : path.getFileName().toString();
        Json json = Json.obj()
                .put("path", row.path)
                .put("name", name)
                .put("kind", "video".equals(row.kind) ? "video" : "photo")
                .put("bytes", Math.max(0, row.bytes))
                .put("modified", row.modified)
                .put("album", albumId(row.albumId));
        if (row.duration > 0) {
            json.put("duration", row.duration);
        }
        return json;
    }

    private static Json albumJson(Path home, String id, String name, int count, long bytes) {
        Json row = Json.obj().put("id", id).put("name", name).put("count", count).put("bytes", bytes);
        if (home != null && id != null && !id.isEmpty() && !"all".equals(id)) {
            row.put("path", home.resolve(id).toString());
        }
        return row;
    }
}
