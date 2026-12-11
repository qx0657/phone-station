package dev.phonestation.adbkeep;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.util.Locale;

/** 标准模式用应用内摄像头，要在手机上确认。实时画面复用投屏的屏幕桥标志，不绕过 FLAG_SECURE。 */
final class CameraCatalog {
    static final String SNAPSHOT_DIR = "Pictures/手机工位";
    static volatile Path receiptDir;

    private CameraCatalog() {}

    static Json sources() {
        Json rows = Json.arr();
        rows.add(source("back", "后摄"));
        rows.add(source("front", "前摄"));
        return Json.obj()
                .put("sources", rows)
                .put("mode", "standard")
                .put("api", "CameraManager")
                .put("confirm", "标准模式要在手机上确认后才拍照。")
                .put("snapshotDir", SNAPSHOT_DIR)
                .put("live", "实时画面复用屏幕桥，显示标志与投屏相同。")
                .put("liveFlags", ScreenRoute.DISPLAY_FLAGS)
                .put("secureBypass", false)
                .put("enhancedAvailable", false)
                .put("enhancedNote", "增强模式的 scrcpy 摄像头源未验证。")
                .put("virtualCamera", false);
    }

    static Json snapshot(String source, boolean confirm, String sourceKind, String sourceName) {
        if (!confirm) {
            throw new FileFailure("需要在手机上确认");
        }
        if ("scrcpy".equals(source)) {
            throw new FileFailure("增强模式的 scrcpy 摄像头源还没有在本机验证");
        }
        if (!"back".equals(source) && !"front".equals(source)) {
            throw new FileFailure("没有这个摄像头");
        }
        if ((ScreenRoute.DISPLAY_FLAGS & ~16) != 0) {
            throw new FileFailure("画面标志不安全");
        }
        String id = newId();
        String path = SNAPSHOT_DIR + "/" + id + ".jpg";
        String kind = sourceKind == null || sourceKind.isEmpty() ? "person" : sourceKind;
        if (!"person".equals(kind) && !"mac".equals(kind) && !"ai".equals(kind)) {
            throw new FileFailure("来源只能是人、Mac 或 AI 客户端");
        }
        String who = sourceName == null ? "" : sourceName.trim();
        if (who.length() > 80) {
            throw new FileFailure("来源名称太长");
        }
        Json result = Json.obj()
                .put("id", id)
                .put("sourceKind", kind)
                .put("sourceName", who)
                .put("camera", source)
                .put("path", path)
                .put("saved", false)
                .put("state", "requested")
                .put("undoable", false)
                .put("impact", "拍摄结果写入 " + SNAPSHOT_DIR + "。这一步只记下回执，还没有在这台手机上拍照。")
                .put("live", "实时画面复用屏幕桥，不绕过 FLAG_SECURE。");
        Path dir = receiptDir;
        if (dir == null) {
            throw new FileFailure("没有记下回执");
        }
        try {
            Files.createDirectories(dir);
            Files.write(dir.resolve(id + ".json"), result.emit().getBytes(StandardCharsets.UTF_8));
        } catch (IOException error) {
            throw new FileFailure("没有记下回执");
        }
        return result;
    }

    static String liveUri(String endpoint, String sessionId) {
        return ScreenRoute.screenUri(endpoint, sessionId);
    }

    private static Json source(String id, String label) {
        return Json.obj().put("id", id).put("label", label).put("mode", "standard").put("api", "CameraManager");
    }

    private static String newId() {
        byte[] raw = new byte[16];
        new SecureRandom().nextBytes(raw);
        return FileOps.toHex(raw).toLowerCase(Locale.ROOT);
    }
}
