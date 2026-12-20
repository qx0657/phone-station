package dev.phonestation;

import android.content.AttributionSource;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.pm.ApplicationInfo;
import android.os.Binder;
import android.os.Build;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Looper;
import android.os.Process;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import java.io.File;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Self-hosted UID 2000 (or 0) daemon launched via local loopback ADB and app_process.
 * Hosts HelperUserService directly (reusing clipboard, shell, torch, terminal, screen, and fast list)
 * and delivers its IBinder to dev.phonestation via the DUMP-protected HelperBinderProvider.
 */
public final class BuiltInHelperMain {
    static final String AUTHORITY = "dev.phonestation.helper";
    static final String NICE_NAME = BuiltInHelperPolicy.NICE_NAME;
    private static final String OWNER_PACKAGE = "dev.phonestation";
    private static final Path PID_DIR = Paths.get("/data/local/tmp/phone-station-helper");
    private static final Path PID_FILE = PID_DIR.resolve("pid");

    private final int ownerUid;
    private final String apkPath;
    private final int serviceVersion;
    private final String reattachToken;
    private final AtomicBoolean reattaching = new AtomicBoolean(false);
    private HelperUserService helper;

    private BuiltInHelperMain(int ownerUid, String apkPath, int serviceVersion, String reattachToken) {
        this.ownerUid = ownerUid;
        this.apkPath = apkPath;
        this.serviceVersion = serviceVersion;
        this.reattachToken = reattachToken;
    }

    public static void main(String[] args) {
        int uid = Process.myUid();
        if (uid != 2000 && uid != 0) {
            System.err.println("BuiltInHelperMain requires shell/root uid, got " + uid);
            System.exit(2);
            return;
        }
        if (args.length < 4) {
            System.err.println("BuiltInHelperMain missing arguments");
            System.exit(2);
            return;
        }
        int ownerUid;
        int version;
        try {
            ownerUid = Integer.parseInt(args[0]);
            version = Integer.parseInt(args[2]);
        } catch (NumberFormatException error) {
            System.exit(2);
            return;
        }
        String apkPath = args[1];
        String token = args[3];
        if (ownerUid <= 0 || apkPath == null || apkPath.isEmpty() || token == null || token.length() < 32) {
            System.exit(2);
            return;
        }
        new BuiltInHelperMain(ownerUid, apkPath, version, token).run();
    }

    private void run() {
        try {
            replacePreviousInstance();
            exemptHiddenApi();
            Looper.prepareMainLooper();
            Class<?> atClass = Class.forName("android.app.ActivityThread");
            Object at = atClass.getMethod("systemMain").invoke(null);
            Context sysCtx = (Context) atClass.getMethod("getSystemContext").invoke(at);
            Context helperContext = new HelperContext(sysCtx, ownerUid, apkPath);
            helper = new HelperUserService(helperContext);

            if (!registerWithOwner(false)) {
                System.exit(1);
                return;
            }
            Looper.loop();
        } catch (Throwable error) {
            System.err.println("BuiltInHelperMain fatal: " + error);
            System.exit(1);
        }
    }

    private boolean registerWithOwner(boolean isReattach) {
        Object am = null;
        IBinder providerToken = null;
        try {
            Class<?> amClass = Class.forName("android.app.ActivityManager");
            am = amClass.getMethod("getService").invoke(null);
            providerToken = new Binder();
            Object holder = am.getClass()
                    .getMethod("getContentProviderExternal", String.class, int.class, IBinder.class, String.class)
                    .invoke(am, AUTHORITY, 0, providerToken, "*phone-station*");
            if (holder == null) {
                return false;
            }
            Object provider = holder.getClass().getField("provider").get(holder);
            if (provider == null) {
                return false;
            }
            Bundle extras = new Bundle();
            extras.putBinder("binder", helper);
            extras.putInt("pid", Process.myPid());
            extras.putInt("version", serviceVersion);
            extras.putString("apkPath", apkPath);
            extras.putBoolean("reattach", isReattach);

            Bundle reply = callProvider(provider, "register", reattachToken, extras);
            if (reply == null) {
                return false;
            }
            String status = reply.getString("status", "");
            if ("ok".equals(status)) {
                IBinder ownerToken = reply.getBinder("ownerToken");
                if (ownerToken != null) {
                    watchOwner(ownerToken);
                }
                return true;
            }
            if ("upgrade".equals(status)) {
                int newVersion = reply.getInt("version", serviceVersion);
                String newToken = reply.getString("token", reattachToken);
                handoffUpgrade(newVersion, newToken);
                System.exit(0);
                return false;
            }
            if ("paused".equals(status) || "stop".equals(status) || "reject".equals(status)) {
                System.exit(0);
                return false;
            }
            return false;
        } catch (Throwable error) {
            return false;
        } finally {
            if (am != null && providerToken != null) {
                try {
                    am.getClass()
                            .getMethod("removeContentProviderExternalAsUser", String.class, IBinder.class, int.class)
                            .invoke(am, AUTHORITY, providerToken, 0);
                } catch (Throwable ignored) {}
            }
        }
    }

    private void watchOwner(IBinder ownerToken) {
        try {
            ownerToken.linkToDeath(() -> {
                helper.releaseTransient();
                scheduleReattach();
            }, 0);
        } catch (Throwable deadAlready) {
            helper.releaseTransient();
            scheduleReattach();
        }
    }

    private void scheduleReattach() {
        if (!reattaching.compareAndSet(false, true)) {
            return;
        }
        Thread thread = new Thread(() -> {
            long[] delays = {1_500L, 2_000L, 3_000L, 5_000L, 10_000L, 15_000L};
            try {
                for (int attempt = 0; attempt < 24; attempt++) {
                    long wait = delays[Math.min(attempt, delays.length - 1)];
                    Thread.sleep(wait);
                    if (registerWithOwner(true)) {
                        return;
                    }
                }
                // Host stayed gone for ~5 minutes; exit cleanly to avoid lingering orphan processes.
                System.exit(0);
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
            } finally {
                reattaching.set(false);
            }
        }, "station-helper-reattach");
        thread.setDaemon(true);
        thread.start();
    }

    /** When dev.phonestation upgrades, verify the new APK via system_server PackageManager and hand off. */
    private void handoffUpgrade(int newVersion, String newToken) {
        try {
            if (newToken == null || newToken.length() < 32) {
                return;
            }
            Class<?> atClass = Class.forName("android.app.ActivityThread");
            Object pm = atClass.getMethod("getPackageManager").invoke(null);
            ApplicationInfo appInfo = queryPackageInfo(pm);
            if (appInfo == null || appInfo.sourceDir == null || appInfo.sourceDir.isEmpty()) {
                return;
            }
            if (!appInfo.sourceDir.startsWith("/data/app/") || appInfo.uid <= 0) {
                return;
            }
            String cmd = buildLaunchCommand(appInfo.uid, appInfo.sourceDir, newVersion, newToken);
            new ProcessBuilder("/system/bin/sh", "-c", cmd)
                    .directory(new File("/"))
                    .redirectInput(ProcessBuilder.Redirect.from(new File("/dev/null")))
                    .redirectOutput(ProcessBuilder.Redirect.to(new File("/dev/null")))
                    .redirectError(ProcessBuilder.Redirect.to(new File("/dev/null")))
                    .start();
        } catch (Throwable ignored) {}
    }

    private static ApplicationInfo queryPackageInfo(Object pm) throws Exception {
        try {
            Method m = pm.getClass().getMethod("getApplicationInfo", String.class, long.class, int.class);
            return (ApplicationInfo) m.invoke(pm, OWNER_PACKAGE, 0L, 0);
        } catch (NoSuchMethodException older) {
            Method m = pm.getClass().getMethod("getApplicationInfo", String.class, int.class, int.class);
            return (ApplicationInfo) m.invoke(pm, OWNER_PACKAGE, 0, 0);
        }
    }

    static String buildLaunchCommand(int ownerUid, String apkPath, int serviceVersion, String token) {
        return BuiltInHelperPolicy.buildLaunchCommand(ownerUid, apkPath, serviceVersion, token);
    }

    static String shellQuote(String value) {
        return BuiltInHelperPolicy.shellQuote(value);
    }

    private static Bundle callProvider(Object provider, String method, String arg, Bundle extras) throws Exception {
        if (Build.VERSION.SDK_INT >= 31) {
            AttributionSource attr = new AttributionSource.Builder(Process.myUid())
                    .setPackageName("com.android.shell")
                    .build();
            Method call = provider.getClass().getMethod("call",
                    AttributionSource.class, String.class, String.class, String.class, Bundle.class);
            return (Bundle) call.invoke(provider, attr, AUTHORITY, method, arg, extras);
        }
        if (Build.VERSION.SDK_INT == 30) {
            Method call = provider.getClass().getMethod("call",
                    String.class, String.class, String.class, String.class, String.class, Bundle.class);
            return (Bundle) call.invoke(provider, "com.android.shell", null, AUTHORITY, method, arg, extras);
        }
        Method call = provider.getClass().getMethod("call",
                String.class, String.class, String.class, String.class, Bundle.class);
        return (Bundle) call.invoke(provider, "com.android.shell", AUTHORITY, method, arg, extras);
    }

    private static void replacePreviousInstance() {
        try {
            try {
                Os.mkdir(PID_DIR.toString(), 0700);
            } catch (ErrnoException exists) {
                if (exists.errno != OsConstants.EEXIST) { return; }
            }
            if (!Files.isDirectory(PID_DIR, LinkOption.NOFOLLOW_LINKS)
                    || Os.lstat(PID_DIR.toString()).st_uid != Process.myUid()) {
                return;
            }
            Os.chmod(PID_DIR.toString(), 0700);
            if (Files.isRegularFile(PID_FILE, LinkOption.NOFOLLOW_LINKS)) {
                String raw = new String(Files.readAllBytes(PID_FILE), StandardCharsets.UTF_8).trim();
                try {
                    int oldPid = Integer.parseInt(raw);
                    if (oldPid > 1 && oldPid != Process.myPid() && isSameDaemon(oldPid)) {
                        try { Os.kill(oldPid, OsConstants.SIGTERM); } catch (ErrnoException ignored) {}
                        try { Thread.sleep(250L); } catch (InterruptedException ignored) { Thread.currentThread().interrupt(); }
                        if (isSameDaemon(oldPid)) {
                            try { Os.kill(oldPid, OsConstants.SIGKILL); } catch (ErrnoException ignored) {}
                        }
                    }
                } catch (NumberFormatException ignored) {}
            }
            Path tmp = Files.createTempFile(PID_DIR, ".pid-", ".tmp");
            try {
                Files.write(tmp, Integer.toString(Process.myPid()).getBytes(StandardCharsets.UTF_8));
                Os.chmod(tmp.toString(), 0600);
                Files.move(tmp, PID_FILE, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } finally {
                Files.deleteIfExists(tmp);
            }
        } catch (Throwable ignored) {}
    }

    private static boolean isSameDaemon(int pid) {
        try {
            byte[] cmdline = Files.readAllBytes(Paths.get("/proc/" + pid + "/cmdline"));
            String text = new String(cmdline, StandardCharsets.UTF_8);
            return text.contains(NICE_NAME) || text.contains("dev.phonestation.BuiltInHelperMain");
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static void exemptHiddenApi() {
        try {
            Class<?> runtimeClass = Class.forName("dalvik.system.VMRuntime");
            Object runtime = runtimeClass.getMethod("getRuntime").invoke(null);
            runtimeClass.getMethod("setHiddenApiExemptions", String[].class)
                    .invoke(runtime, new Object[] {new String[] {"L"}});
        } catch (Throwable ignored) {}
    }

    private static final class HelperContext extends ContextWrapper {
        private final ApplicationInfo appInfo;

        HelperContext(Context base, int ownerUid, String apkPath) {
            super(base);
            ApplicationInfo copy = new ApplicationInfo(base.getApplicationInfo());
            copy.packageName = OWNER_PACKAGE;
            copy.uid = ownerUid;
            copy.sourceDir = apkPath;
            copy.publicSourceDir = apkPath;
            this.appInfo = copy;
        }

        @Override public ApplicationInfo getApplicationInfo() { return appInfo; }
        @Override public String getPackageName() { return OWNER_PACKAGE; }
        @Override public Context getApplicationContext() { return this; }
    }
}
