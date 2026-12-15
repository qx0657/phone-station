package dev.phonestation;

import dev.phonestation.link.OfferBoundary;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/** 两个合成接收端和两份同名同大小、内容不同的文件。分片不计入投递次数。 */
final class SendContractTest {
    public static void main(String[] args) throws Exception {
        scenarios();
        System.out.println("send contract ok");
    }

    static void scenarios() throws Exception {
        Path root = Files.createTempDirectory("send-contract");
        try {
            distinguishJournal(root);
            bindings();
            counts(root);
            faults();
        } finally {
            delete(root);
        }
    }

    private static void distinguishJournal(Path root) throws Exception {
        Path emptyDir = root.resolve("empty");
        Files.createDirectories(emptyDir);
        SendContract.Recovery empty = new SendJournal(emptyDir).read();
        check(empty.status() == SendContract.StoreResult.OK && empty.entries().isEmpty(), "missing file is an empty set");
        Path damagedDir = root.resolve("damaged");
        Files.createDirectories(damagedDir);
        Files.writeString(damagedDir.resolve(SendJournal.FILE_NAME), "{");
        SendJournal damaged = new SendJournal(damagedDir);
        SendContract.Recovery bad = damaged.read();
        check(bad.status() == SendContract.StoreResult.DAMAGED && bad.entries().isEmpty(), "damaged read is not empty");
        byte[] before = Files.readAllBytes(damagedDir.resolve(SendJournal.FILE_NAME));
        check(damaged.arm(pending(UUID.randomUUID(), "A")) == SendContract.StoreResult.DAMAGED, "damaged journal is not overwritten");
        check(Arrays.equals(before, Files.readAllBytes(damagedDir.resolve(SendJournal.FILE_NAME))), "damaged bytes stay");

        Path fullDir = root.resolve("full");
        Files.createDirectories(fullDir);
        SendJournal full = new SendJournal(fullDir);
        for (int i = 0; i < SendJournal.MAX_ENTRIES; i++) {
            check(full.arm(pending(UUID.randomUUID(), "A")) == SendContract.StoreResult.OK, "fill " + i);
        }
        byte[] filled = Files.readAllBytes(fullDir.resolve(SendJournal.FILE_NAME));
        check(full.arm(pending(UUID.randomUUID(), "B")) == SendContract.StoreResult.FULL, "over cap");
        check(Arrays.equals(filled, Files.readAllBytes(fullDir.resolve(SendJournal.FILE_NAME))), "cap keeps previous entries");
        check(full.arm(new SendContract.Pending(1, UUID.randomUUID(), 1, SendContract.Route.LOCAL, "x".repeat(33))) == SendContract.StoreResult.FAILED, "hint cap");

        Path stuckDir = root.resolve("stuck");
        Files.createDirectories(stuckDir);
        SendJournal once = new SendJournal(stuckDir, 1);
        SendContract.Pending kept = pending(UUID.randomUUID(), "A");
        check(once.arm(kept) == SendContract.StoreResult.OK, "first marker");
        check(once.arm(pending(UUID.randomUUID(), "B")) == SendContract.StoreResult.FAILED, "replace failed");
        check(once.read().entries().size() == 1 && once.read().entries().get(0).id().equals(kept.id()), "failed replace keeps the old marker");
    }

    private static void bindings() {
        byte[] peerA = new byte[16];
        byte[] peerB = new byte[16];
        peerA[0] = 1;
        peerB[0] = 2;
        Object localA = new Object();
        Object remoteA = new Object();
        Object localB = new Object();
        LinkPort.Bindings table = new LinkPort.Bindings();
        java.util.List<LinkPort.Bindings.Seat> dual = java.util.List.of(
                new LinkPort.Bindings.Seat(localA, SendContract.Route.LOCAL, peerA, false),
                new LinkPort.Bindings.Seat(remoteA, SendContract.Route.REMOTE, peerA, false));
        SendContract.Targets samePeer = table.snapshot(dual, java.util.List.of(peerA, peerB));
        check(samePeer.availability() == SendContract.Availability.READY && samePeer.choices().size() == 2, "same peer keeps both paths");
        check(samePeer.choices().get(0).generation() == 1 && samePeer.choices().get(1).generation() == 1, "first snapshot stays on generation 1");
        check("本地".equals(samePeer.choices().get(0).displayLabel()) && "远程".equals(samePeer.choices().get(1).displayLabel()), "paths stay named");
        check(!samePeer.choices().get(0).binding().equals(samePeer.choices().get(1).binding()), "each connection has its own handle");
        SendContract.Targets again = table.snapshot(java.util.List.of(
                new LinkPort.Bindings.Seat(localA, SendContract.Route.LOCAL, peerA, false),
                new LinkPort.Bindings.Seat(localA, SendContract.Route.REMOTE, peerA, false),
                new LinkPort.Bindings.Seat(remoteA, SendContract.Route.REMOTE, peerA, false)), java.util.List.of(peerA));
        check(again.choices().size() == 2 && again.choices().get(0).binding().equals(samePeer.choices().get(0).binding())
                && again.choices().get(0).generation() == 1, "the same connection is not a second target");

        LinkPort.Bindings peers = new LinkPort.Bindings();
        SendContract.Targets both = peers.snapshot(java.util.List.of(
                new LinkPort.Bindings.Seat(localA, SendContract.Route.LOCAL, peerA, false),
                new LinkPort.Bindings.Seat(localB, SendContract.Route.LOCAL, peerB, false)), java.util.List.of(peerA, peerB));
        check(both.choices().size() == 2 && both.choices().get(0).displayLabel().startsWith("本地")
                && both.choices().get(1).displayLabel().startsWith("本地"), "two peers stay distinct");
        UUID left = both.choices().get(0).binding();
        UUID right = both.choices().get(1).binding();
        Object replacement = new Object();
        SendContract.Targets reconnected = peers.snapshot(java.util.List.of(
                new LinkPort.Bindings.Seat(replacement, SendContract.Route.LOCAL, peerA, false),
                new LinkPort.Bindings.Seat(localB, SendContract.Route.LOCAL, peerB, false)), java.util.List.of(peerA, peerB));
        check(reconnected.choices().get(0).generation() == 2, "reconnect bumps the generation");
        int kept = 0;
        for (SendContract.Target choice : reconnected.choices()) {
            if (choice.binding().equals(left) || choice.binding().equals(right)) {
                kept++;
            }
        }
        check(reconnected.choices().size() == 2 && kept == 1, "only the connection that stayed keeps its handle");
        SendContract.Targets revoked = peers.snapshot(java.util.List.of(
                new LinkPort.Bindings.Seat(replacement, SendContract.Route.LOCAL, peerA, false),
                new LinkPort.Bindings.Seat(localB, SendContract.Route.LOCAL, peerB, false)), java.util.List.of(peerA));
        check(revoked.availability() == SendContract.Availability.READY && revoked.choices().size() == 1
                && revoked.choices().get(0).generation() == 2, "revoking B does not invent another path");
        SendContract.Targets unknown = peers.snapshot(java.util.List.of(
                new LinkPort.Bindings.Seat(replacement, SendContract.Route.LOCAL, peerA, false)), null);
        check(unknown.availability() == SendContract.Availability.UNVERIFIED && unknown.choices().isEmpty(), "an unverified allow list has no target");

        SendContract.Draft draft = new SendContract.Draft(UUID.randomUUID(), SendContract.Source.PICKER,
                new SendContract.FileInfo("same.bin", 1), samePeer.choices().get(0));
        SendContract.State confirmed = LinkPort.mapOutcome(draft, new OfferBoundary.Outcome(OfferBoundary.Code.CONFIRMED, true, true));
        SendContract.State refused = LinkPort.mapOutcome(draft, new OfferBoundary.Outcome(OfferBoundary.Code.REFUSED, true, true));
        SendContract.State lost = LinkPort.mapOutcome(draft, new OfferBoundary.Outcome(OfferBoundary.Code.TIMEOUT, true, false));
        SendContract.State idle = LinkPort.idleDelivery().send(draft, new ByteArrayInputStream(new byte[] {1}), new SendContract.Progress() {
            public boolean beforeFirstWrite() { return true; }
            public void awaitingReceipt() {}
        });
        check(confirmed.phase() == SendContract.Phase.CONFIRMED && refused.phase() == SendContract.Phase.REJECTED
                && lost.fault() == SendContract.Fault.TIMED_OUT && lost.mayHaveSent()
                && idle.phase() == SendContract.Phase.NOT_SENT && idle.fault() == SendContract.Fault.NO_TARGET, "outcome mapping does not write");
    }

    private static void counts(Path root) throws Exception {
        UUID bindA = UUID.randomUUID();
        UUID bindB = UUID.randomUUID();
        SendContract.Target alpha = new SendContract.Target(bindA, SendContract.Route.LOCAL, 1, "A");
        SendContract.Target beta = new SendContract.Target(bindB, SendContract.Route.REMOTE, 1, "B");
        byte[] first = "alpha-body".getBytes(StandardCharsets.UTF_8);
        byte[] second = "bravo-body".getBytes(StandardCharsets.UTF_8);
        check(first.length == second.length && !Arrays.equals(first, second), "same size different bytes");
        Pipe pipe = new Pipe();
        pipe.targets = new SendContract.Targets(SendContract.Availability.READY, java.util.List.of(alpha, beta));
        Path dir = root.resolve("live");
        Files.createDirectories(dir);
        SendJournal journal = new SendJournal(dir);
        AtomicInteger opens = new AtomicInteger();
        SendCoordinator coordinator = new SendCoordinator(journal, pipe, () -> true, () -> 20);
        SendContract.State picking = coordinator.begin(SendContract.Source.PICKER);
        check(coordinator.cancelBeforeSend(picking.id()).phase() == SendContract.Phase.CANCELLED && pipe.writes == 0, "cancel sends nothing");

        Handle home = new Handle("same.bin", first, opens);
        SendContract.State review = reviewed(coordinator, SendContract.Source.PICKER, home, alpha);
        SendContract.Draft draft = new SendContract.Draft(review.id(), review.source(), review.file().get(), alpha);
        SendContract.State confirmed = coordinator.confirm(draft);
        SendContract.State repeat = coordinator.confirm(draft);
        check(confirmed.phase() == SendContract.Phase.CONFIRMED && repeat.phase() == SendContract.Phase.CONFIRMED, "second confirm reads the same state");
        check(home.opens == 1 && pipe.writes == 1 && Arrays.equals(pipe.last.get(bindA), first) && !pipe.last.containsKey(bindB), "home file reached A once");

        Handle external = new Handle("same.bin", second, opens);
        SendContract.State shared = reviewed(coordinator, SendContract.Source.EXTERNAL, external, alpha);
        check(!shared.id().equals(review.id()), "home and share are different operations");
        SendContract.State sharedResult = coordinator.confirm(new SendContract.Draft(shared.id(), shared.source(), shared.file().get(), alpha));
        check(sharedResult.phase() == SendContract.Phase.CONFIRMED && external.opens == 1 && pipe.writes == 2, "external file reached A once");
        check(Arrays.equals(pipe.last.get(bindA), second) && pipe.count.get(bindB) == null, "B received nothing");

        pipe.targets = new SendContract.Targets(SendContract.Availability.READY, java.util.List.of(beta));
        Handle changed = new Handle("same.bin", first, opens);
        SendContract.State moved = reviewed(coordinator, SendContract.Source.PICKER, changed, alpha);
        int writes = pipe.writes;
        SendContract.State rejected = coordinator.confirm(new SendContract.Draft(moved.id(), moved.source(), moved.file().get(), alpha));
        check(rejected.phase() == SendContract.Phase.REVIEW && rejected.fault() == SendContract.Fault.CHANGED && rejected.target().isEmpty() && pipe.writes == writes && changed.opens == 0, "lost A is not replaced by B");

        pipe.targets = new SendContract.Targets(SendContract.Availability.READY, java.util.List.of(alpha));
        Handle late = new Handle("same.bin", first, opens);
        SendContract.State armed = reviewed(coordinator, SendContract.Source.PICKER, late, alpha);
        pipe.dropAtRecheck = true;
        pipe.samples = 0;
        SendContract.State held = coordinator.confirm(new SendContract.Draft(armed.id(), armed.source(), armed.file().get(), alpha));
        check(held.phase() == SendContract.Phase.REVIEW && held.fault() == SendContract.Fault.CHANGED && pipe.writes == writes && late.opens == 1 && journal.read().entries().isEmpty(), "disconnect at the last recheck sends nothing");
        pipe.dropAtRecheck = false;

        pipe.mode = Mode.DROP;
        Handle lost = new Handle("same.bin", first, opens);
        SendContract.State pendingReview = reviewed(coordinator, SendContract.Source.PICKER, lost, alpha);
        SendContract.State verify = coordinator.confirm(new SendContract.Draft(pendingReview.id(), pendingReview.source(), pendingReview.file().get(), alpha));
        check(verify.phase() == SendContract.Phase.VERIFY && verify.mayHaveSent() && pipe.writes == writes + 1, "dropped receipt still counts one delivery");
        String token = SendCoordinator.restoreToken(verify.id());
        check(token.equals(verify.id().toString()) && !token.contains("same.bin"), "rotation keeps only the operation id");
        Pipe restarted = new Pipe();
        SendCoordinator recovered = new SendCoordinator(journal, restarted, () -> true, () -> 21);
        check(recovered.current(verify.id()).orElseThrow().phase() == SendContract.Phase.VERIFY && restarted.writes == 0, "restart does not resend");
        check(recovered.acknowledge(verify.id()).journalHealthy() && recovered.unresolved() == 0 && restarted.writes == 0, "dismiss removes the reminder without resending");

        Path clearDir = root.resolve("clear");
        Files.createDirectories(clearDir);
        SendJournal sticky = new SendJournal(clearDir, 1);
        Pipe clearPipe = new Pipe();
        clearPipe.targets = new SendContract.Targets(SendContract.Availability.READY, java.util.List.of(alpha));
        SendCoordinator stickyCoordinator = new SendCoordinator(sticky, clearPipe, () -> true, () -> 30);
        Handle stickyHandle = new Handle("same.bin", first, opens);
        SendContract.State stickyReview = reviewed(stickyCoordinator, SendContract.Source.PICKER, stickyHandle, alpha);
        SendContract.State stickyResult = stickyCoordinator.confirm(new SendContract.Draft(stickyReview.id(), stickyReview.source(), stickyReview.file().get(), alpha));
        check(stickyResult.phase() == SendContract.Phase.CONFIRMED && !stickyResult.journalHealthy() && sticky.read().entries().size() == 1, "confirmed stays separate from a marker that did not clear");
        SendCoordinator after = new SendCoordinator(sticky, new Pipe(), () -> true, () -> 31);
        check(after.current(stickyReview.id()).orElseThrow().phase() == SendContract.Phase.VERIFY, "restart still shows the uncleared marker");

        pipe.mode = Mode.OK;
        pipe.targets = new SendContract.Targets(SendContract.Availability.NONE, java.util.List.of());
        check(pipe.targets.availability() == SendContract.Availability.NONE, "empty targets carry no choice");
        Handle none = new Handle("same.bin", first, opens);
        SendContract.State noTarget = reviewed(coordinator, SendContract.Source.PICKER, none, alpha);
        int beforeNone = pipe.writes;
        SendContract.State blocked = coordinator.confirm(new SendContract.Draft(noTarget.id(), noTarget.source(), noTarget.file().get(), alpha));
        check(blocked.fault() == SendContract.Fault.CHANGED && pipe.writes == beforeNone, "stale target cannot confirm");

        Path receipts = Files.createTempDirectory("send-receipts");
        try {
            String same = "0123456789abcdef0123456789abcdef";
            Files.writeString(receipts.resolve(same + "." + same + ".rec"),
                    String.join("\t", "v1", same, same, "files.pull", "ab", "complete", "1", "boot", "1", "2", "-"));
            int beforeDetail = pipe.writes;
            DeskContract.History server = ActivityLog.history(receipts, same, 7);
            DeskContract.History localId = ActivityLog.history(receipts, "local:" + same, 8);
            check(server.read() == DeskContract.Read.OK && server.rows().size() == 1
                    && server.rows().get(0).origin() == DeskContract.Origin.RECEIPT, "server id stays a receipt");
            check(localId.read() == DeskContract.Read.MISSING && localId.rows().isEmpty(), "the same string with a local prefix is not that receipt");
            ActivityLog.history(receipts, same, 9);
            check(pipe.writes == beforeDetail && restarted.writes == 0, "detail and restore do not send");
        } finally {
            try (java.util.stream.Stream<Path> walk = Files.walk(receipts)) {
                walk.sorted(java.util.Comparator.reverseOrder()).forEach(path -> {
                    try { Files.deleteIfExists(path); } catch (java.io.IOException ignored) { }
                });
            }
        }

        System.out.println("send counts A=" + pipe.count.getOrDefault(bindA, 0) + " B=" + pipe.count.getOrDefault(bindB, 0)
                + " writes=" + pipe.writes + " opens=" + opens.get() + " resend=" + restarted.writes);
    }

    private static void faults() throws Exception {
        check(SendCoordinator.fileFault("same.bin", 0) == SendContract.Fault.NONE, "zero bytes");
        check(SendCoordinator.fileFault("same.bin", Integer.MAX_VALUE) == SendContract.Fault.NONE, "max bytes");
        check(SendCoordinator.fileFault("same.bin", -1) == SendContract.Fault.UNKNOWN_SIZE, "unknown size");
        check(SendCoordinator.fileFault("same.bin", 2147483648L) == SendContract.Fault.TOO_LARGE, "too large");
        check(SendCoordinator.fileFault("a/b", 1) == SendContract.Fault.BAD_NAME, "slash");
        check(SendCoordinator.fileFault("..", 1) == SendContract.Fault.BAD_NAME, "dotdot");
        check(SendCoordinator.fileFault("", 1) == SendContract.Fault.BAD_NAME, "empty");
        Path dir = Files.createTempDirectory("send-fault");
        try {
            Pipe pipe = new Pipe();
            SendContract.Target alpha = new SendContract.Target(UUID.randomUUID(), SendContract.Route.LOCAL, 1, "A");
            pipe.targets = new SendContract.Targets(SendContract.Availability.READY, java.util.List.of(alpha));
            SendCoordinator coordinator = new SendCoordinator(new SendJournal(dir), pipe, () -> true, () -> 1);
            SendContract.State begun = coordinator.begin(SendContract.Source.EXTERNAL);
            Handle missing = new Handle("same.bin", new byte[0], new AtomicInteger());
            missing.fault = SendContract.Fault.NO_FILE;
            SendContract.State failed = coordinator.inspect(begun.id(), begun.source(), missing);
            check(failed.phase() == SendContract.Phase.NOT_SENT && failed.fault() == SendContract.Fault.NO_FILE && missing.opens == 0 && pipe.writes == 0, "no file does not open");
            Handle bad = new Handle("../secret", new byte[] {1}, new AtomicInteger());
            SendContract.State named = coordinator.inspect(coordinator.begin(SendContract.Source.PICKER).id(), SendContract.Source.PICKER, bad);
            check(named.fault() == SendContract.Fault.BAD_NAME && bad.opens == 0, "bad name is not replaced");
            Handle zero = new Handle("zero.bin", new byte[0], new AtomicInteger());
            SendContract.State zeroReview = reviewed(coordinator, SendContract.Source.PICKER, zero, alpha);
            SendContract.State zeroResult = coordinator.confirm(new SendContract.Draft(zeroReview.id(), zeroReview.source(), zeroReview.file().get(), alpha));
            check(zeroResult.phase() == SendContract.Phase.CONFIRMED && zero.opens == 1 && pipe.last.get(alpha.binding()).length == 0, "zero-byte file still waits for a receipt");

            CountDownLatch entered = new CountDownLatch(1);
            CountDownLatch release = new CountDownLatch(1);
            pipe.entered = entered;
            pipe.release = release;
            Handle slow = new Handle("slow.bin", new byte[] {9}, new AtomicInteger());
            SendContract.State slowReview = reviewed(coordinator, SendContract.Source.PICKER, slow, alpha);
            SendContract.Draft slowDraft = new SendContract.Draft(slowReview.id(), slowReview.source(), slowReview.file().get(), alpha);
            Thread worker = new Thread(() -> coordinator.confirm(slowDraft));
            worker.start();
            check(entered.await(2, TimeUnit.SECONDS), "send started");
            SendContract.State busy = coordinator.begin(SendContract.Source.EXTERNAL);
            check(busy.fault() == SendContract.Fault.BUSY && coordinator.current(slowReview.id()).orElseThrow().phase() != SendContract.Phase.CANCELLED, "busy keeps the review");
            release.countDown();
            worker.join(2000);
            check(slow.opens == 1, "busy did not open a second stream");
        } finally {
            delete(dir);
        }
    }

    private static SendContract.State reviewed(SendCoordinator coordinator, SendContract.Source source, Handle handle, SendContract.Target target) throws Exception {
        SendContract.State begun = coordinator.begin(source);
        SendContract.State inspected = coordinator.inspect(begun.id(), source, handle);
        check(inspected.phase() == SendContract.Phase.REVIEW, "review");
        return coordinator.choose(inspected.id(), target);
    }

    private static SendContract.Pending pending(UUID id, String hint) {
        return new SendContract.Pending(1, id, 1, SendContract.Route.LOCAL, hint);
    }

    private static void delete(Path root) throws IOException {
        if (root == null || !Files.exists(root)) {
            return;
        }
        try (var walk = Files.walk(root)) {
            walk.sorted(java.util.Comparator.reverseOrder()).forEach(path -> {
                try {
                    Files.deleteIfExists(path);
                } catch (IOException ignored) {
                    // 临时目录清不掉不影响断言。
                }
            });
        }
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private enum Mode { OK, DROP }

    private static final class Pipe implements SendContract.Delivery {
        SendContract.Targets targets = new SendContract.Targets(SendContract.Availability.NONE, java.util.List.of());
        final java.util.Map<UUID, byte[]> last = new java.util.HashMap<>();
        final java.util.Map<UUID, Integer> count = new java.util.HashMap<>();
        int writes;
        int samples;
        Mode mode = Mode.OK;
        boolean dropAtRecheck;
        CountDownLatch entered;
        CountDownLatch release;

        public SendContract.Targets candidates() {
            samples++;
            if (dropAtRecheck && samples > 1) {
                return new SendContract.Targets(SendContract.Availability.NONE, java.util.List.of());
            }
            return targets;
        }

        public SendContract.State send(SendContract.Draft approved, InputStream input, SendContract.Progress progress) {
            if (entered != null) {
                entered.countDown();
                try {
                    release.await(2, TimeUnit.SECONDS);
                } catch (InterruptedException error) {
                    Thread.currentThread().interrupt();
                }
            }
            if (!progress.beforeFirstWrite()) {
                return new SendContract.State(approved.id(), approved.source(), SendContract.Phase.NOT_SENT, SendContract.Fault.NONE,
                        Optional.of(approved.file()), Optional.of(approved.target()), false, true);
            }
            try {
                byte[] body = input.readAllBytes();
                writes++;
                count.merge(approved.target().binding(), 1, Integer::sum);
                last.put(approved.target().binding(), body);
            } catch (IOException error) {
                return new SendContract.State(approved.id(), approved.source(), SendContract.Phase.VERIFY, SendContract.Fault.INCOMPLETE,
                        Optional.of(approved.file()), Optional.of(approved.target()), true, true);
            }
            progress.awaitingReceipt();
            if (mode == Mode.DROP) {
                return new SendContract.State(approved.id(), approved.source(), SendContract.Phase.VERIFY, SendContract.Fault.DISCONNECTED,
                        Optional.of(approved.file()), Optional.of(approved.target()), true, true);
            }
            return new SendContract.State(approved.id(), approved.source(), SendContract.Phase.CONFIRMED, SendContract.Fault.NONE,
                    Optional.of(approved.file()), Optional.of(approved.target()), true, true);
        }
    }

    private static final class Handle implements SendContract.SourceHandle {
        final String leaf;
        final byte[] body;
        final AtomicInteger opensTotal;
        int opens;
        SendContract.Fault fault;

        Handle(String leaf, byte[] body, AtomicInteger opensTotal) {
            this.leaf = leaf;
            this.body = body;
            this.opensTotal = opensTotal;
        }

        public SendContract.FileInfo inspect() throws IOException {
            if (fault != null) {
                throw new SendCoordinator.SendFault(fault);
            }
            return new SendContract.FileInfo(leaf, body.length);
        }

        public InputStream openOnce() {
            opens++;
            opensTotal.incrementAndGet();
            return new ByteArrayInputStream(body);
        }

        public void close() {}
    }
}
