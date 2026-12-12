package dev.phonestation;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Opens one shared-storage file for the existing share stream. Does not listen. */
public final class SharePull {
    private static volatile FileOps files;
    private static final ExecutorService EXECUTOR = Executors.newSingleThreadExecutor(job -> {
        Thread thread = new Thread(job, "share-pull");
        thread.setDaemon(true);
        return thread;
    });

    private SharePull() {}

    public static void install(FileOps ops) {
        files = ops;
    }

    /** Hands the pull to the share thread so the link read loop can continue. */
    public static void execute(Runnable job) {
        EXECUTOR.execute(job);
    }

    public static Opened openCall(byte[] params) throws IOException {
        FileOps ops = files;
        if (ops == null) {
            throw new IOException("share");
        }
        return ops.openShare(pathOf(params));
    }

    private static String pathOf(byte[] params) throws IOException {
        if (params == null || params.length == 0) {
            throw new IOException("share");
        }
        Json parsed = Json.parse(new String(params, StandardCharsets.UTF_8));
        if (parsed == null || !parsed.isObject()) {
            throw new IOException("share");
        }
        Json value = parsed.get("path");
        if (value == null || !value.isString()) {
            throw new IOException("share");
        }
        return value.string();
    }

    /** The other side's outbound candidate. An absent address means this side has nothing to dial. */
    public static String addressOf(byte[] params) {
        if (params == null || params.length == 0) {
            return "";
        }
        try {
            Json parsed = Json.parse(new String(params, StandardCharsets.UTF_8));
            if (parsed == null || !parsed.isObject()) {
                return "";
            }
            Json value = parsed.get("address");
            if (value == null || !value.isString()) {
                return "";
            }
            return value.string();
        } catch (RuntimeException ignored) {
            return "";
        }
    }

    public static final class Opened implements AutoCloseable {
        public final InputStream in;
        public final int size;

        Opened(InputStream in, int size) {
            this.in = in;
            this.size = size;
        }

        @Override public void close() throws IOException {
            in.close();
        }
    }
}
