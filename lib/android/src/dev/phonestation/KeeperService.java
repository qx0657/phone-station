package dev.phonestation;

import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.res.Configuration;
import android.database.ContentObserver;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.provider.Settings;

public final class KeeperService extends Service {
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable tickTask = this::onTick;
    private ContentObserver settingObserver;
    private ConnectivityManager.NetworkCallback wifiCallback;
    private BroadcastReceiver screenReceiver;
    private boolean callbacksRegistered;
    private boolean probed;
    private long lastBeaconMs;

    static void start(Context context) {
        if (!StationFeatures.master(context)) { return; }
        Intent intent = new Intent(context, KeeperService.class);
        try {
            context.startForegroundService(intent);
        } catch (RuntimeException error) {
            android.util.Log.w(KeeperEngine.TAG, "start service failed", error);
            long next = KeeperEngine.tick(context);
            if (next >= 0L) {
                KeeperAlarm.schedule(context, next);
            }
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        StationNotifications.attachKeeper(this);
        StationNotifications.enter(this);
        if (!StationFeatures.master(this) || !KeeperStore.isEnabled(this)) {
            shutdown();
            return START_NOT_STICKY;
        }
        registerCallbacks();
        if (!probed) {
            probed = true;
            KeeperEngine.probeWrite(this);
        }
        onTick();
        maybeBeacon();
        return START_STICKY;
    }

    @Override
    public void onConfigurationChanged(Configuration configuration) {
        super.onConfigurationChanged(configuration);
        StationNotifications.update(this);
    }

    @Override
    public void onDestroy() {
        WirelessBeaconNudge.release();
        unregisterCallbacks();
        handler.removeCallbacksAndMessages(null);
        StationNotifications.detachKeeper(this);
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void onTick() {
        if (!StationFeatures.master(this) || !KeeperStore.isEnabled(this)) {
            shutdown();
            return;
        }
        long next = KeeperEngine.tick(this);
        if (next < 0L) {
            shutdown();
            return;
        }
        KeeperAlarm.schedule(this, next);
        handler.removeCallbacks(tickTask);
        handler.postDelayed(tickTask, next);
        StationNotifications.update(this);
        LinkDeviceNote.now(this);
    }

    private void shutdown() {
        KeeperAlarm.cancel(this);
        unregisterCallbacks();
        handler.removeCallbacksAndMessages(null);
        stopSelf();
    }

    private void registerCallbacks() {
        if (callbacksRegistered) {
            return;
        }
        callbacksRegistered = true;
        settingObserver = new ContentObserver(handler) {
            @Override
            public void onChange(boolean selfChange) {
                handler.removeCallbacks(tickTask);
                handler.post(tickTask);
            }
        };
        getContentResolver().registerContentObserver(
                Settings.Global.getUriFor("adb_wifi_enabled"), false, settingObserver);

        screenReceiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                handler.post(() -> maybeBeacon());
            }
        };
        IntentFilter screen = new IntentFilter(Intent.ACTION_SCREEN_ON);
        screen.addAction(Intent.ACTION_USER_PRESENT);
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            registerReceiver(screenReceiver, screen, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(screenReceiver, screen);
        }

        ConnectivityManager connectivity = getSystemService(ConnectivityManager.class);
        if (connectivity == null) {
            return;
        }
        wifiCallback = new ConnectivityManager.NetworkCallback() {
            @Override
            public void onAvailable(Network network) {
                handler.post(tickTask);
            }

            @Override
            public void onLost(Network network) {
                handler.post(tickTask);
            }
        };
        NetworkRequest request = new NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .build();
        connectivity.registerNetworkCallback(request, wifiCallback);
    }

    /** 开关已经开着时才请求重新应答。关着的开关仍由 tick 写回 1，这里不写 0。 */
    private void maybeBeacon() {
        if (!StationFeatures.master(this) || !KeeperStore.isEnabled(this)) {
            return;
        }
        PowerManager power = getSystemService(PowerManager.class);
        boolean interactive = power != null && power.isInteractive();
        long since = lastBeaconMs == 0L ? Long.MAX_VALUE : SystemClock.elapsedRealtime() - lastBeaconMs;
        if (!WirelessBeacon.pulse(
                true,
                KeeperEngine.adbEnabled(this),
                KeeperEngine.wifiAdbEnabled(this),
                KeeperEngine.wifiHandle(this) != -1L,
                interactive,
                since)) {
            return;
        }
        lastBeaconMs = SystemClock.elapsedRealtime();
        WirelessBeaconNudge.start(this, handler);
    }

    private void unregisterCallbacks() {
        if (!callbacksRegistered) {
            return;
        }
        callbacksRegistered = false;
        if (settingObserver != null) {
            getContentResolver().unregisterContentObserver(settingObserver);
            settingObserver = null;
        }
        if (wifiCallback != null) {
            ConnectivityManager connectivity = getSystemService(ConnectivityManager.class);
            if (connectivity != null) {
                connectivity.unregisterNetworkCallback(wifiCallback);
            }
            wifiCallback = null;
        }
        if (screenReceiver != null) {
            unregisterReceiver(screenReceiver);
            screenReceiver = null;
        }
    }
}
