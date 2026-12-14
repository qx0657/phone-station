package dev.phonestation;

import dev.phonestation.link.LinkFlow;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.util.Base64;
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
            expect(cold.get("items").array().get(0).get("thumbnail") == null, "list page has no thumbnail");
            expect(!cold.emit().contains("base64"), "list page has no embedded image");
            expect(MediaLibrary.framedResultBytes(cold.emit().getBytes(StandardCharsets.UTF_8)) < LinkFlow.MAX_MESSAGE, "first page fits one message");
            int walked = MediaLibrary.scans;
            expect(walked == 1, "cold page scans once");
            Json next = ops.mediaItems("all", 1, 1, false);
            expect(MediaLibrary.scans == walked, "later page reuses the snapshot");
            int warm = MediaLibrary.scans;
            Json reread = MediaLibrary.albums(home, true);
            expect(MediaLibrary.scans == warm + 1, "fresh album read scans again");
            expect(reread.get("albums") != null, "fresh albums");
            expect(next.get("items").array().get(0).get("thumbnail") == null, "later page has no thumbnail");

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

            AtomicBoolean held = new AtomicBoolean(true);
            AtomicReference<String> worker = new AtomicReference<>("");
            AtomicBoolean decodedOriginal = new AtomicBoolean(false);
            MediaLibrary.Index savedIndex = MediaLibrary.index;
            MediaLibrary.installPageSources(path -> {
                decodedOriginal.set(true);
                return new byte[] {(byte) 0xff, (byte) 0xd8, 1};
            }, path -> {
                decodedOriginal.set(true);
                return new byte[] {1};
            });
            MediaLibrary.index = ignored -> {
                held.set(Thread.holdsLock(FileOps.TRANSACTIONS));
                worker.set(Thread.currentThread().getName());
                return null;
            };
            try {
                MediaLibrary.dropSnapshot();
                Json generated = ops.mediaItems("all", 0, 36, false);
                expect(!held.get(), "page read does not hold the file lock");
                expect("media-page".equals(worker.get()), "page read is off the caller");
                expect(!decodedOriginal.get(), "list page does not decode a thumbnail");
                expect(generated.get("items").array().get(0).get("thumbnail") == null, "list row has no thumbnail");
                String emitted = generated.emit();
                expect(!emitted.contains("base64"), "list body has no base64");
                byte[] body = emitted.getBytes(StandardCharsets.UTF_8);
                expect(body.length < LinkFlow.MAX_MESSAGE, "list json is under the link limit");
                expect(MediaLibrary.framedResultBytes(body) < LinkFlow.MAX_MESSAGE, "framed list fits one message");
                byte[] sample = "{\"a\":1}".getBytes(StandardCharsets.UTF_8);
                String op = "0123456789abcdef0123456789abcdef";
                String framed = "{\"type\":\"result\",\"op\":\"" + op + "\",\"state\":\"complete\",\"result\":\""
                        + Base64.getEncoder().encodeToString(sample) + "\"}";
                expect(MediaLibrary.framedResultBytes(sample) == framed.length(), "framed size matches the link envelope");
                int expanded = ((36 * 40 * 1024 + 2) / 3) * 4;
                expect(expanded > LinkFlow.MAX_MESSAGE, "a page of thumbnails cannot fit");
                Json huge = Json.obj().put("album", "DCIM/Camera").put("items", Json.arr());
                String blob = "A".repeat(40 * 1024);
                for (int i = 0; i < 36; i++) {
                    huge.get("items").array().add(Json.obj()
                            .put("path", "/storage/emulated/0/DCIM/Camera/" + i + ".jpg")
                            .put("name", i + ".jpg")
                            .put("thumbnail", Json.obj().put("mime", "image/jpeg").put("base64", blob)));
                }
                try {
                    MediaLibrary.bound(huge);
                    throw new AssertionError("expected over limit");
                } catch (FileFailure error) {
                    String message = error.getMessage();
                    expect(message.contains("这一页太大") && !message.toLowerCase(java.util.Locale.ROOT).contains("failed"), "over limit is Chinese");
                }
            } finally {
                MediaLibrary.index = savedIndex;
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
            MediaLibrary.Library previousLibrary = MediaLibrary.library;
            boolean previousWalk = MediaLibrary.directoryWalk;
            try {
                MediaLibrary.dropSnapshot();
                MediaLibrary.clockMillis = 90_000;
                MediaLibrary.scans = 0;
                MediaLibrary.library = null;
                MediaLibrary.directoryWalk = false;
                mustThrow(() -> MediaLibrary.albums(home, true), "系统图库");
                expect(MediaLibrary.scans == 0, "missing library does not walk");

                MediaLibrary.library = new MediaLibrary.Library() {
                    @Override public Json albums(Path ignored) { throw new RuntimeException("failed"); }
                    @Override public Json items(Path ignored, String album, int offset, int limit) { throw new RuntimeException("failed"); }
                };
                try {
                    MediaLibrary.albums(home, true);
                    throw new AssertionError("expected failure");
                } catch (FileFailure error) {
                    expect(error.getMessage().contains("没有完成") && !error.getMessage().toLowerCase(java.util.Locale.ROOT).contains("failed"), "failed is not the page text");
                }
                expect(MediaLibrary.scans == 0, "failed library does not walk");

                MediaLibrary.library = new MediaLibrary.Library() {
                    @Override public Json albums(Path ignored) { throw new SecurityException("Permission Denial"); }
                    @Override public Json items(Path ignored, String album, int offset, int limit) { throw new SecurityException("Permission Denial"); }
                };
                try {
                    MediaLibrary.albums(home, true);
                    throw new AssertionError("expected permission");
                } catch (FileFailure error) {
                    expect(error.getMessage().contains("没有读取照片和视频的权限") && !error.getMessage().contains("Permission"), "permission is Chinese");
                }
                expect(MediaLibrary.scans == 0, "permission failure does not walk");

                MediaLibrary.library = new MediaLibrary.Library() {
                    @Override public Json albums(Path ignored) { return MediaCatalog.summaries(home, java.util.List.of(), false); }
                    @Override public Json items(Path ignored, String album, int offset, int limit) {
                        return MediaCatalog.page(album, java.util.List.of(), 0, offset, false, false);
                    }
                };
                Json empty = MediaLibrary.albums(home, true);
                expect(empty.get("albums").array().size() == 1, "empty library has only 全部");
                expect(empty.get("albums").array().get(0).get("count").longValue() == 0, "empty count");
                expect("全部".equals(empty.get("albums").array().get(0).get("name").string()), "empty name");
                expect(empty.get("error") == null, "empty library is not a read failure");
                expect(MediaLibrary.scans == 0, "empty library does not walk");

                expect("DCIM/Camera".equals(MediaCatalog.albumId("DCIM/Camera/")), "album id strips the slash");
                expect("".equals(MediaCatalog.albumId(".")), "dot album id");
                expect("Camera".equals(MediaCatalog.albumName("DCIM/Camera", "Camera")), "phone camera name");
                expect("相机".equals(MediaCatalog.albumName("DCIM/Camera", " ")), "blank bucket uses the leaf");
                expect("Trip".equals(MediaCatalog.albumName("Pictures/Trip", "Trip")), "ordinary phone name");
                expect("video".equals(MediaCatalog.kindOf(3, "application/octet-stream")), "video media type");
                expect("video".equals(MediaCatalog.kindOf(1, "video/mp4")), "video mime");
                expect("photo".equals(MediaCatalog.kindOf(1, "image/jpeg")), "photo mime");
                Json omitted = MediaCatalog.summaries(home, java.util.List.of(
                        new MediaCatalog.Album("Empty/Gone", "空", 0, 0),
                        new MediaCatalog.Album("Pictures/Trip", "Trip", 2, 9)), false);
                expect(omitted.get("albums").array().size() == 2, "zero albums stay hidden");
                expect(!omitted.emit().contains("空"), "empty name stays hidden");

                java.util.List<MediaCatalog.Row> rows = java.util.List.of(
                        new MediaCatalog.Row(home.resolve("DCIM/Camera/a.jpg").toString(), "DCIM/Camera", "相机", "photo", 4, 2_000, 0),
                        new MediaCatalog.Row(home.resolve("DCIM/Camera/clip.mp4").toString(), "DCIM/Camera", "相机", "video", 8, 5_000, 15_500),
                        new MediaCatalog.Row(home.resolve("Pictures/Screenshots/shot.png").toString(), "Pictures/Screenshots", "截图", "photo", 3, 1_000, 0),
                        new MediaCatalog.Row(home.resolve("tencent/MicroMsg/WeiXin/a.jpg").toString(), "tencent/MicroMsg/WeiXin", "WeiXin", "photo", 2, 4_000, 0),
                        new MediaCatalog.Row(home.resolve("Pictures/Trip/day.jpg").toString(), "Pictures/Trip", "Trip", "photo", 6, 6_000, 0),
                        new MediaCatalog.Row(home.resolve("Android/data/other.app/secret.jpg").toString(), "Android/data/other.app", "secret", "photo", 1, 9_000, 0),
                        new MediaCatalog.Row(home.resolve(".phonestation-trash/item/gone.jpg").toString(), ".phonestation-trash/item", "gone", "photo", 1, 9_000, 0));
                int[] albumCalls = {0};
                int[] itemCalls = {0};
                MediaLibrary.library = new MediaLibrary.Library() {
                    @Override public Json albums(Path ignored) {
                        albumCalls[0]++;
                        return MediaCatalog.summarize(home, rows, false);
                    }
                    @Override public Json items(Path ignored, String album, int offset, int limit) {
                        itemCalls[0]++;
                        Json page = MediaCatalog.select(home, rows, album, offset, limit);
                        for (Json row : page.get("items").array()) {
                            row.put("thumbnail", Json.obj().put("mime", "image/jpeg").put("base64", "AAAA"));
                        }
                        return page;
                    }
                };
                MediaLibrary.dropSnapshot();
                AtomicBoolean decodedCatalog = new AtomicBoolean(false);
                MediaLibrary.installPageSources(path -> null, path -> {
                    decodedCatalog.set(true);
                    return new byte[] {1};
                });
                Json grouped = MediaLibrary.albums(home, false);
                String groupedText = grouped.emit();
                expect(groupedText.contains("相机") && groupedText.contains("截图") && groupedText.contains("WeiXin") && groupedText.contains("Trip"), "groups");
                expect(groupedText.contains("DCIM/Camera") && groupedText.contains("Pictures/Screenshots") && groupedText.contains("tencent/MicroMsg/WeiXin"), "album ids");
                expect(!groupedText.contains("secret.jpg") && !groupedText.contains("gone.jpg") && !groupedText.contains("Android/data"), "private albums omitted");
                Json camera = MediaLibrary.items(home, "DCIM/Camera", 0, 10, false);
                expect("DCIM/Camera".equals(camera.get("album").string()), "page echoes the album");
                expect(camera.get("count").longValue() == 2, "camera has the photo and the video");
                Json videoRow = camera.get("items").array().get(0);
                expect("clip.mp4".equals(videoRow.get("name").string()) && "video".equals(videoRow.get("kind").string()), "video is in the camera group");
                expect(videoRow.get("duration").longValue() == 15_500, "video duration");
                expect(videoRow.get("thumbnail") == null, "library list has no thumbnail");
                String cameraText = camera.emit();
                expect(!cameraText.contains("base64"), "library list has no embedded image");
                expect(MediaLibrary.framedResultBytes(cameraText.getBytes(StandardCharsets.UTF_8)) < LinkFlow.MAX_MESSAGE, "library page fits one message");
                expect(!decodedCatalog.get(), "library page does not decode the original");
                expect(!cameraText.contains("thumbnail"), "an embedded list thumbnail is dropped");
                Json again = MediaLibrary.albums(home, false);
                expect(albumCalls[0] == 1 && again.get("albums") != null, "second open reuses the summary");
                Json refreshed = MediaLibrary.albums(home, true);
                expect(albumCalls[0] == 2 && refreshed.get("albums").array().size() > 1, "fresh reads the summary again");
                int beforePage = itemCalls[0];
                MediaLibrary.items(home, "DCIM/Camera", 0, 1, false);
                MediaLibrary.items(home, "DCIM/Camera", 0, 1, false);
                expect(itemCalls[0] == beforePage + 1, "the same page is reused");
                MediaLibrary.items(home, "DCIM/Camera", 1, 1, false);
                expect(itemCalls[0] == beforePage + 2, "the next page is another small read");
                expect(MediaLibrary.scans == 0, "catalog reads do not walk");

                String failedBody = new String(CallFailure.body(new RuntimeException("failed")), java.nio.charset.StandardCharsets.UTF_8);
                Json failedJson = Json.parse(failedBody);
                expect("这次没有完成。".equals(failedJson.get("error").string()) && failedJson.get("detail") == null, "failed has no english detail");
                Json startedJson = Json.parse(new String(CallFailure.body(new IllegalStateException("started")), java.nio.charset.StandardCharsets.UTF_8));
                expect(startedJson.get("error").string().contains("没有完成") && "started".equals(startedJson.get("detail").string()), "started keeps the cause");
                Json deniedJson = Json.parse(new String(CallFailure.body(new SecurityException("Permission Denial")), java.nio.charset.StandardCharsets.UTF_8));
                expect("没有读取照片和视频的权限。".equals(deniedJson.get("error").string()), "permission sentence");
            } finally {
                MediaLibrary.library = previousLibrary;
                MediaLibrary.directoryWalk = previousWalk;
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
