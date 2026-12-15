package dev.phonestation;

import android.app.Activity;
import android.content.Intent;
import android.content.res.Configuration;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.Optional;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;

/** 留白版首页。连接、主动作、双路共享和常用三行都来自同一轮投影。 */
final class HomePane {
    private final Activity activity;
    private final StationChrome ui;
    private final DeskFacts facts;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService reads = Executors.newSingleThreadExecutor(runnable -> {
        Thread thread = new Thread(runnable, "station-home");
        thread.setDaemon(true);
        return thread;
    });
    private final AtomicLong revision = new AtomicLong();
    private final LinearLayout root;
    private DeskFacts.SampleBundle latest;
    private boolean micStopping;
    private boolean projectionStopping;
    private boolean micSaveFailed;
    private boolean micVerifyLocal;
    private boolean loading;
    private boolean again;

    HomePane(Activity activity, StationChrome ui) {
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
                sampled = facts.sampleBundle(DeskContract.Tab.HOME, token);
            } catch (RuntimeException error) {
                sampled = null;
            }
            DeskFacts.SampleBundle shown = sampled;
            handler.post(() -> {
                loading = false;
                if (activity.isDestroyed() || token != revision.get()) {
                    return;
                }
                try {
                    latest = shown;
                    paint(shown);
                } catch (RuntimeException error) {
                    latest = null;
                    paint(null);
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

    private void paint(DeskFacts.SampleBundle bundle) {
        root.removeAllViews();
        if (bundle == null) {
            paintDegraded();
            return;
        }
        RedesignContract.Viewport viewport = viewport();
        boolean saveFailed = micSaveFailed || MicrophoneProvider.preferenceSavePending();
        RedesignContract.HomeViewModel model = VisualPolicy.INSTANCE.projectHome(new RedesignContract.HomeInput(
                bundle.facts(),
                bundle.pairingStatus(),
                bundle.localTransport(),
                bundle.micLease(),
                bundle.projectionLease(),
                micStopping,
                micVerifyLocal || bundle.micVerifyStop(),
                saveFailed,
                projectionStopping,
                bundle.shortcuts(),
                viewport));
        if (model.urgentFirst()) {
            paintSharing(model);
            paintMicSave(model);
            paintHero(model);
            paintActions(model, bundle);
            paintHints(model);
        } else {
            paintHero(model);
            paintActions(model, bundle);
            paintSharing(model);
            paintMicSave(model);
            paintHints(model);
        }
        paintShortcuts(model);
    }

    private void paintDegraded() {
        TextView title = ui.text(24);
        title.setText(StationText.translate("暂时无法确认"));
        title.setTextColor(ui.held());
        title.setTypeface(android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL));
        title.setOnClickListener(view -> openConnection());
        root.addView(title, matchWrap());
        ui.actionPairBar(root);
        ui.pillButton("检查连接", R.drawable.ic_action_retry, true, view -> openConnection());
        ui.sectionLabel(root, "常用");
        shortcut("共享剪贴板", "需检查", RedesignContract.Tone.ATTENTION, DeskContract.Destination.CLIPBOARD, true);
        shortcut("通知", "需检查", RedesignContract.Tone.ATTENTION, DeskContract.Destination.NOTIFICATIONS, true);
        shortcut("MCP 服务", "需检查", RedesignContract.Tone.ATTENTION, DeskContract.Destination.MCP, false);
    }

    private void paintHero(RedesignContract.HomeViewModel model) {
        RedesignContract.HeroModel hero = model.hero();
        LinearLayout hub = new LinearLayout(activity);
        hub.setOrientation(LinearLayout.HORIZONTAL);
        hub.setGravity(Gravity.CENTER_VERTICAL);
        HomeHeroView art = new HomeHeroView(activity);
        art.bind(hero.badge(), hero.activeVisual(), viewport().fontScale());
        hub.addView(art, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT));
        LinearLayout words = new LinearLayout(activity);
        words.setOrientation(LinearLayout.VERTICAL);
        words.setPadding(ui.dp(8), 0, 0, 0);
        LinearLayout titleRow = new LinearLayout(activity);
        titleRow.setOrientation(LinearLayout.HORIZONTAL);
        titleRow.setGravity(Gravity.CENTER_VERTICAL);
        titleRow.setMinimumHeight(ui.dp(48));
        TextView title = ui.text(24);
        title.setText(StationText.translate(hero.title()));
        title.setTextColor(activity.getColor(R.color.note_text));
        title.setTypeface(android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL));
        titleRow.addView(title, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
        android.widget.ImageView arrow = new android.widget.ImageView(activity);
        arrow.setImageResource(R.drawable.ic_chevron);
        arrow.setColorFilter(ui.muted(), android.graphics.PorterDuff.Mode.SRC_IN);
        arrow.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        titleRow.addView(arrow, new LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)));
        titleRow.setContentDescription(StationText.translate(hero.accessibilityLabel()));
        titleRow.setClickable(true);
        titleRow.setOnClickListener(view -> openConnection());
        words.addView(titleRow, matchWrap());
        if (hero.guidance().isPresent()) {
            TextView guide = ui.text(13);
            guide.setText(StationText.translate(hero.guidance().get()));
            guide.setTextColor(ui.muted());
            words.addView(guide, matchWrap());
        }
        hub.addView(words, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
        root.addView(hub, matchWrap());
        if (hero.showRoutes()) {
            LinearLayout routes = new LinearLayout(activity);
            routes.setOrientation(LinearLayout.HORIZONTAL);
            boolean first = true;
            for (RedesignContract.RouteChip chip : hero.routes()) {
                TextView label = ui.text(13);
                label.setText(StationText.translate(chip.label()));
                label.setTextColor(ui.toneColor(chip.tone()));
                label.setGravity(Gravity.CENTER_VERTICAL);
                label.setMinHeight(ui.dp(48));
                label.setMinimumHeight(ui.dp(48));
                label.setCompoundDrawablePadding(ui.dp(6));
                android.graphics.drawable.Drawable icon = activity.getDrawable(ui.routeIcon(chip.icon()));
                if (icon != null) {
                    icon = icon.mutate();
                    icon.setTint(ui.toneColor(chip.tone()));
                    icon.setBounds(0, 0, ui.dp(18), ui.dp(18));
                    label.setCompoundDrawablesRelative(icon, null, null, null);
                }
                label.setOnClickListener(view -> routeDialog(chip));
                LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
                if (!first) {
                    params.setMarginStart(ui.dp(8));
                }
                first = false;
                routes.addView(label, params);
            }
            root.addView(routes, matchWrap());
        }
    }

    private void paintActions(RedesignContract.HomeViewModel model, DeskFacts.SampleBundle bundle) {
        RedesignContract.ActionBarModel actions = model.actions();
        ui.actionPairBar(root);
        ui.pillButton(actions.primaryLabel(), ui.iconRes(actions.primaryIcon()), true,
                view -> primary(actions.primaryIntent(), bundle));
        if (actions.showPause()) {
            ui.pillButton("暂停", R.drawable.ic_pause, false, view -> {
                if (actions.pauseNeedsConfirm()) {
                    StationDialog.confirm(activity, R.drawable.ic_pause, "暂停工位？",
                            actions.pauseConfirmMessage().orElse("暂停会中断连接，保留你的能力开关。"),
                            "取消", "暂停工位", true, this::executePause);
                } else {
                    executePause();
                }
            });
        }
    }

    private void paintSharing(RedesignContract.HomeViewModel model) {
        if (model.activeSharing().isEmpty()) {
            return;
        }
        LinearLayout box = ui.sharingContainer(root);
        for (RedesignContract.SharingItem item : model.activeSharing()) {
            boolean enabled = item.action() != RedesignContract.SharingAction.DISABLED_STOPPING;
            Optional<RedesignContract.LeaseRef> lease = item.lease();
            ui.addSharingRow(box, ui.iconRes(item.kind() == RedesignContract.SharingKind.MICROPHONE
                            ? RedesignContract.IconKey.MIC : RedesignContract.IconKey.SCREEN),
                    item.title(), item.subtitle(), item.actionLabel(), item.actionDescription(), enabled,
                    view -> stopSharing(item.kind(), lease));
        }
    }

    private void paintMicSave(RedesignContract.HomeViewModel model) {
        if (model.micSaveNudge().isEmpty()) {
            return;
        }
        RedesignContract.NudgeBanner nudge = model.micSaveNudge().get();
        ui.nudgeBanner(root, ui.iconRes(nudge.icon()), nudge.label(), view -> retryMicSave());
    }

    private void paintHints(RedesignContract.HomeViewModel model) {
        if (model.noTargetHint().isPresent()) {
            TextView hint = ui.text(14);
            hint.setText(StationText.translate(model.noTargetHint().get()));
            hint.setTextColor(ui.waiting());
            hint.setPadding(0, ui.dp(6), 0, ui.dp(4));
            root.addView(hint, matchWrap());
        }
        if (model.pendingSendNudge().isPresent()) {
            RedesignContract.NudgeBanner nudge = model.pendingSendNudge().get();
            ui.nudgeBanner(root, ui.iconRes(nudge.icon()), nudge.label(), view -> openActivity());
        }
    }

    private void paintShortcuts(RedesignContract.HomeViewModel model) {
        ui.sectionLabel(root, "常用");
        int index = 0;
        for (RedesignContract.ShortcutRow row : model.shortcuts()) {
            index++;
            shortcut(row.title(), row.statusLabel(), row.tone(), row.destination(), index < model.shortcuts().size());
        }
    }

    private void shortcut(String title, String status, RedesignContract.Tone tone,
                          DeskContract.Destination destination, boolean divider) {
        ui.borderlessRow(root, ui.iconRes(iconFor(destination)), title, "", status, ui.toneColor(tone), divider,
                view -> open(destination));
    }

    private static RedesignContract.IconKey iconFor(DeskContract.Destination destination) {
        switch (destination) {
            case CLIPBOARD: return RedesignContract.IconKey.CLIPBOARD;
            case NOTIFICATIONS: return RedesignContract.IconKey.NOTIFY;
            case MCP: return RedesignContract.IconKey.MCP;
            default: return RedesignContract.IconKey.SHIELD;
        }
    }

    private void primary(RedesignContract.ActionIntent intent, DeskFacts.SampleBundle bundle) {
        switch (intent) {
            case SEND_FILE:
                if (activity instanceof MainActivity) {
                    ((MainActivity) activity).startPick();
                }
                break;
            case WAIT_DELIVERY:
                Optional<SendContract.State> inflight = ShareActivity.inflight(activity);
                if (inflight.isPresent()) {
                    activity.startActivity(ShareActivity.pending(activity, inflight.get().id()));
                } else if (bundle.firstPendingId().isPresent()) {
                    activity.startActivity(ShareActivity.pending(activity, bundle.firstPendingId().get()));
                }
                break;
            case RESUME_STATION:
                executeResume();
                break;
            case PAIR_DEVICE:
                activity.startActivity(new Intent(activity, PairingActivity.class));
                break;
            case RELOAD_PAIRING:
            case RELOAD_JOURNAL:
                toast("正在重新读取");
                render();
                break;
            case CHECK_TARGETS:
            case CHECK_CONNECTION:
            default:
                openConnection();
                break;
        }
    }

    private void stopSharing(RedesignContract.SharingKind kind, Optional<RedesignContract.LeaseRef> lease) {
        if (kind == RedesignContract.SharingKind.MICROPHONE) {
            micStopping = true;
            paint(latest);
            new Thread(() -> {
                SharingStopContract.MicrophoneStopReport report =
                        MicrophoneProvider.stopOwnedReport(activity, lease.orElse(null));
                handler.post(() -> {
                    if (activity.isDestroyed()) {
                        return;
                    }
                    micStopping = false;
                    applyMicReport(report);
                    render();
                });
            }, "station-mic-stop").start();
            return;
        }
        projectionStopping = true;
        paint(latest);
        DeskContract.SessionKey key = lease.map(RedesignContract.LeaseRef::toSessionKey).orElse(null);
        new Thread(() -> {
            SharingStopContract.ProjectionStopReport report = ProjectionSessions.stopReport(key);
            handler.post(() -> {
                if (activity.isDestroyed()) {
                    return;
                }
                projectionStopping = false;
                if (report.result() == DeskContract.StopResult.STALE) {
                    toast("共享会话已更新，请核对后再停止");
                } else if (report.result() == DeskContract.StopResult.ACCEPTED) {
                    toast("本次投屏已停止");
                }
                render();
            });
        }, "station-screen-stop").start();
    }

    private void applyMicReport(SharingStopContract.MicrophoneStopReport report) {
        switch (report.fault()) {
            case NONE:
                micSaveFailed = false;
                micVerifyLocal = false;
                toast("麦克风已停止，共享已关闭");
                break;
            case STALE:
                toast("共享会话已更新，请核对后再停止");
                break;
            case PREFERENCE_SAVE_FAILED:
                micSaveFailed = true;
                break;
            case RELEASE_UNVERIFIED:
                micVerifyLocal = true;
                break;
            default:
                break;
        }
    }

    private void retryMicSave() {
        new Thread(() -> {
            SharingStopContract.MicrophoneStopReport report = MicrophoneProvider.retryPreferenceOff(activity);
            handler.post(() -> {
                if (activity.isDestroyed()) {
                    return;
                }
                if (report.preferenceSaved() && report.fault() == RedesignContract.StopFault.NONE) {
                    micSaveFailed = false;
                    toast("共享开关已关闭");
                } else {
                    micSaveFailed = true;
                }
                render();
            });
        }, "station-mic-save").start();
    }

    private void executePause() {
        new Thread(() -> {
            StationFeatures.setMaster(activity, false);
            handler.post(this::render);
        }, "station-pause").start();
    }

    private void executeResume() {
        new Thread(() -> {
            StationFeatures.setMaster(activity, true);
            handler.post(this::render);
        }, "station-resume").start();
    }

    private void routeDialog(RedesignContract.RouteChip chip) {
        StationDialog.choices(activity, ui.routeIcon(chip.icon()), chip.label(),
                new String[] {"连接设置", "重新检查"}, -1, (dialog, index) -> {
                    dialog.dismiss();
                    if (index == 0) {
                        openConnection();
                    } else {
                        toast("正在重新读取");
                        render();
                    }
                });
    }

    private void openConnection() {
        activity.startActivity(new Intent(activity, ConnectionActivity.class));
    }

    private void openActivity() {
        if (activity instanceof MainActivity) {
            ((MainActivity) activity).showTab(StationDesk.ACTIVITY);
        }
    }

    private void open(DeskContract.Destination destination) {
        switch (destination) {
            case CLIPBOARD:
                activity.startActivity(new Intent(activity, ClipboardActivity.class));
                break;
            case NOTIFICATIONS:
                activity.startActivity(new Intent(activity, NotificationActivity.class));
                break;
            case MCP:
                activity.startActivity(new Intent(activity, McpHelpActivity.class));
                break;
            default:
                break;
        }
    }

    private void toast(String message) {
        handler.post(() -> {
            if (!activity.isDestroyed()) {
                android.widget.Toast.makeText(activity, StationText.translate(message),
                        android.widget.Toast.LENGTH_LONG).show();
            }
        });
    }

    private RedesignContract.Viewport viewport() {
        Configuration configuration = activity.getResources().getConfiguration();
        int width = Math.max(1, configuration.screenWidthDp);
        float font = configuration.fontScale;
        if (!Float.isFinite(font) || font <= 0f) {
            font = 1f;
        }
        return new RedesignContract.Viewport(width, font);
    }

    private static LinearLayout.LayoutParams matchWrap() {
        return new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
    }
}
