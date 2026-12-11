package dev.phonestation.adbkeep;

import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.util.Base64;

final class MediaLibraryTest {
    public static void main(String[] args) throws Exception {
        MediaLibrary.Thumbnailer previous = MediaLibrary.thumbnailer;
        Path root = Files.createTempDirectory("station-media");
        try {
            Path home = root.resolve("storage");
            Files.createDirectories(home.resolve("DCIM/Camera"));
            Files.createDirectories(home.resolve("Pictures/Screenshots"));
            Files.writeString(home.resolve("DCIM/Camera/a.jpg"), "photo-a");
            Files.writeString(home.resolve("DCIM/Camera/clip.mp4"), "video");
            Files.writeString(home.resolve("Pictures/Screenshots/shot.png"), "shot");
            Files.setLastModifiedTime(home.resolve("DCIM/Camera/a.jpg"), FileTime.fromMillis(2_000));
            Files.setLastModifiedTime(home.resolve("DCIM/Camera/clip.mp4"), FileTime.fromMillis(3_000));
            Files.setLastModifiedTime(home.resolve("Pictures/Screenshots/shot.png"), FileTime.fromMillis(1_000));
            Files.createDirectories(home.resolve("Android/data/other.app"));
            Files.writeString(home.resolve("Android/data/other.app/secret.jpg"), "hidden");
            Files.createDirectories(home.resolve(".phonestation-trash/item"));
            Files.writeString(home.resolve(".phonestation-trash/item/gone.jpg"), "trash");
            Files.writeString(home.resolve("notes.txt"), "not media");
            Path outside = root.resolve("keep.jpg");
            Files.writeString(outside, "keep");
            Files.createSymbolicLink(home.resolve("linked.jpg"), outside);

            FileOps ops = new FileOps(home);
            String albums = ops.mediaAlbums().emit();
            expect(albums.contains("全部"), "all album");
            expect(albums.contains("相机"), "camera name");
            expect(albums.contains("截图"), "screenshot name");
            expect(!albums.contains("secret.jpg"), "private name");
            expect(!albums.contains("gone.jpg"), "trash name");
            expect(!albums.contains("linked.jpg"), "symlink");
            expect(!albums.contains("notes.txt"), "text");

            Json items = ops.mediaItems("all");
            expect(items.get("count").longValue() == 3, "three items");
            expect(items.get("items").array().get(0).get("name").string().equals("clip.mp4"), "newest first");
            expect(ops.mediaItems("DCIM/Camera").get("count").longValue() == 2, "camera album");
            mustThrow(() -> ops.mediaItems("Android/data"), "不能浏览");
            mustThrow(() -> ops.mediaItems("../"), "不能浏览");

            Json thumb = ops.mediaThumbnail(home.resolve("DCIM/Camera/a.jpg").toString());
            byte[] png = Base64.getDecoder().decode(thumb.get("png").string());
            expect(png[0] == (byte) 137 && png[1] == 80 && png[2] == 78 && png[3] == 71, "png magic");
            expect(!thumb.get("decoded").boolValue(), "fallback is not a decode");
            expect("image/png".equals(thumb.get("mime").string()), "mime");
            mustThrow(() -> ops.mediaThumbnail(home.resolve("Android/data/other.app/secret.jpg").toString()), "不能浏览");
            mustThrow(() -> ops.mediaThumbnail(home.resolve("linked.jpg").toString()), "不能浏览");
            mustThrow(() -> ops.mediaThumbnail(home.resolve("notes.txt").toString()), "不是照片或视频");

            byte[] real = MediaLibrary.png(1, 1, new byte[] {1, 2, 3});
            MediaLibrary.thumbnailer = file -> real;
            Json decoded = ops.mediaThumbnail(home.resolve("DCIM/Camera/a.jpg").toString());
            expect(decoded.get("decoded").boolValue(), "host png counts as decoded");
            MediaLibrary.thumbnailer = file -> { throw new java.io.IOException("no"); };
            expect(!ops.mediaThumbnail(home.resolve("DCIM/Camera/a.jpg").toString()).get("decoded").boolValue(), "io falls back");

            Json deleted = ops.mediaDelete(home.resolve("DCIM/Camera/a.jpg").toString());
            expect(deleted.get("undoable").boolValue() && !deleted.get("permanent").boolValue(), "trash not permanent");
            String id = deleted.get("id").string();
            expect(id.matches("[0-9a-f]{32}"), "receipt");
            expect(!Files.exists(home.resolve("DCIM/Camera/a.jpg")), "original moved");
            expect(ops.trashList().emit().contains(id), "listed in trash");
            expect(ops.mediaItems("all").get("count").longValue() == 2, "deleted item leaves the album");
            mustThrow(() -> ops.mediaDelete(home.resolve("notes.txt").toString()), "不是照片或视频");
            System.out.println("MediaLibraryTest ok");
        } finally {
            MediaLibrary.thumbnailer = previous;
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

    private interface Thunk { void run() throws Exception; }
}
