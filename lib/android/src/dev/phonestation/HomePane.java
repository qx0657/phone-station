package dev.phonestation;

import android.app.Activity;
import android.content.Intent;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;

/** 首页只留正在使用、连接、一个主动作和待核对。设置仍在标题栏。 */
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
    private final LinearLayout card;
    private final TextView usageBody;
    private final Button stop;
    private final TextView connectionBody;
    private final Button primary;
    private final Button connectionSettings;
    private final Button pause;
    private final TextView pendingBody;
    private final Button pendingButton;
    private DeskContract.Primary shown = DeskContract.Primary.CHECK_CONNECTION;
    private String stopId = "";
    private boolean stopMicrophone;
    private UUID pendingId;
    private boolean loading;
    private boolean again;

    HomePane(Activity activity, StationChrome ui) {
        this.activity = activity;
        this.ui = ui;
        this.facts = new DeskFacts(activity);
        card = ui.card();
        usageBody = ui.paragraph(card, "");
        stop = ui.action(card, "停止并关闭麦克风共享", false, view -> stopSharing());
        connectionBody = ui.paragraph(card, "暂时无法确认");
        primary = ui.action(card, "检查连接", true, view -> primary());
        connectionSettings = ui.action(card, "连接设置", false,
                view -> activity.startActivity(new Intent(activity, ConnectionActivity.class)));
        pause = ui.action(card, "暂停", false, view -> new Thread(
                () -> StationFeatures.setMaster(activity, false), "station-pause").start());
        pendingBody = ui.paragraph(card, "");
        pendingButton = ui.action(card, "请在原电脑核对", false, view -> openPending());
        ui.statusLinkRow(card, R.drawable.ic_status_clipboard, "共享剪贴板",
                view -> activity.startActivity(new Intent(activity, ClipboardActivity.class)));
        ui.statusLinkRow(card, R.drawable.ic_status_notify, "通知",
                view -> activity.startActivity(new Intent(activity, NotificationActivity.class)));
        ui.statusLinkRow(card, R.drawable.ic_status_mcp, "MCP 服务",
                view -> activity.startActivity(new Intent(activity, McpHelpActivity.class)));
        ui.paragraph(card, "开启后仅影响本地 MCP");
        stop.setVisibility(View.GONE);
        pendingBody.setVisibility(View.GONE);
        pendingButton.setVisibility(View.GONE);
        card.setVisibility(View.GONE);
    }

    void setVisible(boolean visible) {
        card.setVisibility(visible ? View.VISIBLE : View.GONE);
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
                sampled = facts.sample(DeskContract.Tab.HOME, token);
            } catch (RuntimeException error) {
                sampled = null;
            }
            DeskContract.Facts shownFacts = sampled;
            handler.post(() -> {
                loading = false;
                if (activity.isDestroyed() || token != revision.get()) {
                    return;
                }
                if (shownFacts != null) {
                    paint(shownFacts);
                } else {
                    connectionBody.setText(StationText.translate("暂时无法确认"));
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
        DeskContract.Usage active = null;
        for (DeskContract.Usage usage : sampled.usage()) {
            if (usage.phase() == DeskContract.Use.ACTIVE || usage.phase() == DeskContract.Use.STARTING
                    || usage.phase() == DeskContract.Use.CONFIRMING || usage.phase() == DeskContract.Use.STOPPING
                    || usage.phase() == DeskContract.Use.VERIFY_STOP) {
                active = usage;
                break;
            }
        }
        if (active == null) {
            usageBody.setVisibility(View.GONE);
            stop.setVisibility(View.GONE);
            stopId = "";
            stopMicrophone = false;
        } else {
            usageBody.setVisibility(View.VISIBLE);
            usageBody.setText(StationText.translate(usageLabel(active)));
            stopMicrophone = active.media() == DeskContract.Media.MICROPHONE;
            stopId = active.key().map(DeskContract.SessionKey::id).orElse("");
            boolean showStop = active.canStop() && (stopMicrophone || !stopId.isEmpty());
            stop.setVisibility(showStop ? View.VISIBLE : View.GONE);
            stop.setText(StationText.translate(stopMicrophone ? "停止并关闭麦克风共享" : "停止投屏"));
        }
        connectionBody.setText(StationText.translate(connection(sampled)));
        pause.setVisibility(sampled.master() == DeskContract.Tri.YES ? View.VISIBLE : View.GONE);
        shown = DeskPolicy.INSTANCE.primary(sampled);
        primary.setText(StationText.translate(primaryLabel(shown)));
        boolean pending = sampled.unresolved() > 0
                || sampled.journalStatus() == SendContract.StoreResult.FAILED
                || sampled.journalStatus() == SendContract.StoreResult.DAMAGED;
        pendingBody.setVisibility(pending ? View.VISIBLE : View.GONE);
        pendingButton.setVisibility(sampled.unresolved() > 0 ? View.VISIBLE : View.GONE);
        if (sampled.journalStatus() == SendContract.StoreResult.FAILED || sampled.journalStatus() == SendContract.StoreResult.DAMAGED) {
            pendingBody.setText(StationText.translate("暂时无法确认"));
            pendingId = null;
        } else if (sampled.unresolved() > 0) {
            pendingBody.setText(StationText.translate("请在原电脑核对"));
            pendingId = firstPending();
        }
    }

    private UUID firstPending() {
        try {
            SendContract.Recovery recovery = FileMcpService.sendJournal(activity).read();
            if (recovery.entries().isEmpty()) {
                return null;
            }
            return recovery.entries().get(0).id();
        } catch (RuntimeException error) {
            return null;
        }
    }

    private void stopSharing() {
        if (stopMicrophone) {
            new Thread(() -> MicrophoneProvider.stopCurrent(activity), "station-mic-stop").start();
            return;
        }
        String id = stopId;
        if (!id.isEmpty()) {
            new Thread(() -> ProjectionSessions.closeNow(id), "station-screen-stop").start();
        }
    }

    private void primary() {
        switch (shown) {
            case RESUME:
                new Thread(() -> StationFeatures.setMaster(activity, true), "station-resume").start();
                break;
            case PAIR:
                activity.startActivity(new Intent(activity, PairingActivity.class));
                break;
            case PICK_FILE:
                if (activity instanceof MainActivity) {
                    ((MainActivity) activity).startPick();
                }
                break;
            case REVIEW_SEND:
            case WAIT_FOR_SEND:
                Optional<SendContract.State> inflight = ShareActivity.inflight(activity);
                if (inflight.isPresent()) {
                    activity.startActivity(ShareActivity.pending(activity, inflight.get().id()));
                }
                break;
            case PICK_TARGET:
            case CHECK_CONNECTION:
            case RECHECK:
            default:
                activity.startActivity(new Intent(activity, ConnectionActivity.class));
                break;
        }
    }

    private void openPending() {
        if (pendingId != null) {
            activity.startActivity(ShareActivity.pending(activity, pendingId));
        }
    }

    private static String usageLabel(DeskContract.Usage usage) {
        if (usage.media() == DeskContract.Media.MICROPHONE) {
            return "停止并关闭麦克风共享";
        }
        switch (usage.phase()) {
            case CONFIRMING:
                return "等待你确认投屏";
            case STARTING:
                return "正在启动投屏";
            case ACTIVE:
                return "正在共享屏幕";
            case STOPPING:
                return "正在停止";
            case VERIFY_STOP:
                return "无法确认已经停止";
            default:
                return "来源暂不可确认";
        }
    }

    private static String connection(DeskContract.Facts sampled) {
        if (sampled.local() == DeskContract.Link.UNKNOWN || sampled.remote() == DeskContract.Link.UNKNOWN) {
            return "暂时无法确认";
        }
        String local = sampled.local() == DeskContract.Link.ONLINE ? "本地已连接" : "本地未连接";
        String remote;
        if (sampled.remote() == DeskContract.Link.CHECKING) {
            remote = "远程连接待确认";
        } else if (sampled.remote() == DeskContract.Link.ONLINE) {
            remote = "远程已连接";
        } else {
            remote = "远程未连接";
        }
        return local + "\n" + remote;
    }

    private static String primaryLabel(DeskContract.Primary primary) {
        switch (primary) {
            case RESUME:
                return "恢复使用";
            case PAIR:
                return "配对这台电脑";
            case PICK_TARGET:
                return "接收电脑";
            case PICK_FILE:
                return "选择文件";
            case REVIEW_SEND:
                return "核对这次发送";
            case WAIT_FOR_SEND:
                return "查看本次活动";
            case RECHECK:
                return "重新检查";
            case CHECK_CONNECTION:
            default:
                return "检查连接";
        }
    }
}
