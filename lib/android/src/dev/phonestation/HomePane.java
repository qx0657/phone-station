package dev.phonestation;

import android.app.Activity;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.ImageView;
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
            paintConnection(model, bundle);
            paintHints(model);
        } else {
            paintConnection(model, bundle);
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

    private void paintConnection(RedesignContract.HomeViewModel model, DeskFacts.SampleBundle bundle) {
        LinearLayout group = new LinearLayout(activity);
        group.setOrientation(LinearLayout.VERTICAL);
        paintHero(group, model);
        paintActions(group, model, bundle);
        root.addView(group, matchWrap());
    }

    private void paintHero(LinearLayout parent, RedesignContract.HomeViewModel model) {
        RedesignContract.HeroModel hero = model.hero();
        RedesignContract.Viewport viewport = viewport();
        int contentDp = contentWidthDp(viewport);
        String titleText = HomeHeroLayout.glueLastWord(StationText.translate(hero.title()));
        TextView measure = ui.text(24);
        measure.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        measure.setText(titleText);
        int titleDp = (int) Math.ceil(measure.getPaint().measureText(titleText) / density());
        boolean artVisible = !viewport.isUrgentFirst();
        HomeHeroLayout.Plan plan = HomeHeroLayout.plan(contentDp, titleDp, artVisible, viewport.isLargeFont());
        HomeHeroView art = new HomeHeroView(activity);
        art.bind(hero.badge(), hero.activeVisual(), viewport.fontScale(), plan.artWidthDp(), plan.artHeightDp());
        LinearLayout titleRow = titleRow(hero, titleText, plan.singleLine());
        if (plan.place() == HomeHeroLayout.Place.BESIDE) {
            LinearLayout head = new LinearLayout(activity);
            head.setOrientation(LinearLayout.HORIZONTAL);
            head.setGravity(Gravity.CENTER_VERTICAL);
            head.addView(art, new LinearLayout.LayoutParams(ui.dp(plan.artWidthDp()), ui.dp(plan.artHeightDp())));
            LinearLayout words = new LinearLayout(activity);
            words.setOrientation(LinearLayout.VERTICAL);
            words.setPadding(ui.dp(HomeHeroLayout.GAP_DP), 0, 0, 0);
            words.addView(titleRow, matchWrap());
            head.addView(words, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
            parent.addView(head, matchWrap());
        } else {
            LinearLayout.LayoutParams artParams = new LinearLayout.LayoutParams(
                    ui.dp(plan.artWidthDp()), ui.dp(plan.artHeightDp()));
            artParams.bottomMargin = ui.dp(HomeHeroLayout.GAP_DP);
            parent.addView(art, artParams);
            parent.addView(titleRow, matchWrap());
        }
        if (hero.guidance().isPresent()) {
            TextView guide = ui.text(13);
            guide.setText(StationText.translate(hero.guidance().get()));
            guide.setTextColor(ui.muted());
            LinearLayout.LayoutParams guideParams = matchWrap();
            guideParams.topMargin = ui.dp(2);
            parent.addView(guide, guideParams);
        }
        if (hero.showRoutes()) {
            parent.addView(routeRow(hero), routeRowParams());
        }
    }

    private LinearLayout titleRow(RedesignContract.HeroModel hero, String titleText, boolean singleLine) {
        LinearLayout titleRow = new LinearLayout(activity);
        titleRow.setOrientation(LinearLayout.HORIZONTAL);
        titleRow.setGravity(Gravity.CENTER_VERTICAL);
        titleRow.setMinimumHeight(ui.dp(48));
        TextView title = ui.text(24);
        title.setText(titleText);
        title.setTextColor(activity.getColor(R.color.note_text));
        title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        title.setMaxLines(singleLine ? 1 : 3);
        title.setEllipsize(null);
        titleRow.addView(title, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
        ImageView arrow = new ImageView(activity);
        arrow.setImageResource(R.drawable.ic_chevron);
        arrow.setColorFilter(ui.muted(), android.graphics.PorterDuff.Mode.SRC_IN);
        arrow.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        titleRow.addView(arrow, new LinearLayout.LayoutParams(ui.dp(HomeHeroLayout.ARROW_DP), ui.dp(HomeHeroLayout.ARROW_DP)));
        titleRow.setContentDescription(StationText.translate(hero.accessibilityLabel()));
        titleRow.setClickable(true);
        titleRow.setOnClickListener(view -> openConnection());
        return titleRow;
    }

    private LinearLayout routeRow(RedesignContract.HeroModel hero) {
        int height = routeHeight();
        LinearLayout routes = new LinearLayout(activity);
        routes.setOrientation(LinearLayout.HORIZONTAL);
        routes.setGravity(Gravity.CENTER_VERTICAL);
        routes.setMinimumHeight(height);
        boolean first = true;
        for (RedesignContract.RouteChip chip : hero.routes()) {
            LinearLayout cell = new LinearLayout(activity);
            cell.setOrientation(LinearLayout.HORIZONTAL);
            cell.setGravity(Gravity.CENTER_VERTICAL);
            cell.setMinimumHeight(height);
            cell.setMinimumWidth(ui.dp(48));
            cell.setPadding(ui.dp(4), 0, ui.dp(4), 0);
            cell.setClickable(true);
            cell.setFocusable(true);
            ui.ripple(cell);
            TextView label = ui.text(13);
            label.setText(StationText.translate(chip.label()));
            label.setTextColor(ui.toneColor(chip.tone()));
            label.setGravity(Gravity.CENTER_VERTICAL);
            label.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            label.setCompoundDrawablePadding(ui.dp(6));
            Drawable icon = activity.getDrawable(ui.routeIcon(chip.icon()));
            if (icon != null) {
                icon = icon.mutate();
                icon.setTint(ui.toneColor(chip.tone()));
                icon.setBounds(0, 0, ui.dp(18), ui.dp(18));
                label.setCompoundDrawablesRelative(icon, null, null, null);
            }
            cell.addView(label, new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT));
            cell.setContentDescription(StationText.translate(chip.label()));
            cell.setOnClickListener(view -> routeDialog(chip));
            LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(0, height, 1f);
            if (!first) {
                params.setMarginStart(ui.dp(12));
            }
            first = false;
            routes.addView(cell, params);
        }
        return routes;
    }

    private LinearLayout.LayoutParams routeRowParams() {
        LinearLayout.LayoutParams params = matchWrap();
        params.topMargin = ui.dp(HomeHeroLayout.GAP_DP);
        return params;
    }

    private int routeHeight() {
        TextView probe = ui.text(13);
        Paint.FontMetrics metrics = probe.getPaint().getFontMetrics();
        int text = (int) Math.ceil(metrics.descent - metrics.ascent);
        return Math.max(ui.dp(48), Math.max(text, ui.dp(18)) + ui.dp(8));
    }

    private void paintActions(LinearLayout parent, RedesignContract.HomeViewModel model, DeskFacts.SampleBundle bundle) {
        RedesignContract.ActionBarModel actions = model.actions();
        ui.actionPairBar(parent, false);
        Button primary = ui.pillButton(actions.primaryLabel(), ui.iconRes(actions.primaryIcon()), true,
                view -> primary(actions.primaryIntent(), bundle));
        Button pause = null;
        if (actions.showPause()) {
            pause = ui.pillButton("暂停", R.drawable.ic_pause, false, view -> {
                if (actions.pauseNeedsConfirm()) {
                    StationDialog.confirm(activity, R.drawable.ic_pause, "暂停工位？",
                            actions.pauseConfirmMessage().orElse("暂停会中断连接，保留你的能力开关。"),
                            "取消", "暂停工位", true, this::executePause);
                } else {
                    executePause();
                }
            });
        }
        alignActions(primary, pause);
    }

    private void alignActions(Button primary, Button secondary) {
        int height = actionHeight(primary, secondary != null);
        sizeAction(primary, height);
        if (secondary != null) {
            sizeAction(secondary, height);
        }
    }

    private int actionHeight(Button primary, boolean twoButtons) {
        Paint.FontMetrics metrics = primary.getPaint().getFontMetrics();
        int line = (int) Math.ceil(metrics.descent - metrics.ascent);
        int oneLine = Math.max(ui.dp(52), line + ui.dp(16));
        float text = primary.getPaint().measureText(primary.getText().toString());
        int extras = ui.dp(18 + 8 + 28);
        int gap = twoButtons ? ui.dp(11) : 0;
        int content = ui.dp(contentWidthDp(viewport()));
        int primaryWidth = twoButtons ? Math.round((content - gap) * 1.75f / 2.75f) : content;
        if (text + extras > primaryWidth) {
            return Math.max(oneLine, line * 2 + ui.dp(16));
        }
        return oneLine;
    }

    private void sizeAction(Button button, int height) {
        button.setMinWidth(0);
        button.setMinimumWidth(0);
        button.setMinHeight(height);
        button.setMinimumHeight(height);
        button.setGravity(Gravity.CENTER);
        button.setMaxLines(2);
        LinearLayout.LayoutParams params = (LinearLayout.LayoutParams) button.getLayoutParams();
        params.height = height;
        button.setLayoutParams(params);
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

    private int contentWidthDp(RedesignContract.Viewport viewport) {
        return Math.max(1, viewport.widthDp() - 2 * viewport.horizontalMarginDp());
    }

    private float density() {
        float density = activity.getResources().getDisplayMetrics().density;
        return density > 0f ? density : 1f;
    }

    private static LinearLayout.LayoutParams matchWrap() {
        return new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
    }
}
