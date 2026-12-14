package dev.phonestation;

import java.io.IOException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.function.Supplier;
import java.util.regex.Pattern;

/** 清理批次的唯一写入器。先落盘，再调用主机。同一次提交只前进一个 revision。 */
final class CleanBatch implements CleanContract.Service {
    static final class Halt extends Error {
        Halt(String point) { super(point); }
    }

    static final class DefiniteRefusal extends IOException {
        DefiniteRefusal() { super("not-executed"); }
    }

    @FunctionalInterface
    interface Probe {
        void hit(String point);
    }

    private static final Pattern PACKAGE = Pattern.compile("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+");
    private static final long PREVIEW_TTL_MS = 300_000L;
    private static final int MAX_PREVIEWS = 8;
    private static final int MAX_TARGETS = 1024;
    private static final int MAX_PACKAGES = 64;

    private final CleanContract.Host host;
    private final CleanContract.TimeSource time;
    private final CleanContract.Store store;
    private final Supplier<String> ids;
    private final Probe probe;
    private final Map<String, Held> previews = new LinkedHashMap<>();
    private final Map<String, Boolean> ownFlags = new LinkedHashMap<>();
    private boolean recoverBlocked;

    private record Held(CleanContract.Preview preview, long bornElapsed) {}

    CleanBatch(CleanContract.Host host, CleanContract.TimeSource time, CleanContract.Store store,
               Supplier<String> ids, Probe probe) {
        this.host = host;
        this.time = time;
        this.store = store;
        this.ids = ids;
        this.probe = probe == null ? point -> { } : probe;
        recover();
    }

    @Override
    public synchronized CleanContract.Reply preview(CleanContract.Mode mode) {
        if (mode == null) {
            return refuse(CleanContract.Code.INVALID, null, "模式无效");
        }
        dropExpired();
        if (previews.size() >= MAX_PREVIEWS) {
            return refuse(CleanContract.Code.BUSY, null, "预览太多，请先完成或等它们过期");
        }
        List<CleanContract.Target> visible;
        try {
            visible = copyTargets(host.visible(mode));
        } catch (IOException error) {
            return refuse(CleanContract.Code.IO, null, "暂时列不出可清理的缓存");
        }
        if (visible.size() > MAX_TARGETS) {
            return refuse(CleanContract.Code.INVALID, null, "这次可见的目标太多");
        }
        if (duplicateMetadata(visible)) {
            return refuse(CleanContract.Code.INVALID, null, "目标资料不一致");
        }
        long bytes = 0;
        for (CleanContract.Target target : visible) {
            if (!packageOk(target.packageName()) || target.estimatedBytes() < 0) {
                return refuse(CleanContract.Code.INVALID, null, "目标无效");
            }
            if (bytes > Long.MAX_VALUE - target.estimatedBytes()) {
                return refuse(CleanContract.Code.INVALID, null, "估计大小溢出");
            }
            bytes += target.estimatedBytes();
        }
        String previewId = ids.get();
        String batchId = ids.get();
        if (!CleanStore.idOk(previewId) || !CleanStore.idOk(batchId)) {
            return refuse(CleanContract.Code.INVALID, null, "编号无效");
        }
        CleanContract.Preview preview = new CleanContract.Preview(previewId, batchId, mode,
                time.wallMs() + PREVIEW_TTL_MS, visible);
        previews.put(previewId, new Held(preview, time.elapsedMs()));
        return new CleanContract.Offered(preview);
    }

    @Override
    public synchronized CleanContract.Reply execute(CleanContract.Execute request) {
        if (request != null && request.packages() != null) {
            for (String name : request.packages()) {
                if (name == null) {
                    return refuse(CleanContract.Code.INVALID, request.batchId(), "包名重复或无效");
                }
            }
            request = new CleanContract.Execute(request.previewId(), request.batchId(), request.mode(),
                    request.confirm(), List.copyOf(request.packages()));
        }
        if (recoverBlocked) {
            return refuse(CleanContract.Code.IO, request == null ? null : request.batchId(), "恢复记录没有写完");
        }
        CleanContract.Rejection invalid = validate(request);
        if (invalid != null) {
            return new CleanContract.Refused(invalid);
        }
        Optional<CleanContract.Entry> existing;
        try {
            existing = store.read(request.batchId());
        } catch (CleanStore.Corrupt error) {
            return refuse(CleanContract.Code.CORRUPT, request.batchId(), "这张记录已损坏");
        } catch (IOException error) {
            return refuse(CleanContract.Code.IO, request.batchId(), "暂时读不出这张记录");
        }
        if (existing.isPresent()) {
            if (sameRequest(existing.get().request(), request)) {
                return new CleanContract.Report(existing.get().receipt());
            }
            return refuse(CleanContract.Code.CONFLICT, request.batchId(), "批次内容已变化");
        }
        dropExpired();
        Held held = previews.get(request.previewId());
        if (held == null) {
            return refuse(CleanContract.Code.EXPIRED, request.batchId(), "预览已过期");
        }
        CleanContract.Preview preview = held.preview();
        if (preview.mode() != request.mode() || !preview.batchId().equals(request.batchId())) {
            return refuse(CleanContract.Code.INVALID, request.batchId(), "预览和批次不一致");
        }
        Map<String, CleanContract.Target> offered = new LinkedHashMap<>();
        for (CleanContract.Target target : preview.targets()) {
            offered.put(target.packageName(), target);
        }
        List<CleanContract.Target> selected = new ArrayList<>();
        for (String name : request.packages()) {
            CleanContract.Target target = offered.get(name);
            if (target == null) {
                return refuse(CleanContract.Code.INVALID, request.batchId(), "选择不在这次预览里");
            }
            selected.add(target);
        }
        List<CleanContract.Target> visible;
        try {
            visible = copyTargets(host.visible(request.mode()));
        } catch (IOException error) {
            return refuse(CleanContract.Code.IO, request.batchId(), "暂时列不出可清理的缓存");
        }
        Map<String, CleanContract.Target> now = new LinkedHashMap<>();
        for (CleanContract.Target target : visible) {
            now.put(target.packageName(), target);
        }
        for (CleanContract.Target target : selected) {
            CleanContract.Target current = now.get(target.packageName());
            if (current == null || current.own() != target.own()) {
                return refuse(CleanContract.Code.TARGET_CHANGED, request.batchId(), "清理目标已经变化");
            }
            if (request.mode() == CleanContract.Mode.STANDARD && !current.own()) {
                return refuse(CleanContract.Code.DENIED, request.batchId(), "标准模式只清理本应用");
            }
        }
        List<CleanContract.Step> steps = new ArrayList<>();
        for (CleanContract.Target target : selected) {
            steps.add(new CleanContract.Step(target.packageName(), target.estimatedBytes(),
                    CleanContract.StepState.PENDING, null));
        }
        CleanContract.Receipt receipt = new CleanContract.Receipt(2, request.batchId(), request.mode(), 1,
                CleanContract.BatchState.RUNNING, List.copyOf(steps), time.wallMs());
        CleanContract.Entry entry = new CleanContract.Entry(canonical(request), receipt);
        try {
            store.create(entry);
        } catch (IOException error) {
            return refuse(CleanContract.Code.IO, request.batchId(), "批次还没有开始");
        }
        previews.remove(request.previewId());
        ownFlags.clear();
        for (CleanContract.Target target : selected) {
            ownFlags.put(target.packageName(), target.own());
        }
        probe.hit("created");
        return run(entry);
    }

    @Override
    public synchronized CleanContract.Reply status(String batchId) {
        if (!CleanStore.idOk(batchId)) {
            return refuse(CleanContract.Code.INVALID, null, "回执编号无效");
        }
        if (recoverBlocked) {
            return refuse(CleanContract.Code.IO, batchId, "恢复记录没有写完");
        }
        try {
            Optional<CleanContract.Entry> entry = store.read(batchId);
            if (entry.isEmpty()) {
                return refuse(CleanContract.Code.NOT_FOUND, batchId, "没有这张回执");
            }
            return new CleanContract.Report(entry.get().receipt());
        } catch (CleanStore.Corrupt error) {
            return refuse(CleanContract.Code.CORRUPT, batchId, "这张记录已损坏");
        } catch (IOException error) {
            return refuse(CleanContract.Code.IO, batchId, "暂时读不出这张记录");
        }
    }

    private CleanContract.Reply run(CleanContract.Entry entry) {
        List<CleanContract.Step> steps = new ArrayList<>(entry.receipt().items());
        for (int index = 0; index < steps.size(); index++) {
            CleanContract.Step current = steps.get(index);
            steps.set(index, new CleanContract.Step(current.packageName(), current.estimatedBytes(),
                    CleanContract.StepState.RUNNING, null));
            CleanContract.Entry running = commit(entry, steps, CleanContract.BatchState.RUNNING);
            if (running == null) {
                return refuse(CleanContract.Code.IO, entry.receipt().batchId(), "批次记录没有写完");
            }
            entry = running;
            probe.hit("running:" + current.packageName());
            CleanContract.StepState outcome;
            CleanContract.Code code = null;
            try {
                CleanContract.Target target = new CleanContract.Target(current.packageName(), current.estimatedBytes(),
                        Boolean.TRUE.equals(ownFlags.get(current.packageName())));
                host.clear(entry.receipt().mode(), target);
                outcome = CleanContract.StepState.COMPLETE;
            } catch (DefiniteRefusal error) {
                outcome = CleanContract.StepState.FAILED;
                code = CleanContract.Code.EXECUTION_FAILED;
            } catch (Exception error) {
                outcome = CleanContract.StepState.UNKNOWN;
                code = CleanContract.Code.UNKNOWN;
            }
            steps.set(index, new CleanContract.Step(current.packageName(), current.estimatedBytes(), outcome, code));
            if (outcome != CleanContract.StepState.COMPLETE) {
                for (int rest = index + 1; rest < steps.size(); rest++) {
                    CleanContract.Step skipped = steps.get(rest);
                    steps.set(rest, new CleanContract.Step(skipped.packageName(), skipped.estimatedBytes(),
                            CleanContract.StepState.SKIPPED, code));
                }
                CleanContract.Entry stopped = commit(entry, steps, summarize(steps));
                if (stopped == null) {
                    return refuse(CleanContract.Code.IO, entry.receipt().batchId(), "批次记录没有写完");
                }
                probe.hit("result:" + current.packageName());
                return new CleanContract.Report(stopped.receipt());
            }
            CleanContract.Entry advanced = commit(entry, steps,
                    index == steps.size() - 1 ? CleanContract.BatchState.COMPLETE : CleanContract.BatchState.RUNNING);
            if (advanced == null) {
                return refuse(CleanContract.Code.IO, entry.receipt().batchId(), "批次记录没有写完");
            }
            entry = advanced;
            probe.hit("result:" + current.packageName());
        }
        return new CleanContract.Report(entry.receipt());
    }

    private CleanContract.Entry commit(CleanContract.Entry previous, List<CleanContract.Step> steps,
                                       CleanContract.BatchState state) {
        long revision = previous.receipt().revision() + 1;
        CleanContract.Receipt receipt = new CleanContract.Receipt(2, previous.receipt().batchId(),
                previous.receipt().mode(), revision, state, List.copyOf(steps), time.wallMs());
        CleanContract.Entry next = new CleanContract.Entry(previous.request(), receipt);
        try {
            store.replace(previous.receipt().revision(), next);
            return next;
        } catch (IOException error) {
            return null;
        }
    }

    private void recover() {
        List<String> ids;
        try {
            ids = store.unfinished();
        } catch (IOException error) {
            recoverBlocked = true;
            return;
        }
        for (String id : ids) {
            probe.hit("recover");
            CleanContract.Entry entry;
            try {
                entry = store.read(id).orElse(null);
            } catch (IOException error) {
                recoverBlocked = true;
                return;
            }
            if (entry == null || entry.receipt().state() != CleanContract.BatchState.RUNNING) {
                continue;
            }
            List<CleanContract.Step> steps = new ArrayList<>();
            boolean started = false;
            for (CleanContract.Step step : entry.receipt().items()) {
                if (step.state() == CleanContract.StepState.RUNNING) {
                    started = true;
                    steps.add(new CleanContract.Step(step.packageName(), step.estimatedBytes(),
                            CleanContract.StepState.UNKNOWN, CleanContract.Code.UNKNOWN));
                } else if (step.state() == CleanContract.StepState.PENDING) {
                    steps.add(new CleanContract.Step(step.packageName(), step.estimatedBytes(),
                            CleanContract.StepState.SKIPPED, CleanContract.Code.UNKNOWN));
                } else {
                    if (step.state() == CleanContract.StepState.COMPLETE) {
                        started = true;
                    }
                    steps.add(step);
                }
            }
            CleanContract.BatchState state = started ? summarize(steps) : CleanContract.BatchState.FAILED;
            if (!started) {
                state = CleanContract.BatchState.FAILED;
            }
            CleanContract.Entry next = commit(entry, steps, state);
            if (next == null) {
                recoverBlocked = true;
                return;
            }
        }
    }

    private static CleanContract.BatchState summarize(List<CleanContract.Step> steps) {
        boolean unknown = false;
        boolean complete = false;
        boolean failed = false;
        for (CleanContract.Step step : steps) {
            if (step.state() == CleanContract.StepState.UNKNOWN || step.state() == CleanContract.StepState.RUNNING) {
                unknown = true;
            } else if (step.state() == CleanContract.StepState.COMPLETE) {
                complete = true;
            } else if (step.state() == CleanContract.StepState.FAILED) {
                failed = true;
            }
        }
        if (unknown) {
            return CleanContract.BatchState.UNKNOWN;
        }
        if (complete && !failed && steps.stream().allMatch(step -> step.state() == CleanContract.StepState.COMPLETE)) {
            return CleanContract.BatchState.COMPLETE;
        }
        if (complete) {
            return CleanContract.BatchState.PARTIAL;
        }
        return CleanContract.BatchState.FAILED;
    }

    private CleanContract.Rejection validate(CleanContract.Execute request) {
        if (request == null || request.mode() == null || !request.confirm()) {
            return new CleanContract.Rejection(CleanContract.Code.INVALID, request == null ? null : request.batchId(), "需要确认");
        }
        if (!CleanStore.idOk(request.previewId()) || !CleanStore.idOk(request.batchId())) {
            return new CleanContract.Rejection(CleanContract.Code.INVALID, null, "编号无效");
        }
        if (request.packages() == null || request.packages().isEmpty() || request.packages().size() > MAX_PACKAGES) {
            return new CleanContract.Rejection(CleanContract.Code.INVALID, request.batchId(), "选择数量无效");
        }
        List<String> seen = new ArrayList<>();
        for (String name : request.packages()) {
            if (!packageOk(name) || seen.contains(name)) {
                return new CleanContract.Rejection(CleanContract.Code.INVALID, request.batchId(), "包名重复或无效");
            }
            seen.add(name);
        }
        return null;
    }

    private void dropExpired() {
        long now = time.elapsedMs();
        previews.entrySet().removeIf(item -> now - item.getValue().bornElapsed() >= PREVIEW_TTL_MS);
    }

    private static CleanContract.Execute canonical(CleanContract.Execute request) {
        List<String> packages = new ArrayList<>(request.packages());
        packages.sort(Comparator.naturalOrder());
        return new CleanContract.Execute(request.previewId(), request.batchId(), request.mode(), true, List.copyOf(packages));
    }

    private static boolean sameRequest(CleanContract.Execute stored, CleanContract.Execute request) {
        CleanContract.Execute left = canonical(stored);
        CleanContract.Execute right = canonical(request);
        return left.previewId().equals(right.previewId()) && left.batchId().equals(right.batchId())
                && left.mode() == right.mode() && left.confirm() == right.confirm()
                && left.packages().equals(right.packages());
    }

    private static List<CleanContract.Target> copyTargets(List<CleanContract.Target> source) {
        return List.copyOf(source == null ? List.of() : source);
    }

    private static boolean duplicateMetadata(List<CleanContract.Target> targets) {
        Map<String, CleanContract.Target> seen = new LinkedHashMap<>();
        for (CleanContract.Target target : targets) {
            CleanContract.Target previous = seen.putIfAbsent(target.packageName(), target);
            if (previous != null && (previous.estimatedBytes() != target.estimatedBytes() || previous.own() != target.own())) {
                return true;
            }
            if (previous != null) {
                return true;
            }
        }
        return false;
    }

    private static boolean packageOk(String name) {
        return name != null && PACKAGE.matcher(name).matches();
    }

    private static CleanContract.Refused refuse(CleanContract.Code code, String batchId, String message) {
        return new CleanContract.Refused(new CleanContract.Rejection(code, batchId, message));
    }

    @SuppressWarnings("unused")
    private static String lower(Enum<?> value) {
        return value.name().toLowerCase(Locale.ROOT);
    }
}
