package dev.phonestation;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Private receiver, reached only through our immutable active-microphone notification PendingIntent. */
public final class MicrophoneStopReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
        PendingResult async = goAsync();
        Context app = context.getApplicationContext();
        String id = intent == null ? null : intent.getStringExtra("sessionId");
        long epoch = intent == null ? -1L : intent.getLongExtra("epoch", -1L);
        String data = intent == null || intent.getData() == null ? null : intent.getData().toString();
        new Thread(() -> {
            try {
                MicrophoneProvider.stopOwned(app, id, MicrophoneProvider.parseStop(data), epoch);
            } finally {
                async.finish();
            }
        }, "station-mic-stop").start();
    }
}
