import android.content.AttributionSource;
import android.content.Context;
import android.content.ContextWrapper;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.os.Process;

import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Single-process Android 15 shell microphone agent.
 * Runs under adb shell UID 2000 via app_process, acquires the phone-owned
 * MicrophoneProvider lease over Binder, captures 48 kHz stereo PCM16 via
 * AudioRecord, confirms readiness before emitting "PSM1" + PCM to raw stdout,
 * and tears down cleanly when either Mac heartbeat or phone lease ends.
 */
public final class MicrophoneAgent {
    private static final String AUTHORITY = "dev.phonestation.adbkeep.microphone";
    private static final long PULSE_TIMEOUT_NS = 4_000_000_000L;

    private static final class ShellContext extends ContextWrapper {
        private final AttributionSource attr;

        ShellContext(Context base, AttributionSource attr) {
            super(base);
            this.attr = attr;
        }

        @Override public String getPackageName() { return "com.android.shell"; }
        @Override public String getOpPackageName() { return "com.android.shell"; }
        @Override public AttributionSource getAttributionSource() { return attr; }
        @Override public Context getApplicationContext() { return this; }
    }

    private final String sessionId;
    private final int audioSource;
    private final OutputStream rawOut;
    private final AtomicBoolean stopping = new AtomicBoolean(false);
    private final AtomicBoolean exiting = new AtomicBoolean(false);
    private final CountDownLatch desktopReady = new CountDownLatch(1);
    private final CountDownLatch phoneReady = new CountDownLatch(1);

    private volatile long lastDesktopPulseNs;
    private volatile long lastPhonePulseNs;
    private volatile Object activityManager;
    private volatile IBinder providerToken;
    private volatile Object provider;
    private volatile Method callMethod;
    private volatile AttributionSource attribution;
    private volatile ParcelFileDescriptor leasePfd;
    private volatile AudioRecord audioRecord;
    private volatile boolean leaseHeld;

    private MicrophoneAgent(String sessionId, int audioSource, OutputStream rawOut) {
        this.sessionId = sessionId;
        this.audioSource = audioSource;
        this.rawOut = rawOut;
    }

    public static void main(String[] args) {
        // Reserve raw FD 1 strictly for binary "PSM1" + PCM frames.
        OutputStream rawOut = new FileOutputStream(FileDescriptor.out);
        System.setOut(System.err);

        if (args.length != 2 || !MicrophoneAgentCore.validSession(args[0])) {
            System.err.println("PS_ERR:unavailable");
            System.err.println("microphone: invalid session or mode");
            System.exit(2);
        }
        int source = MicrophoneAgentCore.audioSourceForMode(args[1]);
        if (source < 0) {
            System.err.println("PS_ERR:unavailable");
            System.err.println("microphone: unsupported capture mode");
            System.exit(2);
        }

        MicrophoneAgent agent = new MicrophoneAgent(args[0], source, rawOut);
        agent.run();
    }

    private void run() {
        long t0 = System.nanoTime();
        startDesktopPulseWatcher();

        try {
            exemptHiddenApi();
            Looper.prepareMainLooper();
            Class<?> atClass = Class.forName("android.app.ActivityThread");
            Object at = atClass.getMethod("systemMain").invoke(null);
            Context sysCtx = (Context) atClass.getMethod("getSystemContext").invoke(at);

            Class<?> amClass = Class.forName("android.app.ActivityManager");
            activityManager = amClass.getMethod("getService").invoke(null);
            providerToken = new Binder();
            Object holder = activityManager.getClass()
                    .getMethod("getContentProviderExternal", String.class, int.class, IBinder.class, String.class)
                    .invoke(activityManager, AUTHORITY, 0, providerToken, "*phone-station*");
            if (holder == null) {
                failWithCode("updatePhone", "microphone provider not found");
                return;
            }
            provider = holder.getClass().getField("provider").get(holder);
            if (provider == null) {
                failWithCode("updatePhone", "microphone provider binder missing");
                return;
            }
            attribution = new AttributionSource.Builder(Process.myUid())
                    .setPackageName("com.android.shell")
                    .build();
            Method openFile = provider.getClass().getMethod("openFile",
                    AttributionSource.class, Uri.class, String.class, Class.forName("android.os.ICancellationSignal"));
            callMethod = provider.getClass().getMethod("call",
                    AttributionSource.class, String.class, String.class, String.class, Bundle.class);

            Uri leaseUri = Uri.parse("content://" + AUTHORITY + "/lease/" + sessionId);
            try {
                leasePfd = (ParcelFileDescriptor) openFile.invoke(provider, attribution, leaseUri, "r", null);
            } catch (InvocationTargetException e) {
                Throwable cause = e.getCause() != null ? e.getCause() : e;
                String code = MicrophoneAgentCore.denialCode(cause.getMessage());
                failWithCode(code, "lease denied: " + cause.getMessage());
                return;
            }
            if (leasePfd == null) {
                failWithCode("unavailable", "lease pipe was null");
                return;
            }
            leaseHeld = true;
            startPhonePulseWatcher(leasePfd);

            if (!phoneReady.await(4, TimeUnit.SECONDS) || !desktopReady.await(4, TimeUnit.SECONDS)) {
                failWithCode("unavailable", "pulse handshake timed out");
                return;
            }
            if (stopping.get()) {
                shutdownAndExit(0);
                return;
            }
            long tLease = System.nanoTime();
            startPulseTimeoutWatchdog();

            int minBuf = AudioRecord.getMinBufferSize(
                    MicrophoneAgentCore.SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_STEREO,
                    AudioFormat.ENCODING_PCM_16BIT);
            if (minBuf <= 0) {
                failWithCode("unavailable", "AudioRecord min buffer unavailable: " + minBuf);
                return;
            }
            int bufSize = Math.max(minBuf, MicrophoneAgentCore.BLOCK_BYTES * 8);
            AudioRecord record = new AudioRecord.Builder()
                    .setContext(new ShellContext(sysCtx, attribution))
                    .setAudioSource(audioSource)
                    .setAudioFormat(new AudioFormat.Builder()
                            .setSampleRate(MicrophoneAgentCore.SAMPLE_RATE)
                            .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .build())
                    .setBufferSizeInBytes(bufSize)
                    .build();
            audioRecord = record;
            if (record.getState() != AudioRecord.STATE_INITIALIZED) {
                failWithCode("unavailable", "AudioRecord failed to initialize");
                return;
            }
            record.startRecording();
            long tRecInit = System.nanoTime();

            final long[] tFirstBlock = new long[1];
            String denied = MicrophoneAgentCore.streamAudio(
                    (buffer, offset, length) -> {
                        int n = record.read(buffer, offset, length);
                        return n > 0 ? n : -1;
                    },
                    rawOut,
                    () -> {
                        Bundle reply = (Bundle) callMethod.invoke(provider, attribution, AUTHORITY, "ready", sessionId, null);
                        String state = reply != null ? reply.getString("phone_station_microphone") : null;
                        if ("ready".equals(state)) {
                            return null;
                        }
                        return MicrophoneAgentCore.denialCode(state);
                    },
                    stopping::get,
                    () -> tFirstBlock[0] = System.nanoTime(),
                    () -> {
                        long tReady = System.nanoTime();
                        System.err.println("timing lease_ms=" + ms(tLease - t0)
                                + " rec_init_ms=" + ms(tRecInit - tLease)
                                + " first_block_ms=" + ms(tFirstBlock[0] - tRecInit)
                                + " ready_ms=" + ms(tReady - tFirstBlock[0])
                                + " total_ms=" + ms(tReady - t0));
                        System.err.flush();
                    }
            );
            if (denied != null) {
                failWithCode(denied, "ready denied: " + denied);
                return;
            }
            shutdownAndExit(0);
        } catch (Throwable t) {
            if (stopping.get()) {
                shutdownAndExit(0);
                return;
            }
            Throwable cause = (t instanceof InvocationTargetException && t.getCause() != null) ? t.getCause() : t;
            String code = MicrophoneAgentCore.denialCode(cause.getMessage());
            failWithCode(code, cause.getClass().getSimpleName() + ": " + cause.getMessage());
        }
    }

    private void startDesktopPulseWatcher() {
        Thread thread = new Thread(() -> {
            try (FileInputStream in = new FileInputStream(FileDescriptor.in)) {
                while (!stopping.get()) {
                    int b = in.read();
                    if (b != 1) { break; }
                    lastDesktopPulseNs = System.nanoTime();
                    desktopReady.countDown();
                }
            } catch (IOException ignored) {
            }
            shutdownAndExit(0);
        }, "mic-desktop-pulse");
        thread.setDaemon(true);
        thread.start();
    }

    private void startPhonePulseWatcher(ParcelFileDescriptor pfd) {
        Thread thread = new Thread(() -> {
            try (FileInputStream in = new FileInputStream(pfd.getFileDescriptor())) {
                while (!stopping.get()) {
                    int b = in.read();
                    if (b != 1) { break; }
                    lastPhonePulseNs = System.nanoTime();
                    phoneReady.countDown();
                }
            } catch (IOException ignored) {
            }
            shutdownAndExit(0);
        }, "mic-phone-pulse");
        thread.setDaemon(true);
        thread.start();
    }

    private void startPulseTimeoutWatchdog() {
        Thread thread = new Thread(() -> {
            while (!stopping.get()) {
                try {
                    Thread.sleep(250);
                } catch (InterruptedException e) {
                    return;
                }
                long now = System.nanoTime();
                if (now - lastDesktopPulseNs > PULSE_TIMEOUT_NS || now - lastPhonePulseNs > PULSE_TIMEOUT_NS) {
                    shutdownAndExit(1);
                    return;
                }
            }
        }, "mic-pulse-watchdog");
        thread.setDaemon(true);
        thread.start();
    }

    private void failWithCode(String code, String detail) {
        System.err.println("PS_ERR:" + code);
        System.err.println("microphone: " + detail);
        System.err.flush();
        shutdownAndExit(1);
    }

    private void shutdownAndExit(int code) {
        stopping.set(true);
        if (!exiting.compareAndSet(false, true)) {
            return;
        }
        Thread guard = new Thread(() -> {
            try { Thread.sleep(500); } catch (InterruptedException ignored) {}
            Runtime.getRuntime().halt(code);
        }, "mic-exit-guard");
        guard.setDaemon(true);
        guard.start();

        AudioRecord rec = audioRecord;
        audioRecord = null;
        if (rec != null) {
            try { rec.stop(); } catch (Throwable ignored) {}
            try { rec.release(); } catch (Throwable ignored) {}
        }
        if (leaseHeld && provider != null && callMethod != null && attribution != null) {
            leaseHeld = false;
            try {
                callMethod.invoke(provider, attribution, AUTHORITY, "release", sessionId, null);
            } catch (Throwable ignored) {}
        }
        ParcelFileDescriptor pfd = leasePfd;
        leasePfd = null;
        if (pfd != null) {
            try { pfd.close(); } catch (Throwable ignored) {}
        }
        if (activityManager != null && providerToken != null) {
            try {
                activityManager.getClass()
                        .getMethod("removeContentProviderExternalAsUser", String.class, IBinder.class, int.class)
                        .invoke(activityManager, AUTHORITY, providerToken, 0);
            } catch (Throwable ignored) {}
        }
        System.exit(code);
    }

    private static long ms(long nanos) {
        return Math.max(0L, nanos / 1_000_000L);
    }

    private static void exemptHiddenApi() {
        try {
            Class<?> runtimeClass = Class.forName("dalvik.system.VMRuntime");
            Object runtime = runtimeClass.getMethod("getRuntime").invoke(null);
            runtimeClass.getMethod("setHiddenApiExemptions", String[].class)
                    .invoke(runtime, new Object[]{new String[]{"L"}});
        } catch (Throwable ignored) {
        }
    }
}
