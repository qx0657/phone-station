package dev.phonestation;

import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.InputFilter;
import android.text.InputType;
import android.view.View;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;
import rikka.shizuku.Shizuku;

/**
 * Configures and controls the built-in loopback-ADB privileged helper:
 * 6-digit wireless debugging pairing, explicit auto-keep toggle, manual start/stop,
 * and optional Shizuku fallback entry.
 */
public final class BuiltInHelperActivity extends StationActivity {
    private static final int REQUEST_SHIZUKU = 4;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private StationChrome ui;
    private TextView channelState;
    private TextView pairState;
    private StationChrome.Control autoKeep;
    private StationChrome.Notice notice;
    private Button startButton;
    private Button stopButton;
    private StationChrome.Link pairToggle;
    private LinearLayout pairForm;
    private TextView mdnsHint;
    private EditText portField;
    private EditText codeField;
    private Button pairButton;
    private Button clearPairButton;
    private StationChrome.Link shizukuLink;
    private boolean pairExpanded;
    private boolean updatingAutoKeep;
    private boolean busy;
    private boolean active;
    private int discoveredPort;
    private String feedback = "";
    private boolean feedbackError;
    private LocalAdbMdns pairingMdns;

    private final Runnable connectionChanged = () -> { if (active) { render(); } };
    private final Shizuku.OnBinderReceivedListener shizukuBinder = () -> { if (active) { render(); } };
    private final Shizuku.OnRequestPermissionResultListener shizukuPermission =
            (code, result) -> { if (active) { render(); } };

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        ui = new StationChrome(this);
        ui.back("特权服务");
        pairExpanded = saved != null ? saved.getBoolean("pair_expanded", false) : !LocalAdbStore.paired(this);

        LinearLayout statusCard = ui.card();
        ui.groupTitle(statusCard, "内置特权服务");
        channelState = ui.valueRow(statusCard, "当前状态");
        channelState.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        ui.hairline(statusCard, 16);
        pairState = ui.valueRow(statusCard, "本机无线配对");
        ui.hairline(statusCard, 16);
        autoKeep = ui.switchRow(statusCard, R.drawable.ic_status_keep, "自动保持特权服务");
        autoKeep.toggle.setOnCheckedChangeListener((button, checked) -> {
            if (updatingAutoKeep || busy) { return; }
            onAutoKeepChanged(checked);
        });
        ui.paragraph(statusCard, "开机连上已信任 Wi-Fi 或特权服务意外停止时，自动经本机无线调试重新拉起。暂停手机工位时会同步停止，恢复后自动拉起。");
        notice = ui.notice(statusCard);
        notice.view.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        startButton = ui.action(statusCard, "启动特权服务", true, view -> startHelper());
        stopButton = ui.action(statusCard, "停止特权服务", false, view -> stopHelper());

        LinearLayout pairCard = ui.card();
        pairToggle = ui.statusLinkRow(pairCard, R.drawable.ic_status_wireless, "本机无线调试配对",
                "一次配对后可免 Shizuku 运行", view -> {
                    pairExpanded = !pairExpanded;
                    paintPairExpanded();
                    syncPairingMdns();
                });
        pairForm = new LinearLayout(this);
        pairForm.setOrientation(LinearLayout.VERTICAL);
        pairCard.addView(pairForm);
        ui.paragraph(pairForm, "连接 Wi-Fi 并打开系统「开发者选项 → 无线调试 → 使用配对码配对设备」，将弹窗中的 6 位配对码填到下方。可分屏同时查看。");
        ui.action(pairForm, "打开开发者选项", false, view -> openDeveloperOptions());
        mdnsHint = ui.paragraph(pairForm, "正在查找本机配对端口…");
        portField = ui.field(pairForm, "配对端口", "自动发现，也可手动填写", false);
        portField.setInputType(InputType.TYPE_CLASS_NUMBER);
        portField.setFilters(new InputFilter[] {new InputFilter.LengthFilter(5)});
        codeField = ui.field(pairForm, "6 位配对码", "6 位数字", true);
        codeField.setInputType(InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_VARIATION_PASSWORD);
        codeField.setFilters(new InputFilter[] {new InputFilter.LengthFilter(6)});
        codeField.setImeOptions(EditorInfo.IME_ACTION_DONE | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        codeField.setOnEditorActionListener((v, actionId, event) -> {
            if (actionId != EditorInfo.IME_ACTION_DONE) { return false; }
            submitPair();
            return true;
        });
        if (saved != null) {
            portField.setText(saved.getString("port_draft", ""));
        }
        pairButton = ui.action(pairForm, "完成本机配对", true, view -> submitPair());
        clearPairButton = ui.action(pairForm, "清除本机配对", false, view -> confirmClearPairing());

        StationChrome.Disclosure details = ui.disclosure("兼容与系统说明", false);
        ui.paragraph(details.body, "内置特权服务优先使用；未启用内置服务时仍兼容已授权的 Shizuku。");
        ui.paragraph(details.body, "非 Root 手机重启后需连上已信任 Wi-Fi 并保持 USB 调试开启。荣耀手机请到「权限与检查 → 自启动」设为手动管理并允许自启动与后台活动。");
        shizukuLink = ui.statusLinkRow(details.body, R.drawable.ic_status_permission, "Shizuku 兼容通道",
                view -> openShizukuFallback());
        ui.statusLinkRow(details.body, R.drawable.ic_status_permission, "权限与检查",
                view -> startActivity(new Intent(this, PermissionActivity.class)));

        Shizuku.addBinderReceivedListenerSticky(shizukuBinder);
        Shizuku.addRequestPermissionResultListener(shizukuPermission);
        ui.restoreDisplayState(saved);
        paintPairExpanded();
        render();
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        state.putBoolean("pair_expanded", pairExpanded);
        state.putString("port_draft", portField.getText().toString());
        ui.saveDisplayState(state);
        super.onSaveInstanceState(state);
    }

    @Override protected void onResume() {
        super.onResume();
        active = true;
        StationConnectionEvents.add(connectionChanged);
        syncPairingMdns();
        render();
    }

    @Override protected void onPause() {
        active = false;
        StationConnectionEvents.remove(connectionChanged);
        stopPairingMdns();
        super.onPause();
    }

    @Override protected void onDestroy() {
        stopPairingMdns();
        Shizuku.removeBinderReceivedListener(shizukuBinder);
        Shizuku.removeRequestPermissionResultListener(shizukuPermission);
        handler.removeCallbacksAndMessages(null);
        super.onDestroy();
    }

    private void onAutoKeepChanged(boolean checked) {
        feedback = "";
        feedbackError = false;
        if (!LocalAdbStore.setAutoKeep(this, checked)) {
            feedback = "自动保持未能保存，请重试。";
            feedbackError = true;
            render();
            return;
        }
        if (checked) {
            if (!LocalAdbStore.paired(this)) {
                feedback = "已开启自动保持偏好；完成本机无线调试配对后生效。";
                feedbackError = false;
                pairExpanded = true;
                paintPairExpanded();
                syncPairingMdns();
            } else {
                if (!KeeperEngine.canWrite(this)) {
                    startActivity(new Intent(this, PermissionActivity.class));
                }
                KeeperService.start(this);
                BuiltInHelperManager.tick(this);
            }
        } else if (!KeeperService.needed(this)) {
            stopService(new Intent(this, KeeperService.class));
            KeeperAlarm.cancel(this);
        }
        StationNotifications.connectionChanged();
        render();
    }

    private void startHelper() {
        if (busy) { return; }
        busy = true;
        feedback = "正在经本机无线调试启动内置特权服务…";
        feedbackError = false;
        render();
        BuiltInHelperManager.startAsync(this, true, (ok, msg) -> {
            busy = false;
            if (isDestroyed()) { return; }
            feedback = msg;
            feedbackError = !ok;
            render();
        });
    }

    private void stopHelper() {
        if (busy) { return; }
        BuiltInHelperManager.stop(this);
        feedback = "内置特权服务已停止。";
        feedbackError = false;
        render();
    }

    private void submitPair() {
        if (busy) { return; }
        String code = codeField.getText().toString().trim();
        String portRaw = portField.getText().toString().trim();
        int port = 0;
        if (!portRaw.isEmpty()) {
            try {
                port = Integer.parseInt(portRaw);
            } catch (NumberFormatException bad) {
                feedback = "端口号应为 1–65535 的数字。";
                feedbackError = true;
                render();
                return;
            }
            if (port <= 0 || port > 65535) {
                feedback = "端口号应为 1–65535 的数字。";
                feedbackError = true;
                render();
                return;
            }
        } else if (discoveredPort > 0) {
            port = discoveredPort;
        }
        busy = true;
        feedback = "正在完成本机无线调试配对…";
        feedbackError = false;
        codeField.setText("");
        render();
        BuiltInHelperManager.pairAsync(this, code, port, (ok, msg) -> {
            busy = false;
            if (isDestroyed()) { return; }
            feedback = msg;
            feedbackError = !ok;
            if (ok) {
                pairExpanded = false;
                paintPairExpanded();
                stopPairingMdns();
                if (LocalAdbStore.autoKeep(this) && StationFeatures.master(this)) {
                    KeeperService.start(this);
                    BuiltInHelperManager.tick(this);
                }
            }
            render();
        });
    }

    private void confirmClearPairing() {
        StationDialog.confirm(this, R.drawable.ic_status_wireless, "清除本机配对",
                "会删除保存在本机的无线调试配对密钥、关闭自动保持并停止当前内置特权服务。之后如需使用需重新输入 6 位配对码。",
                "取消", "清除", true, () -> {
                    BuiltInHelperManager.clearPairing(this);
                    feedback = "已清除本机配对。";
                    feedbackError = false;
                    pairExpanded = true;
                    paintPairExpanded();
                    syncPairingMdns();
                    render();
                });
    }

    private void openDeveloperOptions() {
        Intent intent = new Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS);
        intent.putExtra(":settings:fragment_args_key", "toggle_adb_wireless");
        try {
            startActivity(intent);
        } catch (ActivityNotFoundException | SecurityException error) {
            try {
                startActivity(new Intent(Settings.ACTION_SETTINGS));
            } catch (ActivityNotFoundException ignored) {
                Toast.makeText(this, StationText.translate("请手动打开系统「开发者选项 → 无线调试」。"), Toast.LENGTH_LONG).show();
            }
        }
    }

    private void openShizukuFallback() {
        PermissionCopy.ShizukuState state = ShizukuLink.readShizukuOnly(this);
        if (state == PermissionCopy.ShizukuState.DENIED) {
            try {
                Shizuku.requestPermission(REQUEST_SHIZUKU);
                return;
            } catch (RuntimeException ignored) {}
        }
        if (ShizukuLink.installed(this)) {
            Intent intent = new Intent();
            intent.setClassName(ShizukuLink.MANAGER, "moe.shizuku.manager.MainActivity");
            try {
                startActivity(intent);
                return;
            } catch (ActivityNotFoundException | SecurityException ignored) {}
        }
        Toast.makeText(this, StationText.translate("未安装 Shizuku；可直接使用上方的内置特权服务。"), Toast.LENGTH_LONG).show();
    }

    private void syncPairingMdns() {
        if (!active || !pairExpanded) {
            stopPairingMdns();
            return;
        }
        if (pairingMdns != null) { return; }
        discoveredPort = 0;
        mdnsHint.setText(StationText.translate("正在查找本机配对端口…"));
        pairingMdns = new LocalAdbMdns(this, LocalAdbMdns.TLS_PAIRING, port -> handler.post(() -> {
            if (!active || isDestroyed()) { return; }
            discoveredPort = port;
            mdnsHint.setText(StationText.translate("已发现本机配对端口：" + port));
            if (portField.getText().toString().trim().isEmpty()) {
                portField.setText(Integer.toString(port));
            }
        }));
        pairingMdns.start();
    }

    private void stopPairingMdns() {
        LocalAdbMdns current = pairingMdns;
        pairingMdns = null;
        if (current != null) {
            current.stop();
        }
    }

    private void paintPairExpanded() {
        pairForm.setVisibility(pairExpanded ? View.VISIBLE : View.GONE);
        pairToggle.chevron.setRotation(pairExpanded ? 270 : 90);
        pairToggle.row.setContentDescription(StationText.translate("本机无线调试配对，" + (pairExpanded ? "收起" : "展开")));
        pairToggle.row.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        if (Build.VERSION.SDK_INT >= 30) {
            pairToggle.row.setStateDescription(StationText.translate(pairExpanded ? "已展开" : "已折叠"));
        }
    }

    private void render() {
        BuiltInHelperPolicy.Snapshot snap = BuiltInHelperManager.snapshot(this);
        boolean master = StationFeatures.master(this);
        String statusText;
        int statusColor;
        if (!master) {
            statusText = "手机工位已暂停";
            statusColor = ui.muted();
        } else if (snap.builtInAlive()) {
            statusText = "内置运行中 · " + (snap.uid == 0 ? "root" : "shell");
            statusColor = ui.held();
        } else if (snap.state == BuiltInHelperPolicy.State.STARTING || busy) {
            statusText = "正在启动…";
            statusColor = ui.waiting();
        } else if (snap.shizukuFallbackRunning) {
            statusText = "Shizuku 运行中";
            statusColor = ui.held();
        } else if (snap.paired) {
            statusText = "未启动";
            statusColor = ui.waiting();
        } else {
            statusText = "未配对";
            statusColor = ui.waiting();
        }
        channelState.setText(StationText.translate(statusText));
        channelState.setTextColor(statusColor);

        pairState.setText(StationText.translate(snap.paired ? "已配对" : "未配对"));
        pairState.setTextColor(snap.paired ? ui.held() : ui.muted());
        pairToggle.value.setText(StationText.translate(snap.paired ? "已配对" : "去配对"));
        pairToggle.value.setTextColor(snap.paired ? ui.held() : ui.waiting());
        ui.paintOn(pairToggle.mark, snap.paired);

        updatingAutoKeep = true;
        autoKeep.toggle.setChecked(snap.autoKeep);
        updatingAutoKeep = false;
        ui.paintOn(autoKeep.mark, snap.autoKeep);
        autoKeep.setEnabled(!busy);

        boolean canStart = master && snap.paired && !snap.builtInAlive() && !busy && !BuiltInHelperManager.starting();
        startButton.setVisibility(snap.paired && !snap.builtInAlive() ? View.VISIBLE : View.GONE);
        startButton.setEnabled(canStart);
        stopButton.setVisibility(snap.builtInAlive() ? View.VISIBLE : View.GONE);
        stopButton.setEnabled(!busy);
        pairButton.setEnabled(!busy);
        clearPairButton.setVisibility(snap.paired ? View.VISIBLE : View.GONE);
        clearPairButton.setEnabled(!busy);

        String noticeLine = !feedback.isEmpty() ? feedback : !master ? "手机工位已暂停。在首页恢复使用后，自动保持会重新拉起内置特权服务。" : snap.lastError;
        boolean showError = !feedback.isEmpty() ? feedbackError : !snap.lastError.isEmpty() && !snap.builtInAlive();
        if (noticeLine.isEmpty()) {
            notice.view.setVisibility(View.GONE);
        } else {
            notice.view.setVisibility(View.VISIBLE);
            notice.view.setText(StationText.translate(noticeLine));
            int tone = showError ? getColor(R.color.error) : (snap.builtInAlive() ? ui.held() : ui.waiting());
            notice.view.setTextColor(tone);
            notice.fill.setColor((tone & 0x00FFFFFF) | 0x1A000000);
        }

        PermissionCopy.ShizukuState shizuku = ShizukuLink.readShizukuOnly(this);
        String shizukuLabel = shizuku == PermissionCopy.ShizukuState.GRANTED ? "已授权"
                : shizuku == PermissionCopy.ShizukuState.DENIED ? "未授权"
                : shizuku == PermissionCopy.ShizukuState.STOPPED ? "未启动" : "未安装";
        shizukuLink.value.setText(StationText.translate(shizukuLabel));
        shizukuLink.value.setTextColor(shizuku == PermissionCopy.ShizukuState.GRANTED ? ui.held() : ui.muted());
        ui.paintOn(shizukuLink.mark, shizuku == PermissionCopy.ShizukuState.GRANTED);
    }
}
