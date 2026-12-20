package dev.phonestation;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Process;
import android.os.RemoteException;
import android.util.Log;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * DUMP-protected ContentProvider that receives the live HelperUserService IBinder from our
 * self-hosted UID 2000/0 BuiltInHelperMain daemon. Rejects non-shell/root callers and bad tokens.
 */
public final class HelperBinderProvider extends ContentProvider {
    private static final int DESTROY_TRANSACTION = 16_777_115;
    private static final Object LOCK = new Object();

    private static IBinder activeBinder;
    private static IBinder.DeathRecipient activeDeath;
    private static int activeUid = -1;
    private static int activePid = -1;
    private static int activeVersion = -1;
    private static final Binder OWNER_TOKEN = new Binder();
    private static CountDownLatch startLatch;

    @Override public boolean onCreate() { return true; }

    @Override public Bundle call(String method, String arg, Bundle extras) {
        Context context = getContext();
        if (context == null) {
            throw new IllegalStateException("missing context");
        }
        context.enforceCallingPermission("android.permission.DUMP", "Built-in privileged helper");
        int callerUid = Binder.getCallingUid();
        if (callerUid != 2000 && callerUid != 0) {
            throw new SecurityException("shell/root uid required");
        }
        Context app = context.getApplicationContext();
        Bundle reply = new Bundle();
        if (!"register".equals(method) || extras == null) {
            reply.putString("status", "reject");
            return reply;
        }
        String expectedToken = LocalAdbStore.reattachToken(app);
        if (arg == null || !constantTimeEquals(expectedToken, arg)) {
            Log.w(KeeperEngine.TAG, "built-in helper token mismatch");
            reply.putString("status", "reject");
            return reply;
        }
        if (!StationFeatures.master(app)) {
            reply.putString("status", "paused");
            return reply;
        }
        int daemonVersion = extras.getInt("version", -1);
        String daemonApk = extras.getString("apkPath", "");
        String currentApk = app.getApplicationInfo().sourceDir;
        if (daemonVersion != PrivilegedHelper.SERVICE_VERSION
                || (currentApk != null && !currentApk.equals(daemonApk))) {
            reply.putString("status", "upgrade");
            reply.putInt("version", PrivilegedHelper.SERVICE_VERSION);
            reply.putString("token", expectedToken);
            return reply;
        }
        IBinder candidate = extras.getBinder("binder");
        if (candidate == null || !candidate.isBinderAlive()) {
            reply.putString("status", "reject");
            return reply;
        }
        int pid = extras.getInt("pid", -1);
        boolean reattach = extras.getBoolean("reattach", false);
        attach(app, candidate, callerUid, pid, daemonVersion);
        if (reattach && StationFeatures.master(app)) {
            new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> {
                if (!StationFeatures.master(app)) { return; }
                if (KeeperService.needed(app)) { KeeperService.start(app); }
                if (KeeperStore.mcpEnabled(app) || RemoteStore.enabled(app)) { FileMcpService.start(app); }
            });
        }
        reply.putString("status", "ok");
        reply.putBinder("ownerToken", OWNER_TOKEN);
        return reply;
    }

    private static void attach(Context app, IBinder candidate, int uid, int pid, int version) {
        IBinder previous;
        IBinder.DeathRecipient previousDeath;
        CountDownLatch latch;
        IBinder.DeathRecipient death = () -> onBinderDied(app, candidate);
        try {
            candidate.linkToDeath(death, 0);
        } catch (RemoteException deadAlready) {
            return;
        }
        synchronized (LOCK) {
            previous = activeBinder;
            previousDeath = activeDeath;
            activeBinder = candidate;
            activeDeath = death;
            activeUid = uid;
            activePid = pid;
            activeVersion = version;
            latch = startLatch;
            startLatch = null;
        }
        if (previous != null && previous != candidate && previousDeath != null) {
            try { previous.unlinkToDeath(previousDeath, 0); } catch (RuntimeException ignored) {}
        }
        if (latch != null) {
            latch.countDown();
        }
        Log.i(KeeperEngine.TAG, "built-in helper registered uid=" + uid + " pid=" + pid + " v=" + version);
        BuiltInHelperManager.onRegistered(app);
        StationFeatures.noteCapabilities(app);
        StationNotifications.connectionChanged();
    }

    private static void onBinderDied(Context app, IBinder dead) {
        boolean cleared = false;
        synchronized (LOCK) {
            if (activeBinder == dead) {
                activeBinder = null;
                activeDeath = null;
                activeUid = -1;
                activePid = -1;
                activeVersion = -1;
                cleared = true;
            }
        }
        if (cleared) {
            Log.w(KeeperEngine.TAG, "built-in helper binder died");
            PrivilegedHelper.onBuiltInDied();
            StationFeatures.noteCapabilities(app);
            StationNotifications.connectionChanged();
            BuiltInHelperManager.onDied(app);
        }
    }

    static IBinder binder() {
        synchronized (LOCK) {
            if (activeBinder != null && activeBinder.isBinderAlive()
                    && (activeUid == 2000 || activeUid == 0)) {
                return activeBinder;
            }
            return null;
        }
    }

    static boolean alive() {
        return binder() != null;
    }

    static int uid() {
        synchronized (LOCK) {
            return alive() ? activeUid : -1;
        }
    }

    static int pid() {
        synchronized (LOCK) {
            return alive() ? activePid : -1;
        }
    }

    static int version() {
        synchronized (LOCK) {
            return alive() ? activeVersion : -1;
        }
    }

    static CountDownLatch prepareStart() {
        synchronized (LOCK) {
            CountDownLatch latch = new CountDownLatch(1);
            startLatch = latch;
            return latch;
        }
    }

    static boolean awaitStart(CountDownLatch latch, long timeoutMs) {
        if (alive()) {
            return true;
        }
        try {
            return latch.await(timeoutMs, TimeUnit.MILLISECONDS) && alive();
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            return alive();
        } finally {
            synchronized (LOCK) {
                if (startLatch == latch) {
                    startLatch = null;
                }
            }
        }
    }

    /** Cleanly shuts down the active UID 2000 daemon via DESTROY and clears local state. */
    static void destroyActive() {
        IBinder current;
        IBinder.DeathRecipient death;
        synchronized (LOCK) {
            current = activeBinder;
            death = activeDeath;
            activeBinder = null;
            activeDeath = null;
            activeUid = -1;
            activePid = -1;
            activeVersion = -1;
        }
        if (current != null) {
            if (death != null) {
                try { current.unlinkToDeath(death, 0); } catch (RuntimeException ignored) {}
            }
            Parcel input = Parcel.obtain();
            Parcel output = Parcel.obtain();
            try {
                current.transact(DESTROY_TRANSACTION, input, output, IBinder.FLAG_ONEWAY);
            } catch (RemoteException | RuntimeException ignored) {
                // Daemon may already have exited.
            } finally {
                input.recycle();
                output.recycle();
            }
        }
    }

    private static boolean constantTimeEquals(String a, String b) {
        if (a == null || b == null) { return false; }
        return MessageDigest.isEqual(
                a.getBytes(StandardCharsets.UTF_8),
                b.getBytes(StandardCharsets.UTF_8));
    }

    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) {
        throw new UnsupportedOperationException();
    }
    @Override public String getType(Uri uri) { return null; }
    @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String selection, String[] selectionArgs) { throw new UnsupportedOperationException(); }
}
