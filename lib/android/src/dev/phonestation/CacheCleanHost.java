package dev.phonestation;

import android.app.AppOpsManager;
import android.app.usage.StorageStatsManager;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Process;

import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;

/** Preview package-level cache statistics. Only the package manager removes another app's cache. */
final class CacheCleanHost {
    private static final Pattern PACKAGE = Pattern.compile("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+");
    private CacheCleanHost() {}

    static void install(Context context) {
        StorageClean.host = new StorageClean.Host() {
            @Override public boolean shizukuReady() {
                return ShizukuShell.status(context).get("available").boolValue();
            }

            @Override public List<StorageClean.Extra> extras() {
                StorageStatsManager stats = context.getSystemService(StorageStatsManager.class);
                AppOpsManager ops = context.getSystemService(AppOpsManager.class);
                if (stats == null || ops == null || ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS,
                        Process.myUid(), context.getPackageName()) != AppOpsManager.MODE_ALLOWED) {
                    throw new FileFailure("授权使用情况访问后可查看其他应用缓存");
                }
                List<StorageClean.Extra> found = new ArrayList<>();
                for (ApplicationInfo app : context.getPackageManager().getInstalledApplications(0)) {
                    if (app.packageName.equals(context.getPackageName())) { continue; }
                    try {
                        long bytes = stats.queryStatsForPackage(app.storageUuid, app.packageName, Process.myUserHandle()).getCacheBytes();
                        if (bytes > 0) { found.add(new StorageClean.Extra(app.packageName, bytes)); }
                    } catch (PackageManager.NameNotFoundException | IOException ignored) { }
                }
                return found;
            }

            @Override public void clear(String packageName) {
                if (!PACKAGE.matcher(packageName).matches()) { throw new FileFailure("应用名无效"); }
                String command = "pm help | grep -F -- '--cache-only' >/dev/null && pm clear --cache-only --user current " + packageName;
                Json result = ShizukuShell.execute(context, new ShellRequest(command, 20_000, 4096));
                Json status = result.get("exitCode");
                if (status == null || status.isNull() || status.longValue() != 0 ||
                        result.get("stdout") == null || !"Success".equals(result.get("stdout").string().trim())) {
                    throw new FileFailure("系统未确认缓存已清理");
                }
            }
        };
    }
}
