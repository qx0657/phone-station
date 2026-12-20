package dev.phonestation;

/**
 * Pure policy for the built-in loopback-ADB privileged helper:
 * backoff schedule, prerequisite checks, combined privilege status (built-in first, Shizuku fallback),
 * and honest user-facing descriptions. Tested directly on desktop JDK 17.
 */
final class BuiltInHelperPolicy {
    static final long[] BACKOFF_MS = {0L, 3_000L, 15_000L, 60_000L, 300_000L};
    static final long PERIODIC_MS = 15L * 60_000L;
    static final long START_AWAIT_MS = 10_000L;
    static final String NICE_NAME = "dev.phonestation:station_helper";

    enum State {
        UNPAIRED,
        STOPPED,
        STARTING,
        RUNNING
    }

    static final class Snapshot {
        final State state;
        final boolean paired;
        final boolean autoKeep;
        final int uid;
        final String lastError;
        final boolean shizukuFallbackRunning;
        final String shizukuFallbackIdentity;

        Snapshot(State state, boolean paired, boolean autoKeep, int uid, String lastError,
                 boolean shizukuFallbackRunning, String shizukuFallbackIdentity) {
            this.state = state;
            this.paired = paired;
            this.autoKeep = autoKeep;
            this.uid = uid;
            this.lastError = lastError == null ? "" : lastError;
            this.shizukuFallbackRunning = shizukuFallbackRunning;
            this.shizukuFallbackIdentity = shizukuFallbackIdentity == null ? "" : shizukuFallbackIdentity;
        }

        boolean builtInAlive() {
            return state == State.RUNNING && (uid == 2000 || uid == 0);
        }

        boolean anyAvailable() {
            return builtInAlive() || shizukuFallbackRunning;
        }
    }

    private BuiltInHelperPolicy() {}

    /**
     * Builds the detached shell launch command for BuiltInHelperMain.
     * Ignores SIGHUP before backgrounding so adbd closing the shell PTY under heavy boot load
     * cannot kill the forked child before setsid() creates its own session.
     */
    static String buildLaunchCommand(int ownerUid, String apkPath, int serviceVersion, String token) {
        return "trap '' HUP; CLASSPATH=" + shellQuote(apkPath)
                + " /system/bin/setsid /system/bin/app_process /system/bin"
                + " --nice-name=" + NICE_NAME
                + " dev.phonestation.BuiltInHelperMain"
                + " " + ownerUid
                + " " + shellQuote(apkPath)
                + " " + serviceVersion
                + " " + shellQuote(token)
                + " </dev/null >/dev/null 2>&1 &";
    }

    static String shellQuote(String value) {
        return "'" + value.replace("'", "'\"'\"'") + "'";
    }

    /**
     * Returns 0 when auto-keep should launch immediately, >0 for remaining backoff delay,
     * or -1 when waiting on user/environment prerequisites (or already running/paused).
     */
    static long autoStartDelayMs(boolean masterOn, boolean autoKeepOn, boolean paired,
                                 boolean canWrite, boolean adbEnabled, boolean wifiConnected,
                                 boolean running, boolean starting,
                                 int failures, long sinceLastAttemptMs) {
        if (!masterOn || !autoKeepOn || !paired || running || starting) {
            return -1L;
        }
        if (!canWrite || !adbEnabled || !wifiConnected) {
            return -1L;
        }
        int clamped = Math.max(0, Math.min(failures, BACKOFF_MS.length - 1));
        long required = BACKOFF_MS[clamped];
        if (required == 0L || sinceLastAttemptMs >= required) {
            return 0L;
        }
        return required - Math.max(0L, sinceLastAttemptMs);
    }

    /** Prerequisite blocker for either manual start or auto-keep; empty string means ready to attempt. */
    static String startBlocker(boolean masterOn, boolean paired, boolean canWrite,
                               boolean adbEnabled, boolean wifiAdbEnabled, boolean wifiConnected) {
        if (!masterOn) {
            return "手机工位已暂停，请先在首页恢复使用。";
        }
        if (!paired) {
            return "尚未完成本机无线调试配对。";
        }
        if (!adbEnabled) {
            return "请先在系统开发者选项中打开 USB 调试。";
        }
        if (!wifiConnected) {
            return "请先连接已信任的 Wi-Fi。";
        }
        if (!wifiAdbEnabled && !canWrite) {
            return "无线调试未开启且缺少写入系统设置权限，请先手动打开无线调试或在电脑安装授权。";
        }
        return "";
    }

    /** Short right-hand label for ConnectionActivity / Settings rows. */
    static String shortLabel(Snapshot snapshot) {
        if (snapshot.builtInAlive()) {
            return "运行中";
        }
        if (snapshot.state == State.STARTING) {
            return "正在启动";
        }
        if (snapshot.shizukuFallbackRunning) {
            return "使用 Shizuku";
        }
        if (snapshot.paired) {
            return "未启动";
        }
        return "未配对";
    }

    /** Builds the unified shell status JSON, keeping full backward compatibility with Mac/CLI. */
    static Json shellStatus(Snapshot builtIn, PermissionCopy.ShizukuState shizukuState,
                            int shizukuUid, int shizukuVersion, String shizukuReason,
                            int builtInServerVersion) {
        if (builtIn.builtInAlive()) {
            return Json.obj()
                    .put("available", true)
                    .put("state", "granted")
                    .put("provider", "builtin")
                    .put("uid", builtIn.uid)
                    .put("identity", builtIn.uid == 0 ? "root" : "shell")
                    .put("serverVersion", builtInServerVersion)
                    .put("paired", true)
                    .put("autoKeep", builtIn.autoKeep)
                    .put("reason", "");
        }
        if (shizukuState == PermissionCopy.ShizukuState.GRANTED && (shizukuReason == null || shizukuReason.isEmpty())) {
            return Json.obj()
                    .put("available", true)
                    .put("state", "granted")
                    .put("provider", "shizuku")
                    .put("uid", shizukuUid < 0 ? Json.nul() : Json.num(shizukuUid))
                    .put("identity", shizukuUid == 0 ? "root" : shizukuUid == 2000 ? "shell" : "unavailable")
                    .put("serverVersion", shizukuVersion < 0 ? Json.nul() : Json.num(shizukuVersion))
                    .put("paired", builtIn.paired)
                    .put("autoKeep", builtIn.autoKeep)
                    .put("reason", "");
        }
        String provider;
        String state;
        String reason;
        if (builtIn.state == State.STARTING) {
            provider = "builtin";
            state = "stopped";
            reason = "正在经本机无线调试启动内置特权服务";
        } else if (builtIn.paired) {
            provider = "builtin";
            state = "stopped";
            reason = builtIn.lastError.isEmpty()
                    ? "在手机「特权服务」中启动，或连接已信任 Wi-Fi 等待自动保持拉起"
                    : "内置特权服务未启动：" + builtIn.lastError;
        } else if (shizukuState == PermissionCopy.ShizukuState.DENIED) {
            provider = "shizuku";
            state = "denied";
            reason = shizukuReason != null && !shizukuReason.isEmpty()
                    ? shizukuReason : "在手机工位完成内置特权服务配对，或在权限页允许 Shizuku";
        } else if (shizukuState == PermissionCopy.ShizukuState.STOPPED) {
            provider = "none";
            state = "stopped";
            reason = "在手机「特权服务」完成本机配对，或启动已安装的 Shizuku";
        } else {
            provider = "none";
            state = "absent";
            reason = "在手机「特权服务」完成本机无线调试配对即可启用，无需安装 Shizuku";
        }
        return Json.obj()
                .put("available", false)
                .put("state", state)
                .put("provider", provider)
                .put("uid", Json.nul())
                .put("identity", "unavailable")
                .put("serverVersion", Json.nul())
                .put("paired", builtIn.paired)
                .put("autoKeep", builtIn.autoKeep)
                .put("reason", reason);
    }
}
