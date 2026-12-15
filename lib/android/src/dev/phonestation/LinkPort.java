package dev.phonestation;

import dev.phonestation.link.LinkReceipts;
import dev.phonestation.link.LocalLink;
import dev.phonestation.link.OfferBoundary;

import java.io.IOException;
import java.io.InputStream;
import java.net.Socket;
import java.nio.file.Path;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.function.BiConsumer;
import java.util.function.Supplier;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

/** 把已经读完升级头的连接交给本地链路。会话随 McpHttp 关掉。 */
final class LinkPort implements McpHttp.Upgrade {
    private final LocalLink.Device self;
    private final Supplier<List<LocalLink.Device>> allow;
    private final LinkReceipts receipts;
    private final FileOps files;
    private final StationHost host;
    private final String version;
    private final Path sealDir;
    private final List<LocalLink.Session> sessions = new ArrayList<>();
    private final AtomicBoolean joining = new AtomicBoolean();
    private volatile BiConsumer<String, String> joined;
    private volatile Runnable remoteWatch;
    private volatile LinkRemote remote;
    private final Bindings bindings = new Bindings();

    LinkPort(LocalLink.Device self, Supplier<List<LocalLink.Device>> allow, LinkReceipts receipts, FileOps files,
            StationHost host, String version) {
        this(self, allow, receipts, files, host, version, null);
    }

    LinkPort(LocalLink.Device self, Supplier<List<LocalLink.Device>> allow, LinkReceipts receipts, FileOps files,
            StationHost host, String version, Path sealDir) {
        if (self == null || self.signer == null || allow == null || receipts == null) {
            throw new IllegalArgumentException("link");
        }
        this.self = self;
        this.allow = allow;
        this.receipts = receipts;
        this.files = files;
        this.host = host;
        this.version = version;
        this.sealDir = sealDir;
        receipts.ensureEvents(null);
        LinkLiveEvents.attach(receipts.events());
        SharePull.install(files);
    }

    @Override
    public Boolean take(Socket socket, InputStream input, String method, String target, String version,
            Map<String, String> headers) throws IOException {
        if (!"GET".equals(method) || target == null || !(target.equals("/v2/link") || target.startsWith("/v2/link?"))) {
            return null;
        }
        if (!"HTTP/1.1".equals(version)) {
            reject(socket, 400, "version");
            return false;
        }
        try {
            LocalLink.admit(method, target, headers.get("host"), headers.containsKey("origin"));
        } catch (IllegalArgumentException rejected) {
            int status = 400;
            if ("method".equals(rejected.getMessage())) {
                status = 405;
            } else if ("path".equals(rejected.getMessage())) {
                status = 404;
            } else if ("host".equals(rejected.getMessage()) || "origin".equals(rejected.getMessage())) {
                status = 403;
            }
            reject(socket, status, rejected.getMessage());
            return false;
        }
        try {
            List<LocalLink.Device> granted = allow.get();
            LocalLink.Session session = LocalLink.acceptHttp(socket, input, headers, self,
                    granted == null ? List.of() : granted, receipts, this::localCall, shareSink(), this::relayInvite);
            synchronized (sessions) {
                sessions.add(session);
            }
            if (host != null) {
                host.noteAuthenticated();
            }
            return true;
        } catch (Exception error) {
            return false;
        }
    }

    /** 手机拨到已记住的 Mac。会话和回环接入共用同一套调用。 */
    LocalLink.Session openMic(String host, int port) throws Exception {
        List<LocalLink.Device> granted = allow.get();
        return LocalLink.openMic(self, granted == null ? List.of() : granted, host, port);
    }

    LocalLink.Session dialDirect(String host, int port) throws Exception {
        List<LocalLink.Device> granted = allow.get();
        LocalLink.Session session = LocalLink.dialDirect(self, granted == null ? List.of() : granted, host, port,
                receipts, this::localCall);
        synchronized (sessions) {
            sessions.add(session);
        }
        if (this.host != null) {
            this.host.noteAuthenticated();
        }
        return session;
    }

    void closePeer(byte[] id) {
        if (id == null || id.length != 16) {
            return;
        }
        List<LocalLink.Session> found = new ArrayList<>();
        synchronized (sessions) {
            for (LocalLink.Session session : sessions) {
                if (java.util.Arrays.equals(session.peer(), id)) {
                    found.add(session);
                }
            }
            sessions.removeAll(found);
        }
        for (LocalLink.Session session : found) {
            session.close();
        }
    }

    private LocalLink.ShareWriter shareSink() {
        FileOps.ShareDrop drop = files.new ShareDrop();
        return new LocalLink.ShareWriter() {
            @Override public boolean streaming() { return true; }

            @Override public void write(String name, byte[] body) throws Exception {
                begin(name, body == null ? 0 : body.length);
                try {
                    if (body != null && body.length > 0) {
                        chunk(body);
                    }
                    finish();
                } catch (Exception error) {
                    abort();
                    throw error;
                }
            }

            @Override public void begin(String name, int size) throws Exception { drop.begin(name, size); }

            @Override public void chunk(byte[] data) throws Exception { drop.chunk(data); }

            @Override public void finish() throws Exception { drop.finish(); }

            @Override public void abort() { drop.abort(); }
        };
    }

    /** 按已知长度从输入流送给一条会话。流只能读一次，所以不复制给第二条连接。 */
    boolean offer(String name, InputStream input, int size) {
        if (input == null || size < 0) {
            return false;
        }
        LocalLink.Session session = null;
        LinkRemote running = remote;
        if (running != null) {
            LocalLink.Session live = running.liveSession();
            if (live != null && !live.ended()) {
                session = live;
            }
        }
        if (session == null) {
            synchronized (sessions) {
                for (int i = sessions.size() - 1; i >= 0; i--) {
                    LocalLink.Session candidate = sessions.get(i);
                    if (!candidate.ended()) {
                        session = candidate;
                        break;
                    }
                }
            }
        }
        if (session == null) {
            return false;
        }
        try {
            session.offer(name, input, size);
            return true;
        } catch (Exception error) {
            return false;
        }
    }

    boolean offer(String name, byte[] body) {
        List<LocalLink.Session> targets = new ArrayList<>();
        synchronized (sessions) {
            for (int i = sessions.size() - 1; i >= 0; i--) {
                LocalLink.Session candidate = sessions.get(i);
                if (!candidate.ended()) {
                    targets.add(candidate);
                }
            }
        }
        LinkRemote running = remote;
        if (running != null) {
            LocalLink.Session live = running.liveSession();
            if (live != null && !live.ended()) {
                targets.add(live);
            }
        }
        if (targets.isEmpty()) {
            return false;
        }
        if (targets.size() == 1) {
            return offerOne(targets.get(0), name, body);
        }
        AtomicInteger sent = new AtomicInteger();
        CountDownLatch done = new CountDownLatch(targets.size());
        for (LocalLink.Session session : targets) {
            Thread thread = new Thread(() -> {
                try {
                    if (offerOne(session, name, body)) {
                        sent.incrementAndGet();
                    }
                } finally {
                    done.countDown();
                }
            }, "station-share");
            thread.setDaemon(true);
            thread.start();
        }
        try {
            done.await(6, TimeUnit.SECONDS);
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
        }
        return sent.get() > 0;
    }

    private static boolean offerOne(LocalLink.Session session, String name, byte[] body) {
        try {
            session.offer(name, body);
            return true;
        } catch (Exception error) {
            return false;
        }
    }

    /** 没有在线端口时不写出。候选为空，发送直接返回未发出。 */
    static SendContract.Delivery idleDelivery() {
        return new SendContract.Delivery() {
            @Override
            public SendContract.Targets candidates() {
                return new SendContract.Targets(SendContract.Availability.NONE, List.of());
            }

            @Override
            public SendContract.State send(SendContract.Draft approved, InputStream input, SendContract.Progress progress) {
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.NO_TARGET, false);
            }
        };
    }

    /** 只把文件交给用户确认过的那一个连接。候选在短锁里复制，不回调协调器。 */
    SendContract.Delivery confirmedDelivery() {
        return new SendContract.Delivery() {
            @Override
            public SendContract.Targets candidates() {
                return bindings.snapshot(copySeats(), allowedIds());
            }

            @Override
            public SendContract.State send(SendContract.Draft approved, InputStream input, SendContract.Progress progress) {
                if (approved == null || input == null || progress == null) {
                    throw new IllegalArgumentException("send");
                }
                long bytes = approved.file().bytes();
                if (bytes < 0 || bytes > Integer.MAX_VALUE) {
                    return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.TOO_LARGE, false);
                }
                if (!sameTarget(bindings.snapshot(copySeats(), allowedIds()), approved.target())) {
                    return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.CHANGED, false);
                }
                Object connection = bindings.connection(approved.target().binding(), copySeats());
                if (!(connection instanceof LocalLink.Session) || ((LocalLink.Session) connection).ended()) {
                    return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.CHANGED, false);
                }
                LocalLink.Session session = (LocalLink.Session) connection;
                OfferBoundary boundary = new OfferBoundary() {
                    @Override
                    public boolean beforeFirstWrite() {
                        if (!sameTarget(bindings.snapshot(copySeats(), allowedIds()), approved.target())) {
                            return false;
                        }
                        return progress.beforeFirstWrite();
                    }

                    @Override
                    public void awaitingReceipt() {
                        progress.awaitingReceipt();
                    }
                };
                OfferBoundary.Outcome outcome = session.offer(approved.file().leaf(), input, (int) bytes, boundary);
                return mapOutcome(approved, outcome);
            }
        };
    }

    private List<Bindings.Seat> copySeats() {
        List<Bindings.Seat> seats = new ArrayList<>();
        synchronized (sessions) {
            for (LocalLink.Session session : sessions) {
                if (session != null) {
                    seats.add(new Bindings.Seat(session, SendContract.Route.LOCAL, session.peer(), session.ended()));
                }
            }
        }
        LinkRemote running = remote;
        if (running != null) {
            LocalLink.Session live = running.liveSession();
            if (live != null) {
                seats.add(new Bindings.Seat(live, SendContract.Route.REMOTE, live.peer(), live.ended()));
            }
        }
        return seats;
    }

    private List<byte[]> allowedIds() {
        List<LocalLink.Device> granted;
        try {
            granted = allow.get();
        } catch (RuntimeException error) {
            return null;
        }
        if (granted == null) {
            return null;
        }
        List<byte[]> ids = new ArrayList<>();
        for (LocalLink.Device device : granted) {
            if (device != null && device.id != null && device.id.length == 16) {
                ids.add(Arrays.copyOf(device.id, 16));
            }
        }
        return ids;
    }

    static SendContract.State mapOutcome(SendContract.Draft approved, OfferBoundary.Outcome outcome) {
        if (outcome == null) {
            return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.INCOMPLETE, false);
        }
        boolean maybe = outcome.mayHaveSent();
        switch (outcome.code()) {
            case CONFIRMED:
                return mapped(approved, SendContract.Phase.CONFIRMED, SendContract.Fault.NONE, true);
            case REFUSED:
                return mapped(approved, SendContract.Phase.REJECTED, SendContract.Fault.REMOTE_REJECTED, true);
            case TIMEOUT:
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.TIMED_OUT, maybe);
            case NO_PROGRESS:
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.NO_PROGRESS, maybe);
            case INCOMPLETE:
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.INCOMPLETE, maybe);
            case DISCONNECTED:
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.DISCONNECTED, maybe);
            case INTERRUPTED:
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.INTERRUPTED, maybe);
            case MISMATCH:
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.MISMATCH, maybe);
            case BUSY:
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.BUSY, false);
            case INVALID:
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.UNSUPPORTED, false);
            case NOT_STARTED:
            case CHANGED:
            default:
                return mapped(approved, SendContract.Phase.NOT_SENT, SendContract.Fault.CHANGED, maybe);
        }
    }

    private static SendContract.State mapped(SendContract.Draft approved, SendContract.Phase phase,
                                            SendContract.Fault fault, boolean maybe) {
        return new SendContract.State(approved.id(), approved.source(), phase, fault,
                Optional.of(approved.file()), Optional.of(approved.target()), maybe, true);
    }

    private static boolean sameTarget(SendContract.Targets live, SendContract.Target target) {
        if (live == null || target == null || live.availability() != SendContract.Availability.READY) {
            return false;
        }
        for (SendContract.Target choice : live.choices()) {
            if (choice.equals(target)) {
                return true;
            }
        }
        return false;
    }

    /** 连接对象在存活期间保持同一个句柄。重连或会话离开后代次加一，旧句柄作废。 */
    static final class Bindings {
        private final Object lock = new Object();
        private long generation = 1;
        private String liveKey = "";
        private boolean seeded;
        private final Map<Integer, UUID> handles = new HashMap<>();

        static final class Seat {
            final Object connection;
            final SendContract.Route route;
            final byte[] peer;
            final boolean ended;

            Seat(Object connection, SendContract.Route route, byte[] peer, boolean ended) {
                if (connection == null || route == null || peer == null || peer.length != 16) {
                    throw new IllegalArgumentException("seat");
                }
                this.connection = connection;
                this.route = route;
                this.peer = Arrays.copyOf(peer, 16);
                this.ended = ended;
            }
        }

        SendContract.Targets snapshot(List<Seat> seats, List<byte[]> allowed) {
            LinkedHashMap<Integer, Seat> unique = new LinkedHashMap<>();
            if (seats != null) {
                for (Seat seat : seats) {
                    if (seat == null || seat.ended) {
                        continue;
                    }
                    unique.putIfAbsent(System.identityHashCode(seat.connection), seat);
                }
            }
            String key = liveKey(unique);
            long gen;
            Map<Integer, UUID> current;
            synchronized (lock) {
                if (!seeded) {
                    seeded = true;
                    liveKey = key;
                    generation = 1;
                } else if (!liveKey.equals(key)) {
                    liveKey = key;
                    generation++;
                }
                handles.keySet().retainAll(unique.keySet());
                for (Integer id : unique.keySet()) {
                    handles.putIfAbsent(id, UUID.randomUUID());
                }
                gen = generation;
                current = new HashMap<>(handles);
            }
            if (allowed == null) {
                return new SendContract.Targets(SendContract.Availability.UNVERIFIED, List.of());
            }
            List<Integer> matched = new ArrayList<>();
            for (Map.Entry<Integer, Seat> entry : unique.entrySet()) {
                if (allowed(entry.getValue().peer, allowed)) {
                    matched.add(entry.getKey());
                }
            }
            if (matched.isEmpty()) {
                SendContract.Availability availability = unique.isEmpty()
                        ? SendContract.Availability.NONE : SendContract.Availability.UNVERIFIED;
                return new SendContract.Targets(availability, List.of());
            }
            matched.sort((left, right) -> {
                int route = unique.get(left).route.compareTo(unique.get(right).route);
                return route != 0 ? route : Integer.compare(left, right);
            });
            int locals = 0;
            int remotes = 0;
            for (Integer id : matched) {
                if (unique.get(id).route == SendContract.Route.LOCAL) {
                    locals++;
                } else {
                    remotes++;
                }
            }
            int localIndex = 0;
            int remoteIndex = 0;
            List<SendContract.Target> choices = new ArrayList<>();
            for (Integer id : matched) {
                Seat seat = unique.get(id);
                String label;
                if (seat.route == SendContract.Route.LOCAL) {
                    localIndex++;
                    label = locals == 1 ? "本地" : "本地 " + localIndex;
                } else {
                    remoteIndex++;
                    label = remotes == 1 ? "远程" : "远程 " + remoteIndex;
                }
                choices.add(new SendContract.Target(current.get(id), seat.route, gen, label));
            }
            return new SendContract.Targets(SendContract.Availability.READY, List.copyOf(choices));
        }

        Object connection(UUID binding, List<Seat> seats) {
            if (binding == null || seats == null) {
                return null;
            }
            synchronized (lock) {
                for (Seat seat : seats) {
                    if (seat == null || seat.ended) {
                        continue;
                    }
                    UUID handle = handles.get(System.identityHashCode(seat.connection));
                    if (binding.equals(handle)) {
                        return seat.connection;
                    }
                }
            }
            return null;
        }

        private static String liveKey(LinkedHashMap<Integer, Seat> unique) {
            Integer[] ids = unique.keySet().toArray(Integer[]::new);
            Arrays.sort(ids);
            StringBuilder key = new StringBuilder();
            for (Integer id : ids) {
                key.append(unique.get(id).route.name()).append(':').append(id).append(';');
            }
            return key.toString();
        }

        private static boolean allowed(byte[] peer, List<byte[]> allow) {
            for (byte[] id : allow) {
                if (id != null && Arrays.equals(id, peer)) {
                    return true;
                }
            }
            return false;
        }
    }

    byte[] phoneSpki() {
        return self.spki.clone();
    }

    void setJoined(BiConsumer<String, String> handler) {
        joined = handler;
    }

    void watchRemote(Runnable callback) {
        remoteWatch = callback;
    }

    boolean hasRemote() {
        return remote != null;
    }

    boolean remoteOnline() {
        LinkRemote running = remote;
        return running != null && running.connected();
    }

    LinkRemote openRemote(String endpoint, byte[] pin) {
        if (remote != null) {
            return remote;
        }
        remote = LinkRemote.open(self, endpoint, pin, allow, receipts, this::remoteCall, sealDir, remoteWatch);
        return remote;
    }

    void replaceRemote(String endpoint, byte[] pin) {
        LinkRemote running = remote;
        remote = null;
        if (running != null) {
            running.close();
        }
        remote = LinkRemote.open(self, endpoint, pin, allow, receipts, this::remoteCall, sealDir, remoteWatch);
    }

    private void relayInvite(String text) {
        if (text == null || !joining.compareAndSet(false, true)) {
            return;
        }
        Thread thread = new Thread(() -> {
            try {
                acceptInvite(text);
            } catch (Exception error) {
                joining.set(false);
            }
        }, "station-link-join");
        thread.setDaemon(true);
        thread.start();
    }

    private void acceptInvite(String text) throws Exception {
        dev.phonestation.link.LinkInvite invite = dev.phonestation.link.LinkInvite.parse(text);
        if (!"phone".equals(invite.kind)) {
            throw new IllegalArgumentException("invite");
        }
        byte[] spki = Base64.getDecoder().decode(invite.spki);
        boolean known = false;
        List<LocalLink.Device> granted = allow.get();
        if (granted != null) {
            for (LocalLink.Device device : granted) {
                if (device != null && device.spki != null && Arrays.equals(device.spki, spki)) {
                    known = true;
                    break;
                }
            }
        }
        if (!known) {
            throw new IllegalArgumentException("invite");
        }
        String host = LinkRemote.host(invite.endpoint);
        int port = LinkRemote.port(invite.endpoint);
        if (host == null || port < 1) {
            throw new IllegalArgumentException("host");
        }
        dev.phonestation.link.RemoteLink.join(self, host, port, unhex(invite.pin), unhex(invite.id), unhex(invite.key), "手机");
        BiConsumer<String, String> saved = joined;
        if (saved != null) {
            saved.accept(invite.endpoint, invite.pin);
        }
    }

    private static byte[] unhex(String text) {
        if (text == null || text.length() % 2 != 0) {
            throw new IllegalArgumentException("invite");
        }
        byte[] out = new byte[text.length() / 2];
        for (int i = 0; i < out.length; i++) {
            int high = Character.digit(text.charAt(i * 2), 16);
            int low = Character.digit(text.charAt(i * 2 + 1), 16);
            if (high < 0 || low < 0) {
                throw new IllegalArgumentException("invite");
            }
            out[i] = (byte) ((high << 4) | low);
        }
        return out;
    }

    /** 本地回环会话。每次调用都刷新电脑心跳。 */
    byte[] localCall(String method, byte[] params) {
        if (host != null) {
            host.noteAuthenticated();
        }
        return dispatch(method, params);
    }

    /** 中继上的主会话。远程调用不刷新本地心跳。 */
    byte[] remoteCall(String method, byte[] params) {
        return dispatch(method, params);
    }

    private byte[] dispatch(String method, byte[] params) {
        if (method != null && (method.startsWith("terminal.") || method.startsWith("shell.")
                || method.startsWith("screen.") || method.startsWith("install."))) {
            try {
                Json result = method.startsWith("terminal.") ? host.linkTerminal(method, params) : host.linkWork(method, params);
                return McpProtocol.toolOk(result).emit().getBytes(StandardCharsets.UTF_8);
            } catch (FileFailure | IllegalArgumentException error) {
                String message = error.getMessage();
                return McpProtocol.toolError(message == null || message.isEmpty() ? "没有这个方法" : message)
                        .emit().getBytes(StandardCharsets.UTF_8);
            }
        }
        return LinkTools.exec(method, params, files, host, version);
    }

    void close() {
        LinkLiveEvents.detach(receipts.events());
        LinkRemote running = remote;
        remote = null;
        if (running != null) {
            running.close();
        }
        List<LocalLink.Session> open;
        synchronized (sessions) {
            open = new ArrayList<>(sessions);
            sessions.clear();
        }
        for (LocalLink.Session session : open) {
            session.close();
        }
        receipts.close();
    }

    private static void reject(Socket socket, int status, String reason) throws IOException {
        String text = "HTTP/1.1 " + status + " " + reason + "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        socket.getOutputStream().write(text.getBytes(StandardCharsets.US_ASCII));
        socket.getOutputStream().flush();
    }
}
