package dev.phonestation.adbkeep;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;

import java.io.ByteArrayOutputStream;
import java.nio.file.Path;

/** 手机上把照片压成 PNG。解不了时交给调用方的抽样图，不读取 Android/data。 */
final class MediaThumbnailHost {
    private MediaThumbnailHost() {}

    static void install() {
        MediaLibrary.thumbnailer = file -> png(file);
    }

    private static byte[] png(Path file) {
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(file.toString(), bounds);
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            return null;
        }
        int largest = Math.max(bounds.outWidth, bounds.outHeight);
        BitmapFactory.Options sample = new BitmapFactory.Options();
        sample.inSampleSize = 1;
        while (largest / sample.inSampleSize > MediaLibrary.MAX_EDGE * 2) {
            sample.inSampleSize *= 2;
        }
        Bitmap decoded = BitmapFactory.decodeFile(file.toString(), sample);
        if (decoded == null) {
            return null;
        }
        int width = decoded.getWidth();
        int height = decoded.getHeight();
        float scale = Math.min(1f, MediaLibrary.MAX_EDGE / (float) Math.max(width, height));
        Bitmap output = scale >= 1f ? decoded : Bitmap.createScaledBitmap(decoded, Math.max(1, Math.round(width * scale)),
                Math.max(1, Math.round(height * scale)), true);
        try {
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            if (!output.compress(Bitmap.CompressFormat.PNG, 100, bytes)) {
                return null;
            }
            return bytes.toByteArray();
        } finally {
            if (output != decoded) {
                output.recycle();
            }
            decoded.recycle();
        }
    }
}
