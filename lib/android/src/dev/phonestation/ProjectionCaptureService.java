package dev.phonestation;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.graphics.Rect;
import android.hardware.display.DisplayManager;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaFormat;
import android.media.projection.MediaProjection;
import android.media.projection.MediaProjectionManager;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.util.Log;
import android.view.Display;
import android.view.Surface;
import android.view.WindowManager;
import android.net.Uri;
import java.net.URI;
import java.nio.ByteBuffer;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import javax.net.ssl.SSLSocketFactory;
import org.java_websocket.client.WebSocketClient;
import org.java_websocket.drafts.Draft_6455;
import org.java_websocket.handshake.ServerHandshake;

/**
 * 标准模式的只读投屏。用户刚确认的 MediaProjection 只用于这一次，
 * 画面走现有中继屏幕桥，控制包直接丢掉，不注入，也不绕过 FLAG_SECURE。
 */
public final class ProjectionCaptureService extends Service {
    static final int NOTE = 9102;
    private static final String CHANNEL = "projection-capture";

    private static final class Launch {
        final int code;
        final Intent data;
        final ProjectionHandoff.Request request;

        Launch(int code, Intent data, ProjectionHandoff.Request request) {
            this.code = code;
            this.data = data;
            this.request = request;
        }
    }

    private static final Map<UUID, Launch> LAUNCHES = new HashMap<>();

    private final AtomicBoolean stopping = new AtomicBoolean();
    private final AtomicBoolean released = new AtomicBoolean();
    private MediaProjection projection;
    private MediaCodec codec;
    private Surface surface;
    private android.hardware.display.VirtualDisplay display;
    private WebSocketClient socket;
    private String sessionId = "";
    private UUID instance;
    private Runnable releaseHook;
    private Thread worker;
    private static volatile ProjectionCaptureService active;
    private final Object mediaLock = new Object();
    private final AtomicBoolean resize = new AtomicBoolean();
    private volatile int streamWidth;
    private volatile int streamHeight;
    private volatile int streamDpi;
    private volatile int pendingWidth;
    private volatile int pendingHeight;
    private volatile int pendingDpi;
    private volatile boolean framesReady;
    private DisplayManager.DisplayListener displayListener;

    static void begin(Context context, int resultCode, Intent data, ProjectionHandoff.Request request) {
        if (request == null || request.instance == null) {
            return;
        }
        synchronized (LAUNCHES) {
            LAUNCHES.put(request.instance, new Launch(resultCode, data, request));
        }
        Intent start = new Intent(context, ProjectionCaptureService.class);
        start.setData(Uri.parse(ProjectionSessions.intentData(request.instance)));
        start.putExtra("sessionId", request.sessionId);
        context.startForegroundService(start);
    }

    private static Launch takeLaunch(UUID key) {
        if (key == null) {
            return null;
        }
        synchronized (LAUNCHES) {
            return LAUNCHES.remove(key);
        }
    }

    @Override
    public void onCreate() {
        super.onCreate();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        UUID arrived = ProjectionSessions.parseInstance(intent == null ? null : intent.getDataString());
        String extraId = intent == null ? null : intent.getStringExtra("sessionId");
        String arrivedId = extraId == null ? "" : extraId;
        if (intent != null && "stop".equals(intent.getAction())) {
            if (ProjectionSessions.acceptOwnerStop(arrivedId, arrived)) {
                shutdownOwned(arrived);
            }
            return START_NOT_STICKY;
        }
        if (ProjectionSessions.acceptStart(arrivedId, arrived) != ProjectionSessions.Arrival.BEGIN) {
            takeLaunch(arrived);
            return START_NOT_STICKY;
        }
        Launch launch = takeLaunch(arrived);
        if (launch == null || launch.data == null || !ScreenRoute.accepted(launch.code) || ProjectionSessions.stopRequested(arrivedId)) {
            ProjectionSessions.failed(arrivedId);
            return START_NOT_STICKY;
        }
        int code = launch.code;
        Intent data = launch.data;
        ProjectionHandoff.Request request = launch.request;
        sessionId = request.sessionId;
        instance = request.instance;
        releaseHook = () -> shutdownOwned(instance);
        ProjectionSessions.hook(releaseHook);
        enterForeground();
        MediaProjectionManager manager = getSystemService(MediaProjectionManager.class);
        if (manager == null) {
            ProjectionSessions.failed(sessionId);
            shutdownOwned(instance);
            return START_NOT_STICKY;
        }
        try {
            projection = manager.getMediaProjection(code, data);
        } catch (RuntimeException error) {
            Log.w("projection", "consent", error);
            projection = null;
        }
        if (projection == null) {
            ProjectionSessions.failed(sessionId);
            shutdownOwned(instance);
            return START_NOT_STICKY;
        }
        UUID owned = instance;
        String ownedId = sessionId;
        ProjectionGate.bind(ownedId);
        projection.registerCallback(new MediaProjection.Callback() {
            @Override
            public void onStop() {
                if (!ProjectionGate.owns(ownedId)) {
                    return;
                }
                if (ProjectionSessions.acceptOwnerStop(ownedId, owned)) {
                    shutdownOwned(owned);
                }
            }
        }, new Handler(Looper.getMainLooper()));
        ProjectionGate.onCallback(ownedId);
        int[] size;
        int dpi;
        try {
            int[] raw = displaySize();
            size = ScreenRoute.frameSize(raw[0], raw[1]);
            dpi = Math.max(1, raw[2]);
            prepareEncoder(size[0], size[1], dpi);
        } catch (RuntimeException error) {
            Log.w("projection", "encoder", error);
            ProjectionSessions.failed(sessionId);
            shutdownOwned(instance);
            return START_NOT_STICKY;
        }
        streamWidth = size[0];
        streamHeight = size[1];
        streamDpi = dpi;
        active = this;
        watchDisplay();
        ProjectionPrompt.hide(this);
        String endpoint = request.endpoint;
        String pin = request.pin;
        String token = request.token;
        int width = size[0];
        int height = size[1];
        worker = new Thread(() -> stream(endpoint, pin, token, width, height), "projection-capture");
        worker.start();
        return START_NOT_STICKY;
    }

    private void stream(String endpoint, String pin, String token, int width, int height) {
        try {
            String uri = ScreenRoute.screenUri(endpoint, sessionId);
            CountDownLatch opened = new CountDownLatch(1);
            CountDownLatch ready = new CountDownLatch(1);
            WebSocketClient client = new WebSocketClient(URI.create(uri), new Draft_6455(Collections.emptyList(), 8 * 1024 * 1024),
                    Collections.singletonMap("Authorization", "Bearer " + token), 10_000) {
                @Override
                public void onOpen(ServerHandshake handshake) {
                    opened.countDown();
                }

                @Override
                public void onMessage(String text) {}

                @Override
                public void onMessage(ByteBuffer bytes) {
                    // 空包是电脑已经接上。其余控制包丢掉，不注入。
                    int remaining = bytes == null ? 0 : bytes.remaining();
                    if (!ScreenPackets.dropControl(remaining)) {
                        ready.countDown();
                    }
                }

                @Override
                public void onClose(int code, String reason, boolean remote) {
                    opened.countDown();
                    ready.countDown();
                    stopping.set(true);
                }

                @Override
                public void onError(Exception error) {
                    opened.countDown();
                    ready.countDown();
                }
            };
            SSLSocketFactory tls = RelayTls.context(pin).getSocketFactory();
            client.setSocketFactory(tls);
            client.setDaemon(true);
            client.setTcpNoDelay(true);
            client.setConnectionLostTimeout(0);
            socket = client;
            client.connect();
            if (!opened.await(10, TimeUnit.SECONDS) || !client.isOpen() || !ready.await(15, TimeUnit.SECONDS) || stopping.get()) {
                ProjectionSessions.failed(sessionId);
                return;
            }
            client.send(ScreenPackets.codec());
            client.send(ScreenPackets.audioOff());
            client.send(ScreenPackets.session(width, height));
            framesReady = true;
            ProjectionSessions.capturing(sessionId);
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            boolean configured = false;
            while (!stopping.get()) {
                if (resize.get()) {
                    synchronized (mediaLock) {
                        if (resize.getAndSet(false) && projection != null && !stopping.get()) {
                            int nextWidth = pendingWidth;
                            int nextHeight = pendingHeight;
                            int nextDpi = pendingDpi;
                            try {
                                releaseCodec();
                                client.send(ScreenPackets.session(nextWidth, nextHeight));
                                prepareEncoder(nextWidth, nextHeight, nextDpi);
                                streamWidth = nextWidth;
                                streamHeight = nextHeight;
                                streamDpi = nextDpi;
                                configured = false;
                            } catch (Exception error) {
                                Log.w("projection", "resize");
                                stopping.set(true);
                                ProjectionSessions.failed(sessionId);
                                break;
                            }
                        }
                    }
                }
                if (stopping.get()) {
                    break;
                }
                MediaCodec current = codec;
                if (current == null) {
                    continue;
                }
                int index = current.dequeueOutputBuffer(info, 10_000);
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    if (sendFormat(client)) {
                        configured = true;
                    }
                    continue;
                }
                if (index < 0) {
                    continue;
                }
                ByteBuffer encoded = current.getOutputBuffer(index);
                try {
                    if (encoded != null && info.size > 0 && (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                        client.send(ScreenPackets.video(ScreenPackets.CONFIG, ScreenPackets.annexB(copy(encoded, info))));
                        configured = true;
                    } else if (encoded != null && info.size > 0) {
                        boolean key = (info.flags & MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0;
                        byte[] payload = ScreenPackets.annexB(copy(encoded, info));
                        if (!configured && key) {
                            client.send(ScreenPackets.video(ScreenPackets.CONFIG, payload));
                            configured = true;
                        }
                        if (configured) {
                            long pts = Math.max(0, info.presentationTimeUs);
                            client.send(ScreenPackets.video(ScreenPackets.pictureFlags(pts, key), payload));
                        }
                    }
                } finally {
                    current.releaseOutputBuffer(index, false);
                }
            }
        } catch (Exception error) {
            Log.w("projection", "stream");
            ProjectionSessions.failed(sessionId);
        } finally {
            stopping.set(true);
            releaseOnce();
        }
    }

    private boolean sendFormat(WebSocketClient client) throws Exception {
        MediaFormat format = codec.getOutputFormat();
        ByteBuffer first = format.getByteBuffer("csd-0");
        ByteBuffer second = format.getByteBuffer("csd-1");
        if (first == null && second == null) {
            return false;
        }
        byte[] sps = first == null ? new byte[0] : copy(first, first.remaining());
        byte[] pps = second == null ? new byte[0] : copy(second, second.remaining());
        byte[] both = new byte[sps.length + pps.length];
        System.arraycopy(sps, 0, both, 0, sps.length);
        System.arraycopy(pps, 0, both, sps.length, pps.length);
        client.send(ScreenPackets.video(ScreenPackets.CONFIG, ScreenPackets.annexB(both)));
        return true;
    }

    static byte[] snapshotPng() {
        ProjectionCaptureService service = active;
        if (service == null) {
            return null;
        }
        synchronized (service.mediaLock) {
            if (service.projection == null || service.stopping.get() || !service.framesReady) {
                return null;
            }
            try {
                ProjectionGate.onGrab(service.sessionId);
                return ProjectionFrames.grabAttached(service.display, service.surface, service.streamWidth, service.streamHeight);
            } catch (RuntimeException ignored) {
                return null;
            }
        }
    }

    private void watchDisplay() {
        DisplayManager manager = getSystemService(DisplayManager.class);
        if (manager == null || displayListener != null) {
            return;
        }
        displayListener = new DisplayManager.DisplayListener() {
            @Override public void onDisplayAdded(int displayId) {}
            @Override public void onDisplayRemoved(int displayId) {}
            @Override public void onDisplayChanged(int displayId) {
                if (displayId != Display.DEFAULT_DISPLAY || stopping.get()) {
                    return;
                }
                try {
                    int[] raw = displaySize();
                    int[] next = ScreenRoute.frameSize(raw[0], raw[1]);
                    if (!ProjectionShot.sizeChanged(streamWidth, streamHeight, next[0], next[1])) {
                        return;
                    }
                    pendingWidth = next[0];
                    pendingHeight = next[1];
                    pendingDpi = Math.max(1, raw[2]);
                    resize.set(true);
                } catch (RuntimeException ignored) {
                }
            }
        };
        manager.registerDisplayListener(displayListener, new Handler(Looper.getMainLooper()));
    }

    private void unwatchDisplay() {
        DisplayManager manager = getSystemService(DisplayManager.class);
        if (manager != null && displayListener != null) {
            manager.unregisterDisplayListener(displayListener);
        }
        displayListener = null;
    }

    private void releaseCodec() {
        try {
            if (codec != null) {
                codec.stop();
                codec.release();
            }
        } catch (RuntimeException ignored) {
        }
        codec = null;
        try {
            if (surface != null) {
                surface.release();
            }
        } catch (RuntimeException ignored) {
        }
        surface = null;
    }

    private void releaseEncoder() {
        try {
            if (display != null) {
                display.release();
            }
        } catch (RuntimeException ignored) {
        }
        display = null;
        releaseCodec();
    }

    private void prepareEncoder(int width, int height, int dpi) {
        MediaFormat format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height);
        format.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface);
        format.setInteger(MediaFormat.KEY_BIT_RATE, 2_000_000);
        format.setInteger(MediaFormat.KEY_FRAME_RATE, 30);
        format.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1);
        format.setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0);
        try {
            codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
            surface = codec.createInputSurface();
            codec.start();
            if (display == null) {
                ProjectionGate.onCreate(sessionId);
                display = projection.createVirtualDisplay("phone-station", width, height, dpi, ScreenRoute.DISPLAY_FLAGS, surface, null, null);
            } else {
                ProjectionGate.onResize(sessionId);
                display.setSurface(surface);
                display.resize(width, height, dpi);
            }
        } catch (Exception error) {
            throw new IllegalStateException("encoder", error);
        }
    }

    private int[] displaySize() {
        WindowManager windows = getSystemService(WindowManager.class);
        if (windows == null) {
            throw new IllegalStateException("display");
        }
        int width;
        int height;
        if (Build.VERSION.SDK_INT >= 30) {
            Rect bounds = windows.getCurrentWindowMetrics().getBounds();
            width = bounds.width();
            height = bounds.height();
        } else {
            DisplayMetrics metrics = new DisplayMetrics();
            windows.getDefaultDisplay().getRealMetrics(metrics);
            width = metrics.widthPixels;
            height = metrics.heightPixels;
        }
        return new int[] {width, height, getResources().getDisplayMetrics().densityDpi};
    }

    private void enterForeground() {
        NotificationManager manager = getSystemService(NotificationManager.class);
        if (manager != null) {
            NotificationChannel channel = new NotificationChannel(CHANNEL, StationText.translate("投屏"), NotificationManager.IMPORTANCE_LOW);
            channel.setShowBadge(false);
            channel.setSound(null, null);
            manager.createNotificationChannel(channel);
        }
        Intent stop = new Intent(this, ProjectionCaptureService.class);
        stop.setAction("stop");
        if (instance != null) {
            stop.setData(Uri.parse(ProjectionSessions.intentData(instance)));
            stop.putExtra("sessionId", sessionId);
        }
        PendingIntent action = PendingIntent.getService(this, instance == null ? NOTE : instance.hashCode(), stop, PendingIntent.FLAG_IMMUTABLE);
        Notification notification = new Notification.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_station)
                .setContentTitle(StationText.translate("正在投屏"))
                .setContentText(StationText.translate("标准模式只读，安全界面仍是黑的。点按停止。"))
                .setContentIntent(action)
                .setOngoing(true)
                .build();
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTE, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
        } else {
            startForeground(NOTE, notification);
        }
    }

    private void shutdownOwned(UUID expected) {
        if (expected == null || !expected.equals(instance)) {
            return;
        }
        stopping.set(true);
        try {
            if (socket != null) {
                socket.close();
            }
        } catch (RuntimeException ignored) {
        }
        Thread running = worker;
        if (running == null || !running.isAlive() || running == Thread.currentThread()) {
            releaseOnce();
        }
    }

    private void releaseOnce() {
        if (!released.compareAndSet(false, true)) {
            return;
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            releaseAndStop();
        } else {
            new Handler(Looper.getMainLooper()).post(this::releaseAndStop);
        }
    }

    private void releaseAndStop() {
        UUID owned = instance;
        String ownedId = sessionId;
        synchronized (mediaLock) {
            framesReady = false;
            if (active == this) {
                active = null;
            }
            unwatchDisplay();
            ProjectionGate.clear(sessionId);
            releaseEncoder();
            try {
                if (projection != null) {
                    projection.stop();
                }
            } catch (RuntimeException ignored) {
            }
            projection = null;
        }
        if (owned != null && owned.equals(instance) && !ownedId.isEmpty()) {
            ProjectionSessions.stopped(ownedId);
        }
        ProjectionPrompt.hide(this);
        stopForeground(STOP_FOREGROUND_REMOVE);
        stopSelf();
    }

    @Override
    public void onDestroy() {
        ProjectionSessions.unhook(releaseHook);
        shutdownOwned(instance);
        super.onDestroy();
    }

    private static byte[] copy(ByteBuffer buffer, MediaCodec.BufferInfo info) {
        ByteBuffer slice = buffer.duplicate();
        slice.position(info.offset);
        slice.limit(info.offset + info.size);
        return copy(slice, info.size);
    }

    private static byte[] copy(ByteBuffer buffer, int size) {
        ByteBuffer slice = buffer.duplicate();
        byte[] out = new byte[Math.max(0, size)];
        slice.get(out);
        return out;
    }
}
