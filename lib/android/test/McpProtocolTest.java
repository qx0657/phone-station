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
        expect(listResult.get("tools").array().size() == 39);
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
        byte[] albums = "{\"albums\":[]}".getBytes(java.nio.charset.StandardCharsets.UTF_8);
        expect(java.util.Arrays.equals(albums, OperationEnvelope.admit("media.albums", albums)));
        expect("{}".equals(new String(OperationEnvelope.admit("meta.ping", new byte[0]), java.nio.charset.StandardCharsets.UTF_8)));
        expect("{}".equals(new String(OperationEnvelope.admit("meta.ping", "{}".getBytes(java.nio.charset.StandardCharsets.UTF_8)), java.nio.charset.StandardCharsets.UTF_8)));
        byte[] badBatch = McpProtocol.invokeTool("storage_batch",
                "{\"action\":\"preview\",\"v\":2,\"mode\":\"standard\",\"extra\":true}".getBytes(java.nio.charset.StandardCharsets.UTF_8),
                files, null);
        Json badEnvelope = Json.parse(new String(badBatch, java.nio.charset.StandardCharsets.UTF_8));
        expect(badEnvelope.get("isError").boolValue(), "batch error flag");
        Json badInner = Json.parse(badEnvelope.get("content").array().get(0).get("text").string());
        expect("invalid".equals(badInner.get("code").string()) && badInner.get("error").string().contains("请求字段无效"), "batch invalid shape");
        byte[] linkBad = LinkTools.exec("storage.batch",
                "{\"action\":\"preview\",\"v\":1,\"mode\":\"standard\"}".getBytes(java.nio.charset.StandardCharsets.UTF_8),
                files, null, "test");
        Json linkEnvelope = Json.parse(new String(linkBad, java.nio.charset.StandardCharsets.UTF_8));
        Json linkInner = Json.parse(linkEnvelope.get("content").array().get(0).get("text").string());
        expect(linkEnvelope.get("isError").boolValue() && "invalid".equals(linkInner.get("code").string())
                && linkInner.get("error").string().contains("版本无效"), "link batch version");
        legacyGalleryFreeze(files, listResult);
        Files.delete(home);
        System.out.println("McpProtocolTest ok");
    }

    /** G01. Old catalog fields and the real tool envelope. No-source must not become an empty album list. */
    private static void legacyGalleryFreeze(FileOps files, Json listResult) {
        Json albumsTool = null;
        Json itemsTool = null;
        for (Json tool : listResult.get("tools").array()) {
            if ("media_albums".equals(tool.get("name").string())) { albumsTool = tool; }
            if ("media_items".equals(tool.get("name").string())) { itemsTool = tool; }
        }
        expect(albumsTool != null && itemsTool != null, "old media tools");
        Json albumProps = albumsTool.get("inputSchema").get("properties");
        expect(albumProps.keys().size() == 1 && albumProps.get("fresh") != null, "albums fields");
        expect(albumsTool.get("inputSchema").get("required") == null, "albums has no new required field");
        expect(albumProps.get("galleryVersion") == null && albumProps.get("snapshot") == null, "albums schema is not v2");
        Json itemProps = itemsTool.get("inputSchema").get("properties");
        expect(itemProps.keys().size() == 5 && itemProps.get("album") != null && itemProps.get("fresh") != null
                && itemProps.get("offset") != null && itemProps.get("limit") != null && itemProps.get("includeAlbums") != null, "items fields");
        expect(itemsTool.get("inputSchema").get("required") == null, "items has no new required field");
        expect(itemProps.get("galleryVersion") == null && itemProps.get("snapshot") == null && itemProps.get("cursor") == null, "items schema is not v2");

        String summary = "{\"albums\":[{\"id\":\"all\",\"name\":\"全部\",\"count\":2,\"bytes\":3096},{\"id\":\"DCIM/Camera\",\"name\":\"相机\",\"count\":2,\"bytes\":3096,\"path\":\"/storage/emulated/0/DCIM/Camera\"}],\"truncated\":false}";
        Json envelope = McpProtocol.toolOk(Json.parse(summary));
        expect(envelope.emit().getBytes(java.nio.charset.StandardCharsets.UTF_8).length == 254, "summary envelope bytes");
        expect(envelope.get("content").array().get(0).get("type").string().equals("text"), "envelope text type");
        Json structured = McpProtocol.toolError("没有这个文件");
        expect(structured.emit().getBytes(java.nio.charset.StandardCharsets.UTF_8).length == 88, "structured error bytes");
        expect(structured.get("isError").boolValue(), "structured error flag");

        MediaLibrary.Library previous = MediaLibrary.library;
        boolean previousWalk = MediaLibrary.directoryWalk;
        long previousClock = MediaLibrary.clockMillis;
        try {
            MediaLibrary.dropSnapshot();
            MediaLibrary.clockMillis = 1_700_000_000_000L;
            MediaLibrary.directoryWalk = false;
            MediaLibrary.library = null;
            String missing = reply(files, "{\"jsonrpc\":\"2.0\",\"id\":\"g01\",\"method\":\"tools/call\",\"params\":{\"name\":\"media_albums\",\"arguments\":{}}}").body;
            expect(missing.contains("系统图库暂时读不出来") && !missing.contains("\"albums\""), "no source does not invent an empty library");
            expect(missing.contains("\"isError\":true"), "no source is an error envelope");

            int[] itemOffset = {-1};
            int[] itemLimit = {-1};
            boolean[] included = {true};
            MediaLibrary.library = new MediaLibrary.Library() {
                @Override public Json albums(java.nio.file.Path ignored) {
                    return Json.parse(summary);
                }
                @Override public Json items(java.nio.file.Path ignored, String album, int offset, int limit) {
                    itemOffset[0] = offset;
                    itemLimit[0] = limit;
                    included[0] = false;
                    return Json.parse("{\"album\":\"all\",\"items\":[],\"count\":0,\"offset\":" + offset + ",\"hasMore\":false,\"truncated\":false}");
                }
            };
            MediaLibrary.dropSnapshot();
            String listed = reply(files, "{\"jsonrpc\":\"2.0\",\"id\":\"g01\",\"method\":\"tools/call\",\"params\":{\"name\":\"media_albums\",\"arguments\":{}}}").body;
            Json listedResult = Json.parse(listed).get("result");
            expect(listedResult.get("isError") == null, "old summary succeeds");
            String text = listedResult.get("content").array().get(0).get("text").string();
            Json parsed = Json.parse(text);
            expect(text.equals(summary), "old summary text");
            expect(parsed.get("galleryVersion") == null && parsed.get("snapshot") == null, "rpc summary is not v2");
            expect(parsed.get("albums").array().get(0).get("id").string().equals("all"), "album order");
            expect(parsed.get("albums").array().get(0).get("count").isInteger(), "count type");
            expect(parsed.get("truncated").boolValue() == false, "truncated type");
            expect(listedResult.emit().getBytes(java.nio.charset.StandardCharsets.UTF_8).length == 254, "rpc envelope bytes");

            String paged = reply(files, "{\"jsonrpc\":\"2.0\",\"id\":\"g01\",\"method\":\"tools/call\",\"params\":{\"name\":\"media_items\",\"arguments\":{}}}").body;
            expect(itemOffset[0] == 0 && itemLimit[0] == MediaLibrary.MAX_ITEMS, "default page arguments");
            Json page = Json.parse(Json.parse(paged).get("result").get("content").array().get(0).get("text").string());
            expect(page.get("albums") == null && page.get("galleryVersion") == null, "default page omits albums and version");
            expect(!included[0], "default includeAlbums is false");
        } finally {
            MediaLibrary.library = previous;
            MediaLibrary.directoryWalk = previousWalk;
            MediaLibrary.clockMillis = previousClock;
            MediaLibrary.dropSnapshot();
        }
    }
    private static McpProtocol.Reply reply(FileOps files, String body) {
        return McpProtocol.handle(body, "Bearer token", "token", files, null, "test");
    }
    private static void expect(boolean value) { if (!value) { throw new AssertionError(); } }
    private static void expect(boolean value, String message) { if (!value) { throw new AssertionError(message); } }
}
