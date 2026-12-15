package dev.phonestation;

import android.app.Activity;
import android.content.ClipData;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** 首页选取和系统分享共用的核对页。点击发送才打开流，完成前不退出。 */
public final class ShareActivity extends Activity {
    static final String EXTRA_ID = "dev.phonestation.SEND_ID";
    static final String EXTRA_SOURCE = "dev.phonestation.SEND_SOURCE";
    static final String EXTRA_READONLY = "dev.phonestation.SEND_READONLY";
    static final int PICK_FILE = 4107;

    private static final Object GATE = new Object();
    private static SendCoordinator coordinator;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor(runnable -> {
        Thread thread = new Thread(runnable, "station-share-review");
        thread.setDaemon(true);
        return thread;
    });
    private StationChrome ui;
    private TextView body;
    private Button sendButton;
    private Button cancelButton;
    private Button dismissButton;
    private int ticket = 1;
    private UUID operation;
    private SendContract.Source source = SendContract.Source.EXTERNAL;
    private SendContract.FileInfo file;
    private SendContract.Target chosen;
    private boolean confirming;

    static SendCoordinator coordinator(Context context) {
        synchronized (GATE) {
            if (coordinator == null) {
                Context app = context.getApplicationContext();
                coordinator = new SendCoordinator(FileMcpService.sendJournal(app), FileMcpService.delivery(),
                        () -> StationFeatures.master(app), System::currentTimeMillis);
            }
            return coordinator;
        }
    }

    static Optional<SendContract.State> inflight(Context context) {
        synchronized (GATE) {
            if (coordinator == null) {
                return Optional.empty();
            }
            return coordinator.inflight();
        }
    }

    static Intent pending(Context context, UUID id) {
        Intent intent = new Intent(context, ShareActivity.class);
        intent.putExtra(EXTRA_READONLY, true);
        if (id != null) {
            intent.putExtra(EXTRA_ID, id.toString());
        }
        return intent;
    }

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        ui = new StationChrome(this);
        ui.homeHeader("核对这次发送", view -> startActivity(new Intent(this, SettingsActivity.class)));
        if (saved != null) {
            ui.restoreDisplayState(saved);
        }
        LinearLayout card = ui.card();
        body = ui.paragraph(card, "正在读取这份文件");
        sendButton = ui.action(card, "发送这份文件", true, view -> confirm());
        cancelButton = ui.action(card, "取消", false, view -> cancel());
        dismissButton = ui.action(card, "我已核对，移除此提示", false, view -> acknowledge());
        sendButton.setEnabled(false);
        dismissButton.setVisibility(View.GONE);
        load(saved);
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        ui.saveDisplayState(out);
        if (operation != null) {
            out.putString("send_id", operation.toString());
        }
    }

    @Override
    protected void onDestroy() {
        ticket++;
        worker.shutdownNow();
        handler.removeCallbacksAndMessages(null);
        super.onDestroy();
    }

    private void load(Bundle saved) {
        String savedId = saved == null ? null : saved.getString("send_id");
        if (savedId != null) {
            showExisting(savedId);
            return;
        }
        Intent intent = getIntent();
        if (intent != null && intent.getBooleanExtra(EXTRA_READONLY, false)) {
            showExisting(intent.getStringExtra(EXTRA_ID));
            return;
        }
        boolean external = intent != null && Intent.ACTION_SEND.equals(intent.getAction());
        SendContract.Recovery recovery = journal();
        if (external && recovery != null && !recovery.entries().isEmpty()) {
            showExisting(recovery.entries().get(0).id().toString());
            return;
        }
        if (recovery != null && (recovery.status() == SendContract.StoreResult.FAILED
                || recovery.status() == SendContract.StoreResult.DAMAGED) && external) {
            showText("暂时无法确认", false, false);
            return;
        }
        Incoming incoming = inspectIntent(intent);
        if (incoming.fault != SendContract.Fault.NONE) {
            showFault(incoming.fault);
            return;
        }
        String sourceName = intent.getStringExtra(EXTRA_SOURCE);
        source = "picker".equals(sourceName) ? SendContract.Source.PICKER : SendContract.Source.EXTERNAL;
        UUID adopted = null;
        String raw = intent.getStringExtra(EXTRA_ID);
        if (raw != null) {
            try {
                adopted = UUID.fromString(raw);
            } catch (IllegalArgumentException error) {
                adopted = null;
            }
        }
        int mine = ticket;
        UUID id = adopted;
        worker.execute(() -> review(mine, id, incoming.uri));
    }

    private void review(int mine, UUID adopted, Uri uri) {
        String leaf;
        long bytes;
        try {
            leaf = SharePaths.shareLeaf(displayName(uri), uri.getLastPathSegment());
            bytes = size(uri);
        } catch (RuntimeException error) {
            post(mine, () -> showFault(SendContract.Fault.READ_FAILED));
            return;
        }
        SendContract.Fault named = SendCoordinator.fileFault(leaf, bytes);
        if (named != SendContract.Fault.NONE) {
            post(mine, () -> showFault(named));
            return;
        }
        SendCoordinator live = coordinator(this);
        UUID id = adopted;
        if (id == null) {
            SendContract.State begun = live.begin(source);
            if (begun.fault() == SendContract.Fault.BUSY) {
                post(mine, () -> showText("正在发送", false, false));
                return;
            }
            id = begun.id();
        } else if (live.current(id).isEmpty()) {
            post(mine, () -> showText("请重新选择这份文件", false, false));
            return;
        }
        UriSource handle = new UriSource(uri, leaf, bytes);
        SendContract.State inspected = live.inspect(id, source, handle);
        if (inspected.phase() != SendContract.Phase.REVIEW) {
            SendContract.Fault fault = inspected.fault();
            post(mine, () -> showFault(fault));
            return;
        }
        SendContract.Targets targets;
        try {
            targets = FileMcpService.delivery().candidates();
        } catch (RuntimeException error) {
            targets = new SendContract.Targets(SendContract.Availability.UNVERIFIED, List.of());
        }
        SendContract.Target only = targets.availability() == SendContract.Availability.READY && targets.choices().size() == 1
                ? targets.choices().get(0) : null;
        if (only != null) {
            live.choose(id, only);
        }
        UUID shown = id;
        SendContract.FileInfo info = inspected.file().orElse(new SendContract.FileInfo(leaf, bytes));
        SendContract.Targets shownTargets = targets;
        post(mine, () -> showReview(shown, info, shownTargets, only));
    }

    private void showReview(UUID id, SendContract.FileInfo info, SendContract.Targets targets, SendContract.Target only) {
        operation = id;
        file = info;
        chosen = only;
        StringBuilder text = new StringBuilder();
        text.append(info.leaf()).append('\n').append(info.bytes()).append(" 字节\n");
        if (targets.availability() != SendContract.Availability.READY) {
            text.append("电脑还没连上");
            sendButton.setEnabled(false);
        } else if (targets.choices().size() > 1) {
            text.append("接收电脑还没有选定");
            sendButton.setEnabled(false);
            for (SendContract.Target target : targets.choices()) {
                ui.action((LinearLayout) sendButton.getParent(), target.displayLabel() + " · " + routeName(target.route()), false, view -> {
                    chosen = target;
                    coordinator(this).choose(operation, target);
                    sendButton.setEnabled(!confirming);
                    body.setText(StationText.translate(info.leaf() + "\n" + info.bytes() + " 字节\n" + target.displayLabel()));
                });
            }
        } else if (only != null) {
            text.append(only.displayLabel()).append('\n').append(routeName(only.route()));
            sendButton.setEnabled(true);
        } else {
            text.append("电脑还没连上");
            sendButton.setEnabled(false);
        }
        body.setText(StationText.translate(text.toString()));
    }

    private void confirm() {
        if (confirming || operation == null || file == null || chosen == null) {
            return;
        }
        confirming = true;
        sendButton.setEnabled(false);
        body.setText(StationText.translate("正在发送"));
        SendContract.Draft draft = new SendContract.Draft(operation, source, file, chosen);
        int mine = ticket;
        worker.execute(() -> {
            SendContract.State result = coordinator(this).confirm(draft);
            post(mine, () -> showState(result));
        });
    }

    private void showState(SendContract.State result) {
        confirming = false;
        if (result == null) {
            showText("暂时无法确认", false, false);
            return;
        }
        operation = result.id();
        switch (result.phase()) {
            case CONFIRMED:
                showText(result.journalHealthy() ? "Mac 已确认接收" : "Mac 已确认接收\n暂时无法确认", false, true);
                break;
            case VERIFY:
                showText("文件可能已送达，请在原电脑上核对", false, true);
                break;
            case AWAITING:
            case SENDING:
            case OPENING:
                showText("等待 Mac 确认", false, false);
                break;
            case REJECTED:
                showText("这份文件不能读取", false, false);
                break;
            case REVIEW:
                showText(result.fault() == SendContract.Fault.CHANGED ? "目标已经变化，请重新确认" : "请重新选择这份文件", true, false);
                break;
            case NOT_SENT:
                showFault(result.fault());
                break;
            default:
                showText("暂时无法确认", false, false);
                break;
        }
    }

    private void showExisting(String raw) {
        UUID id = null;
        if (raw != null) {
            try {
                id = UUID.fromString(raw);
            } catch (IllegalArgumentException error) {
                id = null;
            }
        }
        if (id == null) {
            showText("暂时无法确认", false, false);
            return;
        }
        operation = id;
        Optional<SendContract.State> current = coordinator(this).current(id);
        if (current.isPresent()) {
            showState(current.get());
            return;
        }
        showText("文件可能已送达，请在原电脑上核对", false, true);
    }

    private void showFault(SendContract.Fault fault) {
        String message;
        switch (fault) {
            case NO_FILE:
                message = "没有可发送的文件";
                break;
            case MULTIPLE:
                message = "一次只能发送一个文件";
                break;
            case INVALID_URI:
            case READ_DENIED:
            case READ_FAILED:
                message = "这份文件不能读取";
                break;
            case UNKNOWN_SIZE:
                message = "文件大小还不知道";
                break;
            case TOO_LARGE:
                message = "文件超过可以发送的大小";
                break;
            case BAD_NAME:
                message = "这个文件名不能使用";
                break;
            case CHANGED:
                message = "目标已经变化，请重新确认";
                break;
            case BUSY:
                message = "正在发送";
                break;
            default:
                message = "暂时无法确认";
                break;
        }
        showText(message, false, false);
    }

    private void showText(String message, boolean canSend, boolean canDismiss) {
        body.setText(StationText.translate(message));
        sendButton.setEnabled(canSend && chosen != null);
        sendButton.setVisibility(canSend ? View.VISIBLE : View.GONE);
        dismissButton.setVisibility(canDismiss ? View.VISIBLE : View.GONE);
    }

    private void cancel() {
        if (operation != null) {
            coordinator(this).cancelBeforeSend(operation);
        }
        finish();
    }

    private void acknowledge() {
        if (operation == null) {
            finish();
            return;
        }
        UUID id = operation;
        StationDialog.confirm(this, R.drawable.ic_status_notify, "我已核对，移除此提示",
                "这只移掉手机上的提示，不会再发送一次。", "取消", "我已核对，移除此提示", true, () -> {
                    int mine = ticket;
                    worker.execute(() -> {
                        coordinator(this).acknowledge(id);
                        post(mine, this::finish);
                    });
                });
    }

    private SendContract.Recovery journal() {
        try {
            return FileMcpService.sendJournal(this).read();
        } catch (RuntimeException error) {
            return null;
        }
    }

    private void post(int mine, Runnable action) {
        handler.post(() -> {
            if (mine != ticket || isDestroyed()) {
                return;
            }
            action.run();
        });
    }

    private static String routeName(SendContract.Route route) {
        return route == SendContract.Route.REMOTE ? "远程" : "本地";
    }

    private static Incoming inspectIntent(Intent intent) {
        if (intent == null) {
            return Incoming.fault(SendContract.Fault.NO_FILE);
        }
        if (Intent.ACTION_SEND.equals(intent.getAction())) {
            List<Uri> uris = streams(intent);
            if (uris.isEmpty()) {
                return Incoming.fault(SendContract.Fault.NO_FILE);
            }
            if (uris.size() > 1) {
                return Incoming.fault(SendContract.Fault.MULTIPLE);
            }
            Uri one = uris.get(0);
            if (one == null || !"content".equals(one.getScheme())) {
                return Incoming.fault(SendContract.Fault.INVALID_URI);
            }
            return new Incoming(one, SendContract.Fault.NONE);
        }
        Uri data = intent.getData();
        if (data != null && "content".equals(data.getScheme())) {
            return new Incoming(data, SendContract.Fault.NONE);
        }
        return Incoming.fault(SendContract.Fault.NO_FILE);
    }

    private static List<Uri> streams(Intent intent) {
        Set<String> seen = new LinkedHashSet<>();
        List<Uri> uris = new ArrayList<>();
        add(uris, seen, stream(intent));
        ClipData clip = intent.getClipData();
        if (clip != null) {
            for (int i = 0; i < clip.getItemCount(); i++) {
                ClipData.Item item = clip.getItemAt(i);
                add(uris, seen, item == null ? null : item.getUri());
            }
        }
        return uris;
    }

    private static void add(List<Uri> uris, Set<String> seen, Uri uri) {
        if (uri == null) {
            return;
        }
        if (seen.add(uri.toString())) {
            uris.add(uri);
        }
    }

    private static Uri stream(Intent intent) {
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            return intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri.class);
        }
        return intent.getParcelableExtra(Intent.EXTRA_STREAM);
    }

    private long size(Uri uri) {
        if (uri == null) {
            return -1;
        }
        try (android.database.Cursor cursor = getContentResolver().query(
                uri, new String[] {android.provider.OpenableColumns.SIZE}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int index = cursor.getColumnIndex(android.provider.OpenableColumns.SIZE);
                if (index >= 0 && !cursor.isNull(index)) {
                    return cursor.getLong(index);
                }
            }
        } catch (RuntimeException ignored) {
            return -1;
        }
        return -1;
    }

    private String displayName(Uri uri) {
        if (uri == null) {
            return null;
        }
        try (android.database.Cursor cursor = getContentResolver().query(
                uri, new String[] {android.provider.OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int index = cursor.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME);
                if (index >= 0) {
                    return cursor.getString(index);
                }
            }
        } catch (RuntimeException ignored) {
            return null;
        }
        return null;
    }

    private static final class Incoming {
        final Uri uri;
        final SendContract.Fault fault;

        Incoming(Uri uri, SendContract.Fault fault) {
            this.uri = uri;
            this.fault = fault;
        }

        static Incoming fault(SendContract.Fault fault) {
            return new Incoming(null, fault);
        }
    }

    private final class UriSource implements SendContract.SourceHandle {
        private final Uri uri;
        private final String leaf;
        private final long bytes;
        private boolean opened;
        private InputStream stream;

        UriSource(Uri uri, String leaf, long bytes) {
            this.uri = uri;
            this.leaf = leaf;
            this.bytes = bytes;
        }

        @Override
        public SendContract.FileInfo inspect() throws IOException {
            SendContract.Fault fault = SendCoordinator.fileFault(leaf, bytes);
            if (fault != SendContract.Fault.NONE) {
                throw new SendCoordinator.SendFault(fault);
            }
            return new SendContract.FileInfo(leaf, bytes);
        }

        @Override
        public InputStream openOnce() throws IOException {
            if (opened) {
                throw new IOException("opened");
            }
            opened = true;
            stream = getContentResolver().openInputStream(uri);
            if (stream == null) {
                throw new IOException("open");
            }
            return stream;
        }

        @Override
        public void close() throws IOException {
            if (stream != null) {
                stream.close();
            }
        }
    }
}
