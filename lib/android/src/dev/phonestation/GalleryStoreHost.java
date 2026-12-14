package dev.phonestation;

import android.content.Context;
import android.database.Cursor;
import android.os.Build;
import android.os.CancellationSignal;
import android.os.OperationCanceledException;
import android.provider.MediaStore;

import java.nio.file.Path;
import java.util.List;
import java.util.Locale;

/** MediaStore source for one gallery generation. It does not walk shared storage. */
final class GalleryStoreHost implements GalleryContract.Source {
    private final Context context;

    GalleryStoreHost(Context context) {
        if (context == null) {
            throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
        }
        Context app = context.getApplicationContext();
        this.context = app == null ? context : app;
    }

    @Override
    public GalleryContract.Scope scope(Path home) {
        if (home == null) {
            throw new GalleryContract.Fault(GalleryContract.Code.INVALID_REQUEST);
        }
        MediaLibrary.Access.Kind kind = MediaThumbnailHost.probe(context);
        if (!MediaLibrary.Access.allows(kind)) {
            throw new GalleryContract.Fault(GalleryContract.Code.PERMISSION_DENIED);
        }
        return new GalleryContract.Scope(home, "external_primary", MediaLibrary.Access.visibility(kind));
    }

    @Override
    public void scan(GalleryContract.Scope scope, GalleryContract.Budget budget, GalleryContract.Sink sink) {
        try {
            query(false, false, null, budget, sink);
        } catch (IllegalArgumentException error) {
            throw unavailable();
        }
    }

    @Override
    public void read(GalleryContract.Scope scope, List<Long> ids, GalleryContract.Budget budget, GalleryContract.Sink sink) {
        if (ids == null || ids.isEmpty()) {
            return;
        }
        boolean duration = true;
        for (int attempt = 0; attempt < 2; attempt++) {
            try {
                query(true, duration, ids, budget, sink);
                return;
            } catch (IllegalArgumentException error) {
                if (attempt == 1 || !duration || !durationCause(error)) {
                    throw unavailable();
                }
                duration = false;
            }
        }
    }

    private void query(boolean refill, boolean duration, List<Long> ids, GalleryContract.Budget budget, GalleryContract.Sink sink) {
        budget.check();
        int sdk = Build.VERSION.SDK_INT;
        String[] columns = MediaLibrary.Projection.columns(refill, duration, sdk);
        String selection = MediaLibrary.Projection.selection(sdk);
        String[] args = null;
        if (refill) {
            StringBuilder bound = new StringBuilder(selection).append(" AND _id IN (");
            args = new String[ids.size()];
            for (int i = 0; i < ids.size(); i++) {
                if (i > 0) {
                    bound.append(',');
                }
                bound.append('?');
                args[i] = Long.toString(ids.get(i));
            }
            bound.append(')');
            selection = bound.toString();
        }
        CancellationSignal signal = new CancellationSignal();
        GalleryContract.Registration registration = budget.onCancel(signal::cancel);
        Cursor cursor = null;
        try {
            try {
                cursor = context.getContentResolver().query(
                        MediaStore.Files.getContentUri("external_primary"),
                        columns, selection, args, "date_modified DESC, _id DESC", signal);
            } catch (SecurityException denied) {
                throw new GalleryContract.Fault(GalleryContract.Code.PERMISSION_DENIED);
            } catch (OperationCanceledException cancelled) {
                budget.check();
                throw new GalleryContract.Fault(GalleryContract.Code.SNAPSHOT_EXPIRED);
            }
            if (cursor == null) {
                throw unavailable();
            }
            for (String name : columns) {
                if (cursor.getColumnIndex(name) < 0) {
                    throw unavailable();
                }
            }
            Long previousModified = null;
            long previousId = Long.MAX_VALUE;
            boolean missingTime = false;
            while (cursor.moveToNext()) {
                budget.check();
                int idColumn = cursor.getColumnIndex("_id");
                int modifiedColumn = cursor.getColumnIndex("date_modified");
                if (cursor.isNull(idColumn)) {
                    throw unavailable();
                }
                long id = cursor.getLong(idColumn);
                boolean modifiedNull = cursor.isNull(modifiedColumn);
                Long modified = modifiedNull ? null : cursor.getLong(modifiedColumn);
                if (modifiedNull) {
                    missingTime = true;
                } else if (missingTime || (previousModified != null && (modified > previousModified
                        || (modified.equals(previousModified) && id >= previousId)))) {
                    throw unavailable();
                }
                previousModified = modified;
                previousId = id;
                sink.accept(row(cursor, refill && duration));
            }
        } finally {
            registration.close();
            if (cursor != null) {
                cursor.close();
            }
        }
    }

    private static GalleryContract.Raw row(Cursor cursor, boolean duration) {
        return new GalleryContract.Raw(
                cursor.getLong(cursor.getColumnIndex("_id")),
                nullable(cursor, "date_modified"),
                nullable(cursor, "_size"),
                text(cursor, "_data"),
                text(cursor, "relative_path"),
                text(cursor, "_display_name"),
                text(cursor, "bucket_display_name"),
                integer(cursor, "media_type"),
                text(cursor, "mime_type"),
                duration ? nullable(cursor, "duration") : null,
                flag(cursor, "is_pending"),
                flag(cursor, "is_trashed"));
    }

    private static boolean durationCause(IllegalArgumentException error) {
        String message = error.getMessage();
        return message != null && message.toLowerCase(Locale.ROOT).contains("duration");
    }

    private static Long nullable(Cursor cursor, String name) {
        int index = cursor.getColumnIndex(name);
        if (index < 0 || cursor.isNull(index)) {
            return null;
        }
        return cursor.getLong(index);
    }

    private static Integer integer(Cursor cursor, String name) {
        int index = cursor.getColumnIndex(name);
        if (index < 0 || cursor.isNull(index)) {
            return null;
        }
        return cursor.getInt(index);
    }

    private static String text(Cursor cursor, String name) {
        int index = cursor.getColumnIndex(name);
        if (index < 0 || cursor.isNull(index)) {
            return null;
        }
        return cursor.getString(index);
    }

    private static boolean flag(Cursor cursor, String name) {
        Integer value = integer(cursor, name);
        return value != null && value != 0;
    }

    private static GalleryContract.Fault unavailable() {
        return new GalleryContract.Fault(GalleryContract.Code.SOURCE_UNAVAILABLE);
    }
}
