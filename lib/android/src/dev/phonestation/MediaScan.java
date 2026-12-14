package dev.phonestation;

import android.content.Context;
import android.media.MediaScannerConnection;

import java.util.List;

/** 把变更过的路径交给系统媒体库。扫描是异步的，这一步只负责提交。 */
final class MediaScan implements FileOps.MediaNotice {
    private static final MediaLibrary.Notices NOTICES = new MediaLibrary.Notices();
    private final Context context;

    MediaScan(Context context) {
        this.context = context.getApplicationContext();
    }

    @Override
    public void changed(List<String> paths) {
        NOTICES.changed(paths, (list, done) -> {
            String[] files = new String[list.size()];
            for (int i = 0; i < list.size(); i++) {
                files[i] = list.get(i);
            }
            MediaScannerConnection.scanFile(context, files, null, (path, uri) -> done.settle(uri != null));
        }, MediaLibrary::dropSnapshot);
    }
}
