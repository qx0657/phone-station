package dev.phonestation;

import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/** One generation of valid photo and video rows. File paths are not retained. */
final class GalleryIndex implements GalleryContract.Index {
    static final int CHUNK = 4096;
    static final int ARRAY_HEADER = 16;
    static final int ROW_BYTES = 32;

    static final class Limits {
        static final int MAX_ROWS = 250_000;
        static final int MAX_ALBUMS = 4_096;
        static final int MAX_KEY_BYTES = 1_024;
        static final long MAX_MEMORY = 16L * 1024 * 1024;
        static final Limits PUBLISHED = new Limits(MAX_ROWS, MAX_ALBUMS, MAX_KEY_BYTES, MAX_MEMORY);

        final int maxRows;
        final int maxAlbums;
        final int maxKeyBytes;
        final long maxMemory;

        Limits(int maxRows, int maxAlbums, int maxKeyBytes, long maxMemory) {
            this.maxRows = maxRows;
            this.maxAlbums = maxAlbums;
            this.maxKeyBytes = maxKeyBytes;
            this.maxMemory = maxMemory;
        }
    }

    static long chunkBytes() {
        return 3L * (ARRAY_HEADER + CHUNK * 8L) + (ARRAY_HEADER + CHUNK * 4L);
    }

    static long sortBytes(int rows) {
        return rows == 0 ? 0L : ARRAY_HEADER + rows * 8L;
    }

    static long mapBytes(int rows, int realAlbums) {
        if (rows == 0) {
            return 0L;
        }
        long prefix = ARRAY_HEADER + (realAlbums + 1L) * 4L;
        long packed = ARRAY_HEADER + rows * 4L;
        // counts, starts, and the temporary fill cursor.
        return packed + prefix * 3L;
    }

    /**
     * Highest charged total. The id copy and the slot map are not held together:
     * the copy is released before the map is allocated.
     */
    static long peak(int rows, int realAlbums, int directoryBytes) {
        long chunks = rows == 0 ? 0L : (rows + CHUNK - 1L) / CHUNK;
        long resident = chunks * chunkBytes() + directoryBytes;
        return resident + Math.max(sortBytes(rows), mapBytes(rows, realAlbums));
    }

    private final List<GalleryContract.Album> albums;
    private final Map<String, Integer> slots;
    private final long[][] ids;
    private final long[][] seconds;
    private final long[][] sizes;
    private final int[][] slotOf;
    private final int rows;
    private final int[] counts;
    private final int[] starts;
    private final int[] packed;

    private GalleryIndex(List<GalleryContract.Album> albums, Map<String, Integer> slots, long[][] ids, long[][] seconds,
                         long[][] sizes, int[][] slotOf, int rows, int[] counts, int[] starts, int[] packed) {
        this.albums = albums;
        this.slots = slots;
        this.ids = ids;
        this.seconds = seconds;
        this.sizes = sizes;
        this.slotOf = slotOf;
        this.rows = rows;
        this.counts = counts;
        this.starts = starts;
        this.packed = packed;
    }

    static final class Builder implements GalleryContract.Sink {
        private final GalleryContract.Scope scope;
        private final Limits limits;
        private final List<MutableAlbum> created = new ArrayList<>();
        private final Map<String, MutableAlbum> byId = new LinkedHashMap<>();
        private long[][] ids = new long[0][];
        private long[][] seconds = new long[0][];
        private long[][] sizes = new long[0][];
        private int[][] slotOf = new int[0][];
        private int chunks;
        private int rows;
        private int directoryBytes;
        private long totalBytes;
        private long used;
        private boolean sawRow;
        private long previousSeconds;
        private long previousId;
        private GalleryContract.Fault fault;
        private boolean finished;

        Builder(GalleryContract.Scope scope) {
            this(scope, Limits.PUBLISHED);
        }

        Builder(GalleryContract.Scope scope, Limits limits) {
            if (scope == null || scope.home() == null || !"external_primary".equals(scope.volume())
                    || scope.visibility() == null || scope.visibility().isBlank()) {
                throw new GalleryContract.Fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
            }
            this.scope = scope;
            this.limits = limits == null ? Limits.PUBLISHED : limits;
        }

        @Override
        public void accept(GalleryContract.Raw row) {
            if (finished) {
                throw new IllegalStateException("finish");
            }
            if (fault != null) {
                throw fault;
            }
            GalleryContract.Entry entry;
            try {
                entry = normalize(scope, row);
            } catch (GalleryContract.Fault error) {
                fault = error;
                throw error;
            }
            if (entry == null) {
                return;
            }
            long internalSeconds = row.modifiedSeconds() == null ? -1L : row.modifiedSeconds();
            if (sawRow && !before(internalSeconds, row.id(), previousSeconds, previousId)) {
                fail(GalleryContract.Code.SOURCE_UNAVAILABLE);
            }
            sawRow = true;
            previousSeconds = internalSeconds;
            previousId = row.id();
            if (rows >= limits.maxRows) {
                fail(GalleryContract.Code.INDEX_LIMIT);
            }
            String directory = directoryOf(entry.album());
            MutableAlbum album = byId.get(entry.album());
            if (album == null) {
                if (created.size() >= limits.maxAlbums) {
                    fail(GalleryContract.Code.INDEX_LIMIT);
                }
                int idBytes = entry.album().getBytes(StandardCharsets.UTF_8).length;
                if (idBytes > limits.maxKeyBytes) {
                    fail(GalleryContract.Code.INDEX_LIMIT);
                }
                int extra = directory.getBytes(StandardCharsets.UTF_8).length;
                charge(extra);
                directoryBytes += extra;
                String path = directory.isEmpty() ? null : scope.home().resolve(directory).normalize().toString();
                album = new MutableAlbum(created.size() + 1, entry.album(), directory, albumTitle(directory, row.bucketName()), path, namedBucket(row.bucketName()));
                created.add(album);
                byId.put(entry.album(), album);
            } else if (!album.namedFromBucket && namedBucket(row.bucketName())) {
                album.name = row.bucketName().trim();
                album.namedFromBucket = true;
            }
            try {
                album.bytes = Math.addExact(album.bytes, entry.bytes());
                totalBytes = Math.addExact(totalBytes, entry.bytes());
            } catch (ArithmeticException overflow) {
                fail(GalleryContract.Code.INDEX_LIMIT);
            }
            append(row.id(), internalSeconds, entry.bytes(), album.slot);
            album.count++;
        }

        GalleryIndex finish() {
            if (fault != null) {
                throw fault;
            }
            if (finished) {
                throw new IllegalStateException("finish");
            }
            long sort = sortBytes(rows);
            charge(sort);
            try {
                if (rows > 0) {
                    long[] copy = new long[rows];
                    for (int index = 0; index < rows; index++) {
                        copy[index] = idAt(index);
                    }
                    Arrays.sort(copy);
                    for (int index = 1; index < copy.length; index++) {
                        if (copy[index] == copy[index - 1]) {
                            fail(GalleryContract.Code.SOURCE_UNAVAILABLE);
                        }
                    }
                }
            } finally {
                release(sort);
            }
            if (fault != null) {
                throw fault;
            }
            int real = created.size();
            int[] counts;
            int[] starts;
            int[] packed;
            if (rows > 0) {
                charge(mapBytes(rows, real));
                counts = new int[real + 1];
                starts = new int[real + 1];
                packed = new int[rows];
                for (int index = 0; index < rows; index++) {
                    counts[slotAt(index)]++;
                }
                int cursor = 0;
                for (int slot = 1; slot <= real; slot++) {
                    starts[slot] = cursor;
                    cursor += counts[slot];
                }
                int[] fill = Arrays.copyOf(starts, starts.length);
                for (int index = 0; index < rows; index++) {
                    int slot = slotAt(index);
                    packed[fill[slot]++] = index;
                }
            } else {
                counts = new int[1];
                starts = new int[1];
                packed = new int[0];
            }
            List<GalleryContract.Album> listed = new ArrayList<>();
            listed.add(new GalleryContract.Album("all", "全部", rows, totalBytes, null));
            Map<String, Integer> slots = new LinkedHashMap<>();
            for (MutableAlbum album : created) {
                listed.add(new GalleryContract.Album(album.id, album.name, album.count, album.bytes, album.path));
                slots.put(album.id, album.slot);
            }
            finished = true;
            return new GalleryIndex(Collections.unmodifiableList(listed), slots, ids, seconds, sizes, slotOf, rows, counts, starts, packed);
        }

        private void append(long id, long second, long size, int slot) {
            if (rows == chunks * CHUNK) {
                charge(chunkBytes());
                ids = grow(ids, chunks + 1);
                seconds = grow(seconds, chunks + 1);
                sizes = grow(sizes, chunks + 1);
                slotOf = grow(slotOf, chunks + 1);
                ids[chunks] = new long[CHUNK];
                seconds[chunks] = new long[CHUNK];
                sizes[chunks] = new long[CHUNK];
                slotOf[chunks] = new int[CHUNK];
                chunks++;
            }
            int chunk = rows / CHUNK;
            int offset = rows % CHUNK;
            ids[chunk][offset] = id;
            seconds[chunk][offset] = second;
            sizes[chunk][offset] = size;
            slotOf[chunk][offset] = slot;
            rows++;
        }

        private long idAt(int index) {
            return ids[index / CHUNK][index % CHUNK];
        }

        private int slotAt(int index) {
            return slotOf[index / CHUNK][index % CHUNK];
        }

        private void charge(long delta) {
            if (delta < 0 || delta > limits.maxMemory || used > limits.maxMemory - delta) {
                fail(GalleryContract.Code.INDEX_LIMIT);
            }
            used += delta;
        }

        private void release(long delta) {
            used -= delta;
        }

        private void fail(GalleryContract.Code code) {
            fault = new GalleryContract.Fault(code);
            throw fault;
        }
    }

    /** Shared by the scan and the later id read. A null result is one skipped row. */
    static GalleryContract.Entry normalize(GalleryContract.Scope scope, GalleryContract.Raw raw) {
        if (scope == null || scope.home() == null || raw == null || raw.pending() || raw.trashed()) {
            return null;
        }
        if (raw.id() == null || raw.mediaType() == null) {
            throw new GalleryContract.Fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
        }
        if (raw.id() <= 0 || (raw.mediaType() != 1 && raw.mediaType() != 3)) {
            return null;
        }
        boolean video = raw.mediaType() == 3 || (raw.mime() != null && raw.mime().toLowerCase(Locale.ROOT).startsWith("video/"));
        long internalSeconds;
        long modifiedMs;
        if (raw.modifiedSeconds() == null) {
            internalSeconds = -1L;
            modifiedMs = 0L;
        } else if (raw.modifiedSeconds() < 0 || raw.modifiedSeconds() > Long.MAX_VALUE / 1000L) {
            return null;
        } else {
            internalSeconds = raw.modifiedSeconds();
            modifiedMs = internalSeconds * 1000L;
        }
        long size = raw.bytes() == null || raw.bytes() < 0 ? 0L : raw.bytes();
        long duration = video && raw.durationMs() != null && raw.durationMs() > 0 ? raw.durationMs() : 0L;
        Path path = resolve(scope.home(), raw.data(), raw.relative(), raw.display());
        if (path == null) {
            return null;
        }
        String relative = child(scope.home(), path);
        if (relative == null) {
            return null;
        }
        int slash = relative.lastIndexOf('/');
        String directory = slash < 0 ? "" : relative.substring(0, slash);
        String name = slash < 0 ? relative : relative.substring(slash + 1);
        String album = directory.isEmpty() ? "dir/" : "dir/" + directory;
        return new GalleryContract.Entry(raw.id(), path.toString(), name, video ? GalleryContract.Kind.VIDEO : GalleryContract.Kind.PHOTO,
                size, modifiedMs, album, duration);
    }

    /** V1 names for the shared core. These aliases never enter path checks. */
    static String v1Alias(String directoryKey) {
        if (directoryKey == null) {
            throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
        }
        if (directoryKey.isEmpty()) {
            return ".";
        }
        if ("all".equals(directoryKey)) {
            return "./all";
        }
        return directoryKey;
    }

    static String albumTitle(String directoryKey, String bucket) {
        if (bucket != null && !bucket.isBlank()) {
            return bucket.trim();
        }
        if (directoryKey == null || directoryKey.isEmpty()) {
            return "手机存储";
        }
        int slash = directoryKey.lastIndexOf('/');
        String leaf = slash < 0 ? directoryKey : directoryKey.substring(slash + 1);
        if (leaf.isEmpty()) {
            return "手机存储";
        }
        if ("Camera".equals(leaf)) {
            return "相机";
        }
        if ("Screenshots".equals(leaf)) {
            return "截图";
        }
        return leaf;
    }

    @Override
    public List<GalleryContract.Album> albums() {
        return albums;
    }

    @Override
    public int slot(String album) {
        if ("all".equals(album)) {
            return 0;
        }
        Integer slot = slots.get(album);
        if (slot == null) {
            throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
        }
        return slot;
    }

    @Override
    public int count(int slot) {
        if (slot == 0) {
            return rows;
        }
        if (slot < 1 || slot >= counts.length) {
            throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
        }
        return counts[slot];
    }

    @Override
    public GalleryContract.Key key(int slot, int position) {
        int total = count(slot);
        if (position < 0 || position >= total) {
            throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
        }
        int global = slot == 0 ? position : packed[starts[slot] + position];
        int rowSlot = slotOf[global / CHUNK][global % CHUNK];
        return new GalleryContract.Key(ids[global / CHUNK][global % CHUNK], seconds[global / CHUNK][global % CHUNK],
                sizes[global / CHUNK][global % CHUNK], rowSlot);
    }

    private static boolean namedBucket(String bucket) {
        return bucket != null && !bucket.isBlank();
    }

    private static boolean before(long nextSeconds, long nextId, long previousSeconds, long previousId) {
        if (nextSeconds != previousSeconds) {
            return nextSeconds < previousSeconds;
        }
        return nextId < previousId;
    }

    private static String directoryOf(String albumId) {
        if ("dir/".equals(albumId)) {
            return "";
        }
        return albumId.startsWith("dir/") ? albumId.substring(4) : albumId;
    }

    private static Path resolve(Path home, String data, String relative, String display) {
        boolean dataPresent = data != null && !data.isEmpty();
        boolean composedPresent = display != null || (relative != null && !relative.isEmpty());
        Path fromData = null;
        if (dataPresent) {
            if (!absoluteDataOk(data)) {
                return null;
            }
            fromData = Path.of(data).normalize();
        }
        Path fromParts = null;
        if (composedPresent) {
            if (!fileSegment(display)) {
                return null;
            }
            String[] directories = directorySegments(relative);
            if (directories == null) {
                return null;
            }
            Path built = home.normalize();
            for (String segment : directories) {
                built = built.resolve(segment);
            }
            fromParts = built.resolve(display).normalize();
        }
        if (fromData != null && fromParts != null && !fromData.equals(fromParts)) {
            return null;
        }
        return fromData != null ? fromData : fromParts;
    }

    private static boolean absoluteDataOk(String data) {
        if (data.indexOf('\0') >= 0 || data.indexOf('\\') >= 0 || !data.startsWith("/")) {
            return false;
        }
        String body = data;
        while (body.startsWith("/")) {
            body = body.substring(1);
        }
        if (body.isEmpty()) {
            return false;
        }
        for (String part : body.split("/", -1)) {
            if (part.isEmpty() || ".".equals(part) || "..".equals(part)) {
                return false;
            }
        }
        return true;
    }

    private static boolean fileSegment(String name) {
        return name != null && !name.isEmpty() && name.indexOf('\0') < 0 && name.indexOf('/') < 0 && name.indexOf('\\') < 0
                && !".".equals(name) && !"..".equals(name);
    }

    private static String[] directorySegments(String relative) {
        if (relative == null || relative.isEmpty()) {
            return new String[0];
        }
        if (relative.indexOf('\0') >= 0 || relative.indexOf('\\') >= 0 || relative.startsWith("/")) {
            return null;
        }
        String body = relative;
        if (body.endsWith("/")) {
            body = body.substring(0, body.length() - 1);
            if (body.isEmpty() || body.endsWith("/")) {
                return null;
            }
        }
        String[] parts = body.split("/", -1);
        for (String part : parts) {
            if (part.isEmpty() || ".".equals(part) || "..".equals(part)) {
                return null;
            }
        }
        return parts;
    }

    private static String child(Path home, Path path) {
        Path root = home.normalize();
        Path file = path.normalize();
        if (!file.startsWith(root) || file.equals(root)) {
            return null;
        }
        Path relative = root.relativize(file);
        if (relative.getNameCount() == 0) {
            return null;
        }
        String first = relative.getName(0).toString();
        if ("Android".equals(first) || ".phonestation-trash".equals(first)) {
            return null;
        }
        StringBuilder built = new StringBuilder();
        for (int index = 0; index < relative.getNameCount(); index++) {
            if (index > 0) {
                built.append('/');
            }
            built.append(relative.getName(index));
        }
        return built.toString();
    }

    private static long[][] grow(long[][] current, int size) {
        return Arrays.copyOf(current, size);
    }

    private static int[][] grow(int[][] current, int size) {
        return Arrays.copyOf(current, size);
    }

    private static final class MutableAlbum {
        final int slot;
        final String id;
        final String directory;
        String name;
        final String path;
        boolean namedFromBucket;
        int count;
        long bytes;

        MutableAlbum(int slot, String id, String directory, String name, String path, boolean namedFromBucket) {
            this.slot = slot;
            this.id = id;
            this.directory = directory;
            this.name = name;
            this.path = path;
            this.namedFromBucket = namedFromBucket;
        }
    }
}
