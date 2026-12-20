package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

final class BuiltInHelperPolicyTest {
    public static void main(String[] args) throws Exception {
        testAutoStartPolicy();
        testStartBlocker();
        testLaunchCommand();
        testUnifiedShellStatusAndFallback();
        testPermissionAndHealthIntegration();
        testEnglishCatalogCoverage();
        System.out.println("BuiltInHelperPolicyTest passed");
    }

    private static void testAutoStartPolicy() {
        check(BuiltInHelperPolicy.autoStartDelayMs(false, true, true, true, true, true, false, false, 0, Long.MAX_VALUE) == -1L,
                "paused master must never auto-start");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, false, true, true, true, true, false, false, 0, Long.MAX_VALUE) == -1L,
                "disabled autoKeep must never auto-start");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, false, true, true, true, false, false, 0, Long.MAX_VALUE) == -1L,
                "unpaired device cannot auto-start");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, true, true, false, false, false, 0, Long.MAX_VALUE) == -1L,
                "no Wi-Fi waits passively");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, true, false, true, false, false, 0, Long.MAX_VALUE) == -1L,
                "USB debugging off blocks auto-start");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, false, true, true, false, false, 0, Long.MAX_VALUE) == -1L,
                "missing WRITE_SECURE_SETTINGS blocks auto-start");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, true, true, true, true, false, 0, Long.MAX_VALUE) == -1L,
                "already running does not re-launch");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, true, true, true, false, true, 0, Long.MAX_VALUE) == -1L,
                "in-flight start suppresses duplicate launch");

        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, true, true, true, false, false, 0, Long.MAX_VALUE) == 0L,
                "first attempt starts immediately");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, true, true, true, false, false, 1, 1_000L) == 2_000L,
                "first failure backs off 3s");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, true, true, true, false, false, 2, 5_000L) == 10_000L,
                "second failure backs off 15s");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, true, true, true, false, false, 99, 100_000L) == 200_000L,
                "backoff caps at 300s");
        check(BuiltInHelperPolicy.autoStartDelayMs(true, true, true, true, true, true, false, false, 99, 300_000L) == 0L,
                "elapsed backoff permits retry");
    }

    private static void testStartBlocker() {
        check(BuiltInHelperPolicy.startBlocker(false, true, true, true, true, true).contains("暂停"), "master pause blocker");
        check(BuiltInHelperPolicy.startBlocker(true, false, true, true, true, true).contains("配对"), "unpaired blocker");
        check(BuiltInHelperPolicy.startBlocker(true, true, true, false, true, true).contains("USB"), "USB off blocker");
        check(BuiltInHelperPolicy.startBlocker(true, true, true, true, true, false).contains("Wi-Fi"), "no Wi-Fi blocker");
        check(BuiltInHelperPolicy.startBlocker(true, true, false, true, false, true).contains("写入"), "no write permission when wireless off");
        check(BuiltInHelperPolicy.startBlocker(true, true, false, true, true, true).isEmpty(),
                "manual wireless already on does not require WRITE_SECURE_SETTINGS");
        check(BuiltInHelperPolicy.startBlocker(true, true, true, true, false, true).isEmpty(),
                "WRITE_SECURE_SETTINGS suffices when Wi-Fi and USB are ready");
    }

    private static void testLaunchCommand() {
        check(BuiltInHelperPolicy.START_AWAIT_MS >= 10_000L, "cold boot await timeout allows slow boot startup");
        String cmd = BuiltInHelperPolicy.buildLaunchCommand(
                10308, "/data/app/it's/base.apk", 88, "0123456789abcdef0123456789abcdef");
        check(cmd.startsWith("trap '' HUP; CLASSPATH="), "ignores SIGHUP before backgrounding");
        check(cmd.contains("'/data/app/it'\"'\"'s/base.apk'"), "shellQuote escapes single quotes safely");
        check(cmd.contains("/system/bin/setsid /system/bin/app_process /system/bin --nice-name="
                + BuiltInHelperPolicy.NICE_NAME + " dev.phonestation.BuiltInHelperMain 10308 "),
                "uses setsid + app_process with daemon nice-name and owner uid");
        check(cmd.contains(" 88 '0123456789abcdef0123456789abcdef' </dev/null >/dev/null 2>&1 &"),
                "detaches stdio and backgrounds cleanly");
    }

    private static void testUnifiedShellStatusAndFallback() {
        BuiltInHelperPolicy.Snapshot builtInUp = new BuiltInHelperPolicy.Snapshot(
                BuiltInHelperPolicy.State.RUNNING, true, true, 2000, "", false, "");
        Json up = BuiltInHelperPolicy.shellStatus(
                builtInUp, PermissionCopy.ShizukuState.GRANTED, 2000, 13, "", 88);
        check(up.get("available").boolValue(), "built-in available");
        check("granted".equals(up.get("state").string()), "backward-compatible state=granted");
        check("builtin".equals(up.get("provider").string()), "built-in preferred over Shizuku");
        check(up.get("uid").longValue() == 2000 && "shell".equals(up.get("identity").string()), "shell identity");

        // Fallback to authorized Shizuku when built-in is stopped or unpaired.
        BuiltInHelperPolicy.Snapshot unpaired = new BuiltInHelperPolicy.Snapshot(
                BuiltInHelperPolicy.State.UNPAIRED, false, false, -1, "", true, "shell");
        Json fallback = BuiltInHelperPolicy.shellStatus(
                unpaired, PermissionCopy.ShizukuState.GRANTED, 2000, 13, "", -1);
        check(fallback.get("available").boolValue(), "Shizuku fallback available");
        check("shizuku".equals(fallback.get("provider").string()), "Shizuku provider reported");
        check("使用 Shizuku".equals(BuiltInHelperPolicy.shortLabel(unpaired)), "short label shows Shizuku fallback");

        // Built-in paired & stopped, Shizuku absent.
        BuiltInHelperPolicy.Snapshot pairedStopped = new BuiltInHelperPolicy.Snapshot(
                BuiltInHelperPolicy.State.STOPPED, true, true, -1, "未发现本机无线调试端口", false, "");
        Json stopped = BuiltInHelperPolicy.shellStatus(
                pairedStopped, PermissionCopy.ShizukuState.ABSENT, -1, -1, "", -1);
        check(!stopped.get("available").boolValue(), "stopped unavailable");
        check("builtin".equals(stopped.get("provider").string()), "builtin provider");
        check("stopped".equals(stopped.get("state").string()), "stopped state");
        check(stopped.get("reason").string().contains("未发现本机无线调试端口"), "surfaces real lastError");

        // Neither paired nor Shizuku installed.
        BuiltInHelperPolicy.Snapshot none = new BuiltInHelperPolicy.Snapshot(
                BuiltInHelperPolicy.State.UNPAIRED, false, false, -1, "", false, "");
        Json absent = BuiltInHelperPolicy.shellStatus(
                none, PermissionCopy.ShizukuState.ABSENT, -1, -1, "", -1);
        check(!absent.get("available").boolValue() && "none".equals(absent.get("provider").string()), "none provider");
        check(absent.get("reason").string().contains("无需安装 Shizuku"), "guides user to built-in pairing");
    }

    private static void testPermissionAndHealthIntegration() {
        BuiltInHelperPolicy.Snapshot builtInUp = new BuiltInHelperPolicy.Snapshot(
                BuiltInHelperPolicy.State.RUNNING, true, true, 2000, "", false, "");
        PermissionCopy.Board readyBoard = PermissionCopy.present(
                true, true, true, true, true, true, true, PermissionCopy.ShizukuState.ABSENT, builtInUp);
        check(readyBoard.missing == 0, "built-in running satisfies privilege permission without Shizuku");

        BuiltInHelperPolicy.Snapshot unpaired = new BuiltInHelperPolicy.Snapshot(
                BuiltInHelperPolicy.State.UNPAIRED, false, false, -1, "", false, "");
        PermissionCopy.Board missingBoard = PermissionCopy.present(
                true, true, true, true, true, true, true, PermissionCopy.ShizukuState.ABSENT, unpaired);
        check(missingBoard.missing == 1, "unpaired without Shizuku counts as 1 missing item");
        PermissionCopy.Row row = findRow(missingBoard, "特权服务");
        check(row != null && row.action == PermissionCopy.Action.HELPER && "未配对".equals(row.value),
                "unpaired row is clickable into BuiltInHelperActivity");

        Json shellAbsent = BuiltInHelperPolicy.shellStatus(unpaired, PermissionCopy.ShizukuState.ABSENT, -1, -1, "", -1);
        Json clip = ClipboardAvailability.present(true, true, true, true, shellAbsent, false, "");
        check("特权服务未配对".equals(clip.get("status").string()), "clipboard availability uses built-in copy");
        Json health = HealthStatus.present(missingBoard, shellAbsent, clip,
                Json.obj().put("enabled", false).put("accessGranted", false).put("selectedCount", 0)
                        .put("listenerConnected", false).put("macOnline", false),
                true, true, false, false, false, "未配置");
        check(health.get("issues").array().size() == 1
                && "shizuku".equals(health.get("issues").array().get(0).get("id").string())
                && "特权服务未配对".equals(health.get("issues").array().get(0).get("title").string()),
                "health reports single privilege issue keeping protocol id");
    }

    private static void testEnglishCatalogCoverage() throws Exception {
        Map<String, String> entries = new HashMap<>();
        Matcher pairs = Pattern.compile("(?m)^  (\"(?:\\\\.|[^\"\\\\])*\"): (\"(?:\\\\.|[^\"\\\\])*\"),?$")
                .matcher(new String(Files.readAllBytes(Path.of("app/i18n/en.json")), java.nio.charset.StandardCharsets.UTF_8));
        while (pairs.find()) {
            entries.put(Json.parse(pairs.group(1)).string(), Json.parse(pairs.group(2)).string());
        }
        StationText.install(new StationText(entries), () -> true);
        BuiltInHelperPolicy.Snapshot[] snaps = {
                new BuiltInHelperPolicy.Snapshot(BuiltInHelperPolicy.State.UNPAIRED, false, false, -1, "", false, ""),
                new BuiltInHelperPolicy.Snapshot(BuiltInHelperPolicy.State.UNPAIRED, false, false, -1, "", true, "shell"),
                new BuiltInHelperPolicy.Snapshot(BuiltInHelperPolicy.State.STOPPED, true, true, -1, "", false, ""),
                new BuiltInHelperPolicy.Snapshot(BuiltInHelperPolicy.State.STARTING, true, true, -1, "", false, ""),
                new BuiltInHelperPolicy.Snapshot(BuiltInHelperPolicy.State.RUNNING, true, true, 2000, "", false, "")
        };
        for (BuiltInHelperPolicy.Snapshot snap : snaps) {
            noChinese(StationText.translate(BuiltInHelperPolicy.shortLabel(snap)));
            for (PermissionCopy.ShizukuState s : PermissionCopy.ShizukuState.values()) {
                PermissionCopy.Board board = PermissionCopy.present(false, false, false, false, false, false, true, s, snap);
                for (PermissionCopy.Row r : board.rows) {
                    noChinese(StationText.translate(r.title));
                    noChinese(StationText.translate(r.value));
                    noChinese(StationText.translate(r.hint));
                    noChinese(StationText.translate(PermissionCopy.impact(r)));
                }
                Json status = BuiltInHelperPolicy.shellStatus(snap, s, 2000, 13, "", 88);
                if (!status.get("reason").string().isEmpty()) {
                    noChinese(StationText.translate(status.get("reason").string()));
                }
            }
        }
        noChinese(StationText.translate("已发现本机配对端口：38491"));
        noChinese(StationText.translate("内置运行中 · shell"));
        noChinese(StationText.translate("内置特权服务未启动：请先连接已信任的 Wi-Fi。"));
    }

    private static PermissionCopy.Row findRow(PermissionCopy.Board board, String title) {
        for (PermissionCopy.Row row : board.rows) {
            if (title.equals(row.title)) { return row; }
        }
        return null;
    }

    private static void noChinese(String text) {
        check(text.codePoints().noneMatch(c -> Character.UnicodeScript.of(c) == Character.UnicodeScript.HAN),
                "untranslated display: " + text);
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
