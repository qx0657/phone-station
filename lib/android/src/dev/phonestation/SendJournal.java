package dev.phonestation;

import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.UUID;

/** 应用私有目录里的最小待核对标记。不保存文件名、路径、正文或凭据。 */
final class SendJournal implements SendContract.Journal {
    static final String FILE_NAME = "send-pending-v1.json";
    static final int MAX_BYTES = 64 * 1024;
    static final int MAX_ENTRIES = 64;
    static final int HINT_MAX = 32;

    private final Path directory;
    private final int succeedThenFail;
    private int replaced;
    private final Object lock = new Object();

    SendJournal(Path directory) {
        this(directory, Integer.MAX_VALUE);
    }

    /** 前几次替换成功，之后的替换失败并保留原文件。0 表示一次都不写。 */
    SendJournal(Path directory, int succeedThenFail) {
        if (directory == null) {
            throw new IllegalArgumentException("journal");
        }
        this.directory = directory;
        this.succeedThenFail = succeedThenFail;
    }

    @Override
    public SendContract.StoreResult arm(SendContract.Pending entry) {
        synchronized (lock) {
            if (entry == null || entry.targetHint().length() > HINT_MAX || entry.schema() != 1) {
                return SendContract.StoreResult.FAILED;
            }
            Loaded loaded = load();
            if (loaded.status != SendContract.StoreResult.OK) {
                return loaded.status;
            }
            for (SendContract.Pending pending : loaded.entries) {
                if (pending.id().equals(entry.id())) {
                    return SendContract.StoreResult.OK;
                }
            }
            if (loaded.entries.size() >= MAX_ENTRIES) {
                return SendContract.StoreResult.FULL;
            }
            List<SendContract.Pending> next = new ArrayList<>(loaded.entries);
            next.add(entry);
            return replace(next);
        }
    }

    @Override
    public SendContract.StoreResult resolve(UUID id) {
        synchronized (lock) {
            if (id == null) {
                return SendContract.StoreResult.FAILED;
            }
            Loaded loaded = load();
            if (loaded.status != SendContract.StoreResult.OK) {
                return loaded.status;
            }
            List<SendContract.Pending> next = new ArrayList<>();
            boolean found = false;
            for (SendContract.Pending pending : loaded.entries) {
                if (pending.id().equals(id)) {
                    found = true;
                    continue;
                }
                next.add(pending);
            }
            if (!found) {
                return SendContract.StoreResult.OK;
            }
            return replace(next);
        }
    }

    @Override
    public SendContract.Recovery read() {
        synchronized (lock) {
            Loaded loaded = load();
            if (loaded.status != SendContract.StoreResult.OK) {
                return new SendContract.Recovery(loaded.status, List.of());
            }
            return new SendContract.Recovery(SendContract.StoreResult.OK, loaded.entries);
        }
    }

    private Path file() {
        return directory.resolve(FILE_NAME);
    }

    private Loaded load() {
        Path path = file();
        if (!Files.exists(path)) {
            return new Loaded(SendContract.StoreResult.OK, List.of());
        }
        try {
            if (Files.size(path) > MAX_BYTES) {
                return new Loaded(SendContract.StoreResult.DAMAGED, List.of());
            }
            String text = Files.readString(path);
            return parse(text);
        } catch (IOException error) {
            return new Loaded(SendContract.StoreResult.FAILED, List.of());
        } catch (RuntimeException error) {
            return new Loaded(SendContract.StoreResult.DAMAGED, List.of());
        }
    }

    private Loaded parse(String text) {
        Json root = Json.parse(text);
        if (!root.isObject() || root.get("schema") == null || root.get("schema").longValue() != 1 || root.get("entries") == null || !root.get("entries").isArray()) {
            return new Loaded(SendContract.StoreResult.DAMAGED, List.of());
        }
        if (root.keys().size() != 2) {
            return new Loaded(SendContract.StoreResult.DAMAGED, List.of());
        }
        List<SendContract.Pending> entries = new ArrayList<>();
        Set<UUID> seen = new LinkedHashSet<>();
        for (Json item : root.get("entries").array()) {
            if (!item.isObject() || item.keys().size() != 4) {
                return new Loaded(SendContract.StoreResult.DAMAGED, List.of());
            }
            UUID id = UUID.fromString(item.get("id").string());
            long created = item.get("createdAtMillis").longValue();
            if (created < 0) {
                return new Loaded(SendContract.StoreResult.DAMAGED, List.of());
            }
            SendContract.Route route = SendContract.Route.valueOf(item.get("route").string());
            String hint = item.get("targetHint").string();
            if (hint.length() > HINT_MAX || !seen.add(id)) {
                return new Loaded(SendContract.StoreResult.DAMAGED, List.of());
            }
            entries.add(new SendContract.Pending(1, id, created, route, hint));
            if (entries.size() > MAX_ENTRIES) {
                return new Loaded(SendContract.StoreResult.DAMAGED, List.of());
            }
        }
        return new Loaded(SendContract.StoreResult.OK, entries);
    }

    private SendContract.StoreResult replace(List<SendContract.Pending> entries) {
        if (replaced >= succeedThenFail) {
            return SendContract.StoreResult.FAILED;
        }
        byte[] body = emit(entries).getBytes(java.nio.charset.StandardCharsets.UTF_8);
        if (body.length > MAX_BYTES) {
            return SendContract.StoreResult.FULL;
        }
        Path tmp = directory.resolve(FILE_NAME + ".tmp");
        try {
            Files.write(tmp, body, StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING, StandardOpenOption.WRITE);
            try (FileChannel channel = FileChannel.open(tmp, StandardOpenOption.WRITE)) {
                channel.force(true);
            }
            try {
                Files.move(tmp, file(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } catch (AtomicMoveNotSupportedException error) {
                Files.move(tmp, file(), StandardCopyOption.REPLACE_EXISTING);
            }
            replaced++;
            return SendContract.StoreResult.OK;
        } catch (IOException error) {
            try {
                Files.deleteIfExists(tmp);
            } catch (IOException ignored) {
                // 临时文件留在目录里也不覆盖原件。
            }
            return SendContract.StoreResult.FAILED;
        }
    }

    private static String emit(List<SendContract.Pending> entries) {
        Json array = Json.arr();
        for (SendContract.Pending entry : entries) {
            array.add(Json.obj()
                    .put("id", entry.id().toString())
                    .put("createdAtMillis", entry.createdAtMillis())
                    .put("route", entry.route().name())
                    .put("targetHint", entry.targetHint()));
        }
        return Json.obj().put("schema", 1).put("entries", array).emit();
    }

    private static final class Loaded {
        final SendContract.StoreResult status;
        final List<SendContract.Pending> entries;

        Loaded(SendContract.StoreResult status, List<SendContract.Pending> entries) {
            this.status = status;
            this.entries = entries;
        }
    }
}
