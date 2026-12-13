package dev.phonestation;

import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.graphics.Bitmap;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import android.net.Uri;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import java.util.UUID;

/** 把一组固定到桌面：已有的只更新，新的逐个请求，并用现有 shell 身份点确认窗里的添加。 */
final class AppPinSession {
    static final String DUMP = "/data/local/tmp/phonestation-pin-ui.xml";

    private final Context context;
    private final List<String> attempts = new ArrayList<>();

    private AppPinSession(Context context) {
        this.context = context;
    }

    static Json pin(Context context, String title, List<String> names) {
        return new AppPinSession(context).place(title, names);
    }

    private Json place(String title, List<String> names) {
        ShortcutManager manager = context.getSystemService(ShortcutManager.class);
        if (manager == null || !manager.isRequestPinShortcutSupported()) {
            throw new FileFailure("桌面不支持固定快捷方式");
        }
        PackageManager packages = context.getPackageManager();
        List<Drawable> icons = new ArrayList<>();
        for (String name : names) {
            if (packages.getLaunchIntentForPackage(name) == null) {
                throw new FileFailure("分组中有应用没有桌面入口");
            }
            try {
                icons.add(packages.getApplicationIcon(name));
            } catch (PackageManager.NameNotFoundException removed) {
                icons.add(null);
            }
        }
        Bitmap preview = AppFolderIcon.draw(icons);
        boolean recycled = false;
        try {
            Intent target = new Intent(context, AppGroupActivity.class).setAction(Intent.ACTION_VIEW)
                    .addCategory(Intent.CATEGORY_DEFAULT)
                    .setData(Uri.parse(AppFolderLink.data(title, names)))
                    .putExtra("title", title).putExtra("packages", names.toArray(new String[0]));
            String id = "group-" + UUID.nameUUIDFromBytes(title.getBytes(StandardCharsets.UTF_8));
            ShortcutInfo group = new ShortcutInfo.Builder(context, id).setShortLabel(title).setLongLabel(title)
                    .setIcon(Icon.createWithBitmap(preview)).setIntent(target).build();
            preview.recycle();
            recycled = true;
            Json status = shellStatus();
            boolean available = status != null && status.get("available") != null && status.get("available").boolValue();
            String identity = status == null || status.get("identity") == null || !status.get("identity").isString()
                    ? "" : status.get("identity").string();
            AppPinSteps.Result result = AppPinScript.run(new AppPinScript.Actions() {
                @Override public boolean alreadyPinned() {
                    return contains(manager, id);
                }

                @Override public void update() {
                    if (!manager.updateShortcuts(List.of(group))) {
                        throw new FileFailure("更新桌面入口失败");
                    }
                }

                @Override public boolean shell() {
                    return available;
                }

                @Override public boolean probeAsShell() {
                    if (AppPinSilent.useProbes(identity)) {
                        return true;
                    }
                    attempts.add(limit("Shizuku 不是 shell，不用 root 写荣耀桌面"));
                    return false;
                }

                @Override public boolean probe() {
                    for (String command : AppPinSilent.commands()) {
                        if (!AppPinSilent.allowed(command)) {
                            continue;
                        }
                        attempts.add(limit(AppPinSilent.note(command, AppPinSession.this.shell(command, 8_000))));
                    }
                    return contains(manager, id);
                }

                @Override public void request() {
                    if (!manager.requestPinShortcut(group, null)) {
                        throw new FileFailure("桌面未接受固定请求");
                    }
                }

                @Override public boolean click() {
                    return tapAdd();
                }

                @Override public AppPinScript.Wait afterTap() {
                    boolean pinned = AppPinWait.until(System.currentTimeMillis() + AppPinWait.LIMIT_MS,
                            AppPinWait.system(), () -> contains(manager, id));
                    if (pinned) {
                        return new AppPinScript.Wait(true, false);
                    }
                    String xml = dump();
                    boolean dialogGone = xml.contains("<hierarchy") && PinConfirm.find(xml) == null;
                    return new AppPinScript.Wait(false, dialogGone);
                }
            });
            Json notes = Json.arr();
            for (String note : attempts) {
                notes.add(Json.str(note));
            }
            return Json.obj().put("state", result.state).put("proceed", result.proceed)
                    .put("clicked", result.clicked).put("attempts", notes);
        } finally {
            if (!recycled) {
                preview.recycle();
            }
            shell("rm -f " + DUMP, 8_000);
        }
    }

    private boolean tapAdd() {
        long start = System.currentTimeMillis();
        for (int attempt = 0; attempt < 2; attempt++) {
            PinConfirm.Bounds bounds = PinConfirm.find(dump());
            if (bounds != null) {
                String output = shell("input tap " + bounds.centerX() + " " + bounds.centerY(), 8_000);
                return !failed(output);
            }
            if (attempt == 0 && System.currentTimeMillis() - start < AppPinWait.LIMIT_MS) {
                long remain = AppPinWait.LIMIT_MS - (System.currentTimeMillis() - start);
                AppPinWait.system().sleep(Math.min(400, Math.max(0, remain)));
                continue;
            }
            break;
        }
        return false;
    }

    private String dump() {
        shell("rm -f " + DUMP, 8_000);
        shell("uiautomator dump " + DUMP, 12_000);
        ByteArrayOutputStream raw = new ByteArrayOutputStream();
        for (int index = 0; index < 60 && raw.size() < 2_000_000; index++) {
            String encoded = shell("dd if=" + DUMP + " bs=36000 skip=" + index + " count=1 | base64", 8_000);
            byte[] part;
            try {
                part = Base64.getMimeDecoder().decode(encoded.replaceAll("\\s", ""));
            } catch (IllegalArgumentException invalid) {
                return "";
            }
            if (part.length == 0) {
                break;
            }
            raw.write(part, 0, part.length);
            if (part.length < 36000) {
                break;
            }
        }
        return new String(raw.toByteArray(), StandardCharsets.UTF_8);
    }

    private Json shellStatus() {
        try {
            return ShizukuShell.status(context);
        } catch (RuntimeException stopped) {
            return null;
        }
    }

    private String shell(String command, int timeoutMs) {
        try {
            Json result = ShizukuShell.execute(context, new ShellRequest(command, timeoutMs, 65536));
            String stdout = text(result.get("stdout"));
            String stderr = text(result.get("stderr"));
            Json code = result.get("exitCode");
            boolean ok = code != null && code.isInteger() && code.longValue() == 0;
            if (ok) {
                return stdout;
            }
            return stdout.isEmpty() ? stderr : stdout;
        } catch (RuntimeException error) {
            return error.getMessage() == null ? "" : error.getMessage();
        }
    }

    private static boolean contains(ShortcutManager manager, String id) {
        for (ShortcutInfo shortcut : manager.getPinnedShortcuts()) {
            if (id.equals(shortcut.getId())) {
                return true;
            }
        }
        return false;
    }

    private static String text(Json value) {
        return value != null && value.isString() ? value.string() : "";
    }

    private static String limit(String note) {
        String flat = note == null ? "" : note.replace('\n', ' ').trim();
        return flat.length() <= 120 ? flat : flat.substring(0, 120);
    }

    private static boolean failed(String output) {
        String body = output == null ? "" : output;
        return body.contains("Exception") || body.contains("Permission Denial") || body.contains("Error")
                || body.contains("denied") || body.contains("失败");
    }
}
