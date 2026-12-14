package dev.phonestation;

import dev.phonestation.link.LinkFlow;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.util.Base64;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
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
            legacyGalleryFreeze();
            scheduler(home);
            hostPolicy();
            sharedEntry(home);
            System.out.println("MediaLibraryTest ok");
        } finally {
            MediaLibrary.thumbnailer = previous;
            MediaLibrary.jpegThumbnailer = previousJpeg;
            delete(root);
        }
    }

    private static void hostPolicy() {
        expect(MediaLibrary.Access.classify(33, true, false, false, true) == MediaLibrary.Access.Kind.MANAGE_ALL, "all-files access stays distinct");
        expect(MediaLibrary.Access.classify(33, false, true, true, false) == MediaLibrary.Access.Kind.MEDIA_READ, "both media permissions are a full read");
        expect(MediaLibrary.Access.classify(32, false, false, false, true) == MediaLibrary.Access.Kind.LEGACY_STORAGE, "legacy storage stays distinct");
        expect(MediaLibrary.Access.classify(33, false, true, false, true) == MediaLibrary.Access.Kind.DENIED, "a partial grant is not the whole library");
        expect(MediaLibrary.Access.visibility(MediaLibrary.Access.Kind.DENIED) == null, "a denial has no visibility");
        String older = MediaLibrary.Projection.selection(29);
        String newer = MediaLibrary.Projection.selection(30);
        expect(older.contains("is_pending=0") && !older.contains("is_trashed"), "API 29 excludes pending only");
        expect(newer.contains("is_pending=0") && newer.contains("is_trashed=0"), "API 30 also excludes trash");
        expect(!MediaLibrary.Projection.selection(28).contains("is_pending"), "older than 29 has no pending column");
        String[] scan = MediaLibrary.Projection.columns(false, true, 30);
        String[] refill = MediaLibrary.Projection.columns(true, true, 30);
        expect(has(scan, "_id") && has(scan, "bucket_display_name") && has(scan, "is_trashed") && !has(scan, "duration"), "a scan has no duration");
        expect(has(refill, "duration") && has(refill, "is_pending"), "a refill may ask for duration");

        AtomicInteger created = new AtomicInteger();
        MediaLibrary.Ports ports = new MediaLibrary.Ports();
        GalleryContract.Reader first = new SilentReader();
        GalleryContract.Reader bound = ports.bind("same-app", () -> {
            created.incrementAndGet();
            return first;
        });
        GalleryContract.Reader again = ports.bind("same-app", () -> {
            created.incrementAndGet();
            return new SilentReader();
        });
        expect(created.get() == 1 && bound == first && again == first, "the same install reuses the session");
        GalleryContract.Reader other = ports.bind("other-app", () -> {
            created.incrementAndGet();
            return new SilentReader();
        });
        expect(created.get() == 2 && other != first, "a different app gets its own session");

        AtomicInteger drops = new AtomicInteger();
        AtomicInteger submits = new AtomicInteger();
        MediaLibrary.Notices notices = new MediaLibrary.Notices();
        notices.changed(java.util.List.of(), (paths, done) -> submits.incrementAndGet(), drops::incrementAndGet);
        expect(submits.get() == 0 && drops.get() == 0, "an empty change does not scan");
        notices.changed(java.util.List.of("/storage/emulated/0/a.jpg", "/storage/emulated/0/b.jpg"), (paths, done) -> {
            submits.incrementAndGet();
            done.settle(true);
            done.settle(false);
        }, drops::incrementAndGet);
        expect(submits.get() == 1 && drops.get() == 2, "the batch invalidates before the scan and after the last path");
        boolean threw = false;
        try {
            notices.changed(java.util.List.of("/storage/emulated/0/c.jpg"), (paths, done) -> {
                throw new IllegalStateException("scan");
            }, drops::incrementAndGet);
        } catch (IllegalStateException error) {
            threw = true;
        }
        expect(threw && drops.get() == 3, "a failed submit keeps the first invalidation");
    }

    private static boolean has(String[] names, String name) {
        for (String item : names) {
            if (name.equals(item)) {
                return true;
            }
        }
        return false;
    }

    private static final class SilentReader implements GalleryContract.Reader {
        public <R> R open(java.nio.file.Path home, GalleryContract.Open request, GalleryContract.Budget budget,
                          GalleryContract.Encoder<GalleryContract.Summary, R> encoder) {
            return null;
        }

        public <R> R read(java.nio.file.Path home, GalleryContract.Read request, GalleryContract.Budget budget,
                          GalleryContract.Encoder<GalleryContract.Batch, R> encoder) {
            return null;
        }

        public void invalidate(GalleryContract.Reason reason) {}
    }

    /** One running read, eight queued, and an immediate rejection for the tenth. */
    private static void scheduler(Path home) throws Exception {
        MediaLibrary.Library previousLibrary = MediaLibrary.library;
        boolean previousWalk = MediaLibrary.directoryWalk;
        MediaLibrary.Index previousIndex = MediaLibrary.index;
        long previousClock = MediaLibrary.clockMillis;
        GalleryContract.Reader previousSession = MediaLibrary.session;
        try {
            CountDownLatch started = new CountDownLatch(1);
            CountDownLatch release = new CountDownLatch(1);
            try {
                MediaPages.execute(() -> {
                    started.countDown();
                    await(release);
                });
                expect(started.await(5, TimeUnit.SECONDS), "the page thread starts");
                for (int i = 0; i < 8; i++) {
                    MediaPages.execute(() -> await(release));
                }
                boolean rejected = false;
                try {
                    MediaPages.execute(() -> { });
                } catch (RejectedExecutionException error) {
                    rejected = true;
                }
                expect(rejected, "the tenth page is rejected");
            } finally {
                release.countDown();
            }

            MediaLibrary.library = null;
            MediaLibrary.directoryWalk = true;
            MediaLibrary.clockMillis = -1;
            MediaLibrary.dropSnapshot();
            AtomicReference<Thread> ran = new AtomicReference<>();
            MediaLibrary.index = ignored -> {
                ran.set(Thread.currentThread());
                return new MediaLibrary.Scan();
            };
            Thread outsider = new Thread(() -> MediaLibrary.items(home, "all", 0, 1, false), "media-page");
            outsider.start();
            outsider.join(5_000);
            expect(!outsider.isAlive(), "a same-named thread waits for the page thread");
            expect(ran.get() != null && ran.get() != outsider && ran.get() == MediaPages.worker(), "the name does not bypass the queue");

            AtomicInteger runs = new AtomicInteger();
            MediaLibrary.dropSnapshot();
            MediaLibrary.index = ignored -> {
                if (runs.incrementAndGet() == 1) {
                    MediaLibrary.items(home, "all", 0, 1, false);
                }
                return new MediaLibrary.Scan();
            };
            Thread nested = new Thread(() -> MediaLibrary.items(home, "all", 0, 1, false));
            nested.start();
            nested.join(5_000);
            expect(!nested.isAlive() && runs.get() == 2, "a nested page runs once on the worker");

            MediaPages.PageBudget shared = MediaPages.budget(System.nanoTime() + TimeUnit.SECONDS.toNanos(5));
            AtomicInteger bodies = new AtomicInteger();
            MediaPages.call(shared, () -> {
                int deadlines = MediaPages.scheduledDeadlines();
                bodies.incrementAndGet();
                MediaPages.call(shared, () -> {
                    bodies.incrementAndGet();
                    shared.claimSuccess();
                    expect(MediaPages.scheduledDeadlines() == deadlines, "a nested call adds no deadline");
                    return null;
                });
                boolean second = false;
                try {
                    shared.claimSuccess();
                } catch (GalleryContract.Fault fault) {
                    second = fault.code == GalleryContract.Code.BUSY;
                }
                expect(second, "a second claim is refused");
                return null;
            });
            expect(bodies.get() == 2 && shared.claims == 1, "one accepted call claims once");
            AtomicInteger sent = new AtomicInteger();
            expect(shared.deliver(() -> sent.incrementAndGet()) && !shared.deliver(() -> sent.incrementAndGet()), "success is delivered once");
            expect(sent.get() == 1, "one packet leaves");

            MediaPages.PageBudget raced = MediaPages.budget(System.nanoTime() + TimeUnit.SECONDS.toNanos(5));
            AtomicInteger racedSent = new AtomicInteger();
            Thread claimer = new Thread(() -> {
                try {
                    raced.claimSuccess();
                } catch (GalleryContract.Fault ignored) {
                    // The timeout won the terminal state.
                }
                raced.deliver(() -> racedSent.incrementAndGet());
            });
            Thread expirer = new Thread(() -> {
                raced.expire(null);
                raced.deliver(() -> racedSent.incrementAndGet());
            });
            claimer.start();
            expirer.start();
            claimer.join(5_000);
            expirer.join(5_000);
            expect(!claimer.isAlive() && !expirer.isAlive(), "the terminal race finishes");
            expect(racedSent.get() == (raced.succeeded() ? 1 : 0), "only the successful terminal state delivers");

            CountDownLatch held = new CountDownLatch(1);
            CountDownLatch hold = new CountDownLatch(1);
            AtomicInteger late = new AtomicInteger();
            try {
                MediaPages.execute(() -> {
                    held.countDown();
                    await(hold);
                });
                expect(held.await(5, TimeUnit.SECONDS), "the queue timeout holds the worker");
                MediaPages.PageBudget queued = MediaPages.budget(System.nanoTime() + 40_000_000L);
                boolean timedOut = false;
                try {
                    MediaPages.call(queued, () -> {
                        late.incrementAndGet();
                        return null;
                    });
                } catch (GalleryContract.Fault fault) {
                    timedOut = fault.code == GalleryContract.Code.TIMEOUT;
                }
                expect(timedOut && !queued.deliver(() -> { }), "a queued read times out without delivery");
            } finally {
                hold.countDown();
            }
            Thread.sleep(100);
            expect(late.get() == 0, "a queue timeout removes the read");

            AtomicReference<String> hookThread = new AtomicReference<>();
            MediaPages.PageBudget running = MediaPages.budget(System.nanoTime() + 40_000_000L);
            running.onCancel(() -> hookThread.set(Thread.currentThread().getName()));
            CountDownLatch entered = new CountDownLatch(1);
            CountDownLatch leave = new CountDownLatch(1);
            try {
                boolean runTimeout = false;
                try {
                    MediaPages.call(running, () -> {
                        entered.countDown();
                        await(leave);
                        return null;
                    });
                } catch (GalleryContract.Fault fault) {
                    runTimeout = fault.code == GalleryContract.Code.TIMEOUT;
                }
                expect(entered.await(5, TimeUnit.SECONDS), "the running read entered");
                long waitHook = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
                while (hookThread.get() == null && System.nanoTime() < waitHook) {
                    Thread.sleep(10);
                }
                expect(runTimeout && "media-page-clock".equals(hookThread.get()), "the clock only signals cancel");
                expect(!running.deliver(() -> { }), "a timed-out run does not deliver");
            } finally {
                leave.countDown();
            }

            CountDownLatch blocking = new CountDownLatch(1);
            CountDownLatch blocked = new CountDownLatch(1);
            AtomicReference<GalleryContract.Code> cancelled = new AtomicReference<>();
            AtomicBoolean interrupted = new AtomicBoolean();
            try {
                MediaPages.execute(() -> {
                    blocking.countDown();
                    await(blocked);
                });
                expect(blocking.await(5, TimeUnit.SECONDS), "interrupt waits behind the worker");
                Thread waiter = new Thread(() -> {
                    try {
                        MediaPages.call(MediaPages.budget(System.nanoTime() + TimeUnit.MINUTES.toNanos(1)), () -> null);
                    } catch (GalleryContract.Fault fault) {
                        cancelled.set(fault.code);
                        interrupted.set(Thread.currentThread().isInterrupted());
                    }
                });
                waiter.start();
                Thread.sleep(100);
                waiter.interrupt();
                waiter.join(5_000);
                expect(!waiter.isAlive(), "the interrupted wait returns");
                expect(cancelled.get() == GalleryContract.Code.CANCELLED && interrupted.get(), "interrupt restores the flag and cancels");
            } finally {
                blocked.countDown();
            }

            CountDownLatch inside = new CountDownLatch(1);
            CountDownLatch leaveQuery = new CountDownLatch(1);
            AtomicInteger queries = new AtomicInteger();
            MediaLibrary.library = new MediaLibrary.Library() {
                @Override public Json albums(Path ignored) {
                    queries.incrementAndGet();
                    inside.countDown();
                    await(leaveQuery);
                    return Json.obj().put("albums", Json.arr()).put("truncated", false);
                }
                @Override public Json items(Path ignored, String album, int offset, int limit) {
                    return Json.obj().put("items", Json.arr()).put("count", 0).put("offset", offset).put("hasMore", false);
                }
            };
            MediaLibrary.directoryWalk = false;
            MediaLibrary.dropSnapshot();
            Thread reader = new Thread(() -> MediaLibrary.albums(home, false));
            reader.start();
            expect(inside.await(5, TimeUnit.SECONDS), "the old query is blocked");
            long began = System.nanoTime();
            MediaLibrary.dropSnapshot();
            expect(System.nanoTime() - began < 1_000_000_000L, "dropSnapshot returns while the query is blocked");
            leaveQuery.countDown();
            reader.join(5_000);
            expect(!reader.isAlive(), "the blocked query finishes");
            int afterDrop = queries.get();
            MediaLibrary.albums(home, false);
            expect(queries.get() == afterDrop + 1, "the stale query is not cached");

            MediaLibrary.session = null;
            boolean missing = false;
            try {
                MediaLibrary.productionAlbums(home);
            } catch (GalleryContract.Fault fault) {
                missing = fault.code == GalleryContract.Code.SOURCE_UNAVAILABLE;
            }
            expect(missing, "a missing production source is unavailable");
        } finally {
            MediaLibrary.library = previousLibrary;
            MediaLibrary.directoryWalk = previousWalk;
            MediaLibrary.index = previousIndex;
            MediaLibrary.clockMillis = previousClock;
            MediaLibrary.session = previousSession;
            MediaLibrary.dropSnapshot();
        }
    }

    private static void await(CountDownLatch latch) {
        try {
            if (!latch.await(10, TimeUnit.SECONDS)) {
                throw new AssertionError("the page latch expired");
            }
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
        }
    }

    /** G13. FileOps reaches the shared reader only while the tool mode says so. */
    private static void sharedEntry(Path home) {
        expect(MediaLibrary.toolMode == GalleryContract.Mode.LEGACY_ONLY, "tool default stays legacy");
        GalleryContract.Reader previousSession = MediaLibrary.session;
        GalleryContract.Mode previousMode = MediaLibrary.toolMode;
        MediaLibrary.Library previousLibrary = MediaLibrary.library;
        boolean previousWalk = MediaLibrary.directoryWalk;
        int previousScans = MediaLibrary.scans;
        int[] oldReads = {0};
        int[] sessionScans = {0};
        try {
            MediaLibrary.dropSnapshot();
            MediaLibrary.directoryWalk = false;
            MediaLibrary.library = new MediaLibrary.Library() {
                @Override public Json albums(Path ignored) {
                    oldReads[0]++;
                    return Json.obj()
                            .put("albums", Json.arr().add(Json.obj().put("id", "DCIM/Camera").put("name", "相机").put("count", 0).put("bytes", 0)))
                            .put("truncated", false);
                }

                @Override public Json items(Path ignored, String album, int offset, int limit) {
                    oldReads[0]++;
                    return Json.obj().put("album", album == null ? "all" : album).put("items", Json.arr())
                            .put("count", 0).put("offset", offset).put("hasMore", false).put("truncated", false);
                }
            };
            GalleryContract.Source source = new GalleryContract.Source() {
                @Override public GalleryContract.Scope scope(Path root) {
                    return new GalleryContract.Scope(root, "external_primary", "readable");
                }

                @Override public void scan(GalleryContract.Scope scope, GalleryContract.Budget budget, GalleryContract.Sink sink) {
                    sessionScans[0]++;
                    sink.accept(new GalleryContract.Raw(2L, 20L, 2L, null, "", "root.jpg", null, 1, "image/jpeg", null, false, false));
                    sink.accept(new GalleryContract.Raw(1L, 10L, 1L, null, "DCIM/Camera", "a.jpg", null, 1, "image/jpeg", null, false, false));
                }

                @Override public void read(GalleryContract.Scope scope, java.util.List<Long> ids, GalleryContract.Budget budget, GalleryContract.Sink sink) {
                    for (Long id : ids) {
                        if (id == 2L) {
                            sink.accept(new GalleryContract.Raw(2L, 20L, 2L, null, "", "root.jpg", null, 1, "image/jpeg", null, false, false));
                        } else if (id == 1L) {
                            sink.accept(new GalleryContract.Raw(1L, 10L, 1L, null, "DCIM/Camera", "a.jpg", null, 1, "image/jpeg", null, false, false));
                        }
                    }
                }
            };
            MediaLibrary.session = new GallerySession(source, () -> 0L, () -> "0123456789abcdef0123456789abcdef");
            FileOps files = new FileOps(home);
            MediaLibrary.toolMode = GalleryContract.Mode.LEGACY_ONLY;
            try {
                files.galleryRead("station_media_albums", Json.obj().put("galleryVersion", 2));
                throw new AssertionError("legacy accepted v2");
            } catch (GalleryContract.Fault fault) {
                expect(fault.code == GalleryContract.Code.UNSUPPORTED_GALLERY_VERSION, "legacy rejects v2");
            }
            expect(sessionScans[0] == 0, "legacy v2 does not scan");
            Json legacy = files.galleryRead("station_media_albums", Json.obj());
            expect(oldReads[0] == 1 && sessionScans[0] == 0 && !legacy.emit().contains("\".\""), "legacy v1 stays on the old reader");

            MediaLibrary.toolMode = GalleryContract.Mode.OPT_IN;
            Json opted = files.galleryRead("station_media_items", Json.obj().put("album", "DCIM/Camera").put("limit", 1));
            expect(sessionScans[0] == 0 && oldReads[0] == 2 && "DCIM/Camera".equals(opted.get("album").string()), "opt-in v1 does not scan");
            Json optedVersion = files.galleryRead("station_media_albums", Json.obj().put("galleryVersion", 2));
            expect(sessionScans[0] == 1 && optedVersion.get("galleryVersion").longValue() == 2L, "opt-in v2 scans once");

            MediaLibrary.session = new GallerySession(source, () -> 0L, () -> "0123456789abcdef0123456789abcdef");
            sessionScans[0] = 0;
            MediaLibrary.toolMode = GalleryContract.Mode.SHARED;
            int before = oldReads[0];
            Json shared = files.galleryRead("station_media_albums", Json.obj());
            java.util.List<String> ids = new java.util.ArrayList<>();
            for (Json album : shared.get("albums").array()) { ids.add(album.get("id").string()); }
            expect(ids.equals(java.util.List.of("all", ".", "DCIM/Camera")), "shared file entry returns aliases");
            expect(sessionScans[0] == 1 && oldReads[0] == before, "shared v1 does not use the old reader");
            expect(shared.get("galleryVersion") == null && shared.get("snapshot") == null, "shared v1 summary has no version keys");
            Json page = files.galleryRead("station_media_items", Json.obj().put("album", ".").put("limit", 36));
            expect(sessionScans[0] == 1 && ".".equals(page.get("album").string()) && page.get("start") == null, "shared page reuses the generation");

            MediaLibrary.session = null;
            int walks = MediaLibrary.scans;
            try {
                files.galleryRead("station_media_albums", Json.obj());
                throw new AssertionError("missing shared session returned a page");
            } catch (GalleryContract.Fault fault) {
                expect(fault.code == GalleryContract.Code.SOURCE_UNAVAILABLE, "missing shared session");
            }
            expect(MediaLibrary.scans == walks && oldReads[0] == before, "a missing shared session does not fall back");
        } finally {
            MediaLibrary.session = previousSession;
            MediaLibrary.toolMode = previousMode;
            MediaLibrary.library = previousLibrary;
            MediaLibrary.directoryWalk = previousWalk;
            MediaLibrary.scans = previousScans;
            MediaLibrary.dropSnapshot();
        }
    }

    /**
     * G01. The 2.3 sample is a fixture. MediaCatalog sorts equal timestamps by path, so the old
     * page is a.jpg then b.mp4. The sample's b-then-a order is the later id order, not this output.
     * The 73-versus-36 contrast is the isolated take-37-then-filter algorithm. MediaThumbnailHost
     * asks limit+1 before dropping a row; this test cannot open its Cursor. MediaCatalog filters
     * first, so it must not be required to reproduce that bug.
     */
    private static void legacyGalleryFreeze() {
        Path home = Path.of("/storage/emulated/0");
        Json summary = MediaCatalog.summaries(home, java.util.List.of(
                new MediaCatalog.Album("DCIM/Camera", "相机", 2, 3096)), false);
        String summaryText = summary.emit();
        expect(summaryText.equals("{\"albums\":[{\"id\":\"all\",\"name\":\"全部\",\"count\":2,\"bytes\":3096},{\"id\":\"DCIM/Camera\",\"name\":\"相机\",\"count\":2,\"bytes\":3096,\"path\":\"/storage/emulated/0/DCIM/Camera\"}],\"truncated\":false}"), "old summary");
        expect(summaryText.getBytes(StandardCharsets.UTF_8).length == 183, "old summary bytes");
        expect(!legacyV2(summary), "old summary is not v2");
        expect(summary.get("galleryVersion") == null && summary.get("snapshot") == null, "old summary has no new required fields");
        Json sampleSummary = Json.parse("{\"galleryVersion\":2,\"snapshot\":\"0123456789abcdef0123456789abcdef\",\"truncated\":false,\"albums\":[{\"id\":\"all\",\"name\":\"全部\",\"count\":2,\"bytes\":3096},{\"id\":\"dir/DCIM/Camera\",\"name\":\"相机\",\"count\":2,\"bytes\":3096,\"path\":\"/storage/emulated/0/DCIM/Camera\"}]}");
        expect(legacyV2(sampleSummary), "sample summary is v2");
        expect(!summaryText.equals(sampleSummary.emit()), "old summary is not the v2 sample");

        java.util.List<MediaCatalog.Row> sample = java.util.List.of(
                new MediaCatalog.Row(home.resolve("DCIM/Camera/b.mp4").toString(), "DCIM/Camera", "相机", "video", 2048, 1_700_000_000_000L, 7500),
                new MediaCatalog.Row(home.resolve("DCIM/Camera/a.jpg").toString(), "DCIM/Camera", "相机", "photo", 1048, 1_700_000_000_000L, 0));
        Json oldPage = MediaCatalog.select(home, sample, "DCIM/Camera", 0, 36);
        String pageText = oldPage.emit();
        expect(pageText.equals("{\"album\":\"DCIM/Camera\",\"items\":[{\"path\":\"/storage/emulated/0/DCIM/Camera/a.jpg\",\"name\":\"a.jpg\",\"kind\":\"photo\",\"bytes\":1048,\"modified\":1700000000000,\"album\":\"DCIM/Camera\"},{\"path\":\"/storage/emulated/0/DCIM/Camera/b.mp4\",\"name\":\"b.mp4\",\"kind\":\"video\",\"bytes\":2048,\"modified\":1700000000000,\"album\":\"DCIM/Camera\",\"duration\":7500}],\"count\":2,\"offset\":0,\"hasMore\":false,\"truncated\":false}"), "old page path order");
        expect(pageText.getBytes(StandardCharsets.UTF_8).length == 382, "old page bytes");
        expect(!legacyV2(oldPage), "old page is not v2");
        expect(oldPage.get("galleryVersion") == null && oldPage.get("snapshot") == null && oldPage.get("nextCursor") == null && oldPage.get("start") == null, "old page keeps the old fields");
        Json samplePage = Json.parse("{\"album\":\"DCIM/Camera\",\"offset\":1,\"count\":2,\"hasMore\":false,\"truncated\":false,\"items\":[{\"path\":\"/storage/emulated/0/DCIM/Camera/a.jpg\",\"name\":\"a.jpg\",\"kind\":\"photo\",\"bytes\":1048,\"modified\":1700000000000,\"album\":\"DCIM/Camera\"}]}");
        expect(!legacyV2(samplePage), "v1 sample page is not v2");
        Json v2Page = Json.parse("{\"galleryVersion\":2,\"snapshot\":\"0123456789abcdef0123456789abcdef\",\"album\":\"dir/DCIM/Camera\",\"start\":0,\"count\":2,\"hasMore\":true,\"truncated\":false,\"items\":[{\"path\":\"/storage/emulated/0/DCIM/Camera/b.mp4\",\"name\":\"b.mp4\",\"kind\":\"video\",\"bytes\":2048,\"modified\":1700000000000,\"album\":\"dir/DCIM/Camera\",\"duration\":7500}],\"nextCursor\":\"0123456789abcdef0123456789abcdef.1.1\"}");
        expect(legacyV2(v2Page), "sample page is v2");

        Json ok = McpProtocol.toolOk(summary);
        expect(ok.emit().getBytes(StandardCharsets.UTF_8).length == 254, "summary envelope bytes");
        expect(ok.get("content").array().get(0).get("text").string().equals(summaryText), "summary envelope text");
        expect(ok.get("isError") == null, "summary envelope is success");
        Json plain = Json.parse(new String(LinkTools.exec("no.such", new byte[0], new FileOps(home), null, "test"), StandardCharsets.UTF_8));
        expect(plain.emit().equals("{\"content\":[{\"type\":\"text\",\"text\":\"没有这个方法\"}],\"isError\":true}"), "plain error");
        expect(plain.emit().getBytes(StandardCharsets.UTF_8).length == 72, "plain error bytes");
        expect(plain.get("content").array().get(0).get("text").string().indexOf('{') < 0, "plain error is not an object");
        Json structured = McpProtocol.toolError("没有这个文件");
        expect(structured.emit().equals("{\"content\":[{\"type\":\"text\",\"text\":\"{\\\"error\\\":\\\"没有这个文件\\\"}\"}],\"isError\":true}"), "structured error");
        expect(structured.emit().getBytes(StandardCharsets.UTF_8).length == 88, "structured error bytes");

        java.util.List<MediaCatalog.Row> many = legacyRows(home, 36);
        Json counted = MediaCatalog.summarize(home, many, false);
        expect(counted.get("albums").array().get(0).get("count").longValue() == 73, "test double counts 73");
        expect(counted.get("albums").array().get(0).get("bytes").longValue() == 73, "test double bytes 73");
        expect(counted.get("albums").array().get(1).get("count").longValue() == 73, "camera counts 73");
        Json doubled = MediaCatalog.select(home, many, "all", 0, 36);
        expect(doubled.get("count").longValue() == 73 && doubled.get("items").array().size() == 36 && doubled.get("hasMore").boolValue(), "test double filters before the page");
        LegacyPage buggy = legacyTakeThenFilter(36);
        expect(buggy.numbers.size() == 36 && !buggy.hasMore && buggy.numbers.get(0) == 74 && buggy.numbers.get(35) == 39, "old algorithm keeps 36");
        expect(legacyValidCount() == 73, "73 valid rows");
        java.util.List<Integer> filtered = legacyFilterThenTake(0, 73);
        expect(filtered.size() == 73 && filtered.get(0) == 74 && filtered.get(35) == 39 && filtered.get(36) == 37 && filtered.get(72) == 1, "filtered sequence");
        expect(legacyFilterThenTake(0, 36).size() == 36 && legacyHasMore(0, 36), "filtered first page continues");
        expect(legacyFilterThenTake(36, 36).size() == 36 && legacyFilterThenTake(36, 36).get(0) == 37 && legacyHasMore(36, 36), "filtered second page");
        expect(legacyFilterThenTake(72, 36).size() == 1 && legacyFilterThenTake(72, 36).get(0) == 1 && !legacyHasMore(72, 36), "filtered last page");
        LegacyPage movedFirst = legacyTakeThenFilterAt(0);
        expect(movedFirst.numbers.size() == 36 && !movedFirst.hasMore, "invalid first row still stops the old window");
        LegacyPage movedLast = legacyTakeThenFilterAt(73);
        expect(movedLast.numbers.size() == 36 && movedLast.hasMore && movedLast.numbers.get(0) == 74, "invalid last row leaves a full probe");

        MediaLibrary.Library previousLibrary = MediaLibrary.library;
        boolean previousWalk = MediaLibrary.directoryWalk;
        long previousClock = MediaLibrary.clockMillis;
        try {
            MediaLibrary.dropSnapshot();
            MediaLibrary.clockMillis = 1_700_000_000_000L;
            MediaLibrary.scans = 0;
            MediaLibrary.library = null;
            MediaLibrary.directoryWalk = false;
            try {
                MediaLibrary.albums(home, false);
                throw new AssertionError("expected no source");
            } catch (FileFailure error) {
                expect(error.getMessage().contains("系统图库暂时读不出来"), "no source");
                expect(!error.getMessage().contains("\"albums\""), "no source is not an empty library");
            }
            expect(MediaLibrary.scans == 0, "no source does not walk");

            int[] albumCalls = {0};
            int[] itemCalls = {0};
            int[] itemOffset = {-1};
            int[] itemLimit = {-1};
            MediaLibrary.library = new MediaLibrary.Library() {
                @Override public Json albums(Path ignored) {
                    albumCalls[0]++;
                    return MediaCatalog.summaries(home, java.util.List.of(new MediaCatalog.Album("DCIM/Camera", "相机", 2, 3096)), false);
                }
                @Override public Json items(Path ignored, String album, int offset, int limit) {
                    itemCalls[0]++;
                    itemOffset[0] = offset;
                    itemLimit[0] = limit;
                    if ("Pictures/Screenshots".equals(album)) {
                        throw new RuntimeException("failed");
                    }
                    return MediaCatalog.select(home, sample, album, offset, limit);
                }
            };
            Json defaults = MediaLibrary.items(home, null);
            expect(itemOffset[0] == 0 && itemLimit[0] == MediaLibrary.MAX_ITEMS, "default offset and limit");
            expect(defaults.get("albums") == null && "all".equals(defaults.get("album").string()), "default includeAlbums and album");
            Json withAlbums = MediaLibrary.items(home, "DCIM/Camera", 0, 36, true);
            expect(withAlbums.get("albums").array().size() == 2 && withAlbums.get("albums").array().get(0).get("id").string().equals("all"), "includeAlbums");
            int primed = albumCalls[0];
            MediaLibrary.albums(home, false);
            expect(albumCalls[0] == primed, "fresh false reuses the summary");
            MediaLibrary.albums(home, true);
            expect(albumCalls[0] == primed + 1, "fresh true reads again");
            Json past = MediaLibrary.items(home, "DCIM/Camera", 9, 36, false);
            expect(past.get("offset").longValue() == 9 && past.get("items").array().isEmpty() && !past.get("hasMore").boolValue() && past.get("count").longValue() == 2, "past the end echoes offset");
            MediaLibrary.dropSnapshot();
            int beforePage = itemCalls[0];
            MediaLibrary.items(home, "DCIM/Camera", 0, 36, false);
            MediaLibrary.clockMillis += 60_000L;
            MediaLibrary.items(home, "DCIM/Camera", 0, 36, false);
            expect(itemCalls[0] == beforePage + 1, "page renewal reuses the library page");
            MediaLibrary.clockMillis += MediaLibrary.SNAPSHOT_MS;
            MediaLibrary.items(home, "DCIM/Camera", 0, 36, false);
            expect(itemCalls[0] == beforePage + 2, "expired page reads again");
            Json firstGroup = MediaLibrary.items(home, "DCIM/Camera", 0, 36, false);
            expect(firstGroup.get("count").longValue() == 2, "first group stays");
            try {
                MediaLibrary.items(home, "Pictures/Screenshots", 0, 36, false);
                throw new AssertionError("expected second group");
            } catch (FileFailure error) {
                expect(error.getMessage().contains("没有完成") && !error.getMessage().toLowerCase(java.util.Locale.ROOT).contains("failed"), "second group failure");
            }
            expect(firstGroup.get("items").array().size() == 2, "second group failure leaves the first page");
            expect(MediaLibrary.scans == 0, "library reads do not walk");
        } finally {
            MediaLibrary.library = previousLibrary;
            MediaLibrary.directoryWalk = previousWalk;
            MediaLibrary.clockMillis = previousClock;
            MediaLibrary.dropSnapshot();
        }

        Json bare = legacyPad(786_366);
        Json wrapped = legacyPad(786_367);
        byte[] bareBytes = bare.emit().getBytes(StandardCharsets.UTF_8);
        byte[] wrappedBytes = wrapped.emit().getBytes(StandardCharsets.UTF_8);
        expect(bareBytes.length == 786_366 && MediaLibrary.framedResultBytes(bareBytes) == 1_048_576, "bare page at the frame limit");
        expect(wrappedBytes.length == 786_367 && wrappedBytes.length < LinkFlow.MAX_MESSAGE && MediaLibrary.framedResultBytes(wrappedBytes) == 1_048_580, "bare page fits while the frame does not");
        expect(MediaLibrary.bound(bare) == bare, "frame limit is accepted");
        try {
            MediaLibrary.bound(wrapped);
            throw new AssertionError("expected wrapped over limit");
        } catch (FileFailure error) {
            expect(error.getMessage().contains("这一页太大"), "wrapped over limit");
        }
    }

    private static boolean legacyV2(Json payload) {
        Json version = payload.get("galleryVersion");
        Json snapshot = payload.get("snapshot");
        return version != null && version.isInteger() && version.longValue() == 2
                && snapshot != null && snapshot.isString() && snapshot.string().matches("[0-9a-f]{32}");
    }

    private static java.util.List<MediaCatalog.Row> legacyRows(Path home, int excludedIndex) {
        java.util.List<MediaCatalog.Row> rows = new java.util.ArrayList<>();
        int index = 0;
        for (int number = 74; number >= 1; number--) {
            boolean excluded = index == excludedIndex;
            String relative = excluded ? "Android/data/hidden/" + number + ".jpg" : "DCIM/Camera/" + number + ".jpg";
            rows.add(new MediaCatalog.Row(home.resolve(relative).toString(),
                    excluded ? "Android/data/hidden" : "DCIM/Camera",
                    excluded ? "hidden" : "相机", "photo", 1, 1_700_000_000_000L, 0));
            index++;
        }
        return rows;
    }

    private static int legacyValidCount() {
        int count = 0;
        for (int index = 0; index < 74; index++) {
            if (index != 36) {
                count++;
            }
        }
        return count;
    }

    private static java.util.List<Integer> legacyFilterThenTake(int start, int limit) {
        java.util.List<Integer> valid = new java.util.ArrayList<>();
        int index = 0;
        for (int number = 74; number >= 1; number--) {
            if (index != 36) {
                valid.add(number);
            }
            index++;
        }
        java.util.List<Integer> page = new java.util.ArrayList<>();
        for (int i = start; i < valid.size() && page.size() < limit; i++) {
            page.add(valid.get(i));
        }
        return page;
    }

    private static boolean legacyHasMore(int start, int limit) {
        return start + legacyFilterThenTake(start, limit).size() < legacyValidCount();
    }

    private static LegacyPage legacyTakeThenFilter(int excludedIndex) {
        return legacyTakeThenFilterAt(excludedIndex);
    }

    /** Asks for limit+1 raw rows, then drops the excluded row. This is the host bug, not MediaCatalog. */
    private static LegacyPage legacyTakeThenFilterAt(int excludedIndex) {
        int limit = 36;
        java.util.List<Integer> valid = new java.util.ArrayList<>();
        for (int number = 74; number >= 1; number--) {
            if (number != 38) {
                valid.add(number);
            }
        }
        java.util.List<Integer> raw = new java.util.ArrayList<>();
        int cursor = 0;
        for (int index = 0; index < valid.size() + 1; index++) {
            if (index == excludedIndex) {
                raw.add(null);
            } else {
                raw.add(valid.get(cursor++));
            }
        }
        java.util.List<Integer> page = new java.util.ArrayList<>();
        boolean hasMore = false;
        int ask = Math.min(raw.size(), limit + 1);
        for (int index = 0; index < ask; index++) {
            Integer number = raw.get(index);
            if (number == null) {
                continue;
            }
            if (page.size() == limit) {
                hasMore = true;
                break;
            }
            page.add(number);
        }
        return new LegacyPage(page, hasMore);
    }

    private static Json legacyPad(int bytes) {
        Json page = Json.obj().put("album", "all").put("items", Json.arr()).put("pad", "");
        int base = page.emit().getBytes(StandardCharsets.UTF_8).length;
        return Json.obj().put("album", "all").put("items", Json.arr()).put("pad", "A".repeat(bytes - base));
    }

    private static final class LegacyPage {
        final java.util.List<Integer> numbers;
        final boolean hasMore;

        LegacyPage(java.util.List<Integer> numbers, boolean hasMore) {
            this.numbers = numbers;
            this.hasMore = hasMore;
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
