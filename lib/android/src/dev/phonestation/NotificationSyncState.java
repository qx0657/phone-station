package dev.phonestation;

import java.util.ArrayDeque;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Set;
import java.util.UUID;

/** 白名单先于内容读取。短期队列只供在线 Mac 接收，不做通知历史。 */
final class NotificationSyncState {
    static final long ONLINE_MS = 15_000;
    static final long MAX_AGE_MS = 20_000;
    static final int MAX_EVENTS = 64;
    private final String ownPackage;
    private boolean enabled;
    private boolean access;
    private boolean connected;
    private Set<String> selected = new HashSet<>();
    private String session = UUID.randomUUID().toString();
    private long sequence;
    private static final int MAX_PEERS = 8;
    private final LinkedHashMap<String, Peer> peers = new LinkedHashMap<>();

    synchronized boolean lease(String id, long now) {
        if (id.isEmpty()) {
            for (Peer peer : peers.values()) { peer.leased = false; peer.leaseAt = -1; }
            return false;
        }
        Peer peer = peers.get(id);
        if (peer == null || !peerOnline(peer, now)) { return false; }
        peer.leased = true;
        peer.leaseAt = now;
        return true;
    }
    private final ArrayDeque<Event> events = new ArrayDeque<>();
    private final LinkedHashMap<String, String> seen = new LinkedHashMap<>();

    NotificationSyncState(String ownPackage) { this.ownPackage = ownPackage; }

    /** 保存失败时不改已确认的选择。committed 为 false 表示这次写入没有落盘。 */
    synchronized boolean commitUser(boolean on, Set<String> packages, boolean committed) {
        if (!committed) {
            return false;
        }
        configure(on, packages);
        return true;
    }

    synchronized void configure(boolean on, Set<String> packages) {
        Set<String> next = new HashSet<>(packages);
        next.remove(ownPackage);
        if (enabled != on || !selected.equals(next)) {
            enabled = on;
            selected = next;
            reset();
        }
    }

    synchronized void access(boolean granted) {
        if (access != granted) { access = granted; reset(); }
    }

    synchronized void listener(boolean on) {
        if (connected != on) { connected = on; reset(); }
    }

    synchronized boolean accepts(String pkg, long now) {
        return enabled && access && connected && !ownPackage.equals(pkg)
                && selected.contains(pkg) && online(now);
    }

    synchronized boolean allowsIcon(String pkg) {
        return enabled && access && !ownPackage.equals(pkg) && selected.contains(pkg);
    }

    synchronized void posted(String pkg, String key, String app, String title, String text,
                             boolean ongoing, boolean summary, long now) {
        if (!accepts(pkg, now) || ongoing || summary) { return; }
        title = bounded(title, 200);
        text = bounded(text, 4000);
        if (title.isEmpty() && text.isEmpty()) { return; }
        String fingerprint = title + "\u0000" + text;
        if (fingerprint.equals(seen.get(key))) { return; }
        seen.put(key, fingerprint);
        while (seen.size() > 256) { seen.remove(seen.keySet().iterator().next()); }
        events.addLast(new Event(++sequence, now, Json.obj()
                .put("id", session + ":" + sequence).put("key", bounded(key, 512))
                .put("packageName", pkg).put("app", bounded(app, 200))
                .put("title", title).put("text", text)));
        prune(now);
    }

    synchronized void removed(String key) { seen.remove(key); }

    synchronized Json status(long now) {
        prune(now);
        return Json.obj().put("enabled", enabled).put("accessGranted", access)
                .put("listenerConnected", connected).put("selectedCount", selected.size())
                .put("macOnline", online(now)).put("cursor", cursor()).put("events", Json.arr());
    }

    synchronized Json poll(String clientId, String cursor, long now) {
        if (clientId == null || clientId.isEmpty() || clientId.length() > 128) {
            throw new IllegalArgumentException("需要 Mac clientId，最多 128 字");
        }
        Peer peer = peers.get(clientId);
        boolean wasOnline = peer != null && peerOnline(peer, now);
        long after = parseCursor(cursor);
        boolean baseline = !wasOnline || after < 0 || after > sequence;
        if (enabled && access && connected && !selected.isEmpty()) {
            if (peer == null) {
                while (peers.size() >= MAX_PEERS) { peers.remove(peers.keySet().iterator().next()); }
                peer = new Peer();
            } else {
                peers.remove(clientId);
            }
            peers.put(clientId, peer);
            peer.lastPoll = now;
        }
        Json result = status(now);
        Json batch = Json.arr();
        if (!baseline && enabled && access && connected) {
            for (Event event : events) {
                if (event.sequence > after) { batch.add(event.payload); }
            }
        }
        return result.put("events", batch).put("baseline", baseline);
    }

    synchronized long nextEventExpiry(long now) {
        prune(now);
        return events.isEmpty() ? -1 : Math.max(1L, events.peekFirst().time + MAX_AGE_MS - now);
    }
    synchronized long untilOffline(long now) {
        long best = -1;
        for (Peer peer : peers.values()) {
            long poll = peer.lastPoll >= 0 && now >= peer.lastPoll && now - peer.lastPoll < ONLINE_MS
                    ? ONLINE_MS - (now - peer.lastPoll) : -1L;
            long lease = peer.leased && peer.leaseAt >= 0 && now >= peer.leaseAt && now - peer.leaseAt < 45_000L
                    ? 45_000L - (now - peer.leaseAt) : -1L;
            long remain = poll < 0 ? lease : lease < 0 ? poll : Math.max(poll, lease);
            if (remain > best) { best = remain; }
        }
        return best < 0 ? -1L : Math.max(1L, best);
    }
    private boolean online(long now) {
        for (Peer peer : peers.values()) {
            if (peerOnline(peer, now)) { return true; }
        }
        return false;
    }
    private static boolean peerOnline(Peer peer, long now) {
        return (peer.lastPoll >= 0 && now >= peer.lastPoll && now - peer.lastPoll < ONLINE_MS)
                || (peer.leased && peer.leaseAt >= 0 && now >= peer.leaseAt && now - peer.leaseAt < 45_000L);
    }
    private String cursor() { return session + ":" + sequence; }
    private long parseCursor(String value) {
        if (value == null || !value.startsWith(session + ":")) { return -1; }
        try { return Long.parseLong(value.substring(session.length() + 1)); }
        catch (NumberFormatException error) { return -1; }
    }
    private void reset() {
        peers.clear();
        session = UUID.randomUUID().toString(); sequence = 0;
        events.clear(); seen.clear();
    }
    private void prune(long now) {
        while (!events.isEmpty() && (events.size() > MAX_EVENTS || now - events.peekFirst().time >= MAX_AGE_MS)) {
            events.removeFirst();
        }
        if (!online(now)) { events.clear(); seen.clear(); }
    }
    private static String bounded(String value, int max) {
        if (value == null) { return ""; }
        if (value.length() <= max) { return value; }
        int end = Character.isHighSurrogate(value.charAt(max - 1)) ? max - 1 : max;
        return value.substring(0, end);
    }
    private static final class Peer {
        long lastPoll = -1;
        long leaseAt = -1;
        boolean leased;
    }
    private static final class Event {
        final long sequence, time;
        final Json payload;
        Event(long sequence, long time, Json payload) { this.sequence = sequence; this.time = time; this.payload = payload; }
    }
}
