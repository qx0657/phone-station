package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;

final class CameraCatalogTest {
    public static void main(String[] args) throws Exception {
        Path previous = CameraCatalog.receiptDir;
        Path root = Files.createTempDirectory("station-camera");
        try {
            Json sources = CameraCatalog.sources();
            expect(sources.get("sources").array().size() == 2, "two cameras");
            expect("CameraManager".equals(sources.get("api").string()), "standard api");
            expect(sources.get("liveFlags").longValue() == ScreenRoute.DISPLAY_FLAGS, "screen bridge flags");
            expect((sources.get("liveFlags").longValue() & ~16L) == 0, "no secure bypass");
            expect(!sources.get("secureBypass").boolValue(), "flag secure stays");
            expect(!sources.get("enhancedAvailable").boolValue(), "scrcpy not verified");
            expect(sources.emit().contains("未验证"), "enhanced note");
            expect(!sources.get("virtualCamera").boolValue(), "no virtual camera");
            expect(CameraCatalog.SNAPSHOT_DIR.equals(sources.get("snapshotDir").string()), "destination");
            String live = CameraCatalog.liveUri("https://relay.example", "0123456789abcdef0123456789abcdef");
            expect(live.contains("/v1/screen/phone/"), "reuses screen bridge");
            mustThrow(() -> CameraCatalog.snapshot("back", false, "person", "我"), "需要在手机上确认");
            mustThrow(() -> CameraCatalog.snapshot("scrcpy", true, "mac", "Mac"), "还没有在本机验证");
            CameraCatalog.receiptDir = root;
            Json shot = CameraCatalog.snapshot("front", true, "person", "我");
            expect(shot.get("id").string().matches("[0-9a-f]{32}"), "receipt");
            expect(!shot.get("saved").boolValue(), "not taken on this computer");
            expect(shot.get("path").string().startsWith("Pictures/手机工位/"), "picture directory");
            expect(!Files.exists(root.resolve("nope.jpg")), "no image invented");
            Json second = CameraCatalog.snapshot("back", true, "mac", "Mac");
            expect(!second.get("saved").boolValue(), "camera request is only accepted");
            expect(!second.get("id").string().equals(shot.get("id").string()), "each acceptance has its own receipt");
            try (var files = Files.list(root)) {
                if (files.anyMatch(path -> path.getFileName().toString().endsWith(".jpg"))) {
                    throw new AssertionError("accepted camera wrote an image");
                }
            }
            expect(Files.isRegularFile(root.resolve(shot.get("id").string() + ".json")), "receipt only");
            expect(Files.isRegularFile(root.resolve(second.get("id").string() + ".json")), "second receipt only");
            System.out.println("CameraCatalogTest ok");
        } finally {
            CameraCatalog.receiptDir = previous;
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
