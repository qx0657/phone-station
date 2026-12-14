package dev.phonestation;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.List;

/** Task 04：批次目录的独占写入、原子替换和损坏保留。 */
final class CleanStoreTest {
    private static final String PREVIEW = "11111111111111111111111111111111";
    private static final String BATCH = "22222222222222222222222222222222";

    public static void main(String[] args) throws Exception {
        roundTrip();
        secondWriterBusy();
        corruptBytesStay();
        capacityLeavesNoFile();
        moveFailureLeavesNoFile();
        revisionMismatchKeepsOriginal();
        unfinishedSkipsCorrupt();
        System.out.println("CleanStoreTest ok");
    }

    private static void roundTrip() throws Exception {
        Path dir = Files.createTempDirectory("clean-store");
        try (CleanStore store = new CleanStore(dir)) {
            CleanContract.Entry entry = entry(CleanContract.StepState.RUNNING, null, CleanContract.BatchState.RUNNING, 1);
            store.create(entry);
            CleanContract.Entry loaded = store.read(BATCH).orElseThrow();
            expect(2, loaded.receipt().schema());
            expect(CleanContract.Mode.ENHANCED, loaded.receipt().mode());
            expect(CleanContract.BatchState.RUNNING, loaded.receipt().state());
            expect(1, loaded.receipt().revision());
            expect(PREVIEW, loaded.request().previewId());
            expect(true, loaded.request().confirm());
            expect(List.of("example.first"), loaded.request().packages());
            expect(4L, loaded.receipt().items().get(0).estimatedBytes());
            String text = Files.readString(dir.resolve(BATCH + ".json"));
            expect(true, text.contains("\"schema\":2"));
            expect(true, text.contains("\"code\":\"execution_failed\"") == false);
            CleanContract.Entry failed = entry(CleanContract.StepState.FAILED, CleanContract.Code.EXECUTION_FAILED,
                    CleanContract.BatchState.PARTIAL, 2);
            store.replace(1, failed);
            CleanContract.Entry again = store.read(BATCH).orElseThrow();
            expect(CleanContract.Code.EXECUTION_FAILED, again.receipt().items().get(0).code());
            expect("execution_failed", CleanStore.wire(again.receipt().items().get(0).code()));
            expect("target_changed", CleanStore.wire(CleanContract.Code.TARGET_CHANGED));
        } finally {
            delete(dir);
        }
    }

    private static void secondWriterBusy() throws Exception {
        Path dir = Files.createTempDirectory("clean-store-busy");
        try (CleanStore first = new CleanStore(dir)) {
            boolean busy = false;
            try (CleanStore ignored = new CleanStore(dir)) {
                ignored.read(BATCH);
            } catch (CleanStore.Busy error) {
                busy = true;
            }
            expect(true, busy);
            expect(false, first.read(BATCH).isPresent());
        }
        try (CleanStore reopened = new CleanStore(dir)) {
            expect(false, reopened.read(BATCH).isPresent());
        } finally {
            delete(dir);
        }
    }

    private static void corruptBytesStay() throws Exception {
        Path dir = Files.createTempDirectory("clean-store-corrupt");
        Path file = dir.resolve(BATCH + ".json");
        Files.createDirectories(dir);
        Files.writeString(file, "{");
        byte[] before = Files.readAllBytes(file);
        try (CleanStore store = new CleanStore(dir)) {
            boolean corrupt = false;
            try {
                store.read(BATCH);
            } catch (CleanStore.Corrupt error) {
                corrupt = true;
            }
            expect(true, corrupt);
            expect(true, Arrays.equals(before, Files.readAllBytes(file)));
            CleanContract.Entry replacement = entry(CleanContract.StepState.PENDING, null, CleanContract.BatchState.RUNNING, 1);
            boolean still = false;
            try {
                store.replace(1, replacement);
            } catch (CleanStore.Corrupt error) {
                still = true;
            }
            expect(true, still);
            expect(true, Arrays.equals(before, Files.readAllBytes(file)));
        } finally {
            delete(dir);
        }
    }

    private static void capacityLeavesNoFile() throws Exception {
        Path dir = Files.createTempDirectory("clean-store-cap");
        try (CleanStore store = new CleanStore(dir, 32, 32)) {
            boolean rejected = false;
            try {
                store.create(entry(CleanContract.StepState.PENDING, null, CleanContract.BatchState.RUNNING, 1));
            } catch (java.io.IOException error) {
                rejected = error.getMessage().equals("capacity");
            }
            expect(true, rejected);
            expect(false, Files.exists(dir.resolve(BATCH + ".json")));
        } finally {
            delete(dir);
        }
    }

    private static void moveFailureLeavesNoFile() throws Exception {
        Path dir = Files.createTempDirectory("clean-store-move");
        try (CleanStore store = new CleanStore(dir)) {
            store.failBeforeMove(true);
            boolean rejected = false;
            try {
                store.create(entry(CleanContract.StepState.PENDING, null, CleanContract.BatchState.RUNNING, 1));
            } catch (java.io.IOException error) {
                rejected = error.getMessage().equals("move");
            }
            expect(true, rejected);
            expect(false, Files.exists(dir.resolve(BATCH + ".json")));
            store.failBeforeMove(false);
            store.failDirectorySync(true);
            boolean sync = false;
            try {
                store.create(entry(CleanContract.StepState.PENDING, null, CleanContract.BatchState.RUNNING, 1));
            } catch (java.io.IOException error) {
                sync = error.getMessage().equals("directory-sync");
            }
            expect(true, sync);
        } finally {
            delete(dir);
        }
    }

    private static void revisionMismatchKeepsOriginal() throws Exception {
        Path dir = Files.createTempDirectory("clean-store-rev");
        try (CleanStore store = new CleanStore(dir)) {
            store.create(entry(CleanContract.StepState.PENDING, null, CleanContract.BatchState.RUNNING, 1));
            byte[] before = Files.readAllBytes(dir.resolve(BATCH + ".json"));
            boolean rejected = false;
            try {
                store.replace(0, entry(CleanContract.StepState.COMPLETE, null, CleanContract.BatchState.COMPLETE, 2));
            } catch (java.io.IOException error) {
                rejected = error.getMessage().equals("revision");
            }
            expect(true, rejected);
            expect(true, Arrays.equals(before, Files.readAllBytes(dir.resolve(BATCH + ".json"))));
            boolean badId = false;
            try {
                store.read("not-an-id");
            } catch (java.io.IOException error) {
                badId = "id".equals(error.getMessage());
            }
            expect(true, badId);
        } finally {
            delete(dir);
        }
    }

    private static void unfinishedSkipsCorrupt() throws Exception {
        Path dir = Files.createTempDirectory("clean-store-open");
        String other = "33333333333333333333333333333333";
        try (CleanStore store = new CleanStore(dir)) {
            store.create(entry(CleanContract.StepState.PENDING, null, CleanContract.BatchState.RUNNING, 1));
            Files.writeString(dir.resolve(other + ".json"), "{", StandardCharsets.UTF_8);
            byte[] corrupt = Files.readAllBytes(dir.resolve(other + ".json"));
            expect(List.of(BATCH), store.unfinished());
            expect(true, Arrays.equals(corrupt, Files.readAllBytes(dir.resolve(other + ".json"))));
            store.replace(1, entry(CleanContract.StepState.COMPLETE, null, CleanContract.BatchState.COMPLETE, 2));
            expect(List.of(), store.unfinished());
        } finally {
            delete(dir);
        }
    }

    private static CleanContract.Entry entry(CleanContract.StepState step, CleanContract.Code code,
                                            CleanContract.BatchState state, long revision) {
        CleanContract.Execute request = new CleanContract.Execute(PREVIEW, BATCH, CleanContract.Mode.ENHANCED, true,
                List.of("example.first"));
        CleanContract.Step item = new CleanContract.Step("example.first", 4, step, code);
        CleanContract.Receipt receipt = new CleanContract.Receipt(2, BATCH, CleanContract.Mode.ENHANCED, revision,
                state, List.of(item), 10);
        return new CleanContract.Entry(request, receipt);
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

    private static void delete(Path dir) throws Exception {
        if (!Files.exists(dir)) {
            return;
        }
        Files.walk(dir).sorted((left, right) -> right.compareTo(left)).forEach(path -> {
            try {
                Files.deleteIfExists(path);
            } catch (Exception error) {
                throw new IllegalStateException(error);
            }
        });
    }
}
