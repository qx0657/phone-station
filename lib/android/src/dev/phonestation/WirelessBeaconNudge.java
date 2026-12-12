package dev.phonestation;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Handler;
import android.util.Log;

/** 短暂打开组播并发现已有的无线调试服务，促使系统重新应答。不登记第二条服务，也不改开关。 */
final class WirelessBeaconNudge {
    private static final String TYPE = "_adb-tls-connect._tcp.";
    private static final long HOLD_MS = 12_000L;
    private static int generation;
    private static WifiManager.MulticastLock lock;
    private static NsdManager nsd;
    private static NsdManager.DiscoveryListener listener;

    private WirelessBeaconNudge() {}

    static void start(Context context, Handler handler) {
        release();
        int ticket = ++generation;
        WifiManager wifi = context.getSystemService(WifiManager.class);
        if (wifi != null) {
            try {
                WifiManager.MulticastLock created = wifi.createMulticastLock("phonestation-adb");
                created.setReferenceCounted(false);
                created.acquire();
                lock = created;
            } catch (RuntimeException error) {
                Log.w(KeeperEngine.TAG, "multicast lock failed", error);
            }
        }
        NsdManager manager = context.getSystemService(NsdManager.class);
        if (manager != null) {
            NsdManager.DiscoveryListener created = new NsdManager.DiscoveryListener() {
                public void onDiscoveryStarted(String serviceType) {}
                public void onDiscoveryStopped(String serviceType) {}
                public void onStartDiscoveryFailed(String serviceType, int errorCode) {
                    Log.w(KeeperEngine.TAG, "wireless beacon discovery failed " + errorCode);
                }
                public void onStopDiscoveryFailed(String serviceType, int errorCode) {}
                public void onServiceFound(NsdServiceInfo serviceInfo) {}
                public void onServiceLost(NsdServiceInfo serviceInfo) {}
            };
            try {
                manager.discoverServices(TYPE, NsdManager.PROTOCOL_DNS_SD, created);
                nsd = manager;
                listener = created;
            } catch (RuntimeException error) {
                Log.w(KeeperEngine.TAG, "wireless beacon discovery failed", error);
            }
        }
        Log.i(KeeperEngine.TAG, "wireless beacon");
        handler.postDelayed(() -> {
            if (ticket == generation) {
                release();
            }
        }, HOLD_MS);
    }

    static void release() {
        generation++;
        NsdManager manager = nsd;
        NsdManager.DiscoveryListener current = listener;
        nsd = null;
        listener = null;
        if (manager != null && current != null) {
            try {
                manager.stopServiceDiscovery(current);
            } catch (RuntimeException error) {
                Log.w(KeeperEngine.TAG, "wireless beacon stop failed", error);
            }
        }
        WifiManager.MulticastLock held = lock;
        lock = null;
        if (held != null && held.isHeld()) {
            try {
                held.release();
            } catch (RuntimeException error) {
                Log.w(KeeperEngine.TAG, "multicast unlock failed", error);
            }
        }
    }
}
