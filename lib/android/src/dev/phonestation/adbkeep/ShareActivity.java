package dev.phonestation.adbkeep;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.widget.Toast;

import java.io.InputStream;

/** 系统分享。按已知长度经已连接的链路送给 Mac，不把整份文件放进内存。不申请存储或相机权限。 */
public final class ShareActivity extends Activity {
    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        String message = "没有送上链路。";
        try {
            Uri uri = stream(getIntent());
            long size = size(uri);
            if (uri == null || size < 0 || size > Integer.MAX_VALUE) {
                message = "这份文件的大小还不知道，还没有送上链路。";
            } else {
                try (InputStream input = getContentResolver().openInputStream(uri)) {
                    if (input != null && FileMcpService.offerToMac(
                            SharePaths.shareLeaf(displayName(uri), uri.getLastPathSegment()), input, (int) size)) {
                        message = "已送到 Mac。";
                    } else {
                        message = "电脑还没连上，文件还没有送上链路。";
                    }
                }
            }
        } catch (Exception ignored) {
            message = "没有送上链路。";
        }
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show();
        finish();
    }

    private long size(Uri uri) {
        if (uri == null) {
            return -1;
        }
        try (android.database.Cursor cursor = getContentResolver().query(
                uri, new String[] {android.provider.OpenableColumns.SIZE}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int index = cursor.getColumnIndex(android.provider.OpenableColumns.SIZE);
                if (index >= 0 && !cursor.isNull(index)) {
                    return cursor.getLong(index);
                }
            }
        } catch (RuntimeException ignored) {
            return -1;
        }
        return -1;
    }

    private static Uri stream(Intent intent) {
        if (intent == null) {
            return null;
        }
        if (Build.VERSION.SDK_INT >= 33) {
            return intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri.class);
        }
        return intent.getParcelableExtra(Intent.EXTRA_STREAM);
    }

    private String displayName(Uri uri) {
        if (uri == null) {
            return null;
        }
        try (android.database.Cursor cursor = getContentResolver().query(
                uri, new String[] {android.provider.OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int index = cursor.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME);
                if (index >= 0) {
                    return cursor.getString(index);
                }
            }
        } catch (RuntimeException ignored) {
            return null;
        }
        return null;
    }
}
