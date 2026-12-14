package dev.phonestation;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

final class GalleryIndexTest {
    private static final Path HOME = Path.of("/storage/emulated/0");

    public static void main(String[] args) {
        expect(GalleryIndex.Limits.MAX_ROWS == 250_000, "row cap");
        expect(GalleryIndex.Limits.MAX_ALBUMS == 4_096, "album cap");
        expect(GalleryIndex.Limits.MAX_KEY_BYTES == 1_024, "key cap");
        expect(GalleryIndex.Limits.MAX_MEMORY == 16L * 1024 * 1024, "memory cap");
        expect(GalleryIndex.ROW_BYTES == 32, "row bytes");
        f01();
        f02();
        f03();
        f11();
        System.out.println("GalleryIndexTest ok");
    }

    private static void f01() {
        GalleryIndex middle = buildF01(36);
        expect(middle.count(0) == 73, "f01 count");
        expect(middle.albums().get(0).bytes() == 73 && middle.albums().get(1).bytes() == 73, "f01 bytes");
        expect(middle.albums().get(1).count() == 73, "f01 camera");
        expect(page(middle, 0, 36).equals(range(74, 39)), "f01 first page");
        expect(page(middle, 36, 36).equals(range(37, 2)), "f01 second page");
        expect(page(middle, 72, 36).equals(List.of(1L)), "f01 last page");
        expect(successor(0, 36, 73) == 36 && successor(36, 36, 73) == 72 && successor(72, 1, 73) == null, "f01 successors");
        expect(ids(buildF01(0)).equals(ids(middle)) && ids(buildF01(73)).equals(ids(middle)), "f01 moved invalid row");
        correspond(middle);
    }

    private static void f02() {
        GalleryIndex index = finish(List.of(
                photo(8, 5, "", "8.jpg"),
                photo(7, 5, "all", "7.jpg"),
                photo(6, 5, "A/Camera", "6.jpg"),
                photo(5, 5, "B/Camera", "5.jpg")));
        expect(index.albums().size() == 5, "f02 albums");
        expect(index.slot("dir/") == 1 && index.slot("dir/all") == 2, "f02 root slots");
        expect(index.slot("dir/A/Camera") == 3 && index.slot("dir/B/Camera") == 4, "f02 cameras");
        expect(".".equals(GalleryIndex.v1Alias("")) && "./all".equals(GalleryIndex.v1Alias("all")), "f02 v1 aliases");
        expect("A/Camera".equals(GalleryIndex.v1Alias("A/Camera")) && "B/Camera".equals(GalleryIndex.v1Alias("B/Camera")), "f02 v1 paths");
        expect(ids(index).equals(List.of(8L, 7L, 6L, 5L)), "f02 order");
        expect(index.count(3) == 1 && index.count(4) == 1 && index.key(3, 0).id() == 6 && index.key(4, 0).id() == 5, "f02 independent");
        expect(index.albums().get(1).path() == null && index.albums().get(1).name().equals("手机存储"), "f02 root");
        expect(index.albums().get(2).path().equals(HOME.resolve("all").toString()), "f02 literal all path");
        expect(index.albums().get(3).name().equals("相机") && index.albums().get(4).name().equals("相机"), "f02 camera names");
        correspond(index);
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> finish(List.of(photo(8, 5, "", "8.jpg"), photo(7, 5, "all", "7.jpg"), photo(8, 4, "A/Camera", "again.jpg"))));
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> finish(List.of(photo(5, 1, "", "5.jpg"), photo(6, 2, "", "6.jpg"))));
        must(GalleryContract.Code.INVALID_REQUEST, () -> index.slot("dir/missing"));
    }

    private static void f03() {
        GalleryContract.Scope scope = scope();
        expect(GalleryIndex.normalize(scope, photoData(HOME.toString())) == null, "home itself");
        expect(GalleryIndex.normalize(scope, photoData("/storage/emulated/0-extra/a.jpg")) == null, "prefix neighbour");
        expect(GalleryIndex.normalize(scope, photo(1, 1, "DCIM/../Camera", "a.jpg")) == null, "parent segment");
        expect(GalleryIndex.normalize(scope, photo(1, 1, "DCIM/./Camera", "a.jpg")) == null, "dot segment");
        expect(GalleryIndex.normalize(scope, photo(1, 1, "DCIM", "")) == null, "empty name");
        expect(GalleryIndex.normalize(scope, photo(1, 1, "/DCIM", "a.jpg")) == null, "absolute relative");
        expect(GalleryIndex.normalize(scope, new GalleryContract.Raw(1L, 1L, 1L, HOME.resolve("DCIM/a.jpg").toString(), "DCIM", "b.jpg", null, 1, "image/jpeg", null, false, false)) == null, "conflict");
        expect(GalleryIndex.normalize(scope, photo(1, 1, "Android/data/app", "a.jpg")) == null, "android");
        expect(GalleryIndex.normalize(scope, photo(1, 1, ".phonestation-trash/item", "a.jpg")) == null, "trash");
        expect(GalleryIndex.normalize(scope, new GalleryContract.Raw(1L, 1L, 1L, null, "DCIM", "a.jpg", null, 1, "image/jpeg", null, true, false)) == null, "pending");
        expect(GalleryIndex.normalize(scope, new GalleryContract.Raw(1L, 1L, 1L, null, "DCIM", "a.jpg", null, 1, "image/jpeg", null, false, true)) == null, "trashed");
        expect(GalleryIndex.normalize(scope, new GalleryContract.Raw(1L, -1L, 1L, null, "DCIM", "a.jpg", null, 1, "image/jpeg", null, false, false)) == null, "negative time");
        expect(GalleryIndex.normalize(scope, new GalleryContract.Raw(1L, Long.MAX_VALUE, 1L, null, "DCIM", "a.jpg", null, 1, "image/jpeg", null, false, false)) == null, "time overflow");
        GalleryContract.Entry missingSize = GalleryIndex.normalize(scope, new GalleryContract.Raw(1L, 1L, null, null, "DCIM", "a.jpg", null, 1, "image/jpeg", null, false, false));
        GalleryContract.Entry negativeSize = GalleryIndex.normalize(scope, new GalleryContract.Raw(1L, 1L, -5L, null, "DCIM", "a.jpg", null, 1, "image/jpeg", null, false, false));
        expect(missingSize.bytes() == 0 && negativeSize.bytes() == 0, "missing size is zero");
        GalleryContract.Entry missingTime = GalleryIndex.normalize(scope, new GalleryContract.Raw(2L, null, 1L, null, "DCIM", "b.jpg", null, 1, "image/jpeg", null, false, false));
        expect(missingTime.modifiedMs() == 0, "missing time returns zero");
        GalleryIndex ordered = finish(List.of(
                new GalleryContract.Raw(1L, 0L, 1L, null, "DCIM", "a.jpg", null, 1, "image/jpeg", null, false, false),
                new GalleryContract.Raw(2L, null, 1L, null, "DCIM", "b.jpg", null, 1, "image/jpeg", null, false, false)));
        expect(ordered.key(0, 0).id() == 1 && ordered.key(0, 1).id() == 2 && ordered.key(0, 1).modifiedSeconds() == -1L, "missing time sorts last");
        GalleryContract.Entry video = GalleryIndex.normalize(scope, new GalleryContract.Raw(3L, 1L, 4L, null, "DCIM", "c.mp4", null, 3, "application/octet-stream", null, false, false));
        GalleryContract.Entry timed = GalleryIndex.normalize(scope, new GalleryContract.Raw(4L, 1L, 4L, null, "DCIM", "d.mp4", null, 1, "video/mp4", 7500L, false, false));
        GalleryContract.Entry photoDuration = GalleryIndex.normalize(scope, new GalleryContract.Raw(5L, 1L, 4L, null, "DCIM", "e.jpg", null, 1, "image/jpeg", 7500L, false, false));
        expect(video.kind() == GalleryContract.Kind.VIDEO && video.durationMs() == 0, "video without duration");
        expect(timed.kind() == GalleryContract.Kind.VIDEO && timed.durationMs() == 7500, "video duration");
        expect(photoDuration.durationMs() == 0, "photo omits duration");
        GalleryContract.Entry spaced = GalleryIndex.normalize(scope, photo(9, 1, "DCIM/Camera/", "a b.jpg"));
        expect(spaced != null && spaced.name().equals("a b.jpg") && spaced.album().equals("dir/DCIM/Camera"), "space and one slash");
        GalleryIndex empty = finish(List.of(
                photo(1, 1, "Android/data/app", "a.jpg"),
                photo(2, 1, "DCIM/../Camera", "b.jpg")));
        expect(empty.albums().size() == 1 && empty.albums().get(0).id().equals("all") && empty.albums().get(0).count() == 0 && empty.albums().get(0).bytes() == 0, "invalid rows are an empty library");
        expect(empty.count(0) == 0, "empty page has no next row");
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> GalleryIndex.normalize(scope, new GalleryContract.Raw(null, 1L, 1L, null, "DCIM", "a.jpg", null, 1, "image/jpeg", null, false, false)));
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> GalleryIndex.normalize(scope, new GalleryContract.Raw(1L, 1L, 1L, null, "DCIM", "a.jpg", null, null, "image/jpeg", null, false, false)));
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> new GalleryIndex.Builder(new GalleryContract.Scope(HOME, "external_primary", " ")));
        must(GalleryContract.Code.SOURCE_UNAVAILABLE, () -> new GalleryIndex.Builder(new GalleryContract.Scope(HOME, "other", "readable")));
    }

    private static void f11() {
        GalleryIndex.Builder rows = new GalleryIndex.Builder(scope());
        for (long id = 250_000; id >= 1; id--) {
            rows.accept(photo(id, 10, "DCIM/Camera", "a.jpg"));
        }
        GalleryIndex full = rows.finish();
        expect(full.count(0) == 250_000 && full.key(0, 0).id() == 250_000 && full.key(0, 249_999).id() == 1, "250000 rows");
        must(GalleryContract.Code.INDEX_LIMIT, () -> {
            GalleryIndex.Builder over = new GalleryIndex.Builder(scope());
            for (long id = 250_001; id >= 1; id--) {
                over.accept(photo(id, 10, "DCIM/Camera", "a.jpg"));
            }
            over.finish();
        });
        GalleryIndex.Builder albums = new GalleryIndex.Builder(scope());
        for (int index = 4_096; index >= 1; index--) {
            albums.accept(photo(index, 10, "d" + index, "a.jpg"));
        }
        expect(albums.finish().albums().size() == 4_097, "4096 albums plus all");
        must(GalleryContract.Code.INDEX_LIMIT, () -> {
            GalleryIndex.Builder over = new GalleryIndex.Builder(scope());
            for (int index = 4_097; index >= 1; index--) {
                over.accept(photo(index, 10, "d" + index, "a.jpg"));
            }
        });
        String fit = "a".repeat(1_020);
        GalleryIndex keyed = finish(List.of(photo(1, 1, fit, "a.jpg")));
        expect(keyed.slot("dir/" + fit) == 1, "1024 byte key");
        must(GalleryContract.Code.INDEX_LIMIT, () -> finish(List.of(photo(1, 1, "a".repeat(1_021), "a.jpg"))));
        int directory = "DCIM/Camera".getBytes(java.nio.charset.StandardCharsets.UTF_8).length;
        long peak = GalleryIndex.peak(1, 1, directory);
        GalleryIndex exact = finishLimited(peak, photo(1, 1, "DCIM/Camera", "a.jpg"));
        expect(exact.count(0) == 1, "budget exactly the peak");
        must(GalleryContract.Code.INDEX_LIMIT, () -> finishLimited(peak - 1, photo(1, 1, "DCIM/Camera", "a.jpg")));
        must(GalleryContract.Code.INDEX_LIMIT, () -> finish(List.of(
                new GalleryContract.Raw(2L, 2L, Long.MAX_VALUE, null, "DCIM", "a.jpg", null, 1, "image/jpeg", null, false, false),
                new GalleryContract.Raw(1L, 1L, 1L, null, "DCIM", "b.jpg", null, 1, "image/jpeg", null, false, false))));
        GalleryIndex again = finish(List.of(photo(1, 1, "DCIM", "a.jpg")));
        expect(again.count(0) == 1, "a later small index still builds");
    }

    private static GalleryIndex buildF01(int excludedAt) {
        List<GalleryContract.Raw> rows = new ArrayList<>();
        List<GalleryContract.Raw> valid = new ArrayList<>();
        for (int number = 74; number >= 1; number--) {
            GalleryContract.Raw row = number == 38
                    ? photo(number, 1_700_000_000L, "Android/data/hidden", number + ".jpg")
                    : photo(number, 1_700_000_000L, "DCIM/Camera", number + ".jpg");
            if (number != 38) {
                valid.add(row);
            } else {
                rows.add(null);
            }
        }
        if (rows.isEmpty() && excludedAt >= 0) {
            rows = new ArrayList<>();
        }
        rows = new ArrayList<>();
        int cursor = 0;
        GalleryContract.Raw excluded = photo(38, 1_700_000_000L, "Android/data/hidden", "38.jpg");
        for (int index = 0; index < valid.size() + 1; index++) {
            if (index == excludedAt) {
                rows.add(excluded);
            } else {
                rows.add(valid.get(cursor++));
            }
        }
        return finish(rows);
    }

    private static GalleryIndex finish(List<GalleryContract.Raw> rows) {
        GalleryIndex.Builder builder = new GalleryIndex.Builder(scope());
        for (GalleryContract.Raw row : rows) {
            builder.accept(row);
        }
        return builder.finish();
    }

    private static GalleryIndex finishLimited(long memory, GalleryContract.Raw row) {
        GalleryIndex.Builder builder = new GalleryIndex.Builder(scope(), new GalleryIndex.Limits(250_000, 4_096, 1_024, memory));
        builder.accept(row);
        return builder.finish();
    }

    private static GalleryContract.Scope scope() {
        return new GalleryContract.Scope(HOME, "external_primary", "readable");
    }

    private static GalleryContract.Raw photo(long id, long seconds, String relative, String display) {
        return new GalleryContract.Raw(id, seconds, 1L, null, relative, display, null, 1, "image/jpeg", null, false, false);
    }

    private static GalleryContract.Raw photoData(String data) {
        return new GalleryContract.Raw(1L, 1L, 1L, data, null, null, null, 1, "image/jpeg", null, false, false);
    }

    private static List<Long> ids(GalleryIndex index) {
        return page(index, 0, index.count(0));
    }

    private static List<Long> page(GalleryIndex index, int start, int limit) {
        int count = index.count(0);
        int size = Math.min(limit, Math.max(0, count - start));
        List<Long> values = new ArrayList<>();
        for (int indexInPage = 0; indexInPage < size; indexInPage++) {
            values.add(index.key(0, start + indexInPage).id());
        }
        return values;
    }

    private static Integer successor(int start, int length, int count) {
        return start + length < count ? start + length : null;
    }

    private static List<Long> range(int high, int low) {
        List<Long> values = new ArrayList<>();
        for (int number = high; number >= low; number--) {
            values.add((long) number);
        }
        return values;
    }

    private static void correspond(GalleryIndex index) {
        int[] seen = new int[index.albums().size()];
        long bytes = 0;
        for (int global = 0; global < index.count(0); global++) {
            GalleryContract.Key row = index.key(0, global);
            GalleryContract.Key local = index.key(row.slot(), seen[row.slot()]++);
            expect(local.id() == row.id() && local.modifiedSeconds() == row.modifiedSeconds() && local.bytes() == row.bytes(), "position " + global);
            bytes += row.bytes();
        }
        expect(bytes == index.albums().get(0).bytes(), "all bytes");
        int summed = 0;
        for (int slot = 1; slot < index.albums().size(); slot++) {
            summed += index.count(slot);
            expect(index.albums().get(slot).count() == index.count(slot), "album count");
        }
        expect(summed == index.count(0), "album totals");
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

    private static void expect(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private interface Thunk { void run(); }
}
