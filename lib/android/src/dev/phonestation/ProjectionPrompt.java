package dev.phonestation;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import java.util.UUID;

/** 系统确认框由用户点开。后台直接拉起失败时，通知仍是同一次确认的入口。 */
final class ProjectionPrompt {
    static final int NOTE = 9101;
    private static final String CHANNEL = "projection-consent";

    private ProjectionPrompt() {}

    static void show(Context context, String sessionId) {
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (manager == null) {
            return;
        }
        NotificationChannel channel = new NotificationChannel(CHANNEL, StationText.translate("投屏"), NotificationManager.IMPORTANCE_HIGH);
        channel.setShowBadge(false);
        manager.createNotificationChannel(channel);
        UUID instance = ProjectionSessions.instanceFor(sessionId);
        if (instance == null) {
            return;
        }
        Intent open = new Intent(context, ProjectionConsentActivity.class);
        open.setData(Uri.parse(ProjectionSessions.intentData(instance)));
        open.putExtra("sessionId", sessionId);
        open.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        PendingIntent tap = PendingIntent.getActivity(context, instance.hashCode(), open, PendingIntent.FLAG_IMMUTABLE);
        Notification note = new Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_station)
                .setContentTitle(StationText.translate("允许这次投屏"))
                .setContentText(StationText.translate("点按后在系统对话框里确认。这次只读，安全界面仍是黑的。"))
                .setContentIntent(tap)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_STATUS)
                .build();
        manager.notify(NOTE, note);
        try {
            context.startActivity(open);
        } catch (RuntimeException ignored) {
            // 系统拦住后台界面时，用户仍可从通知进入同一次确认。
        }
    }

    static void hide(Context context) {
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (manager != null) {
            manager.cancel(NOTE);
        }
    }

    static final int STILL_NOTE = 9104;

    /** 单帧确认用另一条通知，避免关掉正在进行的投屏确认。 */
    static void showStill(Context context, String requestId, UUID instance) {
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (manager == null || instance == null) {
            return;
        }
        NotificationChannel channel = new NotificationChannel(CHANNEL, StationText.translate("截图"), NotificationManager.IMPORTANCE_HIGH);
        channel.setShowBadge(false);
        manager.createNotificationChannel(channel);
        Intent open = new Intent(context, ProjectionConsentActivity.class);
        open.setData(Uri.parse(ProjectionSessions.intentData(instance)));
        open.putExtra("mode", "still");
        open.putExtra("requestId", requestId);
        open.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        PendingIntent tap = PendingIntent.getActivity(context, instance.hashCode() ^ 0x5354494c, open, PendingIntent.FLAG_IMMUTABLE);
        Notification note = new Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_station)
                .setContentTitle(StationText.translate("允许这次截图"))
                .setContentText(StationText.translate("点按后在系统对话框里确认。只保存这一帧。"))
                .setContentIntent(tap)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_STATUS)
                .build();
        manager.notify(STILL_NOTE, note);
        try {
            context.startActivity(open);
        } catch (RuntimeException ignored) {
            // 系统拦住后台界面时，用户仍可从通知进入同一次确认。
        }
    }

    static void hideStill(Context context) {
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (manager != null) {
            manager.cancel(STILL_NOTE);
        }
    }
}
