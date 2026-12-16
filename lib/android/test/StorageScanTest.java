package dev.phonestation;

import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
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
            Path same = home.resolve("Download/same.txt");
            Path sameNewer = home.resolve("Download/same-2.txt");
            Files.writeString(same, "same");
            Files.writeString(sameNewer, "same");
            Files.setLastModifiedTime(same, java.nio.file.attribute.FileTime.fromMillis(1_000));
            Files.setLastModifiedTime(sameNewer, java.nio.file.attribute.FileTime.fromMillis(5_000));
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
            expect(scan.contains("同一类勾选的文件可以一次移入"), "one pass per category");
            expect(scan.contains("默认保留较新的一份"), "newer copy stays");
            Json parsed = Json.parse(scan);
            expect(category(parsed, "photos") == 5, "photo bytes");
            expect(category(parsed, "apps") == "hidden".length() + "obb".length(), "private bytes");
            expect(category(parsed, "cache") == "cache".length(), "cache bytes");
            expect(suggestion(parsed, "duplicate").get("count").longValue() >= 1, "duplicate");
            expect(scan.contains("same.txt"), "duplicate path");
            long olderModified = -1;
            long newerModified = -1;
            for (Json item : suggestion(parsed, "duplicate").get("items").array()) {
                for (Json copy : item.get("paths").array()) {
                    if (copy.get("path").string().endsWith("/same.txt")) {
                        olderModified = copy.get("modified").longValue();
                    }
                    if (copy.get("path").string().endsWith("/same-2.txt")) {
                        newerModified = copy.get("modified").longValue();
                    }
                }
            }
            expect(olderModified == 1_000 && newerModified == 5_000, "duplicate keeps modified times");
            listCap(root);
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
            expect(StorageClean.writesEnabled, "writes default on");
            StorageClean.writesEnabled = false;
            mustThrow(() -> ops.storageClean("execute", "standard", true, List.of(StorageClean.OWN), null), "这次没有执行");
            expect(Files.exists(cache.resolve("temp.bin")), "explicit off leaves the cache");
            StorageClean.writesEnabled = true;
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
            batchCoverage(ops, cache, root);
            System.out.println("StorageScanTest ok");
        } finally {
            StorageScan.largeBytes = large;
            StorageScan.longVideoBytes = video;
            StorageScan.apkAgeMs = age;
            StorageScan.nowOverride = now;
            StorageClean.closeWriter();
            StorageClean.writesEnabled = false;
            StorageClean.elapsedOverride = -1;
            StorageClean.host = host;
            StorageClean.receiptDir = receipts;
            delete(root);
        }
    }

    private static void listCap(Path root) throws Exception {
        Path home = root.resolve("capped");
        Files.createDirectories(home.resolve("Download"));
        for (int i = 0; i < 210; i++) {
            Files.write(home.resolve("Download/big-" + i + ".bin"), new byte[] {1, 2, 3, 4, 5, 6, 7, 8});
            Path apk = home.resolve("Download/old-" + i + ".apk");
            Files.write(apk, new byte[] {1, 2, 3});
            Files.setLastModifiedTime(apk, java.nio.file.attribute.FileTime.fromMillis(0));
        }
        Files.createDirectories(home.resolve("Android/data/other.app"));
        Files.write(home.resolve("Android/data/other.app/secret-big.bin"), new byte[] {1, 2, 3, 4, 5, 6, 7, 8, 9});
        Files.createDirectories(home.resolve("Android/obb/other.app"));
        Files.write(home.resolve("Android/obb/other.app/secret-pack.bin"), new byte[] {1, 2, 3, 4, 5, 6, 7, 8, 9});
        String scan = new FileOps(home).storageScan().emit();
        expect(!scan.contains("secret-big") && !scan.contains("secret-pack"), "cap stays out of private trees");
        Json parsed = Json.parse(scan);
        Json large = suggestion(parsed, "large");
        expect(large.get("count").longValue() == 210, "large count");
        expect(large.get("items").array().size() == StorageScan.LISTED_FILES, "large listed");
        expect(large.get("truncated").boolValue(), "large truncated");
        Json apkSuggestion = suggestion(parsed, "apk");
        expect(apkSuggestion.get("count").longValue() == 210, "apk count");
        expect(apkSuggestion.get("items").array().size() == StorageScan.LISTED_FILES, "apk listed");
        expect(apkSuggestion.get("truncated").boolValue(), "apk truncated");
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

    private static void batchCoverage(FileOps ops, Path cache, Path root) throws Exception {
        List<String> cleared = new ArrayList<>();
        StorageClean.host = countingHost(cleared, List.of(new StorageClean.Extra("com.example.app", 4)), "");
        Files.writeString(cache.resolve("again.bin"), "again");
        StorageClean.elapsedOverride = 50_000;
        StorageClean.writesEnabled = true;

        Json preview = payload(McpProtocol.invokeTool("storage_batch", batchPreview("standard").getBytes(StandardCharsets.UTF_8), ops, null));
        String previewId = preview.get("previewId").string();
        String batchId = preview.get("batchId").string();
        Json done = payload(McpProtocol.invokeTool("storage_batch",
                batchExecute("standard", previewId, batchId, List.of(StorageClean.OWN)).getBytes(StandardCharsets.UTF_8), ops, null));
        expect("complete".equals(done.get("state").string()), "mcp standard complete");
        expect(!Files.exists(cache.resolve("again.bin")), "mcp standard cleared");
        Files.writeString(cache.resolve("again.bin"), "kept");
        Json retry = payload(McpProtocol.invokeTool("storage_batch",
                batchExecute("standard", previewId, batchId, List.of(StorageClean.OWN)).getBytes(StandardCharsets.UTF_8), ops, null));
        expect(batchId.equals(retry.get("batchId").string()), "same batch");
        expect(Files.exists(cache.resolve("again.bin")), "retry does not clear again");
        byte[] statusOne = McpProtocol.invokeTool("storage_batch", batchStatus(batchId).getBytes(StandardCharsets.UTF_8), ops, null);
        byte[] statusTwo = McpProtocol.invokeTool("storage_batch", batchStatus(batchId).getBytes(StandardCharsets.UTF_8), ops, null);
        expect(Arrays.equals(statusOne, statusTwo), "consecutive status");
        expect(cleared.isEmpty(), "standard status does not clear other apps");

        Json offered = payload(LinkTools.exec("storage.batch", batchPreview("enhanced").getBytes(StandardCharsets.UTF_8), ops, null, "test"));
        String enhancedPreview = offered.get("previewId").string();
        String enhancedBatch = offered.get("batchId").string();
        Json enhanced = payload(LinkTools.exec("storage.batch",
                batchExecute("enhanced", enhancedPreview, enhancedBatch, List.of("com.example.app")).getBytes(StandardCharsets.UTF_8), ops, null, "test"));
        expect("complete".equals(enhanced.get("state").string()), "link enhanced");
        expect(cleared.size() == 1 && "com.example.app".equals(cleared.get(0)), "enhanced once");
        payload(LinkTools.exec("storage.batch",
                batchExecute("enhanced", enhancedPreview, enhancedBatch, List.of("com.example.app")).getBytes(StandardCharsets.UTF_8), ops, null, "test"));
        expect(cleared.size() == 1, "same id does not clear again");
        byte[] linkStatusOne = LinkTools.exec("storage.batch", batchStatus(enhancedBatch).getBytes(StandardCharsets.UTF_8), ops, null, "test");
        byte[] linkStatusTwo = LinkTools.exec("storage.batch", batchStatus(enhancedBatch).getBytes(StandardCharsets.UTF_8), ops, null, "test");
        expect(Arrays.equals(linkStatusOne, linkStatusTwo), "link consecutive status");
        expect(cleared.size() == 1, "status does not clear");

        StationHost denied = (StationHost) Proxy.newProxyInstance(StationHost.class.getClassLoader(), new Class<?>[] {StationHost.class},
                (proxy, method, args) -> {
                    if ("authorize".equals(method.getName())) {
                        throw new FileFailure("没有这项权限");
                    }
                    if ("noteAuthenticated".equals(method.getName())) {
                        return null;
                    }
                    throw new AssertionError(method.getName());
                });
        Json mcpDenied = errorPayload(McpProtocol.invokeTool("storage_batch", batchPreview("enhanced").getBytes(StandardCharsets.UTF_8), ops, denied));
        expect(mcpDenied.get("error").string().contains("没有这项权限"), "mcp no capability");
        Json linkDenied = errorPayload(LinkTools.exec("storage.batch", batchPreview("enhanced").getBytes(StandardCharsets.UTF_8), ops, denied, "test"));
        expect(linkDenied.get("error").string().contains("没有这项权限"), "link no capability");
        expect(cleared.size() == 1, "denied does not clear");

        StorageClean.elapsedOverride = 80_000;
        Json expiring = payload(McpProtocol.invokeTool("storage_batch", batchPreview("enhanced").getBytes(StandardCharsets.UTF_8), ops, null));
        StorageClean.elapsedOverride = 80_000 + 300_000;
        Json expired = errorPayload(McpProtocol.invokeTool("storage_batch", batchExecute("enhanced",
                expiring.get("previewId").string(), expiring.get("batchId").string(), List.of("com.example.app")).getBytes(StandardCharsets.UTF_8), ops, null));
        expect("expired".equals(expired.get("code").string()), "mcp preview expired");
        StorageClean.elapsedOverride = 400_000;
        Json linkOffer = payload(LinkTools.exec("storage.batch", batchPreview("enhanced").getBytes(StandardCharsets.UTF_8), ops, null, "test"));
        StorageClean.elapsedOverride = 400_000 + 300_000;
        Json linkExpired = errorPayload(LinkTools.exec("storage.batch", batchExecute("enhanced",
                linkOffer.get("previewId").string(), linkOffer.get("batchId").string(), List.of("com.example.app")).getBytes(StandardCharsets.UTF_8), ops, null, "test"));
        expect("expired".equals(linkExpired.get("code").string()), "link preview expired");
        expect(cleared.size() == 1, "expired execute does not clear");

        String[] partialId = new String[1];
        StorageClean.elapsedOverride = 900_000;
        StorageClean.host = countingHost(cleared, List.of(new StorageClean.Extra("com.example.app", 4), new StorageClean.Extra("com.example.second", 8)),
                "com.example.second");
        try {
            ops.storageClean("execute", "enhanced", true, List.of("com.example.app", "com.example.second"), null);
            throw new AssertionError("partial returned");
        } catch (FileFailure error) {
            expect(error.getMessage().contains("清理没有完成") && !error.getMessage().contains("undoable"), "partial is not success");
            partialId[0] = error.getMessage().substring(error.getMessage().lastIndexOf(' ') + 1);
        }
        expect(partialId[0].matches("[0-9a-f]{32}"), "partial id");
        Files.writeString(root.resolve("receipts").resolve(partialId[0] + ".json"),
                "{\"mode\":\"enhanced\",\"undoable\":false,\"bytes\":12,\"packages\":[],\"action\":\"execute\",\"id\":\"" + partialId[0] + "\"}");
        mustThrow(() -> ops.storageClean("status", "enhanced", false, List.of(), partialId[0]), "这张回执需要核对");

        StorageClean.host = countingHost(cleared, List.of(new StorageClean.Extra("com.example.other", 4)), "unknown");
        try {
            ops.storageClean("execute", "enhanced", true, List.of("com.example.other"), null);
            throw new AssertionError("unknown returned");
        } catch (FileFailure error) {
            expect(error.getMessage().contains("清理没有完成") && !error.getMessage().contains("undoable"), "unknown is not success");
        }

        String oldId = "0123456789abcdef0123456789abcdef";
        Files.writeString(root.resolve("receipts").resolve(oldId + ".json"),
                "{\"mode\":\"standard\",\"shizuku\":false,\"undoable\":false,\"bytes\":1,\"packages\":[],\"impact\":\"old\",\"action\":\"execute\",\"id\":\"" + oldId + "\"}");
        Json old = ops.storageClean("status", "standard", false, List.of(), oldId);
        expect(oldId.equals(old.get("id").string()) && "old".equals(old.get("impact").string()), "old receipt");

        String longName = "com." + "a".repeat(80_000);
        int clears = cleared.size();
        StorageClean.host = countingHost(cleared, List.of(new StorageClean.Extra(longName, 1)), "");
        mustThrow(() -> ops.storageClean("execute", "enhanced", true, List.of(longName), null), "结果放不进这条消息");
        expect(cleared.size() == clears, "oversize host calls stay zero");
        mustThrow(() -> ops.storageClean("execute", "standard", true, List.of(StorageClean.OWN, StorageClean.OWN), null), "包名重复");

        Files.writeString(cache.resolve("link.bin"), "link");
        Json linked = payload(LinkTools.exec("storage.clean",
                ("{\"action\":\"execute\",\"mode\":\"standard\",\"confirm\":true,\"packages\":[\"" + StorageClean.OWN + "\"]}").getBytes(StandardCharsets.UTF_8),
                ops, null, "test"));
        expect(!linked.get("undoable").boolValue(), "v1 link undoable");
        expect(!Files.exists(cache.resolve("link.bin")), "v1 link cleared");
        expect(linked.get("id").string().matches("[0-9a-f]{32}"), "v1 link id");
    }

    private static StorageClean.Host countingHost(List<String> cleared, List<StorageClean.Extra> extras, String refuse) {
        return new StorageClean.Host() {
            public boolean shizukuReady() { return true; }
            public List<StorageClean.Extra> extras() { return extras; }
            public void clear(String packageName) throws java.io.IOException {
                cleared.add(packageName);
                if ("unknown".equals(refuse) && packageName.equals("com.example.other")) {
                    throw new RuntimeException("failed");
                }
                if (refuse != null && !refuse.isEmpty() && refuse.equals(packageName)) {
                    throw new CleanBatch.DefiniteRefusal();
                }
            }
        };
    }

    private static String batchPreview(String mode) {
        return Json.obj().put("action", "preview").put("v", 2).put("mode", mode).emit();
    }

    private static String batchStatus(String batchId) {
        return Json.obj().put("action", "status").put("v", 2).put("batchId", batchId).emit();
    }

    private static String batchExecute(String mode, String previewId, String batchId, List<String> packages) {
        Json names = Json.arr();
        for (String name : packages) {
            names.add(Json.str(name));
        }
        return Json.obj()
                .put("action", "execute")
                .put("v", 2)
                .put("mode", mode)
                .put("confirm", true)
                .put("previewId", previewId)
                .put("batchId", batchId)
                .put("packages", names)
                .emit();
    }

    private static Json payload(byte[] raw) {
        Json envelope = Json.parse(new String(raw, StandardCharsets.UTF_8));
        if (envelope.get("isError") != null && envelope.get("isError").isBoolean() && envelope.get("isError").boolValue()) {
            throw new AssertionError(envelope.emit());
        }
        return Json.parse(envelope.get("content").array().get(0).get("text").string());
    }

    private static Json errorPayload(byte[] raw) {
        Json envelope = Json.parse(new String(raw, StandardCharsets.UTF_8));
        if (envelope.get("content") != null && envelope.get("content").isArray()) {
            return Json.parse(envelope.get("content").array().get(0).get("text").string());
        }
        if (envelope.get("error") != null) {
            return envelope;
        }
        throw new AssertionError(envelope.emit());
    }

    private interface Thunk { void run(); }
}
