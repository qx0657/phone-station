package dev.phonestation;

import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.LongSupplier;
import java.util.function.Supplier;
import java.util.regex.Pattern;

/** One current gallery generation. Pages are not cached. */
final class GallerySession implements GalleryContract.Reader {
    static final long LIFETIME_NANOS = 600L * 1_000_000_000L;
    private static final Pattern SNAPSHOT = Pattern.compile("^[0-9a-f]{32}$");

    private final GalleryContract.Source source;
    private final LongSupplier clock;
    private final Supplier<String> snapshots;
    private final Object lock = new Object();
    private long epoch;
    private Generation current;
    private boolean building;
    private final List<Runnable> inflight = new ArrayList<>();

    GallerySession(GalleryContract.Source source, LongSupplier clock, Supplier<String> snapshots) {
        if (source == null || clock == null || snapshots == null) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        this.source = source;
        this.clock = clock;
        this.snapshots = snapshots;
    }

    /** Sixteen secure-random bytes, written as 32 lowercase hex digits. */
    static Supplier<String> secureSnapshots() {
        SecureRandom random = new SecureRandom();
        return () -> {
            byte[] bytes = new byte[16];
            random.nextBytes(bytes);
            StringBuilder hex = new StringBuilder(32);
            for (byte value : bytes) {
                hex.append(Character.forDigit((value >> 4) & 0xf, 16));
                hex.append(Character.forDigit(value & 0xf, 16));
            }
            return hex.toString();
        };
    }

    @Override
    public <R> R open(java.nio.file.Path home, GalleryContract.Open request, GalleryContract.Budget budget,
                      GalleryContract.Encoder<GalleryContract.Summary, R> encoder) {
        if (home == null || request == null || request.version() == null || budget == null || encoder == null) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        budget.check();
        Watch watch = watch(budget);
        try {
            if (watch.stop.get()) {
                throw fault(GalleryContract.Code.CANCELLED);
            }
            GalleryContract.Scope scope = callScope(home);
            if (request.fresh()) {
                invalidate(GalleryContract.Reason.FRESH);
            }
            return load(scope, budget, watch.stop, (loaded, index, snapshot) -> encoder.encode(summary(snapshot, index)));
        } finally {
            watch.close();
        }
    }

    @Override
    public <R> R read(java.nio.file.Path home, GalleryContract.Read request, GalleryContract.Budget budget,
                      GalleryContract.Encoder<GalleryContract.Batch, R> encoder) {
        if (home == null || request == null || request.position() == null || budget == null || encoder == null) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        if (request.limit() < 1 || request.limit() > 200) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        boolean versionTwo = request.position() instanceof GalleryContract.Cursor;
        if (versionTwo) {
            validateCursor((GalleryContract.Cursor) request.position());
            if (request.album() == null || request.album().isBlank()) {
                throw fault(GalleryContract.Code.INVALID_REQUEST);
            }
        } else if (request.position() instanceof GalleryContract.Offset offset) {
            if (offset.value() < 0) {
                throw fault(GalleryContract.Code.INVALID_REQUEST);
            }
        } else {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        budget.check();
        Watch watch = watch(budget);
        try {
            if (watch.stop.get()) {
                throw fault(GalleryContract.Code.CANCELLED);
            }
            GalleryContract.Scope scope = callScope(home);
            if (!versionTwo && ((GalleryContract.Offset) request.position()).fresh()) {
                invalidate(GalleryContract.Reason.FRESH);
            }
            if (versionTwo) {
                GalleryContract.Cursor cursor = (GalleryContract.Cursor) request.position();
                Generation generation = require(scope, cursor.snapshot());
                budget.check();
                GalleryContract.Batch batch = page(generation.scope, generation.index, generation.snapshot, request, budget, true);
                R encoded = encoder.encode(batch);
                confirm(generation, budget, callScope(home), watch.stop);
                return encoded;
            }
            return load(scope, budget, watch.stop, (loaded, index, snapshot) -> {
                GalleryContract.Batch batch = page(loaded, index, snapshot, request, budget, false);
                return encoder.encode(batch);
            });
        } finally {
            watch.close();
        }
    }

    @Override
    public void invalidate(GalleryContract.Reason reason) {
        List<Runnable> hooks;
        synchronized (lock) {
            hooks = drop();
        }
        fire(hooks);
    }

    long born() {
        synchronized (lock) {
            if (current == null) {
                throw new IllegalStateException("empty");
            }
            return current.born;
        }
    }

    String snapshot() {
        synchronized (lock) {
            if (current == null) {
                throw new IllegalStateException("empty");
            }
            return current.snapshot;
        }
    }

    boolean published() {
        synchronized (lock) {
            return current != null;
        }
    }

    private <R> R load(GalleryContract.Scope scope, GalleryContract.Budget budget, AtomicBoolean stop, ViewEncoder<R> encoder) {
        Generation previous = null;
        long buildEpoch = 0;
        boolean owner = false;
        Generation reused = null;
        List<Runnable> hooks;
        synchronized (lock) {
            while (building) {
                try {
                    lock.wait();
                } catch (InterruptedException interrupted) {
                    Thread.currentThread().interrupt();
                    throw fault(GalleryContract.Code.CANCELLED);
                }
            }
            hooks = expireIfDue(clock.getAsLong());
            if (current != null && same(current.scope, scope)) {
                reused = current;
            } else {
                owner = true;
                building = true;
                previous = current;
                current = null;
                buildEpoch = epoch;
            }
        }
        fire(hooks);
        if (!owner) {
            budget.check();
            R encoded = encoder.encode(reused.scope, reused.index, reused.snapshot);
            confirm(reused, budget, callScope(scope.home()), stop);
            return encoded;
        }
        try {
            if (stale(buildEpoch)) {
                throw fault(GalleryContract.Code.SNAPSHOT_EXPIRED);
            }
            budget.check();
            GalleryIndex.Builder builder = new GalleryIndex.Builder(scope);
            source.scan(scope, budget, builder::accept);
            GalleryIndex index = builder.finish();
            if (stale(buildEpoch)) {
                throw fault(GalleryContract.Code.SNAPSHOT_EXPIRED);
            }
            String snapshot = snapshots.get();
            if (snapshot == null || !SNAPSHOT.matcher(snapshot).matches()) {
                throw fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
            }
            budget.check();
            R encoded = encoder.encode(scope, index, snapshot);
            GalleryContract.Scope latest = callScope(scope.home());
            synchronized (lock) {
                if (epoch != buildEpoch || current != null || !same(latest, scope)) {
                    throw fault(GalleryContract.Code.SNAPSHOT_EXPIRED);
                }
                budget.check();
                long born = clock.getAsLong();
                budget.claimSuccess();
                current = new Generation(latest, epoch, born, snapshot, index);
            }
            return encoded;
        } catch (Throwable error) {
            synchronized (lock) {
                if (epoch == buildEpoch && current == null && !permission(error)) {
                    current = previous;
                }
            }
            rethrow(error);
            throw new IllegalStateException(error);
        } finally {
            synchronized (lock) {
                building = false;
                lock.notifyAll();
            }
        }
    }

    private Generation require(GalleryContract.Scope scope, String snapshot) {
        List<Runnable> hooks;
        Generation generation;
        synchronized (lock) {
            while (building) {
                try {
                    lock.wait();
                } catch (InterruptedException interrupted) {
                    Thread.currentThread().interrupt();
                    throw fault(GalleryContract.Code.CANCELLED);
                }
            }
            hooks = expireIfDue(clock.getAsLong());
            generation = current;
            if (generation == null || !snapshot.equals(generation.snapshot) || !same(generation.scope, scope)) {
                generation = null;
            }
        }
        fire(hooks);
        if (generation == null) {
            throw fault(GalleryContract.Code.SNAPSHOT_EXPIRED);
        }
        return generation;
    }

    private void confirm(Generation generation, GalleryContract.Budget budget, GalleryContract.Scope scope, AtomicBoolean stop) {
        List<Runnable> hooks;
        GalleryContract.Fault failure = null;
        synchronized (lock) {
            hooks = expireIfDue(clock.getAsLong());
            if (current != generation) {
                failure = fault(GalleryContract.Code.SNAPSHOT_EXPIRED);
            } else if (!same(scope, generation.scope)) {
                hooks = combine(hooks, drop());
                failure = fault(GalleryContract.Code.SNAPSHOT_EXPIRED);
            } else if (stop.get()) {
                failure = fault(GalleryContract.Code.CANCELLED);
            } else {
                try {
                    budget.check();
                    budget.claimSuccess();
                } catch (GalleryContract.Fault fault) {
                    failure = fault;
                }
            }
        }
        fire(hooks);
        if (failure != null) {
            throw failure;
        }
    }

    private GalleryContract.Batch page(GalleryContract.Scope scope, GalleryIndex index, String snapshot,
                                       GalleryContract.Read request, GalleryContract.Budget budget, boolean versionTwo) {
        int slot = resolve(index, request.album(), !versionTwo);
        int start;
        if (versionTwo) {
            GalleryContract.Cursor cursor = (GalleryContract.Cursor) request.position();
            if (cursor.value() == null) {
                start = 0;
            } else {
                int[] parts = cursorParts(cursor);
                if (slot < 0 || parts[0] != slot) {
                    throw fault(GalleryContract.Code.INVALID_CURSOR);
                }
                start = parts[1];
            }
        } else {
            start = ((GalleryContract.Offset) request.position()).value();
        }
        int total = slot < 0 ? 0 : index.count(slot);
        if (versionTwo && request.position() instanceof GalleryContract.Cursor cursor && cursor.value() != null) {
            if (start <= 0 || start >= total) {
                throw fault(GalleryContract.Code.INVALID_CURSOR);
            }
        }
        int size = Math.min(request.limit(), Math.max(0, total - start));
        List<GalleryContract.Entry> entries = List.of();
        if (size > 0) {
            List<Long> ids = new ArrayList<>(size);
            List<GalleryContract.Key> keys = new ArrayList<>(size);
            for (int indexInPage = 0; indexInPage < size; indexInPage++) {
                GalleryContract.Key key = index.key(slot, start + indexInPage);
                keys.add(key);
                ids.add(key.id());
            }
            List<GalleryContract.Raw> returned = new ArrayList<>();
            source.read(scope, List.copyOf(ids), budget, returned::add);
            entries = refill(scope, index, keys, returned);
        }
        String next = start + size < total ? snapshot + "." + slot + "." + (start + size) : null;
        String album = slot < 0 ? request.album() : index.albums().get(slot).id();
        GalleryContract.Items items = new GalleryContract.Items(snapshot, album, start, total, entries, next);
        return new GalleryContract.Batch(summary(snapshot, index), items, slot);
    }

    private List<GalleryContract.Entry> refill(GalleryContract.Scope scope, GalleryIndex index,
                                               List<GalleryContract.Key> keys, List<GalleryContract.Raw> returned) {
        Map<Long, GalleryContract.Raw> byId = new LinkedHashMap<>();
        boolean duplicate = false;
        for (GalleryContract.Raw raw : returned) {
            if (raw == null || raw.id() == null || byId.put(raw.id(), raw) != null) {
                duplicate = true;
            }
        }
        GalleryContract.Entry[] entries = new GalleryContract.Entry[keys.size()];
        boolean mismatch = duplicate || byId.size() != keys.size();
        if (!mismatch) {
            for (int indexInPage = 0; indexInPage < keys.size(); indexInPage++) {
                GalleryContract.Key key = keys.get(indexInPage);
                GalleryContract.Raw raw = byId.get(key.id());
                GalleryContract.Entry entry = raw == null ? null : GalleryIndex.normalize(scope, raw);
                long seconds = raw == null || raw.modifiedSeconds() == null ? -1L : raw.modifiedSeconds();
                int actual = -1;
                if (entry != null) {
                    try {
                        actual = index.slot(entry.album());
                    } catch (GalleryContract.Fault ignored) {
                        actual = -1;
                    }
                }
                if (raw == null || entry == null || entry.bytes() != key.bytes() || seconds != key.modifiedSeconds() || actual != key.slot()) {
                    mismatch = true;
                    break;
                }
                entries[indexInPage] = entry;
            }
        }
        if (mismatch) {
            invalidate(GalleryContract.Reason.SOURCE_CHANGE);
            throw fault(GalleryContract.Code.SNAPSHOT_EXPIRED);
        }
        return List.copyOf(java.util.Arrays.asList(entries));
    }

    private int resolve(GalleryIndex index, String album, boolean versionOne) {
        String requested = album == null ? "" : album;
        if ("all".equals(requested) || (versionOne && requested.isEmpty())) {
            return 0;
        }
        if (requested.isEmpty()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        if (versionOne && ".".equals(requested)) {
            return slotOrEmpty(index, "dir/");
        }
        if (versionOne && "./all".equals(requested)) {
            return slotOrEmpty(index, "dir/all");
        }
        // A V1 name that already starts with dir/ is not a directory segment. Do not strip it and look it up again.
        if (versionOne && requested.startsWith("dir/")) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        Integer exact = trySlot(index, requested);
        if (exact != null) {
            return exact;
        }
        if (!versionOne) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        return slotOrEmpty(index, "dir/" + requested);
    }

    private static Integer trySlot(GalleryIndex index, String album) {
        try {
            return index.slot(album);
        } catch (GalleryContract.Fault fault) {
            return null;
        }
    }

    private static int slotOrEmpty(GalleryIndex index, String album) {
        Integer slot = trySlot(index, album);
        return slot == null ? -1 : slot;
    }

    private GalleryContract.Scope callScope(java.nio.file.Path home) {
        try {
            GalleryContract.Scope scope = source.scope(home);
            if (scope == null || scope.home() == null || scope.volume() == null || scope.visibility() == null) {
                throw fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
            }
            return scope;
        } catch (GalleryContract.Fault fault) {
            if (fault.code == GalleryContract.Code.PERMISSION_DENIED) {
                invalidate(GalleryContract.Reason.PERMISSION);
            }
            throw fault;
        }
    }

    private boolean stale(long buildEpoch) {
        synchronized (lock) {
            return epoch != buildEpoch;
        }
    }

    private List<Runnable> expireIfDue(long now) {
        if (current == null) {
            return List.of();
        }
        if (now < current.born || now - current.born >= LIFETIME_NANOS) {
            return drop();
        }
        return List.of();
    }

    private List<Runnable> drop() {
        epoch++;
        current = null;
        List<Runnable> hooks = List.copyOf(inflight);
        inflight.clear();
        return hooks;
    }

    private static void fire(List<Runnable> hooks) {
        for (Runnable hook : hooks) {
            hook.run();
        }
    }

    private static List<Runnable> combine(List<Runnable> first, List<Runnable> second) {
        if (first.isEmpty()) {
            return second;
        }
        if (second.isEmpty()) {
            return first;
        }
        List<Runnable> both = new ArrayList<>(first.size() + second.size());
        both.addAll(first);
        both.addAll(second);
        return both;
    }

    private Watch watch(GalleryContract.Budget budget) {
        Watch watch = new Watch();
        synchronized (lock) {
            inflight.add(watch.hook);
        }
        watch.registration = budget.onCancel(watch.hook);
        return watch;
    }

    private static boolean same(GalleryContract.Scope left, GalleryContract.Scope right) {
        return left.home().normalize().equals(right.home().normalize())
                && left.volume().equals(right.volume())
                && left.visibility().equals(right.visibility());
    }

    private static GalleryContract.Summary summary(String snapshot, GalleryIndex index) {
        return new GalleryContract.Summary(snapshot, List.copyOf(index.albums()));
    }

    private static void validateCursor(GalleryContract.Cursor cursor) {
        if (cursor == null || cursor.snapshot() == null || !SNAPSHOT.matcher(cursor.snapshot()).matches()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        if (cursor.value() == null) {
            return;
        }
        cursorParts(cursor);
    }

    private static int[] cursorParts(GalleryContract.Cursor cursor) {
        String value = cursor.value();
        if (value.isEmpty() || value.length() > 64) {
            throw fault(GalleryContract.Code.INVALID_CURSOR);
        }
        for (int index = 0; index < value.length(); index++) {
            if (value.charAt(index) > 127) {
                throw fault(GalleryContract.Code.INVALID_CURSOR);
            }
        }
        String[] parts = value.split("\\.", -1);
        if (parts.length != 3 || !cursor.snapshot().equals(parts[0]) || !SNAPSHOT.matcher(parts[0]).matches()) {
            throw fault(GalleryContract.Code.INVALID_CURSOR);
        }
        return new int[] {number(parts[1], true), number(parts[2], false)};
    }

    private static int number(String text, boolean allowZero) {
        if (text.isEmpty() || text.length() > 10) {
            throw fault(GalleryContract.Code.INVALID_CURSOR);
        }
        if (text.charAt(0) == '0' && !(allowZero && "0".equals(text))) {
            throw fault(GalleryContract.Code.INVALID_CURSOR);
        }
        for (int index = 0; index < text.length(); index++) {
            char value = text.charAt(index);
            if (value < '0' || value > '9') {
                throw fault(GalleryContract.Code.INVALID_CURSOR);
            }
        }
        try {
            int parsed = Integer.parseInt(text);
            if (!allowZero && parsed <= 0) {
                throw fault(GalleryContract.Code.INVALID_CURSOR);
            }
            return parsed;
        } catch (NumberFormatException overflow) {
            throw fault(GalleryContract.Code.INVALID_CURSOR);
        }
    }

    private static boolean permission(Throwable error) {
        return error instanceof GalleryContract.Fault fault && fault.code == GalleryContract.Code.PERMISSION_DENIED;
    }

    private static void rethrow(Throwable error) {
        if (error instanceof RuntimeException runtime) {
            throw runtime;
        }
        if (error instanceof Error serious) {
            throw serious;
        }
    }

    private static GalleryContract.Fault fault(GalleryContract.Code code) {
        return new GalleryContract.Fault(code);
    }

    @FunctionalInterface
    private interface ViewEncoder<R> {
        R encode(GalleryContract.Scope scope, GalleryIndex index, String snapshot);
    }

    private final class Watch {
        final AtomicBoolean stop = new AtomicBoolean();
        final Runnable hook = () -> stop.set(true);
        GalleryContract.Registration registration;

        void close() {
            if (registration != null) {
                registration.close();
            }
            synchronized (lock) {
                inflight.remove(hook);
            }
        }
    }

    private static final class Generation {
        final GalleryContract.Scope scope;
        final long epoch;
        final long born;
        final String snapshot;
        final GalleryIndex index;

        Generation(GalleryContract.Scope scope, long epoch, long born, String snapshot, GalleryIndex index) {
            this.scope = scope;
            this.epoch = epoch;
            this.born = born;
            this.snapshot = snapshot;
            this.index = index;
        }
    }
}
