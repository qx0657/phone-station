package dev.phonestation;

import android.graphics.Bitmap;
import android.graphics.PixelFormat;
import android.hardware.display.VirtualDisplay;
import android.media.Image;
import android.media.ImageReader;
import android.media.projection.MediaProjection;
import android.os.Handler;
import android.os.HandlerThread;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/** 从已有的 MediaProjection 取一帧。不停止这次投屏，也不另要一次确认。 */
final class ProjectionFrames {
    private ProjectionFrames() {}

    static byte[] grab(MediaProjection projection, int width, int height, int dpi, String consent) {
        if (projection == null || width < 2 || height < 2 || dpi < 1) {
            return null;
        }
        ProjectionGate.onCreate(consent);
        ImageReader reader = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2);
        HandlerThread thread = new HandlerThread("projection-still-frame");
        thread.start();
        Handler handler = new Handler(thread.getLooper());
        AtomicReference<Image> held = new AtomicReference<>();
        CountDownLatch ready = new CountDownLatch(1);
        reader.setOnImageAvailableListener(images -> {
            Image image;
            try {
                image = images.acquireLatestImage();
            } catch (RuntimeException ignored) {
                return;
            }
            if (image == null) {
                return;
            }
            Image previous = held.getAndSet(image);
            if (previous != null) {
                previous.close();
            }
            ready.countDown();
        }, handler);
        VirtualDisplay display = null;
        try {
            display = projection.createVirtualDisplay("phone-station-still", width, height, dpi,
                    ScreenRoute.DISPLAY_FLAGS, reader.getSurface(), null, handler);
            if (display == null || !ready.await(3, TimeUnit.SECONDS)) {
                return null;
            }
            Image image = held.getAndSet(null);
            if (image == null) {
                return null;
            }
            try {
                return png(image, width, height);
            } finally {
                image.close();
            }
        } catch (RuntimeException | InterruptedException error) {
            if (error instanceof InterruptedException) {
                Thread.currentThread().interrupt();
            }
            return null;
        } finally {
            Image leftover = held.getAndSet(null);
            if (leftover != null) {
                leftover.close();
            }
            if (display != null) {
                try {
                    display.release();
                } catch (RuntimeException ignored) {
                }
            }
            reader.close();
            thread.quitSafely();
        }
    }

    /** 投屏已经握着虚拟屏时取一帧。只换 Surface，不再 createVirtualDisplay。 */
    static byte[] grabAttached(android.hardware.display.VirtualDisplay display, android.view.Surface restore, int width, int height) {
        if (display == null || restore == null || width < 2 || height < 2) {
            return null;
        }
        ImageReader reader = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2);
        HandlerThread thread = new HandlerThread("projection-attached-frame");
        thread.start();
        Handler handler = new Handler(thread.getLooper());
        AtomicReference<Image> held = new AtomicReference<>();
        CountDownLatch ready = new CountDownLatch(1);
        reader.setOnImageAvailableListener(images -> {
            Image image;
            try {
                image = images.acquireLatestImage();
            } catch (RuntimeException ignored) {
                return;
            }
            if (image == null) {
                return;
            }
            Image previous = held.getAndSet(image);
            if (previous != null) {
                previous.close();
            }
            ready.countDown();
        }, handler);
        try {
            display.setSurface(reader.getSurface());
            if (!ready.await(3, TimeUnit.SECONDS)) {
                return null;
            }
            Image image = held.getAndSet(null);
            if (image == null) {
                return null;
            }
            try {
                return png(image, width, height);
            } finally {
                image.close();
            }
        } catch (RuntimeException | InterruptedException error) {
            if (error instanceof InterruptedException) {
                Thread.currentThread().interrupt();
            }
            return null;
        } finally {
            Image leftover = held.getAndSet(null);
            if (leftover != null) {
                leftover.close();
            }
            try {
                display.setSurface(restore);
            } catch (RuntimeException ignored) {
            }
            reader.close();
            thread.quitSafely();
        }
    }

    private static byte[] png(Image image, int width, int height) {
        Image.Plane[] planes = image.getPlanes();
        if (planes.length == 0 || planes[0].getBuffer() == null) {
            return null;
        }
        ByteBuffer buffer = planes[0].getBuffer();
        int pixelStride = planes[0].getPixelStride();
        int rowStride = planes[0].getRowStride();
        if (pixelStride < 4 || rowStride < width * pixelStride) {
            return null;
        }
        int[] pixels = new int[width * height];
        for (int y = 0; y < height; y++) {
            int row = y * rowStride;
            for (int x = 0; x < width; x++) {
                int index = row + x * pixelStride;
                int red = buffer.get(index) & 0xff;
                int green = buffer.get(index + 1) & 0xff;
                int blue = buffer.get(index + 2) & 0xff;
                int alpha = buffer.get(index + 3) & 0xff;
                pixels[y * width + x] = (alpha << 24) | (red << 16) | (green << 8) | blue;
            }
        }
        Bitmap bitmap = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888);
        try {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) {
                return null;
            }
            byte[] encoded = out.toByteArray();
            if (encoded.length < 8 || encoded.length > ScreenCapture.LIMIT) {
                return null;
            }
            return encoded;
        } finally {
            bitmap.recycle();
        }
    }
}
