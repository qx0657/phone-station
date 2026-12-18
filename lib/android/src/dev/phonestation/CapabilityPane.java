package dev.phonestation;

import android.app.Activity;
import android.content.Intent;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.widget.CompoundButton;
import android.widget.LinearLayout;

import java.util.HashSet;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;

/** 留白版能力页。十二项各用自己的图标，开关只改偏好。 */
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
    private final Set<String> saveFailed = new HashSet<>();
    private final LinearLayout root;
    private DeskFacts.SampleBundle latest;
    private boolean painting;
    private boolean loading;
    private boolean again;

    CapabilityPane(Activity activity, StationChrome ui) {
        this.activity = activity;
        this.ui = ui;
        this.facts = new DeskFacts(activity);
        root = ui.framelessContainer();
        root.setVisibility(View.GONE);
    }

    void setVisible(boolean visible) {
        root.setVisibility(visible ? View.VISIBLE : View.GONE);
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
            DeskFacts.SampleBundle sampled;
            try {
                sampled = facts.sampleBundle(DeskContract.Tab.CAPABILITIES, token);
            } catch (RuntimeException error) {
                sampled = null;
            }
            DeskFacts.SampleBundle shown = sampled;
            handler.post(() -> {
                loading = false;
                if (activity.isDestroyed() || token != revision.get()) {
                    return;
                }
                latest = shown;
                paint(shown);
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

    private void paint(DeskFacts.SampleBundle bundle) {
        root.removeAllViews();
        if (bundle == null) {
            ui.sectionLabel(root, "能力");
            TextViewFallback();
            return;
        }
        boolean micActive = bundle.micLease().isPresent();
        boolean projectionActive = bundle.projectionLease().isPresent();
        RedesignContract.CapabilityViewModel model = VisualPolicy.INSTANCE.projectCapabilities(
                new RedesignContract.CapabilityInput(
                        bundle.facts(),
                        micActive,
                        false,
                        bundle.micVerifyStop(),
                        MicrophoneProvider.preferenceSavePending(),
                        projectionActive,
                        false,
                        bundle.selectedNotifyApps(),
                        bundle.notifyPermissionMissing(),
                        bundle.notifyListenerReady(),
                        bundle.macReady(),
                        bundle.serviceAvailable()));
        if (model.pausedNudge().isPresent()) {
            RedesignContract.NudgeBanner nudge = model.pausedNudge().get();
            ui.nudgeBanner(root, ui.iconRes(nudge.icon()), nudge.label(), view -> resume());
        }
        for (RedesignContract.CapabilityGroupModel group : model.groups()) {
            ui.sectionLabel(root, group.title());
            int index = 0;
            for (RedesignContract.CapabilityItemModel item : group.items()) {
                index++;
                bind(item, index < group.items().size());
            }
        }
    }

    private void TextViewFallback() {
        android.widget.TextView body = ui.text(StationChrome.Metrics.captionSp);
        body.setText(StationText.translate("暂时无法确认"));
        body.setTextColor(ui.muted());
        root.addView(body, new LinearLayout.LayoutParams(-1, -2));
    }

    private void bind(RedesignContract.CapabilityItemModel item, boolean divider) {
        String hint = saveFailed.contains(item.key()) ? "设置未保存，请重试。" : item.hint();
        int color = saveFailed.contains(item.key())
                ? ui.toneColor(RedesignContract.Tone.ATTENTION)
                : ui.toneColor(item.hintTone());
        StationChrome.OptionLine line = ui.optionLine(root, ui.iconRes(item.icon()), item.title(), hint, color, divider);
        line.row.setOnClickListener(view -> open(item));
        painting = true;
        line.toggle.setChecked(item.checked());
        painting = false;
        line.toggle.setOnCheckedChangeListener((CompoundButton button, boolean on) -> {
            if (painting) {
                return;
            }
            onToggle(item, button, on);
        });
    }

    private void onToggle(RedesignContract.CapabilityItemModel item, CompoundButton button, boolean on) {
        if (on && item.toggleGate() == RedesignContract.CapabilityGate.SENSITIVE_CONFIRM) {
            painting = true;
            button.setChecked(false);
            painting = false;
            StationDialog.confirm(activity, ui.iconRes(item.icon()), item.title(), confirmCopy(item),
                    "取消", "允许", false, () -> save(item.key(), true));
            return;
        }
        if (!on && (item.toggleGate() == RedesignContract.CapabilityGate.STOP_ACTIVE_MIC
                || item.toggleGate() == RedesignContract.CapabilityGate.VERIFY_ACTIVE_MIC)) {
            painting = true;
            button.setChecked(true);
            painting = false;
            stopMicrophone();
            return;
        }
        if (item.toggleGate() == RedesignContract.CapabilityGate.RETRY_MIC_SAVE) {
            painting = true;
            button.setChecked(item.checked());
            painting = false;
            retryMicrophone();
            return;
        }
        save(item.key(), on);
    }

    private void save(String key, boolean on) {
        new Thread(() -> {
            boolean ok;
            try {
                ok = StationFeatures.set(activity, key, on);
            } catch (RuntimeException error) {
                ok = false;
            }
            boolean saved = ok;
            handler.post(() -> {
                if (activity.isDestroyed()) {
                    return;
                }
                if (saved) {
                    saveFailed.remove(key);
                } else {
                    saveFailed.add(key);
                }
                render();
            });
        }, "station-capability-save").start();
    }

    private void stopMicrophone() {
        Optional<RedesignContract.LeaseRef> lease = latest == null ? Optional.empty() : latest.micLease();
        new Thread(() -> {
            MicrophoneProvider.stopOwnedReport(activity, lease.orElse(null));
            handler.post(this::render);
        }, "station-capability-mic").start();
    }

    private void retryMicrophone() {
        new Thread(() -> {
            MicrophoneProvider.retryPreferenceOff(activity);
            handler.post(this::render);
        }, "station-capability-mic-save").start();
    }

    private void resume() {
        new Thread(() -> {
            StationFeatures.setMaster(activity, true);
            handler.post(this::render);
        }, "station-capability-resume").start();
    }

    private void open(RedesignContract.CapabilityItemModel item) {
        switch (item.detailDestination()) {
            case CLIPBOARD:
                activity.startActivity(new Intent(activity, ClipboardActivity.class));
                break;
            case NOTIFICATIONS:
                activity.startActivity(new Intent(activity, NotificationActivity.class));
                break;
            case FEATURE:
            default:
                activity.startActivity(new Intent(activity, PermissionActivity.class).putExtra("feature", item.key()));
                break;
        }
    }

    private static String confirmCopy(RedesignContract.CapabilityItemModel item) {
        if (item.feature() == DeskContract.Feature.WRITE) {
            return "允许电脑修改文件。永久删除的文件不会进入回收站。";
        }
        if (item.feature() == DeskContract.Feature.SHELL) {
            return "允许电脑使用终端和安装应用。这需要增强授权。";
        }
        return "允许电脑在请求时使用这台手机的麦克风。";
    }
}
