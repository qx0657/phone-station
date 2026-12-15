package dev.phonestation;

import android.app.Activity;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;

/** 活动页只查询。本机待核对和回执库用不同来源，读详情不会重做原操作。 */
final class HistoryPane {
    private final Activity activity;
    private final StationChrome ui;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService reads = Executors.newSingleThreadExecutor(runnable -> {
        Thread thread = new Thread(runnable, "station-history");
        thread.setDaemon(true);
        return thread;
    });
    private final AtomicLong generation = new AtomicLong();
    private final LinearLayout card;
    private final TextView summary;
    private final LinearLayout list;
    private final TextView detail;
    private final View back;
    private final View receipt;
    private final View local;
    private DeskContract.History last;
    private String selected = "";
    private String selectedId = "";
    private boolean loading;
    private boolean again;

    HistoryPane(Activity activity, StationChrome ui) {
        this.activity = activity;
        this.ui = ui;
        card = ui.card();
        ui.groupTitle(card, "活动");
        summary = ui.paragraph(card, "暂时没有可读取的记录");
        list = new LinearLayout(activity);
        list.setOrientation(LinearLayout.VERTICAL);
        card.addView(list, new LinearLayout.LayoutParams(-1, -2));
        detail = ui.paragraph(card, "");
        detail.setVisibility(View.GONE);
        back = ui.action(card, "返回活动列表", false, view -> showList());
        receipt = ui.action(card, "核对结果", false, view -> reread());
        local = ui.action(card, "我已核对，移除此提示", false, view -> openLocal());
        back.setVisibility(View.GONE);
        receipt.setVisibility(View.GONE);
        local.setVisibility(View.GONE);
        card.setVisibility(View.GONE);
    }

    void setVisible(boolean visible) {
        card.setVisibility(visible ? View.VISIBLE : View.GONE);
        if (visible) {
            load();
        }
    }

    void load() {
        if (loading) {
            again = true;
            return;
        }
        loading = true;
        long token = generation.incrementAndGet();
        reads.execute(() -> {
            DeskContract.History server;
            List<DeskContract.Entry> local = new ArrayList<>();
            try {
                server = ActivityLog.history(ActivityLog.receiptRoot, null, token);
            } catch (RuntimeException error) {
                server = new DeskContract.History(token, DeskContract.Read.UNAVAILABLE, false,
                        java.util.OptionalInt.empty(), List.of(), Optional.empty());
            }
            try {
                SendContract.Recovery recovery = FileMcpService.sendJournal(activity).read();
                if (recovery.status() == SendContract.StoreResult.OK) {
                    for (SendContract.Pending pending : recovery.entries()) {
                        local.add(new DeskContract.Entry(DeskContract.Origin.LOCAL_SEND, pending.id().toString(),
                                pending.createdAtMillis(), "请在原电脑核对", Optional.empty(), DeskContract.Result.UNKNOWN));
                    }
                }
            } catch (RuntimeException ignored) {
                // 本机记录读失败不改回执库的结论。
            }
            DeskContract.History shown = server;
            handler.post(() -> {
                loading = false;
                if (activity.isDestroyed() || token != generation.get()) {
                    return;
                }
                paint(shown, local);
                if (again) {
                    again = false;
                    load();
                }
            });
        });
    }

    void close() {
        reads.shutdownNow();
    }

    private void paint(DeskContract.History server, List<DeskContract.Entry> local) {
        if (server.read() == DeskContract.Read.UNAVAILABLE && last != null && last.read() == DeskContract.Read.OK) {
            summary.setText(StationText.translate("暂时无法确认"));
            return;
        }
        last = server;
        if (!selected.isEmpty()) {
            return;
        }
        list.removeAllViews();
        if (server.read() == DeskContract.Read.NOT_READY) {
            summary.setText(StationText.translate("暂时没有可读取的记录"));
            return;
        }
        if (server.read() == DeskContract.Read.UNAVAILABLE || server.read() == DeskContract.Read.INVALID) {
            summary.setText(StationText.translate("暂时无法确认"));
            return;
        }
        if (server.rows().isEmpty() && local.isEmpty()) {
            summary.setText(StationText.translate("暂无活动"));
            return;
        }
        summary.setText(StationText.translate(server.truncated() ? "活动记录已截断" : "点开只查询原编号，不重新执行"));
        for (DeskContract.Entry entry : local) {
            addRow(entry);
        }
        for (DeskContract.Entry entry : server.rows()) {
            addRow(entry);
        }
    }

    private void addRow(DeskContract.Entry entry) {
        String label = entry.action() + " · " + resultLabel(entry.result());
        ui.action(list, label, false, view -> open(entry));
    }

    private void open(DeskContract.Entry entry) {
        selected = entry.origin().name() + "/" + entry.id();
        selectedId = entry.id();
        list.setVisibility(View.GONE);
        detail.setVisibility(View.VISIBLE);
        back.setVisibility(View.VISIBLE);
        boolean receiptRow = entry.origin() == DeskContract.Origin.RECEIPT;
        receipt.setVisibility(receiptRow ? View.VISIBLE : View.GONE);
        local.setVisibility(receiptRow ? View.GONE : View.VISIBLE);
        detail.setText(detailText(entry));
    }

    /** 再读回执。只查询，不执行原来的操作。 */
    private void reread() {
        String id = selectedId;
        if (id.isEmpty() || id.startsWith("local:")) {
            detail.setText(StationText.translate("没有这张回执"));
            return;
        }
        long token = generation.get();
        reads.execute(() -> {
            DeskContract.History loaded;
            try {
                loaded = ActivityLog.history(ActivityLog.receiptRoot, id, token);
            } catch (RuntimeException error) {
                loaded = new DeskContract.History(token, DeskContract.Read.UNAVAILABLE, false,
                        java.util.OptionalInt.empty(), List.of(), Optional.empty());
            }
            DeskContract.History shown = loaded;
            handler.post(() -> {
                if (activity.isDestroyed() || !id.equals(selectedId)) {
                    return;
                }
                if (shown.read() == DeskContract.Read.MISSING || shown.rows().isEmpty()) {
                    detail.setText(StationText.translate(shown.read() == DeskContract.Read.MISSING
                            ? "没有这张回执" : "暂时无法确认"));
                    return;
                }
                detail.setText(detailText(shown.rows().get(0)));
            });
        });
    }

    private void openLocal() {
        try {
            activity.startActivity(ShareActivity.pending(activity, java.util.UUID.fromString(selectedId)));
        } catch (RuntimeException ignored) {
            detail.setText(StationText.translate("暂时无法确认"));
        }
    }

    /** 有详情时回到列表。没有详情时返回 false，交给系统返回。 */
    boolean backToList() {
        if (selected.isEmpty()) {
            return false;
        }
        showList();
        return true;
    }

    private void showList() {
        selected = "";
        selectedId = "";
        list.setVisibility(View.VISIBLE);
        detail.setVisibility(View.GONE);
        back.setVisibility(View.GONE);
        receipt.setVisibility(View.GONE);
        local.setVisibility(View.GONE);
        load();
    }

    private static String detailText(DeskContract.Entry entry) {
        String source = entry.origin() == DeskContract.Origin.LOCAL_SEND || entry.source().isEmpty()
                ? StationText.translate("来源暂不可确认")
                : entry.source().get();
        return entry.action() + "\n" + entry.id() + "\n" + source;
    }

    private static String resultLabel(DeskContract.Result result) {
        switch (result) {
            case REQUESTED: return "已请求";
            case RUNNING: return "进行中";
            case COMPLETE: return "已完成";
            case PARTIAL: return "部分完成";
            case FAILED: return "失败";
            default: return "结果未知";
        }
    }
}
