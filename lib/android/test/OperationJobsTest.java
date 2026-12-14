package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

final class OperationJobsTest {
    public static void main(String[] args) throws Exception {
        Path root = Files.createTempDirectory("operation-jobs");
        AtomicLong clock = new AtomicLong(System.currentTimeMillis());
        OperationJobs jobs = new OperationJobs(root, clock::get);
        CountDownLatch entered = new CountDownLatch(1), release = new CountDownLatch(1);
        AtomicInteger calls = new AtomicInteger();
        String id = "a".repeat(32), queuedID = "b".repeat(32);
        Json input = Json.obj().put("command", "test");
        jobs.start(id, "shell", input, () -> {
            calls.incrementAndGet(); entered.countDown(); release.await(2, TimeUnit.SECONDS);
            return Json.obj().put("stdout", "done");
        });
        if (!entered.await(1, TimeUnit.SECONDS)) { throw new AssertionError("not started"); }
        for (int i = 0; i < 30; i++) {
            jobs.start(id, "shell", input, () -> { throw new AssertionError("replayed"); });
        }
        expect(calls.get() == 1);
        expect(jobs.status(id).get("state").string().equals("running"));
        // A new process has only persisted facts. It cannot execute an old request on query or resubmit.
        OperationJobs restarted = new OperationJobs(root);
        expect(restarted.status(id).get("state").string().equals("result_unknown"));
        expect(restarted.start(id, "shell", input, () -> { throw new AssertionError("restarted replay"); })
                .get("state").string().equals("result_unknown"));
        restarted.close();
        try { jobs.start(id, "shell", Json.obj().put("command", "different"), () -> Json.obj()); throw new AssertionError(); }
        catch (FileFailure expected) {}
        jobs.start(queuedID, "shell", input, () -> { throw new AssertionError("expired mutation ran"); });
        clock.addAndGet(OperationJobs.QUEUE_MS + 1);
        expect(jobs.status(queuedID).get("state").string().equals("expired"));
        release.countDown();
        for (int i = 0; i < 100 && !jobs.status(id).get("state").string().equals("completed"); i++) { Thread.sleep(5); }
        expect(jobs.status(id).get("result").get("stdout").string().equals("done"));
        jobs.close();
        try {
            jobs.start("e".repeat(32), "shell", input, () -> { calls.incrementAndGet(); return Json.obj(); });
            throw new AssertionError("closed service accepted work");
        } catch (FileFailure expected) {
            expect(expected.getMessage().contains("尚未执行"));
        }
        expect(calls.get() == 1);
        jobs.close();
        OperationJobs restored = new OperationJobs(root);
        expect(restored.status(id).get("state").string().equals("completed"));
        expect(restored.status(queuedID).get("state").string().equals("expired"));
        expect(Files.getPosixFilePermissions(root.resolve(id + ".json")).equals(java.nio.file.attribute.PosixFilePermissions.fromString("rw-------")));
        expect(!Files.readString(root.resolve(id + ".json")).contains("command"));
        restored.close();
        closePreservesExpiredReceipt();
        detailDoesNotExecute();
        System.out.println("OperationJobsTest ok");
    }
    private static void closePreservesExpiredReceipt() throws Exception {
        Path root = Files.createTempDirectory("operation-jobs-close");
        AtomicLong clock = new AtomicLong(System.currentTimeMillis());
        OperationJobs jobs = new OperationJobs(root, clock::get);
        CountDownLatch entered = new CountDownLatch(1), release = new CountDownLatch(1);
        String running = "c".repeat(32), expired = "d".repeat(32);
        Json input = Json.obj().put("command", "test");
        try {
            jobs.start(running, "shell", input, () -> {
                entered.countDown(); release.await(); return Json.obj();
            });
            expect(entered.await(5, TimeUnit.SECONDS));
            // Keep the worker from removing the expired entry before close.
            synchronized (jobs) {
                jobs.start(expired, "shell", input, () -> { throw new AssertionError("expired mutation ran"); });
                clock.addAndGet(OperationJobs.QUEUE_MS + 1);
                expect(jobs.status(expired).get("state").string().equals("expired"));
                jobs.close();
            }
            OperationJobs restored = new OperationJobs(root);
            try {
                expect(restored.status(expired).get("state").string().equals("expired"));
                expect(restored.status(running).get("state").string().equals("result_unknown"));
            } finally { restored.close(); }
        } finally { release.countDown(); jobs.close(); }
    }
    private static void detailDoesNotExecute() throws Exception {
        Path root = Files.createTempDirectory("operation-jobs-detail");
        try {
            String mac = "ab".repeat(16);
            String op = "cd".repeat(16);
            Files.writeString(root.resolve(mac + "." + op + ".rec"),
                    String.join("\t", "v1", mac, op, "shell", "ab", "complete", "1", "boot", "1", "2", "-"));
            AtomicInteger runs = new AtomicInteger();
            ActivityPages pages = new ActivityPages(root, null, null, runs::incrementAndGet);
            ActivityProjection.Page page = pages.detail(op);
            expect(runs.get() == 0 && page.rows().size() == 1
                    && page.rows().get(0).outcome() == ActivityProjection.Outcome.COMPLETE);
            expect(pages.detail("00112233445566778899aabbccddeeff").rows().isEmpty());
            expect(runs.get() == 0);
        } finally {
            try (var walk = Files.walk(root)) {
                walk.sorted(java.util.Comparator.reverseOrder()).forEach(path -> {
                    try {
                        Files.deleteIfExists(path);
                    } catch (Exception error) {
                        throw new RuntimeException(error);
                    }
                });
            }
        }
    }
    private static void expect(boolean value) { if (!value) { throw new AssertionError(); } }
}
