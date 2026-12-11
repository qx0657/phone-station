package dev.phonestation.adbkeep;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

final class StorageScanTest {
    public static void main(String[] args) throws Exception {
        long large = StorageScan.largeBytes;
        long video = StorageScan.longVideoBytes;
        long age = StorageScan.apkAgeMs;
        long now = StorageScan.nowOverride;
        StorageClean.Host host = StorageClean.host;
        Path receipts = StorageClean.receiptDir;
        Path root = Files.createTempDirectory("station-scan");
        try {
            StorageScan.largeBytes = 8;
            StorageScan.longVideoBytes = 8;
            StorageScan.apkAgeMs = 1000;
            StorageScan.nowOverride = 10_000;
            Path home = root.resolve("storage");
            Files.createDirectories(home.resolve("Download"));
            Files.writeString(home.resolve("Download/a.jpg"), "photo");
            Files.writeString(home.resolve("Download/big.bin"), "0123456789");
            Files.writeString(home.resolve("Download/clip.mp4"), "0123456789");
            Files.writeString(home.resolve("Download/same.txt"), "same");
            Files.writeString(home.resolve("Download/same-2.txt"), "same");
            Path apk = home.resolve("Download/old.apk");
            Files.writeString(apk, "apk");
            Files.setLastModifiedTime(apk, java.nio.file.attribute.FileTime.fromMillis(0));
            Files.createDirectories(home.resolve("Android/data/other.app"));
            Files.writeString(home.resolve("Android/data/other.app/secret-note.txt"), "hidden");
            Files.createDirectories(home.resolve("Android/obb/other.app"));
            Files.writeString(home.resolve("Android/obb/other.app/pack.bin"), "obb");
            Files.createDirectories(home.resolve(".phonestation-trash/item"));
            Files.writeString(home.resolve(".phonestation-trash/item/gone.txt"), "trash");
            Path cache = root.resolve("cache");
            Files.createDirectories(cache);
            Files.writeString(cache.resolve("temp.bin"), "cache");
            Path keep = root.resolve("keep.txt");
            Files.writeString(keep, "keep");
            Files.createSymbolicLink(cache.resolve("out"), keep);

            FileOps ops = new FileOps(home);
            ops.setOwnCache(cache);
            String scan = ops.storageScan().emit();
            expect(!scan.contains("secret-note"), "private name");
            expect(!scan.contains("pack.bin"), "obb name");
            expect(!scan.contains("gone.txt"), "trash name");
            expect(scan.contains("\"kind\":\"photos\""), "photos");
            expect(scan.contains("\"kind\":\"apps\""), "apps");
            expect(scan.contains("内容不可浏览"), "unreachable");
            expect(scan.contains("不提供一键全清"), "no wipe");
            Json parsed = Json.parse(scan);
            expect(category(parsed, "photos") == 5, "photo bytes");
            expect(category(parsed, "apps") == "hidden".length() + "obb".length(), "private bytes");
            expect(category(parsed, "cache") == "cache".length(), "cache bytes");
            expect(suggestion(parsed, "duplicate").get("count").longValue() >= 1, "duplicate");
            expect(scan.contains("same.txt"), "duplicate path");
            expect(suggestion(parsed, "large").get("count").longValue() >= 1, "large");
            expect(suggestion(parsed, "apk").get("count").longValue() == 1, "apk");
            expect(suggestion(parsed, "longVideo").get("count").longValue() == 1, "video");

            StorageClean.receiptDir = root.resolve("receipts");
            mustThrow(() -> ops.storageClean("execute", "standard", false, List.of(StorageClean.OWN), null), "再次确认");
            expect(Files.exists(cache.resolve("temp.bin")), "preview does not delete");
            Json preview = ops.storageClean("preview", "standard", false, List.of(), null);
            expect(preview.get("packages").array().size() == 1, "own only");
            expect(preview.get("undoable").boolValue() == false, "cache undo");
            mustThrow(() -> ops.storageClean("preview", "enhanced", false, List.of(), null), "需要增强模式");
            List<String> cleared = new ArrayList<>();
            StorageClean.host = new StorageClean.Host() {
                public boolean shizukuReady() { return true; }
                public List<StorageClean.Extra> extras() {
                    return List.of(new StorageClean.Extra("com.example.app", 4));
                }
                public void clear(String packageName) { cleared.add(packageName); }
            };
            Json enhanced = ops.storageClean("preview", "enhanced", false, List.of(), null);
            expect(enhanced.get("packages").array().size() == 2, "enhanced lists other");
            mustThrow(() -> ops.storageClean("execute", "standard", true, List.of("com.example.app"), null), "不在这次预览里");
            Json done = ops.storageClean("execute", "standard", true, List.of(StorageClean.OWN), null);
            expect(!Files.exists(cache.resolve("temp.bin")), "cache cleared");
            expect(Files.exists(keep), "symlink target remains");
            expect(!Files.exists(cache.resolve("out")), "symlink removed");
            expect(Files.isDirectory(cache), "cache dir remains");
            expect(done.get("undoable").boolValue() == false, "receipt undo");
            String id = done.get("id").string();
            expect(id.matches("[0-9a-f]{32}"), "receipt id");
            expect(ops.storageClean("status", "standard", false, List.of(), id).get("id").string().equals(id), "status");
            ops.storageClean("execute", "enhanced", true, List.of("com.example.app"), null);
            expect(cleared.size() == 1 && cleared.get(0).equals("com.example.app"), "shizuku package");
            System.out.println("StorageScanTest ok");
        } finally {
            StorageScan.largeBytes = large;
            StorageScan.longVideoBytes = video;
            StorageScan.apkAgeMs = age;
            StorageScan.nowOverride = now;
            StorageClean.host = host;
            StorageClean.receiptDir = receipts;
            delete(root);
        }
    }

    private static long category(Json scan, String kind) {
        for (Json row : scan.get("categories").array()) {
            if (kind.equals(row.get("kind").string())) {
                return row.get("bytes").longValue();
            }
        }
        throw new AssertionError(kind);
    }

    private static Json suggestion(Json scan, String kind) {
        for (Json row : scan.get("suggestions").array()) {
            if (kind.equals(row.get("kind").string())) {
                return row;
            }
        }
        throw new AssertionError(kind);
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

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static void delete(Path root) throws Exception {
        if (root == null || !Files.exists(root)) {
            return;
        }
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

    private interface Thunk { void run(); }
}
