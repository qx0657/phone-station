package dev.phonestation;

import android.app.usage.UsageStats;
import android.app.usage.UsageStatsManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.net.Uri;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** 名单和图标按包名与版本缓存在本应用缓存目录。冻结状态每次从系统重读。 */
final class AppCatalogHost {
    private static final long USAGE_FRESH_MS = 5L * 60 * 1000;
    private static volatile String cachedHome = "";
    private static volatile long cachedHomeAt;

    private AppCatalogHost() {}

    static void install(Context context) {
        AppCatalog.source = new AppCatalog.Source() {
            @Override public List<AppCatalog.Row> list(boolean icons, List<String> names) {
                return AppCatalogHost.list(context, icons, names);
            }

            @Override public String selfPackage() {
                return context.getPackageName();
            }

            @Override public boolean launcher(String packageName) {
                return packageName != null && packageName.equals(homePackage(context));
            }

            @Override public String pin(String title, List<String> names) {
                return AppGroupActivity.pin(context, title, names);
            }

            @Override public void open(String packageName) {
                PackageManager packages = context.getPackageManager();
                Intent launch = packages.getLaunchIntentForPackage(packageName);
                if (launch == null) {
                    throw new FileFailure("这个应用没有可以打开的入口");
                }
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                try {
                    context.startActivity(launch);
                } catch (RuntimeException error) {
                    throw new FileFailure("打不开这个应用");
                }
            }

            @Override public void requestUninstall(String packageName) {
                Intent intent = new Intent(Intent.ACTION_DELETE, Uri.parse("package:" + packageName));
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                context.startActivity(intent);
            }

            @Override public void uninstall(String packageName) {
                check(ShizukuShell.execute(context, new ShellRequest("pm uninstall --user 0 " + packageName, 20_000, 8192)));
            }

            @Override public void uninstallUpdates(String packageName) {
                check(ShizukuShell.execute(context, new ShellRequest("pm uninstall-system-updates " + packageName, 20_000, 8192)));
            }

            @Override public void setEnabled(String packageName, boolean enabled) {
                String command = enabled
                        ? "pm enable --user 0 " + packageName
                        : "pm disable-user --user 0 " + packageName;
                check(ShizukuShell.execute(context, new ShellRequest(command, 20_000, 8192)));
            }

            @Override public void forceStop(String packageName) {
                check(ShizukuShell.execute(context, new ShellRequest("am force-stop --user 0 " + packageName, 20_000, 8192)));
            }

            @Override public void clearData(String packageName) {
                check(ShizukuShell.execute(context, new ShellRequest("pm clear --user 0 " + packageName, 20_000, 8192)));
            }
        };
    }

    private static List<AppCatalog.Row> list(Context context, boolean icons, List<String> names) {
        synchronized (AppCatalogHost.class) {
            PackageManager packages = context.getPackageManager();
            List<PackageInfo> installed = new ArrayList<>();
            if (names == null || names.isEmpty()) {
                installed.addAll(packages.getInstalledPackages(0));
            } else {
                for (String name : names) {
                    try { installed.add(packages.getPackageInfo(name, 0)); }
                    catch (PackageManager.NameNotFoundException removed) { }
                }
            }
            File cache = new File(context.getCacheDir(), "app-rows.json");
            Json stored = read(cache);
            Json storedApps = stored != null && stored.get("apps") != null && stored.get("apps").isObject() ? stored.get("apps") : Json.obj();
            long now = System.currentTimeMillis();
            long usageAt = number(stored, "usageAt");
            boolean full = names == null || names.isEmpty();
            Map<String, Long> used = new HashMap<>();
            boolean usageFresh = full && now - usageAt < USAGE_FRESH_MS && stored != null && stored.get("usage") != null && stored.get("usage").isObject();
            if (usageFresh) {
                Json usage = stored.get("usage");
                for (String key : usage.keys()) {
                    Json value = usage.get(key);
                    if (value != null && value.isInteger()) { used.put(key, value.longValue()); }
                }
            } else if (full) {
                used.putAll(usage(context));
                usageAt = now;
            }
            Json nextApps = Json.obj();
            Json nextUsage = Json.obj();
            for (Map.Entry<String, Long> entry : used.entrySet()) {
                if (entry.getValue() != null && entry.getValue() > 0) { nextUsage.put(entry.getKey(), entry.getValue()); }
            }
            boolean dirty = !usageFresh && full;
            Set<String> seen = new HashSet<>();
            List<AppCatalog.Row> rows = new ArrayList<>();
            for (PackageInfo info : installed) {
                ApplicationInfo app = info.applicationInfo;
                if (app == null || info.packageName == null) { continue; }
                seen.add(info.packageName);
                long version = info.getLongVersionCode();
                boolean system = (app.flags & ApplicationInfo.FLAG_SYSTEM) != 0;
                boolean updated = (app.flags & ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0;
                Json cached = storedApps.get(info.packageName);
                String label;
                long bytes;
                if (cached != null && cached.isObject() && number(cached, "version") == version && cached.get("label") != null && cached.get("label").isString()) {
                    label = cached.get("label").string();
                    bytes = number(cached, "bytes");
                    if (bytes == 0 && !cached.has("bytes")) { bytes = -1; }
                } else {
                    label = String.valueOf(app.loadLabel(packages));
                    bytes = length(app.sourceDir);
                    dirty = true;
                }
                nextApps.put(info.packageName, Json.obj().put("version", version).put("label", label).put("bytes", bytes).put("system", system).put("updated", updated));
                long lastUsed = full ? used.getOrDefault(info.packageName, -1L) : -1L;
                String icon = icons ? icon(context, packages, app, version) : null;
                rows.add(new AppCatalog.Row(info.packageName, label, system, bytes, lastUsed, icon, app.enabled, version, updated));
            }
            if (full && storedApps.keys().size() != seen.size()) { dirty = true; }
            if (full && dirty) {
                try {
                    Json body = Json.obj().put("usageAt", usageAt).put("usage", nextUsage).put("apps", nextApps);
                    Files.createDirectories(cache.getParentFile().toPath());
                    Path temp = cache.toPath().resolveSibling("app-rows.tmp");
                    Files.write(temp, body.emit().getBytes(StandardCharsets.UTF_8));
                    Files.move(temp, cache.toPath(), StandardCopyOption.REPLACE_EXISTING);
                } catch (Exception ignored) { }
            }
            return rows;
        }
    }

    private static String homePackage(Context context) {
        long now = System.currentTimeMillis();
        if (now - cachedHomeAt < 60_000) { return cachedHome; }
        Intent home = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
        ResolveInfo info = context.getPackageManager().resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY);
        String name = "";
        if (info != null && info.activityInfo != null && info.activityInfo.packageName != null) {
            name = info.activityInfo.packageName;
        }
        cachedHome = name;
        cachedHomeAt = now;
        return name;
    }

    private static void check(Json result) {
        Json exit = result == null ? null : result.get("exitCode");
        if (exit != null && !exit.isNull() && exit.isInteger() && exit.longValue() == 0) { return; }
        String detail = firstLine(result, "stderr");
        if (detail.isEmpty()) { detail = firstLine(result, "stdout"); }
        throw new FileFailure(detail.isEmpty() ? "手机未确认操作成功，请刷新应用列表" : detail);
    }

    private static String firstLine(Json result, String key) {
        if (result == null || result.get(key) == null || result.get(key).isNull() || !result.get(key).isString()) { return ""; }
        String text = result.get(key).string().trim();
        int newline = text.indexOf('\n');
        if (newline >= 0) { text = text.substring(0, newline).trim(); }
        return text.length() > 180 ? text.substring(0, 180) : text;
    }

    private static Map<String, Long> usage(Context context) {
        Map<String, Long> used = new HashMap<>();
        UsageStatsManager usage = context.getSystemService(UsageStatsManager.class);
        if (usage == null) { return used; }
        try {
            long now = System.currentTimeMillis();
            List<UsageStats> stats = usage.queryUsageStats(UsageStatsManager.INTERVAL_BEST, now - 30L * 24 * 3600 * 1000, now);
            if (stats == null) { return used; }
            for (UsageStats stat : stats) {
                if (stat.getLastTimeUsed() > 0) { used.put(stat.getPackageName(), stat.getLastTimeUsed()); }
            }
        } catch (SecurityException denied) {
            return new HashMap<>();
        }
        return used;
    }

    private static String icon(Context context, PackageManager packages, ApplicationInfo app, long version) {
        File file = new File(new File(context.getCacheDir(), "app-icons"), app.packageName + "-" + version + ".png");
        try {
            if (file.isFile() && file.length() > 0 && file.length() < 200_000) {
                return Base64.getEncoder().encodeToString(Files.readAllBytes(file.toPath()));
            }
        } catch (Exception ignored) { }
        Drawable drawable = app.loadIcon(packages);
        if (drawable == null) { return null; }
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
        byte[] png = bytes.toByteArray();
        try {
            Files.createDirectories(file.getParentFile().toPath());
            Files.write(file.toPath(), png);
        } catch (Exception ignored) { }
        return Base64.getEncoder().encodeToString(png);
    }

    private static Json read(File file) {
        try {
            if (!file.isFile() || file.length() > 2_000_000) { return null; }
            return Json.parse(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8));
        } catch (Exception ignored) {
            return null;
        }
    }

    private static long number(Json object, String key) {
        if (object == null || object.get(key) == null || !object.get(key).isInteger()) { return 0; }
        return object.get(key).longValue();
    }

    private static long length(String path) {
        if (path == null) { return -1; }
        File apk = new File(path);
        return apk.isFile() ? apk.length() : -1;
    }
}
