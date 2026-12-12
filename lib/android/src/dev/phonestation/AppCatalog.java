package dev.phonestation;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

/** 应用列表。用量拿不到就留空。系统应用只读。标准模式卸载只打开系统确认。 */
final class AppCatalog {
    private static final Pattern PACKAGE = Pattern.compile("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)*");

    static final class Row {
        final String packageName;
        final String label;
        final boolean systemApp;
        final long bytes;
        final long lastUsed;
        final String iconPng;
        final boolean enabled;

        Row(String packageName, String label, boolean systemApp, long bytes, long lastUsed, String iconPng) {
            this(packageName, label, systemApp, bytes, lastUsed, iconPng, true);
        }

        Row(String packageName, String label, boolean systemApp, long bytes, long lastUsed, String iconPng, boolean enabled) {
            this.enabled = enabled;
            this.packageName = packageName;
            this.label = label;
            this.systemApp = systemApp;
            this.bytes = bytes;
            this.lastUsed = lastUsed;
            this.iconPng = iconPng;
        }
    }

    interface Source {
        List<Row> list(boolean icons, List<String> packages);

        default String pin(String title, List<String> packages) { throw new FileFailure("桌面不支持固定快捷方式"); }

        void requestUninstall(String packageName);

        void uninstall(String packageName);

        void setEnabled(String packageName, boolean enabled);
    }

    static volatile Source source;
    static volatile Path receiptDir;

    private AppCatalog() {}

    static Json list() {
        return list(null, List.of(), 0, Integer.MAX_VALUE);
    }

    static Json list(String icons, List<String> packages, int offset, int limit) {
        if (packages == null) { packages = List.of(); }
        if (offset < 0 || limit < 1 || packages.size() > 32) { throw new FileFailure("分页范围无效"); }
        Source current = source;
        Json apps = Json.arr();
        boolean usageKnown = true;
        int matched = 0;
        if (current != null) {
            List<Row> rows = new ArrayList<>(current.list(!"none".equals(icons), packages));
            rows.removeIf(row -> row == null || row.packageName == null);
            if (limit < Integer.MAX_VALUE) { rows.sort(java.util.Comparator.comparing(row -> row.packageName)); }
            for (Row row : rows) {
                if (row == null || row.packageName == null || !PACKAGE.matcher(row.packageName).matches()) {
                    continue;
                }
                if (!packages.isEmpty() && !packages.contains(row.packageName)) { continue; }
                if (matched++ < offset || apps.array().size() >= limit) { continue; }
                if (row.lastUsed < 0) {
                    usageKnown = false;
                }
                Json item = Json.obj()
                        .put("package", row.packageName)
                        .put("label", row.label == null || row.label.isEmpty() ? row.packageName : row.label)
                        .put("system", row.systemApp).put("enabled", row.enabled)
                        .put("bytes", row.bytes < 0 ? Json.nul() : Json.num(row.bytes))
                        .put("lastUsed", row.lastUsed < 0 ? Json.nul() : Json.num(row.lastUsed))
                        .put("icon", row.iconPng == null ? Json.nul() : Json.str(row.iconPng));
                apps.add(item);
            }
        }
        return Json.obj()
                .put("apps", apps)
                .put("count", matched).put("offset", offset).put("hasMore", (long) offset + apps.array().size() < matched)
                .put("listed", current != null)
                .put("usageKnown", current != null && usageKnown)
                .put("usageNote", "用量统计需要在系统里授予使用情况访问。拿不到时留空。")
                .put("systemNote", "系统应用只读。标准模式卸载打开系统确认，增强模式才静默卸载和停用。");
    }

    static Json pin(String title, List<String> packages) {
        if (title == null || title.trim().isEmpty() || title.length() > 40 || packages == null ||
                packages.isEmpty() || packages.size() > 32) { throw new FileFailure("分组需要名称和 1 至 32 个应用"); }
        for (String name : packages) {
            if (!PACKAGE.matcher(name).matches()) { throw new FileFailure("应用名无效"); }
        }
        Source current = source;
        if (current == null) { throw new FileFailure("没有应用列表"); }
        String state = current.pin(title.trim(), packages);
        return Json.obj().put("state", state);
    }

    static Json uninstall(String packageName, String mode, boolean confirm) {
        if (!confirm) {
            throw new FileFailure("需要再次确认");
        }
        Row row = require(packageName);
        if (row.systemApp) {
            throw new FileFailure("系统应用只读");
        }
        String selected = modeOf(mode);
        Source current = source;
        if (current == null || receiptDir == null) {
            throw new FileFailure(current == null ? "没有应用列表" : "没有记下回执");
        }
        boolean silent = "enhanced".equals(selected);
        if (silent) {
            current.uninstall(packageName);
        } else {
            current.requestUninstall(packageName);
        }
        return receipt("uninstall", packageName, selected, silent, false);
    }

    static Json setEnabled(String packageName, boolean enabled, String mode, boolean confirm) {
        if (!confirm) {
            throw new FileFailure("需要再次确认");
        }
        String selected = modeOf(mode);
        if (!"enhanced".equals(selected)) {
            throw new FileFailure("标准模式不能停用或启用应用");
        }
        Row row = require(packageName);
        if (row.systemApp) {
            throw new FileFailure("系统应用只读");
        }
        Source current = source;
        if (current == null || receiptDir == null) {
            throw new FileFailure(current == null ? "没有应用列表" : "没有记下回执");
        }
        current.setEnabled(packageName, enabled);
        return receipt(enabled ? "enable" : "disable", packageName, selected, true, false);
    }

    static Json status(String id) {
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

    private static Row require(String packageName) {
        if (packageName == null || !PACKAGE.matcher(packageName).matches()) {
            throw new FileFailure("应用名无效");
        }
        Source current = source;
        if (current == null) {
            throw new FileFailure("没有应用列表");
        }
        for (Row row : current.list(false, List.of(packageName))) {
            if (row != null && packageName.equals(row.packageName)) {
                return row;
            }
        }
        throw new FileFailure("没有这个应用");
    }

    private static String modeOf(String mode) {
        String selected = mode == null || mode.isEmpty() ? "standard" : mode;
        if (!"standard".equals(selected) && !"enhanced".equals(selected)) {
            throw new FileFailure("模式只能是 standard 或 enhanced");
        }
        return selected;
    }

    private static Json receipt(String action, String packageName, String mode, boolean silent, boolean undoable) {
        String id = newId();
        Json result = Json.obj()
                .put("id", id)
                .put("action", action)
                .put("package", packageName)
                .put("mode", mode)
                .put("silent", silent)
                .put("undoable", undoable)
                .put("impact", silent ? "增强模式已提交。停用可以再启用，卸载不能从这里恢复。" : "已打开系统确认，还没有卸载。");
        Path dir = receiptDir;
        if (dir == null) {
            throw new FileFailure("没有记下回执");
        }
        try {
            Files.createDirectories(dir);
            Path temp = dir.resolve(id + ".tmp");
            Files.write(temp, result.emit().getBytes(StandardCharsets.UTF_8));
            Files.move(temp, dir.resolve(id + ".json"));
        } catch (IOException error) {
            throw new FileFailure("没有记下回执");
        }
        return result;
    }

    private static String newId() {
        byte[] raw = new byte[16];
        new SecureRandom().nextBytes(raw);
        return FileOps.toHex(raw).toLowerCase(Locale.ROOT);
    }

    static List<Row> empty() {
        return new ArrayList<>();
    }
}
