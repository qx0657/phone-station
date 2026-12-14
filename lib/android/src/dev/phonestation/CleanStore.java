package dev.phonestation;

import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.channels.OverlappingFileLockException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Optional;

/** 一个调用方作用域目录上的唯一批次写入器。损坏文件原样保留。 */
final class CleanStore implements CleanContract.Store, AutoCloseable {
    static final long DEFAULT_DIRECTORY_BYTES = 64L * 1024L * 1024L;
    static final long DEFAULT_ENTRY_BYTES = 1024L * 1024L;

    static final class Busy extends IOException {
        Busy() { super("busy"); }
    }

    static final class Corrupt extends IOException {
        Corrupt() { super("corrupt"); }
    }

    private final Path dir;
    private final long maxDirectoryBytes;
    private final long maxEntryBytes;
    private final FileChannel channel;
    private final FileLock lock;
    private boolean failDirectorySync;
    private boolean failBeforeMove;

    CleanStore(Path dir) throws IOException {
        this(dir, DEFAULT_DIRECTORY_BYTES, DEFAULT_ENTRY_BYTES);
    }

    CleanStore(Path dir, long maxDirectoryBytes, long maxEntryBytes) throws IOException {
        this.dir = dir;
        this.maxDirectoryBytes = maxDirectoryBytes;
        this.maxEntryBytes = maxEntryBytes;
        Files.createDirectories(dir);
        Path lockFile = dir.resolve(".writer.lock");
        FileChannel opened = FileChannel.open(lockFile, StandardOpenOption.CREATE, StandardOpenOption.WRITE);
        FileLock acquired;
        try {
            acquired = opened.tryLock();
        } catch (OverlappingFileLockException | IOException error) {
            opened.close();
            throw new Busy();
        }
        if (acquired == null) {
            opened.close();
            throw new Busy();
        }
        this.channel = opened;
        this.lock = acquired;
    }

    void failDirectorySync(boolean fail) { failDirectorySync = fail; }
    void failBeforeMove(boolean fail) { failBeforeMove = fail; }

    @Override
    public Optional<CleanContract.Entry> read(String batchId) throws IOException {
        Path file = file(batchId);
        if (!Files.isRegularFile(file)) {
            return Optional.empty();
        }
        String text = Files.readString(file, StandardCharsets.UTF_8);
        try {
            return Optional.of(decode(Json.parse(text)));
        } catch (RuntimeException error) {
            throw new Corrupt();
        }
    }

    @Override
    public void create(CleanContract.Entry entry) throws IOException {
        Path file = file(entry.receipt().batchId());
        if (Files.exists(file)) {
            throw new IOException("exists");
        }
        write(entry, file);
    }

    @Override
    public void replace(long expectedRevision, CleanContract.Entry next) throws IOException {
        CleanContract.Entry current = read(next.receipt().batchId()).orElseThrow(Corrupt::new);
        if (current.receipt().revision() != expectedRevision) {
            throw new IOException("revision");
        }
        write(next, file(next.receipt().batchId()));
    }

    @Override
    public List<String> unfinished() throws IOException {
        List<String> ids = new ArrayList<>();
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(dir, "*.json")) {
            for (Path file : stream) {
                String name = file.getFileName().toString();
                if (!name.endsWith(".json")) {
                    continue;
                }
                String id = name.substring(0, name.length() - 5);
                if (!idOk(id)) {
                    continue;
                }
                try {
                    Optional<CleanContract.Entry> entry = read(id);
                    if (entry.isPresent() && entry.get().receipt().state() == CleanContract.BatchState.RUNNING) {
                        ids.add(id);
                    }
                } catch (Corrupt error) {
                    // 损坏记录保持原件，不参与恢复重写。
                }
            }
        }
        ids.sort(String::compareTo);
        return ids;
    }

    @Override
    public void close() throws IOException {
        try {
            lock.release();
        } finally {
            channel.close();
        }
    }

    private void write(CleanContract.Entry entry, Path file) throws IOException {
        byte[] body = encode(entry).emit().getBytes(StandardCharsets.UTF_8);
        if (body.length > maxEntryBytes || body.length > maxDirectoryBytes) {
            throw new IOException("capacity");
        }
        long used = usedBytes();
        if (used + body.length + maxEntryBytes > maxDirectoryBytes) {
            throw new IOException("capacity");
        }
        Path temporary = Files.createTempFile(dir, ".batch-", ".json");
        try {
            Files.write(temporary, body);
            try (FileChannel channel = FileChannel.open(temporary, StandardOpenOption.WRITE)) {
                channel.force(true);
            }
            if (failBeforeMove) {
                throw new IOException("move");
            }
            Files.move(temporary, file, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            temporary = null;
            syncDirectory();
        } finally {
            if (temporary != null) {
                Files.deleteIfExists(temporary);
            }
        }
    }

    private void syncDirectory() throws IOException {
        if (failDirectorySync) {
            throw new IOException("directory-sync");
        }
        try (FileChannel channel = FileChannel.open(dir, StandardOpenOption.READ)) {
            channel.force(true);
        } catch (IOException error) {
            throw new IOException("directory-sync");
        }
    }

    private long usedBytes() throws IOException {
        long total = 0;
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(dir)) {
            for (Path file : stream) {
                if (Files.isRegularFile(file)) {
                    total += Files.size(file);
                }
            }
        }
        return total;
    }

    private Path file(String batchId) throws IOException {
        if (!idOk(batchId)) {
            throw new IOException("id");
        }
        return dir.resolve(batchId + ".json");
    }

    static boolean idOk(String id) {
        return id != null && id.matches("[0-9a-f]{32}");
    }

    static Json encode(CleanContract.Entry entry) {
        return Json.obj()
                .put("schema", 2)
                .put("request", encodeRequest(entry.request()))
                .put("receipt", encodeReceipt(entry.receipt()));
    }

    static CleanContract.Entry decode(Json json) {
        if (json.get("schema") == null || json.get("schema").longValue() != 2) {
            throw new IllegalArgumentException("schema");
        }
        return new CleanContract.Entry(decodeRequest(json.get("request")), decodeReceipt(json.get("receipt")));
    }

    private static Json encodeRequest(CleanContract.Execute request) {
        Json packages = Json.arr();
        for (String name : request.packages()) {
            packages.add(Json.str(name));
        }
        return Json.obj()
                .put("action", "execute")
                .put("v", 2)
                .put("mode", wire(request.mode()))
                .put("confirm", request.confirm())
                .put("previewId", request.previewId())
                .put("batchId", request.batchId())
                .put("packages", packages);
    }

    private static Json encodeReceipt(CleanContract.Receipt receipt) {
        Json items = Json.arr();
        for (CleanContract.Step step : receipt.items()) {
            Json item = Json.obj()
                    .put("package", step.packageName())
                    .put("estimatedBytes", step.estimatedBytes())
                    .put("state", wire(step.state()));
            if (step.code() != null) {
                item.put("code", wire(step.code()));
            }
            items.add(item);
        }
        return Json.obj()
                .put("v", receipt.schema())
                .put("state", wire(receipt.state()))
                .put("mode", wire(receipt.mode()))
                .put("batchId", receipt.batchId())
                .put("revision", receipt.revision())
                .put("updatedAtMs", receipt.updatedAtMs())
                .put("items", items);
    }

    private static CleanContract.Execute decodeRequest(Json json) {
        List<String> packages = new ArrayList<>();
        for (Json item : json.get("packages").array()) {
            packages.add(item.string());
        }
        return new CleanContract.Execute(json.get("previewId").string(), json.get("batchId").string(),
                mode(json.get("mode").string()), json.get("confirm").boolValue(), List.copyOf(packages));
    }

    private static CleanContract.Receipt decodeReceipt(Json json) {
        List<CleanContract.Step> items = new ArrayList<>();
        for (Json item : json.get("items").array()) {
            CleanContract.Code code = item.get("code") == null ? null : code(item.get("code").string());
            items.add(new CleanContract.Step(item.get("package").string(), item.get("estimatedBytes").longValue(),
                    step(item.get("state").string()), code));
        }
        return new CleanContract.Receipt((int) json.get("v").longValue(), json.get("batchId").string(),
                mode(json.get("mode").string()), json.get("revision").longValue(),
                batch(json.get("state").string()), List.copyOf(items), json.get("updatedAtMs").longValue());
    }

    static String wire(Enum<?> value) {
        return value.name().toLowerCase(Locale.ROOT);
    }

    private static CleanContract.Mode mode(String wire) {
        return CleanContract.Mode.valueOf(wire.toUpperCase(Locale.ROOT));
    }

    private static CleanContract.BatchState batch(String wire) {
        return CleanContract.BatchState.valueOf(wire.toUpperCase(Locale.ROOT));
    }

    private static CleanContract.StepState step(String wire) {
        return CleanContract.StepState.valueOf(wire.toUpperCase(Locale.ROOT));
    }

    private static CleanContract.Code code(String wire) {
        return CleanContract.Code.valueOf(wire.toUpperCase(Locale.ROOT));
    }
}
