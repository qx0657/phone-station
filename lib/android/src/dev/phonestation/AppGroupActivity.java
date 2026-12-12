package dev.phonestation;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.graphics.drawable.Icon;
import android.os.Bundle;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

/** A pinned group opens its chooser. Only a tap on a currently launchable app starts it. */
public final class AppGroupActivity extends Activity {
    static String pin(Context context, String title, List<String> names) {
        ShortcutManager manager = context.getSystemService(ShortcutManager.class);
        if (manager == null || !manager.isRequestPinShortcutSupported()) { throw new FileFailure("桌面不支持固定快捷方式"); }
        for (String name : names) {
            if (context.getPackageManager().getLaunchIntentForPackage(name) == null) {
                throw new FileFailure("分组中有应用没有桌面入口");
            }
        }
        Intent target = new Intent(context, AppGroupActivity.class).setAction(Intent.ACTION_VIEW)
                .putExtra("title", title).putExtra("packages", names.toArray(new String[0]));
        String id = "group-" + UUID.nameUUIDFromBytes(title.getBytes(StandardCharsets.UTF_8));
        ShortcutInfo group = new ShortcutInfo.Builder(context, id).setShortLabel(title)
                .setIcon(Icon.createWithResource(context, R.mipmap.ic_launcher)).setIntent(target).build();
        for (ShortcutInfo shortcut : manager.getPinnedShortcuts()) {
            if (id.equals(shortcut.getId())) {
                if (manager.updateShortcuts(List.of(group))) { return "updated"; }
                throw new FileFailure("更新桌面入口失败");
            }
        }
        if (!manager.requestPinShortcut(group, null)) { throw new FileFailure("桌面未接受固定请求"); }
        return "requested";
    }

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        String title = getIntent().getStringExtra("title");
        String[] names = getIntent().getStringArrayExtra("packages");
        if (names == null || names.length > 32 || title == null || title.length() > 40) { finish(); return; }
        PackageManager pm = getPackageManager();
        List<String> labels = new ArrayList<>();
        List<Intent> intents = new ArrayList<>();
        for (String name : names) {
            if (name == null) { continue; }
            Intent launch = pm.getLaunchIntentForPackage(name);
            if (launch == null) { continue; }
            try {
                labels.add(pm.getApplicationLabel(pm.getApplicationInfo(name, 0)).toString());
                intents.add(launch);
            } catch (PackageManager.NameNotFoundException removed) { }
        }
        AlertDialog.Builder chooser = new AlertDialog.Builder(this).setTitle(title)
                .setNegativeButton(android.R.string.cancel, (dialog, which) -> finish());
        if (intents.isEmpty()) { chooser.setMessage(StationText.translate("分组中的应用已移除或停用")); }
        else {
            chooser.setItems(labels.toArray(new String[0]), (dialog, which) -> {
                try { startActivity(intents.get(which)); }
                catch (android.content.ActivityNotFoundException ignored) { }
                finish();
            });
        }
        chooser.setOnDismissListener(dialog -> finish()).show();
    }
}
