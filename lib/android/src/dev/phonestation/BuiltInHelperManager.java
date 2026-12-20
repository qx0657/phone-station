package dev.phonestation;

import android.content.Context;
import android.net.ssl.SSLSockets;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.util.Log;
import java.io.IOException;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Coordinates local loopback ADB wireless pairing, on-demand startup, auto-keep watchdog retries,
 * and clean shutdown for the built-in privileged helper. Never writes adb_wifi_enabled=0.
 */
final class BuiltInHelperManager {
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final ExecutorService WORKER = Executors.newSingleThreadExecutor(task -> {
        Thread thread = new Thread(task, "station-local-adb");
        thread.setDaemon(true);
        return thread;
    });
    private static final AtomicBoolean STARTING = new AtomicBoolean(false);
    private static final Object RETRY_LOCK = new Object();
    private static Runnable pendingRetry;

    interface Callback {
        void done(boolean ok, String message);
    }

    private BuiltInHelperManager() {}

    static boolean starting() {
        return STARTING.get();
    }

    static BuiltInHelperPolicy.Snapshot snapshot(Context context) {
        boolean paired = LocalAdbStore.paired(context);
        boolean autoKeep = LocalAdbStore.autoKeep(context);
        boolean alive = HelperBinderProvider.alive();
        int uid = HelperBinderProvider.uid();
        BuiltInHelperPolicy.State state;
        if (alive) {
            state = BuiltInHelperPolicy.State.RUNNING;
        } else if (STARTING.get()) {
            state = BuiltInHelperPolicy.State.STARTING;
        } else if (paired) {
            state = BuiltInHelperPolicy.State.STOPPED;
        } else {
            state = BuiltInHelperPolicy.State.UNPAIRED;
        }
        boolean shizukuFallback = false;
        String fallbackIdentity = "";
        if (!alive) {
            PermissionCopy.ShizukuState shizuku = ShizukuLink.readShizukuOnly(context);
            if (shizuku == PermissionCopy.ShizukuState.GRANTED) {
                try {
                    int sUid = rikka.shizuku.Shizuku.getUid();
                    int sVer = rikka.shizuku.Shizuku.getVersion();
                    if (sVer >= 13 && (sUid == 2000 || sUid == 0)) {
                        shizukuFallback = true;
                        fallbackIdentity = sUid == 0 ? "root" : "shell";
                    }
                } catch (RuntimeException ignored) {}
            }
        }
        return new BuiltInHelperPolicy.Snapshot(
                state, paired, autoKeep, uid, LocalAdbStore.lastError(context),
                shizukuFallback, fallbackIdentity);
    }

    static void pairAsync(Context context, String pairingCode, int portOverride, Callback callback) {
        Context app = context.getApplicationContext();
        String code = pairingCode == null ? "" : pairingCode.trim();
        WORKER.execute(() -> {
            boolean ok = false;
            String message;
            try {
                if (Build.VERSION.SDK_INT < 31) {
                    throw new IOException("内置本机无线配对需要 Android 12 及以上系统");
                }
                if (!code.matches("[0-9]{6}")) {
                    throw new IllegalArgumentException("请输入 6 位数字配对码");
                }
                if (KeeperEngine.wifiHandle(app) == -1L) {
                    throw new IOException("请先连接 Wi-Fi 再进行本机无线调试配对");
                }
                int port = portOverride;
                if (port <= 0) {
                    List<Integer> found = LocalAdbMdns.discoverPorts(app, LocalAdbMdns.TLS_PAIRING, 8_000L);
                    if (found.isEmpty()) {
                        throw new IOException("未发现本机配对端口；请保持「使用配对码配对设备」弹窗打开，或手动填写端口号");
                    }
                    port = found.get(0);
                }
                LocalAdbKeyMaterial key = LocalAdbStore.getOrCreateKey(app);
                LocalAdbWire.pairLoopback(port, code, key, SSLSockets::exportKeyingMaterial, 10_000);
                if (!LocalAdbStore.setPaired(app, true)) {
                    throw new IOException("配对状态未能保存，请重试");
                }
                ok = true;
                message = "本机无线调试配对成功。现在可以启动内置特权服务或开启自动保持。";
                StationNotifications.connectionChanged();
            } catch (LocalAdbWire.PairingRejectedException rejected) {
                message = rejected.getMessage();
            } catch (IllegalArgumentException badInput) {
                message = badInput.getMessage();
            } catch (IOException | RuntimeException error) {
                Log.w(KeeperEngine.TAG, "local adb pairing failed", error);
                message = friendlyPairError(error);
            }
            final boolean success = ok;
            final String detail = message;
            if (callback != null) {
                MAIN.post(() -> callback.done(success, detail));
            }
        });
    }

    static void startAsync(Context context, boolean userInitiated, Callback callback) {
        Context app = context.getApplicationContext();
        if (HelperBinderProvider.alive()) {
            if (callback != null) {
                MAIN.post(() -> callback.done(true, "内置特权服务已在运行。"));
            }
            return;
        }
        if (!STARTING.compareAndSet(false, true)) {
            if (callback != null) {
                MAIN.post(() -> callback.done(false, "正在启动内置特权服务，请稍候。"));
            }
            return;
        }
        StationNotifications.connectionChanged();
        WORKER.execute(() -> {
            boolean ok = false;
            String message;
            try {
                if (userInitiated) {
                    LocalAdbStore.setFailures(app, 0);
                }
                String blocker = BuiltInHelperPolicy.startBlocker(
                        StationFeatures.master(app),
                        LocalAdbStore.paired(app),
                        KeeperEngine.canWrite(app),
                        KeeperEngine.adbEnabled(app),
                        KeeperEngine.wifiAdbEnabled(app),
                        KeeperEngine.wifiHandle(app) != -1L);
                if (!blocker.isEmpty()) {
                    throw new IOException(blocker);
                }
                if (!ensureWirelessOn(app)) {
                    throw new IOException("系统未保持无线调试开启，请确认当前 Wi-Fi 已允许无线调试");
                }
                LocalAdbKeyMaterial key = LocalAdbStore.loadKeyIfPaired(app);
                if (key == null) {
                    throw new IOException("本机配对密钥不可用，请重新完成本机无线调试配对");
                }
                List<Integer> ports = LocalAdbMdns.discoverPorts(app, LocalAdbMdns.TLS_CONNECT, 6_000L);
                if (ports.isEmpty()) {
                    throw new IOException("未发现本机无线调试端口，请确认无线调试已开启并已连接 Wi-Fi");
                }
                String apkPath = app.getApplicationInfo().sourceDir;
                String token = LocalAdbStore.reattachToken(app);
                String cmd = BuiltInHelperMain.buildLaunchCommand(
                        Process.myUid(), apkPath, PrivilegedHelper.SERVICE_VERSION, token);

                IOException lastFailure = null;
                boolean launched = false;
                for (int port : ports) {
                    if (HelperBinderProvider.alive()) {
                        launched = true;
                        break;
                    }
                    CountDownLatch latch = HelperBinderProvider.prepareStart();
                    try {
                        try (LocalAdbWire.Client client = LocalAdbWire.Client.connectLoopback(port, key, 5_000)) {
                            client.shell(cmd, 4096);
                        }
                        if (HelperBinderProvider.awaitStart(latch, BuiltInHelperPolicy.START_AWAIT_MS)) {
                            launched = true;
                            break;
                        }
                        lastFailure = new IOException("特权助手启动超时，请重试");
                    } catch (IOException error) {
                        lastFailure = error;
                    }
                }
                if (!launched) {
                    throw lastFailure != null ? lastFailure : new IOException("未能连接到本机无线调试端口");
                }
                LocalAdbStore.setFailures(app, 0);
                LocalAdbStore.setLastError(app, "");
                ok = true;
                message = "内置特权服务已启动。";
            } catch (IOException | RuntimeException error) {
                Log.w(KeeperEngine.TAG, "built-in helper start failed: " + error.getMessage());
                message = friendlyStartError(error);
                LocalAdbStore.setLastAttemptMs(app, System.currentTimeMillis());
                LocalAdbStore.setFailures(app, LocalAdbStore.failures(app) + 1);
                LocalAdbStore.setLastError(app, message);
            } finally {
                STARTING.set(false);
                StationFeatures.noteCapabilities(app);
                StationNotifications.connectionChanged();
            }
            if (!ok && LocalAdbStore.autoKeep(app) && StationFeatures.master(app)) {
                scheduleNextTick(app);
            }
            final boolean success = ok;
            final String detail = message;
            if (callback != null) {
                MAIN.post(() -> callback.done(success, detail));
            }
        });
    }

    /** Called by KeeperService, BootReceiver, and resume paths. Respects backoff and resets on Wi-Fi change. */
    static long tick(Context context) {
        Context app = context.getApplicationContext();
        if (!StationFeatures.master(app) || !LocalAdbStore.autoKeep(app) || !LocalAdbStore.paired(app)) {
            cancelRetry();
            return -1L;
        }
        long handle = KeeperEngine.wifiHandle(app);
        boolean wifi = handle != -1L;
        long known = LocalAdbStore.lastWifiHandle(app);
        if (wifi && handle != known) {
            LocalAdbStore.setLastWifiHandle(app, handle);
            if (known != Long.MIN_VALUE) {
                LocalAdbStore.setFailures(app, 0);
                LocalAdbStore.setLastAttemptMs(app, 0L);
            }
        } else if (!wifi && known != -1L) {
            LocalAdbStore.setLastWifiHandle(app, -1L);
        }
        long now = System.currentTimeMillis();
        long last = LocalAdbStore.lastAttemptMs(app);
        long since = last == 0L ? Long.MAX_VALUE : Math.max(0L, now - last);
        long delay = BuiltInHelperPolicy.autoStartDelayMs(
                true,
                true,
                true,
                KeeperEngine.canWrite(app),
                KeeperEngine.adbEnabled(app),
                wifi,
                HelperBinderProvider.alive(),
                STARTING.get(),
                LocalAdbStore.failures(app),
                since);
        if (delay == 0L) {
            startAsync(app, false, null);
            return BuiltInHelperPolicy.BACKOFF_MS[1];
        }
        if (delay > 0L) {
            scheduleDelayed(app, delay);
        }
        return delay;
    }

    static void onRegistered(Context context) {
        cancelRetry();
        LocalAdbStore.setFailures(context, 0);
        LocalAdbStore.setLastError(context, "");
    }

    static void onDied(Context context) {
        Context app = context.getApplicationContext();
        if (StationFeatures.master(app) && LocalAdbStore.autoKeep(app) && LocalAdbStore.paired(app)) {
            scheduleDelayed(app, 1_500L);
        }
    }

    /** Stops the built-in daemon cleanly (used by Pause and manual Stop). Preserves autoKeep preference. */
    static void stop(Context context) {
        Context app = context.getApplicationContext();
        cancelRetry();
        HelperBinderProvider.destroyActive();
        PrivilegedHelper.onBuiltInDied();
        StationFeatures.noteCapabilities(app);
        StationNotifications.connectionChanged();
    }

    static boolean clearPairing(Context context) {
        Context app = context.getApplicationContext();
        stop(app);
        boolean cleared = LocalAdbStore.clearPairing(app);
        StationFeatures.noteCapabilities(app);
        StationNotifications.connectionChanged();
        return cleared;
    }

    private static void scheduleNextTick(Context app) {
        long now = System.currentTimeMillis();
        long last = LocalAdbStore.lastAttemptMs(app);
        long since = last == 0L ? Long.MAX_VALUE : Math.max(0L, now - last);
        long delay = BuiltInHelperPolicy.autoStartDelayMs(
                StationFeatures.master(app),
                LocalAdbStore.autoKeep(app),
                LocalAdbStore.paired(app),
                KeeperEngine.canWrite(app),
                KeeperEngine.adbEnabled(app),
                KeeperEngine.wifiHandle(app) != -1L,
                HelperBinderProvider.alive(),
                STARTING.get(),
                LocalAdbStore.failures(app),
                since);
        if (delay >= 0L) {
            scheduleDelayed(app, Math.max(1_000L, delay));
        }
    }

    private static void scheduleDelayed(Context app, long delayMs) {
        synchronized (RETRY_LOCK) {
            if (pendingRetry != null) {
                MAIN.removeCallbacks(pendingRetry);
            }
            pendingRetry = () -> {
                synchronized (RETRY_LOCK) { pendingRetry = null; }
                tick(app);
            };
            MAIN.postDelayed(pendingRetry, delayMs);
        }
    }

    private static void cancelRetry() {
        synchronized (RETRY_LOCK) {
            if (pendingRetry != null) {
                MAIN.removeCallbacks(pendingRetry);
                pendingRetry = null;
            }
        }
    }

    private static boolean ensureWirelessOn(Context app) {
        if (KeeperEngine.wifiAdbEnabled(app)) {
            return true;
        }
        if (!KeeperEngine.enableWirelessForHelper(app)) {
            return false;
        }
        // Wait briefly for AdbDebuggingManager to settle; never toggle adb_wifi_enabled back off.
        for (int i = 0; i < 6; i++) {
            try { Thread.sleep(200L); } catch (InterruptedException ignored) { Thread.currentThread().interrupt(); return false; }
            if (i >= 2 && !KeeperEngine.wifiAdbEnabled(app)) {
                return false;
            }
        }
        return KeeperEngine.wifiAdbEnabled(app);
    }

    private static String friendlyPairError(Throwable error) {
        String msg = error.getMessage();
        if (msg != null && (msg.contains("配对") || msg.contains("Wi-Fi") || msg.contains("Android"))) {
            return msg;
        }
        return "本机无线调试配对失败，请确认弹窗未关闭且 6 位配对码正确后重试";
    }

    private static String friendlyStartError(Throwable error) {
        String msg = error.getMessage();
        if (msg != null && (msg.contains("无线调试") || msg.contains("USB") || msg.contains("Wi-Fi")
                || msg.contains("配对") || msg.contains("权限") || msg.contains("暂停") || msg.contains("超时"))) {
            return msg;
        }
        if (error instanceof javax.net.ssl.SSLException) {
            return "本机无线调试认证被拒绝，可能已在开发者选项撤销配对，请重新配对";
        }
        return "无法连接本机无线调试，请确认已连上已信任 Wi-Fi 且配对有效";
    }
}
