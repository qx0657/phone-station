package dev.phonestation;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.drawable.Drawable;

import java.util.List;

/** 圆角方块里排分组应用图标，最多 9 个。格子位置由 AppFolderLayout 决定。 */
final class AppFolderIcon {
    private AppFolderIcon() {}

    static Bitmap draw(List<Drawable> icons) {
        int box = 192;
        int count = icons == null ? 0 : Math.min(icons.size(), 9);
        Bitmap bitmap = Bitmap.createBitmap(box, box, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setColor(0xFF2C3038);
        float radius = box * 0.22f;
        canvas.drawRoundRect(0, 0, box, box, radius, radius, paint);
        if (count == 0) {
            return bitmap;
        }
        for (AppFolderLayout.Cell cell : AppFolderLayout.preview(count, box)) {
            int inset = Math.max(1, cell.size / 14);
            int left = cell.left + inset;
            int top = cell.top + inset;
            int size = Math.max(1, cell.size - inset * 2);
            Drawable icon = icons.get(cell.index);
            if (icon == null) {
                paint.setColor(0xFF8E939E);
                float corner = size * 0.22f;
                canvas.drawRoundRect(left, top, left + size, top + size, corner, corner, paint);
                continue;
            }
            Bitmap piece = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
            Canvas scaled = new Canvas(piece);
            icon.setBounds(0, 0, size, size);
            icon.draw(scaled);
            canvas.drawBitmap(piece, left, top, null);
            piece.recycle();
        }
        return bitmap;
    }
}
