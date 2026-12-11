package dev.phonestation.adbkeep;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.util.Log;

import dev.phonestation.adbkeep.link.DirectAddress;
import dev.phonestation.adbkeep.link.LocalLink;

import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Supplier;

/** 按记住的地址拨号。mDNS 只更新地址和端口，不新增信任。 */
final class DirectClient implements Runnable {
    private static final String TAG = "StationDirect";

    private final Context context;
    private final LinkPort port;
    private final Path file;
    private final Supplier<List<LocalLink.Device>> grants;
    private final AtomicBoolean stopped = new AtomicBoolean();
    private final Thread thread = new Thread(this, "direct-dial");
    private NsdManager nsd;
    private NsdManager.DiscoveryListener discovery;

    DirectClient(Context context, LinkPort port, Path file, Supplier<List<LocalLink.Device>> grants) {
        this.context = context;
        this.port = port;
        this.file = file;
        this.grants = grants;
    }

    void start() {
        startDiscovery();
        thread.start();
    }

    void stop() {
        stopped.set(true);
        stopDiscovery();
        thread.interrupt();
    }

    @Override
    public void run() {
        int failures = 0;
        while (!stopped.get()) {
            DirectAddress address = DirectAddress.load(file);
            if (!DirectAddress.shouldDial(address, DirectAddress.ids(grants.get()))) {
                failures = 0;
                if (!pause(1000)) {
                    return;
                }
                continue;
            }
            LocalLink.Session session = null;
            try {
                session = port.dialDirect(address.host, address.port);
                failures = 0;
                while (!stopped.get() && session.live()) {
                    if (!pause(500)) {
                        return;
                    }
                }
            } catch (InterruptedException error) {
                return;
            } catch (Exception error) {
                failures++;
                Log.i(TAG, "dial failed");
                if (!pause(DirectAddress.delayMillis(failures))) {
                    return;
                }
            } finally {
                if (session != null) {
                    session.close();
                }
            }
        }
    }

    private boolean pause(long millis) {
        if (stopped.get()) {
            return false;
        }
        try {
            Thread.sleep(millis);
            return !stopped.get();
        } catch (InterruptedException error) {
            return false;
        }
    }

    private void startDiscovery() {
        Object service = context.getSystemService(Context.NSD_SERVICE);
        if (!(service instanceof NsdManager)) {
            return;
        }
        nsd = (NsdManager) service;
        discovery = new NsdManager.DiscoveryListener() {
            @Override public void onDiscoveryStarted(String type) { }
            @Override public void onDiscoveryStopped(String type) { }
            @Override public void onStartDiscoveryFailed(String type, int error) { }
            @Override public void onStopDiscoveryFailed(String type, int error) { }
            @Override public void onServiceLost(NsdServiceInfo info) { }

            @Override
            public void onServiceFound(NsdServiceInfo info) {
                if (nsd == null || info == null || info.getServiceType() == null
                        || !info.getServiceType().contains("_phonestation._tcp")) {
                    return;
                }
                nsd.resolveService(info, new NsdManager.ResolveListener() {
                    @Override public void onResolveFailed(NsdServiceInfo serviceInfo, int error) { }

                    @Override
                    public void onServiceResolved(NsdServiceInfo resolved) {
                        remember(resolved);
                    }
                });
            }
        };
        try {
            nsd.discoverServices(DirectAddress.SERVICE, NsdManager.PROTOCOL_DNS_SD, discovery);
        } catch (RuntimeException error) {
            Log.i(TAG, "lookup unavailable");
        }
    }

    private void remember(NsdServiceInfo resolved) {
        if (resolved == null || resolved.getHost() == null) {
            return;
        }
        Map<String, byte[]> attributes = resolved.getAttributes();
        byte[] raw = attributes == null ? null : attributes.get("id");
        if (raw == null) {
            return;
        }
        String id = new String(raw, StandardCharsets.US_ASCII).trim();
        try {
            DirectAddress address = DirectAddress.discovered(resolved.getHost().getHostAddress(), resolved.getPort(), id);
            if (!DirectAddress.shouldDial(address, DirectAddress.ids(grants.get()))) {
                return;
            }
            DirectAddress.save(file, address);
        } catch (RuntimeException | java.io.IOException error) {
            Log.i(TAG, "lookup ignored");
        }
    }

    private void stopDiscovery() {
        NsdManager manager = nsd;
        NsdManager.DiscoveryListener listener = discovery;
        nsd = null;
        discovery = null;
        if (manager == null || listener == null) {
            return;
        }
        try {
            manager.stopServiceDiscovery(listener);
        } catch (RuntimeException ignored) {
            // 查找已经停了。
        }
    }
}
