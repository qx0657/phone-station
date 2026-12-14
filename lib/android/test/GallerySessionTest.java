package dev.phonestation;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.LongSupplier;
import java.util.function.Supplier;

final class GallerySessionTest {
    private static final Path HOME = Path.of("/storage/emulated/0");
    private static final Path OTHER = Path.of("/storage/emulated/1");

    public static void main(String[] args) {
        f01();
        f04();
        f05();
        edges();
        samples();
        dropSnapshotClearsSession();
        storeEdges();
        System.out.println("GallerySessionTest ok");
    }

    private static void f01() {
        Library library = new Library(f01Rows());
        Harness harness = new Harness(library);
        GalleryContract.Summary summary = harness.open(false);
        expect(library.scans == 1 && library.reads == 0, "f01 summary is one scan");
        expect(summary.albums().get(0).count() == 73 && summary.albums().get(0).bytes() == 73, "f01 all");
        expect(summary.albums().get(1).count() == 73 && summary.albums().get(1).bytes() == 73, "f01 camera");
        GalleryContract.Batch first = harness.page(summary.snapshot(), null);
        GalleryContract.Batch second = harness.page(summary.snapshot(), first.candidates().nextCursor());
        GalleryContract.Batch third = harness.page(summary.snapshot(), second.candidates().nextCursor());
        expect(library.scans == 1 && library.reads == 3, "f01 one scan and three refills");
        expect(ids(first).equals(range(74, 39)) && first.candidates().start() == 0, "f01 first page");
        expect(ids(second).equals(range(37, 2)) && second.candidates().start() == 36, "f01 second page");
        expect(ids(third).equals(List.of(1L)) && third.candidates().start() == 72, "f01 last page");
        expect(cursorNext(first) == 36 && cursorNext(second) == 72 && third.candidates().nextCursor() == null, "f01 successors");
        expect(harness.session.born() == 0L, "f01 born stays at publish");
    }

    private static void f04() {
        Library library = new Library(f01Rows());
        Harness harness = new Harness(library);
        GalleryContract.Summary summary = harness.open(false);
        String first = summary.snapshot();
        harness.clock.nanos = 540L * 1_000_000_000L;
        GalleryContract.Batch page = harness.page(first, null);
        harness.clock.nanos = 599L * 1_000_000_000L;
        GalleryContract.Batch again = harness.page(first, null);
        expect(library.scans == 1 && library.reads == 2, "f04 hits do not rebuild");
        expect(harness.session.born() == 0L && page.candidates().nextCursor().equals(again.candidates().nextCursor()), "f04 born and next stay");
        harness.clock.nanos = GallerySession.LIFETIME_NANOS;
        must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> harness.page(first, null));
        expect(library.scans == 1 && library.reads == 2, "f04 expiry does not refill");
        GalleryContract.Summary renewed = harness.open(false);
        expect(library.scans == 2 && !first.equals(renewed.snapshot()), "f04 the next summary builds one generation");
        must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> harness.page(first, null));

        Library backwards = new Library(f01Rows());
        Harness reverse = new Harness(backwards);
        reverse.clock.nanos = 100L * 1_000_000_000L;
        GalleryContract.Summary held = reverse.open(false);
        reverse.clock.nanos = 50L * 1_000_000_000L;
        must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> reverse.page(held.snapshot(), null));
        expect(backwards.scans == 1 && backwards.reads == 0, "f04 a backwards clock does not refill");
        GalleryContract.Summary rebuilt = reverse.open(false);
        expect(backwards.scans == 2 && !held.snapshot().equals(rebuilt.snapshot()), "f04 one generation after the clock moves back");

        Library refresh = new Library(List.of(photo(1, 5, "DCIM", "a.jpg")));
        Harness fresh = new Harness(refresh);
        String before = fresh.open(false).snapshot();
        fresh.clock.nanos = 10L * 1_000_000_000L;
        String after = fresh.open(true).snapshot();
        expect(refresh.scans == 2 && !before.equals(after), "f04 refresh changes the snapshot");
        must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> fresh.page(before, null));
        expect(ids(fresh.page(after, null)).equals(List.of(1L)), "f04 the new snapshot reads");

        Library homes = new Library(List.of(photo(1, 5, "DCIM", "a.jpg")));
        Harness moved = new Harness(homes);
        String home = moved.open(false).snapshot();
        int scans = homes.scans;
        GalleryContract.Summary other = moved.session.open(OTHER, new GalleryContract.Open(GalleryContract.Version.V2, false), moved.budget, value -> value);
        expect(homes.scans == scans + 1 && !home.equals(other.snapshot()), "f04 another home is a new generation");
        must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> moved.page(home, null));
        expect(homes.scans == scans + 1, "f04 the old home does not scan again");

        Library process = new Library(List.of(photo(1, 5, "DCIM", "a.jpg")));
        Harness firstProcess = new Harness(process);
        String previous = firstProcess.open(false).snapshot();
        Harness secondProcess = new Harness(process, firstProcess.snapshots, new Clock());
        int beforeRead = process.scans;
        must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> secondProcess.page(previous, null));
        expect(process.scans == beforeRead && process.reads == 0, "f04 a new process does not hit the old snapshot");
    }

    private static void f05() {
        Library library = new Library(List.of(photo(2, 5, "DCIM", "a.jpg"), photo(1, 4, "DCIM", "b.jpg")));
        Harness harness = new Harness(library);
        library.blockScan = true;
        library.scanGate.pause();
        AtomicInteger seen = new AtomicInteger();
        Thread worker = worker(() -> {
            try {
                harness.session.open(HOME, new GalleryContract.Open(GalleryContract.Version.V2, false), harness.budget, value -> value);
                seen.set(1);
            } catch (GalleryContract.Fault fault) {
                seen.set(fault.code == GalleryContract.Code.SNAPSHOT_EXPIRED ? 2 : 3);
            }
        });
        library.scanGate.waitEntered();
        harness.session.invalidate(GalleryContract.Reason.FILE_CHANGE);
        library.scanGate.resume();
        join(worker);
        expect(seen.get() == 2 && !harness.session.published(), "f05 invalidate during scan publishes nothing");
        expect(harness.open(false).albums().get(0).count() == 2, "f05 the next summary recovers");

        library.blockScan = true;
        library.scanGate.pause();
        library.scanFault = new GalleryContract.Fault(GalleryContract.Code.PERMISSION_DENIED);
        AtomicInteger permission = new AtomicInteger();
        Thread denied = worker(() -> {
            try {
                harness.open(true);
                permission.set(1);
            } catch (GalleryContract.Fault fault) {
                permission.set(fault.code == GalleryContract.Code.PERMISSION_DENIED ? 2 : 3);
            }
        });
        library.scanGate.waitEntered();
        library.scanGate.resume();
        join(denied);
        expect(permission.get() == 2 && !harness.session.published(), "f05 permission during scan wins");
        library.scanFault = null;
        expect(harness.open(false).albums().get(0).count() == 2, "f05 permission failure recovers");

        String kept = harness.session.snapshot();
        library.visibility = "narrow";
        library.blockScan = true;
        library.scanGate.pause();
        AtomicInteger timed = new AtomicInteger();
        Thread slow = worker(() -> {
            try {
                harness.session.open(HOME, new GalleryContract.Open(GalleryContract.Version.V2, false), harness.budget, value -> value);
                timed.set(1);
            } catch (GalleryContract.Fault fault) {
                timed.set(fault.code == GalleryContract.Code.TIMEOUT ? 2 : 3);
            }
        });
        library.scanGate.waitEntered();
        harness.budget.expire();
        library.scanGate.resume();
        join(slow);
        library.visibility = "readable";
        harness.budget = new Budget();
        expect(timed.get() == 2 && kept.equals(harness.session.snapshot()), "f05 timeout keeps the published generation");
        expect(ids(harness.page(kept, null)).equals(List.of(2L, 1L)), "f05 the kept generation still reads");

        library.blockEncode = true;
        library.encodeGate.pause();
        AtomicInteger encoded = new AtomicInteger();
        Thread encoding = worker(() -> {
            try {
                harness.session.open(HOME, new GalleryContract.Open(GalleryContract.Version.V1, true), harness.budget, value -> {
                    library.encodeGate.await();
                    return value;
                });
                encoded.set(1);
            } catch (GalleryContract.Fault fault) {
                encoded.set(fault.code == GalleryContract.Code.SNAPSHOT_EXPIRED ? 2 : 3);
            }
        });
        library.encodeGate.waitEntered();
        harness.session.invalidate(GalleryContract.Reason.FILE_CHANGE);
        library.encodeGate.resume();
        join(encoding);
        expect(encoded.get() == 2, "f05 invalidate during encode drops the candidate");
        GalleryContract.Summary restored = harness.open(false);
        expect(ids(harness.page(restored.snapshot(), null)).size() == 2, "f05 encode invalidation recovers");

        library.blockEncode = true;
        library.encodeGate.pause();
        AtomicInteger both = new AtomicInteger();
        Thread mixed = worker(() -> {
            try {
                harness.session.open(HOME, new GalleryContract.Open(GalleryContract.Version.V2, true), harness.budget, value -> {
                    library.encodeGate.await();
                    return value;
                });
                both.set(1);
            } catch (GalleryContract.Fault fault) {
                both.set(fault.code == GalleryContract.Code.PERMISSION_DENIED ? 2 : 3);
            }
        });
        library.encodeGate.waitEntered();
        library.scopeFault = new GalleryContract.Fault(GalleryContract.Code.PERMISSION_DENIED);
        harness.session.invalidate(GalleryContract.Reason.PERMISSION);
        library.encodeGate.resume();
        join(mixed);
        library.scopeFault = null;
        expect(both.get() == 2 && !harness.session.published(), "f05 permission outranks snapshot expiry");
        expect(harness.open(false).albums().get(0).count() == 2, "f05 permission during encode recovers");

        for (Library.Mode mode : List.of(Library.Mode.DROP, Library.Mode.ADD, Library.Mode.DUP, Library.Mode.MOVE, Library.Mode.RESIZE, Library.Mode.RETIME)) {
            String snapshot = harness.session.snapshot();
            library.mode = mode;
            must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> harness.page(snapshot, null));
            expect(!harness.session.published(), "f05 " + mode + " drops the generation");
            expect(harness.open(false).albums().get(0).count() == 2, "f05 " + mode + " recovers");
        }
        library.mode = Library.Mode.REVERSE;
        GalleryContract.Batch reversed = harness.page(harness.session.snapshot(), null);
        expect(ids(reversed).equals(List.of(2L, 1L)) && harness.session.published(), "f05 reversed refill stays in index order");

        library.scanFault = new GalleryContract.Fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> harness.open(true));
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> harness.open(true));
        expect(!harness.session.published(), "f05 failed builds leave no partial summary");
        library.scanFault = null;
        expect(harness.open(true).albums().get(0).count() == 2, "f05 a later build publishes one summary");

        race();
    }

    private static void race() {
        Library library = new Library(List.of(photo(1, 5, "DCIM", "a.jpg")));
        Harness harness = new Harness(library);
        library.blockEncode = true;
        library.encodeGate.pause();
        AtomicInteger late = new AtomicInteger();
        Thread first = worker(() -> {
            try {
                harness.session.open(HOME, new GalleryContract.Open(GalleryContract.Version.V2, false), harness.budget, value -> {
                    library.encodeGate.await();
                    return value;
                });
                late.set(1);
            } catch (GalleryContract.Fault fault) {
                late.set(fault.code == GalleryContract.Code.SNAPSHOT_EXPIRED ? 2 : 3);
            }
        });
        library.encodeGate.waitEntered();
        AtomicInteger newer = new AtomicInteger();
        Thread second = worker(() -> {
            try {
                GalleryContract.Summary summary = harness.session.open(HOME, new GalleryContract.Open(GalleryContract.Version.V2, false), new Budget(), value -> value);
                newer.set(summary.albums().get(0).count() == 1 ? 2 : 3);
            } catch (RuntimeException error) {
                newer.set(4);
            }
        });
        harness.session.invalidate(GalleryContract.Reason.FILE_CHANGE);
        library.encodeGate.resume();
        join(first);
        join(second);
        expect(late.get() == 2 && newer.get() == 2 && harness.session.published(), "f05 an old build cannot replace the newer generation");
        expect(ids(harness.page(harness.session.snapshot(), null)).equals(List.of(1L)), "f05 the newer generation remains readable");
    }

    private static void edges() {
        Library library = new Library(List.of(photo(1, 5, "DCIM", "a.jpg")));
        Harness harness = new Harness(library);
        must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> harness.page("0123456789abcdef0123456789abcdef", null));
        expect(library.scans == 0 && library.reads == 0, "v2 does not build a generation");
        must(GalleryContract.Code.INVALID_REQUEST, () -> harness.page("nope", null));
        must(GalleryContract.Code.INVALID_REQUEST, () -> harness.read(new GalleryContract.Read("all", 0, new GalleryContract.Offset(0, true, false))));
        expect(!harness.session.published(), "a bad limit does not refresh");
        GalleryContract.Summary summary = harness.open(false);
        must(GalleryContract.Code.INVALID_CURSOR, () -> harness.page(summary.snapshot(), summary.snapshot() + ".0.0"));
        must(GalleryContract.Code.INVALID_CURSOR, () -> harness.page(summary.snapshot(), summary.snapshot() + ".01.1"));
        must(GalleryContract.Code.INVALID_REQUEST, () -> harness.page(summary.snapshot(), null, "missing"));
        GalleryContract.Batch unknown = harness.session.read(HOME, new GalleryContract.Read("No/Such", 36, new GalleryContract.Offset(0, false, false)), harness.budget, value -> value);
        expect(unknown.slot() == -1 && unknown.candidates().items().isEmpty() && unknown.candidates().count() == 0, "unknown v1 album is empty");
        expect(library.reads == 0, "an empty page does not refill");
        GalleryContract.Batch past = harness.session.read(HOME, new GalleryContract.Read("all", 36, new GalleryContract.Offset(9, false, false)), harness.budget, value -> value);
        expect(past.candidates().start() == 9 && past.candidates().items().isEmpty() && past.candidates().nextCursor() == null, "v1 past the end echoes the offset");
        library.failEncode = true;
        must(GalleryContract.Code.RESULT_TOO_LARGE, () -> harness.open(false));
        expect(summary.snapshot().equals(harness.session.snapshot()), "encode failure keeps the published generation");
        expect(ids(harness.page(summary.snapshot(), null)).equals(List.of(1L)), "the published generation still reads");
        Library candidate = new Library(List.of(photo(1, 5, "DCIM", "a.jpg")));
        Harness unpublished = new Harness(candidate);
        candidate.failEncode = true;
        must(GalleryContract.Code.RESULT_TOO_LARGE, () -> unpublished.open(false));
        must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> unpublished.page(candidate.candidate, null));
        expect(!unpublished.session.published() && candidate.scans == 1, "a failed candidate is not published");
        expect(unpublished.open(false).albums().get(0).count() == 1, "the next summary recovers after encode failure");
        java.util.HashSet<String> random = new java.util.HashSet<>();
        Supplier<String> secure = GallerySession.secureSnapshots();
        for (int count = 0; count < 4; count++) {
            String snapshot = secure.get();
            expect(snapshot.length() == 32 && snapshot.matches("^[0-9a-f]{32}$"), "secure snapshot");
            random.add(snapshot);
        }
        expect(random.size() == 4, "secure snapshots differ");
    }

    private static void samples() {
        Budget ready = new Budget();
        ready.cancel();
        Library library = new Library(List.of(photo(1, 5, "DCIM", "a.jpg")));
        Harness harness = new Harness(library);
        harness.budget = ready;
        must(GalleryContract.Code.CANCELLED, () -> harness.open(false));
        expect(library.scans == 0, "a cancelled budget does not scan");
    }

    private static List<GalleryContract.Raw> f01Rows() {
        List<GalleryContract.Raw> rows = new ArrayList<>();
        for (int number = 74; number >= 1; number--) {
            String relative = number == 38 ? "Android/data/hidden" : "DCIM/Camera";
            rows.add(photo(number, 1_700_000_000L, relative, number + ".jpg"));
        }
        return rows;
    }

    private static GalleryContract.Raw photo(long id, long seconds, String relative, String display) {
        return new GalleryContract.Raw(id, seconds, 1L, null, relative, display, null, 1, "image/jpeg", null, false, false);
    }

    private static List<Long> ids(GalleryContract.Batch batch) {
        List<Long> values = new ArrayList<>();
        for (GalleryContract.Entry entry : batch.candidates().items()) {
            values.add(entry.id());
        }
        return values;
    }

    private static Integer cursorNext(GalleryContract.Batch batch) {
        String cursor = batch.candidates().nextCursor();
        return Integer.valueOf(cursor.substring(cursor.lastIndexOf('.') + 1));
    }

    private static List<Long> range(int high, int low) {
        List<Long> values = new ArrayList<>();
        for (int number = high; number >= low; number--) {
            values.add((long) number);
        }
        return values;
    }

    private static Thread worker(Runnable body) {
        Thread thread = new Thread(body, "gallery-session-test");
        thread.setDaemon(true);
        thread.start();
        return thread;
    }

    private static void join(Thread thread) {
        try {
            thread.join(5_000);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new AssertionError(interrupted);
        }
        if (thread.isAlive()) {
            throw new AssertionError("worker still running");
        }
    }

    private static void must(GalleryContract.Code code, Thunk thunk) {
        try {
            thunk.run();
        } catch (GalleryContract.Fault error) {
            if (error.code == code) {
                return;
            }
            throw new AssertionError(error.code + " expected " + code);
        } catch (RuntimeException error) {
            throw new AssertionError(error);
        }
        throw new AssertionError("expected " + code);
    }

    private static void storeEdges() {
        Library library = new Library(List.of(photo(1, 5, "DCIM", "a.jpg")));
        Harness harness = new Harness(library);
        GalleryContract.Summary summary = harness.open(false);
        String old = summary.snapshot();
        int scans = library.scans;
        GalleryContract.Reader previous = MediaLibrary.session;
        try {
            MediaLibrary.session = harness.session;
            MediaLibrary.dropSnapshot();
            expect(library.scans == scans, "a file change does not build a generation");
            expect(!harness.session.published(), "a file change drops the old generation");
            must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> harness.page(old, null));
            GalleryContract.Summary renewed = harness.open(false);
            expect(library.scans == scans + 1 && !old.equals(renewed.snapshot()), "the next summary is a new generation");
            must(GalleryContract.Code.SNAPSHOT_EXPIRED, () -> harness.page(old, null));
        } finally {
            MediaLibrary.session = previous;
        }

        Library denied = new Library(List.of(photo(2, 5, "DCIM", "b.jpg")));
        Harness held = new Harness(denied);
        held.open(false);
        denied.scopeFault = new GalleryContract.Fault(GalleryContract.Code.PERMISSION_DENIED);
        must(GalleryContract.Code.PERMISSION_DENIED, () -> held.open(false));
        expect(!held.session.published(), "lost permission is not an empty library");

        Library missing = new Library(List.of(photo(3, 5, "DCIM", "c.jpg")));
        missing.scanFault = new GalleryContract.Fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
        Harness absent = new Harness(missing);
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> absent.open(false));
        expect(!absent.session.published(), "a missing source is not an empty library");
    }

    private static void dropSnapshotClearsSession() {
        Library library = new Library(List.of(photo(1, 5, "DCIM", "a.jpg")));
        Harness harness = new Harness(library);
        harness.open(false);
        expect(harness.budget.claims == 1, "publish claims success once");
        expect(harness.session.published(), "session is published");
        GalleryContract.Reader previous = MediaLibrary.session;
        try {
            MediaLibrary.session = harness.session;
            MediaLibrary.dropSnapshot();
            expect(!harness.session.published(), "dropSnapshot clears the new session");
        } finally {
            MediaLibrary.session = previous;
        }
    }

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private interface Thunk { void run(); }

    private static final class Clock implements LongSupplier {
        long nanos;

        public long getAsLong() {
            return nanos;
        }
    }

    private static final class Budget implements GalleryContract.Budget {
        boolean cancelled;
        boolean expired;
        int claims;
        final List<Runnable> hooks = new ArrayList<>();

        public long deadlineNanos() {
            return 0L;
        }

        public void check() {
            if (expired) {
                throw new GalleryContract.Fault(GalleryContract.Code.TIMEOUT);
            }
            if (cancelled) {
                throw new GalleryContract.Fault(GalleryContract.Code.CANCELLED);
            }
        }

        public void claimSuccess() {
            check();
            claims++;
        }

        public GalleryContract.Registration onCancel(Runnable action) {
            if (cancelled) {
                action.run();
                return () -> { };
            }
            hooks.add(action);
            return () -> hooks.remove(action);
        }

        void expire() {
            expired = true;
        }

        void cancel() {
            cancelled = true;
        }
    }

    private static final class Harness {
        final Library library;
        final Clock clock;
        final Supplier<String> snapshots;
        final GallerySession session;
        Budget budget = new Budget();
        private final AtomicInteger issued = new AtomicInteger();

        Harness(Library library) {
            this(library, null, new Clock());
        }

        Harness(Library library, Supplier<String> snapshots, Clock clock) {
            this.library = library;
            this.clock = clock;
            this.snapshots = snapshots == null ? () -> String.format("%032x", issued.incrementAndGet()) : snapshots;
            this.session = new GallerySession(library, clock, this.snapshots);
        }

        GalleryContract.Summary open(boolean fresh) {
            return session.open(HOME, new GalleryContract.Open(GalleryContract.Version.V2, fresh), budget, value -> {
                if (library.failEncode) {
                    library.candidate = value.snapshot();
                    library.failEncode = false;
                    throw new GalleryContract.Fault(GalleryContract.Code.RESULT_TOO_LARGE);
                }
                if (library.blockEncode) {
                    library.encodeGate.await();
                }
                return value;
            });
        }

        GalleryContract.Batch page(String snapshot, String cursor) {
            return page(snapshot, cursor, "all");
        }

        GalleryContract.Batch page(String snapshot, String cursor, String album) {
            return read(new GalleryContract.Read(album, 36, new GalleryContract.Cursor(snapshot, cursor)));
        }

        GalleryContract.Batch read(GalleryContract.Read request) {
            return session.read(HOME, request, budget, value -> value);
        }
    }

    private static final class Library implements GalleryContract.Source {
        enum Mode { NORMAL, REVERSE, DROP, ADD, DUP, MOVE, RESIZE, RETIME }

        final List<GalleryContract.Raw> rows;
        final Map<Long, GalleryContract.Raw> byId = new HashMap<>();
        final Gate scanGate = new Gate();
        final Gate encodeGate = new Gate();
        int scans;
        int reads;
        String visibility = "readable";
        GalleryContract.Fault scopeFault;
        GalleryContract.Fault scanFault;
        boolean blockScan;
        boolean blockEncode;
        boolean failEncode;
        String candidate;
        Mode mode = Mode.NORMAL;

        Library(List<GalleryContract.Raw> rows) {
            this.rows = rows;
            for (GalleryContract.Raw row : rows) {
                byId.put(row.id(), row);
            }
        }

        public GalleryContract.Scope scope(Path home) {
            if (scopeFault != null) {
                GalleryContract.Fault fault = scopeFault;
                throw fault;
            }
            return new GalleryContract.Scope(home, "external_primary", visibility);
        }

        public void scan(GalleryContract.Scope scope, GalleryContract.Budget budget, GalleryContract.Sink sink) {
            scans++;
            if (blockScan) {
                scanGate.await();
            }
            if (scanFault != null) {
                throw scanFault;
            }
            for (GalleryContract.Raw row : rows) {
                sink.accept(row);
            }
        }

        public void read(GalleryContract.Scope scope, List<Long> ids, GalleryContract.Budget budget, GalleryContract.Sink sink) {
            reads++;
            List<GalleryContract.Raw> found = new ArrayList<>();
            for (Long id : ids) {
                GalleryContract.Raw raw = byId.get(id);
                if (raw != null) {
                    found.add(mutate(raw));
                }
            }
            if (mode == Mode.DROP && !found.isEmpty()) {
                found.remove(found.size() - 1);
            } else if (mode == Mode.ADD) {
                found.add(photo(99, 1, "DCIM", "extra.jpg"));
            } else if (mode == Mode.DUP && !found.isEmpty()) {
                found.add(found.get(0));
            } else if (mode == Mode.REVERSE) {
                java.util.Collections.reverse(found);
            }
            mode = Mode.NORMAL;
            for (GalleryContract.Raw raw : found) {
                sink.accept(raw);
            }
        }

        private GalleryContract.Raw mutate(GalleryContract.Raw raw) {
            if (mode == Mode.MOVE) {
                return new GalleryContract.Raw(raw.id(), raw.modifiedSeconds(), raw.bytes(), null, "Pictures", raw.display(), null, raw.mediaType(), raw.mime(), raw.durationMs(), false, false);
            }
            if (mode == Mode.RESIZE) {
                return new GalleryContract.Raw(raw.id(), raw.modifiedSeconds(), raw.bytes() + 1, null, raw.relative(), raw.display(), null, raw.mediaType(), raw.mime(), raw.durationMs(), false, false);
            }
            if (mode == Mode.RETIME) {
                return new GalleryContract.Raw(raw.id(), raw.modifiedSeconds() + 1, raw.bytes(), null, raw.relative(), raw.display(), null, raw.mediaType(), raw.mime(), raw.durationMs(), false, false);
            }
            return raw;
        }
    }

    private static final class Gate {
        private boolean paused;
        private int entered;

        synchronized void pause() {
            paused = true;
            entered = 0;
        }

        synchronized void resume() {
            paused = false;
            notifyAll();
        }

        synchronized void await() {
            entered++;
            notifyAll();
            while (paused) {
                try {
                    wait();
                } catch (InterruptedException interrupted) {
                    Thread.currentThread().interrupt();
                    throw new GalleryContract.Fault(GalleryContract.Code.CANCELLED);
                }
            }
        }

        synchronized void waitEntered() {
            long deadline = System.currentTimeMillis() + 5_000;
            while (entered == 0) {
                long remaining = deadline - System.currentTimeMillis();
                if (remaining <= 0) {
                    throw new AssertionError("worker did not reach the gate");
                }
                try {
                    wait(remaining);
                } catch (InterruptedException interrupted) {
                    Thread.currentThread().interrupt();
                    throw new AssertionError(interrupted);
                }
            }
        }
    }
}
