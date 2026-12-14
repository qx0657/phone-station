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
        galleryChannels(files);
        sharedChannels(files);
        byte[] tooLarge = MediaPages.resultTooLarge();
        expect(tooLarge.length < 512 && new String(tooLarge, java.nio.charset.StandardCharsets.UTF_8).contains("RESULT_TOO_LARGE"), "result too large stays small");
        Files.deleteIfExists(home.resolve("g07.txt"));
        trashVersionSplit(files);
        deleteTree(files.home().resolve(".phonestation-trash"));
        Files.delete(home);
        System.out.println("McpProtocolTest ok");
    }

    /** G01. Old catalog fields and the real tool envelope. The old reader is selected explicitly. */
    private static void legacyGalleryFreeze(FileOps files, Json listResult) {
        Json albumsTool = null;
        Json itemsTool = null;
        for (Json tool : listResult.get("tools").array()) {
            if ("media_albums".equals(tool.get("name").string())) { albumsTool = tool; }
            if ("media_items".equals(tool.get("name").string())) { itemsTool = tool; }
        }
        expect(albumsTool != null && itemsTool != null, "old media tools");
        Json albumProps = albumsTool.get("inputSchema").get("properties");
        expect(albumProps.keys().size() == 2 && albumProps.get("fresh") != null && albumProps.get("galleryVersion") != null, "albums fields");
        expect(albumsTool.get("inputSchema").get("required") == null, "albums has no new required field");
        expect(albumProps.get("snapshot") == null && "integer".equals(albumProps.get("galleryVersion").get("type").string()), "albums version is optional");
        String albumRules = albumProps.get("galleryVersion").get("description").string();
        expect(albumRules.contains("Version 1") && albumRules.contains("Version 2"), "album versions stay exclusive");
        Json itemProps = itemsTool.get("inputSchema").get("properties");
        expect(itemProps.keys().size() == 8 && itemProps.get("album") != null && itemProps.get("fresh") != null
                && itemProps.get("offset") != null && itemProps.get("limit") != null && itemProps.get("includeAlbums") != null
                && itemProps.get("galleryVersion") != null && itemProps.get("snapshot") != null && itemProps.get("cursor") != null, "items fields");
        expect(itemsTool.get("inputSchema").get("required") == null, "items has no new required field");
        expect("integer".equals(itemProps.get("galleryVersion").get("type").string())
                && "string".equals(itemProps.get("snapshot").get("type").string())
                && "string".equals(itemProps.get("cursor").get("type").string()), "items version fields");

        String summary = "{\"albums\":[{\"id\":\"all\",\"name\":\"全部\",\"count\":2,\"bytes\":3096},{\"id\":\"DCIM/Camera\",\"name\":\"相机\",\"count\":2,\"bytes\":3096,\"path\":\"/storage/emulated/0/DCIM/Camera\"}],\"truncated\":false}";
        Json envelope = McpProtocol.toolOk(Json.parse(summary));
        expect(envelope.emit().getBytes(java.nio.charset.StandardCharsets.UTF_8).length == 254, "summary envelope bytes");
        expect(envelope.get("content").array().get(0).get("type").string().equals("text"), "envelope text type");
        Json structured = McpProtocol.toolError("没有这个文件");
        expect(structured.emit().getBytes(java.nio.charset.StandardCharsets.UTF_8).length == 88, "structured error bytes");
        expect(structured.get("isError").boolValue(), "structured error flag");

        MediaLibrary.Library previous = MediaLibrary.library;
        boolean previousWalk = MediaLibrary.directoryWalk;
        GalleryContract.Mode previousMode = MediaLibrary.toolMode;
        long previousClock = MediaLibrary.clockMillis;
        try {
            MediaLibrary.dropSnapshot();
            MediaLibrary.toolMode = GalleryContract.Mode.LEGACY_ONLY;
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
            MediaLibrary.toolMode = previousMode;
            MediaLibrary.clockMillis = previousClock;
            MediaLibrary.dropSnapshot();
        }
    }
    /** HTTP, invokeTool, and the link return one tool result. Bad versions do not refresh. */
    private static void galleryChannels(FileOps files) throws Exception {
        Json internal = Json.parse(new String(McpProtocol.linkTools(null), java.nio.charset.StandardCharsets.UTF_8));
        Json internalAlbums = null;
        Json internalItems = null;
        for (Json tool : internal.get("tools").array()) {
            if ("station_media_albums".equals(tool.get("name").string())) { internalAlbums = tool; }
            if ("station_media_items".equals(tool.get("name").string())) { internalItems = tool; }
        }
        expect(internalAlbums != null && internalItems != null, "internal media tools");
        Json internalAlbumProps = internalAlbums.get("inputSchema").get("properties");
        String internalAlbumRules = internalAlbumProps.get("galleryVersion").get("description").string();
        expect("integer".equals(internalAlbumProps.get("galleryVersion").get("type").string()) && internalAlbumProps.get("snapshot") == null, "internal summary fields");
        expect(internalAlbums.get("inputSchema").get("required") == null, "internal albums stay optional");
        expect(internalAlbumRules.contains("版本 1") && internalAlbumRules.contains("版本 2"), "internal album versions stay exclusive");
        Json internalItemProps = internalItems.get("inputSchema").get("properties");
        expect("integer".equals(internalItemProps.get("galleryVersion").get("type").string())
                && "string".equals(internalItemProps.get("snapshot").get("type").string())
                && "string".equals(internalItemProps.get("cursor").get("type").string()), "internal page fields");
        expect(internalItems.get("inputSchema").get("required") == null, "internal items stay optional");
        String retired = reply(files, call("station_file_stat", Json.obj().put("path", "missing.txt"))).body;
        expect(retired.contains("\"code\":\"unknown_tool\""), "retired alias still rejected");

        MediaLibrary.Library previous = MediaLibrary.library;
        boolean previousWalk = MediaLibrary.directoryWalk;
        GalleryContract.Reader previousSession = MediaLibrary.session;
        GalleryContract.Mode previousMode = MediaLibrary.toolMode;
        long previousClock = MediaLibrary.clockMillis;
        int[] albums = {0};
        int[] items = {0};
        try {
            MediaLibrary.dropSnapshot();
            MediaLibrary.toolMode = GalleryContract.Mode.LEGACY_ONLY;
            MediaLibrary.clockMillis = 1_700_000_000_000L;
            MediaLibrary.directoryWalk = false;
            MediaLibrary.library = new MediaLibrary.Library() {
                @Override public Json albums(java.nio.file.Path ignored) {
                    albums[0]++;
                    return Json.parse("{\"albums\":[{\"id\":\"all\",\"name\":\"全部\",\"count\":0,\"bytes\":0}],\"truncated\":false}");
                }
                @Override public Json items(java.nio.file.Path ignored, String album, int offset, int limit) {
                    items[0]++;
                    return Json.parse("{\"album\":\"" + album + "\",\"items\":[],\"count\":0,\"offset\":" + offset + ",\"hasMore\":false,\"truncated\":false}");
                }
            };
            byte[] empty = "{}".getBytes(java.nio.charset.StandardCharsets.UTF_8);
            String http = envelope(reply(files, call("media_albums", Json.obj())).body);
            String invoked = envelope(McpProtocol.invokeTool("media_albums", empty, files, null));
            String linked = envelope(LinkTools.exec("media.albums", empty, files, null, "test"));
            expect(http.equals(invoked) && http.equals(linked), "three album entries match");
            expect(albums[0] == 1, "album source once");
            String pageHttp = envelope(reply(files, call("media_items", Json.obj())).body);
            String pageInvoked = envelope(McpProtocol.invokeTool("media_items", empty, files, null));
            String pageLinked = envelope(LinkTools.exec("media.items", empty, files, null, "test"));
            expect(pageHttp.equals(pageInvoked) && pageHttp.equals(pageLinked), "three item entries match");
            expect(items[0] == 1, "item source once");

            int seenAlbums = albums[0];
            int seenItems = items[0];
            byte[] versionTwo = "{\"galleryVersion\":2,\"fresh\":true}".getBytes(java.nio.charset.StandardCharsets.UTF_8);
            String unsupported = envelope(reply(files, call("media_albums", Json.obj().put("galleryVersion", 2).put("fresh", true))).body);
            String unsupportedTool = envelope(McpProtocol.invokeTool("media_albums", versionTwo, files, null));
            String unsupportedLink = envelope(LinkTools.exec("media.albums", versionTwo, files, null, "test"));
            expect(unsupported.equals(unsupportedTool) && unsupported.equals(unsupportedLink), "unsupported matches");
            Json unsupportedBody = Json.parse(Json.parse(unsupported).get("content").array().get(0).get("text").string());
            expect("UNSUPPORTED_GALLERY_VERSION".equals(unsupportedBody.get("code").string()), "legacy rejects v2");
            reply(files, call("media_albums", Json.obj().put("galleryVersion", 9).put("fresh", true)));
            reply(files, call("media_items", Json.obj().put("galleryVersion", true).put("fresh", true)));
            reply(files, call("media_items", Json.obj().put("offset", "0").put("fresh", true)));
            reply(files, call("media_albums", Json.obj().put("snapshot", "0123456789abcdef0123456789abcdef").put("fresh", true)));
            expect(albums[0] == seenAlbums && items[0] == seenItems, "bad arguments do not read or refresh");
            String again = envelope(reply(files, call("media_albums", Json.obj())).body);
            expect(again.equals(http) && albums[0] == seenAlbums, "generation stays cached");

            StationHost denied = (StationHost) java.lang.reflect.Proxy.newProxyInstance(
                    StationHost.class.getClassLoader(), new Class<?>[] {StationHost.class}, (proxy, method, args) -> {
                        if ("authorize".equals(method.getName())) { throw new FileFailure("没有这项权限"); }
                        if ("noteAuthenticated".equals(method.getName())) { return null; }
                        throw new AssertionError(method.getName());
                    });
            int before = albums[0] + items[0];
            String httpDenied = reply(files, call("media_albums", Json.obj()), denied).body;
            byte[] toolDenied = McpProtocol.invokeTool("media_albums", empty, files, denied);
            byte[] linkDenied = LinkTools.exec("media.albums", empty, files, denied, "test");
            expect(albums[0] + items[0] == before, "denied source stays at zero new calls");
            expect(httpDenied.contains("没有这项权限") && !httpDenied.contains("UNSUPPORTED_GALLERY_VERSION"), "http auth stays a permission error");
            expect(new String(toolDenied, java.nio.charset.StandardCharsets.UTF_8).contains("没有这项权限"), "tool auth stays a permission error");
            expect(new String(linkDenied, java.nio.charset.StandardCharsets.UTF_8).contains("没有这项权限"), "link auth stays a permission error");
            lockProbe(files);
        } finally {
            MediaLibrary.library = previous;
            MediaLibrary.directoryWalk = previousWalk;
            MediaLibrary.session = previousSession;
            MediaLibrary.toolMode = previousMode;
            MediaLibrary.clockMillis = previousClock;
            MediaLibrary.dropSnapshot();
        }
    }

    /** G13. The public tool name follows the same mode switch as the internal reader. */
    private static void sharedChannels(FileOps files) throws Exception {
        expect(MediaLibrary.toolMode == GalleryContract.Mode.SHARED, "tool default is shared");
        expect(GalleryWire.PRODUCTION_MODE == GalleryContract.Mode.SHARED, "production reads are shared");
        MediaLibrary.Library previousLibrary = MediaLibrary.library;
        boolean previousWalk = MediaLibrary.directoryWalk;
        GalleryContract.Reader previousSession = MediaLibrary.session;
        GalleryContract.Mode previousMode = MediaLibrary.toolMode;
        int previousScans = MediaLibrary.scans;
        int[] oldReads = {0};
        int[] sessionScans = {0};
        GalleryContract.Raw root = new GalleryContract.Raw(2L, 20L, 2L, null, "", "root.jpg", null, 1, "image/jpeg", null, false, false);
        GalleryContract.Raw camera = new GalleryContract.Raw(1L, 10L, 1L, null, "DCIM/Camera", "a.jpg", null, 1, "image/jpeg", null, false, false);
        try {
            MediaLibrary.dropSnapshot();
            MediaLibrary.directoryWalk = false;
            MediaLibrary.library = new MediaLibrary.Library() {
                @Override public Json albums(java.nio.file.Path ignored) {
                    oldReads[0]++;
                    return Json.parse("{\"albums\":[{\"id\":\"all\",\"name\":\"全部\",\"count\":0,\"bytes\":0}],\"truncated\":false}");
                }

                @Override public Json items(java.nio.file.Path ignored, String album, int offset, int limit) {
                    oldReads[0]++;
                    return Json.parse("{\"album\":\"" + album + "\",\"items\":[],\"count\":0,\"offset\":" + offset + ",\"hasMore\":false,\"truncated\":false}");
                }
            };
            GalleryContract.Source source = new GalleryContract.Source() {
                @Override public GalleryContract.Scope scope(java.nio.file.Path home) {
                    return new GalleryContract.Scope(home, "external_primary", "readable");
                }

                @Override public void scan(GalleryContract.Scope scope, GalleryContract.Budget budget, GalleryContract.Sink sink) {
                    sessionScans[0]++;
                    sink.accept(root);
                    sink.accept(camera);
                }

                @Override public void read(GalleryContract.Scope scope, java.util.List<Long> ids, GalleryContract.Budget budget, GalleryContract.Sink sink) {
                    for (Long id : ids) {
                        if (id == 2L) { sink.accept(root); }
                        else if (id == 1L) { sink.accept(camera); }
                    }
                }
            };
            MediaLibrary.session = new GallerySession(source, () -> 0L, () -> "0123456789abcdef0123456789abcdef");
            MediaLibrary.toolMode = GalleryContract.Mode.SHARED;
            byte[] listed = McpProtocol.invokeTool("media_albums", "{}".getBytes(java.nio.charset.StandardCharsets.UTF_8), files, null);
            Json summary = toolPayload(listed);
            expect(summary.get("galleryVersion") == null && summary.get("albums").array().get(1).get("id").string().equals("."), "shared invoke returns the root alias");
            expect(sessionScans[0] == 1 && oldReads[0] == 0, "shared invoke does not use the old reader");
            byte[] pageBytes = McpProtocol.invokeTool("media_items",
                    "{\"album\":\".\",\"limit\":36}".getBytes(java.nio.charset.StandardCharsets.UTF_8), files, null);
            Json page = toolPayload(pageBytes);
            expect(".".equals(page.get("album").string()) && page.get("snapshot") == null && sessionScans[0] == 1, "shared invoke page reuses the generation");

            MediaLibrary.toolMode = GalleryContract.Mode.OPT_IN;
            byte[] oldPage = McpProtocol.invokeTool("media_items",
                    "{\"album\":\"DCIM/Camera\",\"limit\":1}".getBytes(java.nio.charset.StandardCharsets.UTF_8), files, null);
            expect(sessionScans[0] == 1 && oldReads[0] == 1 && "DCIM/Camera".equals(toolPayload(oldPage).get("album").string()), "opt-in invoke keeps v1 on the old reader");
            byte[] versionTwo = McpProtocol.invokeTool("media_albums",
                    "{\"galleryVersion\":2}".getBytes(java.nio.charset.StandardCharsets.UTF_8), files, null);
            expect(toolPayload(versionTwo).get("galleryVersion").longValue() == 2L && sessionScans[0] == 1, "opt-in invoke reuses the published generation");

            MediaLibrary.toolMode = GalleryContract.Mode.LEGACY_ONLY;
            byte[] rejected = McpProtocol.invokeTool("media_albums",
                    "{\"galleryVersion\":2}".getBytes(java.nio.charset.StandardCharsets.UTF_8), files, null);
            expect("UNSUPPORTED_GALLERY_VERSION".equals(toolPayload(rejected).get("code").string()), "legacy invoke rejects v2");
            expect(sessionScans[0] == 1 && oldReads[0] == 1, "legacy rejection does not read");

            MediaLibrary.session = null;
            MediaLibrary.toolMode = GalleryContract.Mode.SHARED;
            int walks = MediaLibrary.scans;
            byte[] missing = McpProtocol.invokeTool("media_albums", "{}".getBytes(java.nio.charset.StandardCharsets.UTF_8), files, null);
            expect("SOURCE_UNAVAILABLE".equals(toolPayload(missing).get("code").string()), "shared invoke without a session");
            expect(MediaLibrary.scans == walks && oldReads[0] == 1, "shared invoke does not fall back");
        } finally {
            MediaLibrary.library = previousLibrary;
            MediaLibrary.directoryWalk = previousWalk;
            MediaLibrary.session = previousSession;
            MediaLibrary.toolMode = previousMode;
            MediaLibrary.scans = previousScans;
            MediaLibrary.dropSnapshot();
        }
    }

    private static Json toolPayload(byte[] body) {
        return Json.parse(Json.parse(new String(body, java.nio.charset.StandardCharsets.UTF_8)).get("content").array().get(0).get("text").string());
    }

    private static void lockProbe(FileOps files) throws Exception {
        Object gate = new Object();
        boolean[] held = {false};
        boolean[] release = {false};
        Thread holder = new Thread(() -> {
            synchronized (FileOps.TRANSACTIONS) {
                synchronized (gate) {
                    held[0] = true;
                    gate.notifyAll();
                }
                synchronized (gate) {
                    long end = System.currentTimeMillis() + 3000;
                    while (!release[0] && System.currentTimeMillis() < end) {
                        try {
                            gate.wait(200);
                        } catch (InterruptedException stopped) {
                            return;
                        }
                    }
                }
            }
        });
        holder.setDaemon(true);
        holder.start();
        synchronized (gate) {
            while (!held[0]) { gate.wait(2000); }
        }
        long start = System.nanoTime();
        String albums = reply(files, call("media_albums", Json.obj())).body;
        String items = reply(files, call("media_items", Json.obj())).body;
        long elapsed = System.nanoTime() - start;
        expect(elapsed < 1_500_000_000L, "gallery reads finish while the file lock is held");
        expect(!albums.contains("\"isError\":true") && !items.contains("\"isError\":true"), "gallery reads succeed under the lock");
        boolean[] wrote = {false};
        Thread writer = new Thread(() -> {
            reply(files, call("files_write", Json.obj().put("path", "g07.txt").put("text", "held")));
            wrote[0] = true;
        });
        writer.setDaemon(true);
        writer.start();
        Thread.sleep(200);
        expect(!wrote[0], "file write waits for the lock");
        synchronized (gate) {
            release[0] = true;
            gate.notifyAll();
        }
        writer.join(5000);
        holder.join(5000);
        expect(wrote[0], "file write finishes after the lock");
        expect(Files.exists(files.home().resolve("g07.txt")), "write landed");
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
