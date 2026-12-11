package dev.phonestation.adbkeep;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;

/** 只清缓存。标准模式只清本应用；增强模式才经外部宿主清其他应用缓存。 */
final class StorageClean {
    static final String OWN = "dev.phonestation.adbkeep";
    private static final Pattern PACKAGE = Pattern.compile("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+");

    interface Host {
        boolean shizukuReady();

        List<Extra> extras();

        void clear(String packageName);
    }

    static final class Extra {
        final String packageName;
        final long bytes;

        Extra(String packageName, long bytes) {
            this.packageName = packageName;
            this.bytes = bytes;
        }
    }

    static volatile Host host;
    static volatile Path receiptDir;

    private StorageClean() {}

    static Json call(String action, String mode, boolean confirm, List<String> packages, String id, Path ownCache) {
        String selected = mode == null || mode.isEmpty() ? "standard" : mode;
        if (!"standard".equals(selected) && !"enhanced".equals(selected)) {
            throw new FileFailure("模式只能是 standard 或 enhanced");
        }
        if ("status".equals(action)) {
            return status(id);
        }
        if ("execute".equals(action)) {
            return execute(selected, confirm, packages, ownCache);
        }
        if (action != null && !"preview".equals(action)) {
            throw new FileFailure("action 只能是 preview、execute 或 status");
        }
        return preview(selected, ownCache);
    }

    private static Json preview(String mode, Path ownCache) {
        List<Target> targets = visible(mode, ownCache);
        return body(mode, targets).put("action", "preview");
    }

    private static Json execute(String mode, boolean confirm, List<String> packages, Path ownCache) {
        if (!confirm) {
            throw new FileFailure("需要再次确认");
        }
        if (packages == null || packages.isEmpty()) {
            throw new FileFailure("没有要清理的应用");
        }
        List<Target> visible = visible(mode, ownCache);
        Map<String, Target> byName = new LinkedHashMap<>();
        for (Target target : visible) {
            byName.put(target.packageName, target);
        }
        List<Target> chosen = new ArrayList<>();
        for (String name : packages) {
            if (!PACKAGE.matcher(name).matches()) {
                throw new FileFailure("应用名无效");
            }
            Target target = byName.get(name);
            if (target == null) {
                throw new FileFailure("不在这次预览里");
            }
            if ("standard".equals(mode) && !target.own) {
                throw new FileFailure("标准模式只清理本应用缓存");
            }
            chosen.add(target);
        }
        long cleared = 0;
        Json names = Json.arr();
        for (Target target : chosen) {
            cleared += target.bytes;
            names.add(Json.str(target.packageName));
            if (target.own) {
                clearOwn(target.cacheDir);
            } else {
                Host current = host;
                if (current == null || !current.shizukuReady()) {
                    throw new FileFailure("需要增强模式");
                }
                current.clear(target.packageName);
            }
        }
        String receipt = newId();
        Json result = body(mode, chosen).put("action", "execute").put("id", receipt).put("bytes", cleared);
        writeReceipt(result);
        return result;
    }

    private static Json status(String id) {
        if (id == null || !id.matches("[0-9a-f]{32}")) {
            throw new FileFailure("回执编号无效");
        }
        Path dir = receiptDir;
        if (dir == null) {
            throw new FileFailure("没有这张回执");
        }
        Path file = dir.resolve(id + ".json");
        if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) {
            throw new FileFailure("没有这张回执");
        }
        try {
            return Json.parse(new String(Files.readAllBytes(file), StandardCharsets.UTF_8));
        } catch (IOException error) {
            throw new FileFailure("没有这张回执");
        }
    }

    private static List<Target> visible(String mode, Path ownCache) {
        List<Target> targets = new ArrayList<>();
        if (ownCache != null) {
            targets.add(new Target(OWN, measure(ownCache), ownCache, true));
        }
        if (!"enhanced".equals(mode)) {
            return targets;
        }
        Host current = host;
        if (current == null || !current.shizukuReady()) {
            throw new FileFailure("需要增强模式");
        }
        for (Extra extra : current.extras()) {
            if (extra == null || extra.packageName == null || !PACKAGE.matcher(extra.packageName).matches()) {
                continue;
            }
            if (OWN.equals(extra.packageName) || extra.bytes < 0) {
                continue;
            }
            targets.add(new Target(extra.packageName, extra.bytes, null, false));
        }
        return targets;
    }

    private static Json body(String mode, List<Target> targets) {
        Json packages = Json.arr();
        long bytes = 0;
        for (Target target : targets) {
            bytes += target.bytes;
            packages.add(Json.obj()
                    .put("package", target.packageName)
                    .put("bytes", target.bytes)
                    .put("own", target.own)
                    .put("undoable", false)
                    .put("impact", target.own
                            ? "只清本应用缓存，不能恢复，也不读取里面的文件"
                            : "经 Shizuku 只清这个应用的缓存，不能恢复，也不读取里面的文件"));
        }
        Host current = host;
        return Json.obj()
                .put("mode", mode)
                .put("shizuku", current != null && current.shizukuReady())
                .put("undoable", false)
                .put("bytes", bytes)
                .put("packages", packages)
                .put("impact", "只会清理列出的应用缓存。不读取缓存内容，不能恢复，也没有一键全清。");
    }

    private static void clearOwn(Path cache) {
        if (cache == null || !Files.isDirectory(cache, LinkOption.NOFOLLOW_LINKS) || Files.isSymbolicLink(cache)) {
            throw new FileFailure("没有本应用缓存目录");
        }
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(cache)) {
            for (Path child : stream) {
                deleteChild(child);
            }
        } catch (IOException error) {
            throw new FileFailure("清缓存失败");
        }
    }

    private static void deleteChild(Path path) throws IOException {
        if (Files.isSymbolicLink(path)) {
            Files.deleteIfExists(path);
            return;
        }
        if (Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS)) {
            try (DirectoryStream<Path> stream = Files.newDirectoryStream(path)) {
                for (Path child : stream) {
                    deleteChild(child);
                }
            }
        }
        Files.deleteIfExists(path);
    }

    private static long measure(Path cache) {
        if (cache == null || !Files.isDirectory(cache, LinkOption.NOFOLLOW_LINKS) || Files.isSymbolicLink(cache)) {
            return 0;
        }
        long[] total = new long[1];
        measure(cache, total);
        return total[0];
    }

    private static void measure(Path dir, long[] total) {
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(dir)) {
            for (Path child : stream) {
                if (Files.isSymbolicLink(child)) {
                    continue;
                }
                if (Files.isDirectory(child, LinkOption.NOFOLLOW_LINKS)) {
                    measure(child, total);
                } else if (Files.isRegularFile(child, LinkOption.NOFOLLOW_LINKS)) {
                    total[0] += Files.size(child);
                }
            }
        } catch (IOException error) {
            throw new FileFailure("读不了缓存大小");
        }
    }

    private static void writeReceipt(Json result) {
        Path dir = receiptDir;
        if (dir == null) {
            throw new FileFailure("清缓存失败");
        }
        try {
            Files.createDirectories(dir);
            Path file = dir.resolve(result.get("id").string() + ".json");
            Path temp = dir.resolve(result.get("id").string() + ".tmp");
            Files.write(temp, result.emit().getBytes(StandardCharsets.UTF_8));
            Files.move(temp, file);
        } catch (IOException error) {
            throw new FileFailure("清缓存失败");
        }
    }

    private static String newId() {
        byte[] raw = new byte[16];
        new SecureRandom().nextBytes(raw);
        return FileOps.toHex(raw).toLowerCase(Locale.ROOT);
    }

    private static final class Target {
        private final String packageName;
        private final long bytes;
        private final Path cacheDir;
        private final boolean own;

        private Target(String packageName, long bytes, Path cacheDir, boolean own) {
            this.packageName = packageName;
            this.bytes = bytes;
            this.cacheDir = cacheDir;
            this.own = own;
        }
    }
}
