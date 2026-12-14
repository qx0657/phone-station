package dev.phonestation;

import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;

/** 安装、批次、图库和回收的信封判定。数字保留 JSON 原文，布尔不当成整数。 */
final class OperationEnvelope {
    static final class Verdict {
        final String layer;
        final String state;
        final String code;
        final String rawCode;
        final String message;
        final int bytes;
        final int dispatches;

        Verdict(String layer, String state, String code, String rawCode, String message, int bytes, int dispatches) {
            this.layer = layer;
            this.state = state;
            this.code = code;
            this.rawCode = rawCode;
            this.message = message;
            this.bytes = bytes;
            this.dispatches = dispatches;
        }

        boolean completed() { return "completed".equals(state); }
    }

    private OperationEnvelope() {}

    static Verdict classify(String tool, String phase, String inputText, String replyText) {
        int bytes = replyText == null ? 0 : replyText.getBytes(StandardCharsets.UTF_8).length;
        int dispatches = "queued".equals(phase) ? 0 : 1;
        Verdict verdict;
        if (replyText == null) {
            verdict = missing(tool, phase, inputText, dispatches);
        } else {
        Json reply;
        try {
            reply = Json.parse(replyText);
        } catch (RuntimeException error) {
            return fault("payload", "uncertain", "badReply", null, "结果无法读取", bytes, dispatches);
        }
        if (reply.isObject() && reply.get("jsonrpc") != null && reply.get("error") != null && reply.get("error").isObject()) {
            return rpc(reply.get("error"), bytes, dispatches);
        }
        if (reply.isObject() && reply.get("content") != null && reply.get("content").isArray()) {
            return mcp(reply, bytes, dispatches);
        }
            verdict = payload(tool, reply, bytes, dispatches);
        }
        if (verdict.completed() && statusRead(tool, inputText)) {
            return new Verdict(verdict.layer, verdict.state, verdict.code, verdict.rawCode, verdict.message, verdict.bytes, 0);
        }
        return verdict;
    }

    static byte[] admit(String method, byte[] body) {
        if ("meta.ping".equals(method)) {
            if (!intact(body)) {
                return "{}".getBytes(StandardCharsets.UTF_8);
            }
            return body;
        }
        String tool = toolName(method);
        if (structured(tool)) {
            if (body == null || body.length == 0) {
                return badReplyBytes();
            }
            String reply = new String(body, StandardCharsets.UTF_8);
            Verdict verdict;
            try {
                verdict = classify(tool, "replied", "{}", reply);
            } catch (RuntimeException error) {
                return badReplyBytes();
            }
            if (!verdict.completed() && "badReply".equals(verdict.code)) {
                return badReplyBytes();
            }
            return body;
        }
        if (body == null || body.length == 0 || !intact(body)) {
            return "{}".getBytes(StandardCharsets.UTF_8);
        }
        return body;
    }

    static byte[] badReplyBytes() {
        Json inner = Json.obj().put("error", "结果无法读取").put("code", "badReply");
        return Json.obj()
                .put("content", Json.arr().add(Json.obj().put("type", "text").put("text", inner.emit())))
                .put("isError", true)
                .emit()
                .getBytes(StandardCharsets.UTF_8);
    }

    private static boolean intact(byte[] body) {
        if (body == null || body.length == 0) {
            return false;
        }
        try {
            Json.parse(new String(body, StandardCharsets.UTF_8));
            return true;
        } catch (RuntimeException error) {
            return false;
        }
    }

    private static Verdict missing(String tool, String phase, String inputText, int dispatches) {
        if ("queued".equals(phase)) {
            if (duplicatePackages(tool, inputText)) {
                return fault("tool", "rejected", "invalid", null, "这次没有执行", 0, dispatches);
            }
            return fault("local", "rejected", "timedOut", null, "这次没有执行", 0, dispatches);
        }
        if ("dispatched".equals(phase) && tool != null && tool.startsWith("trash_")) {
            return fault("transport", "uncertain", "unknown", null, "这次没有查到结果", 0, dispatches);
        }
        return fault("tool", "uncertain", "unknown", null, "这次没有查到结果", 0, dispatches);
    }

    private static Verdict rpc(Json error, int bytes, int dispatches) {
        String raw = null;
        Json data = error.get("data");
        if (data != null && data.isObject()) {
            Json code = data.get("code");
            if (code != null && code.isString()) {
                raw = code.string();
            }
        }
        String message = "请更新手机工位后重试";
        Json text = error.get("message");
        if (text != null && text.isString() && hasHan(text.string())) {
            message = text.string();
        }
        return fault("rpc", "rejected", mapCode(raw), raw, message, bytes, dispatches);
    }

    private static Verdict mcp(Json reply, int bytes, int dispatches) {
        String text = null;
        for (Json item : reply.get("content").array()) {
            if (item.isObject() && item.get("type") != null && item.get("type").isString()
                    && "text".equals(item.get("type").string()) && item.get("text") != null && item.get("text").isString()) {
                text = item.get("text").string();
                break;
            }
        }
        boolean isError = reply.get("isError") != null && reply.get("isError").isBoolean() && reply.get("isError").boolValue();
        if (text == null) {
            return fault("payload", "uncertain", "badReply", null, "结果无法读取", bytes, dispatches);
        }
        if (!isError) {
            try {
                return payload("", Json.parse(text), bytes, dispatches);
            } catch (RuntimeException error) {
                return fault("payload", "uncertain", "badReply", null, "结果无法读取", bytes, dispatches);
            }
        }
        try {
            Json inner = Json.parse(text);
            if (inner.isObject()) {
                Json message = inner.get("error");
                Json code = inner.get("code");
                String raw = code != null && code.isString() ? code.string() : null;
                String shown = message != null && message.isString() ? message.string() : "";
                if (raw != null && mapCode(raw) == null && !hasHan(shown)) {
                    shown = "请更新手机工位后重试";
                }
                if (shown.isBlank()) {
                    shown = "请更新手机工位后重试";
                }
                return fault("tool", "rejected", mapCode(raw), raw, shown, bytes, dispatches);
            }
        } catch (RuntimeException error) {
            String plain = text.trim();
            if (plain.isEmpty()) {
                plain = "请更新手机工位后重试";
            }
            return fault("tool", "rejected", null, null, plain, bytes, dispatches);
        }
        return fault("tool", "rejected", null, null, text.trim().isEmpty() ? "请更新手机工位后重试" : text.trim(), bytes, dispatches);
    }

    private static Verdict payload(String tool, Json reply, int bytes, int dispatches) {
        if ("app_install".equals(tool)) {
            return install(reply, bytes, dispatches);
        }
        if ("meta.ping".equals(tool)) {
            return new Verdict(null, "completed", null, null, "", bytes, dispatches);
        }
        if (reply.isObject()) {
            Json error = reply.get("error");
            if (error != null && error.isString() && !hasList(reply)) {
                String raw = null;
                Json code = reply.get("code");
                if (code != null && code.isString()) {
                    raw = code.string();
                }
                String shown = error.string();
                if (raw != null && mapCode(raw) == null && !hasHan(shown)) {
                    shown = "请更新手机工位后重试";
                }
                return fault("tool", "rejected", mapCode(raw), raw, shown, bytes, dispatches);
            }
            if (hasList(reply) || reply.isArray()) {
                return new Verdict(null, "completed", null, null, "", bytes, dispatches);
            }
        }
        if (reply.isArray()) {
            return new Verdict(null, "completed", null, null, "", bytes, dispatches);
        }
        return fault("payload", "uncertain", "badReply", null, "结果无法读取", bytes, dispatches);
    }

    private static Verdict install(Json reply, int bytes, int dispatches) {
        if (!reply.isObject()) {
            return fault("payload", "uncertain", "badReply", null, "结果无法读取", bytes, dispatches);
        }
        Json timed = reply.get("timedOut");
        if (timed != null && timed.isBoolean() && timed.boolValue()) {
            return fault("payload", "uncertain", "timedOut", null, "这次还没有完成", bytes, dispatches);
        }
        if (timed != null && !timed.isBoolean()) {
            return fault("payload", "uncertain", "badReply", null, "结果无法读取", bytes, dispatches);
        }
        Json exit = reply.get("exitCode");
        if (exit == null || !exit.isInteger()) {
            return fault("payload", "uncertain", "badReply", null, "结果无法读取", bytes, dispatches);
        }
        long code = exit.longValue();
        if (code < 0 || code > 255) {
            return fault("payload", "uncertain", "badReply", null, "结果无法读取", bytes, dispatches);
        }
        if (code != 0) {
            return fault("payload", "failed", null, null, "安装没有完成", bytes, dispatches);
        }
        if (timed != null && timed.isBoolean() && !timed.boolValue()) {
            return new Verdict(null, "completed", null, null, "", bytes, dispatches);
        }
        return fault("payload", "uncertain", "badReply", null, "结果无法读取", bytes, dispatches);
    }

    private static boolean hasList(Json reply) {
        if (!reply.isObject()) {
            return false;
        }
        for (String key : reply.keys()) {
            Json value = reply.get(key);
            if (value != null && value.isArray()) {
                return true;
            }
        }
        return false;
    }

    private static boolean duplicatePackages(String tool, String inputText) {
        if (!"storage_clean".equals(tool) && !"storage_batch".equals(tool)) {
            return false;
        }
        try {
            Json input = Json.parse(inputText);
            Json packages = input.get("packages");
            if (packages == null || !packages.isArray()) {
                return false;
            }
            Set<String> seen = new HashSet<>();
            for (Json item : packages.array()) {
                if (!item.isString() || !seen.add(item.string())) {
                    return true;
                }
            }
        } catch (RuntimeException error) {
            return false;
        }
        return false;
    }

    private static boolean statusRead(String tool, String inputText) {
        if (!"storage_clean".equals(tool) && !"storage_batch".equals(tool)) {
            return false;
        }
        return statusAction(inputText);
    }

    private static boolean statusAction(String inputText) {
        try {
            Json input = Json.parse(inputText);
            Json action = input.get("action");
            return action != null && action.isString() && "status".equals(action.string());
        } catch (RuntimeException error) {
            return false;
        }
    }

    static boolean structured(String tool) {
        return "app_install".equals(tool) || "storage_clean".equals(tool) || "storage_batch".equals(tool)
                || "media_albums".equals(tool) || "media_items".equals(tool) || "media_thumbnail".equals(tool)
                || "media_delete".equals(tool) || "trash_put".equals(tool) || "trash_list".equals(tool)
                || "trash_restore".equals(tool) || "trash_purge".equals(tool);
    }

    private static String toolName(String method) {
        if (method == null) {
            return "";
        }
        switch (method) {
            case "install.run": return "app_install";
            case "storage.clean": return "storage_clean";
            case "storage.batch": return "storage_batch";
            case "media.albums": return "media_albums";
            case "media.items": return "media_items";
            case "media.thumbnail": return "media_thumbnail";
            case "media.delete": return "media_delete";
            case "trash.put": return "trash_put";
            case "trash.list": return "trash_list";
            case "trash.restore": return "trash_restore";
            case "trash.purge": return "trash_purge";
            default: return method;
        }
    }

    private static String mapCode(String raw) {
        if (raw == null || raw.isEmpty()) {
            return null;
        }
        if ("UNSUPPORTED_GALLERY_VERSION".equals(raw)) {
            return "unsupported";
        }
        switch (raw) {
            case "invalid":
            case "unsupported":
            case "targetChanged":
            case "denied":
            case "busy":
            case "timedOut":
            case "badReply":
            case "conflict":
            case "notFound":
            case "expired":
            case "unavailable":
            case "incomplete":
            case "diskFull":
            case "cancelled":
            case "partial":
            case "unknown":
                return raw;
            default:
                return null;
        }
    }

    private static boolean hasHan(String text) {
        for (int i = 0; i < text.length(); i++) {
            if (text.charAt(i) > 127) {
                return true;
            }
        }
        return false;
    }

    private static Verdict fault(String layer, String state, String code, String rawCode, String message, int bytes, int dispatches) {
        return new Verdict(layer, state, code, rawCode, message, bytes, dispatches);
    }
}
