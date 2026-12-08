package dev.phonestation.adbkeep;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Private receiver, reached only through our immutable active-microphone notification PendingIntent. */
public final class MicrophoneStopReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
        Context app = context.getApplicationContext();
        new Thread(() -> StationFeatures.set(app, StationFeatures.MICROPHONE, false), "station-mic-stop").start();
    }
}
