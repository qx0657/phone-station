package dev.phonestation;

import java.nio.file.Path;
import java.util.List;

interface GalleryContract {
    enum Version { V1, V2 }
    enum Mode { LEGACY_ONLY, OPT_IN, SHARED }
    enum Kind { PHOTO, VIDEO }
    enum Reason { FRESH, FILE_CHANGE, PERMISSION, HOME_CHANGE, EXPIRED, SOURCE_CHANGE, MODE_CHANGE }
    enum Code {
        UNSUPPORTED_GALLERY_VERSION, INVALID_REQUEST, INVALID_CURSOR, SNAPSHOT_EXPIRED,
        PERMISSION_DENIED, SOURCE_UNAVAILABLE, INDEX_LIMIT, RESULT_TOO_LARGE,
        BUSY, TIMEOUT, CANCELLED
    }
    final class Fault extends RuntimeException {
        final Code code;
        Fault(Code code) { super(code.name()); this.code = code; }
    }
    record Scope(Path home, String volume, String visibility) {}
    record Raw(Long id, Long modifiedSeconds, Long bytes, String data, String relative,
               String display, String bucketName, Integer mediaType, String mime,
               Long durationMs, boolean pending, boolean trashed) {}
    record Album(String id, String name, int count, long bytes, String path) {}
    record Entry(long id, String path, String name, Kind kind, long bytes,
                 long modifiedMs, String album, long durationMs) {}
    record Summary(String snapshot, List<Album> albums) {}
    record Items(String snapshot, String album, int start, int count,
                 List<Entry> items, String nextCursor) {}
    record Open(Version version, boolean fresh) {}
    sealed interface Position permits Offset, Cursor {}
    record Offset(int value, boolean fresh, boolean includeAlbums) implements Position {}
    record Cursor(String snapshot, String value) implements Position {}
    record Read(String album, int limit, Position position) {}
    record Key(long id, long modifiedSeconds, long bytes, int slot) {}
    interface Registration extends AutoCloseable {
        @Override void close();
    }
    interface Budget {
        long deadlineNanos();
        void check() throws Fault;
        void claimSuccess() throws Fault;
        Registration onCancel(Runnable action);
    }
    record Batch(Summary summary, Items candidates, int slot) {}
    interface Encoder<T, R> { R encode(T value) throws Fault; }
    interface Sink { void accept(Raw row) throws Fault; }
    interface Source {
        Scope scope(Path home) throws Fault;
        void scan(Scope scope, Budget budget, Sink sink) throws Fault;
        void read(Scope scope, List<Long> ids, Budget budget, Sink sink) throws Fault;
    }
    interface Index {
        List<Album> albums();
        int slot(String album) throws Fault;
        int count(int slot);
        Key key(int slot, int position);
    }
    interface Reader {
        <R> R open(Path home, Open request, Budget budget,
                   Encoder<Summary, R> encoder) throws Fault;
        <R> R read(Path home, Read request, Budget budget,
                   Encoder<Batch, R> encoder) throws Fault;
        void invalidate(Reason reason);
    }
}
