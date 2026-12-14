package dev.phonestation;

import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.View;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** 应用白名单逐项保存，没有默认全选。搜索不改变已选择的应用。一页最多 50 个。 */
public final class NotificationAppsActivity extends StationActivity {
    private StationChrome ui;
    private EditText search;
    private TextView count;
    private TextView empty;
    private TextView action;
    private LinearLayout list;
    private StationChrome.PageNav pages;
    private final List<StationChrome.Control> rows = new ArrayList<>();
    private final List<View> rules = new ArrayList<>();
    private final NotificationAppPage page = new NotificationAppPage();
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Runnable filter = this::applyFilter;

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        ui = new StationChrome(this);
        ui.back("选择同步应用");
        LinearLayout controls = ui.card();
        count = ui.paragraph(controls, "正在读取应用…");
        search = ui.field(controls, "搜索应用", "应用名称或包名", false);
        search.setInputType(InputType.TYPE_CLASS_TEXT);
        search.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_DONE);
        ui.paragraph(controls, "勾选即保存，取消后立即停止同步该应用。新安装的应用默认不选。");
        LinearLayout card = ui.card();
        empty = ui.paragraph(card, "正在读取应用…");
        action = ui.paragraph(card, "清空筛选");
        action.setClickable(true);
        action.setFocusable(true);
        action.setMinHeight(ui.dp(StationChrome.Metrics.touch));
        action.setOnClickListener(view -> {
            if (page.notice() == NotificationAppPage.Notice.RETRY) {
                count.setText(StationText.translate("正在读取应用…"));
                empty.setText(StationText.translate("正在读取应用…"));
                worker.execute(this::load);
                return;
            }
            search.setText("");
            applyFilter();
        });
        action.setVisibility(View.GONE);
        pages = ui.pageNav(card);
        pages.previous.setOnClickListener(view -> { page.previous(); render(); });
        pages.next.setOnClickListener(view -> { page.next(); render(); });
        list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        card.addView(list, new LinearLayout.LayoutParams(-1, -2));
        search.addTextChangedListener(new TextWatcher() {
            public void beforeTextChanged(CharSequence s, int start, int before, int after) {}
            public void onTextChanged(CharSequence s, int start, int before, int after) {
                handler.removeCallbacks(filter);
                handler.postDelayed(filter, 120);
            }
            public void afterTextChanged(Editable value) {}
        });
        page.setSelected(PhoneNotifications.selected(this));
        worker.execute(this::load);
    }

    @Override protected void onDestroy() {
        page.cancel();
        handler.removeCallbacksAndMessages(null);
        worker.shutdownNow();
        super.onDestroy();
    }

    private void load() {
        PackageManager manager = getPackageManager();
        List<NotificationAppPage.App> loaded = new ArrayList<>();
        Set<String> found = new HashSet<>();
        Set<String> selected = PhoneNotifications.selected(this);
        try {
            Intent launch = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
            for (ResolveInfo item : manager.queryIntentActivities(launch, 0)) {
                String pkg = item.activityInfo.packageName;
                if (pkg.equals(getPackageName()) || !found.add(pkg)) { continue; }
                ApplicationInfo info = item.activityInfo.applicationInfo;
                loaded.add(new NotificationAppPage.App(pkg, manager.getApplicationLabel(info).toString()));
            }
            for (String pkg : selected) {
                if (!found.add(pkg) || pkg.equals(getPackageName())) { continue; }
                try {
                    ApplicationInfo info = manager.getApplicationInfo(pkg, 0);
                    loaded.add(new NotificationAppPage.App(pkg, manager.getApplicationLabel(info).toString()));
                } catch (PackageManager.NameNotFoundException missing) {
                    loaded.add(new NotificationAppPage.App(pkg, pkg + "（不可用）"));
                }
            }
            handler.post(() -> {
                if (page.cancelled() || isDestroyed() || isFinishing()) { return; }
                page.setSelected(selected);
                page.setApps(loaded);
                render();
            });
        } catch (RuntimeException error) {
            handler.post(() -> {
                if (page.cancelled() || isDestroyed()) { return; }
                page.fail();
                render();
            });
        }
    }

    private void applyFilter() {
        if (page.cancelled() || isDestroyed()) { return; }
        page.setFilter(search.getText().toString());
        render();
    }

    private void render() {
        if (page.cancelled() || isDestroyed()) { return; }
        count.setText(StationText.translate("已选 " + page.selectedCount() + " 个应用"));
        List<NotificationAppPage.Row> visible = page.rows();
        while (rows.size() < visible.size()) {
            if (rows.size() > 0) { rules.add(ui.hairline(list, 62)); }
            rows.add(ui.switchRow(list, R.drawable.ic_status_notify, "", false));
        }
        for (int index = 0; index < rows.size(); index++) {
            StationChrome.Control row = rows.get(index);
            if (index >= visible.size()) {
                row.row.setVisibility(View.GONE);
                continue;
            }
            NotificationAppPage.Row item = visible.get(index);
            row.row.setVisibility(View.VISIBLE);
            ui.placeholder(row);
            ui.showAppRow(row, item.label, item.selected);
            row.toggle.setOnCheckedChangeListener((button, on) -> {
                if (!page.bind(item.packageName, item.generation)) { return; }
                PhoneNotifications.select(this, item.packageName, on);
                page.toggle(item.packageName);
                count.setText(StationText.translate("已选 " + page.selectedCount() + " 个应用"));
            });
            loadIcon(row, item);
        }
        for (int index = 0; index < rules.size(); index++) {
            rules.get(index).setVisibility(index + 1 < visible.size() ? View.VISIBLE : View.GONE);
        }
        NotificationAppPage.Notice notice = page.notice();
        empty.setVisibility(notice == NotificationAppPage.Notice.NONE ? View.GONE : View.VISIBLE);
        action.setVisibility(notice == NotificationAppPage.Notice.CLEAR_FILTER || notice == NotificationAppPage.Notice.RETRY
                ? View.VISIBLE : View.GONE);
        if (notice == NotificationAppPage.Notice.EMPTY) {
            empty.setText(StationText.translate("没有可选择的应用"));
        } else if (notice == NotificationAppPage.Notice.CLEAR_FILTER) {
            empty.setText(StationText.translate("没有匹配的应用。清空筛选后再看全部。"));
            action.setText(StationText.translate("清空筛选"));
        } else if (notice == NotificationAppPage.Notice.RETRY) {
            empty.setText(StationText.translate("应用列表读取失败。点重试再读一次。"));
            count.setText(StationText.translate("应用列表读取失败"));
            action.setText(StationText.translate("重试"));
        }
        int countPages = page.pageCount();
        pages.label.setText(StationText.translate("第 " + (countPages == 0 ? 0 : page.page() + 1) + " / " + countPages + " 页"));
        pages.previous.setEnabled(page.page() > 0);
        pages.next.setEnabled(page.page() + 1 < countPages);
        pages.previous.setVisibility(countPages > 1 ? View.VISIBLE : View.GONE);
        pages.next.setVisibility(countPages > 1 ? View.VISIBLE : View.GONE);
        pages.label.setVisibility(countPages > 1 ? View.VISIBLE : View.GONE);
    }

    private static int iconBytes(Drawable icon) {
        if (!(icon instanceof BitmapDrawable)) { return 1; }
        Bitmap bitmap = ((BitmapDrawable) icon).getBitmap();
        if (bitmap == null) { return 1; }
        long bytes = bitmap.getAllocationByteCount();
        if (bytes <= 0) { return 1; }
        return bytes > Integer.MAX_VALUE ? Integer.MAX_VALUE : (int) bytes;
    }

    private void loadIcon(StationChrome.Control row, NotificationAppPage.Row item) {
        String pkg = item.packageName;
        int stamp = item.generation;
        worker.execute(() -> {
            Drawable icon;
            try {
                icon = getPackageManager().getApplicationIcon(pkg);
            } catch (PackageManager.NameNotFoundException missing) {
                icon = null;
            } catch (RuntimeException error) {
                icon = null;
            }
            Drawable resolved = icon;
            int bytes = iconBytes(resolved);
            handler.post(() -> {
                if (!page.bind(pkg, stamp) || isDestroyed()) { return; }
                if (!page.offerIcon(pkg, stamp, bytes)) {
                    ui.placeholder(row);
                    return;
                }
                NotificationAppPage.Icon stored = page.icon(pkg);
                if (stored == null || !pkg.equals(stored.packageName) || resolved == null) {
                    ui.placeholder(row);
                    return;
                }
                Object tag = row.row.getTag();
                if (tag != null && !pkg.equals(tag)) { return; }
                row.row.setTag(pkg);
                ui.showIcon(row, resolved);
            });
        });
    }
}
