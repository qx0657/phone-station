package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.util.Base64;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

final class MediaLibraryTest {
    public static void main(String[] args) throws Exception {
        MediaLibrary.Thumbnailer previous = MediaLibrary.thumbnailer;
        MediaLibrary.Thumbnailer previousJpeg = MediaLibrary.jpegThumbnailer;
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
            expect(items.get("items").array().get(0).get("duration") == null, "walk omits duration");
            expect(ops.mediaItems("DCIM/Camera").get("count").longValue() == 2, "camera album");
            Json firstPage = ops.mediaItems("all", 0, 2, true);
            expect(firstPage.get("items").array().size() == 2 && firstPage.get("hasMore").boolValue(), "first page hasMore");
            expect(firstPage.get("albums").array().size() == 3, "includeAlbums returns all+camera+screenshots");
            Json secondPage = ops.mediaItems("all", 2, 2, false);
            expect(secondPage.get("items").array().size() == 1 && !secondPage.get("hasMore").boolValue(), "last page");
            expect(secondPage.get("albums") == null, "includeAlbums false omits albums");
            mustThrow(() -> ops.mediaItems("all", -1, 2, false), "分页范围无效");
            mustThrow(() -> ops.mediaItems("all", 0, 0, false), "分页范围无效");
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

            MediaLibrary.jpegThumbnailer = file -> new byte[] {(byte) 0xff, (byte) 0xd8, (byte) 0xff};
            Json jpeg = MediaLibrary.preview(home, home.resolve("DCIM/Camera/a.jpg").toString());
            expect(jpeg.get("decoded").boolValue() && "image/jpeg".equals(jpeg.get("mime").string()), "jpeg preview");
            expect(Base64.getDecoder().decode(jpeg.get("base64").string()).length == 3, "jpeg bytes");
            MediaLibrary.jpegThumbnailer = file -> null;
            Json missingJpeg = MediaLibrary.preview(home, home.resolve("DCIM/Camera/a.jpg").toString());
            expect(!missingJpeg.get("decoded").boolValue() && missingJpeg.get("base64") == null, "null jpeg stays decoded false");

            Json deleted = ops.mediaDelete(home.resolve("DCIM/Camera/a.jpg").toString());
            expect(deleted.get("undoable").boolValue() && !deleted.get("permanent").boolValue(), "trash not permanent");
            String id = deleted.get("id").string();
            expect(id.matches("[0-9a-f]{32}"), "receipt");
            expect(!Files.exists(home.resolve("DCIM/Camera/a.jpg")), "original moved");
            expect(ops.trashList().emit().contains(id), "listed in trash");
            expect(ops.mediaItems("all").get("count").longValue() == 2, "deleted item leaves the album");
            mustThrow(() -> ops.mediaDelete(home.resolve("notes.txt").toString()), "不是照片或视频");

            MediaLibrary.dropSnapshot();
            MediaLibrary.scans = 0;
            MediaLibrary.clockMillis = 8_000;
            Json cold = ops.mediaItems("all", 0, 1, false);
            expect(cold.get("items").array().size() == 1, "page item");
            expect(cold.get("items").array().get(0).get("thumbnail") != null, "page carries its thumbnail");
            int walked = MediaLibrary.scans;
            expect(walked == 1, "cold page scans once");
            Json next = ops.mediaItems("all", 1, 1, false);
            expect(MediaLibrary.scans == walked, "later page reuses the snapshot");
            int warm = MediaLibrary.scans;
            Json reread = MediaLibrary.albums(home, true);
            expect(MediaLibrary.scans == warm + 1, "fresh album read scans again");
            expect(reread.get("albums") != null, "fresh albums");
            expect(next.get("items").array().get(0).get("thumbnail") != null, "later page thumbnail");

            Path many = home.resolve("Pictures/Many");
            Files.createDirectories(many);
            for (int i = 0; i < FileOps.DIR_PAGE + 3; i++) {
                Files.writeString(many.resolve(String.format("p%03d.jpg", i)), "p");
            }
            int statsBefore = ops.childStatCount();
            Json folder = ops.list(many.toString());
            expect(folder.get("entries").array().size() == FileOps.DIR_PAGE, "directory page");
            expect(folder.get("hasMore").boolValue() && folder.get("continuation") != null, "continuation");
            int statsOnce = ops.childStatCount();
            expect(statsOnce - statsBefore == FileOps.DIR_PAGE, "first page stats only its rows");
            Json folderAgain = ops.list(many.toString());
            expect(ops.childStatCount() == statsOnce, "repeat list does not restat children");
            expect(folderAgain.get("entries").array().size() == FileOps.DIR_PAGE, "cached directory page");
            Json rest = ops.listPage(many.toString(), FileOps.DIR_PAGE, FileOps.DIR_PAGE);
            expect(rest.get("entries").array().size() == 3 && !rest.get("hasMore").boolValue(), "last page");
            expect(ops.childStatCount() == statsOnce + 3, "next page stats only its rows");
            Json whole = ops.listPage(many.toString(), 0, FileOps.DIR_BROWSER);
            expect(whole.get("entries").array().size() == FileOps.DIR_PAGE + 3 && !whole.get("hasMore").boolValue(), "browser page fits");
            expect(ops.childStatCount() == statsOnce + 3, "cached rows are not restated");

            CountDownLatch inside = new CountDownLatch(1);
            CountDownLatch release = new CountDownLatch(1);
            AtomicBoolean held = new AtomicBoolean(true);
            AtomicReference<String> worker = new AtomicReference<>("");
            AtomicBoolean decodedOriginal = new AtomicBoolean(false);
            MediaLibrary.installPageSources(path -> {
                held.set(Thread.holdsLock(FileOps.TRANSACTIONS));
                worker.set(Thread.currentThread().getName());
                inside.countDown();
                try {
                    if (!release.await(5, TimeUnit.SECONDS)) { throw new java.io.IOException("slow"); }
                } catch (InterruptedException error) {
                    throw new java.io.IOException("slow");
                }
                return new byte[] {(byte) 0xff, (byte) 0xd8, 1};
            }, path -> {
                decodedOriginal.set(true);
                throw new java.io.IOException("original");
            });
            MediaLibrary.jpegThumbnailer = path -> {
                decodedOriginal.set(true);
                throw new java.io.IOException("original");
            };
            ExecutorService side = Executors.newSingleThreadExecutor();
            try {
                Future<Json> pending = side.submit(() -> ops.mediaItems("all", 0, 1, false));
                expect(inside.await(5, TimeUnit.SECONDS), "generation started");
                AtomicReference<Json> small = new AtomicReference<>();
                AtomicReference<Exception> smallError = new AtomicReference<>();
                Thread reader = new Thread(() -> {
                    try { small.set(ops.stat(home.resolve("notes.txt").toString())); }
                    catch (Exception error) { smallError.set(error); }
                });
                reader.start();
                reader.join(1_000);
                expect(!reader.isAlive(), "small read finished while generation was still running");
                expect(small.get() != null && smallError.get() == null, "small read result");
                release.countDown();
                Json generated = pending.get(5, TimeUnit.SECONDS);
                expect(!held.get(), "generation does not hold the file lock");
                expect("media-page".equals(worker.get()), "generation is off the caller");
                expect(!decodedOriginal.get(), "system thumbnail skips the original decoder");
                Json pageThumb = generated.get("items").array().get(0).get("thumbnail");
                expect(pageThumb.get("decoded").boolValue() && "system".equals(pageThumb.get("source").string()), "system thumbnail bytes");
            } finally {
                release.countDown();
                side.shutdownNow();
                MediaLibrary.installPageSources(null, null);
                MediaLibrary.jpegThumbnailer = previousJpeg;
                MediaLibrary.clockMillis = -1;
                MediaLibrary.dropSnapshot();
            }
            MediaLibrary.Index previousIndex = MediaLibrary.index;
            AtomicBoolean decodedOriginalPage = new AtomicBoolean(false);
            try {
                MediaLibrary.dropSnapshot();
                MediaLibrary.clockMillis = 30_000;
                Path video = home.resolve("DCIM/Camera/clip.mp4");
                Path photo = home.resolve("Pictures/Screenshots/shot.png");
                MediaLibrary.index = ignored -> {
                    MediaLibrary.Scan scan = new MediaLibrary.Scan();
                    scan.items.add(new MediaLibrary.Item(video, "video", 5, 3_000, "DCIM/Camera", 15_500));
                    scan.items.add(new MediaLibrary.Item(photo, "photo", 4, 1_000, "Pictures/Screenshots", 0));
                    return scan;
                };
                Json indexed = MediaLibrary.items(home, "all", 0, 10, false);
                Json videoRow = indexed.get("items").array().get(0);
                Json photoRow = indexed.get("items").array().get(1);
                expect("clip.mp4".equals(videoRow.get("name").string()) && "video".equals(videoRow.get("kind").string()), "indexed video");
                expect(videoRow.get("duration").longValue() == 15_500, "video duration");
                expect("shot.png".equals(photoRow.get("name").string()) && photoRow.get("duration") == null, "photo omits duration");
                MediaLibrary.installPageSources(path -> null, path -> {
                    decodedOriginalPage.set(true);
                    return new byte[] {1};
                });
                MediaLibrary.jpegThumbnailer = path -> {
                    decodedOriginalPage.set(true);
                    return new byte[] {1};
                };
                Json emptyThumb = MediaLibrary.pageThumbnail(photo);
                expect(!emptyThumb.get("decoded").boolValue() && emptyThumb.get("base64") == null, "missing system thumb stays empty");
                expect(!decodedOriginalPage.get(), "page thumbnail does not decode the original");
            } finally {
                MediaLibrary.index = previousIndex;
                MediaLibrary.jpegThumbnailer = previousJpeg;
                MediaLibrary.installPageSources(null, null);
                MediaLibrary.clockMillis = -1;
                MediaLibrary.dropSnapshot();
            }
            System.out.println("MediaLibraryTest ok");
        } finally {
            MediaLibrary.thumbnailer = previous;
            MediaLibrary.jpegThumbnailer = previousJpeg;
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
