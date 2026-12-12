package dev.phonestation;

import android.app.usage.UsageStats;
import android.app.usage.UsageStatsManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.net.Uri;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** 系统应用只读。标准模式只拉起系统卸载确认。增强模式才经 Shizuku 静默卸载或停用。 */
final class AppCatalogHost {
    private AppCatalogHost() {}

    static void install(Context context) {
        AppCatalog.source = new AppCatalog.Source() {
            @Override public List<AppCatalog.Row> list(boolean icons, List<String> names) {
                PackageManager packages = context.getPackageManager();
                Map<String, Long> used = names.isEmpty() ? usage(context) : Map.of();
                List<AppCatalog.Row> rows = new ArrayList<>();
                List<ApplicationInfo> installed;
                if (names.isEmpty()) {
                    installed = packages.getInstalledApplications(0);
                } else {
                    installed = new ArrayList<>();
                    for (String name : names) {
                        try { installed.add(packages.getApplicationInfo(name, 0)); }
                        catch (PackageManager.NameNotFoundException removed) { }
                    }
                }
                for (ApplicationInfo info : installed) {
                    boolean system = (info.flags & ApplicationInfo.FLAG_SYSTEM) != 0;
                    long bytes = -1;
                    if (info.sourceDir != null) {
                        File apk = new File(info.sourceDir);
                        if (apk.isFile()) {
                            bytes = apk.length();
                        }
                    }
                    long lastUsed = used.getOrDefault(info.packageName, -1L);
                    rows.add(new AppCatalog.Row(info.packageName, String.valueOf(info.loadLabel(packages)), system, bytes, lastUsed, icons ? icon(info.loadIcon(packages)) : null, info.enabled));
                }
                return rows;
            }

            @Override public String pin(String title, List<String> names) {
                return AppGroupActivity.pin(context, title, names);
            }

            @Override public void requestUninstall(String packageName) {
                Intent intent = new Intent(Intent.ACTION_DELETE, Uri.parse("package:" + packageName));
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                context.startActivity(intent);
            }

            @Override public void uninstall(String packageName) {
                check(ShizukuShell.execute(context, new ShellRequest("pm uninstall --user 0 " + packageName, 20_000, 8192)));
            }

            @Override public void setEnabled(String packageName, boolean enabled) {
                String command = enabled
                        ? "pm enable --user 0 " + packageName
                        : "pm disable-user --user 0 " + packageName;
                check(ShizukuShell.execute(context, new ShellRequest(command, 20_000, 8192)));
            }
        };
    }

    private static void check(Json result) {
        Json exit = result.get("exitCode");
        if (exit == null || exit.isNull() || exit.longValue() != 0) {
            throw new FileFailure("手机未确认操作成功，请刷新应用列表");
        }
    }

    private static Map<String, Long> usage(Context context) {
        Map<String, Long> used = new HashMap<>();
        UsageStatsManager usage = context.getSystemService(UsageStatsManager.class);
        if (usage == null) {
            return used;
        }
        try {
            long now = System.currentTimeMillis();
            List<UsageStats> stats = usage.queryUsageStats(UsageStatsManager.INTERVAL_BEST, now - 30L * 24 * 3600 * 1000, now);
            if (stats == null) {
                return used;
            }
            for (UsageStats stat : stats) {
                if (stat.getLastTimeUsed() > 0) {
                    used.put(stat.getPackageName(), stat.getLastTimeUsed());
                }
            }
        } catch (SecurityException denied) {
            return new HashMap<>();
        }
        return used;
    }

    private static String icon(Drawable drawable) {
        if (drawable == null) {
            return null;
        }
        Bitmap bitmap = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        drawable.setBounds(0, 0, 48, 48);
        drawable.draw(canvas);
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, bytes)) {
            bitmap.recycle();
            return null;
        }
        bitmap.recycle();
        return Base64.getEncoder().encodeToString(bytes.toByteArray());
    }
}
