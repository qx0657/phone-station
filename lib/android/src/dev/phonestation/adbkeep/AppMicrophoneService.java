package dev.phonestation.adbkeep;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;
import dev.phonestation.adbkeep.link.DirectAddress;
import dev.phonestation.adbkeep.link.LocalLink;
import java.util.concurrent.atomic.AtomicBoolean;

/** 前台收音。声音只发给已经配对、并且记住了地址的电脑，不走公网中继。 */
public final class AppMicrophoneService extends Service {
    static final int NOTE = 9103;
    private static final String CHANNEL = "app-microphone";
    private final AtomicBoolean stopping = new AtomicBoolean();
    private final AtomicBoolean released = new AtomicBoolean();
    private AudioRecord recorder;
    private LocalLink.Session session;
    private Thread worker;

    static void start(Context context) {
        context.startForegroundService(new Intent(context, AppMicrophoneService.class));
    }

    static void stop(Context context) {
        context.startService(new Intent(context, AppMicrophoneService.class).setAction("stop"));
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        enterForeground();
        if (intent != null && "stop".equals(intent.getAction())) {
            shutdown();
            return START_NOT_STICKY;
        }
        if (!AppMic.take() || checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            shutdown();
            return START_NOT_STICKY;
        }
        worker = new Thread(this::capture, "app-microphone");
        worker.start();
        return START_NOT_STICKY;
    }

    private void capture() {
        try {
            java.nio.file.Path file = getFilesDir().toPath().resolve("link-direct");
            DirectAddress address = DirectAddress.load(file);
            if (address == null) {
                Log.i("app-mic", "no remembered computer");
                return;
            }
            session = FileMcpService.openMicrophone(address.host, address.port);
            session.writeRaw(AppMic.HEADER.clone());
            int min = AudioRecord.getMinBufferSize(48_000, AudioFormat.CHANNEL_IN_STEREO, AudioFormat.ENCODING_PCM_16BIT);
            if (min < 1) {
                return;
            }
            recorder = new AudioRecord.Builder()
                    .setAudioSource(MediaRecorder.AudioSource.MIC)
                    .setAudioFormat(new AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(48_000)
                            .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
                            .build())
                    .setBufferSizeInBytes(Math.max(min, AppMic.BLOCK * 4))
                    .build();
            if (recorder.getState() != AudioRecord.STATE_INITIALIZED) {
                return;
            }
            recorder.startRecording();
            byte[] block = new byte[AppMic.BLOCK];
            while (!stopping.get()) {
                int count = recorder.read(block, 0, block.length);
                if (count == AppMic.BLOCK) {
                    session.writeRaw(block.clone());
                } else if (count < 0) {
                    return;
                }
            }
        } catch (Exception error) {
            Log.i("app-mic", "stopped");
        } finally {
            shutdown();
        }
    }

    private void enterForeground() {
        NotificationManager manager = getSystemService(NotificationManager.class);
        if (manager != null) {
            NotificationChannel channel = new NotificationChannel(CHANNEL, StationText.translate("麦克风"), NotificationManager.IMPORTANCE_LOW);
            channel.setShowBadge(false);
            channel.setSound(null, null);
            manager.createNotificationChannel(channel);
        }
        Intent stop = new Intent(this, AppMicrophoneService.class);
        stop.setAction("stop");
        PendingIntent action = PendingIntent.getService(this, NOTE, stop, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        Notification notification = new Notification.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_station)
                .setContentTitle(StationText.translate("正在收音"))
                .setContentText(StationText.translate("标准模式经局域网送给电脑。点按停止。"))
                .setContentIntent(action)
                .setOngoing(true)
                .build();
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTE, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE);
        } else {
            startForeground(NOTE, notification);
        }
    }

    private void shutdown() {
        stopping.set(true);
        if (Looper.myLooper() != Looper.getMainLooper()) {
            new Handler(Looper.getMainLooper()).post(this::release);
            return;
        }
        release();
    }

    private void release() {
        if (!released.compareAndSet(false, true)) {
            return;
        }
        try {
            if (recorder != null) {
                recorder.stop();
                recorder.release();
            }
        } catch (RuntimeException ignored) {
        }
        recorder = null;
        if (session != null) {
            session.close();
            session = null;
        }
        stopForeground(STOP_FOREGROUND_REMOVE);
        stopSelf();
    }

    @Override
    public void onDestroy() {
        shutdown();
        super.onDestroy();
    }
}
