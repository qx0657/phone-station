package dev.phonestation;

import android.content.Context;

import java.nio.file.Path;
import java.util.List;

/** 进程起来时接上。不弹授权，也不启动 Shizuku。 */
final class ShizukuDirectory {
    private ShizukuDirectory() {}

    static void install(Context context) {
        Context app = context.getApplicationContext();
        DirectorySpeed.source = new DirectorySpeed.Source() {
            @Override public List<DirectoryListing.Item> list(Path directory) {
                return ShizukuShell.tryList(app, directory);
            }
        };
    }
}
