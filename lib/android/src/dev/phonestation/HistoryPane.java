package dev.phonestation;

import android.app.Activity;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.Calendar;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;

/** 留白版活动页。回执读失败不挡住本机待核对，页面上没有重发。 */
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
    private final LinearLayout root;
    private final LinearLayout detailBox;
    private final TextView detail;
    private String selectedId = "";
    private boolean loading;
    private boolean again;

    HistoryPane(Activity activity, StationChrome ui) {
        this.activity = activity;
        this.ui = ui;
        root = ui.framelessContainer();
        detailBox = new LinearLayout(activity);
        detailBox.setOrientation(LinearLayout.VERTICAL);
        detailBox.setVisibility(View.GONE);
        detail = ui.text(StationChrome.Metrics.captionSp);
        detail.setTextColor(ui.muted());
        detailBox.addView(detail, matchWrap());
        ui.column.addView(detailBox, matchWrap());
        root.setVisibility(View.GONE);
    }

    void setVisible(boolean visible) {
        if (!visible) {
            root.setVisibility(View.GONE);
            detailBox.setVisibility(View.GONE);
            return;
        }
        if (selectedId.isEmpty()) {
            root.setVisibility(View.VISIBLE);
            detailBox.setVisibility(View.GONE);
        } else {
            root.setVisibility(View.GONE);
            detailBox.setVisibility(View.VISIBLE);
        }
        load();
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
            try {
                server = ActivityLog.history(ActivityLog.receiptRoot, null, token);
            } catch (RuntimeException error) {
                server = new DeskContract.History(token, DeskContract.Read.UNAVAILABLE, false,
                        OptionalIntEmpty(), List.of(), Optional.empty());
            }
            SendContract.Recovery recovery;
            try {
                recovery = FileMcpService.sendJournal(activity).read();
            } catch (RuntimeException error) {
                recovery = new SendContract.Recovery(SendContract.StoreResult.FAILED, List.of());
            }
            Optional<SendContract.State> inflight;
            try {
                inflight = ShareActivity.inflight(activity);
            } catch (RuntimeException error) {
                inflight = Optional.empty();
            }
            long today = startOfToday();
            RedesignContract.ActivityViewModel model;
            try {
                model = VisualPolicy.INSTANCE.projectActivity(new RedesignContract.ActivityInput(
                        server, recovery, inflight, System.currentTimeMillis(), today, today - 86_400_000L));
            } catch (RuntimeException error) {
                model = null;
            }
            RedesignContract.ActivityViewModel shown = model;
            handler.post(() -> {
                loading = false;
                if (activity.isDestroyed() || token != generation.get()) {
                    return;
                }
                if (selectedId.isEmpty()) {
                    paint(shown);
                }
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

    boolean backToList() {
        if (selectedId.isEmpty()) {
            return false;
        }
        showList();
        return true;
    }

    private void paint(RedesignContract.ActivityViewModel model) {
        root.removeAllViews();
        detailBox.setVisibility(View.GONE);
        if (model == null) {
            TextView body = ui.text(StationChrome.Metrics.captionSp);
            body.setText(StationText.translate("暂时无法确认"));
            body.setTextColor(ui.muted());
            root.addView(body, matchWrap());
            return;
        }
        if (model.showEmptyState()) {
            TextView body = ui.text(StationChrome.Metrics.bodySp);
            body.setText(StationText.translate("暂无活动。发送文件或使用手机能力后，可以在这里核对结果。"));
            body.setTextColor(activity.getColor(R.color.note_text));
            body.setLineSpacing(0f, 1.3f);
            root.addView(body, matchWrap());
            ui.actionPairBar(root);
            ui.pillButton("回到首页", R.drawable.ic_tab_home, false, view -> {
                if (activity instanceof MainActivity) {
                    ((MainActivity) activity).showTab(StationDesk.HOME);
                }
            });
            return;
        }
        boolean attention = model.localJournalError().isPresent() || !model.needsAttention().isEmpty()
                || model.currentSend().isPresent();
        if (attention) {
            ui.sectionLabel(root, "需要处理");
            if (model.localJournalError().isPresent()) {
                RedesignContract.NudgeBanner nudge = model.localJournalError().get();
                ui.nudgeBanner(root, ui.iconRes(nudge.icon()), nudge.label(), view -> load());
            }
            addRows(model.needsAttention(), true);
            if (model.currentSend().isPresent()) {
                addRows(List.of(model.currentSend().get()), true);
            }
        }
        boolean receipts = model.receiptError().isPresent() || !model.todayRows().isEmpty()
                || !model.yesterdayRows().isEmpty() || !model.earlierRows().isEmpty();
        if (receipts) {
            if (model.receiptError().isPresent()) {
                ui.sectionLabel(root, "操作回执");
                RedesignContract.NudgeBanner nudge = model.receiptError().get();
                ui.nudgeBanner(root, ui.iconRes(nudge.icon()), nudge.label(), view -> load());
            } else {
                addBucket("今天", model.todayRows());
                addBucket("昨天", model.yesterdayRows());
                addBucket("更早", model.earlierRows());
            }
        }
    }

    private void addBucket(String title, List<RedesignContract.ActivityRowModel> rows) {
        if (rows.isEmpty()) {
            return;
        }
        ui.sectionLabel(root, title);
        addRows(rows, false);
    }

    private void addRows(List<RedesignContract.ActivityRowModel> rows, boolean local) {
        for (int i = 0; i < rows.size(); i++) {
            RedesignContract.ActivityRowModel row = rows.get(i);
            StationChrome.BorderlessRow line = ui.borderlessRow(root, ui.iconRes(row.icon()), row.title(),
                    row.meta(), row.statusLabel(), ui.toneColor(row.statusTone()), i < rows.size() - 1,
                    view -> open(row, local));
            line.row.setMinimumHeight(ui.dp(StationChrome.Metrics.tallRowMin));
        }
    }

    private void open(RedesignContract.ActivityRowModel row, boolean local) {
        if (local || row.origin() == DeskContract.Origin.LOCAL_SEND) {
            try {
                activity.startActivity(ShareActivity.pending(activity, UUID.fromString(row.id())));
            } catch (RuntimeException error) {
                detail.setText(StationText.translate("暂时无法确认"));
            }
            return;
        }
        selectedId = row.id();
        root.setVisibility(View.GONE);
        detailBox.setVisibility(View.VISIBLE);
        detailBox.removeAllViews();
        detail.setText(row.title() + "\n" + row.id() + "\n" + row.meta());
        detailBox.addView(detail, matchWrap());
        ui.action(detailBox, "返回活动列表", false, view -> showList());
        ui.action(detailBox, "核对结果", false, view -> reread());
    }

    private void reread() {
        String id = selectedId;
        if (id.isEmpty()) {
            return;
        }
        long token = generation.get();
        reads.execute(() -> {
            DeskContract.History loaded;
            try {
                loaded = ActivityLog.history(ActivityLog.receiptRoot, id, token);
            } catch (RuntimeException error) {
                loaded = new DeskContract.History(token, DeskContract.Read.UNAVAILABLE, false,
                        OptionalIntEmpty(), List.of(), Optional.empty());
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
                DeskContract.Entry entry = shown.rows().get(0);
                String source = entry.source().isPresent() ? entry.source().get() : "回执";
                detail.setText(entry.action() + "\n" + entry.id() + "\n" + source);
            });
        });
    }

    private void showList() {
        selectedId = "";
        detailBox.setVisibility(View.GONE);
        root.setVisibility(View.VISIBLE);
        load();
    }

    private static java.util.OptionalInt OptionalIntEmpty() {
        return java.util.OptionalInt.empty();
    }

    private static long startOfToday() {
        Calendar calendar = Calendar.getInstance();
        calendar.set(Calendar.HOUR_OF_DAY, 0);
        calendar.set(Calendar.MINUTE, 0);
        calendar.set(Calendar.SECOND, 0);
        calendar.set(Calendar.MILLISECOND, 0);
        return calendar.getTimeInMillis();
    }

    private static LinearLayout.LayoutParams matchWrap() {
        return new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
    }
}
