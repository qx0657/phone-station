package dev.phonestation;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/** 只清缓存。标准模式只清本应用；增强模式才经外部宿主清其他应用缓存。 */
final class StorageClean {
    static final String OWN = "dev.phonestation";
    private static final Pattern PACKAGE = Pattern.compile("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+");
    private static final Object WRITER = new Object();
    private static final ThreadLocal<Path> ownCacheHolder = new ThreadLocal<>();

    /** 新旧 execute 都走同一写入器。正式构建默认执行。测试可以把这个字段改成 false。 */
    static volatile boolean writesEnabled = true;
    /** 测试注入的单调毫秒。负值表示使用真实时钟。 */
    static volatile long elapsedOverride = -1L;

    static final class BatchFault extends RuntimeException {
        final String code;
        final String batchId;

        BatchFault(String code, String batchId, String message) {
            super(message);
            this.code = code;
            this.batchId = batchId;
        }
    }

    interface Host {
        boolean shizukuReady();

        List<Extra> extras();

        void clear(String packageName) throws IOException;
    }

    static final class Extra {
        final String packageName;
        final long bytes;

        Extra(String packageName, long bytes) {
            this.packageName = packageName;
            this.bytes = bytes;
        }
    }

    static volatile Host host;
    static volatile Path receiptDir;

    private static CleanStore store;
    private static CleanBatch batch;
    private static Path storeDir;

    private static final CleanContract.TimeSource CLOCK = new CleanContract.TimeSource() {
        @Override public long wallMs() {
            return elapsedOverride >= 0 ? elapsedOverride : System.currentTimeMillis();
        }

        @Override public long elapsedMs() {
            return elapsedOverride >= 0 ? elapsedOverride : System.nanoTime() / 1_000_000L;
        }
    };

    private static final CleanContract.Host CONTRACT_HOST = new CleanContract.Host() {
        @Override public List<CleanContract.Target> visible(CleanContract.Mode mode) throws IOException {
            try {
                String selected = mode == CleanContract.Mode.ENHANCED ? "enhanced" : "standard";
                List<Target> rows = StorageClean.visible(selected, ownCacheHolder.get());
                List<CleanContract.Target> copy = new ArrayList<>();
                for (Target row : rows) {
                    copy.add(new CleanContract.Target(row.packageName, row.bytes, row.own));
                }
                return copy;
            } catch (FileFailure error) {
                throw new IOException(error.getMessage() == null ? "暂时列不出可清理的缓存" : error.getMessage());
            }
        }

        @Override public void clear(CleanContract.Mode mode, CleanContract.Target target) throws IOException {
            if (target.own()) {
                clearOwn(ownCacheHolder.get());
                return;
            }
            Host current = host;
            if (current == null || !current.shizukuReady()) {
                throw new CleanBatch.DefiniteRefusal();
            }
            current.clear(target.packageName());
        }
    };

    private StorageClean() {}

    /** 测试仍可按字面量改这个字段。生产启动不调用。非字面量 true 会关掉写入。 */
    static void configureWrites(String raw) {
        writesEnabled = "true".equals(raw);
    }

    static void useReceiptRoot(Path dir) {
        synchronized (WRITER) {
            receiptDir = dir;
            closeWriterLocked();
        }
    }

    static void closeWriter() {
        synchronized (WRITER) {
            closeWriterLocked();
        }
    }

    static Json call(String action, String mode, boolean confirm, List<String> packages, String id, Path ownCache) {
        String selected = mode == null || mode.isEmpty() ? "standard" : mode;
        if (!"standard".equals(selected) && !"enhanced".equals(selected)) {
            throw new FileFailure("模式只能是 standard 或 enhanced");
        }
        if ("status".equals(action)) {
            return status(id);
        }
        if ("execute".equals(action)) {
            return execute(selected, confirm, packages, ownCache);
        }
        if (action != null && !"preview".equals(action)) {
            throw new FileFailure("action 只能是 preview、execute 或 status");
        }
        return preview(selected, ownCache);
    }

    static Json batch(Json args, Path ownCache) {
        Parsed request = parse(args);
        if ("execute".equals(request.action) && !writesEnabled) {
            throw new BatchFault("execution_failed", request.batchId, "这次没有执行");
        }
        if ("execute".equals(request.action) && !fits(request.packages, request.mode)) {
            throw new BatchFault("invalid", request.batchId, "结果放不进这条消息");
        }
        ownCacheHolder.set(ownCache);
        try {
            CleanBatch writer = writer();
            if ("preview".equals(request.action)) {
                Json payload = accepted(writer.preview(modeOf(request.mode)));
                if (!room(payload)) {
                    throw new BatchFault("invalid", null, "结果放不进这条消息");
                }
                return payload;
            }
            if ("status".equals(request.action)) {
                return accepted(writer.status(request.batchId));
            }
            return accepted(writer.execute(new CleanContract.Execute(request.previewId, request.batchId,
                    modeOf(request.mode), true, request.packages)));
        } finally {
            ownCacheHolder.remove();
        }
    }

    private static Json preview(String mode, Path ownCache) {
        List<Target> targets = visible(mode, ownCache);
        return body(mode, targets).put("action", "preview");
    }

    private static Json execute(String mode, boolean confirm, List<String> packages, Path ownCache) {
        if (!confirm) {
            throw new FileFailure("需要再次确认");
        }
        if (packages == null || packages.isEmpty()) {
            throw new FileFailure("没有要清理的应用");
        }
        List<Target> visible = visible(mode, ownCache);
        Map<String, Target> byName = new LinkedHashMap<>();
        for (Target target : visible) {
            byName.put(target.packageName, target);
        }
        List<Target> chosen = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        for (String name : packages) {
            if (!PACKAGE.matcher(name).matches()) {
                throw new FileFailure("应用名无效");
            }
            if (!seen.add(name)) {
                throw new FileFailure("包名重复");
            }
            Target target = byName.get(name);
            if (target == null) {
                throw new FileFailure("不在这次预览里");
            }
            if ("standard".equals(mode) && !target.own) {
                throw new FileFailure("标准模式只清理本应用缓存");
            }
            chosen.add(target);
        }
        if (!writesEnabled) {
            throw new FileFailure("这次没有执行");
        }
        List<String> names = new ArrayList<>();
        for (Target target : chosen) {
            names.add(target.packageName);
        }
        if (!fits(names, mode)) {
            throw new FileFailure("结果放不进这条消息");
        }
        ownCacheHolder.set(ownCache);
        try {
            CleanBatch writer = writer();
            CleanContract.Reply offered = writer.preview(modeOf(mode));
            if (!(offered instanceof CleanContract.Offered open)) {
                throw v1Refusal(offered);
            }
            CleanContract.Preview held = open.preview();
            CleanContract.Reply done = writer.execute(new CleanContract.Execute(held.previewId(), held.batchId(),
                    modeOf(mode), true, names));
            if (!(done instanceof CleanContract.Report report)) {
                throw v1Refusal(done);
            }
            CleanContract.Receipt receipt = report.receipt();
            if (receipt.state() != CleanContract.BatchState.COMPLETE) {
                throw new FileFailure("清理没有完成，回执 " + receipt.batchId());
            }
            Json result = project(mode, chosen, receipt.batchId());
            projectReceipt(result);
            return result;
        } finally {
            ownCacheHolder.remove();
        }
    }

    private static Json status(String id) {
        if (id == null || !id.matches("[0-9a-f]{32}")) {
            throw new FileFailure("回执编号无效");
        }
        Json historical = readHistorical(id);
        CleanContract.Receipt fresh = readBatch(id);
        if (historical != null && fresh != null) {
            if (contradicts(historical, fresh)) {
                throw new FileFailure("这张回执需要核对");
            }
            return historical;
        }
        if (historical != null) {
            return historical;
        }
        if (fresh != null) {
            if (fresh.state() != CleanContract.BatchState.COMPLETE) {
                throw new FileFailure("清理没有完成，回执 " + id);
            }
            List<Target> chosen = new ArrayList<>();
            for (CleanContract.Step step : fresh.items()) {
                chosen.add(new Target(step.packageName(), step.estimatedBytes(), null, OWN.equals(step.packageName())));
            }
            return project(CleanStore.wire(fresh.mode()), chosen, fresh.batchId());
        }
        throw new FileFailure("没有这张回执");
    }

    private static Json readHistorical(String id) {
        Path dir = receiptDir;
        if (dir == null) {
            return null;
        }
        Path file = dir.resolve(id + ".json");
        if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) {
            return null;
        }
        try {
            return Json.parse(Files.readString(file, StandardCharsets.UTF_8));
        } catch (IOException error) {
            throw new FileFailure("没有这张回执");
        } catch (RuntimeException error) {
            throw new FileFailure("这张回执需要核对");
        }
    }

    private static CleanContract.Receipt readBatch(String id) {
        Path root = receiptDir;
        if (root == null) {
            return null;
        }
        Path dir = root.resolve("v2").resolve(scopeHex());
        if (!Files.isDirectory(dir)) {
            return null;
        }
        CleanContract.Reply reply = writer().status(id);
        if (reply instanceof CleanContract.Report report) {
            return report.receipt();
        }
        if (reply instanceof CleanContract.Refused refused) {
            if (refused.failure().code() == CleanContract.Code.NOT_FOUND) {
                return null;
            }
            throw new FileFailure(refused.failure().message());
        }
        return null;
    }

    private static boolean contradicts(Json historical, CleanContract.Receipt receipt) {
        if (receipt.state() != CleanContract.BatchState.COMPLETE) {
            return true;
        }
        Json mode = historical.get("mode");
        Json undoable = historical.get("undoable");
        Json id = historical.get("id");
        Json packages = historical.get("packages");
        if (mode == null || !mode.isString() || !CleanStore.wire(receipt.mode()).equals(mode.string())) {
            return true;
        }
        if (undoable == null || !undoable.isBoolean() || undoable.boolValue()) {
            return true;
        }
        if (id == null || !id.isString() || !id.string().equals(receipt.batchId())) {
            return true;
        }
        if (packages == null || !packages.isArray() || packages.array().size() != receipt.items().size()) {
            return true;
        }
        for (int index = 0; index < receipt.items().size(); index++) {
            Json row = packages.array().get(index);
            CleanContract.Step step = receipt.items().get(index);
            if (row == null || !row.isObject()) {
                return true;
            }
            Json name = row.get("package");
            Json bytes = row.get("bytes");
            Json rowUndo = row.get("undoable");
            if (name == null || !name.isString() || !name.string().equals(step.packageName())) {
                return true;
            }
            if (bytes == null || !bytes.isInteger() || bytes.longValue() != step.estimatedBytes()) {
                return true;
            }
            if (rowUndo == null || !rowUndo.isBoolean() || rowUndo.boolValue()) {
                return true;
            }
        }
        return false;
    }

    private static List<Target> visible(String mode, Path ownCache) {
        List<Target> targets = new ArrayList<>();
        if (ownCache != null) {
            targets.add(new Target(OWN, measure(ownCache), ownCache, true));
        }
        if (!"enhanced".equals(mode)) {
            return targets;
        }
        Host current = host;
        if (current == null || !current.shizukuReady()) {
            throw new FileFailure("需要增强模式");
        }
        for (Extra extra : current.extras()) {
            if (extra == null || extra.packageName == null || !PACKAGE.matcher(extra.packageName).matches()) {
                continue;
            }
            if (OWN.equals(extra.packageName) || extra.bytes < 0) {
                continue;
            }
            targets.add(new Target(extra.packageName, extra.bytes, null, false));
        }
        return targets;
    }

    private static Json body(String mode, List<Target> targets) {
        Json packages = Json.arr();
        long bytes = 0;
        for (Target target : targets) {
            bytes += target.bytes;
            packages.add(Json.obj()
                    .put("package", target.packageName)
                    .put("bytes", target.bytes)
                    .put("own", target.own)
                    .put("undoable", false)
                    .put("impact", target.own
                            ? "只清本应用缓存，不能恢复，也不读取里面的文件"
                            : "经 Shizuku 只清这个应用的缓存，不能恢复，也不读取里面的文件"));
        }
        Host current = host;
        return Json.obj()
                .put("mode", mode)
                .put("shizuku", current != null && current.shizukuReady())
                .put("undoable", false)
                .put("bytes", bytes)
                .put("packages", packages)
                .put("impact", "只会清理列出的应用缓存。不读取缓存内容，不能恢复，也没有一键全清。");
    }

    private static Json project(String mode, List<Target> chosen, String id) {
        long cleared = 0;
        for (Target target : chosen) {
            cleared += target.bytes;
        }
        return body(mode, chosen).put("action", "execute").put("id", id).put("bytes", cleared);
    }

    private static void projectReceipt(Json result) {
        String id = result.get("id").string();
        Path dir = receiptDir;
        if (dir == null) {
            throw new FileFailure("已执行，兼容回执待补 " + id);
        }
        try {
            Files.createDirectories(dir);
            Path file = dir.resolve(id + ".json");
            if (Files.exists(file)) {
                return;
            }
            Path temp = dir.resolve(id + ".tmp");
            Files.writeString(temp, result.emit(), StandardCharsets.UTF_8);
            try {
                Files.move(temp, file);
            } catch (FileAlreadyExistsException exists) {
                Files.deleteIfExists(temp);
            }
        } catch (IOException error) {
            throw new FileFailure("已执行，兼容回执待补 " + id);
        }
    }

    private static void clearOwn(Path cache) {
        if (cache == null || !Files.isDirectory(cache, LinkOption.NOFOLLOW_LINKS) || Files.isSymbolicLink(cache)) {
            throw new FileFailure("没有本应用缓存目录");
        }
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(cache)) {
            for (Path child : stream) {
                deleteChild(child);
            }
        } catch (IOException error) {
            throw new FileFailure("清缓存失败");
        }
    }

    private static void deleteChild(Path path) throws IOException {
        if (Files.isSymbolicLink(path)) {
            Files.deleteIfExists(path);
            return;
        }
        if (Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS)) {
            try (DirectoryStream<Path> stream = Files.newDirectoryStream(path)) {
                for (Path child : stream) {
                    deleteChild(child);
                }
            }
        }
        Files.deleteIfExists(path);
    }

    private static long measure(Path cache) {
        if (cache == null || !Files.isDirectory(cache, LinkOption.NOFOLLOW_LINKS) || Files.isSymbolicLink(cache)) {
            return 0;
        }
        long[] total = new long[1];
        measure(cache, total);
        return total[0];
    }

    private static void measure(Path dir, long[] total) {
        try (DirectoryStream<Path> stream = Files.newDirectoryStream(dir)) {
            for (Path child : stream) {
                if (Files.isSymbolicLink(child)) {
                    continue;
                }
                if (Files.isDirectory(child, LinkOption.NOFOLLOW_LINKS)) {
                    measure(child, total);
                } else if (Files.isRegularFile(child, LinkOption.NOFOLLOW_LINKS)) {
                    total[0] += Files.size(child);
                }
            }
        } catch (IOException error) {
            throw new FileFailure("读不了缓存大小");
        }
    }

    private static String newId() {
        byte[] raw = new byte[16];
        new SecureRandom().nextBytes(raw);
        return FileOps.toHex(raw).toLowerCase(Locale.ROOT);
    }

    private static CleanBatch writer() {
        Path root = receiptDir;
        if (root == null) {
            throw new FileFailure("清缓存失败");
        }
        Path dir = root.resolve("v2").resolve(scopeHex());
        synchronized (WRITER) {
            if (batch != null && dir.equals(storeDir)) {
                return batch;
            }
            closeWriterLocked();
            try {
                store = new CleanStore(dir);
            } catch (CleanStore.Busy busy) {
                throw new BatchFault("busy", null, "已有写入器");
            } catch (IOException error) {
                throw new FileFailure("清缓存失败");
            }
            storeDir = dir;
            batch = new CleanBatch(CONTRACT_HOST, CLOCK, store, StorageClean::newId, null);
            return batch;
        }
    }

    private static void closeWriterLocked() {
        CleanStore current = store;
        store = null;
        batch = null;
        storeDir = null;
        if (current != null) {
            try {
                current.close();
            } catch (IOException ignored) {
                // 锁释放失败时下一次打开会得到 busy，不在这里另起写入器。
            }
        }
    }

    private static String scopeHex() {
        try {
            byte[] raw = MessageDigest.getInstance("SHA-256").digest("local".getBytes(StandardCharsets.UTF_8));
            return FileOps.toHex(raw).toLowerCase(Locale.ROOT);
        } catch (NoSuchAlgorithmException error) {
            throw new FileFailure("清缓存失败");
        }
    }

    private static Json accepted(CleanContract.Reply reply) {
        if (reply instanceof CleanContract.Offered offered) {
            return previewJson(offered.preview());
        }
        if (reply instanceof CleanContract.Report report) {
            return receiptJson(report.receipt());
        }
        if (reply instanceof CleanContract.Refused refused) {
            throw fault(refused.failure());
        }
        throw new BatchFault("invalid", null, "结果无法读取");
    }

    private static Json previewJson(CleanContract.Preview preview) {
        Json targets = Json.arr();
        for (CleanContract.Target target : preview.targets()) {
            targets.add(Json.obj()
                    .put("package", target.packageName())
                    .put("estimatedBytes", target.estimatedBytes())
                    .put("own", target.own()));
        }
        return Json.obj()
                .put("v", 2)
                .put("state", "preview")
                .put("mode", CleanStore.wire(preview.mode()))
                .put("previewId", preview.previewId())
                .put("batchId", preview.batchId())
                .put("expiresAtMs", preview.expiresAtMs())
                .put("undoable", false)
                .put("targets", targets);
    }

    private static Json receiptJson(CleanContract.Receipt receipt) {
        Json items = Json.arr();
        for (CleanContract.Step step : receipt.items()) {
            Json item = Json.obj()
                    .put("package", step.packageName())
                    .put("estimatedBytes", step.estimatedBytes())
                    .put("state", CleanStore.wire(step.state()));
            if (step.code() != null) {
                item.put("code", CleanStore.wire(step.code()));
            }
            items.add(item);
        }
        return Json.obj()
                .put("v", receipt.schema())
                .put("state", CleanStore.wire(receipt.state()))
                .put("mode", CleanStore.wire(receipt.mode()))
                .put("batchId", receipt.batchId())
                .put("revision", receipt.revision())
                .put("updatedAtMs", receipt.updatedAtMs())
                .put("items", items);
    }

    private static BatchFault fault(CleanContract.Rejection rejection) {
        String id = rejection.batchId();
        if (!CleanStore.idOk(id)) {
            id = null;
        }
        return new BatchFault(CleanStore.wire(rejection.code()), id, rejection.message());
    }

    private static FileFailure v1Refusal(CleanContract.Reply reply) {
        if (reply instanceof CleanContract.Refused refused) {
            String message = refused.failure().message();
            String id = refused.failure().batchId();
            if (CleanStore.idOk(id) && !message.contains(id)) {
                message = message + " " + id;
            }
            return new FileFailure(message);
        }
        return new FileFailure("清理没有完成");
    }

    private static boolean fits(List<String> packages, String mode) {
        Json items = Json.arr();
        for (String name : packages) {
            items.add(Json.obj()
                    .put("package", name)
                    .put("estimatedBytes", Long.MAX_VALUE)
                    .put("state", "unknown")
                    .put("code", "execution_failed"));
        }
        Json receipt = Json.obj()
                .put("v", 2)
                .put("state", "unknown")
                .put("mode", mode)
                .put("batchId", "00000000000000000000000000000000")
                .put("revision", Long.MAX_VALUE)
                .put("updatedAtMs", Long.MAX_VALUE)
                .put("items", items);
        return room(receipt);
    }

    private static boolean room(Json payload) {
        int length = McpProtocol.toolOk(payload).emit().getBytes(StandardCharsets.UTF_8).length;
        if (length < 0 || length > dev.phonestation.link.LinkReceipts.BODY_LIMIT) {
            return false;
        }
        return GalleryWire.framed(length) <= dev.phonestation.link.LinkFlow.MAX_MESSAGE;
    }

    private static CleanContract.Mode modeOf(String mode) {
        return "enhanced".equals(mode) ? CleanContract.Mode.ENHANCED : CleanContract.Mode.STANDARD;
    }

    private static Parsed parse(Json args) {
        if (args == null || !args.isObject()) {
            throw new BatchFault("invalid", null, "请求字段无效");
        }
        String action = text(args, "action");
        if (!"preview".equals(action) && !"execute".equals(action) && !"status".equals(action)) {
            throw new BatchFault("invalid", null, "action 无效");
        }
        if ("preview".equals(action)) {
            only(args, "action", "v", "mode");
        } else if ("status".equals(action)) {
            only(args, "action", "v", "batchId");
        } else {
            only(args, "action", "v", "mode", "confirm", "previewId", "batchId", "packages");
        }
        version(args);
        if ("status".equals(action)) {
            return new Parsed(action, null, null, id(args, "batchId"), List.of());
        }
        String mode = text(args, "mode");
        if (!"standard".equals(mode) && !"enhanced".equals(mode)) {
            throw new BatchFault("invalid", null, "模式无效");
        }
        if ("preview".equals(action)) {
            return new Parsed(action, mode, null, null, List.of());
        }
        Json confirm = args.get("confirm");
        if (confirm == null || !confirm.isBoolean() || !confirm.boolValue()) {
            throw new BatchFault("invalid", null, "需要确认");
        }
        String previewId = id(args, "previewId");
        String batchId = id(args, "batchId");
        Json listed = args.get("packages");
        if (listed == null || !listed.isArray()) {
            throw new BatchFault("invalid", batchId, "选择数量无效");
        }
        List<String> packages = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        for (Json item : listed.array()) {
            if (item == null || !item.isString() || !PACKAGE.matcher(item.string()).matches() || !seen.add(item.string())) {
                throw new BatchFault("invalid", batchId, "包名重复或无效");
            }
            packages.add(item.string());
        }
        if (packages.isEmpty() || packages.size() > 64) {
            throw new BatchFault("invalid", batchId, "选择数量无效");
        }
        return new Parsed(action, mode, previewId, batchId, List.copyOf(packages));
    }

    private static void only(Json args, String... allowed) {
        Set<String> names = new HashSet<>();
        for (String name : allowed) {
            names.add(name);
        }
        for (String key : args.keys()) {
            if (!names.contains(key)) {
                throw new BatchFault("invalid", null, "请求字段无效");
            }
            Json value = args.get(key);
            if (value == null || value.isNull()) {
                throw new BatchFault("invalid", null, "请求字段无效");
            }
        }
    }

    private static void version(Json args) {
        Json value = args.get("v");
        if (value == null || !value.isInteger() || value.longValue() != 2) {
            throw new BatchFault("invalid", null, "版本无效");
        }
    }

    private static String text(Json args, String key) {
        Json value = args.get(key);
        if (value == null || !value.isString() || value.string().isEmpty()) {
            throw new BatchFault("invalid", null, "请求字段无效");
        }
        return value.string();
    }

    private static String id(Json args, String key) {
        String value = text(args, key);
        if (!CleanStore.idOk(value)) {
            throw new BatchFault("invalid", null, "编号无效");
        }
        return value;
    }

    private static final class Parsed {
        private final String action;
        private final String mode;
        private final String previewId;
        private final String batchId;
        private final List<String> packages;

        private Parsed(String action, String mode, String previewId, String batchId, List<String> packages) {
            this.action = action;
            this.mode = mode;
            this.previewId = previewId;
            this.batchId = batchId;
            this.packages = packages;
        }
    }

    private static final class Target {
        private final String packageName;
        private final long bytes;
        private final Path cacheDir;
        private final boolean own;

        private Target(String packageName, long bytes, Path cacheDir, boolean own) {
            this.packageName = packageName;
            this.bytes = bytes;
            this.cacheDir = cacheDir;
            this.own = own;
        }
    }
}
