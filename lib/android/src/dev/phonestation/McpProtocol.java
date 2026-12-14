package dev.phonestation;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

/** Streamable HTTP 上的 JSON-RPC。工具失败写在结果里，不写成协议错误。 */
final class McpProtocol {
    private McpProtocol() {}

    static Reply handle(
            String body, String authorization, String token, FileOps files, StationHost host, String version) {
        if (!authorized(authorization, token)) {
            return new Reply(401, Json.obj().put("error", "需要 Authorization: Bearer").emit());
        }
        Json message;
        try {
            message = Json.parse(body);
        } catch (IllegalArgumentException error) {
            return rpcError(null, -32700, "JSON 无法解析");
        }
        if (message.isArray()) {
            java.util.List<Json> batch = message.array();
            if (batch.isEmpty() || batch.size() > 64) { return rpcError(null, -32600, "批量请求需要 1 到 64 项"); }
            java.util.Set<String> ids = new java.util.HashSet<>();
            for (Json item : batch) {
                if (item.isObject() && item.get("method") != null && validID(item.get("id"))
                        && !ids.add(normalizedID(item.get("id")))) {
                    return rpcError(null, -32600, "批量请求编号不能重复");
                }
            }
            // Preflight the entire batch before any file or device side effect.
            try {
                for (Json item : batch) { authorizeCall(item, host); }
            } catch (FileFailure denied) { return new Reply(403, Json.obj().put("error", denied.getMessage()).emit()); }
            catch (UnknownTool error) { return rpcError(null, -32001, error.getMessage(), Json.obj().put("code", "unknown_tool")); }
            Json replies = Json.arr();
            for (Json item : batch) {
                Reply reply = message(item, files, host, version);
                if (!reply.body.isEmpty()) { replies.add(Json.parse(reply.body)); }
            }
            return replies.array().isEmpty() ? new Reply(202, "") : new Reply(200, replies.emit());
        }
        return message(message, files, host, version);
    }

    private static boolean validID(Json id) { return id != null && (id.isString() || id.isInteger()); }

    private static String normalizedID(Json id) {
        String value = id.emit();
        return "-0".equals(value) ? "0" : value;
    }

    private static void authorizeCall(Json message, StationHost host) {
        if (host == null || !message.isObject()) { return; }
        Json method = message.get("method"), params = message.get("params");
        if (method != null && method.isString() && method.string().equals("tools/call")
                && params != null && params.isObject() && params.get("name") != null && params.get("name").isString()) {
            Json arguments = params.get("arguments");
            String requested = params.get("name").string();
            if (McpCatalog.retired(requested)) { throw new UnknownTool(); }
            String mapped = McpCatalog.legacy(requested, arguments == null || !arguments.isObject() ? Json.obj() : arguments);
            host.authorize(mapped != null ? mapped : requested);
        }
    }

    private static Reply message(Json message, FileOps files, StationHost host, String version) {
        if (!message.isObject()) { return rpcError(null, -32600, "请求要是对象"); }
        Json id = message.get("id");
        Json safeID = validID(id) ? id : null;
        Json rpcVersion = message.get("jsonrpc");
        if (rpcVersion == null || !rpcVersion.isString() || !"2.0".equals(rpcVersion.string())) {
            return rpcError(safeID, -32600, "需要 JSON-RPC 2.0");
        }
        Json methodValue = message.get("method");
        if (methodValue == null) {
            // 服务不发起请求，合法客户端应答只接受并忽略，不能解释成工具调用。
            if (!validID(id) || message.has("result") == message.has("error")) { return rpcError(safeID, -32600, "无效应答"); }
            Json error = message.get("error");
            if (error != null && (!error.isObject() || error.get("code") == null || !error.get("code").isInteger()
                    || error.get("message") == null || !error.get("message").isString())) { return rpcError(safeID, -32600, "无效错误应答"); }
            if (message.has("result") && !message.get("result").isObject()) { return rpcError(safeID, -32600, "应答结果要是对象"); }
            return new Reply(202, "");
        }
        if (!methodValue.isString() || methodValue.string().isEmpty() || message.has("result") || message.has("error")) {
            return rpcError(safeID, -32600, "请求不完整");
        }
        if (message.has("id") && !validID(id)) { return rpcError(null, -32600, "请求 id 需要字符串或整数，不能为 null"); }
        Json params = message.get("params");
        if (params != null && !params.isObject()) { return rpcError(safeID, -32602, "params 需要对象"); }
        if (!message.has("id")) { return new Reply(202, ""); }
        String method = methodValue.string();
        String toolName = "";
        if ("tools/call".equals(method) && params != null && params.get("name") != null && params.get("name").isString()) {
            toolName = params.get("name").string();
        }
        UsageCounters.shared.rpc(method, toolName);
        try {
            if ("initialize".equals(method)) {
                return rpc(id, initialize(version));
            }
            if ("server/discover".equals(method)) {
                return rpc(id, discover(version));
            }
            if ("tools/list".equals(method)) {
                Json visible = Json.arr();
                for (Json tool : McpCatalog.tools().array()) {
                    try {
                        if (host != null) { McpCatalog.authorizeVisible(host, tool.get("name").string()); }
                        visible.add(tool);
                    } catch (FileFailure denied) { /* The phone owns this tool's permission. */ }
                }
                return rpc(id, Json.obj()
                        .put("resultType", "complete")
                        .put("tools", visible)
                        .put("ttlMs", 300000)
                        .put("cacheScope", "private"));
            }
            if ("tools/call".equals(method)) {
                // 文件事务跨通道串行；两个图库读和图库以外的查询不占文件锁。
                String name = params == null || params.get("name") == null ? "" : params.get("name").string();
                return rpc(id, runCall(name, params, files, host));
            }
            if ("ping".equals(method)) {
                return rpc(id, Json.obj());
            }
            return rpcError(id, -32601, "没有这个方法");
        } catch (UnknownTool error) {
            return rpcError(id, -32001, error.getMessage(), Json.obj().put("code", "unknown_tool"));
        } catch (IllegalArgumentException error) {
            return rpcError(id, -32602, error.getMessage());
        } catch (RuntimeException error) {
            error.printStackTrace();
            return rpcError(id, -32603, "内部错误");
        }
    }

    static byte[] linkInitialize(String version) {
        return initialize(version).emit().getBytes(StandardCharsets.UTF_8);
    }

    static byte[] linkTools(StationHost host) {
        Json visible = Json.arr();
        for (Json tool : tools().array()) {
            try {
                if (host != null) { host.authorize(tool.get("name").string()); }
                visible.add(tool);
            } catch (FileFailure denied) { /* 手机没放开的工具不出现。 */ }
        }
        return Json.obj().put("tools", visible).emit().getBytes(StandardCharsets.UTF_8);
    }

    static java.util.List<String> toolNames() {
        java.util.List<String> names = new java.util.ArrayList<>();
        for (Json tool : tools().array()) { names.add(tool.get("name").string()); }
        return names;
    }

    /** 本地链路已经核对过设备签名，不再要手机临时令牌。 */
    static byte[] invokeTool(String tool, byte[] arguments, FileOps files, StationHost host) throws Exception {
        return invokeParsed(tool, arguments, files, host, true);
    }

    /** 链路方法仍执行原来的处理。HTTP tools/call 才拒绝已经退休的 station_ 名称。 */
    static byte[] invokeLink(String tool, byte[] arguments, FileOps files, StationHost host) throws Exception {
        return invokeParsed(tool, arguments, files, host, false);
    }

    private static byte[] invokeParsed(String tool, byte[] arguments, FileOps files, StationHost host, boolean catalogGate) throws Exception {
        Json args;
        if (arguments == null || arguments.length == 0) {
            args = Json.obj();
        } else {
            args = Json.parse(new String(arguments, StandardCharsets.UTF_8));
            if (!args.isObject()) { throw new IllegalArgumentException("params"); }
        }
        if (!catalogGate) {
            if (host != null) { host.authorize(tool); }
            try {
                Json result = runDispatch(tool, args, files, host);
                return toolOk(result).emit().getBytes(StandardCharsets.UTF_8);
            } catch (StorageClean.BatchFault error) {
                return batchError(error).emit().getBytes(StandardCharsets.UTF_8);
            }
        }
        Json params = Json.obj().put("name", tool).put("arguments", args);
        Json result = runCall(tool, params, files, host);
        return result.emit().getBytes(StandardCharsets.UTF_8);
    }

    private static Json runCall(String tool, Json params, FileOps files, StationHost host) {
        if (locksFile(tool)) {
            synchronized (FileOps.TRANSACTIONS) { return call(params, files, host); }
        }
        return call(params, files, host);
    }

    private static Json runDispatch(String tool, Json args, FileOps files, StationHost host) {
        if (locksFile(tool)) {
            synchronized (FileOps.TRANSACTIONS) { return dispatch(tool, args, files, host); }
        }
        return dispatch(tool, args, files, host);
    }

    /** Photo page generation must stay off the file-mutation lock so a small read can proceed. */
    private static boolean locksFile(String tool) {
        return McpCatalog.fileTool(tool) && !"station_media_items".equals(tool) && !"media_items".equals(tool)
                && !"station_media_albums".equals(tool) && !"media_albums".equals(tool);
    }

    static boolean authorized(String header, String token) {
        if (header == null || token == null || token.isEmpty()) {
            return false;
        }
        String prefix = "Bearer ";
        if (header.length() != prefix.length() + token.length()) {
            return false;
        }
        if (!header.regionMatches(0, prefix, 0, prefix.length())) {
            return false;
        }
        byte[] got = header.substring(prefix.length()).getBytes(StandardCharsets.UTF_8);
        byte[] want = token.getBytes(StandardCharsets.UTF_8);
        return MessageDigest.isEqual(got, want);
    }

    private static Json initialize(String version) {
        return Json.obj()
                .put("protocolVersion", "2025-03-26")
                .put("capabilities", Json.obj().put("tools", Json.obj()))
                .put("serverInfo", Json.obj().put("name", "手机工位").put("version", version));
    }

    private static Json discover(String version) {
        return Json.obj()
                .put("resultType", "complete")
                .put("supportedVersions", Json.arr().add(Json.str("2025-03-26")).add(Json.str("2026-07-28")))
                .put("capabilities", Json.obj().put("tools", Json.obj()))
                .put("_meta", Json.obj().put("io.modelcontextprotocol/serverInfo",
                        Json.obj().put("name", "手机工位").put("version", version)))
                .put("ttlMs", 3600000)
                .put("cacheScope", "public");
    }

    private static Json call(Json params, FileOps files, StationHost host) {
        if (params == null || params.get("name") == null) {
            throw new IllegalArgumentException("需要工具名");
        }
        String requested = params.get("name").string();
        Json args = params.get("arguments");
        if (args == null || args.isNull()) {
            args = Json.obj();
        }
        if (McpCatalog.retired(requested)) { throw new UnknownTool(); }
        String mapped = McpCatalog.legacy(requested, args);
        String name = mapped != null ? mapped : requested;
        if (!FeaturePolicy.known(name)) { throw new UnknownTool(); }
        try {
            if (host != null) { host.authorize(name); }
            if ("device_status".equals(requested)) { return toolOk(deviceStatus(args, files, host)); }
            if ("device_list".equals(requested)) { return toolOk(deviceList(args, files, host)); }
            return toolOk(dispatch(name, args, files, host));
        } catch (GalleryContract.Fault error) {
            return toolError(error);
        } catch (StorageClean.BatchFault error) {
            return batchError(error);
        } catch (FileFailure error) {
            return toolError(error.getMessage());
        } catch (IllegalArgumentException error) {
            return toolError(error.getMessage());
        }
    }

    private static Json deviceStatus(Json args, FileOps files, StationHost host) {
        Json device = dispatch("station_device_status", args, files, host);
        Json controls = dispatch("station_controls_status", args, files, host);
        if (device != null && device.isObject() && controls != null && controls.isObject()) {
            for (String key : controls.keys()) {
                if (!device.has(key)) { device.put(key, controls.get(key)); }
            }
        }
        return device;
    }

    private static Json deviceList(Json args, FileOps files, StationHost host) {
        Json controls = dispatch("station_controls_status", args, files, host);
        Json one = Json.obj().put("online", true);
        if (controls != null && controls.isObject()) {
            if (controls.has("model")) { one.put("model", controls.get("model")); }
            if (controls.has("verified")) { one.put("verified", controls.get("verified")); }
        }
        return Json.obj().put("devices", Json.arr().add(one));
    }

    private static Json dispatch(String name, Json args, FileOps files, StationHost host) {
        if ("station_screen_open".equals(name)) { return host(host).screenOpen(required(args, "sessionId")); }
        if ("station_screen_status".equals(name)) { return host(host).screenStatus(required(args, "sessionId")); }
        if ("station_screen_close".equals(name)) { return host(host).screenClose(required(args, "sessionId")); }
        if ("station_terminal_open".equals(name)) { return host(host).terminalOpen(required(args, "sessionId"), optionalInt(args, "columns", 80), optionalInt(args, "rows", 24)); }
        if ("station_terminal_read".equals(name)) { return host(host).terminalRead(required(args, "sessionId"), optionalLong(args, "offset", 0)); }
        if ("station_terminal_input".equals(name)) { return host(host).terminalInput(required(args, "sessionId"), optionalLong(args, "sequence", -1), required(args, "hex")); }
        if ("station_terminal_resize".equals(name)) { return host(host).terminalResize(required(args, "sessionId"), optionalInt(args, "columns", 80), optionalInt(args, "rows", 24)); }
        if ("station_terminal_close".equals(name)) { return host(host).terminalClose(required(args, "sessionId")); }
        if ("station_shell_start".equals(name)) {
            return host(host).shellStart(required(args, "jobId"), new ShellRequest(required(args, "command"),
                    optionalInt(args, "timeoutMs", ShellRequest.DEFAULT_TIMEOUT_MS),
                    optionalInt(args, "maxOutputBytes", ShellRequest.DEFAULT_OUTPUT_BYTES)));
        }
        if ("station_screen_capture_start".equals(name)) { return host(host).captureStart(required(args, "jobId"), required(args, "requestId")); }
        if ("station_operation_status".equals(name)) { return host(host).operationStatus(required(args, "jobId")); }
        if ("station_controls_status".equals(name)) { return host(host).controlsStatus(); }
        if ("station_screen_capture".equals(name)) { return host(host).screenCapture(required(args, "requestId")); }
        if ("station_screen_capture_status".equals(name)) { return ScreenCapture.status(files, required(args, "requestId")); }
        if ("station_screen_capture_release".equals(name)) { return ScreenCapture.release(files, required(args, "requestId")); }
        if ("station_find_phone".equals(name)) { return host(host).findPhone(requiredBool(args, "on")); }
        if ("station_torch".equals(name)) { return host(host).torch(requiredBool(args, "on")); }
        if ("station_notification_status".equals(name)) { return host.notificationStatus(); }
        if ("station_notification_configure".equals(name)) {
            return host.notificationConfigure(Json.obj().put("enabled", requiredBool(args, "enabled")));
        }
        if ("station_notification_poll".equals(name)) { return host.notificationPoll(args); }
        if ("station_notification_icon".equals(name)) {
            Json pkg = args.get("packageName");
            return host.notificationIcon(pkg == null || pkg.isNull() ? "" : pkg.string());
        }
        if ("station_file_access_policy".equals(name)) {
            return files.policy();
        }
        if ("station_file_list".equals(name)) {
            return files.listPage(path(args), optionalInt(args, "offset", 0), optionalInt(args, "limit", FileOps.DIR_PAGE));
        }
        if ("station_file_stat".equals(name)) {
            return boolOrFalse(args, "contentHash") ? files.statWithHash(required(args, "path")) : files.stat(required(args, "path"));
        }
        if ("station_file_read_text".equals(name)) {
            return files.readText(
                    required(args, "path"),
                    optionalLong(args, "startLine", 1),
                    optionalInt(args, "limit", 200));
        }
        if ("station_file_read_bytes".equals(name)) {
            return files.readBytes(
                    required(args, "path"),
                    optionalLong(args, "offset", 0),
                    optionalInt(args, "length", FileOps.BYTE_PAGE));
        }
        if ("station_file_search".equals(name)) {
            return files.search(
                    path(args),
                    required(args, "name"),
                    optionalInt(args, "maxResults", 100));
        }
        if ("station_file_search_text".equals(name)) {
            return files.searchText(
                    required(args, "path"),
                    required(args, "query"),
                    optionalInt(args, "maxMatches", 20),
                    optionalInt(args, "context", 2));
        }
        if ("station_file_write_text".equals(name)) {
            return files.writeText(required(args, "path"), required(args, "text"), version(args));
        }
        if ("station_file_replace_text".equals(name)) {
            return files.replaceText(
                    required(args, "path"),
                    required(args, "find"),
                    required(args, "replace"),
                    version(args));
        }
        if ("station_file_append_text".equals(name)) {
            return files.appendText(required(args, "path"), required(args, "text"), version(args));
        }
        if ("station_file_write_bytes".equals(name)) {
            return files.writeBytes(required(args, "path"), required(args, "hex"), version(args));
        }
        if ("station_file_patch_bytes".equals(name)) {
            Json patches = args.get("patches");
            if (patches == null) {
                throw new IllegalArgumentException("需要 patches");
            }
            return files.patchBytes(required(args, "path"), patches.array(), version(args));
        }
        if ("station_file_append_bytes".equals(name)) {
            return files.appendBytes(required(args, "path"), required(args, "hex"), version(args));
        }
        if ("station_file_truncate_bytes".equals(name)) {
            Json size = args.get("size");
            if (size == null) {
                throw new IllegalArgumentException("需要 size");
            }
            return files.truncateBytes(required(args, "path"), size.longValue(), version(args));
        }
        if ("station_file_copy".equals(name)) {
            files.checkSource(required(args, "from"), version(args));
            return files.copy(required(args, "from"), required(args, "to"));
        }
        if ("station_file_move".equals(name)) {
            files.checkSource(required(args, "from"), version(args));
            return files.move(required(args, "from"), required(args, "to"));
        }
        if ("station_file_create_directory".equals(name)) {
            return files.createDirectory(required(args, "path"));
        }
        if ("station_file_delete".equals(name)) {
            return files.delete(required(args, "path"));
        }
        if ("station_file_delete_directory".equals(name)) {
            Json recursive = args.get("recursive");
            if (recursive == null) {
                throw new IllegalArgumentException("需要 recursive");
            }
            return files.deleteDirectory(required(args, "path"), recursive.boolValue());
        }
        if ("station_trash_list".equals(name)) {
            return files.trashList();
        }
        if ("station_trash_put".equals(name)) {
            files.checkSource(required(args, "path"), version(args));
            return files.trashPut(required(args, "path"));
        }
        if ("station_trash_restore".equals(name)) {
            return files.trashRestore(required(args, "id"));
        }
        if ("station_trash_purge".equals(name)) {
            return files.trashPurge(required(args, "id"), requiredBool(args, "confirm"));
        }
        if ("station_storage_summary".equals(name)) {
            return files.summary();
        }
        if ("station_storage_scan".equals(name)) {
            return files.storageScan();
        }
        if ("station_storage_clean".equals(name)) {
            return files.storageClean(optional(args, "action"), optional(args, "mode"),
                    boolOrFalse(args, "confirm"), stringList(args, "packages"), optional(args, "id"));
        }
        if ("station_storage_batch".equals(name)) {
            return files.storageBatch(args);
        }
        if ("station_media_albums".equals(name) || "station_media_items".equals(name)) {
            return files.galleryRead(name, args);
        }
        if ("station_media_thumbnail".equals(name)) {
            return "jpeg".equals(optional(args, "format"))
                    ? MediaLibrary.preview(files.home(), required(args, "path")) : files.mediaThumbnail(required(args, "path"));
        }
        if ("station_media_delete".equals(name)) {
            files.checkSource(required(args, "path"), version(args));
            return files.mediaDelete(required(args, "path"));
        }
        if ("station_apps_list".equals(name)) {
            return AppCatalog.list(optional(args, "icons"), stringList(args, "packages"), optionalInt(args, "offset", 0), optionalInt(args, "limit", Integer.MAX_VALUE));
        }
        if ("station_apps_pin_group".equals(name)) {
            return AppCatalog.pin(required(args, "title"), stringList(args, "packages"));
        }
        if ("station_apps_uninstall".equals(name)) {
            if ("status".equals(optional(args, "action"))) {
                return files.appsStatus(required(args, "id"));
            }
            return files.appsUninstall(required(args, "package"), optional(args, "mode"), boolOrFalse(args, "confirm"), boolOrFalse(args, "updates"));
        }
        if ("station_apps_set_enabled".equals(name)) {
            return files.appsSetEnabled(required(args, "package"), requiredBool(args, "enabled"),
                    optional(args, "mode"), boolOrFalse(args, "confirm"));
        }
        if ("station_apps_open".equals(name)) {
            return files.appsOpen(required(args, "package"));
        }
        if ("station_apps_force_stop".equals(name)) {
            return files.appsForceStop(required(args, "package"), optional(args, "mode"), boolOrFalse(args, "confirm"));
        }
        if ("station_apps_clear".equals(name)) {
            return files.appsClear(required(args, "package"), optional(args, "mode"), boolOrFalse(args, "confirm"));
        }
        if ("station_activity_list".equals(name)) {
            return ActivityLog.list(ActivityLog.receiptRoot, optional(args, "id"));
        }
        if ("station_camera_sources".equals(name)) {
            return CameraCatalog.sources();
        }
        if ("station_camera_snapshot".equals(name)) {
            return CameraCatalog.snapshot(required(args, "source"), boolOrFalse(args, "confirm"),
                    optional(args, "sourceKind"), optional(args, "sourceName"));
        }
        if ("station_device_status".equals(name)) {
            return host(host).status();
        }
        if ("station_shell_status".equals(name)) {
            return host(host).shellStatus();
        }
        if ("station_shell_exec".equals(name)) {
            return host(host).shellExecute(new ShellRequest(required(args, "command"),
                    optionalInt(args, "timeoutMs", ShellRequest.DEFAULT_TIMEOUT_MS),
                    optionalInt(args, "maxOutputBytes", ShellRequest.DEFAULT_OUTPUT_BYTES)));
        }
        if ("station_stay_awake".equals(name)) {
            return host(host).stayAwake(requiredBool(args, "on"));
        }
        if ("station_notify".equals(name)) {
            String title = required(args, "title");
            String text = required(args, "text");
            if (title.length() > 200) {
                throw new IllegalArgumentException("标题太长");
            }
            if (text.length() > 4000) {
                throw new IllegalArgumentException("内容太长");
            }
            if (title.isEmpty() || text.isEmpty()) {
                throw new IllegalArgumentException("标题和内容不能是空的");
            }
            // 旧客户端传来的 mode 不再决定显示方式，统一由手机设置决定。
            return host(host).notify(title, text, AlertNote.knownAgent(optional(args, "agent")),
                    optional(args, "sound"));
        }
        if ("station_clipboard_set".equals(name)) {
            String text = required(args, "text");
            if (text.isEmpty()) {
                throw new IllegalArgumentException("需要 text");
            }
            if (text.length() > 100000) {
                throw new IllegalArgumentException("文字太长");
            }
            return host(host).clipboard(text);
        }
        if ("station_clipboard_get".equals(name)) { return host(host).clipboardGet(); }
        if ("station_clipboard_state".equals(name)) { return host(host).clipboardState(args); }
        if ("station_clipboard_configure".equals(name)) { return host(host).clipboardConfigure(args); }
        if ("station_clipboard_exchange".equals(name)) { return host(host).clipboardExchange(args); }
        if ("station_event_wait".equals(name)) {
            return host(host).eventWait(optional(args, "clientId"), optionalLong(args, "clipboard", 0), optionalLong(args, "notifications", 0));
        }
        if ("station_file_open".equals(name)) {
            return host(host).open(required(args, "path"));
        }
        throw new UnknownTool();
    }

    private static StationHost host(StationHost host) {
        if (host == null) {
            throw new FileFailure("这台环境没有这项");
        }
        return host;
    }

    private static Json tools() {
        Json tools = Json.arr();
        tools.add(tool(
                "station_file_access_policy",
                "内部存储的根、可写范围，以及不开放的目录。动文件之前先调这个。",
                true,
                false,
                schema(new String[0], Json.obj())));
        tools.add(tool(
                "station_file_list",
                "列出一个目录的直接内容。path 空着表示内部存储根。不进入链接。",
                true,
                false,
                schema(new String[0], Json.obj().put("path", text("目录。空字符串表示根。")))));
        tools.add(tool(
                "station_file_stat",
                "类型、字节大小、修改时间，以及之后写入要用的 targetVersion。",
                true,
                false,
                schema(new String[] {"path"}, Json.obj().put("path", text("文件或目录。")))));
        tools.add(tool(
                "station_file_read_text",
                "按行读文本，换行原样保留。startLine 从 1 开始。太大的文件改用字节工具。",
                true,
                false,
                schema(new String[] {"path"}, Json.obj()
                        .put("path", text("文件。"))
                        .put("startLine", integer("从第几行开始，默认 1。", 1, 1000000000L))
                        .put("limit", integer("最多读多少行，默认 200，最大 2000。", 1, 2000)))));
        tools.add(tool(
                "station_file_read_bytes",
                "按偏移读原始字节，返回大写十六进制。一页最多 65536 字节。",
                true,
                false,
                schema(new String[] {"path"}, Json.obj()
                        .put("path", text("文件。"))
                        .put("offset", integer("起始字节，默认 0。", 0, Long.MAX_VALUE))
                        .put("length", integer("最多读多少字节，默认并最大 65536。", 1, FileOps.BYTE_PAGE)))));
        tools.add(tool(
                "station_file_search",
                "在目录下按文件名找普通文件。name 是区分大小写的子串。不进压缩包，不跟随链接。",
                true,
                false,
                schema(new String[] {"name"}, Json.obj()
                        .put("path", text("从哪个目录开始。空字符串表示根。"))
                        .put("name", text("文件名里要包含的文字。"))
                        .put("maxResults", integer("最多返回多少个，默认 100，最大 500。", 1, 500)))));
        tools.add(tool(
                "station_file_search_text",
                "在一个文本文件里按字面量查找，带回行号和前后文。不使用正则。",
                true,
                false,
                schema(new String[] {"path", "query"}, Json.obj()
                        .put("path", text("文件。"))
                        .put("query", text("要找的文字。"))
                        .put("maxMatches", integer("最多几处，默认 20，最大 100。", 1, 100))
                        .put("context", integer("前后各带几行，默认 2，最大 5。", 0, 5)))));
        tools.add(tool(
                "station_file_write_text",
                "把整个文件写成 UTF-8。新建时不要带 targetVersion；覆盖已有文件时必须带上一次读到的 targetVersion。",
                false,
                true,
                schema(new String[] {"path", "text"}, Json.obj()
                        .put("path", text("文件。上一级目录要已存在。"))
                        .put("text", text("新的全文。"))
                        .put("targetVersion", text("已有文件的 targetVersion。新建时不传。")))));
        tools.add(tool(
                "station_file_replace_text",
                "在整个原文上做不重叠的字面替换，按原来的编码写回。写进去的内容不会再被搜到。",
                false,
                true,
                schema(new String[] {"path", "find", "replace", "targetVersion"}, Json.obj()
                        .put("path", text("文件。"))
                        .put("find", text("被替换的文字。"))
                        .put("replace", text("替换成的文字。"))
                        .put("targetVersion", text("上一次读到的 targetVersion。")))));
        tools.add(tool(
                "station_file_append_text",
                "按文件现有编码在末尾追加，不转码，也不额外加换行。",
                false,
                true,
                schema(new String[] {"path", "text", "targetVersion"}, Json.obj()
                        .put("path", text("文件。"))
                        .put("text", text("追加的文字。"))
                        .put("targetVersion", text("上一次读到的 targetVersion。")))));
        tools.add(tool(
                "station_file_write_bytes",
                "用十六进制覆盖整个文件，或新建。十六进制用大小写均可，不要空格。",
                false,
                true,
                schema(new String[] {"path", "hex"}, Json.obj()
                        .put("path", text("文件。上一级目录要已存在。"))
                        .put("hex", text("文件的全部字节。"))
                        .put("targetVersion", text("已有文件的 targetVersion。新建时不传。")))));
        tools.add(tool(
                "station_file_patch_bytes",
                "对已有文件打 1 到 200 处等长补丁。每一处用同样长度的字节换掉偏移上的原字节。",
                false,
                true,
                schema(new String[] {"path", "patches", "targetVersion"}, Json.obj()
                        .put("path", text("文件。"))
                        .put("patches", Json.obj()
                                .put("type", "array")
                                .put("description", "1 到 200 处。每处有 offset 和等长的 hex。")
                                .put("items", Json.obj()
                                        .put("type", "object")
                                        .put("required", Json.arr().add(Json.str("offset")).add(Json.str("hex")))
                                        .put("properties", Json.obj()
                                                .put("offset", integer("起始字节。", 0, Long.MAX_VALUE))
                                                .put("hex", text("等长的新字节。")))))
                        .put("targetVersion", text("上一次读到的 targetVersion。")))));
        tools.add(tool(
                "station_file_append_bytes",
                "在文件末尾追加字节。hex 是大写或小写十六进制，不要空格。",
                false,
                true,
                schema(new String[] {"path", "hex", "targetVersion"}, Json.obj()
                        .put("path", text("文件。"))
                        .put("hex", text("追加的字节。"))
                        .put("targetVersion", text("上一次读到的 targetVersion。")))));
        tools.add(tool(
                "station_file_truncate_bytes",
                "保留开头的 size 个字节，丢掉尾部。不会把文件撑大。",
                false,
                true,
                schema(new String[] {"path", "size", "targetVersion"}, Json.obj()
                        .put("path", text("文件。"))
                        .put("size", integer("保留的字节数。", 0, Long.MAX_VALUE))
                        .put("targetVersion", text("上一次读到的 targetVersion。")))));
        tools.add(tool(
                "station_file_copy",
                "复制一个普通文件。目标的上一级目录要已存在，目标本身不能已存在。",
                false,
                false,
                schema(new String[] {"from", "to"}, Json.obj()
                        .put("from", text("源文件。"))
                        .put("to", text("新文件。")))));
        tools.add(tool(
                "station_file_move",
                "移动或改名。目标不能已存在。目录不会并进已有目录。",
                false,
                true,
                schema(new String[] {"from", "to"}, Json.obj()
                        .put("from", text("原来的文件或目录。"))
                        .put("to", text("新位置。")))));
        tools.add(tool(
                "station_file_create_directory",
                "创建目录。缺的上一级会一起建。已经是目录时不变。",
                false,
                false,
                schema(new String[] {"path"}, Json.obj().put("path", text("目录。")))));
        tools.add(tool(
                "station_file_delete",
                "永久删除一个普通文件，不进回收站。",
                false,
                true,
                schema(new String[] {"path"}, Json.obj().put("path", text("文件。")))));
        tools.add(tool(
                "station_file_delete_directory",
                "永久删除一个目录，不进回收站。recursive 为 true 时连里面的内容一起删。不能删内部存储根，也不能删 Android、Android/data、Android/obb 这三层。",
                false,
                true,
                schema(new String[] {"path", "recursive"}, Json.obj()
                        .put("path", text("目录。"))
                        .put("recursive", Json.obj()
                                .put("type", "boolean")
                                .put("description", "true 时删除其中的文件和子目录。")))));
        tools.add(tool("station_trash_list",
                "只读列出共享存储回收站。不需要 Shizuku，标准模式和增强模式都能用。目录是内部存储根下的 .phonestation-trash，计入存储。超过 30 天的项标 expired，这次列出不删除。",
                true, false, schema(new String[0], Json.obj())));
        tools.add(tool("station_trash_put",
                "把一个普通文件或目录移进回收站，返回回收项编号 id。不需要 Shizuku，标准模式和增强模式都能用。不浏览 Android/data、Android/obb 或其他应用私有目录。",
                false, true, schema(new String[] {"path"}, Json.obj().put("path", text("文件或目录。")))));
        tools.add(tool("station_trash_restore",
                "按回收项编号恢复。目标路径已存在时拒绝，不覆盖。返回同一编号。不需要 Shizuku，标准模式和增强模式都能用。",
                false, false, schema(new String[] {"id"}, Json.obj().put("id", text("trash_put 或 trash_list 返回的编号。")))));
        tools.add(tool("station_trash_purge",
                "按回收项编号彻底删除。confirm 必须为 true，否则不删除。返回同一编号。不需要 Shizuku，标准模式和增强模式都能用。",
                false, true, schema(new String[] {"id", "confirm"}, Json.obj()
                        .put("id", text("回收项编号。"))
                        .put("confirm", bool("必须为 true。")))));
        tools.add(tool(
                "station_storage_summary",
                "内部存储的剩余空间，以及截图、相机、下载、文档、电影、录音这几个目录各占多少。单个目录最多看 20000 项，超出时 truncated 为 true。",
                true,
                false,
                schema(new String[0], Json.obj())));
        tools.add(tool(
                "station_storage_scan",
                "只读扫描共享存储。返回应用、照片、视频、音频、文档、缓存、其他的大小，以及缓存、大文件、旧安装包、重复文件和较大视频的建议。Android/data 和 Android/obb 只报大小，不返回里面的路径。不需要 Shizuku，标准模式和增强模式都能用。不删除任何文件。",
                true,
                false,
                schema(new String[0], Json.obj())));
        tools.add(tool(
                "station_storage_clean",
                "只清缓存，不读缓存内容。action 为 preview 时列出将要清理的应用，不删除。execute 必须 confirm 为 true，并且 packages 是这次预览里的应用，返回回执 id。status 按 id 查询回执。标准模式只清本应用缓存，不需要 Shizuku。增强模式才经 Shizuku 清其他应用缓存。缓存清理不能撤销。没有一键全清。",
                false,
                true,
                schema(new String[0], Json.obj()
                        .put("action", text("preview、execute 或 status。"))
                        .put("mode", text("standard 或 enhanced。"))
                        .put("confirm", bool("execute 时必须为 true。"))
                        .put("packages", Json.obj().put("type", "array").put("description", "要清理的应用包名，必须来自同一次预览。"))
                        .put("id", text("status 要查的回执编号。")))));
        tools.add(tool(
                "station_storage_batch",
                "按批次清理缓存。v 必须为 2。preview 只列出目标，execute 必须 confirm 为 true，status 按 batchId 查询。与清理缓存同一能力和确认限制。不能撤销，没有一键全清。",
                false,
                true,
                schema(new String[0], Json.obj()
                        .put("action", text("preview、execute 或 status。"))
                        .put("v", integer("必须为 2。", 2, 2))
                        .put("mode", text("standard 或 enhanced。"))
                        .put("confirm", bool("execute 时必须为 true。"))
                        .put("previewId", text("预览编号。"))
                        .put("batchId", text("批次编号。"))
                        .put("packages", Json.obj().put("type", "array").put("description", "要清理的应用包名，必须来自同一次预览。")))));
        tools.add(tool("station_media_albums",
                "只读从 MediaStore 读取相册摘要，不递归遍历共享存储。fresh 为 true 时放弃这一页缓存再读。galleryVersion 省略或为 1 时沿用现有摘要，默认 fresh 为 false。整数 2 只接受 galleryVersion 和 fresh，要求快照摘要。版本 1 拒绝 snapshot 和 cursor。两个版本不能混用字段。不进入 Android、Android/data、Android/obb 和回收站。不需要 Shizuku，标准模式和增强模式都能用。",
                true, false, schema(new String[0], Json.obj()
                        .put("fresh", bool("为 true 时，在版本和参数都有效之后放弃图库快照再读。默认 false。"))
                        .put("galleryVersion", Json.obj().put("type", "integer").put("description",
                                "可选整数。省略或 1 是现有摘要。2 读取带快照的摘要。其他整数不支持。布尔、字符串、小数和指数都拒绝。版本 1 拒绝 snapshot 和 cursor。版本 2 只接受 galleryVersion 和 fresh。")))));
        tools.add(tool("station_media_items",
                "只读按时间列出一个相册里的照片和视频，返回路径、名称和时间等元数据，不在列表里嵌缩略图。缩略图用 station_media_thumbnail 一张一张取。版本 1 默认 album 为 all、offset 为 0、limit 为 200、includeAlbums 为 false、fresh 为 false。版本 2 必须带 galleryVersion 和 snapshot，默认 album 为 all、limit 为 36，首页省略 cursor。版本 2 即使 fresh、includeAlbums 为 false 或 offset 为 0 也拒绝。版本 1 拒绝 snapshot 和 cursor。不需要 Shizuku，标准模式和增强模式都能用。",
                true, false, schema(new String[0], Json.obj()
                        .put("album", text("相册 id。版本 1 为 all 或相对目录，默认 all。版本 2 为摘要里的 id，默认 all。"))
                        .put("fresh", bool("仅版本 1。为 true 时，在版本和参数都有效之后放弃图库快照。默认 false。版本 2 拒绝此字段。"))
                        .put("offset", integer("仅版本 1。跳过的条数，默认 0。版本 2 拒绝此字段。", 0, Long.MAX_VALUE))
                        .put("limit", integer("这一页最多多少条。版本 1 默认并最大 200。版本 2 默认 36，最大 200。", 1, MediaLibrary.MAX_ITEMS))
                        .put("includeAlbums", bool("仅版本 1。为 true 时附上相册摘要。默认 false。版本 2 拒绝此字段。"))
                        .put("galleryVersion", Json.obj().put("type", "integer").put("description",
                                "可选整数。省略或 1 使用 offset 和 limit。2 必须带 snapshot，并用 cursor 翻页。其他整数不支持。布尔、字符串、小数和指数都拒绝。"))
                        .put("snapshot", text("版本 2 必填，32 位小写十六进制。版本 1 拒绝此字段。"))
                        .put("cursor", text("上一页原样返回的 nextCursor。版本 2 首页省略。版本 1 拒绝此字段。")))));
        tools.add(tool("station_media_thumbnail",
                "由手机生成缩略图。format 为 jpeg 时返回 base64，默认 PNG 返回 png。解不了原图时返回占位，decoded 为 false。不读取 Android/data。不需要 Shizuku。",
                true, false, schema(new String[] {"path"}, Json.obj().put("path", text("照片或视频路径。")))));
        tools.add(tool("station_media_delete",
                "把一张照片或一个视频移入回收站，不永久删除。返回回收项编号 id。不需要 Shizuku，标准模式和增强模式都能用。",
                false, true, schema(new String[] {"path"}, Json.obj().put("path", text("照片或视频路径。")))));
        tools.add(tool("station_apps_list",
                "只读列出应用的名称、包名、版本、是否系统应用、是否有系统更新、安装包大小、启用状态和图标。用量统计拿不到时 lastUsed 为空。关键包带 guardReason。不需要 Shizuku。",
                true, false, schema(new String[0], Json.obj())));
        tools.add(tool("station_apps_pin_group", "把一个应用分组固定到手机桌面。已经固定的只更新。新的会请求桌面添加；Shizuku 可用时点掉确认窗里的添加。", false, false,
                schema(new String[] {"title", "packages"}, Json.obj().put("title", text("分组名称"))
                        .put("packages", Json.obj().put("type", "array").put("items", text("应用包名"))))));
        tools.add(tool("station_apps_uninstall",
                "卸载一个普通应用，或在 updates 为 true 时卸载系统应用的更新。confirm 必须为 true。没有 Shizuku 时只打开系统确认。Shizuku 已授权时执行 pm uninstall --user 0，不保留数据；没卸掉且系统确认还在时点一次。点不到就停，并说明手机还在等确认。不能整包卸载系统应用。关键包拒绝。返回回执 id。action 为 status 时按 id 查询，不卸载。",
                false, true, schema(new String[] {"package", "confirm"}, Json.obj()
                        .put("package", text("应用包名。"))
                        .put("mode", text("standard 或 enhanced。"))
                        .put("confirm", bool("必须为 true。"))
                        .put("updates", bool("true 时只卸载系统应用的更新。"))
                        .put("action", text("status 时只查询回执。"))
                        .put("id", text("回执编号。")))));
        tools.add(tool("station_apps_set_enabled",
                "增强模式经 Shizuku 冻结或解冻应用。标准模式拒绝。关键包拒绝冻结，已冻结的关键包可以解冻。confirm 必须为 true。返回回执 id。不读取应用私有数据。",
                false, true, schema(new String[] {"package", "enabled", "confirm"}, Json.obj()
                        .put("package", text("应用包名。"))
                        .put("enabled", bool("true 解冻，false 冻结。"))
                        .put("mode", text("必须是 enhanced。"))
                        .put("confirm", bool("必须为 true。")))));
        tools.add(tool("station_apps_open",
                "在手机上打开一个有桌面入口的应用。不需要 Shizuku，也不需要 confirm。打不开时说明原因。",
                false, false, schema(new String[] {"package"}, Json.obj().put("package", text("应用包名。")))));
        tools.add(tool("station_apps_force_stop",
                "增强模式经 Shizuku 强行停止一个应用。标准模式拒绝。关键包拒绝。confirm 必须为 true。返回回执 id。",
                false, true, schema(new String[] {"package", "confirm"}, Json.obj()
                        .put("package", text("应用包名。"))
                        .put("mode", text("必须是 enhanced。"))
                        .put("confirm", bool("必须为 true。")))));
        tools.add(tool("station_apps_clear",
                "增强模式经 Shizuku 清除一个应用的数据。标准模式拒绝。关键包拒绝。confirm 必须为 true。不能撤销。返回回执 id。",
                false, true, schema(new String[] {"package", "confirm"}, Json.obj()
                        .put("package", text("应用包名。"))
                        .put("mode", text("必须是 enhanced。"))
                        .put("confirm", bool("必须为 true。")))));
        tools.add(tool("station_activity_list",
                "只读列出已有回执。来源是人、Mac 名或 AI 客户端名。剪贴板正文和通知正文不入库。带 id 时只查这一张，不重新执行。不需要 Shizuku。",
                true, false, schema(new String[0], Json.obj().put("id", text("回执编号。省略则列出最近的记录。")))));
        tools.add(tool("station_camera_sources",
                "只读列出应用内摄像头。标准模式使用 CameraManager，要在手机上确认。增强模式的 scrcpy 摄像头源未验证。不提供系统虚拟摄像头。实时画面复用屏幕桥，不绕过 FLAG_SECURE。",
                true, false, schema(new String[0], Json.obj())));
        tools.add(tool("station_camera_snapshot",
                "在手机确认后请求拍一张。confirm 为 false 时拒绝。拍摄结果的目标目录是 Pictures/手机工位。这一步在没有真机拍照时 saved 为 false，并返回回执编号。不需要 Shizuku。",
                false, false, schema(new String[] {"source", "confirm"}, Json.obj()
                        .put("source", text("back 或 front。"))
                        .put("confirm", bool("手机确认后才为 true。"))
                        .put("sourceKind", text("person、mac 或 ai。"))
                        .put("sourceName", text("来源名称。")))));
        tools.add(tool(
                "station_device_status",
                "只读：连接类型、电量、是否在充电、响铃模式、Wi-Fi 是否连着、USB 调试和无线调试开关、息屏时间和充电时常亮，以及剩余空间。不读 Wi-Fi 名字。",
                true,
                false,
                schema(new String[0], Json.obj())));
        tools.add(tool(
                "station_stay_awake",
                "保持亮屏的开或关。on 为 true 时息屏设为 2147483647 毫秒，充电（交流电、USB、无线充）时不熄屏。false 恢复开启前保存的设置，保留用户中途手动改过的值；旧版无记录常亮回退到 60 秒/充电掩码 0。",
                false,
                false,
                schema(new String[] {"on"}, Json.obj().put("on", bool("true 打开，false 恢复。")))));
        tools.add(tool("station_controls_status",
                "只读：已验证机型、保持亮屏和手电筒实际状态，以及远程截屏、亮屏和手电筒是否可用。可能连接只读的 Shizuku 手电筒状态服务，不开灯、不截屏、不申请权限。",
                true, false, schema(new String[0], Json.obj())));
        tools.add(tool("station_screen_capture",
                "通过已运行且授权的 Shizuku 截取当前画面，返回临时 PNG 路径、大小、targetVersion 与 SHA-256。仅在用户要求截屏时调用；安全界面仍可能是黑屏。requestId 为新的 UUID，已有编号拒绝重拍。文件最多 32 MiB，用文件读取工具下载后调用 release；结果未知时先按该编号核实文件，不重拍。",
                false, false, schema(new String[] {"requestId"}, Json.obj().put("requestId", text("本次截图的 UUID，不得重用。")))));
        tools.add(tool("station_screen_capture_status", "按原截图 UUID 查询已有 PNG，用于应答丢失后的恢复，不重新截屏。",
                true, false, schema(new String[] {"requestId"}, Json.obj().put("requestId", text("原截图 UUID。")))));
        tools.add(tool("station_screen_capture_release",
                "删除本次 UUID 对应的临时截图，不进回收站。只用于下载完成后清理本次截图。",
                false, true, schema(new String[] {"requestId"}, Json.obj().put("requestId", text("已下载截图的 UUID。")))));
        tools.add(tool("station_find_phone", "响铃找手机：on 开始，false 停止。静音及振动模式仍通过闹钟通道播放，最多 30 秒。仅在用户明确要求时调用；结果未知只查状态，不重放。",
                false, false, schema(new String[] {"on"}, Json.obj().put("on", bool("true 响铃，false 停止。")))));
        tools.add(tool("station_torch",
                "通过已授权的 Shizuku 持续控制手电筒，返回实际状态。on 为 true 开灯，false 关灯。仅在用户要求时调用。手机工位或 Shizuku 停止、升级后灯会关闭，不自动重开；断线后只核实状态，不重放开关。",
                false, false, schema(new String[] {"on"}, Json.obj().put("on", bool("true 开灯，false 关灯。")))));
        tools.add(tool(
                "station_shell_status",
                "只读：Shizuku 是否安装、运行及授权，shell/root 身份和不可用时的处理方法。不启动服务，不弹授权框。",
                true,
                false,
                schema(new String[0], Json.obj())));
        tools.add(tool("station_shell_start", "提交 Shizuku shell 后台任务。jobId 必须新建并预先保存；同编号同参数去重，不同参数拒绝。丢失应答后只查询原编号，不重做。",
                false, true, schema(new String[] {"jobId", "command"}, Json.obj()
                        .put("jobId", text("32 位小写十六进制唯一编号。"))
                        .put("command", text("用户要求执行的手机 shell 命令。"))
                        .put("timeoutMs", integer("超时毫秒数。", 100, 60000))
                        .put("maxOutputBytes", integer("总输出保留上限。", 1, 65536)))));
        tools.add(tool("station_screen_open", "明确要求实时投屏时，启动独立视频会话。先保存 sessionId；回执保留 24 小时，同编号不重建。使用 screen_status 查询，断线后结束采集，不自动恢复。", false, false, schema(new String[] {"sessionId"}, Json.obj().put("sessionId", text("投屏 UUID")))));
        tools.add(tool("station_screen_status", "只读查询原投屏状态和已发送视频帧数，不重新采集。", true, false, schema(new String[] {"sessionId"}, Json.obj().put("sessionId", text("投屏 UUID")))));
        tools.add(tool("station_screen_close", "结束原实时投屏并清理采集进程，可重复关闭。", false, false, schema(new String[] {"sessionId"}, Json.obj().put("sessionId", text("投屏 UUID")))));
        tools.add(tool("station_terminal_open", "创建交互式 Shizuku PTY，立即返回创建任务回执。预先保存 sessionId；同编号不会重建。用 terminal_read 查询原会话。仅在用户要求终端时调用。最多 2 个会话，断线 60 秒或运行 1 小时后清理进程。",
                false, true, schema(new String[] {"sessionId"}, Json.obj().put("sessionId", text("32 位小写十六进制唯一编号。"))
                        .put("columns", integer("列数，默认 80。", 20, 500)).put("rows", integer("行数，默认 24。", 5, 200)))));
        tools.add(tool("station_terminal_read", "读取原终端输出与输入序号，不创建会话，不消耗输出。offset 是字节游标；返回十六进制、nextOffset 与丢失字节数。定期读取维持 60 秒会话租期。手机或 Shizuku 重启后不恢复执行。",
                true, false, schema(new String[] {"sessionId"}, Json.obj().put("sessionId", text("原会话编号。"))
                        .put("offset", integer("输出字节游标，默认 0。", 0, Long.MAX_VALUE)))));
        tools.add(tool("station_terminal_input", "向原终端写入 1–4096 字节；sequence 从 0 连续递增。应答丢失后只读查询 nextInputSequence，不重发。Ctrl-C 为 03，回车为 0d。拥有 shell/root 能力，只发送用户要求的输入。",
                false, true, schema(new String[] {"sessionId", "sequence", "hex"}, Json.obj().put("sessionId", text("原会话编号。"))
                        .put("sequence", integer("输入序号。", 0, Long.MAX_VALUE)).put("hex", text("原始输入字节的十六进制。")))));
        tools.add(tool("station_terminal_resize", "调整原终端尺寸并通知前台进程，不创建会话。",
                false, false, schema(new String[] {"sessionId", "columns", "rows"}, Json.obj().put("sessionId", text("原会话编号。"))
                        .put("columns", integer("列数。", 20, 500)).put("rows", integer("行数。", 5, 200)))));
        tools.add(tool("station_terminal_close", "关闭原终端并清理该会话的前台和后台进程，不重新执行输入。可重复关闭同一编号。",
                false, true, schema(new String[] {"sessionId"}, Json.obj().put("sessionId", text("原会话编号。")))));
        tools.add(tool("station_screen_capture_start", "提交一次截图后台任务，立即返回任务回执，不等待 screencap。丢失应答后只查询原编号或原截图，不重拍。",
                false, false, schema(new String[] {"jobId", "requestId"}, Json.obj()
                        .put("jobId", text("32 位小写十六进制唯一任务编号。"))
                        .put("requestId", text("截图 UUID。")))));
        tools.add(tool("station_operation_status", "只读查询原任务状态与短期结果。应用重起后未完成任务为结果未知，不重新执行。",
                true, false, schema(new String[] {"jobId"}, Json.obj().put("jobId", text("原任务编号。")))));
        tools.add(tool(
                "station_shell_exec",
                "通过已授权的 Shizuku 13+ 执行手机 shell 命令，本地和远程均可用。"
                        + "可修改系统或删除文件；只执行用户要求的操作。"
                        + "返回 stdout、stderr、exitCode、timedOut、outputTruncated、uid 和 identity。"
                        + "默认 10 秒，最多 60 秒；输出按 UTF-8 返回，总共最多保留 65536 字节。"
                        + "无交互输入；结束或超时会清理同一进程组，不保留后台任务。"
                        + "超时或连接中断时操作可能已生效，不要自动重做。",
                false,
                true,
                schema(new String[] {"command"}, Json.obj()
                        .put("command", text("交给 /system/bin/sh -c 的命令，最多 16384 字。"))
                        .put("timeoutMs", integer("超时毫秒数；默认 10000。", 100, 60000))
                        .put("maxOutputBytes", integer("stdout 和 stderr 合计保留的字节数；默认 32768。", 1, 65536)))));
        tools.add(tool(
                "station_notify",
                "发一条会话提醒。显示最新一条或逐条保留，由手机工位的设置 → 通知 → 显示方式决定。通知本身不发声，铃声走媒体音量。agent 只认 Grok、Claude、Codex。",
                false,
                false,
                schema(new String[] {"title", "text"}, Json.obj()
                        .put("title", text("标题。不能是空的，最多 200 字。"))
                        .put("text", text("内容。不能是空的，最多 4000 字。"))
                        .put("agent", text("Grok、Claude 或 Codex。省略或认不出时左侧仍是手机工位。"))
                        .put("sound", text("可选的手机铃声文件路径或 content URI；省略时沿用应用里的铃声选择。")))));
        tools.add(tool(
                "station_clipboard_set",
                "把一段文字放进手机剪贴板，盖掉原来的内容。最多 100000 字。",
                false,
                true,
                schema(new String[] {"text"}, Json.obj().put("text", text("要放进去的文字。")))));
        tools.add(tool("station_clipboard_get", "读取手机当前文字剪贴板。后台读取需要已启动并授权的 Shizuku；敏感内容与锁屏时不返回文字。",
                true, false, schema(new String[] {}, Json.obj())));
        tools.add(tool("station_clipboard_state", "读取共享设置、两端预览和 Mac 在线状态。refresh 为 true 时只读刷新手机当前内容，不更新 Mac 版本也不写剪贴板。",
                true, false, schema(new String[] {}, Json.obj().put("refresh", bool("只读刷新手机当前内容。")))));
        tools.add(tool("station_clipboard_configure", "开启或关闭剪贴板共享及自动双向同步。关闭共享会清除内存预览并停止后台剪贴板服务。",
                false, false, schema(new String[] {}, Json.obj().put("shared", bool("是否共享。"))
                        .put("automatic", bool("是否自动双向同步。"))
                        .put("images", bool("是否将新复制的 Mac 图片保存到手机相册，默认关闭。")))));
        tools.add(tool("station_clipboard_exchange", "手机工位 Mac 客户端的剪贴板交换：共享关闭时不读；自动同步开启且版本一致时可写手机剪贴板。首次连接只建立基线。",
                false, true, schema(new String[] {}, Json.obj()
                        .put("clientId", text("Mac 本次运行的客户端标识。"))
                        .put("macVersion", text("Mac 剪贴板变化标识。"))
                        .put("macKind", text("text、image、empty、unsupported、sensitive、oversize。"))
                        .put("macText", text("macKind 为 text 时的文字，最多 100000 字。"))
                        .put("macImage", text("macKind 为 image 时可提供 PNG Base64，最多 4 MB。仅图片同步开启且新复制时保存到相册；不回传图片。"))
                        .put("phoneVersion", text("上次收到的手机版本，首次连接或长时间断线时省略。"))
                        .put("resume", bool("只读核对后恢复 30 秒内的新复制；未知结果的旧请求不得重放。")))));
        tools.add(tool(
                "station_file_open",
                "用系统查看器打开一个已有的普通文件。打不开时在下拉栏留一条，点一下打开。不改文件。",
                false,
                false,
                schema(new String[] {"path"}, Json.obj().put("path", text("文件。")))));
        tools.add(tool("station_notification_status", "只读：手机通知同步开关、通知使用权、监听状态、已选应用数量和 Mac 在线状态。不返回通知内容，也不建立接收会话。",
                true, false, schema(new String[] {}, Json.obj())));
        tools.add(tool("station_notification_icon", "只读：返回已选择应用的 96 像素 PNG 图标，不读取通知正文。需要已开启同步并授予通知使用权；未选择的应用返回 available: false。省略包名时返回第一个已选应用，供横幅预览。",
                true, false, schema(new String[] {}, Json.obj().put("packageName", text("手机端已选择的应用包名；预览时可省略。")))));
        tools.add(tool("station_notification_configure", "开启或关闭手机通知到 Mac 的同步。应用白名单只能在手机设置中选择；不授予系统通知使用权。关闭或改变选择会清除待收内容。",
                false, false, schema(new String[] {"enabled"}, Json.obj().put("enabled", bool("是否同步手机通知。")))));
        tools.add(tool("station_notification_poll", "Mac 客户端接收已选应用的新通知。只返回在线接收会话中的短期内容；首次连接、断线和设置变化只建立基线，不补发旧通知。会更新接收会话，不作为只读探测，也不自动重放。",
                false, false, schema(new String[] {"clientId"}, Json.obj()
                        .put("clientId", text("Mac 本次运行的客户端标识，最多 128 字。"))
                        .put("cursor", text("上次成功处理的 cursor；首次或断线后省略。")))));
        return tools;
    }

    private static Json tool(
            String name, String description, boolean readOnly, boolean destructive, Json inputSchema) {
        return Json.obj()
                .put("name", name)
                .put("description", description)
                .put("inputSchema", inputSchema)
                .put("annotations", Json.obj()
                        .put("readOnlyHint", readOnly)
                        .put("destructiveHint", destructive));
    }

    private static Json schema(String[] required, Json properties) {
        Json schema = Json.obj().put("type", "object").put("properties", properties);
        if (required.length > 0) {
            Json names = Json.arr();
            for (int i = 0; i < required.length; i++) {
                names.add(Json.str(required[i]));
            }
            schema.put("required", names);
        }
        return schema;
    }

    private static Json text(String description) {
        return Json.obj().put("type", "string").put("description", description);
    }

    private static Json bool(String description) {
        return Json.obj().put("type", "boolean").put("description", description);
    }

    private static Json integer(String description, long min, long max) {
        return Json.obj()
                .put("type", "integer")
                .put("description", description)
                .put("minimum", min)
                .put("maximum", max);
    }

    static Json toolOk(Json payload) {
        return Json.obj().put("content", Json.arr().add(textContent(payload.emit())));
    }

    static Json toolError(String message) {
        return Json.obj()
                .put("content", Json.arr().add(textContent(Json.obj().put("error", message).emit())))
                .put("isError", true);
    }

    /** Gallery business failure. The text object carries the stable code from the fixed map. */
    static Json toolError(GalleryContract.Fault error) {
        return GalleryWire.failure(error == null ? null : error.code);
    }

    private static Json batchError(StorageClean.BatchFault error) {
        Json inner = Json.obj().put("error", error.getMessage()).put("code", error.code);
        if (error.batchId != null) {
            inner.put("batchId", error.batchId);
        }
        return Json.obj()
                .put("content", Json.arr().add(textContent(inner.emit())))
                .put("isError", true);
    }

    private static Json textContent(String text) {
        return Json.obj().put("type", "text").put("text", text);
    }

    private static String path(Json args) {
        String value = optional(args, "path");
        return value == null ? "" : value;
    }

    private static String required(Json args, String key) {
        String value = optional(args, key);
        if (value == null) {
            throw new IllegalArgumentException("需要 " + key);
        }
        return value;
    }

    private static String optional(Json args, String key) {
        Json value = args.get(key);
        if (value == null || value.isNull()) {
            return null;
        }
        return value.string();
    }

    private static String version(Json args) {
        String value = optional(args, "targetVersion");
        if (value == null || value.isEmpty()) {
            return null;
        }
        return value;
    }

    private static boolean boolOrFalse(Json args, String key) {
        Json value = args.get(key);
        if (value == null || value.isNull()) {
            return false;
        }
        return value.boolValue();
    }

    private static java.util.List<String> stringList(Json args, String key) {
        Json value = args.get(key);
        java.util.List<String> names = new java.util.ArrayList<>();
        if (value == null || value.isNull()) {
            return names;
        }
        if (!value.isArray()) {
            throw new IllegalArgumentException(key + " 要是数组");
        }
        for (Json item : value.array()) {
            names.add(item.string());
        }
        return names;
    }

    private static boolean requiredBool(Json args, String key) {
        Json value = args.get(key);
        if (value == null || value.isNull()) {
            throw new IllegalArgumentException("需要 " + key);
        }
        return value.boolValue();
    }

    private static long optionalLong(Json args, String key, long fallback) {
        Json value = args.get(key);
        if (value == null || value.isNull()) {
            return fallback;
        }
        return value.longValue();
    }

    private static int optionalInt(Json args, String key, int fallback) {
        long value = optionalLong(args, key, fallback);
        if (value > Integer.MAX_VALUE || value < Integer.MIN_VALUE) {
            throw new IllegalArgumentException(key + " 超出范围");
        }
        return (int) value;
    }

    private static Reply rpc(Json id, Json result) {
        return new Reply(200, Json.obj()
                .put("jsonrpc", "2.0")
                .put("id", id)
                .put("result", result)
                .emit());
    }

    private static Reply rpcError(Json id, int code, String message) {
        return rpcError(id, code, message, null);
    }

    private static Reply rpcError(Json id, int code, String message, Json data) {
        Json error = Json.obj().put("code", code).put("message", message);
        if (data != null) { error.put("data", data); }
        return new Reply(200, Json.obj()
                .put("jsonrpc", "2.0")
                .put("id", id == null ? Json.nul() : id)
                .put("error", error)
                .emit());
    }

    /** 工具名不在这版协议里。和参数错误分开，调用方按 data.code 判断，不看文案。 */
    static final class UnknownTool extends RuntimeException {
        UnknownTool() { super("没有这个工具"); }
    }

    static final class Reply {
        final int status;
        final String body;

        Reply(int status, String body) {
            this.status = status;
            this.body = body == null ? "" : body;
        }
    }

}
