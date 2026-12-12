package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.util.ArrayList;
import java.util.List;

final class DirectoryListingTest {
    public static void main(String[] args) throws Exception {
        Path home = Files.createTempDirectory("station-dir");
        DirectorySpeed.Source previous = DirectorySpeed.source;
        try {
            FilePolicy policy = new FilePolicy(home);
            Files.writeString(home.resolve("a.txt"), "abcd");
            Files.createDirectory(home.resolve("Sub"));
            Files.createSymbolicLink(home.resolve("link"), Path.of("a.txt"));
            Files.createDirectories(home.resolve(".phonestation-trash"));
            Files.writeString(home.resolve(".phonestation-trash/hidden.txt"), "secret");
            Files.createDirectories(home.resolve("Android"));
            Files.writeString(home.resolve("Android/keep.txt"), "k");
            Files.createDirectory(home.resolve("real"));
            Files.writeString(home.resolve("real/secret.txt"), "nope");
            Files.createSymbolicLink(home.resolve("jump"), Path.of("real"));

            List<DirectoryListing.Item> rows = DirectoryListing.read(policy, home);
            DirectoryListing.Item file = find(rows, "a.txt");
            DirectoryListing.Item folder = find(rows, "Sub");
            DirectoryListing.Item link = find(rows, "link");
            expect("file", file.type);
            expect(4L, file.size);
            expect("directory", folder.type);
            expect(true, folder.size == null);
            expect("symlink", link.type);
            expect(true, link.size != null);
            expect(true, find(rows, "Android").size == null);
            expect(false, contains(rows, ".phonestation-trash"));
            expect(false, contains(rows, "hidden.txt"));
            expect(false, contains(rows, "secret.txt"));
            mustThrow(() -> DirectoryListing.read(policy, home.resolve("jump")), "这不是目录");
            mustThrow(() -> DirectoryListing.read(policy, home.resolve("Android")), "不开放");
            mustThrow(() -> DirectoryListing.read(policy, home.resolve(".phonestation-trash")), "回收站");
            mustThrow(() -> DirectoryListing.read(policy, home.resolve("missing")), "没有这个文件");

            List<DirectoryListing.Item> page = new ArrayList<DirectoryListing.Item>();
            page.add(new DirectoryListing.Item("手机.txt", "file", 3L, 9L));
            page.add(folder);
            page.add(DirectoryListing.unknown("blocked"));
            DirectoryListing.Page decoded = DirectoryListing.decode(DirectoryListing.encode(page, 0, 2));
            expect(3, decoded.total);
            expect(0, decoded.offset);
            expect(2, decoded.items.size());
            expect("手机.txt", decoded.items.get(0).name);
            expect(3L, decoded.items.get(0).size);
            expect(true, decoded.items.get(1).size == null);
            expect(false, decoded.items.get(1).toJson().has("size"));
            expect(true, decoded.items.get(1).toJson().has("mtime"));
            DirectoryListing.Page rest = DirectoryListing.decode(DirectoryListing.encode(page, 2, 2));
            expect(2, rest.offset);
            expect("other", rest.items.get(0).type);
            expect(false, rest.items.get(0).toJson().has("size"));
            expect(false, rest.items.get(0).toJson().has("mtime"));
            byte[] body = DirectoryListing.encode(page, 0, 10);
            mustThrow(() -> DirectoryListing.decode(new byte[] {1, 2, 3}), "损坏");
            byte[] magic = body.clone();
            magic[0] = 'X';
            mustThrow(() -> DirectoryListing.decode(magic), "损坏");
            byte[] extra = new byte[body.length + 1];
            System.arraycopy(body, 0, extra, 0, body.length);
            mustThrow(() -> DirectoryListing.decode(extra), "损坏");

            Files.setLastModifiedTime(home.resolve("Sub"), FileTime.fromMillis(10));
            DirectoryListing.reads = 0;
            DirectoryListing.nowOverride = 1_000;
            DirectoryListing.Snapshot snapshot = new DirectoryListing.Snapshot();
            DirectoryListing.decode(snapshot.page(policy, home.resolve("Sub").toString(), 0, DirectoryListing.PAGE));
            DirectoryListing.decode(snapshot.page(policy, home.resolve("Sub").toString(), 0, DirectoryListing.PAGE));
            expect(1, DirectoryListing.reads);
            Files.setLastModifiedTime(home.resolve("Sub"), FileTime.fromMillis(20));
            DirectoryListing.decode(snapshot.page(policy, home.resolve("Sub").toString(), 0, DirectoryListing.PAGE));
            expect(2, DirectoryListing.reads);
            DirectoryListing.nowOverride = 1_000 + DirectoryListing.SNAPSHOT_MS;
            DirectoryListing.decode(snapshot.page(policy, home.resolve("Sub").toString(), 0, DirectoryListing.PAGE));
            expect(3, DirectoryListing.reads);

            DirectorySpeed.source = null;
            FileOps ops = new FileOps(home);
            Json listed = ops.list("");
            Json listedFolder = entry(listed, "Sub");
            Json listedFile = entry(listed, "a.txt");
            expect("directory", listedFolder.get("type").string());
            expect(false, listedFolder.has("size"));
            expect(true, listedFolder.has("mtime"));
            expect(4L, listedFile.get("size").longValue());
            expect(ops.childStatCount() > 0, "app list still stats each row");

            int[] calls = new int[1];
            DirectorySpeed.source = directory -> {
                calls[0]++;
                List<DirectoryListing.Item> items = new ArrayList<DirectoryListing.Item>();
                items.add(new DirectoryListing.Item("Sub", "directory", 99L, 5L));
                items.add(new DirectoryListing.Item("a.txt", "file", 4L, 6L));
                items.add(new DirectoryListing.Item(".phonestation-trash", "directory", null, 7L));
                items.add(new DirectoryListing.Item("..", "file", 1L, 8L));
                return items;
            };
            FileOps fast = new FileOps(home);
            Json first = fast.list("");
            Json again = fast.list("");
            expect(1, calls[0]);
            expect(0, fast.childStatCount());
            expect(2, first.get("entries").array().size());
            expect(false, entry(first, "Sub").has("size"));
            expect(4L, entry(first, "a.txt").get("size").longValue());
            expect(false, containsEntry(first, ".phonestation-trash"));
            expect(false, containsEntry(first, ".."));
            expect(again.get("entries").array().size() == 2, "cached page");

            DirectorySpeed.source = directory -> {
                throw new IllegalStateException("down");
            };
            Files.setLastModifiedTime(home.resolve("Sub"), FileTime.fromMillis(30));
            FileOps fallen = new FileOps(home);
            Json fallback = fallen.list("Sub");
            expect(true, fallback.get("entries").array().size() == 0);
            expect(0, fallen.childStatCount());

            Files.writeString(home.resolve("Sub/note.txt"), "n");
            Files.setLastModifiedTime(home.resolve("Sub"), FileTime.fromMillis(40));
            Json fallbackFile = fallen.list("Sub");
            expect("file", entry(fallbackFile, "note.txt").get("type").string());
            expect(1L, entry(fallbackFile, "note.txt").get("size").longValue());
            expect(fallen.childStatCount() == 1, "failed fast list stats on the app path");

            int[] androidCalls = new int[1];
            DirectorySpeed.source = directory -> {
                androidCalls[0]++;
                return new ArrayList<DirectoryListing.Item>();
            };
            FileOps android = new FileOps(home);
            Json androidList = android.list("Android");
            expect(0, androidCalls[0]);
            expect("file", entry(androidList, "keep.txt").get("type").string());
            expect(android.childStatCount() == 1, "Android stays on the app path");

            DirectorySpeed.source = directory -> new ArrayList<DirectoryListing.Item>();
            FileOps empty = new FileOps(home);
            Json none = empty.list("");
            expect(0, none.get("entries").array().size());
            expect(false, none.get("hasMore").boolValue());
            expect(0, empty.childStatCount());
            System.out.println("DirectoryListingTest ok");
        } finally {
            DirectorySpeed.source = previous;
            DirectoryListing.nowOverride = -1;
            deleteTree(home);
        }
    }

    private static DirectoryListing.Item find(List<DirectoryListing.Item> rows, String name) {
        for (int i = 0; i < rows.size(); i++) {
            if (name.equals(rows.get(i).name)) {
                return rows.get(i);
            }
        }
        throw new AssertionError("missing " + name);
    }

    private static boolean contains(List<DirectoryListing.Item> rows, String name) {
        for (int i = 0; i < rows.size(); i++) {
            if (name.equals(rows.get(i).name)) {
                return true;
            }
        }
        return false;
    }

    private static Json entry(Json page, String name) {
        for (int i = 0; i < page.get("entries").array().size(); i++) {
            Json item = page.get("entries").array().get(i);
            if (name.equals(item.get("name").string())) {
                return item;
            }
        }
        throw new AssertionError("missing " + name);
    }

    private static boolean containsEntry(Json page, String name) {
        for (int i = 0; i < page.get("entries").array().size(); i++) {
            if (name.equals(page.get("entries").array().get(i).get("name").string())) {
                return true;
            }
        }
        return false;
    }

    private static void deleteTree(Path root) throws java.io.IOException {
        if (!Files.exists(root)) {
            return;
        }
        Files.walkFileTree(root, new java.nio.file.SimpleFileVisitor<Path>() {
            @Override public java.nio.file.FileVisitResult visitFile(Path file, java.nio.file.attribute.BasicFileAttributes attrs)
                    throws java.io.IOException {
                Files.delete(file);
                return java.nio.file.FileVisitResult.CONTINUE;
            }

            @Override public java.nio.file.FileVisitResult postVisitDirectory(Path dir, java.io.IOException error)
                    throws java.io.IOException {
                Files.delete(dir);
                return java.nio.file.FileVisitResult.CONTINUE;
            }
        });
    }

    private static void expect(String want, String got) {
        if (!want.equals(got)) {
            throw new AssertionError("want " + want + " got " + got);
        }
    }

    private static void expect(long want, long got) {
        if (want != got) {
            throw new AssertionError("want " + want + " got " + got);
        }
    }

    private static void expect(boolean want, boolean got) {
        if (want != got) {
            throw new AssertionError("want " + want + " got " + got);
        }
    }

    private static void expect(int want, int got) {
        if (want != got) {
            throw new AssertionError("want " + want + " got " + got);
        }
    }

    private static void mustThrow(Runnable action, String part) {
        try {
            action.run();
        } catch (RuntimeException error) {
            if (error.getMessage() != null && error.getMessage().contains(part)) {
                return;
            }
            throw new AssertionError("want " + part + " got " + error.getMessage(), error);
        }
        throw new AssertionError("missing " + part);
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
