package dev.phonestation;

import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Environment;
import android.os.IBinder;
import android.provider.Settings;
import android.util.Log;

import dev.phonestation.link.LinkReceipts;
import dev.phonestation.link.LocalLink;

import java.io.IOException;
import java.io.FileDescriptor;
import java.io.PrintWriter;
import java.lang.reflect.Method;
import java.security.SecureRandom;

/**
 * 本机 MCP。文件是其中一项。Android 15 上 shell 拉不起没有 exported 的前台服务，所以这项是 exported。
 * 生命周期入口受系统 DUMP 权限保护，供 shell 与本应用调用。
 * 只听 127.0.0.1；请求令牌仅经受 DUMP 保护的诊断入口读取，不写日志。
 */
public final class FileMcpService extends Service {
    static final String TAG = "StationMcp";
    static final int PORT = 8765;
    /** 电脑读这一项判断服务是否在听。1 开着，其余都算关着。 */
    static final String LISTEN_SETTING = "phonestation_mcp";
    private static volatile boolean listening;

    private McpHttp server;
    private LinkPort linkPort;
    private DirectClient directClient;
    private static volatile LinkPort currentLink;
    private String token;
    private String serverRevision;
    private PhoneRelayClient remoteClient;
    private boolean restoredKeeper;
    private java.util.concurrent.ScheduledExecutorService captureCleanup;

    static boolean listening() {
        return listening;
    }

    static boolean linkRemoteActive() {
        LinkPort port = currentLink;
        return port != null && port.hasRemote();
    }

    static boolean linkRemoteOnline() {
        LinkPort port = currentLink;
        return port != null && port.remoteOnline();
    }

    static LocalLink.Session openMicrophone(String host, int port) throws Exception {
        LinkPort portLink = currentLink;
        if (portLink == null) {
            throw new IOException("link");
        }
        return portLink.openMic(host, port);
    }

    static Json status(Context context) {
        return McpStatus.present(StationFeatures.master(context), KeeperStore.mcpEnabled(context), listening(),
                RemoteStore.enabled(context), RemoteStore.configured(context), RemoteStatus.connected(context),
                RemoteStatus.checking(context), RemoteStatus.label(context));
    }

    static void start(Context context) {
        if (!StationFeatures.master(context)) { return; }
        try {
            context.startForegroundService(new Intent(context, FileMcpService.class));
        } catch (RuntimeException error) {
            Log.w(TAG, "start service failed", error);
        }
    }

    static void stop(Context context) {
        context.stopService(new Intent(context, FileMcpService.class));
    }

    /** 手机本机上的地址。电脑要经 adb 转发，那个地址由 mcp.sh 打印。 */
    static String listenUrl() {
        return "http://127.0.0.1:" + PORT + "/mcp";
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        StationFeatures.initialize(this);
        if (!StationFeatures.master(this)) { stopSelf(); return START_NOT_STICKY; }
        if (captureCleanup == null) {
            captureCleanup = java.util.concurrent.Executors.newSingleThreadScheduledExecutor(job -> {
                Thread worker = new Thread(job, "station-capture-cleanup");
                worker.setDaemon(true); return worker;
            });
            captureCleanup.scheduleWithFixedDelay(() -> {
                try { ScreenCapture.cleanup(FileOps.device(), System.currentTimeMillis()); }
                catch (FileFailure ignored) { /* 权限不可用时不碰文件，恢复后再清理。 */ }
            }, 0, 60, java.util.concurrent.TimeUnit.SECONDS);
        }
        StationNotifications.attachMcp(this);
        StationNotifications.enter(this);
        if (intent != null) { InstallRecovery.service(intent.getStringExtra(InstallRecovery.EXTRA)); }
        // 升级助手可直接拉起 MCP；保持服务也按原偏好恢复，不依赖界面或升级广播。
        if (!restoredKeeper) {
            restoredKeeper = true;
            if (KeeperService.needed(this)) { KeeperService.start(this); }
        }
        if (server != null && (!KeeperStore.mcpEnabled(this)
                || !RemoteStore.permissionRevision(this).equals(serverRevision))) {
            server.close(); server = null; closeLink(); token = null; listening = false; publishListening(false);
        }
        if (server == null && KeeperStore.mcpEnabled(this)) {
            token = newToken();
            try {
                FileOps.deviceOwnCache = getCacheDir().toPath();
                ActivityLog.receiptRoot = getFilesDir().toPath().resolve("link-receipts");
                CameraCatalog.receiptDir = getFilesDir().toPath().resolve("camera-receipts");
                CameraCaptureHost.install(this);
                FileOps files = FileOps.device();
                files.setMediaNotice(new MediaScan(this));
                StationBridge bridge = new StationBridge(this, files);
                LinkPort port = openLink(files, bridge);
                linkPort = port;
                if (port != null) {
                    port.watchRemote(StationNotifications::connectionChanged);
                    port.setJoined((endpoint, pin) -> {
                        if (RemoteStore.rememberLink(this, endpoint, pin)) {
                            port.replaceRemote(endpoint, pinBytes(pin));
                        }
                    });
                }
                currentLink = linkPort;
                if (linkPort != null) {
                    StationFeatures.noteCapabilities(this);
                    LinkLiveEvents.flush();
                }
                openRemote();
                openDirect();
                server = McpHttp.open(PORT, token, files, bridge, versionName(), linkPort);
                serverRevision = RemoteStore.permissionRevision(this);
            } catch (IOException error) {
                closeLink();
                Log.e(TAG, "mcp listen failed", error);
                listening = false;
                publishListening(false);
                if (!RemoteStore.enabled(this) || !RemoteStore.configured(this)) {
                    stopSelf();
                    return START_NOT_STICKY;
                }
            }
            if (server != null) {
                listening = true;
                KeeperStore.setMcpEnabled(this, true);
                publishListening(true);
                logStorage();
            }
        }
        if (remoteClient != null && (remoteClient.stopped() || !RemoteStore.enabled(this) || !RemoteStore.configured(this)
                || !remoteClient.matchesProfile())) {
            remoteClient.stop();
            remoteClient = null;
        }
        if (RemoteStore.enabled(this) && RemoteStore.configured(this) && remoteClient == null) {
            remoteClient = new PhoneRelayClient(this, versionName());
            remoteClient.start();
        }
        if (server == null && remoteClient == null) {
            stopSelf();
            return START_NOT_STICKY;
        }
        // 进入前台时监听尚未建立；完成启动后立即刷新真实服务状态。
        StationNotifications.update(this);
        return RemoteStore.enabled(this) ? START_STICKY : START_NOT_STICKY;
    }

    @Override
    public void onConfigurationChanged(android.content.res.Configuration configuration) {
        super.onConfigurationChanged(configuration);
        StationNotifications.update(this);
    }

    @Override
    public void onDestroy() {
        if (captureCleanup != null) { captureCleanup.shutdownNow(); captureCleanup = null; }
        StationBridge.closeJobs();
        SharedClipboard.close();
        ShizukuTorch.close();
        FindPhone.close(this);
        listening = false;
        publishListening(false);
        McpHttp running = server;
        server = null;
        token = null;
        if (running != null) {
            running.close();
        }
        closeLink();
        PhoneRelayClient remote = remoteClient;
        remoteClient = null;
        if (remote != null) {
            remote.stop();
        }
        StationNotifications.detachMcp(this);
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    /** ActivityManager 的 dumpsys service 入口受系统 DUMP 权限保护，供 adb 刷新本地凭据。 */
    @Override
    protected void dump(FileDescriptor fd, PrintWriter writer, String[] args) {
        for (int i = 0; args != null && i + 1 < args.length; i++) {
            if ("--install-recovery".equals(args[i])) {
                writer.println("installRecoveryPid=" + android.os.Process.myPid());
                writer.println("installRecoveryService=" + InstallRecovery.serviceFor(args[i + 1]));
                writer.println("installRecoveryActivity=" + InstallRecovery.activityFor(args[i + 1]));
                return; // 此诊断入口只返回启动事实，不输出 MCP 令牌。
            }
        }
        if (server != null && token != null) {
            writer.println("mcp token " + token);
        }
        writer.println(PhoneDeviceKey.diagnostic());
    }

    private LinkPort openLink(FileOps files, StationHost host) {
        try {
            java.nio.file.Path dir = getFilesDir().toPath();
            LinkGrants grants = LinkGrants.open(dir.resolve("link-grants"));
            LinkReceipts receipts = new LinkReceipts(dir.resolve("link-receipts"));
            LocalLink.Device identity = PhoneDeviceKey.identity();
            LinkPort port = new LinkPort(identity, grants::devices, receipts, files, host, versionName(), dir);
            LinkPairing.install(new LinkPairDesk(port.phoneSpki(), grants, port::closePeer));
            return port;
        } catch (Exception error) {
            Log.w(TAG, "link unavailable");
            return null;
        }
    }

    private void openRemote() {
        if (linkPort == null) {
            return;
        }
        try {
            linkPort.openRemote(RemoteStore.endpoint(this), pinBytes(RemoteStore.pin(this)));
        } catch (RuntimeException error) {
            Log.w(TAG, "remote link unavailable");
        }
    }

    private static byte[] pinBytes(String pin) {
        if (pin == null || !pin.matches("[0-9a-fA-F]{64}")) {
            return null;
        }
        byte[] out = new byte[32];
        for (int i = 0; i < out.length; i++) {
            out[i] = (byte) Integer.parseInt(pin.substring(i * 2, i * 2 + 2), 16);
        }
        return out;
    }

    /** 待核对标记放在不随备份迁移的私有目录。目录里只有 send-pending-v1.json。 */
    static SendJournal sendJournal(Context context) {
        if (context == null) {
            throw new IllegalArgumentException("journal");
        }
        return new SendJournal(context.getNoBackupFilesDir().toPath().resolve("send-journal"));
    }

    /** 每次调用都看当前端口。端口不在时不写出。 */
    static SendContract.Delivery delivery() {
        return new SendContract.Delivery() {
            @Override
            public SendContract.Targets candidates() {
                LinkPort port = currentLink;
                if (port == null) {
                    return new SendContract.Targets(SendContract.Availability.NONE, java.util.List.of());
                }
                return port.confirmedDelivery().candidates();
            }

            @Override
            public SendContract.State send(SendContract.Draft approved, java.io.InputStream input, SendContract.Progress progress) {
                LinkPort port = currentLink;
                if (port == null) {
                    return LinkPort.idleDelivery().send(approved, input, progress);
                }
                return port.confirmedDelivery().send(approved, input, progress);
            }
        };
    }

    static boolean offerToMac(String name, byte[] body) {
        LinkPort port = currentLink;
        return port != null && port.offer(name, body);
    }

    static boolean offerToMac(String name, java.io.InputStream input, int size) {
        LinkPort port = currentLink;
        return port != null && port.offer(name, input, size);
    }

    private void openDirect() {
        if (linkPort == null || directClient != null) {
            return;
        }
        java.nio.file.Path dir = getFilesDir().toPath();
        directClient = new DirectClient(this, linkPort, dir.resolve("link-direct"), () -> {
            try {
                return LinkGrants.open(dir.resolve("link-grants")).devices();
            } catch (java.io.IOException error) {
                return java.util.List.of();
            }
        });
        directClient.start();
    }

    private void closeDirect() {
        DirectClient client = directClient;
        directClient = null;
        if (client != null) {
            client.stop();
        }
    }

    private void closeLink() {
        DirectClient client = directClient;
        directClient = null;
        LinkPort port = linkPort;
        linkPort = null;
        currentLink = null;
        LinkPairing.install(null);
        if (client == null && port == null) {
            return;
        }
        Runnable closer = () -> {
            if (client != null) {
                try { client.stop(); } catch (RuntimeException ignored) {}
            }
            if (port != null) {
                try { port.close(); } catch (RuntimeException ignored) {}
            }
        };
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) {
            Thread thread = new Thread(closer, "station-link-close");
            thread.setDaemon(true);
            thread.start();
        } else {
            closer.run();
        }
    }

    private String versionName() {
        try {
            return getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
        } catch (PackageManager.NameNotFoundException error) {
            return "0";
        }
    }

    /** API 29 没有 isExternalStorageManager，直接调用会在那一档上验证失败。 */
    private static void logStorage() {
        if (Build.VERSION.SDK_INT < 30) {
            return;
        }
        try {
            Method method = Environment.class.getMethod("isExternalStorageManager");
            Log.i(TAG, "storage " + method.invoke(null));
        } catch (ReflectiveOperationException error) {
            Log.i(TAG, "storage unknown");
        }
    }

    private void publishListening(boolean on) {
        try {
            UsageCounters.noteWrite(Settings.Global.putInt(getContentResolver(), LISTEN_SETTING, on ? 1 : 0));
        } catch (RuntimeException error) {
            Log.w(TAG, "mcp flag", error);
        }
    }

    private static String newToken() {
        byte[] bytes = new byte[16];
        new SecureRandom().nextBytes(bytes);
        return FileOps.toHex(bytes);
    }
}
