package dev.phonestation.adbkeep;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Set;

/** 读回执库。来源是人、Mac 名或 AI 客户端名。剪贴板和通知正文不入库。 */
final class ActivityLog {
    static volatile Path receiptRoot;
    private static final int LIMIT = 100;
    private static final Set<String> BACKGROUND_ACTIONS = Set.of(
            "activity.list", "clipboard.exchange", "clipboard.state", "controls.status", "device.status",
            "event.states", "event.wait", "meta.initialize", "meta.ping", "meta.tools",
            "notification.icon", "notification.poll", "notification.status", "operation.status",
            "screen.capturestatus", "screen.status", "shell.status", "terminal.read");

    private ActivityLog() {}

    static Json list(Path root) {
        return list(root, null);
    }

    static Json list(Path root, String id) {
        Json items = Json.arr();
        boolean recs = root != null && Files.isDirectory(root, LinkOption.NOFOLLOW_LINKS);
        Path camera = CameraCatalog.receiptDir;
        boolean shots = camera != null && Files.isDirectory(camera, LinkOption.NOFOLLOW_LINKS);
        if (!recs && !shots) {
            return Json.obj().put("items", items).put("listed", false)
                    .put("note", "还没有活动记录。");
        }
        List<Json> rows = new ArrayList<>();
        if (!recs) {
            rows.addAll(cameraRows(id));
            return finish(items, rows, id);
        }
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(root, "*.rec")) {
            for (Path file : stream) {
                Json row = row(file, id);
                if (row != null) {
                    rows.add(row);
                }
            }
        } catch (IOException error) {
            throw new FileFailure("活动记录读不了");
        }
        rows.addAll(cameraRows(id));
        return finish(items, rows, id);
    }

    private static Json finish(Json items, List<Json> rows, String id) {
        rows.sort(Comparator.comparingLong((Json row) -> row.get("time").longValue()).reversed());
        int shown = 0;
        for (Json row : rows) {
            if (shown >= LIMIT) {
                break;
            }
            items.add(row);
            shown++;
        }
        if (id != null && !id.isEmpty() && items.array().isEmpty()) {
            throw new FileFailure("没有这张回执");
        }
        return Json.obj().put("items", items).put("listed", true).put("count", rows.size())
                .put("truncated", rows.size() > LIMIT)
                .put("note", rows.isEmpty() ? "还没有活动记录。" : "剪贴板正文和通知正文不入库。点开用回执编号查询，不重新执行。");
    }

    static void remember(Path root, String macId, String op, String kind, String name) {
        if (root == null || macId == null || op == null || !macId.matches("[0-9a-fA-F]{32}") || !op.matches("[0-9a-fA-F]{32}")) {
            throw new FileFailure("回执编号无效");
        }
        String sourceKind = kindOf(kind);
        String sourceName = nameOf(name);
        Path file = root.resolve(macId + "." + op + ".source");
        if (!file.normalize().startsWith(root.normalize())) {
            throw new FileFailure("回执编号无效");
        }
        try {
            Files.createDirectories(root);
            Files.write(file, Json.obj().put("kind", sourceKind).put("name", sourceName).emit().getBytes(StandardCharsets.UTF_8));
        } catch (IOException error) {
            throw new FileFailure("没有记下来源");
        }
    }

    private static List<Json> cameraRows(String id) {
        List<Json> rows = new ArrayList<>();
        Path dir = CameraCatalog.receiptDir;
        if (dir == null || !Files.isDirectory(dir, LinkOption.NOFOLLOW_LINKS)) {
            return rows;
        }
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(dir, "*.json")) {
            for (Path file : stream) {
                if (Files.isSymbolicLink(file)) {
                    continue;
                }
                Json parsed = Json.parse(new String(Files.readAllBytes(file), StandardCharsets.UTF_8));
                if (id != null && !id.isEmpty() && !id.equals(parsed.get("id").string())) {
                    continue;
                }
                rows.add(Json.obj()
                        .put("id", parsed.get("id").string())
                        .put("time", Files.getLastModifiedTime(file).toMillis())
                        .put("sourceKind", parsed.get("sourceKind") == null ? "person" : parsed.get("sourceKind").string())
                        .put("source", parsed.get("sourceName") == null ? "" : parsed.get("sourceName").string())
                        .put("action", "camera.snapshot")
                        .put("result", parsed.get("state").string())
                        .put("bodyStored", false));
            }
        } catch (IOException | RuntimeException error) {
            return rows;
        }
        return rows;
    }

    private static Json row(Path file, String id) {
        if (Files.isSymbolicLink(file) || !Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) {
            return null;
        }
        final String text;
        final long modified;
        try {
            if (Files.size(file) > 1024 * 1024) {
                return null;
            }
            text = new String(Files.readAllBytes(file), StandardCharsets.UTF_8);
            modified = Files.getLastModifiedTime(file).toMillis();
        } catch (IOException error) {
            return null;
        }
        String[] parts = text.split("\t", -1);
        if ((parts.length != 11 && parts.length != 12) || !"v1".equals(parts[0])) {
            return null;
        }
        String macId = parts[1];
        String op = parts[2];
        String method = parts[3];
        // Keep the original lookup semantics for an explicit receipt ID.
        boolean included = id == null || id.isEmpty() ? !BACKGROUND_ACTIONS.contains(method) : id.equals(op);
        if (!included) {
            return null;
        }
        String state = parts[5];
        boolean sensitive = sensitive(method);
        Json source = source(file.getParent(), macId, op);
        return Json.obj()
                .put("id", op)
                .put("time", modified)
                .put("sourceKind", source.get("kind").string())
                .put("source", source.get("name").string())
                .put("action", method.isEmpty() ? "未知操作" : method)
                .put("result", sensitive ? state + " · 正文不入库" : state)
                .put("bodyStored", !sensitive && parts.length >= 11 && !"-".equals(parts[10]));
    }

    private static boolean sensitive(String method) {
        String value = method == null ? "" : method.toLowerCase(java.util.Locale.ROOT);
        return value.contains("clipboard") || value.contains("notification");
    }

    private static Json source(Path root, String macId, String op) {
        Path file = root.resolve(macId + "." + op + ".source");
        if (Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) {
            try {
                Json parsed = Json.parse(new String(Files.readAllBytes(file), StandardCharsets.UTF_8));
                return Json.obj().put("kind", kindOf(parsed.get("kind").string())).put("name", nameOf(parsed.get("name").string()));
            } catch (RuntimeException | IOException error) {
                return Json.obj().put("kind", "mac").put("name", "Mac");
            }
        }
        return Json.obj().put("kind", "mac").put("name", "Mac");
    }

    private static String kindOf(String kind) {
        if ("person".equals(kind) || "mac".equals(kind) || "ai".equals(kind)) {
            return kind;
        }
        throw new FileFailure("来源只能是人、Mac 或 AI 客户端");
    }

    private static String nameOf(String name) {
        if (name == null) {
            return "";
        }
        String trimmed = name.trim();
        if (trimmed.length() > 80 || trimmed.indexOf('\n') >= 0 || trimmed.indexOf('\r') >= 0) {
            throw new FileFailure("来源名称太长");
        }
        return trimmed;
    }
}
