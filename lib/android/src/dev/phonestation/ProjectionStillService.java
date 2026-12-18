package dev.phonestation;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.graphics.Rect;
import android.media.projection.MediaProjection;
import android.media.projection.MediaProjectionManager;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.view.WindowManager;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;

/** 没有正在投屏时，用这一次的系统确认取一帧。确认不能留给下一次。 */
public final class ProjectionStillService extends Service {
    static final int NOTE = 9103;
    private static final String CHANNEL = "projection-still";

    private static final class Launch {
        final int code;
        final Intent data;
        final String requestId;
        final UUID instance;

        Launch(int code, Intent data, String requestId, UUID instance) {
            this.code = code;
            this.data = data;
            this.requestId = requestId;
            this.instance = instance;
        }
    }

    private static final Map<UUID, Launch> LAUNCHES = new HashMap<>();

    static void begin(Context context, int resultCode, Intent data, String requestId, UUID instance) {
        if (instance == null || requestId == null || data == null) {
            return;
        }
        synchronized (LAUNCHES) {
            LAUNCHES.put(instance, new Launch(resultCode, data, requestId, instance));
        }
        Intent start = new Intent(context, ProjectionStillService.class);
        start.setData(Uri.parse(ProjectionSessions.intentData(instance)));
        start.putExtra("requestId", requestId);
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
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        enterForeground();
        UUID arrived = ProjectionSessions.parseInstance(intent == null ? null : intent.getDataString());
        String requestId = intent == null ? null : intent.getStringExtra("requestId");
        Launch launch = takeLaunch(arrived);
        if (launch == null || requestId == null || !requestId.equals(launch.requestId)
                || launch.data == null || !ScreenRoute.accepted(launch.code)) {
            if (launch != null) {
                StillConsent.deny(launch.requestId, launch.instance, "没有允许这次截图");
            }
            finishForeground();
            return START_NOT_STICKY;
        }
        Launch owned = launch;
        new Thread(() -> capture(owned), "projection-still").start();
        return START_NOT_STICKY;
    }

    private void capture(Launch launch) {
        MediaProjection projection = null;
        try {
            MediaProjectionManager manager = getSystemService(MediaProjectionManager.class);
            if (manager == null) {
                StillConsent.deny(launch.requestId, launch.instance, "这一帧没有取到");
                return;
            }
            try {
                projection = manager.getMediaProjection(launch.code, launch.data);
            } catch (RuntimeException error) {
                projection = null;
            }
            if (projection == null) {
                StillConsent.deny(launch.requestId, launch.instance, "这一帧没有取到");
                return;
            }
            String consent = launch.requestId + "/" + launch.instance;
            java.util.concurrent.atomic.AtomicBoolean finished = new java.util.concurrent.atomic.AtomicBoolean();
            ProjectionGate.bind(consent);
            try {
                projection.registerCallback(new MediaProjection.Callback() {
                    @Override
                    public void onStop() {
                        if (finished.get() || !ProjectionGate.owns(consent)) {
                            return;
                        }
                        StillConsent.deny(launch.requestId, launch.instance, "这一帧没有取到");
                    }
                }, new Handler(Looper.getMainLooper()));
                ProjectionGate.onCallback(consent);
                int[] raw = displaySize();
                int[] size = ScreenRoute.frameSize(raw[0], raw[1]);
                byte[] png = ProjectionFrames.grab(projection, size[0], size[1], Math.max(1, raw[2]), consent);
                finished.set(true);
                StillConsent.complete(launch.requestId, launch.instance, png);
            } finally {
                finished.set(true);
                ProjectionGate.clear(consent);
            }
        } catch (RuntimeException error) {
            StillConsent.deny(launch.requestId, launch.instance, "这一帧没有取到");
        } finally {
            if (projection != null) {
                try {
                    projection.stop();
                } catch (RuntimeException ignored) {
                }
            }
            new Handler(Looper.getMainLooper()).post(this::finishForeground);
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
            NotificationChannel channel = new NotificationChannel(CHANNEL, StationText.translate("截图"), NotificationManager.IMPORTANCE_LOW);
            channel.setShowBadge(false);
            channel.setSound(null, null);
            manager.createNotificationChannel(channel);
        }
        Notification notification = new Notification.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_station)
                .setContentTitle(StationText.translate("正在截取这一帧"))
                .setContentText(StationText.translate("只保存这一帧。安全界面仍是黑的。"))
                .setOngoing(true)
                .build();
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTE, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
        } else {
            startForeground(NOTE, notification);
        }
    }

    private void finishForeground() {
        stopForeground(STOP_FOREGROUND_REMOVE);
        stopSelf();
    }
}
