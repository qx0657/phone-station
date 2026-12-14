package dev.phonestation;

import dev.phonestation.link.ReceiptReader;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

interface ActivityProjection {
    enum Outcome { REQUESTED, RUNNING, COMPLETE, PARTIAL, FAILED, UNKNOWN }
    record Selection(String id, long generation) {}
    record Row(String id, String source, String action, long timeMs,
               Outcome outcome, String businessId) {}
    record Page(List<Row> rows, int damagedCount, boolean available) {}
    interface Reader {
        Page list();
        Page detail(String id);
    }
}

/** 活动页只读投影。清理按 batchId 关联，传输完成不等于业务成功。 */
final class ActivityPages implements ActivityProjection.Reader {
    static final int LIMIT = 100;
    static final long MAX_BYTES = 1024L * 1024L;
    private static final Set<String> BACKGROUND_ACTIONS = Set.of(
            "activity.list", "clipboard.exchange", "clipboard.state", "controls.status", "device.status",
            "event.states", "event.wait", "meta.initialize", "meta.ping", "meta.tools",
            "notification.icon", "notification.poll", "notification.status", "operation.status",
            "screen.capturestatus", "screen.status", "shell.status", "terminal.read");
    private static final Set<String> TRANSFERS = Set.of("transfer", "file.pull", "file.read", "share.pull");

    private final Path receipts;
    private final Path camera;
    private final Path clean;
    private final Runnable execute;

    ActivityPages(Path receipts, Path camera, Path clean) {
        this(receipts, camera, clean, () -> { });
    }

    ActivityPages(Path receipts, Path camera, Path clean, Runnable execute) {
        this.receipts = receipts;
        this.camera = camera;
        this.clean = clean;
        this.execute = execute;
    }

    @Override
    public ActivityProjection.Page list() {
        return page(load(null));
    }

    @Override
    public ActivityProjection.Page detail(String id) {
        if (id == null || id.isEmpty()) {
            Snapshot snap = load("\0");
            return page(snap);
        }
        return page(load(id));
    }

    Snapshot load(String id) {
        // The hook is retained so a detail read cannot be wired to a second execution by accident.
        if (execute == null) {
            return new Snapshot(List.of(), 0, false);
        }
        boolean lookup = id != null;
        if (receipts != null && !Files.isDirectory(receipts, LinkOption.NOFOLLOW_LINKS)) {
            return new Snapshot(List.of(), 0, false);
        }
        List<Listed> rows = new ArrayList<>();
        int damaged = 0;
        if (receipts != null) {
            try (DirectoryStream<Path> stream = Files.newDirectoryStream(receipts, "*.rec")) {
                for (Path file : stream) {
                    Listed row = receipt(file, id, lookup);
                    if (row == Listed.SKIP) {
                        continue;
                    }
                    if (row == Listed.DAMAGED) {
                        damaged++;
                        continue;
                    }
                    rows.add(row);
                }
            } catch (IOException error) {
                return new Snapshot(List.of(), damaged, false);
            }
        }
        damaged += camera(rows, id, lookup);
        damaged += clean(rows, id, lookup);
        rows.sort(Comparator.comparingLong((Listed item) -> item.row.timeMs()).reversed()
                .thenComparing(item -> item.row.id()));
        return new Snapshot(List.copyOf(rows), damaged, true);
    }

    private static ActivityProjection.Page page(Snapshot snap) {
        List<ActivityProjection.Row> shown = new ArrayList<>();
        int limit = Math.min(LIMIT, snap.rows.size());
        for (int i = 0; i < limit; i++) {
            shown.add(snap.rows.get(i).row);
        }
        return new ActivityProjection.Page(List.copyOf(shown), snap.damaged, snap.available);
    }

    private Listed receipt(Path file, String id, boolean lookup) {
        if (Files.isSymbolicLink(file) || !Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) {
            return Listed.SKIP;
        }
        final long size;
        try {
            size = Files.size(file);
        } catch (IOException error) {
            return Listed.DAMAGED;
        }
        if (size > MAX_BYTES) {
            return Listed.DAMAGED;
        }
        final String text;
        final long modified;
        try {
            text = new String(Files.readAllBytes(file), StandardCharsets.UTF_8);
            modified = Files.getLastModifiedTime(file).toMillis();
        } catch (IOException error) {
            return Listed.DAMAGED;
        }
        ReceiptReader.Fields fields = ReceiptReader.parse(text);
        if (fields == null) {
            return Listed.DAMAGED;
        }
        if ("storage.batch".equals(fields.method)) {
            return Listed.SKIP;
        }
        if (lookup) {
            if (!id.equals(fields.op)) {
                return Listed.SKIP;
            }
        } else if (BACKGROUND_ACTIONS.contains(fields.method)) {
            return Listed.SKIP;
        }
        boolean transfer = fields.method.isEmpty() || TRANSFERS.contains(fields.method);
        boolean sensitive = sensitive(fields.method);
        String[] source = source(receipts, fields.macId, fields.op);
        ActivityProjection.Outcome outcome = transfer
                ? ActivityProjection.Outcome.UNKNOWN
                : outcome(fields.state);
        String action = transfer ? "传输" : fields.method;
        String result = sensitive ? fields.state + " · 正文不入库" : fields.state;
        return new Listed(new ActivityProjection.Row(fields.op, source[1], action, modified, outcome, ""),
                source[0], result, !sensitive && fields.bodyStored);
    }

    private int camera(List<Listed> rows, String id, boolean lookup) {
        if (camera == null || !Files.isDirectory(camera, LinkOption.NOFOLLOW_LINKS)) {
            return 0;
        }
        int damaged = 0;
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(camera, "*.json")) {
            for (Path file : stream) {
                if (Files.isSymbolicLink(file)) {
                    continue;
                }
                try {
                    Json parsed = Json.parse(new String(Files.readAllBytes(file), StandardCharsets.UTF_8));
                    String cid = parsed.get("id").string();
                    if (lookup && !id.equals(cid)) {
                        continue;
                    }
                    String state = parsed.get("state").string();
                    String kind = parsed.get("sourceKind") == null ? "person" : parsed.get("sourceKind").string();
                    String name = parsed.get("sourceName") == null ? "" : parsed.get("sourceName").string();
                    rows.add(new Listed(new ActivityProjection.Row(cid, name, "camera.snapshot",
                            Files.getLastModifiedTime(file).toMillis(), cameraOutcome(state), ""),
                            kind, state, false));
                } catch (RuntimeException | IOException error) {
                    damaged++;
                }
            }
        } catch (IOException error) {
            return damaged + 1;
        }
        return damaged;
    }

    private int clean(List<Listed> rows, String id, boolean lookup) {
        if (clean == null || !Files.isDirectory(clean, LinkOption.NOFOLLOW_LINKS)) {
            return 0;
        }
        int damaged = 0;
        Map<String, Listed> joined = new LinkedHashMap<>();
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(clean, "*.json")) {
            for (Path file : stream) {
                if (Files.isSymbolicLink(file)) {
                    continue;
                }
                try {
                    Json parsed = Json.parse(new String(Files.readAllBytes(file), StandardCharsets.UTF_8));
                    if (parsed.get("schema") == null || parsed.get("schema").longValue() != 2) {
                        damaged++;
                        continue;
                    }
                    Json request = parsed.get("request");
                    Json receipt = parsed.get("receipt");
                    String action = request.get("action").string();
                    if ("preview".equals(action) || "status".equals(action)) {
                        continue;
                    }
                    if (!"execute".equals(action)) {
                        damaged++;
                        continue;
                    }
                    String batchId = receipt.get("batchId").string();
                    if (batchId.isEmpty()) {
                        damaged++;
                        continue;
                    }
                    Json requested = request.get("batchId");
                    if (requested != null && !batchId.equals(requested.string())) {
                        damaged++;
                        continue;
                    }
                    if (lookup && !id.equals(batchId)) {
                        continue;
                    }
                    String state = receipt.get("state").string();
                    long time = receipt.get("updatedAtMs") == null
                            ? Files.getLastModifiedTime(file).toMillis()
                            : receipt.get("updatedAtMs").longValue();
                    Listed row = new Listed(new ActivityProjection.Row(batchId, "Mac", "storage.batch", time,
                            outcome(state), batchId), "mac", state, false);
                    Listed prior = joined.get(batchId);
                    if (prior == null || time >= prior.row.timeMs()) {
                        joined.put(batchId, row);
                    }
                } catch (RuntimeException | IOException error) {
                    damaged++;
                }
            }
        } catch (IOException error) {
            return damaged + 1;
        }
        rows.addAll(joined.values());
        return damaged;
    }

    private static ActivityProjection.Outcome cameraOutcome(String state) {
        if ("requested".equals(state)) {
            return ActivityProjection.Outcome.REQUESTED;
        }
        if ("saved".equals(state)) {
            return ActivityProjection.Outcome.COMPLETE;
        }
        return outcome(state);
    }

    private static ActivityProjection.Outcome outcome(String state) {
        if ("running".equals(state)) {
            return ActivityProjection.Outcome.RUNNING;
        }
        if ("complete".equals(state) || "completed".equals(state)) {
            return ActivityProjection.Outcome.COMPLETE;
        }
        if ("partial".equals(state)) {
            return ActivityProjection.Outcome.PARTIAL;
        }
        if ("failed".equals(state)) {
            return ActivityProjection.Outcome.FAILED;
        }
        if ("requested".equals(state)) {
            return ActivityProjection.Outcome.REQUESTED;
        }
        return ActivityProjection.Outcome.UNKNOWN;
    }

    private static boolean sensitive(String method) {
        String value = method == null ? "" : method.toLowerCase(java.util.Locale.ROOT);
        return value.contains("clipboard") || value.contains("notification");
    }

    private static String[] source(Path root, String macId, String op) {
        Path file = root.resolve(macId + "." + op + ".source");
        if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) {
            return new String[] {"mac", "Mac"};
        }
        try {
            Json parsed = Json.parse(new String(Files.readAllBytes(file), StandardCharsets.UTF_8));
            String kind = parsed.get("kind").string();
            if (!"person".equals(kind) && !"mac".equals(kind) && !"ai".equals(kind)) {
                return new String[] {"mac", "Mac"};
            }
            String name = parsed.get("name") == null ? "" : parsed.get("name").string().trim();
            return new String[] {kind, name};
        } catch (RuntimeException | IOException error) {
            return new String[] {"mac", "Mac"};
        }
    }

    static final class Snapshot {
        final List<Listed> rows;
        final int damaged;
        final boolean available;

        Snapshot(List<Listed> rows, int damaged, boolean available) {
            this.rows = rows;
            this.damaged = damaged;
            this.available = available;
        }
    }

    static final class Listed {
        static final Listed SKIP = new Listed(null, "", "", false);
        static final Listed DAMAGED = new Listed(null, "", "", false);
        final ActivityProjection.Row row;
        final String sourceKind;
        final String result;
        final boolean bodyStored;

        Listed(ActivityProjection.Row row, String sourceKind, String result, boolean bodyStored) {
            this.row = row;
            this.sourceKind = sourceKind;
            this.result = result;
            this.bodyStored = bodyStored;
        }
    }
}
