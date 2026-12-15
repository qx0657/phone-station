package dev.phonestation;

import android.app.Activity;
import android.content.Intent;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.graphics.Typeface;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** 首页、能力和活动。能力页是功能、权限和远程范围的入口；旧页面仍可从处理入口打开。 */
final class StationDesk {
    static final int HOME = 0;
    static final int CAPABILITY = 1;
    static final int ACTIVITY = 2;
    /** 新首页。设备证据未齐时保持可关，旧卡片仍在。 */
    static final boolean HOME_PANE = true;
    /** 新能力页。关掉后回到原来的开关列表。 */
    static final boolean CAPABILITY_PANE = true;
    /** 新活动页。关掉后回到原来的回执列表。 */
    static final boolean HISTORY_PANE = true;

    private final Activity activity;
    private final StationChrome ui;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final View[] home = new View[2];
    private final LinearLayout computers;
    private final LinearLayout sharing;
    private final LinearLayout send;
    private final LinearLayout capabilities;
    private final LinearLayout activityPage;
    private final TextView computerBody;
    private final TextView recentBody;
    private final TextView shareBody;
    private final LinearLayout shareActions;
    private final LinearLayout activityList;
    private final TextView activityDetail;
    private final Map<String, StationChrome.Control> controls = new LinkedHashMap<>();
    private final Map<String, TextView> states = new LinkedHashMap<>();
    private final Map<String, TextView> macs = new LinkedHashMap<>();
    private final Map<String, View> handles = new LinkedHashMap<>();
    private boolean painting;
    private boolean saving;
    private int tab = HOME;
    private final HomePane homePane;
    private final CapabilityPane capabilityPane;
    private final HistoryPane historyPane;
    private final TextView pendingBody;
    private final android.widget.Button pendingButton;
    private final ActivitySelection selection = new ActivitySelection(ACTIVITY);
    private final ExecutorService activityReads = Executors.newSingleThreadExecutor(runnable -> {
        Thread thread = new Thread(runnable, "station-activity");
        thread.setDaemon(true);
        return thread;
    });

    StationDesk(Activity activity, StationChrome ui) {
        this.activity = activity;
        this.ui = ui;
        computers = ui.card();
        ui.groupTitle(computers, "已连接的电脑");
        computerBody = ui.paragraph(computers, "");
        recentBody = ui.paragraph(computers, "");
        sharing = ui.card();
        ui.groupTitle(sharing, "正在共享");
        shareBody = ui.paragraph(sharing, "");
        shareActions = new LinearLayout(activity);
        shareActions.setOrientation(LinearLayout.VERTICAL);
        sharing.addView(shareActions, new LinearLayout.LayoutParams(-1, -2));
        send = ui.card();
        ui.groupTitle(send, "发到 Mac");
        ui.paragraph(send, "把手机上的文件交给已经配对的电脑。");
        ui.action(send, "选择文件", false, view -> {
            if (activity instanceof MainActivity) {
                ((MainActivity) activity).startPick();
            }
        });
        pendingBody = ui.paragraph(send, "");
        pendingButton = ui.action(send, "请在原电脑核对", false, view -> { });
        pendingBody.setVisibility(View.GONE);
        pendingButton.setVisibility(View.GONE);
        capabilities = ui.card();
        ui.groupTitle(capabilities, "能力");
        ui.paragraph(capabilities, "开关是选择。缺权限时选择保留，处理入口仍在这一行。");
        addCapabilities();
        ui.paragraph(capabilities, "远程访问范围决定已配对的电脑能调用哪些已开启的能力。");
        ui.action(capabilities, "处理远程访问范围", false,
                view -> activity.startActivity(RemotePermissionsActivity.intent(activity, "")));
        activityPage = ui.card();
        ui.groupTitle(activityPage, "活动");
        ui.paragraph(activityPage, "时间、来源、操作、结果和回执编号。点开只查询原编号，不重新执行。剪贴板正文和通知正文不入库。");
        activityList = new LinearLayout(activity);
        activityList.setOrientation(LinearLayout.VERTICAL);
        activityPage.addView(activityList, new LinearLayout.LayoutParams(-1, -2));
        activityDetail = ui.paragraph(activityPage, "");
        capabilities.setVisibility(View.GONE);
        activityPage.setVisibility(View.GONE);
        homePane = new HomePane(activity, ui);
        capabilityPane = new CapabilityPane(activity, ui);
        historyPane = new HistoryPane(activity, ui);
    }

    void bindHome(View overview, View collaboration) {
        home[0] = overview;
        home[1] = collaboration;
    }

    void show(int next) {
        boolean reselectHistory = tab == ACTIVITY && next == ACTIVITY && HISTORY_PANE;
        selection.showPage(next);
        apply(next);
        if (next == ACTIVITY && !HISTORY_PANE) {
            scheduleActivity();
        } else if (reselectHistory) {
            historyPane.backToList();
        }
    }

    /** 活动详情先回列表。没有详情时不拦截系统返回。 */
    boolean back() {
        return tab == ACTIVITY && HISTORY_PANE && historyPane.backToList();
    }

    void restore(android.os.Bundle state) {
        if (state == null) {
            return;
        }
        int page = state.getInt("station_tab", HOME);
        selection.restore(page, state.getString("station_activity_id"), state.getString("station_activity_anchor"));
        apply(page);
        if (page == ACTIVITY && !HISTORY_PANE) {
            scheduleActivity();
        }
    }

    void save(android.os.Bundle state) {
        selection.anchor(Integer.toString(ui.scroll.getScrollY()));
        ActivitySelection.Saved saved = selection.save();
        state.putInt("station_tab", saved.page);
        if (saved.id != null) {
            state.putString("station_activity_id", saved.id);
        }
        state.putString("station_activity_anchor", saved.anchor);
    }

    void close() {
        selection.close();
        activityReads.shutdownNow();
        homePane.close();
        capabilityPane.close();
        historyPane.close();
    }

    private void apply(int next) {
        tab = next;
        boolean homeTab = next == HOME;
        boolean oldHome = homeTab && !HOME_PANE;
        for (View view : home) {
            if (view != null) {
                view.setVisibility(oldHome ? View.VISIBLE : View.GONE);
            }
        }
        computers.setVisibility(oldHome ? View.VISIBLE : View.GONE);
        sharing.setVisibility(oldHome ? View.VISIBLE : View.GONE);
        send.setVisibility(oldHome ? View.VISIBLE : View.GONE);
        capabilities.setVisibility(next == CAPABILITY && !CAPABILITY_PANE ? View.VISIBLE : View.GONE);
        activityPage.setVisibility(next == ACTIVITY && !HISTORY_PANE ? View.VISIBLE : View.GONE);
        homePane.setVisible(homeTab && HOME_PANE);
        capabilityPane.setVisible(next == CAPABILITY && CAPABILITY_PANE);
        historyPane.setVisible(next == ACTIVITY && HISTORY_PANE);
        ui.selectTab(next);
        if (next == CAPABILITY && !CAPABILITY_PANE) {
            paintCapabilities(HostProbe.current(activity));
        }
    }

    void render(HostProbe host) {
        computerBody.setText(StationText.translate(host.linked
                ? host.headline + "\n" + host.connectionType
                : "还没有连接的电脑"));
        paintSharing(host);
        paintCapabilities(host);
        if (tab == HOME && !HOME_PANE) {
            reloadRecent();
            refreshPending();
        }
        if (tab == HOME && HOME_PANE) {
            homePane.render();
        }
    }

    private void addCapabilities() {
        String[] keys = new String[FeaturePolicy.KEYS.length + 1];
        System.arraycopy(FeaturePolicy.KEYS, 0, keys, 0, FeaturePolicy.KEYS.length);
        keys[keys.length - 1] = StationFeatures.MICROPHONE;
        for (String key : keys) {
            boolean microphone = StationFeatures.MICROPHONE.equals(key);
            StationChrome.Control control = ui.switchRow(capabilities, microphone ? R.drawable.ic_status_mic : R.drawable.ic_status_permission,
                    microphone ? "允许电脑使用麦克风" : FeaturePolicy.title(key));
            controls.put(key, control);
            states.put(key, ui.paragraph(capabilities, ""));
            macs.put(key, ui.paragraph(capabilities, ""));
            View handle = ui.action(capabilities, "处理", false, view -> openHandle(key));
            handles.put(key, handle);
            control.toggle.setOnCheckedChangeListener((button, on) -> save(key, on));
        }
    }

    private void openHandle(String key) {
        if (StationFeatures.MICROPHONE.equals(key)) {
            activity.startActivity(new Intent(activity, ConnectionActivity.class));
            return;
        }
        activity.startActivity(new Intent(activity, PermissionActivity.class).putExtra("feature", key));
    }

    private void save(String key, boolean on) {
        if (painting || saving) {
            return;
        }
        saving = true;
        StationChrome.Control savingControl = controls.get(key);
        if (savingControl != null) {
            savingControl.setEnabled(false);
        }
        new Thread(() -> {
            String failure = null;
            try {
                if (!StationFeatures.set(activity, key, on)) {
                    failure = "设置未保存，请重试";
                }
            } catch (RuntimeException error) {
                failure = error.getMessage();
            }
            String result = failure;
            handler.post(() -> {
                saving = false;
                if (savingControl != null) {
                    savingControl.setEnabled(true);
                }
                if (activity.isDestroyed()) {
                    return;
                }
                if (result != null) {
                    states.get(key).setText(StationText.translate(result));
                }
                paintCapabilities(HostProbe.current(activity));
                if (result == null && on && !StationFeatures.MICROPHONE.equals(key) && activity.hasWindowFocus()) {
                    FeatureReadiness.prompt(activity, key);
                }
            });
        }, "station-capability").start();
    }

    private void paintCapabilities(HostProbe host) {
        painting = true;
        for (String key : controls.keySet()) {
            boolean on = StationFeatures.selected(activity, key);
            if (!saving) {
                controls.get(key).toggle.setChecked(on);
            }
            controls.get(key).setEnabled(!saving);
            ui.paintOn(controls.get(key).mark, on);
            boolean microphone = StationFeatures.MICROPHONE.equals(key);
            String reason = microphone ? MicrophoneProvider.summary(activity) : FeatureReadiness.reason(activity, key);
            states.get(key).setText(StationText.translate(reason));
            boolean needs = microphone
                    ? on && StationFeatures.master(activity) && "wireless".equals(MicrophoneProvider.eligibility(activity))
                    : on && StationFeatures.master(activity) && !"已开启".equals(reason);
            handles.get(key).setVisibility(needs ? View.VISIBLE : View.GONE);
            String mac = !host.linked ? "还没有连接的电脑"
                    : microphone ? host.connectionType + " · 本机麦克风"
                    : host.connectionType + (RemoteStore.permission(activity, FeaturePolicy.scope(key)) ? " · 远程可用" : " · 远程未授权");
            macs.get(key).setText(StationText.translate(mac));
        }
        painting = false;
    }

    private void paintSharing(HostProbe host) {
        shareActions.removeAllViews();
        String from = host.linked ? host.connectionType : "还没有连接的电脑";
        StringBuilder text = new StringBuilder();
        boolean recording = MicrophoneProvider.isRecording();
        text.append(recording ? "麦克风：电脑正在使用\n从 " : "麦克风：没有检测到正在收音\n从 ")
                .append(from)
                .append(recording ? "\n停止：首页的停止并关闭麦克风共享" : "\n停止：现在不用停");
        String screen = ProjectionSessions.activeState();
        String screenId = ProjectionSessions.activeId();
        String screenLabel = "没有检测到正在投屏";
        if ("confirming".equals(screen)) {
            screenLabel = "等待你确认投屏";
        } else if ("starting".equals(screen)) {
            screenLabel = "正在启动投屏";
        } else if ("capturing".equals(screen)) {
            screenLabel = "正在共享屏幕";
        } else if ("stopping".equals(screen)) {
            screenLabel = "正在停止";
        } else if ("verify".equals(screen)) {
            screenLabel = "无法确认已经停止";
        }
        text.append("\n\n屏幕：").append(screenLabel);
        text.append("\n从 ").append(from);
        text.append("\n停止：").append(screenId.isEmpty() ? "从电脑停止。不绕过 FLAG_SECURE。" : "下面的停止投屏。不绕过 FLAG_SECURE。");
        if (!screenId.isEmpty()) {
            ui.action(shareActions, "停止投屏", false, view -> {
                ProjectionSessions.requestStop(screenId);
                render(HostProbe.current(activity));
            });
        }
        text.append("\n\n摄像头：没有检测到正在拍摄");
        text.append("\n标准模式要在手机上确认。增强模式的 scrcpy 摄像头源未验证。");
        text.append("\n停止：还没有打开时不用停。");
        text.append("\n\n终端：没有从这页看到正在运行的会话");
        text.append("\n从 ").append(from);
        text.append("\n停止：在电脑上关闭终端。");
        shareBody.setText(StationText.translate(text.toString()));
    }

    private void refreshPending() {
        if (activityReads.isShutdown()) {
            return;
        }
        activityReads.execute(() -> {
            String line = "";
            java.util.UUID id = null;
            boolean broken = false;
            try {
                SendContract.Recovery recovery = FileMcpService.sendJournal(activity).read();
                if (recovery.status() != SendContract.StoreResult.OK) {
                    broken = true;
                } else if (!recovery.entries().isEmpty()) {
                    id = recovery.entries().get(0).id();
                    line = "请在原电脑核对";
                }
            } catch (RuntimeException error) {
                broken = true;
            }
            java.util.UUID shown = id;
            boolean failed = broken;
            String text = line;
            handler.post(() -> {
                if (activity.isDestroyed() || HOME_PANE) {
                    return;
                }
                if (failed) {
                    pendingBody.setText(StationText.translate("暂时无法确认"));
                    pendingBody.setVisibility(View.VISIBLE);
                    pendingButton.setVisibility(View.GONE);
                    return;
                }
                if (shown == null) {
                    pendingBody.setVisibility(View.GONE);
                    pendingButton.setVisibility(View.GONE);
                    return;
                }
                pendingBody.setText(StationText.translate(text));
                pendingBody.setVisibility(View.VISIBLE);
                pendingButton.setVisibility(View.VISIBLE);
                pendingButton.setOnClickListener(view -> activity.startActivity(ShareActivity.pending(activity, shown)));
            });
        });
    }

    private void reloadRecent() {
        new Thread(() -> {
            String line = "最近活动还没有记录。";
            try {
                Json listed = ActivityLog.list(ActivityLog.receiptRoot);
                if (listed.get("listed").boolValue() && !listed.get("items").array().isEmpty()) {
                    Json item = listed.get("items").array().get(0);
                    line = "最近活动：" + item.get("action").string() + " · " + item.get("result").string();
                }
            } catch (RuntimeException error) {
                line = error.getMessage();
            }
            String shown = line;
            handler.post(() -> {
                if (!activity.isDestroyed()) {
                    recentBody.setText(StationText.translate(shown));
                }
            });
        }, "station-recent").start();
    }

    private void reloadActivity(String id) {
        selection.select(id);
        scheduleActivity();
    }

    private void scheduleActivity() {
        if (activityReads.isShutdown() || !selection.claim()) {
            return;
        }
        try {
            activityReads.execute(this::readActivity);
        } catch (RuntimeException error) {
            selection.release();
        }
    }

    private void readActivity() {
        try {
            while (!activity.isDestroyed()) {
                ActivitySelection.Ticket ticket = selection.take();
                if (ticket == null) {
                    if (selection.stillPending()) {
                        continue;
                    }
                    break;
                }
                Json listed = null;
                String failure = "";
                boolean missing = false;
                try {
                    listed = ActivityLog.list(ActivityLog.receiptRoot, ticket.id);
                } catch (FileFailure error) {
                    missing = ActivitySelection.MISSING.equals(error.getMessage());
                    if (!missing) {
                        failure = error.getMessage();
                    }
                } catch (RuntimeException error) {
                    failure = error.getMessage();
                }
                Json ready = listed;
                String message = failure;
                boolean gone = missing;
                handler.post(() -> deliverActivity(ticket, ready, message, gone));
            }
        } finally {
            selection.release();
            if (selection.stillPending() && !activity.isDestroyed()) {
                handler.post(this::scheduleActivity);
            }
        }
    }

    private void deliverActivity(ActivitySelection.Ticket ticket, Json listed, String failure, boolean missing) {
        if (!selection.accept(ticket, !activity.isDestroyed())) {
            return;
        }
        if (missing) {
            selection.missing(ticket, !activity.isDestroyed());
            activityDetail.setText(StationText.translate(selection.notice()));
            scheduleActivity();
            return;
        }
        paintActivity(listed, failure, ticket.id);
    }

    private void paintActivity(Json listed, String failure, String lookup) {
        activityList.removeAllViews();
        if (listed == null) {
            activityDetail.setText(StationText.translate(failure));
            return;
        }
        if (!listed.get("listed").boolValue()) {
            activityDetail.setText(StationText.translate(listed.get("note").string()));
            return;
        }
        String headline = lookup == null || lookup.isEmpty()
                ? (selection.notice().isEmpty() ? listed.get("note").string() : selection.notice())
                : "回执 " + lookup;
        activityDetail.setText(StationText.translate(headline));
        for (Json item : listed.get("items").array()) {
            String id = item.get("id").string();
            String kind = item.get("sourceKind").string();
            String who = "person".equals(kind) ? "人" : "ai".equals(kind) ? "AI" : "Mac";
            String source = item.get("source").string();
            long time = item.get("time").longValue();
            String when = android.text.format.DateFormat.format("yyyy-MM-dd HH:mm", time).toString();
            String label = when + " · " + who + (source.isEmpty() ? "" : " " + source)
                    + "\n" + item.get("action").string() + " · " + item.get("result").string()
                    + "\n" + id;
            Button button = ui.textAction(label, view -> reloadActivity(id));
            button.setGravity(android.view.Gravity.START);
            boolean chosen = id.equals(selection.selectedId());
            button.setSelected(chosen);
            button.setTypeface(chosen ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
            activityList.addView(button, new LinearLayout.LayoutParams(-1, -2));
            if (chosen) {
                button.requestFocus();
            }
        }
    }
}
