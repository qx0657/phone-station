package dev.phonestation;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.database.Cursor;
import android.media.AudioManager;
import android.net.Uri;
import android.os.Binder;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.MessageQueue;
import android.os.ParcelFileDescriptor;
import android.os.SystemClock;
import android.provider.Settings;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

/** The shell recorder must hold a phone-owned lease for the duration of capture. */
public final class MicrophoneProvider extends ContentProvider {
    private static final Object LOCK = new Object();
    private static volatile boolean preferenceSavePending;
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final byte[] PULSE = {1};
    private static final String STATE = "phone_station_microphone";
    private static final int ACTIVE_NOTE_ID = 575;
    private static final String ACTIVE_CHANNEL = "microphone";
    private static final MicrophoneLease LEASE = new MicrophoneLease();
    private static ParcelFileDescriptor activeWriter;
    private static Context appContext;
    private static boolean muteRegistered;

    @Override public boolean onCreate() {
        Context context = getContext();
        if (context != null) { ensureObservers(context); }
        return true;
    }

    @Override public Bundle call(String method, String arg, Bundle extras) {
        Context context = checkedContext();
        ensureObservers(context);
        synchronized (LOCK) {
            long now = SystemClock.elapsedRealtime();
            if (LEASE.expireIfPending(now)) { cleanupWriterLocked(context); }
            String eligible = eligibility(context);
            String state;
            if ("ready".equals(method)) {
                state = LEASE.markReady(eligible, arg, now);
                if ("ready".equals(state)) {
                    showActiveNotification(context);
                    StationConnectionEvents.changed();
                } else if (!"ready".equals(eligible)) {
                    revokeLocked(context);
                }
            } else if ("status".equals(method)) {
                state = LEASE.status(eligible, now);
            } else if ("release".equals(method)) {
                if (arg != null && LEASE.release(arg)) {
                    cleanupWriterLocked(context);
                    StationConnectionEvents.changed();
                }
                state = "released";
            } else {
                throw new IllegalArgumentException("Unknown microphone method");
            }
            Bundle reply = new Bundle();
            reply.putString(STATE, state);
            return reply;
        }
    }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        Context context = checkedContext();
        ensureObservers(context);
        List<String> parts = uri.getPathSegments();
        if (!"r".equals(mode) || parts.size() != 2 || !"lease".equals(parts.get(0))
                || !parts.get(1).matches("[0-9a-f]{32}")) {
            throw new FileNotFoundException("Invalid microphone lease");
        }
        synchronized (LOCK) {
            long now = SystemClock.elapsedRealtime();
            if (LEASE.expireIfPending(now)) { cleanupWriterLocked(context); }
            String eligible = eligibility(context);
            String id = parts.get(1);
            String result = LEASE.open(eligible, id, now);
            if (!"ready".equals(result)) {
                throw new FileNotFoundException(result);
            }
            ParcelFileDescriptor[] pipe = null;
            try {
                pipe = ParcelFileDescriptor.createPipe();
                Os.fcntlInt(pipe[1].getFileDescriptor(), OsConstants.F_SETFL, OsConstants.O_NONBLOCK);
                Os.write(pipe[1].getFileDescriptor(), PULSE, 0, PULSE.length);
                ParcelFileDescriptor writer = pipe[1];
                activeWriter = writer;
                watchWriter(context, id, writer);
                MAIN.postDelayed(() -> renew(context, id), 1_000);
                StationConnectionEvents.changed();
                return pipe[0];
            } catch (ErrnoException | IOException error) {
                LEASE.clear();
                if (pipe != null) { close(pipe[0]); close(pipe[1]); }
                throw new FileNotFoundException("Microphone lease unavailable");
            }
        }
    }

    private Context checkedContext() {
        Context context = getContext();
        context.enforceCallingPermission("android.permission.DUMP", "Microphone lease");
        if (Binder.getCallingUid() != 2000) { throw new SecurityException("adb shell required"); }
        return context.getApplicationContext();
    }

    private static void ensureObservers(Context context) {
        Context app = context.getApplicationContext();
        synchronized (LOCK) {
            appContext = app;
            if (muteRegistered) { return; }
            muteRegistered = true;
        }
        try {
            IntentFilter filter = new IntentFilter(AudioManager.ACTION_MICROPHONE_MUTE_CHANGED);
            if (Build.VERSION.SDK_INT >= 33) {
                app.registerReceiver(new BroadcastReceiver() {
                    @Override public void onReceive(Context c, Intent intent) { recheck(app); }
                }, filter, Context.RECEIVER_NOT_EXPORTED);
            } else {
                app.registerReceiver(new BroadcastReceiver() {
                    @Override public void onReceive(Context c, Intent intent) { recheck(app); }
                }, filter);
            }
        } catch (RuntimeException ignored) { /* Receiver registration is best-effort. */ }
    }

    private static void watchWriter(Context context, String id, ParcelFileDescriptor writer) {
        try {
            Looper.getMainLooper().getQueue().addOnFileDescriptorEventListener(
                    writer.getFileDescriptor(),
                    MessageQueue.OnFileDescriptorEventListener.EVENT_ERROR,
                    (fd, events) -> {
                        synchronized (LOCK) {
                            if (LEASE.release(id)) {
                                cleanupWriterLocked(context);
                                StationConnectionEvents.changed();
                            }
                        }
                        return 0;
                    });
        } catch (RuntimeException ignored) { /* 1 s renew loop still releases the lease. */ }
    }

    static String eligibility(Context context) {
        if (!VerifiedDevice.current() || Build.VERSION.SDK_INT != 35) { return "unsupported"; }
        if (!StationFeatures.master(context)) { return "paused"; }
        if (!StationFeatures.selected(context, StationFeatures.MICROPHONE)) { return "disabled"; }
        if (Settings.Global.getInt(context.getContentResolver(), "adb_wifi_enabled", 0) != 1) { return "wireless"; }
        AudioManager audio = context.getSystemService(AudioManager.class);
        if (audio != null && audio.isMicrophoneMute()) { return "muted"; }
        return "ready";
    }

    static boolean isRecording() {
        synchronized (LOCK) {
            if (LEASE.expireIfPending(SystemClock.elapsedRealtime())) {
                cleanupWriterLocked(appContext);
            }
            return LEASE.isRecording();
        }
    }

    static String summary(Context context) {
        ensureObservers(context);
        synchronized (LOCK) {
            if (LEASE.expireIfPending(SystemClock.elapsedRealtime())) {
                cleanupWriterLocked(context);
            }
            return MicrophoneLease.summary(eligibility(context), LEASE.hasActive(), LEASE.isRecording());
        }
    }

    static MicrophoneLease.Tone summaryTone(Context context) {
        ensureObservers(context);
        synchronized (LOCK) {
            if (LEASE.expireIfPending(SystemClock.elapsedRealtime())) {
                cleanupWriterLocked(context);
            }
            return MicrophoneLease.tone(eligibility(context), LEASE.hasActive(), LEASE.isRecording());
        }
    }

    static void recheck(Context context) {
        Context app = context.getApplicationContext();
        synchronized (LOCK) {
            appContext = app;
            if (LEASE.hasActive() && !"ready".equals(eligibility(app))) {
                revokeLocked(app);
                return;
            }
        }
        StationConnectionEvents.changed();
    }

    private static void renew(Context context, String id) {
        synchronized (LOCK) {
            if (!id.equals(LEASE.activeId())) { return; }
            if (LEASE.expireIfPending(SystemClock.elapsedRealtime())) {
                cleanupWriterLocked(context);
                StationConnectionEvents.changed();
                return;
            }
            try {
                if ("ready".equals(eligibility(context)) && activeWriter != null) {
                    Os.write(activeWriter.getFileDescriptor(), PULSE, 0, PULSE.length);
                    MAIN.postDelayed(() -> renew(context, id), 1_000);
                    return;
                }
            } catch (ErrnoException | IOException ignored) {
                // The shell reader closed. Release the lease for the next session.
            }
            revokeLocked(context);
        }
    }

    static final String STOP_PREFIX = "phonestation://microphone/";

    static UUID parseStop(String data) {
        if (data == null || !data.startsWith(STOP_PREFIX)) {
            return null;
        }
        try {
            return UUID.fromString(data.substring(STOP_PREFIX.length()));
        } catch (IllegalArgumentException error) {
            return null;
        }
    }

    /** 认领当前租约后再写偏好。身份已经换过时写入次数是 0，也不关新的 writer。 */
    static int stopOwned(Context context, String id, UUID token, long epoch) {
        synchronized (LOCK) {
            if (LEASE.claimStop(id, token, epoch).code != MicrophoneLease.StopCode.ACCEPTED) {
                return 0;
            }
        }
        boolean saved = false;
        synchronized (LOCK) {
            if (!LEASE.same(id, token, epoch)) {
                LEASE.finishStop(false, false);
                return 0;
            }
        }
        if (context != null) {
            saved = StationFeatures.commitMicrophone(context, false);
        }
        synchronized (LOCK) {
            if (!LEASE.same(id, token, epoch)) {
                return 0;
            }
            boolean released = false;
            if (saved) {
                try {
                    cleanupWriterLocked(context);
                    released = activeWriter == null;
                } catch (RuntimeException error) {
                    released = false;
                }
            }
            LEASE.finishStop(saved, released);
            if (saved && released) {
                StationConnectionEvents.changed();
            }
        }
        return saved ? 1 : 0;
    }

    static int stopCurrent(Context context) {
        String id;
        UUID token;
        long epoch;
        synchronized (LOCK) {
            if (LEASE.activeId() == null || LEASE.instance() == null) {
                return 0;
            }
            id = LEASE.activeId();
            token = LEASE.instance();
            epoch = LEASE.epoch();
        }
        return stopOwned(context, id, token, epoch);
    }

    static Optional<RedesignContract.LeaseRef> sampleLease() {
        synchronized (LOCK) {
            LEASE.expireIfPending(SystemClock.elapsedRealtime());
            if (LEASE.hasActive() && LEASE.activeId() != null && LEASE.instance() != null) {
                return Optional.of(new RedesignContract.LeaseRef(
                        DeskContract.Media.MICROPHONE, LEASE.activeId(), LEASE.instance(), LEASE.epoch()));
            }
            return Optional.empty();
        }
    }

    static boolean isVerifyStop() {
        synchronized (LOCK) {
            return LEASE.verifyStop();
        }
    }

    static boolean preferenceSavePending() {
        return preferenceSavePending;
    }

    /** 按渲染期租约停止。身份不符时不写偏好，也不关掉新的采集。 */
    static SharingStopContract.MicrophoneStopReport stopOwnedReport(Context context, RedesignContract.LeaseRef expected) {
        if (expected == null || expected.media() != DeskContract.Media.MICROPHONE) {
            return new SharingStopContract.MicrophoneStopReport(
                    false, false, false, RedesignContract.StopFault.STALE, DeskContract.Use.IDLE);
        }
        synchronized (LOCK) {
            LEASE.expireIfPending(SystemClock.elapsedRealtime());
            MicrophoneLease.Stop claim = LEASE.claimStop(expected.id(), expected.instance(), expected.epoch());
            if (claim.code == MicrophoneLease.StopCode.STALE) {
                DeskContract.Use phase = LEASE.isRecording() ? DeskContract.Use.ACTIVE : DeskContract.Use.IDLE;
                return new SharingStopContract.MicrophoneStopReport(
                        false, false, false, RedesignContract.StopFault.STALE, phase);
            }
            if (claim.code == MicrophoneLease.StopCode.ALREADY_REQUESTED) {
                return new SharingStopContract.MicrophoneStopReport(
                        true, false, false, RedesignContract.StopFault.ALREADY_REQUESTED, DeskContract.Use.STOPPING);
            }
        }
        boolean released;
        synchronized (LOCK) {
            try {
                cleanupWriterLocked(context);
                released = activeWriter == null;
            } catch (RuntimeException error) {
                released = false;
            }
        }
        boolean saved = false;
        if (context != null) {
            try {
                saved = StationFeatures.commitMicrophone(context, false);
            } catch (RuntimeException error) {
                saved = false;
            }
        }
        synchronized (LOCK) {
            if (!LEASE.same(expected.id(), expected.instance(), expected.epoch())) {
                return new SharingStopContract.MicrophoneStopReport(
                        false, false, false, RedesignContract.StopFault.STALE, DeskContract.Use.IDLE);
            }
            LEASE.finishStop(saved, released);
            if (saved && released) {
                preferenceSavePending = false;
                StationConnectionEvents.changed();
                return new SharingStopContract.MicrophoneStopReport(
                        true, true, true, RedesignContract.StopFault.NONE, DeskContract.Use.STOPPED);
            }
            if (!saved && released) {
                LEASE.clear();
                preferenceSavePending = true;
                return new SharingStopContract.MicrophoneStopReport(
                        true, false, true, RedesignContract.StopFault.PREFERENCE_SAVE_FAILED, DeskContract.Use.STOPPED);
            }
            if (saved && !released) {
                preferenceSavePending = false;
                return new SharingStopContract.MicrophoneStopReport(
                        true, true, false, RedesignContract.StopFault.RELEASE_UNVERIFIED, DeskContract.Use.VERIFY_STOP);
            }
            preferenceSavePending = true;
            return new SharingStopContract.MicrophoneStopReport(
                    true, false, false, RedesignContract.StopFault.PREFERENCE_SAVE_FAILED, DeskContract.Use.VERIFY_STOP);
        }
    }

    /** 只补写共享开关。当前仍有租约时不动采集。 */
    static SharingStopContract.MicrophoneStopReport retryPreferenceOff(Context context) {
        synchronized (LOCK) {
            if (LEASE.hasActive() || LEASE.isRecording()) {
                DeskContract.Use phase = LEASE.isRecording() ? DeskContract.Use.ACTIVE : DeskContract.Use.STOPPING;
                return new SharingStopContract.MicrophoneStopReport(
                        true, false, false, RedesignContract.StopFault.PREFERENCE_SAVE_FAILED, phase);
            }
        }
        boolean saved = false;
        try {
            saved = context != null && StationFeatures.commitMicrophone(context, false);
        } catch (RuntimeException error) {
            saved = false;
        }
        preferenceSavePending = !saved;
        if (saved) {
            return new SharingStopContract.MicrophoneStopReport(
                    true, true, true, RedesignContract.StopFault.NONE, DeskContract.Use.STOPPED);
        }
        return new SharingStopContract.MicrophoneStopReport(
                true, false, true, RedesignContract.StopFault.PREFERENCE_SAVE_FAILED, DeskContract.Use.STOPPED);
    }

    static void revoke() {
        synchronized (LOCK) {
            revokeLocked(appContext);
        }
    }

    private static void revokeLocked(Context context) {
        if (!LEASE.clear()) { return; }
        cleanupWriterLocked(context);
        StationConnectionEvents.changed();
    }

    private static void cleanupWriterLocked(Context context) {
        ParcelFileDescriptor writer = activeWriter;
        activeWriter = null;
        if (writer != null) {
            try {
                Looper.getMainLooper().getQueue().removeOnFileDescriptorEventListener(writer.getFileDescriptor());
            } catch (RuntimeException ignored) {}
            close(writer);
        }
        if (context != null) { cancelActiveNotification(context); }
    }

    private static void showActiveNotification(Context context) {
        Context app = context.getApplicationContext();
        MAIN.post(() -> {
            try {
                String id;
                UUID token;
                long epoch;
                synchronized (LOCK) {
                    if (!LEASE.isRecording() || LEASE.instance() == null) { return; }
                    id = LEASE.activeId();
                    token = LEASE.instance();
                    epoch = LEASE.epoch();
                }
                NotificationManager manager = app.getSystemService(NotificationManager.class);
                if (manager == null) { return; }
                NotificationChannel channel = new NotificationChannel(
                        ACTIVE_CHANNEL, StationText.translate("手机工位麦克风"), NotificationManager.IMPORTANCE_LOW);
                channel.setSound(null, null);
                channel.setShowBadge(false);
                manager.createNotificationChannel(channel);
                Intent open = new Intent(app, FeaturesActivity.class);
                open.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
                PendingIntent openIntent = PendingIntent.getActivity(
                        app, ACTIVE_NOTE_ID, open, PendingIntent.FLAG_IMMUTABLE);
                Intent stop = new Intent(app, MicrophoneStopReceiver.class);
                stop.setData(Uri.parse(STOP_PREFIX + token));
                stop.putExtra("sessionId", id);
                stop.putExtra("epoch", epoch);
                PendingIntent stopIntent = PendingIntent.getBroadcast(
                        app, token.hashCode(), stop, PendingIntent.FLAG_IMMUTABLE);
                manager.notify(ACTIVE_NOTE_ID, new Notification.Builder(app, ACTIVE_CHANNEL)
                        .setSmallIcon(R.drawable.ic_stat_station)
                        .setContentTitle(StationText.translate("手机工位麦克风正在使用"))
                        .setContentText(StationText.translate("电脑正在使用这台手机的麦克风"))
                        .setContentIntent(openIntent)
                        .setOngoing(true)
                        .setOnlyAlertOnce(true)
                        .setCategory(Notification.CATEGORY_STATUS)
                        .addAction(new Notification.Action.Builder(null, StationText.translate("停止并关闭麦克风共享"), stopIntent).build())
                        .build());
            } catch (RuntimeException ignored) {}
        });
    }

    private static void cancelActiveNotification(Context context) {
        Context app = context.getApplicationContext();
        MAIN.post(() -> {
            try {
                NotificationManager manager = app.getSystemService(NotificationManager.class);
                if (manager != null) { manager.cancel(ACTIVE_NOTE_ID); }
            } catch (RuntimeException ignored) {}
        });
    }

    private static void close(ParcelFileDescriptor fd) {
        try { fd.close(); } catch (IOException ignored) {}
    }

    @Override public Cursor query(Uri uri, String[] columns, String where, String[] args, String sort) {
        throw new UnsupportedOperationException();
    }
    @Override public String getType(Uri uri) { return null; }
    @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues values, String where, String[] args) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String where, String[] args) { throw new UnsupportedOperationException(); }
}
