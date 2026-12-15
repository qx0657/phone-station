package dev.phonestation;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.OptionalInt;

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

    /** 把旧列表译成结构化读取。local: 开头的编号不属于回执库，不会传给 list。 */
    static DeskContract.History history(Path root, String id, long generation) {
        if (id != null && id.startsWith("local:")) {
            return new DeskContract.History(generation, DeskContract.Read.MISSING, false,
                    OptionalInt.empty(), List.of(), Optional.empty());
        }
        Json json;
        try {
            json = list(root, id);
        } catch (FileFailure error) {
            boolean missing = error.getMessage() != null && error.getMessage().contains("没有这张回执");
            return new DeskContract.History(generation, missing ? DeskContract.Read.MISSING : DeskContract.Read.UNAVAILABLE,
                    false, OptionalInt.empty(), List.of(),
                    missing && id != null && !id.isEmpty() ? Optional.of(id) : Optional.empty());
        }
        Json listed = json.get("listed");
        Json available = json.get("available");
        boolean isListed = listed != null && !listed.isNull() && listed.boolValue();
        if (!isListed && available == null) {
            return new DeskContract.History(generation, DeskContract.Read.NOT_READY, false,
                    OptionalInt.empty(), List.of(), Optional.empty());
        }
        if (available != null && !available.isNull() && !available.boolValue()) {
            return new DeskContract.History(generation, DeskContract.Read.UNAVAILABLE, false,
                    damaged(json), List.of(), Optional.empty());
        }
        List<DeskContract.Entry> rows = new ArrayList<>();
        int skipped = 0;
        Json items = json.get("items");
        if (items != null && !items.isNull()) {
            for (Json item : items.array()) {
                try {
                    String itemId = text(item, "id");
                    if (itemId.isEmpty() || itemId.startsWith("local:")) {
                        skipped++;
                        continue;
                    }
                    Json time = item.get("time");
                    long when = time == null || time.isNull() ? 0 : Math.max(0, time.longValue());
                    String action = text(item, "action");
                    String source = text(item, "source");
                    rows.add(new DeskContract.Entry(DeskContract.Origin.RECEIPT, itemId, when,
                            action.isEmpty() ? "活动" : action,
                            source.isEmpty() ? Optional.empty() : Optional.of(source),
                            resultOf(text(item, "result"))));
                } catch (RuntimeException error) {
                    skipped++;
                }
            }
        }
        OptionalInt broken = damaged(json);
        if (skipped > 0) {
            broken = OptionalInt.of(broken.orElse(0) + skipped);
        }
        boolean truncated = json.get("truncated") != null && !json.get("truncated").isNull() && json.get("truncated").boolValue();
        return new DeskContract.History(generation, DeskContract.Read.OK, truncated, broken, rows,
                id == null || id.isEmpty() ? Optional.empty() : Optional.of(id));
    }

    private static OptionalInt damaged(Json json) {
        Json value = json.get("damaged");
        if (value == null || value.isNull()) {
            return OptionalInt.empty();
        }
        long count = value.longValue();
        return count < 0 ? OptionalInt.empty() : OptionalInt.of((int) Math.min(count, Integer.MAX_VALUE));
    }

    private static String text(Json item, String key) {
        try {
            Json value = item.get(key);
            if (value == null || value.isNull()) {
                return "";
            }
            String text = value.string();
            return text == null ? "" : text;
        } catch (RuntimeException error) {
            return "";
        }
    }

    private static DeskContract.Result resultOf(String result) {
        if (result == null) {
            return DeskContract.Result.UNKNOWN;
        }
        switch (result) {
            case "requested":
                return DeskContract.Result.REQUESTED;
            case "running":
                return DeskContract.Result.RUNNING;
            case "complete":
                return DeskContract.Result.COMPLETE;
            case "partial":
                return DeskContract.Result.PARTIAL;
            case "failed":
                return DeskContract.Result.FAILED;
            default:
                return DeskContract.Result.UNKNOWN;
        }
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
