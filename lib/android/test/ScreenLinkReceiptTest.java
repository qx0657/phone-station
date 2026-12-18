package dev.phonestation;

import dev.phonestation.link.LinkReceipts;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * 截图的开始、查询和清理共用一套回执。关闭和查询不能执行成上一次打开；
 * 同一开始再提交不重拍；release 可以重复调用。
 */
final class ScreenLinkReceiptTest {
    public static void main(String[] args) throws Exception {
        Path root = Files.createTempDirectory("screen-link-receipts");
        try (LinkReceipts store = new LinkReceipts(root)) {
            receipts(store);
        } finally {
            delete(root);
        }
        captures();
        System.out.println("screen link receipts ok");
    }

    private static void receipts(LinkReceipts store) throws Exception {
        String mac = id(1);
        String open = id(2);
        AtomicInteger runs = new AtomicInteger();
        byte[] openBody = "{\"sessionId\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"}".getBytes();
        store.submit(mac, open, "screen.open", openBody, () -> {
            runs.incrementAndGet();
            return "{\"state\":\"confirming\"}".getBytes();
        });
        LinkReceipts.Receipt opened = await(store, mac, open, "complete");
        if (!opened.applied || runs.get() != 1) {
            throw new AssertionError("open");
        }
        LinkReceipts.Receipt blocked = store.submit(mac, open, "screen.close", "{\"close\":true}".getBytes(), () -> {
            runs.incrementAndGet();
            return "{\"state\":\"stopped\"}".getBytes();
        });
        if (!"conflict".equals(blocked.state) || runs.get() != 1) {
            throw new AssertionError("close reused open");
        }
        String close = id(3);
        store.submit(mac, close, "screen.close", "{\"close\":true}".getBytes(), () -> {
            runs.incrementAndGet();
            return "{\"state\":\"stopped\"}".getBytes();
        });
        LinkReceipts.Receipt closed = await(store, mac, close, "complete");
        if (!"screen.close".equals(closed.method) || runs.get() != 2 || !"complete".equals(store.query(mac, open).state)) {
            throw new AssertionError("fresh close");
        }

        String job = id(4);
        byte[] start = ("{\"jobId\":\"" + job + "\"}").getBytes();
        AtomicInteger shots = new AtomicInteger();
        store.submit(mac, job, "screen.capturestart", start, () -> {
            shots.incrementAndGet();
            return ("{\"state\":\"queued\",\"jobId\":\"" + job + "\"}").getBytes();
        });
        await(store, mac, job, "complete");
        LinkReceipts.Receipt replay = store.submit(mac, job, "screen.capturestart", start, () -> {
            shots.incrementAndGet();
            return "{\"state\":\"again\"}".getBytes();
        });
        if (shots.get() != 1 || !"complete".equals(replay.state) || new String(replay.body).contains("again")) {
            throw new AssertionError("recapture");
        }
        String statusOp = id(5);
        AtomicInteger polls = new AtomicInteger();
        LinkReceipts.Receipt status = store.submit(mac, statusOp, "operation.status", start, () -> {
            polls.incrementAndGet();
            return ("{\"state\":\"running\",\"jobId\":\"" + job + "\"}").getBytes();
        });
        if (polls.get() != 1 || !"running".equals(jsonState(status.body)) || !"queued".equals(jsonState(store.query(mac, job).body))) {
            throw new AssertionError("status hit start");
        }
        LinkReceipts.Receipt again = store.submit(mac, id(6), "screen.capturestatus", start, () -> {
            polls.incrementAndGet();
            return "{\"available\":false}".getBytes();
        });
        if (polls.get() != 2 || !"complete".equals(again.state) || shots.get() != 1) {
            throw new AssertionError("capture status");
        }
    }

    private static void captures() throws Exception {
        Path home = Files.createTempDirectory("screen-capture-claim");
        FileOps files = new FileOps(home);
        Path jobs = Files.createTempDirectory("screen-capture-jobs");
        byte[] png = FileOps.parseHex("89504e470d0a1a0a00");
        String request = UUID.randomUUID().toString();
        String job = request.replace("-", "");
        AtomicInteger shots = new AtomicInteger();
        try (OperationJobs operations = new OperationJobs(jobs)) {
            operations.start(job, "capture", Json.obj().put("requestId", request), () -> {
                shots.incrementAndGet();
                ScreenCapture.claim(files, request, () -> {});
                return ScreenCapture.store(files, request, png, () -> {}, true);
            });
            Json done = awaitJob(operations, job);
            if (!"completed".equals(done.get("state").string()) || shots.get() != 1) {
                throw new AssertionError("job " + done.emit());
            }
            Json replay = operations.start(job, "capture", Json.obj().put("requestId", request), () -> {
                shots.incrementAndGet();
                return Json.obj();
            });
            if (shots.get() != 1 || !"completed".equals(replay.get("state").string())) {
                throw new AssertionError("job replay");
            }
            Json status = operations.status(job);
            if (shots.get() != 1 || !"completed".equals(status.get("state").string())) {
                throw new AssertionError("job status");
            }
            if (!ScreenCapture.status(files, request).get("available").boolValue() || shots.get() != 1) {
                throw new AssertionError("file status");
            }
            ScreenCapture.release(files, request);
            Json second = ScreenCapture.release(files, request);
            if (!second.get("released").boolValue() || !second.get("alreadyReleased").boolValue()) {
                throw new AssertionError("release");
            }
            if (ScreenCapture.status(files, request).get("available").boolValue() || Files.exists(home.resolve(ScreenCapture.path(request)))) {
                throw new AssertionError("deleted");
            }
            try {
                operations.start(job, "capture", Json.obj().put("requestId", UUID.randomUUID().toString()), () -> {
                    shots.incrementAndGet();
                    return Json.obj();
                });
                throw new AssertionError("other body");
            } catch (FileFailure expected) {
                if (shots.get() != 1) {
                    throw new AssertionError("other body ran");
                }
            }
            String missing = "0123456789abcdef0123456789abcdef";
            if (!"missing".equals(operations.status(missing).get("state").string())) {
                throw new AssertionError("missing");
            }
        }
    }

    private static String jsonState(byte[] body) {
        Json parsed = Json.parse(new String(body));
        return parsed.get("state") == null ? "" : parsed.get("state").string();
    }

    private static Json awaitJob(OperationJobs operations, String job) throws Exception {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
        Json receipt = operations.status(job);
        while (System.nanoTime() < deadline) {
            String state = receipt.get("state").string();
            if (!"queued".equals(state) && !"running".equals(state)) {
                return receipt;
            }
            Thread.sleep(10);
            receipt = operations.status(job);
        }
        return receipt;
    }

    private static LinkReceipts.Receipt await(LinkReceipts store, String mac, String op, String state) throws Exception {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
        LinkReceipts.Receipt receipt = store.query(mac, op);
        while (System.nanoTime() < deadline) {
            if (state.equals(receipt.state)) {
                return receipt;
            }
            Thread.sleep(10);
            receipt = store.query(mac, op);
        }
        throw new AssertionError(receipt.state);
    }

    private static String id(int n) {
        return String.format("%032x", n);
    }

    private static void delete(Path root) throws Exception {
        try (var walk = Files.walk(root)) {
            walk.sorted((a, b) -> b.getNameCount() - a.getNameCount()).forEach(path -> {
                try {
                    Files.deleteIfExists(path);
                } catch (Exception ignored) {
                }
            });
        }
    }
}
