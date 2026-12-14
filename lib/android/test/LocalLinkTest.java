package dev.phonestation;

import dev.phonestation.link.LinkReceipts;
import dev.phonestation.link.LocalLink;
import java.io.IOException;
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
            gallery(root);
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

    /** One blocked scan, eight queued reads, then one busy reply. Each op ends once. */
    private static void gallery(Path root) throws Exception {
        MediaPages.resetClock();
        LocalLink.galleryOverflow.set(0);
        LocalLink.failNextGalleryWrite = false;
        LocalLink.resumeGalleryWrites();
        CountDownLatch release = new CountDownLatch(1);
        CountDownLatch entered = new CountDownLatch(1);
        CountDownLatch finished = new CountDownLatch(1);
        CountDownLatch hold = new CountDownLatch(1);
        CountDownLatch holdEntered = new CountDownLatch(1);
        AtomicInteger scans = new AtomicInteger();
        List<Thread> threads = new ArrayList<>();
        List<Held> open = new ArrayList<>();
        LocalLink.Phone phone = null;
        try {
            LocalLink.Device phoneKey = LocalLink.Device.generate();
            LocalLink.Device macKey = LocalLink.Device.generate();
            try (LinkReceipts receipts = new LinkReceipts(root.resolve("gallery"), clock())) {
                phone = LocalLink.Phone.listen(phoneKey, List.of(macKey), receipts, (method, params) -> {
                    String kind = new String(params, StandardCharsets.UTF_8);
                    if ("block".equals(kind)) {
                        if (scans.incrementAndGet() != 1) {
                            throw new IllegalStateException("second scan");
                        }
                        entered.countDown();
                        release.await();
                        finished.countDown();
                        return "late-scan".getBytes(StandardCharsets.UTF_8);
                    }
                    if ("hold".equals(kind)) {
                        scans.incrementAndGet();
                        holdEntered.countDown();
                        hold.await();
                        return "late-hold".getBytes(StandardCharsets.UTF_8);
                    }
                    if ("boom".equals(kind)) {
                        throw new IllegalStateException("boom");
                    }
                    if ("huge".equals(kind)) {
                        return new byte[900_000];
                    }
                    if (method.startsWith("media.")) {
                        return "page".getBytes(StandardCharsets.UTF_8);
                    }
                    return "saved".getBytes(StandardCharsets.UTF_8);
                });
                Held scan = hold(phone, macKey, phoneKey);
                Held other = hold(phone, macKey, phoneKey);
                open.add(scan);
                open.add(other);
                AtomicReference<LocalLink.Result> scanResult = new AtomicReference<>();
                AtomicReference<Exception> scanError = new AtomicReference<>();
                threads.add(start(() -> {
                    try {
                        scanResult.set(scan.mac.call(op(1), "media.albums", "block".getBytes(StandardCharsets.UTF_8)));
                    } catch (Exception error) {
                        scanError.set(error);
                    }
                }));
                if (!entered.await(5, TimeUnit.SECONDS)) {
                    throw new AssertionError("entered");
                }
                LocalLink.Result clip = other.mac.call(op(2), "clipboard.set", "clip".getBytes(StandardCharsets.UTF_8));
                if (!"complete".equals(clip.state) || !"saved".equals(text(clip.body))) {
                    throw new AssertionError("independent");
                }
                List<AtomicInteger> hits = new ArrayList<>();
                List<AtomicReference<byte[]>> bodies = new ArrayList<>();
                List<Runnable> cancels = new ArrayList<>();
                for (int i = 0; i < 8; i++) {
                    AtomicInteger hit = new AtomicInteger();
                    AtomicReference<byte[]> body = new AtomicReference<>();
                    hits.add(hit);
                    bodies.add(body);
                    cancels.add(MediaPages.submit(() -> {
                        scans.incrementAndGet();
                        release.await();
                        return "queued".getBytes(StandardCharsets.UTF_8);
                    }, bytes -> {
                        hit.incrementAndGet();
                        body.set(bytes);
                    }, error -> hit.incrementAndGet()));
                }
                LocalLink.Result busy = other.mac.call(op(3), "media.items", "fast".getBytes(StandardCharsets.UTF_8));
                if (!"complete".equals(busy.state) || !toolCode(busy.body, "BUSY") || other.phone.galleryWrites() != 1) {
                    throw new AssertionError("busy");
                }
                MediaPages.advance(TimeUnit.SECONDS.toNanos(45) + 1_000_000L);
                long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
                while (System.nanoTime() < deadline && (scanResult.get() == null || hits.stream().anyMatch(hit -> hit.get() == 0))) {
                    Thread.sleep(10);
                }
                if (scanError.get() != null) {
                    throw scanError.get();
                }
                LocalLink.Result timed = scanResult.get();
                if (timed == null || !"complete".equals(timed.state) || !toolCode(timed.body, "TIMEOUT") || scan.phone.galleryWrites() != 1) {
                    throw new AssertionError("timeout");
                }
                for (int i = 0; i < 8; i++) {
                    if (hits.get(i).get() != 1 || !toolCode(bodies.get(i).get(), "TIMEOUT")) {
                        throw new AssertionError("queued");
                    }
                    cancels.get(i).run();
                    if (hits.get(i).get() != 1) {
                        throw new AssertionError("second timeout");
                    }
                }
                if (scans.get() != 1) {
                    throw new AssertionError("scans");
                }
                release.countDown();
                if (!finished.await(5, TimeUnit.SECONDS) || scans.get() != 1) {
                    throw new AssertionError("late scan");
                }
                Thread.sleep(200);
                if (scan.phone.galleryWrites() != 1) {
                    throw new AssertionError("late write");
                }
                LocalLink.Result again = scan.mac.call(op(4), "clipboard.set", "again".getBytes(StandardCharsets.UTF_8));
                if (!"complete".equals(again.state) || !"saved".equals(text(again.body)) || scan.phone.galleryWrites() != 1) {
                    throw new AssertionError("late result");
                }
                deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
                while (MediaPages.scheduledDeadlines() != 0 && System.nanoTime() < deadline) {
                    Thread.sleep(10);
                }
                if (MediaPages.scheduledDeadlines() != 0) {
                    throw new AssertionError("timers");
                }

                AtomicInteger cancelled = new AtomicInteger();
                AtomicReference<byte[]> cancelledBody = new AtomicReference<>();
                CountDownLatch cancelEntered = new CountDownLatch(1);
                CountDownLatch cancelRelease = new CountDownLatch(1);
                Runnable cancel = MediaPages.submit(() -> {
                    cancelEntered.countDown();
                    cancelRelease.await();
                    return "late-cancel".getBytes(StandardCharsets.UTF_8);
                }, bytes -> {
                    cancelled.incrementAndGet();
                    cancelledBody.set(bytes);
                }, error -> cancelled.incrementAndGet());
                if (!cancelEntered.await(5, TimeUnit.SECONDS)) {
                    cancelRelease.countDown();
                    throw new AssertionError("cancel start");
                }
                cancel.run();
                cancel.run();
                deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
                while (cancelled.get() == 0 && System.nanoTime() < deadline) {
                    Thread.sleep(10);
                }
                cancelRelease.countDown();
                Thread.sleep(100);
                if (cancelled.get() != 1 || !toolCode(cancelledBody.get(), "CANCELLED")) {
                    throw new AssertionError("cancel");
                }

                int beforeOverflow = LocalLink.galleryOverflow.get();
                LocalLink.Result huge = other.mac.call(op(5), "media.albums", "huge".getBytes(StandardCharsets.UTF_8));
                if (!"complete".equals(huge.state) || !toolCode(huge.body, "RESULT_TOO_LARGE")
                        || huge.body.length >= 512 || LocalLink.galleryOverflow.get() <= beforeOverflow) {
                    throw new AssertionError("overflow");
                }
                LocalLink.Result failed = scan.mac.call(op(6), "media.items", "boom".getBytes(StandardCharsets.UTF_8));
                if (!"failed".equals(failed.state)) {
                    throw new AssertionError("failed");
                }

                LocalLink.failNextGalleryWrite = true;
                int writes = other.phone.galleryWrites();
                try {
                    other.mac.call(op(7), "media.albums", "fast".getBytes(StandardCharsets.UTF_8));
                    throw new AssertionError("write");
                } catch (IllegalStateException ended) {
                    if (!"ended".equals(ended.getMessage()) || other.phone.galleryWrites() != writes) {
                        throw new AssertionError("write");
                    }
                } finally {
                    LocalLink.failNextGalleryWrite = false;
                }

                Held closing = hold(phone, macKey, phoneKey);
                open.add(closing);
                CountDownLatch closeEntered = new CountDownLatch(1);
                AtomicReference<Exception> closeError = new AtomicReference<>();
                threads.add(start(() -> {
                    try {
                        closing.mac.call(op(8), "media.albums", "hold".getBytes(StandardCharsets.UTF_8));
                    } catch (Exception error) {
                        closeError.set(error);
                    } finally {
                        closeEntered.countDown();
                    }
                }));
                if (!holdEntered.await(5, TimeUnit.SECONDS)) {
                    throw new AssertionError("close start");
                }
                int closeWrites = closing.phone.galleryWrites();
                closing.phone.close();
                if (!closeEntered.await(5, TimeUnit.SECONDS) || closeError.get() == null || !"ended".equals(closeError.get().getMessage())) {
                    throw new AssertionError("close");
                }
                Thread.sleep(200);
                if (closing.phone.galleryWrites() != closeWrites) {
                    throw new AssertionError("close write");
                }
                hold.countDown();

                Held full = hold(phone, macKey, phoneKey);
                open.add(full);
                LocalLink.pauseGalleryWrite = true;
                for (int i = 0; i < 3; i++) {
                    try {
                        full.mac.writeCall(op(20 + i), "media.albums", "fast".getBytes(StandardCharsets.UTF_8));
                    } catch (Exception ignored) {
                        break;
                    }
                }
                deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
                while (!full.phone.ended() && System.nanoTime() < deadline) {
                    Thread.sleep(10);
                }
                if (!full.phone.ended() || full.phone.galleryWrites() != 0) {
                    throw new AssertionError("queue full");
                }
            }
            interruptedWaiter();
        } finally {
            release.countDown();
            hold.countDown();
            LocalLink.failNextGalleryWrite = false;
            LocalLink.resumeGalleryWrites();
            MediaPages.resetClock();
            for (Held held : open) {
                try {
                    held.close();
                } catch (RuntimeException ignored) {
                    // The fixture is already leaving.
                }
            }
            if (phone != null) {
                phone.close();
            }
            for (Thread thread : threads) {
                thread.join(5000);
            }
        }
    }

    /** The caller that waits on a page keeps its interrupt flag. */
    private static void interruptedWaiter() throws Exception {
        AtomicReference<GalleryContract.Fault> fault = new AtomicReference<>();
        AtomicBoolean kept = new AtomicBoolean();
        Thread waiter = new Thread(() -> {
            try {
                MediaPages.call(MediaPages.budget(System.nanoTime() + TimeUnit.MINUTES.toNanos(2)), () -> {
                    Thread.sleep(120_000);
                    return "x";
                });
            } catch (GalleryContract.Fault error) {
                fault.set(error);
                kept.set(Thread.currentThread().isInterrupted());
            }
        });
        waiter.start();
        Thread.sleep(50);
        waiter.interrupt();
        waiter.join(5000);
        if (waiter.isAlive() || fault.get() == null || fault.get().code != GalleryContract.Code.CANCELLED || !kept.get()) {
            throw new AssertionError("interrupt");
        }
    }

    private static Thread start(Runnable work) {
        Thread thread = new Thread(work);
        thread.setDaemon(true);
        thread.start();
        return thread;
    }

    private static String op(int number) {
        return String.format("%032x", number);
    }

    private static boolean toolCode(byte[] body, String code) {
        String text = text(body);
        if (!text.contains("isError") || !text.contains(code)) {
            return false;
        }
        for (String other : new String[] {"BUSY", "TIMEOUT", "CANCELLED", "RESULT_TOO_LARGE"}) {
            if (!other.equals(code) && text.contains(other)) {
                return false;
            }
        }
        return true;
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
