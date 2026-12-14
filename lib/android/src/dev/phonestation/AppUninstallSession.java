package dev.phonestation;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;

/**
 * 在 shell 进程里卸一个普通应用。
 * 先执行 {@code pm uninstall --user 0}，不保留数据。
 * 命令没卸掉且系统确认还在时，大约 4 秒内点「卸载」「确定」或 Uninstall。点不到就停。
 */
final class AppUninstallSession {
    static final String DUMP = "/data/local/tmp/phonestation-uninstall-ui.xml";
    private static final Pattern PACKAGE = Pattern.compile("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)*");
    private static final long COMMAND_MS = 20_000;
    private static final int COMMAND_TEXT = 4096;
    private static final int DUMP_TEXT = 4_000_000;

    private AppUninstallSession() {}

    static Json run(String packageName) {
        if (packageName == null || !PACKAGE.matcher(packageName).matches()) {
            return Json.obj().put("error", "应用名无效");
        }
        Device device = new Device(packageName);
        try {
            return AppUninstallScript.run(device).json();
        } catch (RuntimeException error) {
            String message = error.getMessage();
            return Json.obj().put("error", message == null || message.isEmpty() ? "没有卸掉。" : message);
        } finally {
            device.finish();
            commandOutput("rm -f " + DUMP, 8_000);
        }
    }

    /** {@code pm uninstall} 打出单独一行 Success 才算命令自己卸掉。Unsuccessful 不算。 */
    static boolean successText(String text) {
        if (text == null) {
            return false;
        }
        for (String line : text.split("\\R")) {
            if ("Success".equals(line.trim())) {
                return true;
            }
        }
        return false;
    }

    /**
     * {@code pm path} 没有打出 package:、也没有报错、并且已经结束时，包不在。
     * 超时或报错不能当成已卸载，否则确认窗还在也会被误报。
     */
    static boolean missingPackage(int code, String text) {
        if (code < 0) {
            return false;
        }
        String body = text == null ? "" : text;
        if (body.contains("package:")) {
            return false;
        }
        if (failed(body)) {
            return false;
        }
        return body.trim().isEmpty();
    }

    private static final class Device implements AppUninstallScript.Actions {
        private final String packageName;
        private final StringBuilder output = new StringBuilder();
        private final AtomicLong group = new AtomicLong(-1);
        private Process uninstall;
        private UninstallConfirm.Bounds bounds;
        private boolean sawDialog;
        private long started;

        Device(String packageName) {
            this.packageName = packageName;
        }

        @Override public boolean shell() {
            return true;
        }

        @Override public void requestSystem() {}

        @Override public boolean command() {
            started = System.currentTimeMillis();
            uninstall = start();
            long lookUntil = started + AppPinWait.LIMIT_MS;
            while (System.currentTimeMillis() < lookUntil && alive()) {
                if (succeeded()) {
                    return true;
                }
                bounds = UninstallConfirm.find(dump());
                if (bounds != null) {
                    sawDialog = true;
                    return false;
                }
                if (packageGone()) {
                    return true;
                }
                sleep(200);
            }
            if (succeeded() || packageGone()) {
                return true;
            }
            if (!alive()) {
                return packageGone();
            }
            bounds = UninstallConfirm.find(dump());
            if (bounds != null) {
                sawDialog = true;
                return false;
            }
            long waitUntil = started + COMMAND_MS;
            while (alive() && System.currentTimeMillis() < waitUntil) {
                sleep(Math.min(400, Math.max(0, waitUntil - System.currentTimeMillis())));
                bounds = UninstallConfirm.find(dump());
                if (bounds != null) {
                    sawDialog = true;
                    return false;
                }
                if (succeeded() || packageGone()) {
                    return true;
                }
            }
            return succeeded() || packageGone();
        }

        @Override public boolean click() {
            long end = System.currentTimeMillis() + AppPinWait.LIMIT_MS;
            while (true) {
                if (bounds == null) {
                    bounds = UninstallConfirm.find(dump());
                }
                if (bounds != null) {
                    sawDialog = true;
                    Output tap = commandOutput("input tap " + bounds.centerX() + " " + bounds.centerY(), 8_000);
                    bounds = null;
                    return tap.code == 0 && !failed(tap.text);
                }
                if (System.currentTimeMillis() >= end || !alive()) {
                    return false;
                }
                sleep(Math.min(400, Math.max(0, end - System.currentTimeMillis())));
            }
        }

        @Override public boolean removed() {
            long end = System.currentTimeMillis() + AppPinWait.LIMIT_MS;
            while (System.currentTimeMillis() <= end) {
                if (succeeded() || packageGone()) {
                    return true;
                }
                if (!alive()) {
                    return succeeded() || packageGone();
                }
                sleep(200);
            }
            return succeeded() || packageGone();
        }

        @Override public boolean waiting() {
            if (bounds != null) {
                return true;
            }
            String xml = dump();
            bounds = UninstallConfirm.find(xml);
            if (bounds != null) {
                sawDialog = true;
                return true;
            }
            return sawDialog && UninstallConfirm.present(xml);
        }

        void finish() {
            // 确认窗还在时留下 pm，用户点掉之后卸载还能完成。没看到窗才结束这一组进程。
            if (uninstall != null && !sawDialog) {
                end(uninstall, group.get());
            }
        }

        private Process start() {
            try {
                Process process = leader("pm uninstall --user 0 " + packageName);
                Thread drain = new Thread(() -> collect(process.getInputStream(), output, group, COMMAND_TEXT),
                        "station-uninstall");
                drain.setDaemon(true);
                drain.start();
                return process;
            } catch (IOException error) {
                throw new FileFailure("无法启动卸载命令");
            }
        }

        private boolean succeeded() {
            String text;
            synchronized (output) {
                text = output.toString();
            }
            return successText(text);
        }

        private boolean packageGone() {
            if (succeeded()) {
                return true;
            }
            Output path = commandOutput("pm path --user 0 " + packageName, 2_000);
            return missingPackage(path.code, path.text);
        }

        private boolean alive() {
            return uninstall != null && uninstall.isAlive();
        }
    }

    private static String dump() {
        commandOutput("rm -f " + DUMP, 8_000);
        commandOutput("uiautomator dump " + DUMP, 12_000);
        ByteArrayOutputStream raw = new ByteArrayOutputStream();
        for (int index = 0; index < 60 && raw.size() < 2_000_000; index++) {
            Output encoded = commandOutput(
                    "dd if=" + DUMP + " bs=36000 skip=" + index + " count=1 2>/dev/null | base64", 8_000);
            byte[] part;
            try {
                part = Base64.getMimeDecoder().decode(encoded.text.replaceAll("\\s", ""));
            } catch (IllegalArgumentException invalid) {
                return "";
            }
            if (part.length == 0) {
                break;
            }
            raw.write(part, 0, part.length);
            if (part.length < 36000) {
                break;
            }
        }
        return new String(raw.toByteArray(), StandardCharsets.UTF_8);
    }

    private static Process leader(String command) throws IOException {
        // setsid 让这条命令单独成组。超时后按组结束，避免只杀掉 sh、留下还占着包管理器的 pm。
        return new ProcessBuilder("/system/bin/setsid", "/system/bin/sh", "-c",
                "printf '%s\\n' \"$$\"; exec /system/bin/sh -c \"$0\"", command)
                .redirectErrorStream(true).start();
    }

    private static Output commandOutput(String command, int timeoutMs) {
        final Process process;
        try {
            process = leader(command);
        } catch (IOException error) {
            return new Output(-1, "");
        }
        AtomicLong leader = new AtomicLong(-1);
        StringBuilder text = new StringBuilder();
        Thread drain = new Thread(() -> collect(process.getInputStream(), text, leader, DUMP_TEXT),
                "station-uninstall-cmd");
        drain.setDaemon(true);
        drain.start();
        try {
            boolean finished = process.waitFor(timeoutMs, TimeUnit.MILLISECONDS);
            if (!finished || process.isAlive()) {
                drain.join(300);
                end(process, leader.get());
                drain.join(1_000);
                return new Output(-1, text.toString());
            }
            drain.join(1_000);
            return new Output(process.exitValue(), text.toString());
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            end(process, leader.get());
            return new Output(-1, "");
        }
    }

    private static void collect(InputStream in, StringBuilder output, AtomicLong leader, int limit) {
        byte[] buffer = new byte[1024];
        ByteArrayOutputStream pending = new ByteArrayOutputStream();
        boolean headed = false;
        try {
            int count;
            while ((count = in.read(buffer)) >= 0) {
                int offset = 0;
                if (!headed) {
                    int split = -1;
                    for (int i = 0; i < count; i++) {
                        if (buffer[i] == '\n') {
                            split = i;
                            break;
                        }
                    }
                    if (split < 0) {
                        pending.write(buffer, 0, count);
                        continue;
                    }
                    pending.write(buffer, 0, split);
                    leader.set(pid(pending.toString(StandardCharsets.UTF_8)));
                    headed = true;
                    offset = split + 1;
                }
                if (offset >= count) {
                    continue;
                }
                synchronized (output) {
                    if (output.length() >= limit) {
                        continue;
                    }
                    int take = Math.min(limit - output.length(), count - offset);
                    output.append(new String(buffer, offset, take, StandardCharsets.UTF_8));
                }
            }
        } catch (IOException ignored) {}
    }

    private static long pid(String text) {
        try {
            long value = Long.parseLong(text.trim());
            return value > 1 ? value : -1;
        } catch (NumberFormatException invalid) {
            return -1;
        }
    }

    private static void end(Process process, long group) {
        kill(group);
        process.destroyForcibly();
    }

    private static void kill(long group) {
        if (group <= 1) {
            return;
        }
        try {
            Process killer = new ProcessBuilder("/system/bin/kill", "-9", "-" + group).start();
            killer.waitFor(1, TimeUnit.SECONDS);
            killer.destroyForcibly();
        } catch (IOException ignored) {
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
        }
    }

    private static void sleep(long ms) {
        AppPinWait.system().sleep(ms);
    }

    private static boolean failed(String output) {
        String body = output == null ? "" : output;
        return body.contains("Exception") || body.contains("Permission Denial") || body.contains("Error")
                || body.contains("denied") || body.contains("失败");
    }

    private static final class Output {
        final int code;
        final String text;

        Output(int code, String text) {
            this.code = code;
            this.text = text == null ? "" : text;
        }
    }
}
