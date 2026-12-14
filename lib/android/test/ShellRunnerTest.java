package dev.phonestation;

import java.nio.charset.StandardCharsets;

final class ShellRunnerTest {
    public static void main(String[] args) throws Exception {
        Json result = run("printf '手机\\n'; printf '错误\\n' >&2; exit 7", 2_000, 1024);
        expect("手机\n", result.get("stdout").string());
        expect("错误\n", result.get("stderr").string());
        expect(7, result.get("exitCode").longValue());
        expect(false, result.get("timedOut").boolValue());
        expect(false, result.get("outputTruncated").boolValue());

        // 两个管道都远超保留上限，仍要排空，否则 waitFor 会被输出阻塞。
        Json large = run("i=0; while [ $i -lt 10000 ]; do printf 'abcdefghij'; printf '0123456789' >&2; i=$((i+1)); done", 5_000, 127);
        int bytes = large.get("stdout").string().getBytes(StandardCharsets.UTF_8).length
                + large.get("stderr").string().getBytes(StandardCharsets.UTF_8).length;
        expect(127, bytes);
        expect(0, large.get("exitCode").longValue());
        expect(true, large.get("outputTruncated").boolValue());
        expect(false, large.get("timedOut").boolValue());

        Json timeout = run("printf '开始'; exec sleep 10", 100, 1024);
        expect(true, timeout.get("timedOut").boolValue());
        expect("开始", timeout.get("stdout").string());
        if (timeout.get("durationMs").longValue() > 3_000) {
            throw new AssertionError("shell timeout did not stop the process promptly");
        }

        Json eof = run("cat; printf 'EOF'", 1_000, 1024);
        expect("EOF", eof.get("stdout").string());
        expect(false, eof.get("timedOut").boolValue());

        reject("", 100, 1);
        reject(" \n ", 100, 1);
        reject("id\0", 100, 1);
        reject("x".repeat(16_385), 100, 1);
        reject("id", 99, 1);
        reject("id", 60_001, 1);
        reject("id", 100, 0);
        reject("id", 100, 65_537);
        shapes();
        System.out.println("ShellRunnerTest ok");
    }

    /** 替身进程锁定退出码、超时和空输出的字段形状，不依赖本机 shell 的退出时机。 */
    private static void shapes() throws Exception {
        Json exited = scripted("42\n", "", 7, false);
        expect(7, exited.get("exitCode").longValue());
        expect(false, exited.get("timedOut").boolValue());
        expect("", exited.get("stdout").string());
        expect("", exited.get("stderr").string());
        expect(false, exited.get("outputTruncated").boolValue());
        expect(false, exited.has("outputIncomplete") && exited.get("outputIncomplete").boolValue());

        Json empty = scripted("42\n", "", 0, false);
        expect(0, empty.get("exitCode").longValue());
        expect(false, empty.get("timedOut").boolValue());
        expect("", empty.get("stdout").string());
        expect("", empty.get("stderr").string());

        Json timed = scripted("42\n开始", "err", 0, true);
        expect(true, timed.get("timedOut").boolValue());
        expect(true, timed.get("exitCode").isNull());
        expect("开始", timed.get("stdout").string());
        expect("err", timed.get("stderr").string());
        if (timed.get("durationMs").longValue() > 3_000) {
            throw new AssertionError("stand-in timeout did not return");
        }
    }

    private static Json scripted(String stdout, String stderr, int code, boolean stayAlive) throws Exception {
        Process process = new ScriptedProcess(stdout, stderr, code, stayAlive);
        return ShellRunner.run(process, new ShellRequest("id", 100, 1024), pid -> { });
    }

    private static final class ScriptedProcess extends Process {
        private final java.io.ByteArrayInputStream stdout;
        private final java.io.ByteArrayInputStream stderr;
        private final java.io.ByteArrayOutputStream stdin = new java.io.ByteArrayOutputStream();
        private final int code;
        private final boolean stayAlive;
        private volatile boolean alive;

        ScriptedProcess(String stdout, String stderr, int code, boolean stayAlive) {
            this.stdout = new java.io.ByteArrayInputStream(stdout.getBytes(StandardCharsets.UTF_8));
            this.stderr = new java.io.ByteArrayInputStream(stderr.getBytes(StandardCharsets.UTF_8));
            this.code = code;
            this.stayAlive = stayAlive;
            this.alive = stayAlive;
        }

        @Override public java.io.OutputStream getOutputStream() { return stdin; }
        @Override public java.io.InputStream getInputStream() { return stdout; }
        @Override public java.io.InputStream getErrorStream() { return stderr; }
        @Override public int waitFor() { return code; }
        @Override public int exitValue() {
            if (alive) {
                throw new IllegalThreadStateException();
            }
            return code;
        }
        @Override public void destroy() {
            if (!stayAlive) {
                alive = false;
            }
        }
        @Override public boolean isAlive() { return alive; }
    }

    private static Json run(String command, int timeout, int bytes) throws Exception {
        ShellRequest request = new ShellRequest(command, timeout, bytes);
        Process process = new ProcessBuilder("/bin/sh", "-c",
                ShellRunner.WRAPPER.replace("/system/bin/sh", "/bin/sh"), "station-shell", command).start();
        return ShellRunner.run(process, request, pid -> {
            process.descendants().forEach(child -> child.destroyForcibly());
            if (process.isAlive()) {
                process.destroyForcibly();
            }
        });
    }

    private static void reject(String command, int timeout, int bytes) {
        try {
            new ShellRequest(command, timeout, bytes);
        } catch (IllegalArgumentException expected) {
            return;
        }
        throw new AssertionError("invalid request accepted");
    }

    private static void expect(String want, String got) {
        if (!want.equals(got)) {
            throw new AssertionError("want [" + want + "] got [" + got + "]");
        }
    }

    private static void expect(long want, long got) {
        if (want != got) {
            throw new AssertionError("want " + want + " got " + got);
        }
    }

    private static void expect(boolean want, boolean got) {
        if (want != got) {
            throw new AssertionError("want " + want + " got " + got);
        }
    }
}
