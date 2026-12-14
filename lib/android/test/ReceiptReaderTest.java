package dev.phonestation;

import dev.phonestation.link.ReceiptReader;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.util.concurrent.atomic.AtomicInteger;

/** 旧列、坏行、空文件、同一时间、超大记录、缺失目录、未知状态、相机和清理部分完成。 */
final class ReceiptReaderTest {
    public static void main(String[] args) throws Exception {
        formats();
        Path root = Files.createTempDirectory("receipt-reader");
        Path camera = root.resolve("camera");
        Path clean = root.resolve("clean");
        Files.createDirectories(camera);
        Files.createDirectories(clean);
        try {
            String mac = "0123456789abcdef0123456789abcdef";
            String older = "a".repeat(32);
            String newer = "b".repeat(32);
            String unknown = "c".repeat(32);
            String transfer = "d".repeat(32);
            String batchNoise = "e".repeat(32);
            String clip = "f".repeat(32);
            String batch = "9".repeat(32);
            long same = 5_000L;
            write(root, mac, older, "media.delete", "complete", 11, "-", same);
            write(root, mac, newer, "apps.open", "complete", 11, "-", same);
            write(root, mac, unknown, "apps.open", "mystery", 12, "-", 4_000L);
            write(root, mac, transfer, "file.pull", "complete", 10, "YQ==", 8_000L);
            write(root, mac, batchNoise, "storage.batch", "complete", 11, "-", 9_000L);
            write(root, mac, clip, "clipboard.set", "complete", 11, "c2VjcmV0", 3_000L);
            Files.writeString(root.resolve(mac + ".11111111111111111111111111111111.rec"), "");
            Files.writeString(root.resolve(mac + ".22222222222222222222222222222222.rec"), "not-a-receipt");
            byte[] wide = new byte[1024 * 1024 + 1];
            Files.write(root.resolve(mac + ".33333333333333333333333333333333.rec"), wide);
            Path requested = camera.resolve("requested.json");
            Path saved = camera.resolve("saved.json");
            Files.writeString(requested, "{\"id\":\"cam-requested\",\"state\":\"requested\",\"saved\":false}");
            Files.writeString(saved, "{\"id\":\"cam-saved\",\"state\":\"saved\",\"saved\":true}");
            Files.setLastModifiedTime(requested, FileTime.fromMillis(6_000L));
            Files.setLastModifiedTime(saved, FileTime.fromMillis(5_500L));
            Files.writeString(clean.resolve("noise-preview.json"),
                    "{\"schema\":2,\"request\":{\"action\":\"preview\",\"batchId\":\"" + batch + "\"},\"receipt\":{\"state\":\"complete\",\"batchId\":\"" + batch + "\",\"updatedAtMs\":99}}");
            Files.writeString(clean.resolve("noise-status.json"),
                    "{\"schema\":2,\"request\":{\"action\":\"status\",\"batchId\":\"" + batch + "\"},\"receipt\":{\"state\":\"complete\",\"batchId\":\"" + batch + "\",\"updatedAtMs\":98}}");
            Files.writeString(clean.resolve(batch + ".json"),
                    "{\"schema\":2,\"request\":{\"action\":\"execute\",\"batchId\":\"" + batch + "\"},\"receipt\":{\"state\":\"partial\",\"batchId\":\"" + batch + "\",\"updatedAtMs\":10}}");
            Path kept = root.resolve(mac + "." + transfer + ".rec");
            byte[] before = Files.readAllBytes(kept);
            FileTime stamp = Files.getLastModifiedTime(kept);
            AtomicInteger runs = new AtomicInteger();
            ActivityPages pages = new ActivityPages(root, camera, clean, runs::incrementAndGet);
            ActivityProjection.Page page = pages.list();
            expect(page.available(), "directory can be read");
            expect(runs.get() == 0, "list does not execute");
            expect(page.damagedCount() == 3, "empty, bad and oversized");
            java.util.List<String> ids = new java.util.ArrayList<>();
            for (ActivityProjection.Row row : page.rows()) {
                ids.add(row.id());
                String shown = row.id() + row.source() + row.action() + row.outcome() + row.businessId();
                expect(!shown.contains("c2VjcmV0") && !shown.contains("secret"), "metadata only");
            }
            expect(ids.equals(java.util.List.of(transfer, "cam-requested", "cam-saved", older, newer, unknown, clip, batch)),
                    "time then id, noise dropped: " + ids);
            ActivityProjection.Row pulled = row(page, transfer);
            expect("传输".equals(pulled.action()) && pulled.outcome() == ActivityProjection.Outcome.UNKNOWN, "transfer is not success");
            expect(pulled.businessId().isEmpty(), "transfer has no business id");
            ActivityProjection.Row partial = row(page, batch);
            expect("storage.batch".equals(partial.action()) && batch.equals(partial.businessId())
                    && partial.outcome() == ActivityProjection.Outcome.PARTIAL, "clean joins by batchId");
            expect(row(page, "cam-requested").outcome() == ActivityProjection.Outcome.REQUESTED, "camera requested");
            expect(row(page, "cam-saved").outcome() == ActivityProjection.Outcome.COMPLETE, "camera saved");
            expect(row(page, unknown).outcome() == ActivityProjection.Outcome.UNKNOWN, "unknown state stays");
            expect(!ids.contains(batchNoise), "storage.batch receipt is not a clean success");
            ActivityProjection.Page missing = pages.detail("00112233445566778899aabbccddeeff");
            expect(missing.rows().isEmpty(), "missing id is empty");
            expect(runs.get() == 0, "detail does not execute");
            expect(pages.detail(older).rows().size() == 1 && older.equals(pages.detail(older).rows().get(0).id()), "explicit id");
            expect(java.util.Arrays.equals(before, Files.readAllBytes(kept)), "bytes stay");
            expect(stamp.equals(Files.getLastModifiedTime(kept)), "mtime stays");
            ActivityProjection.Page gone = new ActivityPages(root.resolve("missing"), null, null, runs::incrementAndGet).list();
            expect(!gone.available() && gone.rows().isEmpty(), "missing directory");
            expect(runs.get() == 0, "unread directory does not execute");
            System.out.println("ReceiptReaderTest ok");
        } finally {
            delete(root);
        }
    }

    private static void formats() {
        String mac = "ab".repeat(16);
        String op = "cd".repeat(16);
        ReceiptReader.Fields ten = ReceiptReader.parse(String.join("\t", "v1", mac, op, "file.pull", "ab", "complete", "1", "boot", "4", "YQ=="));
        ReceiptReader.Fields eleven = ReceiptReader.parse(String.join("\t", "v1", mac, op, "media.delete", "ab", "complete", "1", "boot", "4", "9", "-"));
        ReceiptReader.Fields twelve = ReceiptReader.parse(String.join("\t", "v1", mac, op, "apps.open", "ab", "failed", "0", "boot", "4", "9", "-", "ignored"));
        expect(ten != null && ten.columns == 10 && ten.finished == 4 && ten.bodyStored, "10 columns");
        expect(eleven != null && eleven.columns == 11 && eleven.finished == 9 && !eleven.bodyStored, "11 columns");
        expect(twelve != null && twelve.columns == 12 && twelve.finished == 9 && "failed".equals(twelve.state), "12 columns");
        expect(ReceiptReader.parse("") == null && ReceiptReader.parse(null) == null, "empty");
        expect(ReceiptReader.parse(String.join("\t", "v1", mac, op, "apps.open", "ab", "complete", "1", "boot", "4", "9", "%%%")) == null, "bad line");
    }

    private static void write(Path root, String mac, String op, String method, String state, int columns, String body, long modified) throws Exception {
        String elapsed = "4";
        String finished = "9";
        String line = columns == 10
                ? String.join("\t", "v1", mac, op, method, "ab", state, "1", "boot", elapsed, body)
                : String.join("\t", "v1", mac, op, method, "ab", state, "1", "boot", elapsed, finished, body)
                    + (columns == 12 ? "\textra" : "");
        Path file = root.resolve(mac + "." + op + ".rec");
        Files.writeString(file, line);
        Files.setLastModifiedTime(file, FileTime.fromMillis(modified));
    }

    private static ActivityProjection.Row row(ActivityProjection.Page page, String id) {
        for (ActivityProjection.Row row : page.rows()) {
            if (id.equals(row.id())) {
                return row;
            }
        }
        throw new AssertionError("missing " + id);
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static void delete(Path root) throws Exception {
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
