package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;

final class ActivityLogTest {
    public static void main(String[] args) throws Exception {
        Path root = Files.createTempDirectory("station-activity");
        try {
            String mac = "0123456789abcdef0123456789abcdef";
            String photo = "abcdef0123456789abcdef0123456789";
            String clip = "fedcba9876543210fedcba9876543210";
            String event = "00000000000000000000000000000001";
            FileTime now = FileTime.fromMillis(System.currentTimeMillis());
            for (int i = 1; i <= 110; i++) {
                String op = String.format("%032x", i);
                String method = i % 2 == 1 ? "event.states" : "clipboard.exchange";
                Path background = root.resolve(mac + "." + op + ".rec");
                Files.writeString(background,
                        String.join("\t", "v1", mac, op, method, "ab", "complete", "1", "boot", "1", "2", "-"));
                Files.setLastModifiedTime(background, now);
            }
            Json empty = ActivityLog.list(root);
            expect(empty.get("count").longValue() == 0 && empty.get("items").array().isEmpty(), "background-only log");
            expect("还没有活动记录。".equals(empty.get("note").string()), "empty message");
            Path photoFile = root.resolve(mac + "." + photo + ".rec");
            Path clipFile = root.resolve(mac + "." + clip + ".rec");
            Files.writeString(photoFile,
                    String.join("\t", "v1", mac, photo, "media.delete", "ab", "complete", "1", "boot", "1", "2", "-"));
            Files.writeString(clipFile,
                    String.join("\t", "v1", mac, clip, "clipboard.set", "ab", "complete", "1", "boot", "1", "2", "c2VjcmV0"));
            ActivityLog.remember(root, mac, photo, "mac", "客厅的 Mac");
            ActivityLog.remember(root, mac, clip, "ai", "Claude");
            Files.setLastModifiedTime(clipFile, FileTime.fromMillis(now.toMillis() - 1000));
            Files.setLastModifiedTime(photoFile, FileTime.fromMillis(now.toMillis() - 2000));
            Json listed = ActivityLog.list(root);
            expect(listed.get("count").longValue() == 2, "two rows");
            expect(!listed.get("truncated").boolValue(), "newer background records do not use up the display limit");
            expect(clip.equals(listed.get("items").array().get(0).get("id").string()), "newest operation first");
            Path broken = root.resolve(mac + ".ffffffffffffffffffffffffffffffff.rec");
            byte[] photoBytes = Files.readAllBytes(photoFile);
            FileTime photoTime = Files.getLastModifiedTime(photoFile);
            Files.writeString(broken, "broken");
            Json still = ActivityLog.list(root);
            expect(still.get("count").longValue() == 2, "bad line is not a row");
            expect(still.get("damaged").longValue() == 1, "bad line counted separately");
            expect(java.util.Arrays.equals(photoBytes, Files.readAllBytes(photoFile)), "old bytes stay");
            expect(photoTime.equals(Files.getLastModifiedTime(photoFile)), "old mtime stays");
            String text = still.emit();
            expect(text.contains("客厅的 Mac"), "mac name");
            expect(text.contains("media.delete"), "action");
            expect(text.contains("正文不入库"), "clipboard redacted");
            expect(!text.contains("c2VjcmV0"), "clipboard body omitted");
            expect(!text.contains("secret"), "decoded secret omitted");
            long filesBefore = fileCount(root);
            Json one = ActivityLog.list(root, photo);
            expect(one.get("items").array().size() == 1, "lookup");
            expect("mac".equals(one.get("items").array().get(0).get("sourceKind").string()), "kind");
            Json old = ActivityLog.list(root, event);
            expect("event.states".equals(old.get("items").array().get(0).get("action").string()), "original receipt remains queryable");
            mustThrow(() -> ActivityLog.remember(root, mac, photo, "other", "x"), "来源只能是");
            mustThrow(() -> ActivityLog.list(root, "00112233445566778899aabbccddeeff"), "没有这张回执");
            expect(fileCount(root) == filesBefore, "lookup does not write a receipt");
            DeskContract.History ready = ActivityLog.history(root, null, 1);
            expect(ready.read() == DeskContract.Read.OK && ready.rows().size() == 2 && ready.damaged().orElse(0) >= 1, "history keeps good rows and the damaged count");
            expect(ready.rows().get(0).origin() == DeskContract.Origin.RECEIPT, "server rows stay receipts");
            DeskContract.History missing = ActivityLog.history(root, "00112233445566778899aabbccddeeff", 2);
            expect(missing.read() == DeskContract.Read.MISSING && missing.rows().isEmpty(), "missing id");
            DeskContract.History local = ActivityLog.history(root, "local:" + photo, 3);
            expect(local.read() == DeskContract.Read.MISSING && local.rows().isEmpty(), "local id is not a receipt lookup");
            Path many = Files.createTempDirectory("station-many");
            try {
                for (int i = 1; i <= 101; i++) {
                    String op = String.format("%032x", i);
                    Files.writeString(many.resolve(op + "." + op + ".rec"),
                            String.join("\t", "v1", op, op, "files.pull", "ab", "complete", "1", "boot", "1", "2", "-"));
                }
                DeskContract.History cut = ActivityLog.history(many, null, 6);
                expect(cut.read() == DeskContract.Read.OK && cut.truncated() && cut.rows().size() == 100, "truncated list");
            } finally {
                delete(many);
            }
            Path offline = Files.createTempDirectory("station-offline");
            expect(offline.toFile().setReadable(false, false) && offline.toFile().setExecutable(false, false), "offline dir");
            DeskContract.History unread = ActivityLog.history(offline, null, 4);
            offline.toFile().setExecutable(true, false);
            offline.toFile().setReadable(true, false);
            delete(offline);
            expect(unread.read() == DeskContract.Read.UNAVAILABLE, "unreadable directory");
            DeskContract.History notReady = ActivityLog.history(null, null, 5);
            expect(notReady.read() == DeskContract.Read.NOT_READY, "no root is not ready");
            expect(fileCount(root) == filesBefore, "history reads do not write");
            System.out.println("ActivityLogTest ok");
        } finally {
            delete(root);
        }
    }

    private static void mustThrow(Thunk call, String part) {
        try {
            call.run();
        } catch (FileFailure error) {
            if (error.getMessage().contains(part)) {
                return;
            }
            throw new AssertionError(error.getMessage());
        } catch (Exception error) {
            throw new AssertionError(error);
        }
        throw new AssertionError("expected " + part);
    }

    private static long fileCount(Path root) throws Exception {
        try (var files = Files.list(root)) {
            return files.count();
        }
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

    private interface Thunk { void run() throws Exception; }
}
