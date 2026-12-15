package dev.phonestation;

import java.nio.file.Path;
import java.util.function.IntPredicate;
import java.util.function.ToLongFunction;
import java.util.regex.Pattern;

/** Parses gallery tool arguments and encodes one versioned payload that fits a link frame. */
final class GalleryWire {
    static final GalleryContract.Mode PRODUCTION_MODE = GalleryContract.Mode.SHARED;
    private static final Pattern SNAPSHOT = Pattern.compile("^[0-9a-f]{32}$");
    private static final int MAX_ENVELOPE = 786_366;

    private final GallerySession session;
    private final ToLongFunction<Json> envelopeBytes;
    private final GalleryContract.Mode mode;

    GalleryWire(GallerySession session, ToLongFunction<Json> envelopeBytes, GalleryContract.Mode mode) {
        if (session == null || envelopeBytes == null || mode == null) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        this.session = session;
        this.envelopeBytes = envelopeBytes;
        this.mode = mode;
    }

    static long framed(long envelope) {
        if (envelope < 0) {
            return Long.MAX_VALUE;
        }
        return 88L + 4L * ((envelope + 2L) / 3L);
    }

    static int largestFit(int count, IntPredicate prefixFits) {
        if (count < 0 || prefixFits == null) {
            throw new IllegalArgumentException("count");
        }
        if (prefixFits.test(count)) {
            return count;
        }
        int best = -1;
        int low = 1;
        int high = count - 1;
        while (low <= high) {
            int mid = (low + high) >>> 1;
            if (prefixFits.test(mid)) {
                best = mid;
                low = mid + 1;
            } else {
                high = mid - 1;
            }
        }
        return best;
    }

    static String message(GalleryContract.Code code) {
        if (code == null) {
            return "读取照片和视频没有完成。";
        }
        return switch (code) {
            case UNSUPPORTED_GALLERY_VERSION -> "当前手机暂不支持这个图库版本。";
            case INVALID_REQUEST -> "图库请求无效，请刷新后再试。";
            case INVALID_CURSOR -> "读取位置无效，请重新读取。";
            case SNAPSHOT_EXPIRED -> "图库已变化，请重新读取。";
            case PERMISSION_DENIED -> "没有读取照片和视频的权限。";
            case SOURCE_UNAVAILABLE -> "系统图库暂时读不出来。";
            case INDEX_LIMIT -> "图库超过当前读取容量。";
            case RESULT_TOO_LARGE -> "这一页太大，读不出来。";
            case BUSY -> "图库正在忙，请稍后再试。";
            case TIMEOUT -> "读取超时，可以再试。";
            case CANCELLED -> "这次已经取消。";
        };
    }

    static Json failure(GalleryContract.Code code) {
        String text = Json.obj().put("error", message(code)).put("code", code == null ? "SOURCE_UNAVAILABLE" : code.name()).emit();
        return Json.obj()
                .put("content", Json.arr().add(Json.obj().put("type", "text").put("text", text)))
                .put("isError", true);
    }

    Json albums(Path home, Json arguments, GalleryContract.Budget budget) {
        Request request = parseAlbums(arguments);
        refuse(request.version);
        return session.open(home, new GalleryContract.Open(request.version, request.fresh), budget, summary -> {
            Json payload = summaryJson(request.version, summary);
            if (!room(payload)) {
                throw fault(GalleryContract.Code.RESULT_TOO_LARGE);
            }
            return payload;
        });
    }

    Json items(Path home, Json arguments, GalleryContract.Budget budget) {
        PageRequest request = parseItems(arguments);
        refuse(request.version);
        return session.read(home, request.read, budget, batch -> fitPage(request, batch));
    }

    /** An old page cannot be split. Measure the whole payload and reject it when the frame does not fit. */
    Json boundLegacy(Json payload) {
        if (payload == null || !payload.isObject()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        if (!room(payload)) {
            throw fault(GalleryContract.Code.RESULT_TOO_LARGE);
        }
        return payload;
    }

    private void refuse(GalleryContract.Version version) {
        if (serves(version)) {
            return;
        }
        if (version == GalleryContract.Version.V2) {
            throw fault(GalleryContract.Code.UNSUPPORTED_GALLERY_VERSION);
        }
        throw fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
    }

    private boolean serves(GalleryContract.Version version) {
        if (mode == GalleryContract.Mode.SHARED) {
            return true;
        }
        return mode == GalleryContract.Mode.OPT_IN && version == GalleryContract.Version.V2;
    }

    private Json fitPage(PageRequest request, GalleryContract.Batch batch) {
        int count = batch.candidates().items().size();
        IntPredicate prefix = size -> room(pageJson(request, batch, size));
        int kept = largestFit(count, prefix);
        if (kept < 0) {
            throw fault(GalleryContract.Code.RESULT_TOO_LARGE);
        }
        Json payload = pageJson(request, batch, kept);
        if (!room(payload)) {
            throw fault(GalleryContract.Code.RESULT_TOO_LARGE);
        }
        return payload;
    }

    private boolean room(Json payload) {
        long envelope = envelopeBytes.applyAsLong(payload);
        return envelope >= 0 && envelope <= MAX_ENVELOPE && framed(envelope) <= dev.phonestation.link.LinkFlow.MAX_MESSAGE;
    }

    private static Json summaryJson(GalleryContract.Version version, GalleryContract.Summary summary) {
        Json albums = Json.arr();
        for (GalleryContract.Album album : summary.albums()) {
            albums.add(albumJson(version, album));
        }
        Json payload = Json.obj();
        if (version == GalleryContract.Version.V2) {
            payload.put("galleryVersion", 2).put("snapshot", summary.snapshot());
        }
        payload.put("truncated", false).put("albums", albums);
        return payload;
    }

    private static Json pageJson(PageRequest request, GalleryContract.Batch batch, int kept) {
        GalleryContract.Items items = batch.candidates();
        Json rows = Json.arr();
        for (int index = 0; index < kept; index++) {
            rows.add(entryJson(request.version, items.items().get(index)));
        }
        boolean more = (long) items.start() + kept < items.count();
        Json payload = Json.obj();
        if (request.version == GalleryContract.Version.V2) {
            String next = more ? items.snapshot() + "." + batch.slot() + "." + (items.start() + kept) : null;
            payload.put("galleryVersion", 2)
                    .put("snapshot", items.snapshot())
                    .put("album", items.album())
                    .put("start", items.start())
                    .put("count", items.count())
                    .put("hasMore", more)
                    .put("truncated", false)
                    .put("items", rows)
                    .put("nextCursor", next == null ? Json.nul() : Json.str(next));
            return payload;
        }
        payload.put("album", v1Name(items.album()))
                .put("offset", items.start())
                .put("count", items.count())
                .put("hasMore", more)
                .put("truncated", false)
                .put("items", rows);
        if (request.includeAlbums) {
            Json albums = Json.arr();
            for (GalleryContract.Album album : batch.summary().albums()) {
                albums.add(albumJson(GalleryContract.Version.V1, album));
            }
            payload.put("albums", albums);
        }
        return payload;
    }

    private static Json albumJson(GalleryContract.Version version, GalleryContract.Album album) {
        String id = version == GalleryContract.Version.V1 ? v1Name(album.id()) : album.id();
        Json encoded = Json.obj().put("id", id).put("name", album.name()).put("count", album.count()).put("bytes", album.bytes());
        if (album.path() != null) {
            encoded.put("path", album.path());
        }
        return encoded;
    }

    private static Json entryJson(GalleryContract.Version version, GalleryContract.Entry entry) {
        String album = version == GalleryContract.Version.V1 ? v1Name(entry.album()) : entry.album();
        Json encoded = Json.obj()
                .put("path", entry.path())
                .put("name", entry.name())
                .put("kind", entry.kind() == GalleryContract.Kind.VIDEO ? "video" : "photo")
                .put("bytes", entry.bytes())
                .put("modified", entry.modifiedMs())
                .put("album", album);
        if (entry.durationMs() > 0) {
            encoded.put("duration", entry.durationMs());
        }
        return encoded;
    }

    static String v1Name(String id) {
        if (id == null || id.isEmpty() || "all".equals(id)) {
            return "all";
        }
        if ("dir/".equals(id)) {
            return ".";
        }
        if (id.startsWith("dir/")) {
            return GalleryIndex.v1Alias(id.substring(4));
        }
        return id;
    }

    /** Validates one tool object and returns the version-1 fields. It does not open a generation. */
    static Checked inspect(Json arguments, boolean albums) {
        if (albums) {
            Request request = parseAlbums(arguments);
            return new Checked(request.version, request.fresh, "all", 0, 0, false);
        }
        PageRequest request = parseItems(arguments);
        int offset = 0;
        boolean fresh = false;
        if (request.read.position() instanceof GalleryContract.Offset placed) {
            offset = placed.value();
            fresh = placed.fresh();
        }
        return new Checked(request.version, fresh, request.read.album(), offset, request.read.limit(), request.includeAlbums);
    }

    static final class Checked {
        final GalleryContract.Version version;
        final boolean fresh;
        final String album;
        final int offset;
        final int limit;
        final boolean includeAlbums;

        Checked(GalleryContract.Version version, boolean fresh, String album, int offset, int limit, boolean includeAlbums) {
            this.version = version;
            this.fresh = fresh;
            this.album = album;
            this.offset = offset;
            this.limit = limit;
            this.includeAlbums = includeAlbums;
        }
    }

    private static Request parseAlbums(Json arguments) {
        if (arguments == null || !arguments.isObject()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        GalleryContract.Version version = version(arguments);
        if (version == GalleryContract.Version.V1) {
            rejectV1Cursor(arguments);
            return new Request(version, bool(arguments, "fresh", false));
        }
        rejectUnknown(arguments, "galleryVersion", "fresh");
        return new Request(version, bool(arguments, "fresh", false));
    }

    private static PageRequest parseItems(Json arguments) {
        if (arguments == null || !arguments.isObject()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        GalleryContract.Version version = version(arguments);
        if (version == GalleryContract.Version.V1) {
            rejectV1Cursor(arguments);
            int offset = integer(arguments, "offset", 0, Integer.MAX_VALUE, 0);
            int limit = integer(arguments, "limit", 1, 200, 200);
            boolean includeAlbums = bool(arguments, "includeAlbums", false);
            boolean fresh = bool(arguments, "fresh", false);
            String album = text(arguments, "album", "all", true);
            GalleryContract.Read read = new GalleryContract.Read(album, limit,
                    new GalleryContract.Offset(offset, fresh, includeAlbums));
            return new PageRequest(version, includeAlbums, read);
        }
        rejectUnknown(arguments, "galleryVersion", "snapshot", "album", "limit", "cursor");
        String snapshot = requiredSnapshot(arguments);
        int limit = integer(arguments, "limit", 1, 200, 36);
        String album = text(arguments, "album", "all", false);
        String cursor = cursor(arguments, snapshot);
        GalleryContract.Read read = new GalleryContract.Read(album, limit, new GalleryContract.Cursor(snapshot, cursor));
        return new PageRequest(version, false, read);
    }

    private static GalleryContract.Version version(Json arguments) {
        Json value = arguments.get("galleryVersion");
        if (value == null) {
            return GalleryContract.Version.V1;
        }
        if (value.isNull() || !value.isInteger()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        long number = value.longValue();
        if (number == 1) {
            return GalleryContract.Version.V1;
        }
        if (number == 2) {
            return GalleryContract.Version.V2;
        }
        throw fault(GalleryContract.Code.UNSUPPORTED_GALLERY_VERSION);
    }

    private static void rejectV1Cursor(Json arguments) {
        if (arguments.get("snapshot") != null || arguments.get("cursor") != null) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
    }

    private static void rejectUnknown(Json arguments, String... allowed) {
        java.util.Set<String> names = new java.util.HashSet<>();
        java.util.Collections.addAll(names, allowed);
        for (String key : arguments.keys()) {
            if (!names.contains(key)) {
                throw fault(GalleryContract.Code.INVALID_REQUEST);
            }
            if (arguments.get(key).isNull()) {
                throw fault(GalleryContract.Code.INVALID_REQUEST);
            }
        }
    }

    private static boolean bool(Json arguments, String key, boolean fallback) {
        Json value = arguments.get(key);
        if (value == null || value.isNull()) {
            return fallback;
        }
        if (!value.isBoolean()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        return value.boolValue();
    }

    private static int integer(Json arguments, String key, long minimum, long maximum, int fallback) {
        Json value = arguments.get(key);
        if (value == null || value.isNull()) {
            return fallback;
        }
        if (!value.isInteger()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        long number = value.longValue();
        if (number < minimum || number > maximum) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        return (int) number;
    }

    private static String text(Json arguments, String key, String fallback, boolean versionOne) {
        Json value = arguments.get(key);
        if (value == null || (versionOne && value.isNull())) {
            return fallback;
        }
        if (!value.isString()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        String text = value.string();
        if (text.isEmpty()) {
            if (versionOne) {
                return fallback;
            }
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        if (text.getBytes(java.nio.charset.StandardCharsets.UTF_8).length > 1_024) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        return text;
    }

    private static String requiredSnapshot(Json arguments) {
        Json value = arguments.get("snapshot");
        if (value == null || !value.isString() || !SNAPSHOT.matcher(value.string()).matches()) {
            throw fault(GalleryContract.Code.INVALID_REQUEST);
        }
        return value.string();
    }

    private static String cursor(Json arguments, String snapshot) {
        Json value = arguments.get("cursor");
        if (value == null) {
            return null;
        }
        if (!value.isString() || value.string().isEmpty() || value.string().length() > 64) {
            throw fault(GalleryContract.Code.INVALID_CURSOR);
        }
        String text = value.string();
        for (int index = 0; index < text.length(); index++) {
            if (text.charAt(index) > 127) {
                throw fault(GalleryContract.Code.INVALID_CURSOR);
            }
        }
        String[] parts = text.split("\\.", -1);
        if (parts.length != 3 || !snapshot.equals(parts[0]) || !SNAPSHOT.matcher(parts[0]).matches()) {
            throw fault(GalleryContract.Code.INVALID_CURSOR);
        }
        number(parts[1], true);
        number(parts[2], false);
        return text;
    }

    private static void number(String text, boolean allowZero) {
        if (text.isEmpty() || text.length() > 10 || (text.charAt(0) == '0' && !(allowZero && "0".equals(text)))) {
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
        } catch (NumberFormatException overflow) {
            throw fault(GalleryContract.Code.INVALID_CURSOR);
        }
    }

    private static GalleryContract.Fault fault(GalleryContract.Code code) {
        return new GalleryContract.Fault(code);
    }

    private record Request(GalleryContract.Version version, boolean fresh) {}

    private record PageRequest(GalleryContract.Version version, boolean includeAlbums, GalleryContract.Read read) {}
}
