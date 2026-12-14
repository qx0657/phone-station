package dev.phonestation;

/** AI-facing tools. App sessions are not in this list. */
final class McpCatalog {
    private McpCatalog() {}

    static Json tools() {
        Json tools = Json.arr();
        tools.add(tool("device_list", "List paired phones.", true, false, schema(new String[] {}, props())));
        tools.add(tool("device_status", "Read battery, storage, and control state.", true, false, schema(new String[] {}, props())));
        tools.add(tool("files_list", "List a directory or search file names.", true, false,
                schema(new String[] {"path"}, props().put("path", text("Directory path.")).put("action", text("list or search.")).put("query", text("Name query when action is search.")))));
        tools.add(tool("files_stat", "Read file metadata.", true, false,
                schema(new String[] {"path"}, props().put("path", text("File path.")))));
        tools.add(tool("files_read", "Read a file as text or bytes.", true, false,
                schema(new String[] {"path"}, props().put("path", text("File path.")).put("action", text("text or bytes.")))));
        tools.add(tool("files_write", "Write or append text.", false, true,
                schema(new String[] {"path"}, props().put("path", text("File path.")).put("text", text("Text to write.")).put("action", text("write or append.")))));
        tools.add(tool("files_edit", "Replace text in a file.", false, true,
                schema(new String[] {"path"}, props().put("path", text("File path.")).put("find", text("Text to find.")).put("replace", text("Replacement.")))));
        tools.add(tool("files_manage", "Move, copy, or delete a file or directory.", false, true,
                schema(new String[] {"path", "action"}, props().put("path", text("Source path.")).put("action", text("delete, move, copy, mkdir, or rmdir.")).put("to", text("Destination for move or copy.")))));
        tools.add(tool("files_grep", "Search text inside files.", true, false,
                schema(new String[] {"path", "query"}, props().put("path", text("Directory path.")).put("query", text("Text to find.")))));
        tools.add(tool("files_transfer", "Read or write file bytes.", false, true,
                schema(new String[] {"path"}, props().put("path", text("File path.")).put("action", text("pull or push.")))));
        tools.add(tool("trash_list", "List the shared-storage recycle bin. Items older than 30 days are marked expired and are not deleted here.", true, false,
                schema(new String[] {}, props())));
        tools.add(tool("trash_put", "Move a shared-storage file or directory into the recycle bin and return its receipt id. Does not use Shizuku.", false, true,
                schema(new String[] {"path"}, props().put("path", text("File or directory path.")))));
        tools.add(tool("trash_restore", "Restore one recycle-bin item when the original path is free. Returns the same receipt id. Does not use Shizuku.", false, false,
                schema(new String[] {"id"}, props().put("id", text("Receipt id from trash_put or trash_list.")))));
        tools.add(tool("trash_purge", "Permanently delete one recycle-bin item. confirm must be true. Returns the same receipt id. Does not use Shizuku.", false, true,
                schema(new String[] {"id", "confirm"}, props().put("id", text("Receipt id.")).put("confirm", bool("Must be true.")))));
        tools.add(tool("storage_scan", "Read shared-storage usage and cleanup suggestions. Does not delete or browse Android/data contents.", true, false,
                schema(new String[] {}, props())));
        tools.add(tool("storage_clean", "Preview or clear app cache only. Standard mode clears this app. Enhanced mode uses Shizuku for other apps. Cache cleanup cannot be undone.", false, true,
                schema(new String[] {}, props().put("action", text("preview, execute, or status.")).put("mode", text("standard or enhanced.")).put("confirm", bool("Must be true for execute.")).put("packages", Json.obj().put("type", "array").put("description", "Package names from the preview.")).put("id", text("Receipt id for status.")))));
        tools.add(tool("storage_batch", "Preview, execute, or read one cache-clean batch. Same capability and confirmation rule as storage_clean. Cleanup cannot be undone.", false, true,
                schema(new String[] {}, props()
                        .put("action", text("preview, execute, or status."))
                        .put("v", integer("Must be 2."))
                        .put("mode", text("standard or enhanced."))
                        .put("confirm", bool("Must be true for execute."))
                        .put("previewId", text("Preview id."))
                        .put("batchId", text("Batch id."))
                        .put("packages", Json.obj().put("type", "array").put("description", "Package names from the preview.")))));
        tools.add(tool("media_albums", "List photo and video albums in shared storage. Does not enter Android/data. Omit galleryVersion or pass 1 for the current summary, with fresh defaulting to false. Integer 2 accepts only galleryVersion and fresh. Version 1 rejects snapshot and cursor. The two versions do not share fields.", true, false,
                schema(new String[] {}, props()
                        .put("fresh", bool("Version 1 only. True drops the saved snapshot after the version and arguments are valid. Defaults to false."))
                        .put("galleryVersion", integer("Optional. Omitted or 1 is the current summary. 2 requests a snapshot summary. Any other integer is unsupported. Booleans, strings, decimals, and exponents are rejected. Version 1 rejects snapshot and cursor. Version 2 accepts only galleryVersion and fresh.")))));
        tools.add(tool("media_items", "List photo and video metadata in one album, newest first. The list does not include thumbnails. Version 1 defaults are album all, offset 0, limit 200, includeAlbums false, and fresh false. Version 2 requires galleryVersion and snapshot, defaults album to all and limit to 36, and omits cursor on the first page. Version 2 rejects fresh, includeAlbums, and offset even when those values are false or 0. Version 1 rejects snapshot and cursor.", true, false,
                schema(new String[] {}, props()
                        .put("album", text("Album id. Version 1 uses all or a relative directory and defaults to all. Version 2 uses an id from the summary and defaults to all."))
                        .put("fresh", bool("Version 1 only. True drops the saved snapshot after the version and arguments are valid. Defaults to false. Version 2 rejects this field."))
                        .put("offset", integer("Version 1 only. Items to skip. Defaults to 0. Version 2 rejects this field."))
                        .put("limit", integer("Page size. Version 1 defaults to 200. Version 2 defaults to 36. Maximum 200."))
                        .put("includeAlbums", bool("Version 1 only. True attaches the album summary. Defaults to false. Version 2 rejects this field."))
                        .put("galleryVersion", integer("Optional. Omitted or 1 uses offset and limit. 2 requires snapshot and pages with cursor. Any other integer is unsupported. Booleans, strings, decimals, and exponents are rejected."))
                        .put("snapshot", text("Required for version 2. 32 lowercase hex characters. Version 1 rejects this field."))
                        .put("cursor", text("The previous nextCursor. Omit it on the first version 2 page. Version 1 rejects this field.")))));
        tools.add(tool("media_thumbnail", "Phone-generated PNG thumbnail. decoded is false when the original could not be decoded.", true, false, schema(new String[] {"path"}, props().put("path", text("Photo or video path.")))));
        tools.add(tool("media_delete", "Move one photo or video into the recycle bin and return its receipt id. Does not permanently delete.", false, true, schema(new String[] {"path"}, props().put("path", text("Photo or video path.")))));
        tools.add(tool("apps_list", "List installed apps. Usage time is empty when usage access is not granted. Critical packages include guardReason.", true, false, schema(new String[] {}, props())));
        tools.add(tool("apps_pin_group", "Request a launcher shortcut for one app group. An existing shortcut is updated. A new one asks the launcher to pin it; Shizuku can tap the add button. The shortcut icon is a folder preview.", false, false,
                schema(new String[] {"title", "packages"}, props().put("title", text("Group name.")).put("packages", Json.obj().put("type", "array").put("items", text("Package name."))))));
        tools.add(tool("apps_uninstall", "Uninstall one ordinary app, or uninstall updates when updates is true. Without Shizuku this opens the system confirm dialog. With Shizuku it runs pm uninstall --user 0 and deletes app data; if a system confirm remains, it taps once. If it cannot tap, the phone is still waiting. Whole system packages cannot be removed. confirm must be true.", false, true, schema(new String[] {"package", "confirm"}, props().put("package", text("Package name.")).put("mode", text("standard or enhanced.")).put("confirm", bool("Must be true.")).put("updates", bool("True uninstalls a system app update.")).put("action", text("status queries a receipt.")).put("id", text("Receipt id.")))));
        tools.add(tool("apps_set_enabled", "Enhanced mode freezes or unfreezes one app through Shizuku. Standard mode is refused. Critical packages cannot be frozen. confirm must be true.", false, true, schema(new String[] {"package", "enabled", "confirm"}, props().put("package", text("Package name.")).put("enabled", bool("True unfreezes.")).put("mode", text("enhanced.")).put("confirm", bool("Must be true.")))));
        tools.add(tool("apps_open", "Open one app that has a launcher entry. Does not use Shizuku.", false, false, schema(new String[] {"package"}, props().put("package", text("Package name.")))));
        tools.add(tool("apps_force_stop", "Enhanced mode force-stops one app through Shizuku. Standard mode is refused. Critical packages are refused. confirm must be true.", false, true, schema(new String[] {"package", "confirm"}, props().put("package", text("Package name.")).put("mode", text("enhanced.")).put("confirm", bool("Must be true.")))));
        tools.add(tool("apps_clear", "Enhanced mode clears one app's data through Shizuku. Standard mode is refused. Critical packages are refused. confirm must be true. This cannot be undone.", false, true, schema(new String[] {"package", "confirm"}, props().put("package", text("Package name.")).put("mode", text("enhanced.")).put("confirm", bool("Must be true.")))));
        tools.add(tool("activity_list", "Read receipt activity. Clipboard and notification bodies are omitted. Optional id looks up one receipt and does not run it again.", true, false, schema(new String[] {}, props().put("id", text("Receipt id.")))));
        tools.add(tool("camera_sources", "List in-app cameras. Standard mode uses CameraManager and needs confirmation on the phone. Enhanced scrcpy is not verified. No virtual camera.", true, false, schema(new String[] {}, props())));
        tools.add(tool("camera_snapshot", "Request one camera snapshot after the phone confirms. The picture is not saved by this computer call. Destination is Pictures/手机工位.", false, false, schema(new String[] {"source", "confirm"}, props().put("source", text("back or front.")).put("confirm", bool("Must be true only after the phone confirms.")).put("sourceKind", text("person, mac, or ai.")).put("sourceName", text("Who asked.")))));
        tools.add(tool("app_install", "Install an APK that is already on the phone.", false, true,
                schema(new String[] {"path"}, props().put("path", text("APK path.")))));
        tools.add(tool("screenshot", "Capture the current screen.", false, false,
                schema(new String[] {}, props().put("action", text("now or start.")))));
        tools.add(tool("shell_run", "Run a Shizuku shell command.", false, true,
                schema(new String[] {"command"}, props().put("command", text("Command.")).put("action", text("run or start.")))));
        tools.add(tool("clipboard_read", "Read the phone text clipboard.", true, false, schema(new String[] {}, props())));
        tools.add(tool("clipboard_write", "Replace the phone text clipboard.", false, true,
                schema(new String[] {"text"}, props().put("text", text("Clipboard text.")))));
        tools.add(tool("phone_alert", "Show a notification on the phone.", false, false,
                schema(new String[] {"text"}, props().put("text", text("Notification text.")).put("title", text("Title.")).put("agent", text("Sender.")).put("sound", text("Sound path.")))));
        tools.add(tool("device_control", "Change stay-awake, torch, find-phone ringing, or open a file.", false, false,
                schema(new String[] {"action"}, props().put("action", text("awake, torch, find_phone, or open.")).put("on", bool("Desired state.")).put("path", text("File path when action is open.")))));
        tools.add(tool("task_status", "Read one existing task receipt.", true, false,
                schema(new String[] {"id"}, props().put("id", text("Receipt id.")))));
        return tools;
    }

    static void authorizeVisible(StationHost host, String name) {
        if (!"device_control".equals(name)) { host.authorize(gate(name)); return; }
        FileFailure denied = null;
        for (String tool : new String[] {"station_stay_awake", "station_torch", "station_find_phone", "station_file_open"}) {
            try { host.authorize(tool); return; } catch (FileFailure error) { denied = error; }
        }
        throw denied;
    }

    /** Permission name used to decide whether the tool appears. */
    static String gate(String name) {
        switch (name) {
            case "device_list": case "device_status": return "station_device_status";
            case "files_list": return "station_file_list";
            case "files_stat": return "station_file_stat";
            case "files_read": return "station_file_read_text";
            case "files_write": return "station_file_write_text";
            case "files_edit": return "station_file_replace_text";
            case "files_manage": return "station_file_delete";
            case "files_grep": return "station_file_search_text";
            case "files_transfer": return "station_file_read_bytes";
            case "trash_list": return "station_trash_list";
            case "trash_put": return "station_trash_put";
            case "trash_restore": return "station_trash_restore";
            case "trash_purge": return "station_trash_purge";
            case "storage_scan": return "station_storage_scan";
            case "storage_clean": return "station_storage_clean";
            case "storage_batch": return "station_storage_batch";
            case "media_albums": return "station_media_albums";
            case "media_items": return "station_media_items";
            case "media_thumbnail": return "station_media_thumbnail";
            case "media_delete": return "station_media_delete";
            case "apps_list": return "station_apps_list";
            case "apps_uninstall": return "station_apps_uninstall";
            case "apps_pin_group": return "station_apps_pin_group";
            case "apps_set_enabled": return "station_apps_set_enabled";
            case "apps_open": return "station_apps_open";
            case "apps_force_stop": return "station_apps_force_stop";
            case "apps_clear": return "station_apps_clear";
            case "activity_list": return "station_activity_list";
            case "camera_sources": return "station_camera_sources";
            case "camera_snapshot": return "station_camera_snapshot";
            case "app_install": case "shell_run": return "station_shell_exec";
            case "screenshot": return "station_screen_capture";
            case "clipboard_read": return "station_clipboard_get";
            case "clipboard_write": return "station_clipboard_set";
            case "phone_alert": return "station_notify";
            case "device_control": return "station_stay_awake";
            case "task_status": return "station_operation_status";
            default: return null;
        }
    }

    /** Existing handler for one call. Null when the name is not in this catalog. */
    static String legacy(String name, Json args) {
        String action = "";
        if (args != null && args.get("action") != null && args.get("action").isString()) {
            action = args.get("action").string();
        }
        switch (name) {
            case "device_list": case "device_status": return "station_device_status";
            case "files_list": return "search".equals(action) ? "station_file_search" : "station_file_list";
            case "files_stat": return "station_file_stat";
            case "files_read": return "bytes".equals(action) ? "station_file_read_bytes" : "station_file_read_text";
            case "files_write":
                switch (action) {
                    case "append": return "station_file_append_text";
                    case "bytes": return "station_file_write_bytes";
                    case "append-bytes": return "station_file_append_bytes";
                    case "truncate": return "station_file_truncate_bytes";
                    default: return "station_file_write_text";
                }
            case "files_edit": return "patch".equals(action) ? "station_file_patch_bytes" : "station_file_replace_text";
            case "files_manage":
                switch (action) {
                    case "move": return "station_file_move";
                    case "copy": return "station_file_copy";
                    case "mkdir": return "station_file_create_directory";
                    case "rmdir": return "station_file_delete_directory";
                    default: return "station_file_delete";
                }
            case "files_grep": return "station_file_search_text";
            case "files_transfer": return "push".equals(action) ? "station_file_write_bytes" : "station_file_read_bytes";
            case "trash_list": return "station_trash_list";
            case "trash_put": return "station_trash_put";
            case "trash_restore": return "station_trash_restore";
            case "trash_purge": return "station_trash_purge";
            case "storage_scan": return "station_storage_scan";
            case "storage_clean": return "station_storage_clean";
            case "storage_batch": return "station_storage_batch";
            case "media_albums": return "station_media_albums";
            case "media_items": return "station_media_items";
            case "media_thumbnail": return "station_media_thumbnail";
            case "media_delete": return "station_media_delete";
            case "apps_list": return "station_apps_list";
            case "apps_uninstall": return "station_apps_uninstall";
            case "apps_pin_group": return "station_apps_pin_group";
            case "apps_set_enabled": return "station_apps_set_enabled";
            case "apps_open": return "station_apps_open";
            case "apps_force_stop": return "station_apps_force_stop";
            case "apps_clear": return "station_apps_clear";
            case "activity_list": return "station_activity_list";
            case "camera_sources": return "station_camera_sources";
            case "camera_snapshot": return "station_camera_snapshot";
            case "app_install": return "station_shell_exec";
            case "screenshot":
                switch (action) {
                    case "start": return "station_screen_capture_start";
                    case "status": return "station_screen_capture_status";
                    case "release": return "station_screen_capture_release";
                    default: return "station_screen_capture";
                }
            case "shell_run":
                switch (action) {
                    case "start": return "station_shell_start";
                    case "status": return "station_shell_status";
                    default: return "station_shell_exec";
                }
            case "clipboard_read": return "station_clipboard_get";
            case "clipboard_write": return "station_clipboard_set";
            case "phone_alert": return "station_notify";
            case "device_control":
                switch (action) {
                    case "find_phone": return "station_find_phone";
                    case "torch": return "station_torch";
                    case "open": return "station_file_open";
                    default: return "station_stay_awake";
                }
            case "task_status": return "station_operation_status";
            default: return null;
        }
    }

    /** Names removed from the AI catalog. App-only methods are not in this set. */
    static boolean retired(String name) {
        switch (name) {
            case "station_device_status": case "station_controls_status": case "station_storage_summary":
            case "station_file_access_policy": case "station_file_list": case "station_file_search":
            case "station_file_stat": case "station_file_read_text": case "station_file_read_bytes":
            case "station_file_write_text": case "station_file_write_bytes": case "station_file_append_text":
            case "station_file_append_bytes": case "station_file_truncate_bytes": case "station_file_replace_text":
            case "station_file_patch_bytes": case "station_file_copy": case "station_file_move":
            case "station_file_delete": case "station_file_delete_directory": case "station_file_create_directory":
            case "station_file_search_text": case "station_screen_capture": case "station_screen_capture_status":
            case "station_screen_capture_release": case "station_shell_exec": case "station_shell_start":
            case "station_shell_status": case "station_clipboard_get": case "station_clipboard_set":
            case "station_find_phone": case "station_notify": case "station_stay_awake": case "station_torch": case "station_file_open":
            case "station_operation_status":
                return true;
            default:
                return false;
        }
    }

    static boolean fileTool(String name) {
        return name.startsWith("station_file_") || name.startsWith("station_trash_")
                || name.startsWith("station_storage_") || name.startsWith("storage_")
                || name.startsWith("station_media_") || name.startsWith("media_")
                || "station_camera_snapshot".equals(name) || "camera_snapshot".equals(name)
                || "station_storage_summary".equals(name) || name.startsWith("files_") || name.startsWith("trash_");
    }

    private static Json tool(String name, String description, boolean readOnly, boolean destructive, Json inputSchema) {
        return Json.obj().put("name", name).put("description", description).put("inputSchema", inputSchema)
                .put("annotations", Json.obj().put("readOnlyHint", readOnly).put("destructiveHint", destructive));
    }

    private static Json schema(String[] required, Json properties) {
        Json schema = Json.obj().put("type", "object").put("properties", properties);
        if (required.length > 0) {
            Json names = Json.arr();
            for (String name : required) { names.add(Json.str(name)); }
            schema.put("required", names);
        }
        return schema;
    }

    private static Json props() { return Json.obj(); }
    private static Json text(String description) { return Json.obj().put("type", "string").put("description", description); }
    private static Json bool(String description) { return Json.obj().put("type", "boolean").put("description", description); }
    private static Json integer(String description) { return Json.obj().put("type", "integer").put("description", description); }
}
