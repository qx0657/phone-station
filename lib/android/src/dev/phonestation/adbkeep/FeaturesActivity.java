package dev.phonestation.adbkeep;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.LinkedHashMap;
import java.util.Map;

/** Every child switch displays the saved choice, including when permission is missing. */
public final class FeaturesActivity extends StationActivity {
    static final String EXTRA_GROUP = "feature_group";
    private StationChrome ui;
    private TextView summary;
    private String feedbackKey = "";
    private String feedbackMessage = "";
    private boolean feedbackError;
    private boolean painting;
    private boolean saving;
    private boolean active;
    private final Map<String, StationChrome.Control> controls = new LinkedHashMap<>();
    private final Map<String, TextView> states = new LinkedHashMap<>();
    private final Map<String, View> permissionLinks = new LinkedHashMap<>();
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable connectionChanged = () -> { if (active) { paint(); } };
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        String group = getIntent().getStringExtra(EXTRA_GROUP);
        boolean focused = group != null && FeaturePolicy.groupKeys(group).length > 0;
        ui = new StationChrome(this); ui.back(focused ? FeaturePolicy.groupTitle(group) : "功能管理");
        LinearLayout overview = ui.card(); summary = ui.paragraph(overview, "");
        ui.paragraph(overview, "按需开启功能。在首页暂停或恢复使用，所有选择都会保留。");
        if (!focused) {
            LinearLayout collaboration = ui.card(); ui.groupTitle(collaboration, "通知与剪贴板");
            add(collaboration, "clipboard"); add(collaboration, "notifications"); add(collaboration, "alerts");
            ui.linkRow(collaboration, R.drawable.ic_status_notify, "通知应用、显示方式与铃声", v -> startActivity(new Intent(this, NotificationActivity.class)));
            ui.linkRow(collaboration, R.drawable.ic_status_clipboard, "剪贴板同步设置", v -> startActivity(new Intent(this, ClipboardActivity.class)));
        }
        for (String category : focused ? new String[] {group} : FeaturePolicy.MCP_GROUPS) {
            LinearLayout card = ui.card();
            ui.groupTitle(card, FeaturePolicy.groupTitle(category));
            for (String key : FeaturePolicy.groupKeys(category)) { add(card, key); }
            if ("files".equals(category)) { ui.paragraph(card, "文件修改包含永久删除，删除的文件不进回收站。"); }
            if ("commands".equals(category)) {
                ui.paragraph(card, "使用已启动并授权的 Shizuku 执行命令和安装应用。远程安装还需允许文件读取和修改。");
            }
        }
        if (!focused) {
            LinearLayout local = ui.card();
            ui.groupTitle(local, "本地无线调试");
            add(local, StationFeatures.MICROPHONE);
            ui.paragraph(local, "Mac 应用使用这支麦克风时开始收音，释放后停止。这是增强模式。");
            ui.linkRow(local, R.drawable.ic_status_mic, "在这台手机上开始收音", view -> startActivity(new Intent(this, AppMicrophoneActivity.class)));
            ui.paragraph(local, "标准模式在手机上点开始，经局域网把声音送给已配对的电脑。没有记住的电脑时不会假装已经送出。");
        }
        LinearLayout access = ui.card();
        ui.linkRow(access, R.drawable.ic_status_permission, "远程访问范围", v -> startActivity(RemotePermissionsActivity.intent(this, "")));
        ui.paragraph(access, "远程访问范围决定可信远程电脑可以调用哪些已开启功能。系统权限决定功能是否就绪。");
        paint();
    }
    private void add(LinearLayout parent, String key) {
        boolean microphone = StationFeatures.MICROPHONE.equals(key);
        StationChrome.Control control = ui.switchRow(parent,
                microphone ? R.drawable.ic_status_mic : R.drawable.ic_status_permission,
                microphone ? "允许电脑使用麦克风" : FeaturePolicy.title(key));
        controls.put(key, control); states.put(key, ui.paragraph(parent, ""));
        states.get(key).setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        if (microphone) {
            permissionLinks.put(key, ui.statusLinkRow(parent, R.drawable.ic_status_wireless, "连接设置",
                    v -> startActivity(new Intent(this, ConnectionActivity.class))).row);
        } else {
            permissionLinks.put(key, ui.statusLinkRow(parent, R.drawable.ic_status_permission, "处理权限与访问范围",
                    v -> startActivity(new Intent(this, PermissionActivity.class).putExtra("feature", key))).row);
        }
        control.toggle.setOnCheckedChangeListener((button, on) -> {
            if (painting || saving) { return; }
            saving = true;
            for (StationChrome.Control item : controls.values()) { item.setEnabled(false); }
            feedbackKey = key; feedbackMessage = "正在保存…"; feedbackError = false; paint();
            new Thread(() -> {
                String failure = null;
                try { if (!StationFeatures.set(this, key, on)) { throw new FileFailure("设置未保存，请重试"); } }
                catch (RuntimeException error) { failure = error.getMessage(); }
                final String result = failure;
                handler.post(() -> {
                    saving = false;
                    if (isDestroyed()) { return; }
                    feedbackMessage = result != null ? result : !StationFeatures.master(this) ? "已保存，恢复使用后生效。" : "";
                    feedbackError = result != null;
                    paint(); if (result == null && on && !microphone && hasWindowFocus()) { FeatureReadiness.prompt(this, key); }
                });
            }, "station-feature").start();
        });
    }
    @Override protected void onResume() {
        super.onResume(); active = true; StationConnectionEvents.add(connectionChanged); paint();
    }
    @Override protected void onPause() {
        active = false; StationConnectionEvents.remove(connectionChanged); super.onPause();
    }
    private void paint() {
        summary.setText(StationText.translate(StationFeatures.master(this) ? "手机工位已开启 · 按需选择功能" : "手机工位已暂停 · 子开关选择已保留"));
        painting = true;
        for (String key : controls.keySet()) {
            boolean on = StationFeatures.selected(this, key);
            if (!saving || !key.equals(feedbackKey)) { controls.get(key).toggle.setChecked(on); }
            ui.paintOn(controls.get(key).mark, on);
            controls.get(key).setEnabled(!saving);
            boolean microphone = StationFeatures.MICROPHONE.equals(key);
            String reason = microphone ? MicrophoneProvider.summary(this) : FeatureReadiness.reason(this, key);
            boolean needsAction = microphone
                    ? on && StationFeatures.master(this) && "wireless".equals(MicrophoneProvider.eligibility(this))
                    : on && StationFeatures.master(this) && !"已开启".equals(reason);
            boolean feedbackVisible = key.equals(feedbackKey) && !feedbackMessage.isEmpty();
            states.get(key).setText(StationText.translate(feedbackVisible ? feedbackMessage : reason.replaceFirst("^已开启 · ", "")));
            states.get(key).setVisibility((microphone && on) || needsAction || feedbackVisible ? View.VISIBLE : View.GONE);
            View permissionLink = permissionLinks.get(key);
            if (permissionLink != null) { permissionLink.setVisibility(needsAction ? View.VISIBLE : View.GONE); }
            int stateColor;
            if (feedbackVisible) {
                stateColor = feedbackError ? getColor(R.color.error) : ui.muted();
            } else if (microphone) {
                MicrophoneLease.Tone tone = MicrophoneProvider.summaryTone(this);
                stateColor = tone == MicrophoneLease.Tone.ACTIVE ? ui.held()
                        : tone == MicrophoneLease.Tone.NEUTRAL ? ui.muted() : ui.waiting();
            } else {
                stateColor = ui.waiting();
            }
            states.get(key).setTextColor(stateColor);
        }
        painting = false;
    }
}
