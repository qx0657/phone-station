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

/** 应用列表。用量拿不到就留空。关键包拒绝冻结和卸载。没有 Shizuku 时卸载只打开系统确认。 */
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
        final long version;
        final boolean updated;

        Row(String packageName, String label, boolean systemApp, long bytes, long lastUsed, String iconPng) {
            this(packageName, label, systemApp, bytes, lastUsed, iconPng, true);
        }

        Row(String packageName, String label, boolean systemApp, long bytes, long lastUsed, String iconPng, boolean enabled) {
            this(packageName, label, systemApp, bytes, lastUsed, iconPng, enabled, 0, false);
        }

        Row(String packageName, String label, boolean systemApp, long bytes, long lastUsed, String iconPng,
                boolean enabled, long version, boolean updated) {
            this.enabled = enabled;
            this.packageName = packageName;
            this.label = label;
            this.systemApp = systemApp;
            this.bytes = bytes;
            this.lastUsed = lastUsed;
            this.iconPng = iconPng;
            this.version = version;
            this.updated = updated;
        }
    }

    interface Source {
        List<Row> list(boolean icons, List<String> packages);

        default String selfPackage() { return "dev.phonestation"; }

        default boolean launcher(String packageName) { return false; }

        default Json pin(String title, List<String> packages) { throw new FileFailure("桌面不支持固定快捷方式"); }

        default void open(String packageName) { throw new FileFailure("打不开这个应用"); }

        void requestUninstall(String packageName);

        Json uninstall(String packageName);

        default void uninstallUpdates(String packageName) { throw new FileFailure("卸载更新失败"); }

        void setEnabled(String packageName, boolean enabled);

        default void forceStop(String packageName) { throw new FileFailure("强行停止失败"); }

        default void clearData(String packageName) { throw new FileFailure("清除数据失败"); }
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
                String guard = guard(current, row);
                Json item = Json.obj()
                        .put("package", row.packageName)
                        .put("label", row.label == null || row.label.isEmpty() ? row.packageName : row.label)
                        .put("system", row.systemApp).put("enabled", row.enabled)
                        .put("version", row.version).put("updated", row.updated)
                        .put("bytes", row.bytes < 0 ? Json.nul() : Json.num(row.bytes))
                        .put("lastUsed", row.lastUsed < 0 ? Json.nul() : Json.num(row.lastUsed))
                        .put("icon", row.iconPng == null ? Json.nul() : Json.str(row.iconPng))
                        .put("guardReason", guard.isEmpty() ? Json.nul() : Json.str(guard));
                apps.add(item);
            }
        }
        return Json.obj()
                .put("apps", apps)
                .put("count", matched).put("offset", offset).put("hasMore", (long) offset + apps.array().size() < matched)
                .put("listed", current != null)
                .put("usageKnown", current != null && usageKnown)
                .put("usageNote", "用量统计需要在系统里授予使用情况访问。拿不到时留空。")
                .put("systemNote", "普通应用可以打开、冻结、强行停止、清除数据和卸载。系统应用不能整包卸载，有更新的才可以卸载更新。关键包会拒绝并说明原因。没有 Shizuku 时卸载打开系统确认。Shizuku 已授权时直接卸载，系统确认还在时会点掉，点不到就停。冻结、强行停止和清除数据需要已授权的 Shizuku。");
    }

    static Json pin(String title, List<String> packages) {
        if (title == null || title.trim().isEmpty() || title.length() > 40 || packages == null || packages.isEmpty()) {
            throw new FileFailure("分组需要名称和至少 1 个应用");
        }
        for (String name : packages) {
            if (name == null || !PACKAGE.matcher(name).matches()) { throw new FileFailure("应用名无效"); }
        }
        Source current = source;
        if (current == null) { throw new FileFailure("没有应用列表"); }
        String trimmed = title.trim();
        List<String> fitted = AppFolderLink.fit(trimmed, packages, AppFolderLink.MAX_BYTES);
        if (fitted.isEmpty()) { throw new FileFailure("分组链接装不下应用"); }
        Json report = current.pin(trimmed, fitted);
        if (report == null || !report.isObject() || report.get("state") == null || !report.get("state").isString()) {
            throw new FileFailure("手机未确认固定请求");
        }
        if (report.get("proceed") == null) {
            String state = report.get("state").string();
            report.put("proceed", "updated".equals(state) || "added".equals(state));
        }
        if (report.get("clicked") == null) { report.put("clicked", false); }
        report.put("kept", fitted.size());
        report.put("total", packages.size());
        return report;
    }

    static Json open(String packageName) {
        Row row = require(packageName);
        if (!row.enabled) {
            throw new FileFailure("这个应用已冻结，先解冻再打开");
        }
        Source current = source;
        if (current == null) {
            throw new FileFailure("没有应用列表");
        }
        current.open(row.packageName);
        return receipt("open", row.packageName, "standard", false, true, "已请求打开。");
    }

    static Json uninstall(String packageName, String mode, boolean confirm) {
        return uninstall(packageName, mode, confirm, false);
    }

    static Json uninstall(String packageName, String mode, boolean confirm, boolean updates) {
        if (!confirm) {
            throw new FileFailure("需要再次确认");
        }
        Row row = require(packageName);
        Source current = source;
        refuse(current, row);
        String selected = modeOf(mode);
        if (current == null || receiptDir == null) {
            throw new FileFailure(current == null ? "没有应用列表" : "没有记下回执");
        }
        boolean silent = "enhanced".equals(selected);
        if (updates) {
            if (!row.systemApp) {
                throw new FileFailure("这不是系统应用的更新");
            }
            if (!row.updated) {
                throw new FileFailure("这个系统应用没有可卸载的更新");
            }
            if (silent) {
                current.uninstallUpdates(packageName);
            } else {
                current.requestUninstall(packageName);
            }
            return receipt("uninstall-updates", packageName, selected, silent, false,
                    silent ? "增强模式已卸载更新。" : "已打开系统确认，还没有卸载更新。").put("removed", false);
        }
        if (row.systemApp) {
            throw new FileFailure("系统应用不能整包卸载");
        }
        if (silent) {
            Json direct = current.uninstall(packageName);
            boolean removed = gone(direct);
            String impact = text(direct, "impact");
            if (impact.isEmpty()) {
                impact = removed ? "已卸载。" : "没有卸掉。";
            }
            return receipt("uninstall", packageName, selected, removed, false, impact).put("removed", removed);
        }
        current.requestUninstall(packageName);
        return receipt("uninstall", packageName, selected, false, false, "已打开系统确认，还没有卸载。").put("removed", false);
    }

    static Json setEnabled(String packageName, boolean enabled, String mode, boolean confirm) {
        if (!confirm) {
            throw new FileFailure("需要再次确认");
        }
        String selected = modeOf(mode);
        if (!"enhanced".equals(selected)) {
            throw new FileFailure("标准模式不能停用或启用应用，需要已授权的 Shizuku");
        }
        Row row = require(packageName);
        Source current = source;
        if (!enabled) {
            refuse(current, row);
        }
        if (current == null || receiptDir == null) {
            throw new FileFailure(current == null ? "没有应用列表" : "没有记下回执");
        }
        current.setEnabled(packageName, enabled);
        return receipt(enabled ? "enable" : "disable", packageName, selected, true, true,
                enabled ? "已解冻。" : "已冻结。");
    }

    static Json forceStop(String packageName, String mode, boolean confirm) {
        if (!confirm) {
            throw new FileFailure("需要再次确认");
        }
        String selected = modeOf(mode);
        if (!"enhanced".equals(selected)) {
            throw new FileFailure("标准模式不能强行停止，需要已授权的 Shizuku");
        }
        Row row = require(packageName);
        Source current = source;
        refuse(current, row);
        if (receiptDir == null) {
            throw new FileFailure("没有记下回执");
        }
        current.forceStop(packageName);
        return receipt("force-stop", packageName, selected, true, false, "已强行停止。");
    }

    static Json clear(String packageName, String mode, boolean confirm) {
        if (!confirm) {
            throw new FileFailure("需要再次确认");
        }
        String selected = modeOf(mode);
        if (!"enhanced".equals(selected)) {
            throw new FileFailure("标准模式不能清除数据，需要已授权的 Shizuku");
        }
        Row row = require(packageName);
        Source current = source;
        refuse(current, row);
        if (receiptDir == null) {
            throw new FileFailure("没有记下回执");
        }
        current.clearData(packageName);
        return receipt("clear", packageName, selected, true, false, "已清除数据。");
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

    private static boolean gone(Json direct) {
        if (direct == null) {
            return false;
        }
        Json removed = direct.get("removed");
        if (removed != null && !removed.isNull() && removed.boolValue()) {
            return true;
        }
        Json state = direct.get("state");
        return state != null && state.isString() && "removed".equals(state.string());
    }

    private static String text(Json object, String key) {
        if (object == null || object.get(key) == null || object.get(key).isNull() || !object.get(key).isString()) {
            return "";
        }
        return object.get(key).string();
    }

    private static String guard(Source current, Row row) {
        return AppGuard.reason(row.packageName, current.selfPackage(), current.launcher(row.packageName));
    }

    private static void refuse(Source current, Row row) {
        String reason = guard(current, row);
        if (!reason.isEmpty()) {
            throw new FileFailure(reason);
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

    private static Json receipt(String action, String packageName, String mode, boolean silent, boolean undoable, String impact) {
        String id = newId();
        Json result = Json.obj()
                .put("id", id)
                .put("action", action)
                .put("package", packageName)
                .put("mode", mode)
                .put("silent", silent)
                .put("undoable", undoable)
                .put("impact", impact);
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
