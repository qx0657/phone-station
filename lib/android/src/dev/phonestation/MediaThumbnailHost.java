package dev.phonestation;

import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.Context;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.media.ThumbnailUtils;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.provider.MediaStore;
import android.util.Size;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** MediaStore summaries and pages. Opening the photo page does not walk the shared-storage tree. */
final class MediaThumbnailHost {
    private static final String MEDIA = "media_type IN (?,?)";
    private static final String PENDING = " AND is_pending=0 AND is_trashed=0";
    private static final Object albumsLock = new Object();
    private static final MediaLibrary.Ports ports = new MediaLibrary.Ports();
    private static Map<String, List<String>> albumBuckets = Map.of();

    private MediaThumbnailHost() {}

    static void install(Context context) {
        if (context == null) {
            return;
        }
        Context app = context.getApplicationContext();
        if (app == null) {
            app = context;
        }
        MediaLibrary.index = null;
        MediaLibrary.directoryWalk = false;
        MediaLibrary.library = new MediaLibrary.Library() {
            @Override
            public Json albums(Path home) {
                return queryAlbums(context, home);
            }

            @Override
            public Json items(Path home, String album, int offset, int limit) {
                return queryItems(context, home, album, offset, limit);
            }
        };
        MediaLibrary.thumbnailer = path -> thumbnail(path, MediaLibrary.MAX_EDGE, false);
        MediaLibrary.jpegThumbnailer = path -> thumbnail(path, 384, true);
        MediaLibrary.installPageSources(path -> cachedThumbnail(context, path), path -> thumbnail(path, 384, true));
        Context host = app;
        MediaLibrary.session = ports.bind(host, () -> new GallerySession(
                new GalleryStoreHost(host), System::nanoTime, GallerySession.secureSnapshots()));
    }

    /** Platform thumbnail for one gallery row. Null leaves that grid cell empty. */
    private static byte[] cachedThumbnail(Context context, Path file) throws IOException {
        if (context == null || file == null) { return null; }
        Uri collection = MediaStore.Files.getContentUri("external_primary");
        try (Cursor rows = context.getContentResolver().query(collection, new String[] {"_id"},
                "_data=?", new String[] {file.toString()}, null)) {
            if (rows == null || !rows.moveToFirst() || rows.isNull(0)) { return null; }
            Uri item = ContentUris.withAppendedId(collection, rows.getLong(0));
            Bitmap bitmap = context.getContentResolver().loadThumbnail(item, new Size(384, 384), null);
            if (bitmap == null) { return null; }
            try {
                for (int quality : new int[] {82, 62, 42, 25}) {
                    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                    if (!bitmap.compress(Bitmap.CompressFormat.JPEG, quality, bytes)) { return null; }
                    if (bytes.size() > 0 && bytes.size() <= 40 * 1024) { return bytes.toByteArray(); }
                }
                return null;
            } finally { bitmap.recycle(); }
        } catch (RuntimeException unavailable) {
            return null;
        }
    }

    private static Json queryAlbums(Context context, Path home) {
        try {
            return collectAlbums(context, home);
        } catch (SecurityException error) {
            throw new FileFailure("没有读取照片和视频的权限。");
        }
    }

    private static Json queryItems(Context context, Path home, String album, int offset, int limit) {
        try {
            return readItems(context, home, album, offset, limit, true);
        } catch (IllegalArgumentException missingDuration) {
            return readItems(context, home, album, offset, limit, false);
        } catch (SecurityException error) {
            throw new FileFailure("没有读取照片和视频的权限。");
        }
    }

    /** Reads the media index. It does not open files or walk directories. */
    private static Json collectAlbums(Context context, Path home) {
        if (!canRead(context)) {
            throw new FileFailure("没有读取照片和视频的权限。");
        }
        String[] columns = {
                MediaStore.Files.FileColumns.BUCKET_ID,
                MediaStore.Files.FileColumns.BUCKET_DISPLAY_NAME,
                MediaStore.MediaColumns.RELATIVE_PATH,
                MediaStore.MediaColumns.SIZE,
                MediaStore.MediaColumns.DATA,
                MediaStore.MediaColumns.DISPLAY_NAME
        };
        try (Cursor rows = query(context, columns, MEDIA, new String[] {"1", "3"}, null, null, null)) {
            if (rows == null) {
                throw new FileFailure("系统图库暂时读不出来。");
            }
            Map<String, Counted> albums = new LinkedHashMap<>();
            Map<String, List<String>> buckets = new LinkedHashMap<>();
            while (rows.moveToNext()) {
                String id = albumId(home, rows);
                if (id == null || MediaLibrary.privateRelative(id)) {
                    continue;
                }
                Counted counted = albums.get(id);
                if (counted == null) {
                    String bucketName = text(rows, MediaStore.Files.FileColumns.BUCKET_DISPLAY_NAME);
                    counted = new Counted(MediaCatalog.albumName(id, bucketName));
                    albums.put(id, counted);
                }
                counted.count++;
                counted.bytes += Math.max(0L, number(rows, MediaStore.MediaColumns.SIZE));
                String bucket = text(rows, MediaStore.Files.FileColumns.BUCKET_ID);
                if (numeric(bucket)) {
                    List<String> list = buckets.computeIfAbsent(id, key -> new ArrayList<>());
                    if (!list.contains(bucket)) {
                        list.add(bucket);
                    }
                }
            }
            List<MediaCatalog.Album> summary = new ArrayList<>();
            for (Map.Entry<String, Counted> entry : albums.entrySet()) {
                Counted counted = entry.getValue();
                if (counted.count <= 0) {
                    continue;
                }
                summary.add(new MediaCatalog.Album(entry.getKey(), counted.name, counted.count, counted.bytes));
            }
            synchronized (albumsLock) {
                albumBuckets = buckets;
            }
            return MediaCatalog.summaries(home, summary, false);
        }
    }

    private static Json readItems(Context context, Path home, String album, int offset, int limit, boolean withDuration) {
        if (!canRead(context)) {
            throw new FileFailure("没有读取照片和视频的权限。");
        }
        Filter filter = filter(album);
        List<String> columns = new ArrayList<>();
        columns.add(MediaStore.MediaColumns.DATA);
        columns.add(MediaStore.MediaColumns.SIZE);
        columns.add(MediaStore.MediaColumns.DATE_MODIFIED);
        columns.add(MediaStore.MediaColumns.MIME_TYPE);
        columns.add(MediaStore.Files.FileColumns.MEDIA_TYPE);
        columns.add(MediaStore.MediaColumns.RELATIVE_PATH);
        columns.add(MediaStore.MediaColumns.DISPLAY_NAME);
        if (withDuration) {
            columns.add(MediaStore.MediaColumns.DURATION);
        }
        int ask = Math.max(1, limit) + 1;
        try (Cursor rows = query(context, columns.toArray(new String[0]), filter.selection, filter.args,
                "date_modified DESC, _id DESC", ask, Math.max(0, offset))) {
            if (rows == null) {
                throw new FileFailure("系统图库暂时读不出来。");
            }
            List<MediaCatalog.Row> page = new ArrayList<>();
            boolean hasMore = false;
            while (rows.moveToNext()) {
                MediaCatalog.Row row = readRow(home, rows, withDuration);
                if (row == null) {
                    continue;
                }
                if (page.size() == limit) {
                    hasMore = true;
                    break;
                }
                page.add(row);
            }
            int total = count(context, filter);
            if (total < 0) {
                total = offset + page.size() + (hasMore ? 1 : 0);
            }
            return MediaCatalog.page(album == null || album.isEmpty() ? "all" : album, page, total, offset, hasMore, false);
        }
    }

    private static MediaCatalog.Row readRow(Path home, Cursor rows, boolean withDuration) {
        String data = text(rows, MediaStore.MediaColumns.DATA);
        String relativeDir = text(rows, MediaStore.MediaColumns.RELATIVE_PATH);
        String display = text(rows, MediaStore.MediaColumns.DISPLAY_NAME);
        if (data == null || data.isBlank()) {
            if (display == null || display.isBlank()) {
                return null;
            }
            Path built = relativeDir == null || relativeDir.isBlank()
                    ? home.resolve(display)
                    : home.resolve(relativeDir).resolve(display);
            data = built.normalize().toString();
        }
        Path path = Path.of(data).normalize();
        if (!path.startsWith(home) || path.equals(home)) {
            return null;
        }
        String relative = home.relativize(path).toString().replace('\\', '/');
        String album = relativeDir == null || relativeDir.isBlank()
                ? MediaCatalog.albumId(path.getParent() == null ? "" : home.relativize(path.getParent()).toString())
                : MediaCatalog.albumId(relativeDir);
        if (MediaLibrary.privateRelative(relative) || MediaLibrary.privateRelative(album)) {
            return null;
        }
        int mediaType = (int) number(rows, MediaStore.Files.FileColumns.MEDIA_TYPE);
        String mime = text(rows, MediaStore.MediaColumns.MIME_TYPE);
        long duration = withDuration ? Math.max(0L, number(rows, MediaStore.MediaColumns.DURATION)) : 0L;
        long modified = number(rows, MediaStore.MediaColumns.DATE_MODIFIED) * 1000L;
        return new MediaCatalog.Row(path.toString(), album, display, MediaCatalog.kindOf(mediaType, mime),
                Math.max(0L, number(rows, MediaStore.MediaColumns.SIZE)), modified, duration);
    }

    private static String albumId(Path home, Cursor rows) {
        String data = text(rows, MediaStore.MediaColumns.DATA);
        String relativeDir = text(rows, MediaStore.MediaColumns.RELATIVE_PATH);
        if (data != null && !data.isBlank()) {
            Path path = Path.of(data).normalize();
            if (!path.startsWith(home) || path.equals(home)) {
                return null;
            }
            String relative = home.relativize(path).toString().replace('\\', '/');
            if (MediaLibrary.privateRelative(relative)) {
                return null;
            }
        }
        if (relativeDir != null && !relativeDir.isBlank()) {
            return MediaCatalog.albumId(relativeDir);
        }
        if (data == null || data.isBlank()) {
            return null;
        }
        Path path = Path.of(data).normalize();
        if (path.getParent() == null || !path.startsWith(home)) {
            return null;
        }
        return MediaCatalog.albumId(home.relativize(path.getParent()).toString());
    }

    private static int count(Context context, Filter filter) {
        try (Cursor rows = query(context, new String[] {"count(*)"}, filter.selection, filter.args, null, null, null)) {
            if (rows != null && rows.getCount() == 1 && rows.moveToFirst() && !rows.isNull(0)) {
                return rows.getInt(0);
            }
        } catch (RuntimeException ignored) {
            return -1;
        }
        return -1;
    }

    private static Filter filter(String album) {
        List<String> args = new ArrayList<>();
        args.add("1");
        args.add("3");
        if (album == null || album.isEmpty() || "all".equals(album)) {
            return new Filter(MEDIA, args.toArray(String[]::new));
        }
        List<String> buckets;
        synchronized (albumsLock) {
            List<String> stored = albumBuckets.get(album);
            buckets = stored == null ? List.of() : List.copyOf(stored);
        }
        if (!buckets.isEmpty()) {
            StringBuilder selection = new StringBuilder(MEDIA).append(" AND bucket_id IN (");
            for (int i = 0; i < buckets.size(); i++) {
                if (i > 0) {
                    selection.append(',');
                }
                selection.append('?');
                args.add(buckets.get(i));
            }
            selection.append(')');
            return new Filter(selection.toString(), args.toArray(String[]::new));
        }
        args.add(album);
        args.add(album.endsWith("/") ? album : album + "/");
        return new Filter(MEDIA + " AND (relative_path=? OR relative_path=?)", args.toArray(String[]::new));
    }

    private static Cursor query(Context context, String[] projection, String selection, String[] args, String sort, Integer limit, Integer offset) {
        try {
            return queryOnce(context, projection, selection + PENDING, args, sort, limit, offset);
        } catch (IllegalArgumentException unavailable) {
            return queryOnce(context, projection, selection, args, sort, limit, offset);
        }
    }

    private static Cursor queryOnce(Context context, String[] projection, String selection, String[] args, String sort, Integer limit, Integer offset) {
        Bundle query = new Bundle();
        query.putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection);
        query.putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args);
        if (sort != null) {
            query.putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, sort);
        }
        if (limit != null) {
            query.putInt(ContentResolver.QUERY_ARG_LIMIT, limit);
        }
        if (offset != null) {
            query.putInt(ContentResolver.QUERY_ARG_OFFSET, offset);
        }
        return context.getContentResolver().query(MediaStore.Files.getContentUri("external_primary"), projection, query, null);
    }

    static boolean canRead(Context context) {
        return MediaLibrary.Access.allows(probe(context));
    }

    static MediaLibrary.Access.Kind probe(Context context) {
        if (context == null) {
            return MediaLibrary.Access.Kind.DENIED;
        }
        int sdk = Build.VERSION.SDK_INT;
        boolean manage = sdk >= 30 && Environment.isExternalStorageManager();
        boolean images = granted(context, android.Manifest.permission.READ_MEDIA_IMAGES);
        boolean video = granted(context, android.Manifest.permission.READ_MEDIA_VIDEO);
        boolean legacy = granted(context, android.Manifest.permission.READ_EXTERNAL_STORAGE);
        return MediaLibrary.Access.classify(sdk, manage, images, video, legacy);
    }

    private static boolean granted(Context context, String permission) {
        return context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED;
    }

    private static String text(Cursor rows, String column) {
        int index = rows.getColumnIndex(column);
        if (index < 0 || rows.isNull(index)) {
            return null;
        }
        return rows.getString(index);
    }

    private static long number(Cursor rows, String column) {
        int index = rows.getColumnIndex(column);
        if (index < 0 || rows.isNull(index)) {
            return 0L;
        }
        return rows.getLong(index);
    }

    private static boolean numeric(String value) {
        if (value == null || value.isEmpty()) {
            return false;
        }
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            if (c < '0' || c > '9') {
                return false;
            }
        }
        return true;
    }

    private static byte[] thumbnail(Path file, int edge, boolean jpeg) throws IOException {
        Size size = new Size(edge, edge);
        Bitmap bitmap = "video".equals(MediaLibrary.kind(file.getFileName().toString()))
                ? ThumbnailUtils.createVideoThumbnail(file.toFile(), size, null)
                : ThumbnailUtils.createImageThumbnail(file.toFile(), size, null);
        if (bitmap == null) { return null; }
        try {
            // Keep a single thumbnail below the receipt body's limit after base64 and JSON.
            for (int quality : new int[]{82, 62, 42, 25}) {
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                if (!bitmap.compress(jpeg ? Bitmap.CompressFormat.JPEG : Bitmap.CompressFormat.PNG, quality, bytes)) { return null; }
                if (!jpeg || bytes.size() <= 40 * 1024) { return bytes.toByteArray(); }
            }
            return null;
        } finally { bitmap.recycle(); }
    }

    private static final class Counted {
        private final String name;
        private int count;
        private long bytes;

        private Counted(String name) {
            this.name = name;
        }
    }

    private static final class Filter {
        private final String selection;
        private final String[] args;

        private Filter(String selection, String[] args) {
            this.selection = selection;
            this.args = args;
        }
    }
}
