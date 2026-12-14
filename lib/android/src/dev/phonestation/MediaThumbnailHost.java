package dev.phonestation;

import android.content.ContentUris;
import android.content.Context;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.media.ThumbnailUtils;
import android.net.Uri;
import android.provider.MediaStore;
import android.util.Size;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.file.Path;

/** Use Android's public gallery index and oriented thumbnails, including the first video frame. */
final class MediaThumbnailHost {
    private MediaThumbnailHost() {}

    static void install(Context context) {
        MediaLibrary.index = home -> collect(context, home);
        MediaLibrary.thumbnailer = path -> thumbnail(path, MediaLibrary.MAX_EDGE, false);
        MediaLibrary.jpegThumbnailer = path -> thumbnail(path, 384, true);
        MediaLibrary.installPageSources(path -> cachedThumbnail(context, path), path -> thumbnail(path, 384, true));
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

    private static MediaLibrary.Scan collect(Context context, Path home) {
        try {
            return readIndex(context, home, true);
        } catch (RuntimeException missingDuration) {
            try {
                return readIndex(context, home, false);
            } catch (RuntimeException unavailable) {
                return null; // Older providers can still use the shared-storage directory reader.
            }
        }
    }

    private static MediaLibrary.Scan readIndex(Context context, Path home, boolean withDuration) {
        String[] columns = withDuration
                ? new String[] {"_data", "_size", "date_modified", MediaStore.MediaColumns.DURATION}
                : new String[] {"_data", "_size", "date_modified"};
        String where = "media_type IN (?,?) AND is_pending=0";
        try (Cursor rows = context.getContentResolver().query(MediaStore.Files.getContentUri("external_primary"),
                columns, where, new String[]{"1", "3"}, "date_modified DESC, _id DESC")) {
            if (rows == null) { return null; }
            MediaLibrary.Scan scan = new MediaLibrary.Scan();
            while (rows.moveToNext()) {
                if (rows.isNull(0)) { continue; }
                Path path = Path.of(rows.getString(0)).normalize();
                if (!path.startsWith(home) || path.equals(home)) { continue; }
                String relative = home.relativize(path).toString();
                String kind = MediaLibrary.kind(path.getFileName().toString());
                if (kind == null || MediaLibrary.privateRelative(relative)) { continue; }
                long duration = 0;
                if (withDuration && !rows.isNull(3)) { duration = Math.max(0L, rows.getLong(3)); }
                String album = path.getParent() == null ? "" : home.relativize(path.getParent()).toString();
                scan.items.add(new MediaLibrary.Item(path, kind, rows.getLong(1), rows.getLong(2) * 1000L, album, duration));
                if (scan.items.size() == MediaLibrary.MAX_VISITS) {
                    scan.truncated = rows.moveToNext();
                    break;
                }
            }
            return scan;
        }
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
}
