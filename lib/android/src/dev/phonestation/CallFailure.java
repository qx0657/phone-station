package dev.phonestation;

import java.nio.charset.StandardCharsets;

/** A link failure the photo page can show. English protocol words stay off the page. */
public final class CallFailure {
    private static final String INCOMPLETE = "这次没有完成。";
    private static final String PERMISSION = "没有读取照片和视频的权限。";
    private static final String NOT_APPLIED = "这次没有执行。";

    private CallFailure() {}

    public static String text(Throwable error) {
        Throwable current = error;
        while (current != null) {
            String decided = decide(current);
            if (decided != null) {
                return decided;
            }
            current = current.getCause();
        }
        return INCOMPLETE;
    }

    public static String text(String message) {
        if (message == null) {
            return INCOMPLETE;
        }
        String trimmed = message.trim();
        if (trimmed.isEmpty() || protocol(trimmed)) {
            return INCOMPLETE;
        }
        if (trimmed.contains("没有读取照片")) {
            return clip(trimmed);
        }
        if (denial(trimmed)) {
            return PERMISSION;
        }
        if (readable(trimmed)) {
            return clip(trimmed);
        }
        return INCOMPLETE;
    }

    /** JSON `error` is the sentence to show. `detail` keeps a non-empty cause that is not the word failed. */
    public static byte[] body(Throwable error) {
        String shown = text(error);
        Json payload = Json.obj().put("error", shown);
        String detail = detail(error);
        if (detail != null && !detail.equals(shown) && !protocol(detail)) {
            payload.put("detail", detail);
        }
        return payload.emit().getBytes(StandardCharsets.UTF_8);
    }

    private static String decide(Throwable error) {
        if (error instanceof FileFailure && readable(error.getMessage())) {
            return clip(error.getMessage());
        }
        if (error instanceof SecurityException || denial(error.getMessage())) {
            return PERMISSION;
        }
        if ("NotApplied".equals(error.getClass().getSimpleName())) {
            return NOT_APPLIED;
        }
        if (readable(error.getMessage()) && !protocol(error.getMessage().trim())) {
            return clip(error.getMessage());
        }
        return null;
    }

    private static String detail(Throwable error) {
        Throwable current = error;
        while (current != null) {
            String message = current.getMessage();
            if (message != null && !message.isBlank() && !protocol(message.trim())) {
                return clip(message);
            }
            current = current.getCause();
        }
        return null;
    }

    private static boolean denial(String message) {
        if (message == null) {
            return false;
        }
        String lower = message.toLowerCase(java.util.Locale.ROOT);
        return lower.contains("permission denial") || lower.contains("permission");
    }

    private static boolean protocol(String message) {
        String lower = message.trim().toLowerCase(java.util.Locale.ROOT);
        return "failed".equals(lower) || "failure".equals(lower) || "error".equals(lower)
                || "expired".equals(lower) || "unknown".equals(lower)
                || "canceled".equals(lower) || "cancelled".equals(lower);
    }

    private static boolean readable(String message) {
        if (message == null || message.isBlank()) {
            return false;
        }
        for (int i = 0; i < message.length(); i++) {
            if (message.charAt(i) > 127) {
                return true;
            }
        }
        return false;
    }

    private static String clip(String message) {
        String cleaned = message.replace('\r', ' ').replace('\n', ' ').trim();
        return cleaned.length() <= 180 ? cleaned : cleaned.substring(0, 180);
    }
}
