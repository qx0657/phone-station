package dev.phonestation;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public final class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        StationFeatures.initialize(context);
        if (!StationFeatures.master(context)) { return; }
        if (KeeperService.needed(context)) {
            long wirelessNext = KeeperStore.isEnabled(context) ? KeeperEngine.tick(context) : -1L;
            long helperNext = BuiltInHelperManager.tick(context);
            long next = KeeperService.combineDelay(wirelessNext, helperNext);
            if (next >= 0L) {
                KeeperAlarm.schedule(context, next);
            }
            KeeperService.start(context);
        }
        if (KeeperStore.mcpEnabled(context) || RemoteStore.enabled(context)) {
            FileMcpService.start(context);
        }
    }
}
