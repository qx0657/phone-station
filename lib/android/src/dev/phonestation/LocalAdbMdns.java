package dev.phonestation;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.util.Log;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Deque;
import java.util.Enumeration;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.function.IntConsumer;

/**
 * Discovers local wireless ADB pairing or connection ports advertised by this device via NsdManager.
 * Filters resolved hosts against this device's own network interfaces, serializes NsdManager
 * resolutions to avoid FAILURE_ALREADY_ACTIVE when duplicate aliases exist (e.g. PGT-AN20 "(2)"),
 * and verifies local binding via ServerSocket bind probe without disturbing pairing sockets.
 */
final class LocalAdbMdns {
    static final String TLS_CONNECT = "_adb-tls-connect._tcp.";
    static final String TLS_PAIRING = "_adb-tls-pairing._tcp.";

    private final Context app;
    private final String serviceType;
    private final IntConsumer onPort;
    private final Object lock = new Object();
    private final Set<Integer> seenPorts = new LinkedHashSet<>();
    private final Deque<NsdServiceInfo> pendingResolves = new ArrayDeque<>();
    private boolean resolving;
    private NsdManager nsd;
    private NsdManager.DiscoveryListener listener;
    private WifiManager.MulticastLock multicastLock;
    private boolean running;

    LocalAdbMdns(Context context, String serviceType, IntConsumer onPort) {
        this.app = context.getApplicationContext();
        this.serviceType = serviceType;
        this.onPort = onPort;
    }

    void start() {
        synchronized (lock) {
            if (running) { return; }
            running = true;
            WifiManager wifi = app.getSystemService(WifiManager.class);
            if (wifi != null) {
                try {
                    WifiManager.MulticastLock created = wifi.createMulticastLock("phonestation-local-adb");
                    created.setReferenceCounted(false);
                    created.acquire();
                    multicastLock = created;
                } catch (RuntimeException error) {
                    Log.w(KeeperEngine.TAG, "local adb multicast lock failed", error);
                }
            }
            NsdManager manager = app.getSystemService(NsdManager.class);
            if (manager == null) {
                running = false;
                releaseLockLocked();
                return;
            }
            NsdManager.DiscoveryListener created = new NsdManager.DiscoveryListener() {
                @Override public void onDiscoveryStarted(String type) {}
                @Override public void onDiscoveryStopped(String type) {}
                @Override public void onStartDiscoveryFailed(String type, int errorCode) {
                    Log.w(KeeperEngine.TAG, "local adb mdns start failed " + errorCode);
                }
                @Override public void onStopDiscoveryFailed(String type, int errorCode) {}
                @Override public void onServiceLost(NsdServiceInfo info) {}
                @Override public void onServiceFound(NsdServiceInfo info) {
                    resolve(manager, info);
                }
            };
            try {
                manager.discoverServices(serviceType, NsdManager.PROTOCOL_DNS_SD, created);
                nsd = manager;
                listener = created;
            } catch (RuntimeException error) {
                Log.w(KeeperEngine.TAG, "local adb discover failed", error);
                running = false;
                releaseLockLocked();
            }
        }
    }

    void stop() {
        NsdManager manager;
        NsdManager.DiscoveryListener current;
        synchronized (lock) {
            running = false;
            pendingResolves.clear();
            resolving = false;
            manager = nsd;
            current = listener;
            nsd = null;
            listener = null;
            releaseLockLocked();
        }
        if (manager != null && current != null) {
            try {
                manager.stopServiceDiscovery(current);
            } catch (RuntimeException ignored) {}
        }
    }

    /** Blocking one-shot discovery returning locally bound wireless ADB ports. */
    static List<Integer> discoverPorts(Context context, String serviceType, long timeoutMs) {
        List<Integer> ports = Collections.synchronizedList(new ArrayList<>());
        CountDownLatch firstReady = new CountDownLatch(1);
        LocalAdbMdns mdns = new LocalAdbMdns(context, serviceType, port -> {
            if (port > 0 && !ports.contains(port)) {
                ports.add(port);
                firstReady.countDown();
            }
        });
        mdns.start();
        try {
            if (firstReady.await(timeoutMs, TimeUnit.MILLISECONDS)) {
                // Give a brief window for a non-stale sibling alias on the same host if multiple are advertised.
                try { Thread.sleep(300L); } catch (InterruptedException ignored) { Thread.currentThread().interrupt(); }
            }
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
        } finally {
            mdns.stop();
        }
        synchronized (ports) {
            return new ArrayList<>(ports);
        }
    }

    private void resolve(NsdManager manager, NsdServiceInfo found) {
        synchronized (lock) {
            if (!running) { return; }
            pendingResolves.addLast(found);
            if (resolving) { return; }
            resolving = true;
        }
        drainResolveQueue(manager);
    }

    private void drainResolveQueue(NsdManager manager) {
        NsdServiceInfo next;
        synchronized (lock) {
            if (!running) {
                pendingResolves.clear();
                resolving = false;
                return;
            }
            next = pendingResolves.pollFirst();
            if (next == null) {
                resolving = false;
                return;
            }
        }
        try {
            manager.resolveService(next, new NsdManager.ResolveListener() {
                @Override public void onResolveFailed(NsdServiceInfo info, int errorCode) {
                    drainResolveQueue(manager);
                }
                @Override public void onServiceResolved(NsdServiceInfo resolved) {
                    try {
                        handleResolved(resolved);
                    } finally {
                        drainResolveQueue(manager);
                    }
                }
            });
        } catch (RuntimeException error) {
            drainResolveQueue(manager);
        }
    }

    private void handleResolved(NsdServiceInfo resolved) {
        int port = resolved.getPort();
        InetAddress host = resolved.getHost();
        if (port <= 0 || host == null || !isLocalAddress(host)) {
            return;
        }
        if (!isPortBoundLocally(port)) {
            return;
        }
        boolean added;
        synchronized (lock) {
            if (!running) { return; }
            added = seenPorts.add(port);
        }
        if (added && onPort != null) {
            onPort.accept(port);
        }
    }

    private void releaseLockLocked() {
        WifiManager.MulticastLock held = multicastLock;
        multicastLock = null;
        if (held != null && held.isHeld()) {
            try { held.release(); } catch (RuntimeException ignored) {}
        }
    }

    private static boolean isLocalAddress(InetAddress candidate) {
        if (candidate.isLoopbackAddress()) {
            return true;
        }
        String target = candidate.getHostAddress();
        if (target == null) {
            return false;
        }
        try {
            Enumeration<NetworkInterface> ifaces = NetworkInterface.getNetworkInterfaces();
            if (ifaces == null) { return false; }
            Set<String> locals = new HashSet<>();
            while (ifaces.hasMoreElements()) {
                NetworkInterface iface = ifaces.nextElement();
                Enumeration<InetAddress> addrs = iface.getInetAddresses();
                while (addrs.hasMoreElements()) {
                    String addr = addrs.nextElement().getHostAddress();
                    if (addr != null) {
                        int pct = addr.indexOf('%');
                        locals.add(pct >= 0 ? addr.substring(0, pct) : addr);
                    }
                }
            }
            int pct = target.indexOf('%');
            String clean = pct >= 0 ? target.substring(0, pct) : target;
            return locals.contains(clean);
        } catch (IOException error) {
            return false;
        }
    }

    /** Returns true when a server on this device is already listening on the port (without sending SYN). */
    private static boolean isPortBoundLocally(int port) {
        try (ServerSocket probe = new ServerSocket()) {
            probe.bind(new InetSocketAddress(LocalAdbWire.LOOPBACK, port), 1);
            return false;
        } catch (IOException bound) {
            return true;
        }
    }
}
