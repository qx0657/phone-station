package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/** Task 04：先落盘再调用主机。崩溃用 Error 注入，明确拒绝与不明异常分开编码。 */
final class CleanBatchTest {
    public static void main(String[] args) throws Exception {
        partialOnDefiniteRefusal();
        unknownDoesNotLeakRawText();
        duplicatePackagesDoNotRun();
        sameContentRunsOnce();
        differentContentConflicts();
        firstWriteFailureSkipsHost();
        crashAtEachStep();
        directorySyncFailure();
        corruptFileStays();
        expiredPreview();
        capacityExceeded();
        concurrentSameSubmitOnce();
        ownFlagReachesHost();
        standardDenyAndTargetChange();
        previewLimits();
        System.out.println("CleanBatchTest ok");
    }

    private static void partialOnDefiniteRefusal() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        fixture.host.targets.add(target("example.second", 8, false));
        fixture.host.refusal = "example.second";
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        CleanContract.Receipt receipt = report(fixture.batch.execute(execute(preview, "example.first", "example.second"))).receipt();
        expect(CleanContract.BatchState.PARTIAL, receipt.state());
        expect(2, receipt.items().size());
        expect(CleanContract.StepState.COMPLETE, receipt.items().get(0).state());
        expect(null, receipt.items().get(0).code());
        expect(CleanContract.StepState.FAILED, receipt.items().get(1).state());
        expect(CleanContract.Code.EXECUTION_FAILED, receipt.items().get(1).code());
        expect(5, receipt.revision());
        expect(4, receipt.items().get(0).estimatedBytes());
        expect(List.of("example.first", "example.second"), fixture.host.cleared);
        expect(false, Files.readString(fixture.file(preview.batchId())).contains("not-executed"));
        fixture.close();
    }

    private static void unknownDoesNotLeakRawText() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        fixture.host.targets.add(target("example.second", 8, false));
        fixture.host.targets.add(target("example.third", 1, true));
        fixture.host.boom = "example.second";
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        CleanContract.Receipt receipt = report(fixture.batch.execute(
                execute(preview, "example.first", "example.second", "example.third"))).receipt();
        expect(CleanContract.BatchState.UNKNOWN, receipt.state());
        expect(CleanContract.StepState.COMPLETE, receipt.items().get(0).state());
        expect(CleanContract.StepState.UNKNOWN, receipt.items().get(1).state());
        expect(CleanContract.Code.UNKNOWN, receipt.items().get(1).code());
        expect(CleanContract.StepState.SKIPPED, receipt.items().get(2).state());
        expect(CleanContract.Code.UNKNOWN, receipt.items().get(2).code());
        String text = Files.readString(fixture.file(preview.batchId()));
        expect(false, text.contains("boom-raw-secret"));
        expect(List.of("example.first", "example.second"), fixture.host.cleared);
        fixture.close();
    }

    private static void duplicatePackagesDoNotRun() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        fixture.host.targets.add(target("example.first", 9, true));
        CleanContract.Reply preview = fixture.batch.preview(CleanContract.Mode.ENHANCED);
        expect(CleanContract.Code.INVALID, refused(preview).failure().code());
        expect(0, fixture.host.cleared.size());

        Fixture again = Fixture.open();
        again.host.targets.add(target("example.first", 4, false));
        CleanContract.Preview offered = offer(again, CleanContract.Mode.ENHANCED);
        List<String> packages = new ArrayList<>();
        packages.add("example.first");
        packages.add("example.first");
        CleanContract.Reply reply = again.batch.execute(new CleanContract.Execute(
                offered.previewId(), offered.batchId(), offered.mode(), true, packages));
        expect(CleanContract.Code.INVALID, refused(reply).failure().code());
        expect(0, again.host.cleared.size());
        packages.add("example.mutated");
        expect(0, again.host.cleared.size());
        fixture.close();
        again.close();
    }

    private static void sameContentRunsOnce() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.second", 8, false));
        fixture.host.targets.add(target("example.first", 4, true));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        CleanContract.Execute forward = execute(preview, "example.second", "example.first");
        CleanContract.Receipt first = report(fixture.batch.execute(forward)).receipt();
        CleanContract.Execute reversed = execute(preview, "example.first", "example.second");
        CleanContract.Receipt second = report(fixture.batch.execute(reversed)).receipt();
        expect(first, second);
        expect(List.of("example.second", "example.first"), fixture.host.cleared);
        expect(1, count(fixture.host.cleared, "example.first"));
        expect(1, count(fixture.host.cleared, "example.second"));
        fixture.close();
    }

    private static void differentContentConflicts() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        fixture.host.targets.add(target("example.second", 8, false));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        report(fixture.batch.execute(execute(preview, "example.first")));
        CleanContract.Reply again = fixture.batch.execute(execute(preview, "example.second"));
        expect(CleanContract.Code.CONFLICT, refused(again).failure().code());
        expect(preview.batchId(), refused(again).failure().batchId());
        expect(List.of("example.first"), fixture.host.cleared);
        fixture.close();
    }

    private static void firstWriteFailureSkipsHost() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        fixture.store.failBeforeMove(true);
        CleanContract.Reply reply = fixture.batch.execute(execute(preview, "example.first"));
        expect(CleanContract.Code.IO, refused(reply).failure().code());
        expect(preview.batchId(), refused(reply).failure().batchId());
        expect(0, fixture.host.cleared.size());
        expect(false, Files.exists(fixture.file(preview.batchId())));
        fixture.close();
    }

    private static void crashAtEachStep() throws Exception {
        crashCreated();
        crashBeforeHost();
        crashInsideHost();
        crashAfterFirstResult();
        crashDuringRecover();
    }

    private static void crashCreated() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        fixture.host.targets.add(target("example.second", 8, false));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        fixture.probe = "created";
        mustHalt(() -> fixture.batch.execute(execute(preview, "example.first", "example.second")), "created");
        expect(0, fixture.host.cleared.size());
        CleanContract.Receipt recovered = recover(fixture, preview.batchId());
        expect(CleanContract.BatchState.FAILED, recovered.state());
        expect(CleanContract.StepState.SKIPPED, recovered.items().get(0).state());
        expect(CleanContract.StepState.SKIPPED, recovered.items().get(1).state());
        expect(0, fixture.host.cleared.size());
        fixture.close();
    }

    private static void crashBeforeHost() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        fixture.host.targets.add(target("example.second", 8, false));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        fixture.probe = "running:example.first";
        mustHalt(() -> fixture.batch.execute(execute(preview, "example.first", "example.second")), "running:example.first");
        expect(0, fixture.host.cleared.size());
        CleanContract.Receipt recovered = recover(fixture, preview.batchId());
        expect(CleanContract.BatchState.UNKNOWN, recovered.state());
        expect(CleanContract.StepState.UNKNOWN, recovered.items().get(0).state());
        expect(CleanContract.StepState.SKIPPED, recovered.items().get(1).state());
        expect(0, fixture.host.cleared.size());
        fixture.close();
    }

    private static void crashInsideHost() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        fixture.host.halt = "example.first";
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        mustHalt(() -> fixture.batch.execute(execute(preview, "example.first")), "example.first");
        expect(List.of("example.first"), fixture.host.cleared);
        CleanContract.Receipt recovered = recover(fixture, preview.batchId());
        expect(CleanContract.BatchState.UNKNOWN, recovered.state());
        expect(CleanContract.StepState.UNKNOWN, recovered.items().get(0).state());
        expect(List.of("example.first"), fixture.host.cleared);
        fixture.close();
    }

    private static void crashAfterFirstResult() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        fixture.host.targets.add(target("example.second", 8, false));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        fixture.probe = "result:example.first";
        mustHalt(() -> fixture.batch.execute(execute(preview, "example.first", "example.second")), "result:example.first");
        expect(List.of("example.first"), fixture.host.cleared);
        CleanContract.Receipt recovered = recover(fixture, preview.batchId());
        expect(CleanContract.BatchState.PARTIAL, recovered.state());
        expect(CleanContract.StepState.COMPLETE, recovered.items().get(0).state());
        expect(CleanContract.StepState.SKIPPED, recovered.items().get(1).state());
        expect(List.of("example.first"), fixture.host.cleared);
        fixture.close();
    }

    private static void crashDuringRecover() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        fixture.probe = "created";
        mustHalt(() -> fixture.batch.execute(execute(preview, "example.first")), "created");
        fixture.probe = "recover";
        mustHalt(() -> fixture.reopen(), "recover");
        expect(CleanContract.BatchState.RUNNING, report(fixture.batch.status(preview.batchId())).receipt().state());
        fixture.probe = null;
        CleanContract.Receipt recovered = recover(fixture, preview.batchId());
        expect(CleanContract.BatchState.FAILED, recovered.state());
        expect(0, fixture.host.cleared.size());
        fixture.close();
    }

    private static void directorySyncFailure() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        fixture.store.failDirectorySync(true);
        CleanContract.Reply reply = fixture.batch.execute(execute(preview, "example.first"));
        expect(CleanContract.Code.IO, refused(reply).failure().code());
        expect(0, fixture.host.cleared.size());
        fixture.store.failDirectorySync(false);
        CleanContract.Receipt recovered = recover(fixture, preview.batchId());
        expect(CleanContract.BatchState.FAILED, recovered.state());
        expect(CleanContract.StepState.SKIPPED, recovered.items().get(0).state());
        expect(0, fixture.host.cleared.size());
        fixture.close();
    }

    private static void corruptFileStays() throws Exception {
        Fixture fixture = Fixture.open();
        String batchId = "22222222222222222222222222222222";
        Path file = fixture.file(batchId);
        Files.writeString(file, "{");
        byte[] before = Files.readAllBytes(file);
        CleanContract.Reply reply = fixture.batch.status(batchId);
        expect(CleanContract.Code.CORRUPT, refused(reply).failure().code());
        expect(batchId, refused(reply).failure().batchId());
        expect(true, java.util.Arrays.equals(before, Files.readAllBytes(file)));
        expect(0, fixture.host.cleared.size());
        fixture.close();
    }

    private static void expiredPreview() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, false));
        fixture.clock.elapsed = 0;
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        fixture.clock.elapsed = 299_999;
        report(fixture.batch.execute(execute(preview, "example.first")));
        fixture.close();

        Fixture expired = Fixture.open();
        expired.host.targets.add(target("example.first", 4, false));
        expired.clock.elapsed = 10;
        CleanContract.Preview stale = offer(expired, CleanContract.Mode.ENHANCED);
        expired.clock.elapsed = 10 + 300_000;
        CleanContract.Reply reply = expired.batch.execute(execute(stale, "example.first"));
        expect(CleanContract.Code.EXPIRED, refused(reply).failure().code());
        expect(0, expired.host.cleared.size());
        expired.close();
    }

    private static void capacityExceeded() throws Exception {
        Path dir = Files.createTempDirectory("clean-capacity");
        Fixture fixture = Fixture.open(dir, 64, 64);
        fixture.host.targets.add(target("example.first", 4, false));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        CleanContract.Reply reply = fixture.batch.execute(execute(preview, "example.first"));
        expect(CleanContract.Code.IO, refused(reply).failure().code());
        expect(0, fixture.host.cleared.size());
        expect(false, Files.exists(fixture.file(preview.batchId())));
        fixture.close();
    }

    private static void concurrentSameSubmitOnce() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, true));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        CountDownLatch entered = new CountDownLatch(1);
        CountDownLatch release = new CountDownLatch(1);
        fixture.host.gate = () -> {
            entered.countDown();
            if (!release.await(2, TimeUnit.SECONDS)) {
                throw new IllegalStateException("release");
            }
        };
        AtomicReference<CleanContract.Reply> first = new AtomicReference<>();
        AtomicReference<CleanContract.Reply> second = new AtomicReference<>();
        AtomicReference<Throwable> failure = new AtomicReference<>();
        Thread leader = new Thread(() -> {
            try {
                first.set(fixture.batch.execute(execute(preview, "example.first")));
            } catch (Throwable error) {
                failure.set(error);
                entered.countDown();
            }
        });
        leader.start();
        expect(true, entered.await(2, TimeUnit.SECONDS));
        Thread follower = new Thread(() -> {
            try {
                second.set(fixture.batch.execute(execute(preview, "example.first")));
            } catch (Throwable error) {
                failure.set(error);
            }
        });
        follower.start();
        Thread.sleep(50);
        expect(1, fixture.host.cleared.size());
        release.countDown();
        leader.join(2000);
        follower.join(2000);
        expect(null, failure.get());
        expect(report(first.get()).receipt(), report(second.get()).receipt());
        expect(List.of("example.first"), fixture.host.cleared);
        fixture.close();
    }

    private static void ownFlagReachesHost() throws Exception {
        Fixture fixture = Fixture.open();
        fixture.host.targets.add(target("example.first", 4, true));
        fixture.host.targets.add(target("example.second", 8, false));
        CleanContract.Preview preview = offer(fixture, CleanContract.Mode.ENHANCED);
        fixture.host.targets.set(0, new CleanContract.Target("example.first", 99, true));
        report(fixture.batch.execute(execute(preview, "example.first", "example.second")));
        expect(List.of("example.first:true", "example.second:false"), fixture.host.seen);
        CleanContract.Receipt receipt = report(fixture.batch.status(preview.batchId())).receipt();
        expect(4, receipt.items().get(0).estimatedBytes());
        fixture.close();
    }

    private static void standardDenyAndTargetChange() throws Exception {
        Fixture denied = Fixture.open();
        denied.host.targets.add(target("example.first", 4, false));
        CleanContract.Preview preview = offer(denied, CleanContract.Mode.STANDARD);
        CleanContract.Reply reply = denied.batch.execute(execute(preview, "example.first"));
        expect(CleanContract.Code.DENIED, refused(reply).failure().code());
        expect(0, denied.host.cleared.size());
        denied.close();

        Fixture missing = Fixture.open();
        missing.host.targets.add(target("example.first", 4, true));
        CleanContract.Preview offered = offer(missing, CleanContract.Mode.STANDARD);
        missing.host.targets.clear();
        CleanContract.Reply changed = missing.batch.execute(execute(offered, "example.first"));
        expect(CleanContract.Code.TARGET_CHANGED, refused(changed).failure().code());
        expect(0, missing.host.cleared.size());
        missing.close();
    }

    private static void previewLimits() throws Exception {
        Fixture full = Fixture.open();
        full.host.targets.add(target("example.first", 1, true));
        for (int i = 0; i < 8; i++) {
            offer(full, CleanContract.Mode.STANDARD);
        }
        expect(CleanContract.Code.BUSY, refused(full.batch.preview(CleanContract.Mode.STANDARD)).failure().code());
        full.close();

        Fixture crowded = Fixture.open();
        for (int i = 0; i < 1025; i++) {
            crowded.host.targets.add(target("app.p" + i, 1, false));
        }
        expect(CleanContract.Code.INVALID, refused(crowded.batch.preview(CleanContract.Mode.ENHANCED)).failure().code());
        expect(0, crowded.host.cleared.size());
        crowded.close();
    }

    private static CleanContract.Receipt recover(Fixture fixture, String batchId) {
        fixture.probe = null;
        fixture.reopen();
        return report(fixture.batch.status(batchId)).receipt();
    }

    private static CleanContract.Preview offer(Fixture fixture, CleanContract.Mode mode) {
        CleanContract.Reply reply = fixture.batch.preview(mode);
        if (reply instanceof CleanContract.Offered offered) {
            return offered.preview();
        }
        throw new AssertionError("expected preview, got " + reply);
    }

    private static CleanContract.Execute execute(CleanContract.Preview preview, String... packages) {
        return new CleanContract.Execute(preview.previewId(), preview.batchId(), preview.mode(), true, List.of(packages));
    }

    private static CleanContract.Report report(CleanContract.Reply reply) {
        if (reply instanceof CleanContract.Report report) {
            return report;
        }
        throw new AssertionError("expected report, got " + reply);
    }

    private static CleanContract.Refused refused(CleanContract.Reply reply) {
        if (reply instanceof CleanContract.Refused refused) {
            return refused;
        }
        throw new AssertionError("expected refusal, got " + reply);
    }

    private static void mustHalt(Thunk call, String point) {
        try {
            call.run();
        } catch (CleanBatch.Halt halt) {
            expect(point, halt.getMessage());
            return;
        } catch (Exception error) {
            throw new AssertionError("expected halt " + point, error);
        }
        throw new AssertionError("expected halt " + point);
    }

    private static CleanContract.Target target(String name, long bytes, boolean own) {
        return new CleanContract.Target(name, bytes, own);
    }

    private static int count(List<String> values, String want) {
        int seen = 0;
        for (String value : values) {
            if (value.equals(want)) {
                seen++;
            }
        }
        return seen;
    }

    private static void expect(Object want, Object got) {
        if (want instanceof Number && got instanceof Number) {
            if (((Number) want).longValue() != ((Number) got).longValue()) {
                throw new AssertionError("want " + want + " got " + got);
            }
            return;
        }
        if (want == null ? got != null : !want.equals(got)) {
            throw new AssertionError("want " + want + " got " + got);
        }
    }

    private interface Thunk {
        void run() throws Exception;
    }

    private static final class Clock implements CleanContract.TimeSource {
        long wall = 1_000;
        long elapsed;

        public long wallMs() { return wall; }
        public long elapsedMs() { return elapsed; }
    }

    private static final class MemoryHost implements CleanContract.Host {
        final List<CleanContract.Target> targets = new ArrayList<>();
        final List<String> cleared = new ArrayList<>();
        final List<String> seen = new ArrayList<>();
        String refusal;
        String boom;
        String halt;
        Thunk gate;

        public List<CleanContract.Target> visible(CleanContract.Mode mode) {
            return List.copyOf(targets);
        }

        public void clear(CleanContract.Mode mode, CleanContract.Target target) throws java.io.IOException {
            cleared.add(target.packageName());
            seen.add(target.packageName() + ":" + target.own());
            if (gate != null) {
                try {
                    gate.run();
                } catch (RuntimeException error) {
                    throw error;
                } catch (Exception error) {
                    throw new IllegalStateException(error);
                }
            }
            if (target.packageName().equals(halt)) {
                throw new CleanBatch.Halt(halt);
            }
            if (target.packageName().equals(refusal)) {
                throw new CleanBatch.DefiniteRefusal();
            }
            if (target.packageName().equals(boom)) {
                throw new IllegalStateException("boom-raw-secret");
            }
        }
    }

    private static final class Fixture {
        final Path dir;
        final Clock clock = new Clock();
        final MemoryHost host = new MemoryHost();
        final CleanStore store;
        final List<String> ids = new ArrayList<>();
        int cursor;
        String probe;
        CleanBatch batch;

        private Fixture(Path dir, long directoryBytes, long entryBytes) throws Exception {
            this.dir = dir;
            for (int i = 1; i <= 40; i++) {
                ids.add(String.format("%032x", i));
            }
            store = new CleanStore(dir, directoryBytes, entryBytes);
            reopen();
        }

        static Fixture open() throws Exception {
            return open(Files.createTempDirectory("clean-batch"), CleanStore.DEFAULT_DIRECTORY_BYTES, CleanStore.DEFAULT_ENTRY_BYTES);
        }

        static Fixture open(Path dir, long directoryBytes, long entryBytes) throws Exception {
            return new Fixture(dir, directoryBytes, entryBytes);
        }

        void reopen() {
            batch = new CleanBatch(host, clock, store, this::nextId, point -> {
                if (probe != null && probe.equals(point)) {
                    throw new CleanBatch.Halt(point);
                }
            });
        }

        String nextId() {
            if (cursor >= ids.size()) {
                throw new IllegalStateException("ids exhausted");
            }
            return ids.get(cursor++);
        }

        Path file(String batchId) {
            return dir.resolve(batchId + ".json");
        }

        void close() throws Exception {
            store.close();
            Files.walk(dir).sorted((left, right) -> right.compareTo(left)).forEach(path -> {
                try {
                    Files.deleteIfExists(path);
                } catch (Exception error) {
                    throw new IllegalStateException(error);
                }
            });
        }
    }
}
