package dev.phonestation;

import java.nio.file.Files;
import java.nio.file.Path;

final class McpProtocolTest {
    public static void main(String[] args) throws Exception {
        Path home = Files.createTempDirectory("mcp-protocol");
        FileOps files = new FileOps(home);
        for (String malformed : new String[] {
                "{}", "null", "1", "[]", "{\"id\":1,\"method\":\"ping\"}",
                "{\"jsonrpc\":\"1.0\",\"id\":1,\"method\":\"ping\"}",
                "{\"jsonrpc\":\"2.0\",\"id\":null,\"method\":\"ping\"}",
                "{\"jsonrpc\":\"2.0\",\"id\":true,\"method\":\"ping\"}",
                "{\"jsonrpc\":\"2.0\",\"id\":{},\"method\":\"ping\"}",
                "{\"jsonrpc\":\"2.0\",\"id\":1.5,\"method\":\"ping\"}",
                "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":7}",
                "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{},\"error\":{}}"}) {
            expect(reply(files, malformed).body.contains("-32600"));
        }
        expect(reply(files, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\",\"params\":null}").body.contains("-32602"));
        expect(reply(files, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\",\"params\":[]}").body.contains("-32602"));
        expect(reply(files, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\",\"method\":\"tools/call\"}").body.contains("-32700"));
        String ping = "{\"jsonrpc\":\"2.0\",\"id\":\"read\",\"method\":\"ping\"}";
        String notification = "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}";
        Json batch = Json.parse(reply(files, "[" + ping + "," + notification + ",null]").body);
        expect(batch.array().size() == 2);
        expect(batch.array().get(0).get("id").string().equals("read"));
        expect(batch.array().get(1).get("error").get("code").longValue() == -32600);
        expect(reply(files, "[" + notification + "," + notification + "]").status == 202);
        expect(reply(files, "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}").status == 202);
        String mutation = "{\"jsonrpc\":\"2.0\",\"id\":\"read\",\"method\":\"tools/call\",\"params\":{\"name\":\"files_write\",\"arguments\":{\"path\":\"bad.txt\",\"text\":\"bad\"}}}";
        expect(reply(files, "[" + ping + "," + mutation + "]").body.contains("-32600"));
        expect(reply(files, "[" + ping.replace("\"read\"", "0") + "," + ping.replace("\"read\"", "-0") + "]").body.contains("-32600"));
        expect(!Files.exists(home.resolve("bad.txt")));
        expect(reply(files, mutation.replace("\"id\":\"read\"", "\"id\":null")).body.contains("-32600"));
        expect(!Files.exists(home.resolve("bad.txt")));
        expect(reply(files, mutation.replace("\"id\":\"read\",", "")).status == 202);
        expect(!Files.exists(home.resolve("bad.txt")));
        String unknown = reply(files, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"station_missing\",\"arguments\":{}}}").body;
        expect(unknown.contains("\"code\":-32001") && unknown.contains("\"code\":\"unknown_tool\""));
        expect(!unknown.contains("-32602"));
        Json listed = Json.parse(reply(files, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}").body);
        Json listResult = listed.get("result");
        expect("complete".equals(listResult.get("resultType").string()));
        expect(listResult.get("ttlMs").longValue() == 300000);
        expect("private".equals(listResult.get("cacheScope").string()));
        expect(listResult.get("tools").array().size() == 25);
        for (Json tool : listResult.get("tools").array()) {
            String name = tool.get("name").string();
            expect(!name.startsWith("station_"));
            expect(FeaturePolicy.known(McpCatalog.gate(name)));
        }
        Json discovered = Json.parse(reply(files, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"server/discover\"}").body).get("result");
        expect(discovered.get("supportedVersions").array().size() == 2);
        expect(discovered.get("ttlMs").longValue() == 3600000);
        String renamed = reply(files, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"files_stat\",\"arguments\":{\"path\":\"missing.txt\"}}}").body;
        expect(!renamed.contains("unknown_tool"));
        String retired = reply(files, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"station_file_stat\",\"arguments\":{\"path\":\"missing.txt\"}}}").body;
        expect(retired.contains("\"code\":\"unknown_tool\""));
        expect(FeaturePolicy.known("station_event_wait"));
        expect(!FeaturePolicy.known("station_missing"));
        expect(reply(files, "[" + (ping + ",").repeat(64) + ping + "]").body.contains("-32600"));
        byte[] pingBody = LinkTools.exec("meta.ping", new byte[0], files, null, "test");
        expect("{}".equals(new String(pingBody, java.nio.charset.StandardCharsets.UTF_8)));
        String plain = new String(LinkTools.exec("no.such", new byte[0], files, null, "test"), java.nio.charset.StandardCharsets.UTF_8);
        expect(plain.contains("没有这个方法") && !plain.contains("badReply"));
        Json structured = McpProtocol.toolError("没有这个文件");
        expect(structured.get("isError").boolValue());
        expect(structured.get("content").array().get(0).get("text").string().contains("\"error\":\"没有这个文件\""));
        byte[] emptyInstall = OperationEnvelope.admit("install.run", new byte[0]);
        expect(new String(emptyInstall, java.nio.charset.StandardCharsets.UTF_8).contains("badReply"));
        byte[] items = "{\"items\":[]}".getBytes(java.nio.charset.StandardCharsets.UTF_8);
        expect(java.util.Arrays.equals(items, OperationEnvelope.admit("trash.list", items)));
        trashVersionSplit(files);
        deleteTree(files.home().resolve(".phonestation-trash"));
        Files.delete(home);
        System.out.println("McpProtocolTest ok");
    }

    /** trash_put checks a version only when one was sent, then moves in a separate call. */
    private static void trashVersionSplit(FileOps files) throws Exception {
        files.writeText("omit.txt", "body", null);
        String omitted = reply(files, call("trash_put", Json.obj().put("path", "omit.txt"))).body;
        expect(!omitted.contains("\"isError\":true"), "omitted version still trashes");
        Json omittedPayload = Json.parse(Json.parse(omitted).get("result").get("content").array().get(0).get("text").string());
        expect(!omittedPayload.get("id").string().isEmpty(), "omitted version returns an id");
        expect(!Files.exists(files.home().resolve("omit.txt")), "omitted version removed the file");

        files.writeText("stay.txt", "body", null);
        String statBody = reply(files, call("files_stat", Json.obj().put("path", "stay.txt"))).body;
        Json stat = Json.parse(Json.parse(statBody).get("result").get("content").array().get(0).get("text").string());
        String rejected = reply(files, call("trash_put", Json.obj().put("path", "stay.txt").put("targetVersion", stat.get("targetVersion").string() + "-stale"))).body;
        expect(rejected.contains("\"isError\":true") && rejected.contains("文件已变化"), "stale version rejected");
        expect(Files.exists(files.home().resolve("stay.txt")), "stale version keeps the file");

        Json direct = files.trashPut("stay.txt");
        expect(!direct.get("id").string().isEmpty(), "trashPut itself has no version parameter");
        expect(!Files.exists(files.home().resolve("stay.txt")), "direct trash removed the file");
    }

    private static void deleteTree(Path root) throws Exception {
        if (!Files.exists(root)) { return; }
        try (java.util.stream.Stream<Path> walk = Files.walk(root)) {
            walk.sorted(java.util.Comparator.reverseOrder()).forEach(path -> {
                try { Files.deleteIfExists(path); } catch (Exception ignored) {}
            });
        }
    }

    private static String call(String name, Json arguments) {
        return Json.obj()
                .put("jsonrpc", "2.0")
                .put("id", "g07")
                .put("method", "tools/call")
                .put("params", Json.obj().put("name", name).put("arguments", arguments))
                .emit();
    }

    private static String envelope(String http) {
        return Json.parse(http).get("result").emit();
    }

    private static String envelope(byte[] body) {
        return Json.parse(new String(body, java.nio.charset.StandardCharsets.UTF_8)).emit();
    }

    private static McpProtocol.Reply reply(FileOps files, String body) {
        return reply(files, body, null);
    }

    private static McpProtocol.Reply reply(FileOps files, String body, StationHost host) {
        return McpProtocol.handle(body, "Bearer token", "token", files, host, "test");
    }
    private static void expect(boolean value) { if (!value) { throw new AssertionError(); } }
    private static void expect(boolean value, String message) { if (!value) { throw new AssertionError(message); } }
}
