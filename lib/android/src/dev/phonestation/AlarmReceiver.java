package dev.phonestation;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public final class AlarmReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (!StationFeatures.master(context) || !KeeperService.needed(context)) {
            KeeperAlarm.cancel(context);
            return;
        }
        long wirelessNext = KeeperStore.isEnabled(context) ? KeeperEngine.tick(context) : -1L;
        long helperNext = BuiltInHelperManager.tick(context);
        long next = KeeperService.combineDelay(wirelessNext, helperNext);
        if (next >= 0L) {
            KeeperAlarm.schedule(context, next);
        }
        KeeperService.start(context);
    }
}
