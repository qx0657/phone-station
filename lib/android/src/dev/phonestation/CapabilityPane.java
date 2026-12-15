package dev.phonestation;

import android.app.Activity;
import android.content.Intent;
import android.os.Handler;
import android.os.Looper;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;

/** 能力页固定四组十二项。开关只改偏好，缺项另开对应页面。 */
final class CapabilityPane {
    private final Activity activity;
    private final StationChrome ui;
    private final DeskFacts facts;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService reads = Executors.newSingleThreadExecutor(runnable -> {
        Thread thread = new Thread(runnable, "station-capability");
        thread.setDaemon(true);
        return thread;
    });
    private final AtomicLong revision = new AtomicLong();
    private final LinearLayout card;
    private final Map<String, StationChrome.Control> controls = new LinkedHashMap<>();
    private final Map<String, TextView> hints = new LinkedHashMap<>();
    private boolean painting;
    private boolean loading;
    private boolean again;

    CapabilityPane(Activity activity, StationChrome ui) {
        this.activity = activity;
        this.ui = ui;
        this.facts = new DeskFacts(activity);
        card = ui.card();
        ui.paragraph(card, "开关是选择。缺权限时选择保留，处理入口仍在这一行。");
        for (DeskContract.Group group : DeskContract.Group.values()) {
            ui.groupTitle(card, title(group));
            for (DeskContract.Feature feature : DeskPolicy.INSTANCE.group(group)) {
                String key = DeskPolicy.key(feature);
                String label = "microphone".equals(key) ? "麦克风" : FeaturePolicy.title(key);
                StationChrome.Control control = ui.switchRow(card, R.drawable.ic_status_permission, label);
                controls.put(key, control);
                TextView hint = ui.paragraph(card, "");
                hints.put(key, hint);
                ui.action(card, "处理" + label, false, view -> activity.startActivity(
                        new Intent(activity, PermissionActivity.class).putExtra("feature", key)));
                control.toggle.setOnCheckedChangeListener((button, on) -> save(key, on));
            }
        }
        card.setVisibility(android.view.View.GONE);
    }

    void setVisible(boolean visible) {
        card.setVisibility(visible ? android.view.View.VISIBLE : android.view.View.GONE);
        if (visible) {
            render();
        }
    }

    void render() {
        if (loading) {
            again = true;
            return;
        }
        loading = true;
        long token = revision.incrementAndGet();
        reads.execute(() -> {
            DeskContract.Facts sampled;
            try {
                sampled = facts.sample(DeskContract.Tab.CAPABILITIES, token);
            } catch (RuntimeException error) {
                sampled = null;
            }
            DeskContract.Facts shown = sampled;
            handler.post(() -> {
                loading = false;
                if (!activity.isDestroyed() && token == revision.get() && shown != null) {
                    paint(shown);
                }
                if (again) {
                    again = false;
                    render();
                }
            });
        });
    }

    void close() {
        reads.shutdownNow();
    }

    private void paint(DeskContract.Facts sampled) {
        painting = true;
        try {
            for (DeskContract.Row row : sampled.rows()) {
                String key = DeskPolicy.key(row.feature());
                StationChrome.Control control = controls.get(key);
                TextView hint = hints.get(key);
                if (control == null || hint == null) {
                    continue;
                }
                if (row.selected() != DeskContract.Tri.UNKNOWN) {
                    control.toggle.setChecked(row.selected() == DeskContract.Tri.YES);
                }
                DeskContract.Summary summary = DeskPolicy.INSTANCE.describe(sampled.master(), row);
                hint.setText(StationText.translate(hint(summary.hint(), key)));
            }
        } finally {
            painting = false;
        }
    }

    private void save(String key, boolean on) {
        if (painting) {
            return;
        }
        new Thread(() -> {
            String failure = "";
            try {
                if (!StationFeatures.set(activity, key, on)) {
                    failure = "设置未保存，请重试。";
                }
            } catch (RuntimeException error) {
                failure = "设置未保存，请重试。";
            }
            String message = failure;
            handler.post(() -> {
                if (activity.isDestroyed()) {
                    return;
                }
                TextView hint = hints.get(key);
                if (hint != null && !message.isEmpty()) {
                    hint.setText(StationText.translate(message));
                }
                render();
            });
        }, "station-capability-save").start();
    }

    private String hint(DeskContract.Hint hint, String key) {
        switch (hint) {
            case OFF:
                return "已关闭";
            case PAUSED:
                return "总开关已关闭，选择已保留";
            case UNVERIFIED:
                return "暂时无法确认";
            case CONFIRM_ON_PHONE:
                return "开始时需在手机确认";
            case SYSTEM_REQUIRED:
            case CONFIG_REQUIRED:
            case SERVICE_UNAVAILABLE:
                try {
                    return FeatureReadiness.reason(activity, key);
                } catch (RuntimeException error) {
                    return "暂时无法确认";
                }
            default:
                return "已开启";
        }
    }

    private static String title(DeskContract.Group group) {
        switch (group) {
            case HANDOFF:
                return "消息与接力";
            case FILES:
                return "文件访问";
            case MEDIA:
                return "画面与声音";
            case DEVICE:
                return "设备与高级操作";
            default:
                return "能力";
        }
    }
}
