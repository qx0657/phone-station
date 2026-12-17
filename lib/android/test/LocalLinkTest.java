package dev.phonestation;

import dev.phonestation.link.LinkReceipts;
import dev.phonestation.link.LocalLink;
import dev.phonestation.link.OfferBoundary;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.Callable;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

/** 本地链路在测试进程里完成 hello、auth、ready。不连接正在运行的手机服务。 */
final class LocalLinkTest {
    public static void main(String[] args) throws Exception {
        if (!"ws://127.0.0.1:8765/v2/link".equals(LocalLink.ADDRESS)) {
            throw new AssertionError("address");
        }
        Path root = Files.createTempDirectory("local-link");
        try {
            readyAndReplay(root);
            badSignature();
            unknownMac();
            upgradeRejected();
            disconnectEnds();
            exclusiveOffer(root);
            offerEdges(root);
        } finally {
            delete(root);
        }
        System.out.println("local link ok");
    }

    private static void readyAndReplay(Path root) throws Exception {
        LocalLink.Device phoneKey = LocalLink.Device.generate();
        LocalLink.Device macKey = LocalLink.Device.generate();
        AtomicInteger runs = new AtomicInteger();
        try (LinkReceipts receipts = new LinkReceipts(root, clock())) {
            LocalLink.Phone phone = LocalLink.Phone.listen(phoneKey, List.of(macKey), receipts, () -> {
                runs.incrementAndGet();
                return "saved".getBytes(StandardCharsets.UTF_8);
            });
            try {
                Held held = hold(phone, macKey, phoneKey);
                try {
                    if (held.mac.engine() == null || held.mac.mux() == null || held.phone.engine() == null || held.phone.mux() == null) {
                        throw new AssertionError("engine");
                    }
                    if (!held.mac.ready() || !held.phone.ready()) {
                        throw new AssertionError("ready");
                    }
                    byte[] params = "same".getBytes(StandardCharsets.UTF_8);
                    String op = "0123456789abcdef0123456789abcdef";
                    LocalLink.Result first = held.mac.call(op, "clipboard.set", params);
                    LocalLink.Result second = held.mac.call(op, "clipboard.set", params);
                    if (runs.get() != 1 || !"complete".equals(first.state) || !"complete".equals(second.state)
                            || !"saved".equals(text(first.body)) || !"saved".equals(text(second.body))) {
                        throw new AssertionError("replay");
                    }
                } finally {
                    held.close();
                }
            } finally {
                phone.close();
            }
        }
    }

    private static void badSignature() throws Exception {
        LocalLink.Device phoneKey = LocalLink.Device.generate();
        LocalLink.Device macKey = LocalLink.Device.generate();
        LocalLink.Device other = LocalLink.Device.generate();
        LocalLink.Device liar = new LocalLink.Device(macKey.id, macKey.spki, other.signer);
        try (LocalLink.Phone phone = LocalLink.Phone.listen(phoneKey, List.of(macKey), null, (Callable<byte[]>) null)) {
            expect(phone, liar, phoneKey, "bad_signature");
        }
    }

    private static void unknownMac() throws Exception {
        LocalLink.Device phoneKey = LocalLink.Device.generate();
        LocalLink.Device macKey = LocalLink.Device.generate();
        LocalLink.Device stranger = LocalLink.Device.generate();
        try (LocalLink.Phone phone = LocalLink.Phone.listen(phoneKey, List.of(macKey), null, (Callable<byte[]>) null)) {
            expect(phone, stranger, phoneKey, "unknown_device");
        }
    }

    private static void upgradeRejected() throws Exception {
        LocalLink.Device phoneKey = LocalLink.Device.generate();
        LocalLink.Device macKey = LocalLink.Device.generate();
        try (LocalLink.Phone phone = LocalLink.Phone.listen(phoneKey, List.of(macKey), null, (Callable<byte[]>) null)) {
            AtomicReference<Exception> error = new AtomicReference<>();
            Thread thread = new Thread(() -> {
                try {
                    phone.accept();
                } catch (Exception failure) {
                    error.set(failure);
                }
            });
            thread.start();
            String status = raw(phone.port(), "192.0.2.8", false);
            thread.join(5000);
            if (!"403".equals(status) || error.get() == null || !"host".equals(error.get().getMessage())) {
                throw new AssertionError("host");
            }
            error.set(null);
            thread = new Thread(() -> {
                try {
                    phone.accept();
                } catch (Exception failure) {
                    error.set(failure);
                }
            });
            thread.start();
            status = raw(phone.port(), "127.0.0.1", true);
            thread.join(5000);
            if (!"403".equals(status) || error.get() == null || !"origin".equals(error.get().getMessage())) {
                throw new AssertionError("origin");
            }
        }
    }

    private static void disconnectEnds() throws Exception {
        LocalLink.Device phoneKey = LocalLink.Device.generate();
        LocalLink.Device macKey = LocalLink.Device.generate();
        try (LocalLink.Phone phone = LocalLink.Phone.listen(phoneKey, List.of(macKey), null, (Callable<byte[]>) null)) {
            Held held = hold(phone, macKey, phoneKey);
            held.mac.close();
            long deadline = System.nanoTime() + 2_000_000_000L;
            while (!held.phone.ended() && System.nanoTime() < deadline) {
                Thread.sleep(10);
            }
            if (!held.mac.ended() || !held.phone.ended()) {
                throw new AssertionError("ended");
            }
            try {
                held.mac.call("0123456789abcdef0123456789abcdef", "clipboard.set", "x".getBytes(StandardCharsets.UTF_8));
                throw new AssertionError("call");
            } catch (IllegalStateException ended) {
                if (!"ended".equals(ended.getMessage())) {
                    throw ended;
                }
            } finally {
                held.phone.close();
            }
        }
    }

    private static void expect(LocalLink.Phone phone, LocalLink.Device mac, LocalLink.Device phoneKey, String code) throws Exception {
        AtomicReference<Exception> phoneError = new AtomicReference<>();
        Thread thread = new Thread(() -> {
            try {
                SessionClose.close(phone.accept());
            } catch (Exception failure) {
                phoneError.set(failure);
            }
        });
        thread.start();
        Exception macError = null;
        try {
            SessionClose.close(LocalLink.dial(mac, phoneKey, "127.0.0.1", phone.port()));
        } catch (Exception failure) {
            macError = failure;
        }
        thread.join(5000);
        if (macError == null || !code.equals(macError.getMessage()) || phoneError.get() == null || !code.equals(phoneError.get().getMessage())) {
            throw new AssertionError(code);
        }
    }

    /** 慢流占着应答槽时，字节发送立刻返回忙；超时后的同名回执不能让下一次成功。 */
    private static void exclusiveOffer(Path root) throws Exception {
        LocalLink.Device phoneKey = LocalLink.Device.generate();
        LocalLink.Device macKey = LocalLink.Device.generate();
        try (LinkReceipts receipts = new LinkReceipts(root.resolve("exclusive"), clock())) {
            LocalLink.Phone listener = LocalLink.Phone.listen(phoneKey, List.of(macKey), receipts, () -> new byte[0]);
            Held held = hold(listener, macKey, phoneKey);
            try {
                held.mac.setShareWriter((name, body) -> { });
                CountDownLatch entered = new CountDownLatch(1);
                CountDownLatch release = new CountDownLatch(1);
                InputStream slow = new InputStream() {
                    private boolean blocked;

                    public int read() { return -1; }

                    public int read(byte[] buf, int off, int len) throws IOException {
                        if (!blocked) {
                            blocked = true;
                            entered.countDown();
                            try {
                                if (!release.await(3, TimeUnit.SECONDS)) {
                                    throw new IOException("release");
                                }
                            } catch (InterruptedException error) {
                                Thread.currentThread().interrupt();
                                throw new IOException(error);
                            }
                            buf[off] = 7;
                            return 1;
                        }
                        return -1;
                    }
                };
                AtomicReference<Exception> failure = new AtomicReference<>();
                Thread first = new Thread(() -> {
                    try {
                        held.phone.offer("slow.bin", slow, 1);
                    } catch (Exception error) {
                        failure.set(error);
                    }
                });
                first.start();
                if (!entered.await(3, TimeUnit.SECONDS)) {
                    throw new AssertionError("slow read");
                }
                int occupancy = held.phone.offerOccupancy();
                int writes = held.phone.offerShareWrites();
                try {
                    held.phone.offer("other.bin", new byte[] {1});
                    throw new AssertionError("byte offer waited");
                } catch (IllegalStateException expected) {
                    if (!"share".equals(expected.getMessage())) {
                        throw expected;
                    }
                }
                OfferBoundary.Outcome busy = held.phone.offer("pull.bin", new ByteArrayInputStream(new byte[] {2}), 1, openBoundary());
                Path pullHome = root.resolve("pull-home");
                Files.createDirectories(pullHome);
                Path note = pullHome.resolve("note.txt");
                Files.write(note, new byte[] {9});
                SharePull.install(new FileOps(pullHome));
                AtomicReference<LocalLink.Result> pulled = new AtomicReference<>();
                AtomicReference<Exception> pullError = new AtomicReference<>();
                String pullPath = note.toString().replace("\\", "\\\\").replace("\"", "\\\"");
                Thread pull = new Thread(() -> {
                    try {
                        pulled.set(held.mac.call("cccccccccccccccccccccccccccccccc", "file.pull",
                                ("{\"path\":\"" + pullPath + "\"}").getBytes(StandardCharsets.UTF_8)));
                    } catch (Exception error) {
                        pullError.set(error);
                    }
                });
                pull.start();
                AtomicReference<LocalLink.Result> progressed = new AtomicReference<>();
                AtomicReference<Exception> callError = new AtomicReference<>();
                Thread call = new Thread(() -> {
                    try {
                        progressed.set(held.mac.call("dddddddddddddddddddddddddddddddd", "clipboard.set",
                                "go".getBytes(StandardCharsets.UTF_8)));
                    } catch (Exception error) {
                        callError.set(error);
                    }
                });
                call.start();
                pull.join(3000);
                call.join(3000);
                if (pull.isAlive() || call.isAlive()) {
                    throw new AssertionError("receive stalled");
                }
                SharePull.install(null);
                if (pullError.get() != null) {
                    throw pullError.get();
                }
                if (callError.get() != null) {
                    throw callError.get();
                }
                if (pulled.get() == null || !"failed".equals(pulled.get().state) || progressed.get() == null
                        || !"complete".equals(progressed.get().state)) {
                    throw new AssertionError("interleave " + (pulled.get() == null ? "pull" : pulled.get().state)
                            + " " + (progressed.get() == null ? "call" : progressed.get().state));
                }
                if (occupancy != 1 || busy.code() != OfferBoundary.Code.BUSY || held.phone.offerShareWrites() != writes
                        || held.phone.offerOccupancy() != 1) {
                    throw new AssertionError("slot " + occupancy + " " + busy.code() + " writes " + held.phone.offerShareWrites());
                }
                release.countDown();
                first.join(4000);
                if (failure.get() != null) {
                    throw failure.get();
                }

                CountDownLatch writing = new CountDownLatch(1);
                CountDownLatch finishWrite = new CountDownLatch(1);
                held.mac.setShareWriter((name, body) -> {
                    writing.countDown();
                    if (!finishWrite.await(3, TimeUnit.SECONDS)) {
                        throw new IOException("late");
                    }
                });
                long[] now = {0};
                held.phone.offerClock(() -> now[0]);
                AtomicReference<OfferBoundary.Outcome> timed = new AtomicReference<>();
                int before = held.phone.offerShareWrites();
                Thread second = new Thread(() -> timed.set(held.phone.offer("late.bin", new ByteArrayInputStream(new byte[] {3}), 1, openBoundary())));
                second.start();
                if (!writing.await(3, TimeUnit.SECONDS)) {
                    throw new AssertionError("share did not reach the mac");
                }
                Thread.sleep(80);
                now[0] = TimeUnit.SECONDS.toNanos(21);
                second.join(4000);
                if (timed.get() == null || timed.get().code() != OfferBoundary.Code.TIMEOUT || !timed.get().mayHaveSent()) {
                    throw new AssertionError("timeout " + timed.get());
                }
                finishWrite.countDown();
                Thread.sleep(100);
                int after = held.phone.offerShareWrites();
                OfferBoundary.Outcome replay = held.phone.offer("late.bin", new ByteArrayInputStream(new byte[] {3}), 1, openBoundary());
                if (replay.code() == OfferBoundary.Code.CONFIRMED || held.phone.offerShareWrites() != after || after != before + 1) {
                    throw new AssertionError("old receipt confirmed a new offer " + replay.code() + " writes " + held.phone.offerShareWrites());
                }
            } finally {
                held.close();
                listener.close();
            }
        }
    }

    /** 零字节、坏名称、坏长度、首写前取消，以及分享元数据写失败后接收仍可结束。 */
    private static void offerEdges(Path root) throws Exception {
        LocalLink.Device phoneKey = LocalLink.Device.generate();
        LocalLink.Device macKey = LocalLink.Device.generate();
        try (LinkReceipts receipts = new LinkReceipts(root.resolve("edges"), clock())) {
            LocalLink.Phone listener = LocalLink.Phone.listen(phoneKey, List.of(macKey), receipts, () -> new byte[0]);
            Held held = hold(listener, macKey, phoneKey);
            try {
                held.mac.setShareWriter((name, body) -> { });
                int writes = held.phone.offerShareWrites();
                OfferBoundary.Outcome badName = held.phone.offer("bad\"name", new ByteArrayInputStream(new byte[0]), 0, openBoundary());
                OfferBoundary.Outcome badSize = held.phone.offer("bad.bin", new ByteArrayInputStream(new byte[0]), -1, openBoundary());
                OfferBoundary.Outcome skipped = held.phone.offer("skip.bin", new ByteArrayInputStream(new byte[] {1}), 1, new OfferBoundary() {
                    public boolean beforeFirstWrite() { return false; }
                    public void awaitingReceipt() {}
                });
                if (badName.code() != OfferBoundary.Code.INVALID || badSize.code() != OfferBoundary.Code.INVALID
                        || skipped.code() != OfferBoundary.Code.NOT_STARTED || skipped.mayHaveSent()
                        || held.phone.offerShareWrites() != writes) {
                    throw new AssertionError("edges " + badName.code() + " " + badSize.code() + " " + skipped.code()
                            + " writes " + held.phone.offerShareWrites());
                }
                OfferBoundary.Outcome empty = held.phone.offer("empty.bin", new ByteArrayInputStream(new byte[0]), 0, openBoundary());
                if (empty.code() != OfferBoundary.Code.CONFIRMED || !empty.mayHaveSent() || held.phone.offerShareWrites() != writes + 1) {
                    throw new AssertionError("zero " + empty.code() + " writes " + held.phone.offerShareWrites());
                }
                OfferBoundary.Outcome broken = held.phone.offer("meta.bin", new ByteArrayInputStream(new byte[] {4}), 1, new OfferBoundary() {
                    public boolean beforeFirstWrite() {
                        held.mac.close();
                        return true;
                    }
                    public void awaitingReceipt() {}
                });
                if (broken.code() == OfferBoundary.Code.CONFIRMED || !broken.mayHaveSent() || held.phone.offerOccupancy() != 0) {
                    throw new AssertionError("meta " + broken.code() + " sent " + broken.mayHaveSent() + " occ " + held.phone.offerOccupancy());
                }
                OfferBoundary.Outcome again = held.phone.offer("meta.bin", new ByteArrayInputStream(new byte[] {4}), 1, openBoundary());
                if (again.code() == OfferBoundary.Code.CONFIRMED) {
                    throw new AssertionError("meta retry confirmed");
                }
            } finally {
                held.close();
                listener.close();
            }
        }
    }

    private static OfferBoundary openBoundary() {
        return new OfferBoundary() {
            public boolean beforeFirstWrite() { return true; }
            public void awaitingReceipt() {}
        };
    }

    private static Held hold(LocalLink.Phone phone, LocalLink.Device macKey, LocalLink.Device phoneKey) throws Exception {
        AtomicReference<LocalLink.Session> remote = new AtomicReference<>();
        AtomicReference<Exception> error = new AtomicReference<>();
        Thread thread = new Thread(() -> {
            try {
                remote.set(phone.accept());
            } catch (Exception failure) {
                error.set(failure);
            }
        });
        thread.start();
        LocalLink.Session mac = LocalLink.dial(macKey, phoneKey, "127.0.0.1", phone.port());
        thread.join(5000);
        if (error.get() != null) {
            mac.close();
            throw error.get();
        }
        if (remote.get() == null) {
            mac.close();
            throw new AssertionError("accept");
        }
        return new Held(mac, remote.get());
    }

    private static String raw(int port, String host, boolean origin) throws Exception {
        try (Socket socket = new Socket()) {
            socket.connect(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), port), 2000);
            socket.setSoTimeout(2000);
            String request = "GET /v2/link HTTP/1.1\r\nHost: " + host + "\r\n";
            if (origin) {
                request += "Origin: https://example.test\r\n";
            }
            request += "Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n";
            socket.getOutputStream().write(request.getBytes(StandardCharsets.US_ASCII));
            byte[] buf = new byte[80];
            int n = socket.getInputStream().read(buf);
            if (n < 12) {
                throw new AssertionError("status");
            }
            return new String(buf, 0, n, StandardCharsets.US_ASCII).split(" ", 3)[1];
        }
    }

    private static LinkReceipts.Clock clock() {
        return new LinkReceipts.Clock() {
            public long elapsedMillis() {
                return 1;
            }

            public String bootId() {
                return "local-link";
            }
        };
    }

    private static String text(byte[] body) {
        return body == null ? "" : new String(body, StandardCharsets.UTF_8);
    }

    private static void delete(Path root) throws IOException {
        if (!Files.exists(root)) {
            return;
        }
        try (var walk = Files.walk(root)) {
            walk.sorted(Comparator.reverseOrder()).forEach(path -> {
                try {
                    Files.deleteIfExists(path);
                } catch (IOException ignored) {
                    // 临时目录留在系统临时盘里也没有密钥。
                }
            });
        }
    }

    private static final class Held {
        final LocalLink.Session mac;
        final LocalLink.Session phone;

        Held(LocalLink.Session mac, LocalLink.Session phone) {
            this.mac = mac;
            this.phone = phone;
        }

        void close() {
            mac.close();
            phone.close();
        }
    }

    private static final class SessionClose {
        static void close(LocalLink.Session session) {
            if (session != null) {
                session.close();
            }
        }
    }
}
