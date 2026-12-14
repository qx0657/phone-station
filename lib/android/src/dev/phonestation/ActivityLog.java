package dev.phonestation;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;

/** 读回执库。制表字段只经 link.ReceiptReader。来源是人、Mac 名或 AI 客户端名。剪贴板和通知正文不入库。 */
final class ActivityLog {
    static volatile Path receiptRoot;

    private ActivityLog() {}

    static Json list(Path root) {
        return list(root, null);
    }

    static Json list(Path root, String id) {
        boolean lookup = id != null && !id.isEmpty();
        Path camera = CameraCatalog.receiptDir;
        Path clean = StorageClean.receiptDir;
        if (root == null && !directory(camera) && !directory(clean)) {
            return Json.obj().put("items", Json.arr()).put("listed", false)
                    .put("note", "还没有活动记录。");
        }
        ActivityPages.Snapshot snap = new ActivityPages(root, camera, clean).load(lookup ? id : null);
        if (!snap.available) {
            return Json.obj().put("items", Json.arr()).put("listed", false).put("available", false)
                    .put("count", 0).put("truncated", false).put("damaged", snap.damaged)
                    .put("note", "活动记录读不了");
        }
        if (lookup && snap.rows.isEmpty()) {
            throw new FileFailure("没有这张回执");
        }
        Json items = Json.arr();
        int shown = 0;
        for (ActivityPages.Listed row : snap.rows) {
            if (shown >= ActivityPages.LIMIT) {
                break;
            }
            items.add(Json.obj()
                    .put("id", row.row.id())
                    .put("time", row.row.timeMs())
                    .put("sourceKind", row.sourceKind)
                    .put("source", row.row.source())
                    .put("action", row.row.action())
                    .put("result", row.result)
                    .put("bodyStored", row.bodyStored));
            shown++;
        }
        return Json.obj().put("items", items).put("listed", true).put("count", snap.rows.size())
                .put("truncated", snap.rows.size() > ActivityPages.LIMIT)
                .put("available", true).put("damaged", snap.damaged)
                .put("note", snap.rows.isEmpty() ? "还没有活动记录。" : "剪贴板正文和通知正文不入库。点开用回执编号查询，不重新执行。");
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

    private static boolean directory(Path path) {
        return path != null && Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS);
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
