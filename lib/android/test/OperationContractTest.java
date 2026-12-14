package dev.phonestation;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;

/** 三端共用同一份操作夹具。预期来自文件，不在这里再抄一份真值表。 */
final class OperationContractTest {
    private static final String[] REQUIRED = {
            "clean-interrupt-two", "clean-duplicate-packages", "clean-old-receipt",
            "install-exit-zero", "install-exit-nonzero", "install-empty", "install-null-timeout",
            "install-zero-timeout", "install-bool-exit", "tool-error-unsupported",
            "rpc-error-unsupported", "move-trash-lost", "unknown-response-code",
            "gallery-version-rejected", "audit-c-control-deadline", "malformed-reply"
    };
    private static final String[] KEYS = {
            "id", "tool", "inputText", "replyText", "phase", "expectedLayer",
            "expectedState", "expectedCode", "expectedDispatches"
    };

    public static void main(String[] args) throws Exception {
        Path root = Path.of(System.getenv().getOrDefault("PHONE_TEST_ROOT", "")).toAbsolutePath();
        if (System.getenv("PHONE_TEST_ROOT") == null || System.getenv("PHONE_TEST_ROOT").isEmpty()) {
            root = Path.of("").toAbsolutePath();
        }
        Path file = root.resolve("lib/android/testdata/operation-contract.json");
        String text = Files.readString(file);
        expect(text.getBytes(StandardCharsets.UTF_8).length == Files.size(file), "fixture bytes");
        Json document = Json.parse(text);
        expect(document.keys().equals(set("schema", "cases")), "root keys");
        expect(document.get("schema").isInteger() && document.get("schema").longValue() == 1, "schema");
        Set<String> seen = new HashSet<>();
        for (Json item : document.get("cases").array()) {
            expect(item.keys().equals(set(KEYS)), "case keys " + item.get("id").string());
            String id = item.get("id").string();
            expect(seen.add(id), "duplicate " + id);
            String reply = item.get("replyText").isNull() ? null : item.get("replyText").string();
            OperationEnvelope.Verdict verdict = OperationEnvelope.classify(
                    item.get("tool").string(), item.get("phase").string(), item.get("inputText").string(), reply);
            expect(same(verdict.layer, item.get("expectedLayer")), id + " layer " + verdict.layer);
            expect(verdict.state.equals(item.get("expectedState").string()), id + " state " + verdict.state);
            expect(same(verdict.code, item.get("expectedCode")), id + " code " + verdict.code);
            expect(verdict.dispatches == item.get("expectedDispatches").longValue(), id + " dispatches " + verdict.dispatches);
            int rawBytes = reply == null ? 0 : reply.getBytes(StandardCharsets.UTF_8).length;
            expect(verdict.bytes == rawBytes, id + " bytes");
            if (!"completed".equals(item.get("expectedState").string())) {
                expect(!verdict.completed(), id + " must not succeed");
            }
        }
        expect(seen.equals(set(REQUIRED)), "id set");
        OperationEnvelope.Verdict plain = OperationEnvelope.classify("storage_clean", "replied", "{}",
                "{\"content\":[{\"type\":\"text\",\"text\":\"没有这个文件\"}],\"isError\":true}");
        expect("tool".equals(plain.layer) && "rejected".equals(plain.state) && plain.code == null, "plain layer");
        expect("没有这个文件".equals(plain.message) && !plain.completed(), "plain text");
        OperationEnvelope.Verdict missingText = OperationEnvelope.classify("app_install", "replied", "{}",
                "{\"content\":[],\"isError\":true}");
        expect("badReply".equals(missingText.code) && !missingText.completed(), "no text");
        OperationEnvelope.Verdict broken = OperationEnvelope.classify("app_install", "replied", "{}", "{");
        expect("badReply".equals(broken.code) && !broken.completed(), "bad json");
        OperationEnvelope.Verdict albums = OperationEnvelope.classify("media_albums", "replied", "{}", "{\"albums\":[]}");
        expect(albums.completed() && albums.code == null, "empty album list");
        OperationEnvelope.Verdict ping = OperationEnvelope.classify("meta.ping", "replied", "{}", "{}");
        expect(ping.completed() && ping.code == null, "legal ping");
        OperationEnvelope.Verdict decimal = OperationEnvelope.classify("app_install", "replied", "{}", "{\"exitCode\":0.0,\"timedOut\":false}");
        expect("badReply".equals(decimal.code) && !decimal.completed(), "decimal exit");
        OperationEnvelope.Verdict exponent = OperationEnvelope.classify("app_install", "replied", "{}", "{\"exitCode\":1e1,\"timedOut\":false}");
        expect("badReply".equals(exponent.code) && !exponent.completed(), "exponent exit");
        OperationEnvelope.Verdict quoted = OperationEnvelope.classify("app_install", "replied", "{}", "{\"exitCode\":\"0\",\"timedOut\":false}");
        expect("badReply".equals(quoted.code) && !quoted.completed(), "string exit");
        OperationEnvelope.Verdict tail = OperationEnvelope.classify("app_install", "replied", "{}", "{\"exitCode\":0,\"timedOut\":false} ");
        expect(tail.completed(), "trailing space is still one value");
        OperationEnvelope.Verdict junk = OperationEnvelope.classify("app_install", "replied", "{}", "{\"exitCode\":0,\"timedOut\":false}x");
        expect("badReply".equals(junk.code) && !junk.completed(), "trailing junk");
        byte[] admitted = OperationEnvelope.admit("install.run", "{}".getBytes(StandardCharsets.UTF_8));
        expect(new String(admitted, StandardCharsets.UTF_8).contains("badReply"), "admit empty install");
        byte[] pingAdmitted = OperationEnvelope.admit("meta.ping", "{}".getBytes(StandardCharsets.UTF_8));
        expect("{}".equals(new String(pingAdmitted, StandardCharsets.UTF_8)), "admit ping");
        System.out.println("OperationContractTest ok");
    }

    private static Set<String> set(String... values) {
        return new HashSet<>(Arrays.asList(values));
    }

    private static boolean same(String actual, Json expected) {
        if (expected == null || expected.isNull()) {
            return actual == null;
        }
        return expected.isString() && expected.string().equals(actual);
    }

    private static void expect(boolean value, String label) {
        if (!value) {
            throw new AssertionError(label);
        }
    }
}
