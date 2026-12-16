package dev.phonestation;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/** 只读存储分布。不返回 Android/data、Android/obb 和回收站里面的路径。 */
final class StorageScan {
    static volatile long largeBytes = 50L * 1024 * 1024;
    static volatile long longVideoBytes = 100L * 1024 * 1024;
    static volatile long apkAgeMs = 30L * 24 * 3600 * 1000;
    static volatile long nowOverride = -1;
    static final int MAX_ITEMS = 20;
    /** 大文件和旧安装包要能一次处理一整类。20 条不够用，仍不走进私有目录去凑数。 */
    static final int LISTED_FILES = 200;
    static final int MAX_VISITS = 20000;
    static final int MAX_HASH_BYTES = 8 * 1024 * 1024;

    private StorageScan() {}

    static Json scan(Path home, Path ownCache) {
        if (largeBytes < 1 || longVideoBytes < 1 || apkAgeMs < 1) {
            throw new FileFailure("扫描阈值无效");
        }
        File homeFile = home.toFile();
        long total = homeFile.getTotalSpace();
        long free = homeFile.getUsableSpace();
        if (total <= 0) {
            throw new FileFailure("读不了剩余空间");
        }
        Tally tally = new Tally(home, ownCache);
        tally.walk(home, false, "");
        tally.addOwnCache();
        return tally.emit(free, total);
    }

    static long now() {
        return nowOverride >= 0 ? nowOverride : System.currentTimeMillis();
    }

    private static final class Tally {
        private final Path home;
        private final Path ownCache;
        private final long[] bytes = new long[7];
        private final int[] files = new int[7];
        private boolean appsReadable = true;
        private boolean truncated;
        private int visits;
        private long remainingHashBytes = 128L * 1024 * 1024;
        private final List<Item> large = new ArrayList<>();
        private final List<Item> apks = new ArrayList<>();
        private final List<Item> videos = new ArrayList<>();
        private final Map<Long, List<Path>> sameSize = new LinkedHashMap<>();
        private long ownCacheBytes;
        private int ownCacheFiles;
        private boolean ownCacheInside;
        private long dataBytes;
        private long obbBytes;

        private Tally(Path home, Path ownCache) {
            this.home = home;
            this.ownCache = ownCache;
            this.ownCacheInside = ownCache != null && ownCache.startsWith(home);
        }

        private void walk(Path dir, boolean silent, String silentKind) {
            if (visits >= MAX_VISITS) {
                truncated = true;
                return;
            }
            try (DirectoryStream<Path> stream = Files.newDirectoryStream(dir)) {
                for (Path child : stream) {
                    if (++visits >= MAX_VISITS) {
                        truncated = true;
                        return;
                    }
                    if (Files.isSymbolicLink(child)) {
                        continue;
                    }
                    if (Files.isDirectory(child, LinkOption.NOFOLLOW_LINKS)) {
                        String relative = relative(child);
                        String privateKind = privateKind(relative);
                        boolean nextSilent = silent || privateKind != null || trashTree(relative);
                        String kind = privateKind != null ? privateKind : trashTree(relative) ? "trash" : silentKind;
                        walk(child, nextSilent, kind);
                    } else if (Files.isRegularFile(child, LinkOption.NOFOLLOW_LINKS)) {
                        long size = Files.size(child);
                        if (silent) {
                            addSilent(silentKind, size);
                        } else if (insideOwnCache(child)) {
                            ownCacheBytes += size;
                            ownCacheFiles++;
                        } else {
                            classify(child, size);
                        }
                    }
                }
            } catch (IOException error) {
                if (silent && ("data".equals(silentKind) || "obb".equals(silentKind))) {
                    appsReadable = false;
                }
                truncated = true;
            }
        }

        private void addOwnCache() {
            if (ownCache == null || ownCacheInside) {
                add(5, ownCacheBytes, ownCacheFiles);
                return;
            }
            ownCacheBytes = 0;
            ownCacheFiles = 0;
            if (!Files.isDirectory(ownCache, LinkOption.NOFOLLOW_LINKS) || Files.isSymbolicLink(ownCache)) {
                return;
            }
            measureCache(ownCache);
            add(5, ownCacheBytes, ownCacheFiles);
        }

        private void measureCache(Path dir) {
            if (visits >= MAX_VISITS) {
                truncated = true;
                return;
            }
            visits++;
            try (DirectoryStream<Path> stream = Files.newDirectoryStream(dir)) {
                for (Path child : stream) {
                    if (Files.isSymbolicLink(child)) {
                        continue;
                    }
                    if (Files.isDirectory(child, LinkOption.NOFOLLOW_LINKS)) {
                        measureCache(child);
                    } else if (Files.isRegularFile(child, LinkOption.NOFOLLOW_LINKS)) {
                        ownCacheBytes += Files.size(child);
                        ownCacheFiles++;
                    }
                }
            } catch (IOException error) {
                truncated = true;
            }
        }

        private void classify(Path path, long size) {
            int kind = kind(path.getFileName().toString());
            add(kind, size, 1);
            long modified = 0;
            try {
                modified = Files.getLastModifiedTime(path).toMillis();
            } catch (IOException error) {
                modified = 0;
            }
            String name = path.getFileName().toString().toLowerCase(Locale.ROOT);
            if (size >= largeBytes) {
                large.add(new Item(path.toString(), size, "移入回收站后可以恢复"));
            }
            if (name.endsWith(".apk") && now() - modified >= apkAgeMs) {
                apks.add(new Item(path.toString(), size, "旧安装包。移入回收站后可以恢复"));
            }
            if (kind == 2 && size >= longVideoBytes) {
                videos.add(new Item(path.toString(), size, "按文件大小选出，没有读取时长。移入回收站后可以恢复"));
            }
            if (size > 0 && size <= MAX_HASH_BYTES) {
                sameSize.computeIfAbsent(size, key -> new ArrayList<>()).add(path);
            }
        }

        private void addSilent(String kind, long size) {
            if ("data".equals(kind)) {
                dataBytes += size;
                add(0, size, 1);
            } else if ("obb".equals(kind)) {
                obbBytes += size;
                add(0, size, 1);
            } else {
                add(6, size, 1);
            }
        }

        private void add(int kind, long size, int count) {
            bytes[kind] += size;
            files[kind] += count;
        }

        private Json emit(long free, long total) {
            Json categories = Json.arr();
            String[] names = {"apps", "photos", "videos", "audio", "documents", "cache", "other"};
            for (int i = 0; i < names.length; i++) {
                Json row = Json.obj().put("kind", names[i]).put("bytes", bytes[i]).put("files", files[i]);
                if (i == 0) {
                    row.put("browsable", false).put("reachable", appsReadable);
                } else {
                    row.put("browsable", true).put("reachable", true);
                }
                categories.add(row);
            }
            Json unreachable = Json.arr();
            notePrivate(unreachable, "Android/data", dataBytes);
            notePrivate(unreachable, "Android/obb", obbBytes);
            Json suggestions = Json.arr();
            suggestions.add(cacheSuggestion());
            suggestions.add(fileSuggestion("large", "大文件", large, LISTED_FILES));
            suggestions.add(fileSuggestion("apk", "旧安装包", apks, LISTED_FILES));
            suggestions.add(duplicateSuggestion());
            suggestions.add(fileSuggestion("longVideo", "较大的视频", videos, MAX_ITEMS));
            Json limits = Json.arr();
            limits.add(Json.str("不浏览 Android/data 和 Android/obb 里面的文件。"));
            limits.add(Json.str("不提供一键全清。"));
            limits.add(Json.str("缓存清理不能撤销，也不读取缓存内容。"));
            limits.add(Json.str("能撤销的删除走回收站。同一类勾选的文件可以一次移入，一项失败不取消其余项。"));
            return Json.obj()
                    .put("freeBytes", free)
                    .put("totalBytes", total)
                    .put("truncated", truncated)
                    .put("largeBytes", largeBytes)
                    .put("longVideoBytes", longVideoBytes)
                    .put("categories", categories)
                    .put("unreachable", unreachable)
                    .put("suggestions", suggestions)
                    .put("limits", limits);
        }

        private void notePrivate(Json rows, String relative, long size) {
            Path path = home.resolve(relative);
            Json row = Json.obj().put("path", path.toString()).put("browsable", false)
                    .put("reason", "内容不可浏览，只统计大小");
            if (!Files.exists(path, LinkOption.NOFOLLOW_LINKS)) {
                rows.add(row.put("exists", false).put("bytes", 0));
                return;
            }
            rows.add(row.put("exists", true).put("bytes", size).put("reachable", appsReadable));
        }

        private Json cacheSuggestion() {
            Json items = Json.arr();
            if (ownCache != null) {
                items.add(Json.obj()
                        .put("package", StorageClean.OWN)
                        .put("bytes", ownCacheBytes)
                        .put("own", true)
                        .put("undoable", false)
                        .put("impact", "只清本应用缓存，不能恢复，也不读取里面的文件"));
            }
            return Json.obj().put("kind", "cache").put("title", "缓存")
                    .put("bytes", ownCacheBytes).put("undoable", false)
                    .put("impact", "标准模式只清本应用缓存。其他应用缓存要增强模式，经 Shizuku 清缓存、不读内容，且不能恢复。")
                    .put("items", items);
        }

        private Json fileSuggestion(String kind, String title, List<Item> found, int limit) {
            found.sort(Comparator.comparingLong((Item item) -> item.bytes).reversed());
            long total = 0;
            for (Item item : found) {
                total += item.bytes;
            }
            Json items = Json.arr();
            int shown = Math.min(found.size(), limit);
            for (int i = 0; i < shown; i++) {
                Item item = found.get(i);
                items.add(Json.obj().put("path", item.path).put("bytes", item.bytes)
                        .put("undoable", true).put("impact", item.impact));
            }
            return Json.obj().put("kind", kind).put("title", title).put("bytes", total)
                    .put("count", found.size()).put("truncated", found.size() > limit)
                    .put("undoable", true).put("items", items);
        }

        private Json duplicateSuggestion() {
            Map<String, List<Path>> groups = new LinkedHashMap<>();
            Map<String, Long> sizes = new LinkedHashMap<>();
            for (Map.Entry<Long, List<Path>> bucket : sameSize.entrySet()) {
                List<Path> paths = bucket.getValue();
                if (paths.size() < 2) {
                    continue;
                }
                for (Path path : paths) {
                    if (remainingHashBytes < bucket.getKey()) { truncated = true; break; }
                    remainingHashBytes -= bucket.getKey();
                    String hash = hash(path);
                    if (hash == null) {
                        continue;
                    }
                    groups.computeIfAbsent(hash, key -> new ArrayList<>()).add(path);
                    try {
                        sizes.put(hash, Files.size(path));
                    } catch (IOException error) {
                        sizes.put(hash, 0L);
                    }
                }
            }
            Json items = Json.arr();
            long total = 0;
            int count = 0;
            for (Map.Entry<String, List<Path>> entry : groups.entrySet()) {
                if (entry.getValue().size() < 2) {
                    continue;
                }
                count++;
                long size = sizes.getOrDefault(entry.getKey(), 0L);
                long waste = size * (entry.getValue().size() - 1);
                total += waste;
                if (items.array().size() >= MAX_ITEMS) {
                    continue;
                }
                Json paths = Json.arr();
                for (Path path : entry.getValue()) {
                    if (paths.array().size() >= MAX_ITEMS) {
                        break;
                    }
                    long modified = 0;
                    try {
                        modified = Files.getLastModifiedTime(path).toMillis();
                    } catch (IOException error) {
                        modified = 0;
                    }
                    paths.add(Json.obj().put("path", path.toString()).put("modified", modified));
                }
                items.add(Json.obj().put("bytes", waste).put("fileBytes", size).put("paths", paths)
                        .put("undoable", true).put("impact", "内容相同。默认保留较新的一份，其余副本可以一次移入回收站"));
            }
            return Json.obj().put("kind", "duplicate").put("title", "重复文件").put("bytes", total)
                    .put("count", count).put("truncated", count > MAX_ITEMS)
                    .put("undoable", true).put("items", items);
        }

        private boolean insideOwnCache(Path path) {
            return ownCache != null && path.startsWith(ownCache);
        }

        private String relative(Path path) {
            return home.relativize(path).toString().replace('\\', '/');
        }
    }

    private static String privateKind(String relative) {
        if (relative.equals("Android/data") || relative.startsWith("Android/data/")) {
            return "data";
        }
        if (relative.equals("Android/obb") || relative.startsWith("Android/obb/")) {
            return "obb";
        }
        return null;
    }

    private static boolean trashTree(String relative) {
        return relative.equals(".phonestation-trash") || relative.startsWith(".phonestation-trash/");
    }

    private static int kind(String name) {
        String lower = name.toLowerCase(Locale.ROOT);
        if (ends(lower, ".jpg", ".jpeg", ".png", ".gif", ".webp", ".heic", ".heif")) {
            return 1;
        }
        if (ends(lower, ".mp4", ".mkv", ".webm", ".mov", ".3gp")) {
            return 2;
        }
        if (ends(lower, ".mp3", ".m4a", ".aac", ".wav", ".flac", ".ogg", ".opus")) {
            return 3;
        }
        if (ends(lower, ".pdf", ".doc", ".docx", ".txt", ".md", ".rtf", ".xls", ".xlsx", ".ppt", ".pptx", ".csv")) {
            return 4;
        }
        return 6;
    }

    private static boolean ends(String name, String... suffixes) {
        for (String suffix : suffixes) {
            if (name.endsWith(suffix)) {
                return true;
            }
        }
        return false;
    }

    private static String hash(Path path) {
        try {
            if (Files.isSymbolicLink(path) || Files.size(path) > MAX_HASH_BYTES) {
                return null;
            }
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            try (InputStream input = Files.newInputStream(path, LinkOption.NOFOLLOW_LINKS)) {
                byte[] buffer = new byte[8192];
                int read;
                while ((read = input.read(buffer)) >= 0) {
                    digest.update(buffer, 0, read);
                }
            }
            return FileOps.toHex(digest.digest()).toLowerCase(Locale.ROOT);
        } catch (IOException | NoSuchAlgorithmException error) {
            return null;
        }
    }

    private static final class Item {
        private final String path;
        private final long bytes;
        private final String impact;

        private Item(String path, long size, String impact) {
            this.path = path;
            this.bytes = size;
            this.impact = impact;
        }
    }
}
