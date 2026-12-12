package dev.phonestation;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.Icon;
import android.os.Build;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

/** 桌面分组：预览图标，点开后只出悬浮文件夹，不进入应用页。 */
public final class AppGroupActivity extends Activity {
    static String pin(Context context, String title, List<String> names) {
        ShortcutManager manager = context.getSystemService(ShortcutManager.class);
        if (manager == null || !manager.isRequestPinShortcutSupported()) { throw new FileFailure("桌面不支持固定快捷方式"); }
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
        // 荣耀桌面固定快捷方式时会丢掉 extras，成员只能放在 data 里。
        Intent target = new Intent(context, AppGroupActivity.class).setAction(Intent.ACTION_VIEW)
                .addCategory(Intent.CATEGORY_DEFAULT)
                .setData(Uri.parse(AppFolderLink.data(title, names)))
                .putExtra("title", title).putExtra("packages", names.toArray(new String[0]));
        String id = "group-" + UUID.nameUUIDFromBytes(title.getBytes(StandardCharsets.UTF_8));
        ShortcutInfo group = new ShortcutInfo.Builder(context, id).setShortLabel(title).setLongLabel(title)
                .setIcon(Icon.createWithBitmap(preview)).setIntent(target).build();
        preview.recycle();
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
        show();
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        show();
    }

    @Override public void onBackPressed() {
        finish();
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        if (event.getKeyCode() == KeyEvent.KEYCODE_ESCAPE && event.getAction() == KeyEvent.ACTION_UP) {
            finish();
            return true;
        }
        return super.dispatchKeyEvent(event);
    }

    private void show() {
        Intent intent = getIntent();
        Uri data = intent == null ? null : intent.getData();
        String title = data == null ? null : data.getQueryParameter("title");
        String packed = data == null ? null : data.getQueryParameter("packages");
        String[] names = packed == null || packed.isEmpty() ? null : packed.split(",", -1);
        if (title == null && intent != null) {
            title = intent.getStringExtra("title");
        }
        if (names == null && intent != null) {
            names = intent.getStringArrayExtra("packages");
        }
        if (names == null || names.length == 0 || names.length > 32 || title == null || title.isEmpty() || title.length() > 40) {
            finish();
            return;
        }
        boolean dark = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        int cardColor = dark ? 0xE624262C : 0xF2F7F8FA;
        int textColor = dark ? 0xFFF2F3F5 : 0xFF1C1C1E;
        int muted = dark ? 0xFFB7BCC6 : 0xFF5E6370;
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(0x66000000);
        root.setOnClickListener(view -> finish());
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setClickable(true);
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(cardColor);
        shape.setCornerRadius(dp(28));
        card.setBackground(shape);
        card.setElevation(dp(10));
        card.setPadding(dp(18), dp(16), dp(18), dp(18));
        TextView heading = new TextView(this);
        heading.setText(title);
        heading.setTextColor(textColor);
        heading.setTextSize(TypedValue.COMPLEX_UNIT_SP, 17);
        heading.setTypeface(Typeface.DEFAULT_BOLD);
        heading.setGravity(Gravity.CENTER);
        heading.setPadding(0, 0, 0, dp(12));
        card.addView(heading, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));

        PackageManager packages = getPackageManager();
        List<View> cells = new ArrayList<>();
        for (String name : names) {
            if (name == null) { continue; }
            Intent launch = packages.getLaunchIntentForPackage(name);
            if (launch == null) { continue; }
            String label = name;
            Drawable icon = null;
            try {
                label = packages.getApplicationLabel(packages.getApplicationInfo(name, 0)).toString();
                icon = packages.getApplicationIcon(name);
            } catch (PackageManager.NameNotFoundException removed) {
                continue;
            }
            cells.add(cell(label, icon, textColor, launch));
        }
        if (cells.isEmpty()) {
            TextView empty = new TextView(this);
            empty.setText(StationText.translate("分组中的应用已移除或停用"));
            empty.setTextColor(muted);
            empty.setGravity(Gravity.CENTER);
            empty.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
            card.addView(empty);
        } else {
            int cols = AppFolderLayout.columns(cells.size());
            ScrollView scroll = new ScrollView(this);
            scroll.setFillViewport(false);
            LinearLayout grid = new LinearLayout(this);
            grid.setOrientation(LinearLayout.VERTICAL);
            grid.setGravity(Gravity.CENTER_HORIZONTAL);
            int index = 0;
            while (index < cells.size()) {
                LinearLayout row = new LinearLayout(this);
                row.setOrientation(LinearLayout.HORIZONTAL);
                row.setGravity(Gravity.CENTER_HORIZONTAL);
                int inRow = Math.min(cols, cells.size() - index);
                for (int column = 0; column < inRow; column++) {
                    View cell = cells.get(index++);
                    LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(dp(96), LinearLayout.LayoutParams.WRAP_CONTENT);
                    params.setMargins(dp(6), dp(4), dp(6), dp(8));
                    row.addView(cell, params);
                }
                grid.addView(row, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));
            }
            scroll.addView(grid);
            LinearLayout.LayoutParams scrollParams = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, cells.size() > 9 ? dp(420) : LinearLayout.LayoutParams.WRAP_CONTENT);
            card.addView(scroll, scrollParams);
        }
        int width = dp(Math.min(360, 48 + AppFolderLayout.columns(Math.max(1, cells.size())) * 108));
        FrameLayout.LayoutParams cardParams = new FrameLayout.LayoutParams(width, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER);
        root.addView(card, cardParams);
        setContentView(root);
        if (Build.VERSION.SDK_INT >= 31) {
            try {
                getWindow().setBackgroundBlurRadius(72);
            } catch (RuntimeException ignored) {
                // 荣耀在装饰视图还没挂上时会空指针，毛玻璃失败就保留半透明底。
            }
        }
    }

    private View cell(String label, Drawable icon, int textColor, Intent launch) {
        LinearLayout cell = new LinearLayout(this);
        cell.setOrientation(LinearLayout.VERTICAL);
        cell.setGravity(Gravity.CENTER_HORIZONTAL);
        ImageView image = new ImageView(this);
        image.setImageDrawable(icon);
        image.setScaleType(ImageView.ScaleType.FIT_CENTER);
        cell.addView(image, new LinearLayout.LayoutParams(dp(64), dp(64)));
        TextView name = new TextView(this);
        name.setText(label);
        name.setTextColor(textColor);
        name.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        name.setGravity(Gravity.CENTER_HORIZONTAL);
        name.setMaxLines(2);
        name.setEllipsize(android.text.TextUtils.TruncateAt.END);
        name.setPadding(0, dp(6), 0, 0);
        cell.addView(name, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));
        cell.setOnClickListener(view -> {
            try { startActivity(launch); }
            catch (android.content.ActivityNotFoundException ignored) { }
            finish();
        });
        cell.setContentDescription(label);
        return cell;
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
