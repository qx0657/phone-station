package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"testing"
)

func TestCallFailureMessageKeepsChinese(t *testing.T) {
	permission := []byte(`{"error":"没有读取照片和视频的权限。","detail":"Permission Denial"}`)
	got := callFailureMessage("failed", permission)
	if got != "没有读取照片和视频的权限。" || strings.Contains(got, "Permission") || strings.Contains(got, "failed") {
		t.Fatal(got)
	}
	bare := callFailureMessage("failed", nil)
	if bare == "failed" || strings.Contains(strings.ToLower(bare), "failed") || !strings.Contains(bare, "没有完成") {
		t.Fatal(bare)
	}
	if empty := callFailureMessage("failed", []byte{}); empty != bare {
		t.Fatal(empty)
	}
	envelope := []byte(`{"content":[{"type":"text","text":"系统图库暂时读不出来。"}],"isError":true}`)
	if callFailureMessage("failed", envelope) != "系统图库暂时读不出来。" {
		t.Fatal(callFailureMessage("failed", envelope))
	}
	word := callFailureMessage("failed", []byte(`{"error":"failed","detail":"boom"}`))
	if word == "failed" || strings.Contains(strings.ToLower(word), "failed") || strings.Contains(word, "boom") {
		t.Fatal(word)
	}

	g := testGateway("ws://127.0.0.1:9/v2/link", nil)
	g.linkLocal = true
	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		if method == "meta.ping" {
			return "complete", []byte("{}"), nil
		}
		if method == "media.albums" {
			return "failed", permission, nil
		}
		t.Errorf("unexpected %s", method)
		return "failed", nil, nil
	}
	response := callGateway(g, `{"jsonrpc":"2.0","id":"p","method":"tools/call","params":{"name":"media_albums","arguments":{}}}`)
	body := response.Body.String()
	if strings.Contains(strings.ToLower(body), "failed") || strings.Contains(body, "Permission") || !strings.Contains(body, "没有读取照片和视频的权限") {
		t.Fatal(response.Code, body)
	}
}

func TestCatalogToolsListIsLocal(t *testing.T) {
	var methods []string
	g := testGateway("ws://127.0.0.1:9/v2/link", nil)
	g.linkLocal = true
	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		methods = append(methods, method)
		if method != "meta.ping" {
			t.Errorf("phone call %s", method)
		}
		return "complete", []byte("{}"), nil
	}
	response := callGateway(g, `{"jsonrpc":"2.0","id":"list","method":"tools/list"}`)
	if response.Code != http.StatusOK {
		t.Fatal(response.Code, response.Body.String())
	}
	var reply struct {
		Result struct {
			ResultType string `json:"resultType"`
			TTLMs      int    `json:"ttlMs"`
			CacheScope string `json:"cacheScope"`
			Tools      []struct {
				Name string `json:"name"`
			} `json:"tools"`
		} `json:"result"`
	}
	if json.Unmarshal(response.Body.Bytes(), &reply) != nil {
		t.Fatal(response.Body.String())
	}
	if reply.Result.ResultType != "complete" || reply.Result.TTLMs != 300000 || reply.Result.CacheScope != "private" {
		t.Fatal(reply.Result.ResultType, reply.Result.TTLMs, reply.Result.CacheScope)
	}
	want := []string{
		"device_list", "device_status", "files_list", "files_stat", "files_read", "files_write",
		"files_edit", "files_manage", "files_grep", "files_transfer",
		"trash_list", "trash_put", "trash_restore", "trash_purge",
		"storage_scan", "storage_clean", "storage_batch",
		"media_albums", "media_items", "media_thumbnail", "media_delete",
		"apps_list", "apps_pin_group", "apps_uninstall", "apps_set_enabled",
		"apps_open", "apps_force_stop", "apps_clear",
		"activity_list", "camera_sources", "camera_snapshot",
		"app_install", "screenshot",
		"shell_run", "clipboard_read", "clipboard_write", "phone_alert", "device_control", "task_status",
	}
	if len(reply.Result.Tools) != len(want) {
		t.Fatal(len(reply.Result.Tools))
	}
	for i, name := range want {
		if reply.Result.Tools[i].Name != name {
			t.Fatal(i, reply.Result.Tools[i].Name)
		}
	}
	if strings.Contains(response.Body.String(), "station_") {
		t.Fatal("old name listed")
	}
	for _, method := range methods {
		if method == "meta.tools" {
			t.Fatal("meta.tools")
		}
	}
	discover := callGateway(g, `{"jsonrpc":"2.0","id":"discover","method":"server/discover"}`)
	if discover.Code != http.StatusOK || !bytes.Contains(discover.Body.Bytes(), []byte("2026-07-28")) || !bytes.Contains(discover.Body.Bytes(), []byte("2025-03-26")) {
		t.Fatal(discover.Code, discover.Body.String())
	}
}

func TestRewriteAICallMapsLinkMethods(t *testing.T) {
	cases := []struct {
		name, args, method, contains string
	}{
		{"files_list", `{"path":"/storage/emulated/0/Download"}`, "file.list", `"path"`},
		{"files_list", `{"path":"/storage/emulated/0","action":"search","query":"a"}`, "file.search", `"name":"a"`},
		{"files_read", `{"path":"a"}`, "file.readtext", ""},
		{"files_read", `{"path":"a","action":"bytes"}`, "file.readbytes", ""},
		{"files_write", `{"path":"a","action":"append"}`, "file.appendtext", ""},
		{"files_write", `{"path":"a","action":"bytes"}`, "file.writebytes", ""},
		{"files_write", `{"path":"a","action":"append-bytes"}`, "file.appendbytes", ""},
		{"files_write", `{"path":"a","action":"truncate"}`, "file.truncatebytes", ""},
		{"files_write", `{"path":"a"}`, "file.writetext", ""},
		{"files_edit", `{"path":"a","action":"patch"}`, "file.patchbytes", ""},
		{"files_edit", `{"path":"a"}`, "file.replacetext", ""},
		{"files_manage", `{"path":"a","action":"move","to":"b"}`, "file.move", `"from":"a"`},
		{"files_manage", `{"path":"a","action":"copy","to":"b"}`, "file.copy", `"from":"a"`},
		{"files_manage", `{"path":"a","action":"mkdir"}`, "file.createdirectory", ""},
		{"files_manage", `{"path":"a","action":"rmdir"}`, "file.deletedirectory", ""},
		{"files_manage", `{"path":"a","action":"delete"}`, "file.delete", ""},
		{"files_grep", `{"path":"a","query":"q"}`, "file.searchtext", ""},
		{"files_transfer", `{"path":"a","action":"push"}`, "file.writebytes", ""},
		{"files_transfer", `{"path":"a"}`, "file.readbytes", ""},
		{"trash_list", `{}`, "trash.list", ""},
		{"trash_put", `{"path":"a"}`, "trash.put", `"path":"a"`},
		{"trash_restore", `{"id":"0123456789abcdef0123456789abcdef"}`, "trash.restore", `"id"`},
		{"trash_purge", `{"id":"0123456789abcdef0123456789abcdef","confirm":true}`, "trash.purge", `"confirm":true`},
		{"storage_scan", `{}`, "storage.scan", ""},
		{"storage_clean", `{"action":"preview","mode":"standard"}`, "storage.clean", `"action":"preview"`},
		{"storage_batch", `{"action":"execute","v":2,"mode":"enhanced","confirm":true,"previewId":"11111111111111111111111111111111","batchId":"22222222222222222222222222222222","packages":["example.first"]}`, "storage.batch", `"batchId":"22222222222222222222222222222222"`},
		{"media_albums", `{}`, "media.albums", ""},
		{"media_albums", `{"fresh":true}`, "media.albums", `"fresh":true`},
		{"media_items", `{"album":"all"}`, "media.items", `"album":"all"`},
		{"media_items", `{"album":"DCIM/Camera","offset":0,"limit":36,"includeAlbums":false}`, "media.items", `"limit":36`},
		{"media_thumbnail", `{"path":"/storage/emulated/0/a.jpg"}`, "media.thumbnail", `"path"`},
		{"media_delete", `{"path":"/storage/emulated/0/a.jpg"}`, "media.delete", `"path"`},
		{"apps_pin_group", `{"title":"Work","packages":["com.example"]}`, "apps.pingroup", `"Work"`},
		{"apps_list", `{}`, "apps.list", ""},
		{"apps_uninstall", `{"package":"com.example.app","confirm":true}`, "apps.uninstall", `"confirm":true`},
		{"apps_set_enabled", `{"package":"com.example.app","enabled":false,"confirm":true}`, "apps.setenabled", `"enabled":false`},
		{"apps_open", `{"package":"com.example.app"}`, "apps.open", `"com.example.app"`},
		{"apps_force_stop", `{"package":"com.example.app","confirm":true}`, "apps.forcestop", `"confirm":true`},
		{"apps_clear", `{"package":"com.example.app","confirm":true}`, "apps.clear", `"confirm":true`},
		{"activity_list", `{}`, "activity.list", ""},
		{"camera_sources", `{}`, "camera.sources", ""},
		{"camera_snapshot", `{"source":"back","confirm":false}`, "camera.snapshot", `"confirm":false`},
		{"app_install", `{"path":"/storage/emulated/0/Download/a.apk"}`, "install.run", ""},
		{"screenshot", `{}`, "screen.capture", ""},
		{"screenshot", `{"action":"start"}`, "screen.capturestart", ""},
		{"screenshot", `{"action":"status"}`, "screen.capturestatus", ""},
		{"screenshot", `{"action":"release"}`, "screen.capturerelease", ""},
		{"shell_run", `{"command":"id"}`, "shell.exec", ""},
		{"shell_run", `{"action":"start","command":"id"}`, "shell.start", ""},
		{"shell_run", `{"action":"status"}`, "shell.status", ""},
		{"clipboard_read", `{}`, "clipboard.get", ""},
		{"clipboard_write", `{"text":"a"}`, "clipboard.set", ""},
		{"phone_alert", `{"text":"a"}`, "notify.call", ""},
		{"device_control", `{"action":"torch","on":true}`, "torch.call", ""},
		{"device_control", `{"action":"find_phone","on":true}`, "find.phone", ""},
		{"device_control", `{"action":"find_phone","on":false}`, "find.phone", ""},
		{"device_control", `{"action":"open","path":"a"}`, "file.open", ""},
		{"device_control", `{"action":"awake","on":true}`, "stay.awake", ""},
		{"task_status", `{"id":"0123456789abcdef0123456789abcdef"}`, "operation.status", `"jobId":"0123456789abcdef0123456789abcdef"`},
		{"task_status", `{"jobId":"0123456789abcdef0123456789abcdef"}`, "operation.status", `"jobId":"0123456789abcdef0123456789abcdef"`},
	}
	for _, item := range cases {
		routed, err := rewriteAICall(item.name, json.RawMessage(item.args))
		if err != nil || routed.method != item.method || (item.contains != "" && !bytes.Contains(routed.params, []byte(item.contains))) {
			t.Fatal(item.name, item.method, routed.method, string(routed.params), err)
		}
	}
	if _, err := rewriteAICall("missing_tool", []byte(`{}`)); err == nil || err.Error() != "没有这个工具" {
		t.Fatal(err)
	}
	if method, ok := linkMethodName("station_notify"); !ok || method != "notify.call" {
		t.Fatal(method, ok)
	}
	if method, ok := linkMethodName("station_torch"); !ok || method != "torch.call" {
		t.Fatal(method, ok)
	}
}

func TestStorageBatchKeepsBatchFields(t *testing.T) {
	raw := `{"action":"execute","v":2,"mode":"enhanced","confirm":true,"previewId":"11111111111111111111111111111111","batchId":"22222222222222222222222222222222","packages":["example.first","example.second"]}`
	routed, err := rewriteAICall("storage_batch", json.RawMessage(raw))
	if err != nil || routed.method != "storage.batch" {
		t.Fatal(routed.method, err)
	}
	var params map[string]any
	if json.Unmarshal(routed.params, &params) != nil {
		t.Fatal(string(routed.params))
	}
	for _, key := range []string{"action", "v", "mode", "confirm", "previewId", "batchId", "packages"} {
		if params[key] == nil {
			t.Fatal("missing", key, string(routed.params))
		}
	}
	if params["action"] != "execute" || params["batchId"] != "22222222222222222222222222222222" {
		t.Fatal(string(routed.params))
	}
}

func TestRejectedStorageBatchDoesNotExecuteClean(t *testing.T) {
	var calls []string
	params := json.RawMessage(`{"name":"storage_batch","arguments":{"action":"preview","v":2,"mode":"enhanced"}}`)
	_, _, ok := answerAI(context.Background(), json.RawMessage(`"batch"`), params, func(ctx context.Context, op, method string, args []byte) (string, []byte, error) {
		calls = append(calls, method+" "+string(args))
		return "", nil, errors.New("拒绝")
	})
	if !ok {
		t.Fatal("not answered")
	}
	executes := 0
	for _, call := range calls {
		if strings.Contains(call, `"action":"execute"`) || strings.Contains(call, "storage.clean") {
			executes++
		}
		if !strings.Contains(call, "storage.batch") || !strings.Contains(call, `"action":"preview"`) {
			t.Fatal(call)
		}
	}
	if executes != 0 || len(calls) != 1 {
		t.Fatal(calls)
	}
}

func TestAICallUsesMappedMethods(t *testing.T) {
	g := testGateway("ws://127.0.0.1:9/v2/link", nil)
	g.linkLocal = true
	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		switch method {
		case "meta.ping":
			return "complete", []byte("{}"), nil
		case "file.search":
			if !bytes.Contains(body, []byte(`"name":"a"`)) {
				t.Errorf("search %s", body)
			}
			return "complete", toolText(`{"entries":[]}`), nil
		case "device.status":
			return "complete", toolText(`{"battery":1}`), nil
		case "controls.status":
			return "complete", toolText(`{"battery":9,"verified":true,"model":"PGT-AN20","features":{"shell":true}}`), nil
		case "terminal.open":
			return "complete", toolText(`{"state":"running"}`), nil
		default:
			t.Errorf("unexpected %s %s", method, body)
			return "complete", []byte("{}"), nil
		}
	}
	unknown := callGateway(g, `{"jsonrpc":"2.0","id":"no","method":"tools/call","params":{"name":"not_a_tool"}}`)
	if unknown.Code != http.StatusOK || !bytes.Contains(unknown.Body.Bytes(), []byte("没有这个工具")) {
		t.Fatal(unknown.Code, unknown.Body.String())
	}
	search := callGateway(g, `{"jsonrpc":"2.0","id":"s","method":"tools/call","params":{"name":"files_list","arguments":{"path":"/storage/emulated/0","action":"search","query":"a"}}}`)
	if search.Code != http.StatusOK || !bytes.Contains(search.Body.Bytes(), []byte("entries")) {
		t.Fatal(search.Code, search.Body.String())
	}
	status := callGateway(g, `{"jsonrpc":"2.0","id":"d","method":"tools/call","params":{"name":"device_status","arguments":{}}}`)
	statusPayload := toolPayload(t, status.Body.Bytes())
	if status.Code != http.StatusOK || statusPayload["battery"] != 1.0 || statusPayload["verified"] != true || statusPayload["model"] != "PGT-AN20" || statusPayload["features"] == nil {
		t.Fatal(status.Code, statusPayload)
	}
	list := callGateway(g, `{"jsonrpc":"2.0","id":"l","method":"tools/call","params":{"name":"device_list"}}`)
	listPayload := toolPayload(t, list.Body.Bytes())
	devices, _ := listPayload["devices"].([]any)
	if list.Code != http.StatusOK || len(devices) != 1 {
		t.Fatal(list.Code, listPayload)
	}
	one, _ := devices[0].(map[string]any)
	if one["online"] != true || one["model"] != "PGT-AN20" || one["verified"] != true {
		t.Fatal(one)
	}
	kept := callGateway(g, `{"jsonrpc":"2.0","id":"k","method":"tools/call","params":{"name":"station_terminal_open","arguments":{"sessionId":"0123456789abcdef0123456789abcdef"}}}`)
	if kept.Code != http.StatusOK {
		t.Fatal(kept.Code, kept.Body.String())
	}
	if !bytes.Contains(status.Body.Bytes(), []byte("structuredContent")) {
		t.Fatal(status.Body.String())
	}
}

func TestP4ListenStructuredTaskAndAppNames(t *testing.T) {
	var ops, methods []string
	g := testGateway("ws://127.0.0.1:9/v2/link", nil)
	g.linkLocal = true
	g.live = newLiveEvents()
	g.live.note("notifications")
	png := []byte{0x89, 'P', 'N', 'G', 1, 2, 3, 4}
	encoded := base64.StdEncoding.EncodeToString(png)
	taskID := "0123456789abcdef0123456789abcdef"
	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		ops = append(ops, op)
		methods = append(methods, method)
		switch method {
		case "meta.ping":
			return "complete", []byte("{}"), nil
		case "clipboard.exchange":
			return "complete", toolText(`{"ok":true}`), nil
		case "screen.capture":
			return "complete", toolText(encoded), nil
		case "operation.status":
			if !bytes.Contains(body, []byte(taskID)) {
				t.Errorf("task body %s", body)
			}
			return "complete", toolText(`{"state":"complete"}`), nil
		default:
			t.Errorf("unexpected %s", method)
			return "complete", []byte("{}"), nil
		}
	}
	list := callGateway(g, `{"jsonrpc":"2.0","id":"list","method":"tools/list"}`)
	if !bytes.Contains(list.Body.Bytes(), []byte("outputSchema")) {
		t.Fatal(list.Body.String())
	}
	oldName := callGateway(g, `{"jsonrpc":"2.0","id":"old","method":"tools/call","params":{"name":"clipboard_exchange","arguments":{}}}`)
	if oldName.Code != http.StatusOK || !bytes.Contains(oldName.Body.Bytes(), []byte("没有这个工具")) {
		t.Fatal(oldName.Body.String())
	}
	forwarded := callGateway(g, `{"jsonrpc":"2.0","id":"pre","method":"tools/call","params":{"name":"station_clipboard_exchange","arguments":{}}}`)
	if forwarded.Code != http.StatusOK || !bytes.Contains(forwarded.Body.Bytes(), []byte("ok")) {
		t.Fatal(forwarded.Body.String())
	}
	appName := callGateway(g, `{"jsonrpc":"2.0","id":"app","method":"tools/call","params":{"name":"clipboard.exchange","arguments":{}}}`)
	if appName.Code != http.StatusOK || !bytes.Contains(appName.Body.Bytes(), []byte("ok")) {
		t.Fatal(appName.Body.String())
	}
	shot := callGateway(g, `{"jsonrpc":"2.0","id":"shot","method":"tools/call","params":{"name":"screenshot","arguments":{}}}`)
	if !bytes.Contains(shot.Body.Bytes(), []byte(`"type":"image"`)) || !bytes.Contains(shot.Body.Bytes(), []byte("image/png")) {
		t.Fatal(shot.Body.String())
	}
	huge := presentLarge(strings.Repeat("secret-body-", 20), 8)
	if bytes.Contains(huge, []byte("secret-body-")) || !bytes.Contains(huge, []byte("resource_link")) {
		t.Fatal(string(huge))
	}
	task := callGateway(g, `{"jsonrpc":"2.0","id":"task","method":"tools/call","params":{"name":"task_status","arguments":{"id":"`+taskID+`"}}}`)
	if !bytes.Contains(task.Body.Bytes(), []byte(taskID)) || !bytes.Contains(task.Body.Bytes(), []byte("io.modelcontextprotocol/tasks")) {
		t.Fatal(task.Body.String())
	}
	taskOps := 0
	for i, method := range methods {
		if method == "operation.status" {
			taskOps++
			if ops[i] != taskID {
				t.Fatal(ops[i])
			}
		}
	}
	if taskOps != 1 {
		t.Fatal(methods)
	}
	listen := callGateway(g, `{"jsonrpc":"2.0","id":"sub","method":"subscriptions/listen","params":{"protocolVersion":"2026-07-28"}}`)
	if !bytes.Contains(listen.Body.Bytes(), []byte(`"notifications"`)) || bytes.Contains(listen.Body.Bytes(), []byte("meta.ping")) {
		t.Fatal(listen.Body.String())
	}
	for _, method := range methods {
		if method == "subscriptions.listen" || method == "event.wait" {
			t.Fatal(method)
		}
	}
}

func TestScopedLinkToolsListFilters(t *testing.T) {
	token := "ps_test"
	g := testGateway("ws://127.0.0.1:9/v2/link", nil)
	g.linkLocal = true
	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		if method != "meta.ping" {
			t.Errorf("phone call %s", method)
		}
		return "complete", []byte("{}"), nil
	}
	g.readClients = func() (clientRegistry, error) {
		return clientRegistry{Clients: []clientGrant{{TokenHash: tokenDigest(token), Scopes: []string{"files.read"}}}}, nil
	}
	got := scopedCall(g, token, "/mcp", `{"jsonrpc":"2.0","id":"list","method":"tools/list"}`)
	body := got.Body.String()
	if got.Code != 200 || !strings.Contains(body, "files_list") || strings.Contains(body, "shell_run") || strings.Contains(body, "files_write") || strings.Contains(body, "station_") {
		t.Fatal(got.Code, body)
	}
}

func TestLegacyGalleryFreeze(t *testing.T) {
	var listed struct {
		Tools []struct {
			Name        string `json:"name"`
			InputSchema struct {
				Properties map[string]json.RawMessage `json:"properties"`
				Required   []string                   `json:"required"`
			} `json:"inputSchema"`
		} `json:"tools"`
	}
	if json.Unmarshal(catalogTools(), &listed) != nil {
		t.Fatal("catalog")
	}
	var albums, items *struct {
		Properties map[string]json.RawMessage
		Required   []string
	}
	for i := range listed.Tools {
		tool := &listed.Tools[i]
		switch tool.Name {
		case "media_albums":
			albums = &struct {
				Properties map[string]json.RawMessage
				Required   []string
			}{tool.InputSchema.Properties, tool.InputSchema.Required}
		case "media_items":
			items = &struct {
				Properties map[string]json.RawMessage
				Required   []string
			}{tool.InputSchema.Properties, tool.InputSchema.Required}
		}
	}
	if albums == nil || items == nil {
		t.Fatal("missing media tools")
	}
	if len(albums.Required) != 0 || len(albums.Properties) != 2 || albums.Properties["fresh"] == nil || albums.Properties["galleryVersion"] == nil || albums.Properties["snapshot"] != nil {
		t.Fatal("albums schema", albums.Properties)
	}
	for _, key := range []string{"album", "fresh", "offset", "limit", "includeAlbums", "galleryVersion", "snapshot", "cursor"} {
		if items.Properties[key] == nil {
			t.Fatal("items missing", key)
		}
	}
	if len(items.Required) != 0 || len(items.Properties) != 8 {
		t.Fatal("items schema", items.Properties)
	}

	const summary = `{"albums":[{"id":"all","name":"全部","count":2,"bytes":3096},{"id":"DCIM/Camera","name":"相机","count":2,"bytes":3096,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":false}`
	const page = `{"album":"DCIM/Camera","items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"DCIM/Camera"},{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"DCIM/Camera","duration":7500}],"count":2,"offset":0,"hasMore":false,"truncated":false}`
	if len([]byte(summary)) != 183 || len([]byte(page)) != 382 {
		t.Fatal(len([]byte(summary)), len([]byte(page)))
	}
	if legacyGalleryV2(summary) || legacyGalleryV2(page) {
		t.Fatal("old payload judged v2")
	}
	const sampleSummary = `{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","truncated":false,"albums":[{"id":"all","name":"全部","count":2,"bytes":3096},{"id":"dir/DCIM/Camera","name":"相机","count":2,"bytes":3096,"path":"/storage/emulated/0/DCIM/Camera"}]}`
	if !legacyGalleryV2(sampleSummary) {
		t.Fatal("sample summary")
	}
	plain := `{"content":[{"type":"text","text":"没有这个方法"}],"isError":true}`
	structured := `{"content":[{"type":"text","text":"{\"error\":\"没有这个文件\"}"}],"isError":true}`
	if len([]byte(plain)) != 72 || len([]byte(structured)) != 88 {
		t.Fatal("envelope bytes", len([]byte(plain)), len([]byte(structured)))
	}

	kept, more := legacyTakeThenFilter(36)
	if len(kept) != 36 || more || kept[0] != 74 || kept[35] != 39 {
		t.Fatal("old window", kept, more)
	}
	filtered := legacyFilterThenTake(0, 73)
	if len(filtered) != 73 || filtered[0] != 74 || filtered[35] != 39 || filtered[36] != 37 || filtered[72] != 1 {
		t.Fatal("filtered", filtered)
	}
	first, second, last := legacyFilterThenTake(0, 36), legacyFilterThenTake(36, 36), legacyFilterThenTake(72, 36)
	if len(first) != 36 || !legacyHasMore(0, 36) || len(second) != 36 || second[0] != 37 || !legacyHasMore(36, 36) || len(last) != 1 || last[0] != 1 || legacyHasMore(72, 36) {
		t.Fatal("pages", first, second, last)
	}
	movedFirst, firstMore := legacyTakeThenFilter(0)
	movedLast, lastMore := legacyTakeThenFilter(73)
	if len(movedFirst) != 36 || firstMore || len(movedLast) != 36 || !lastMore || movedLast[0] != 74 {
		t.Fatal("moved", movedFirst, firstMore, movedLast, lastMore)
	}

	g := testGateway("ws://127.0.0.1:9/v2/link", nil)
	g.linkLocal = true
	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		if method == "meta.ping" {
			return "complete", []byte("{}"), nil
		}
		if method == "media.albums" {
			return "failed", []byte(`{"error":"系统图库暂时读不出来。"}`), nil
		}
		t.Errorf("unexpected %s", method)
		return "failed", nil, nil
	}
	missing := callGateway(g, `{"jsonrpc":"2.0","id":"g01","method":"tools/call","params":{"name":"media_albums","arguments":{}}}`)
	missingBody := missing.Body.String()
	if missing.Code != http.StatusOK || !strings.Contains(missingBody, "系统图库暂时读不出来") || strings.Contains(missingBody, `"albums"`) {
		t.Fatal(missing.Code, missingBody)
	}

	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		if method == "meta.ping" {
			return "complete", []byte("{}"), nil
		}
		if method == "media.albums" {
			return "complete", []byte(summary), nil
		}
		t.Errorf("unexpected %s", method)
		return "failed", nil, nil
	}
	found := callGateway(g, `{"jsonrpc":"2.0","id":"g01","method":"tools/call","params":{"name":"media_albums","arguments":{}}}`)
	foundBody := found.Body.Bytes()
	if found.Code != http.StatusOK || !bytes.Contains(foundBody, []byte(summary)) || bytes.Contains(foundBody, []byte("galleryVersion")) {
		t.Fatal(found.Code, found.Body.String())
	}
	want := []byte(`{"jsonrpc":"2.0","id":"g01","result":` + summary + `}`)
	if !bytes.Equal(foundBody, want) {
		t.Fatal(len(foundBody), found.Body.String())
	}

	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		if method == "meta.ping" {
			return "complete", []byte("{}"), nil
		}
		if method == "media.albums" {
			return "complete", nil, nil
		}
		t.Errorf("unexpected %s", method)
		return "failed", nil, nil
	}
	empty := callGateway(g, `{"jsonrpc":"2.0","id":"g01","method":"tools/call","params":{"name":"media_albums","arguments":{}}}`)
	emptyBody := empty.Body.String()
	if empty.Code != http.StatusOK || !strings.Contains(emptyBody, "badReply") || strings.Contains(emptyBody, `"albums"`) {
		t.Fatal(empty.Code, emptyBody)
	}
}

func legacyGalleryV2(payload string) bool {
	var fields map[string]any
	if json.Unmarshal([]byte(payload), &fields) != nil {
		return false
	}
	version, ok := fields["galleryVersion"].(float64)
	snapshot, _ := fields["snapshot"].(string)
	if !ok || version != 2 || len(snapshot) != 32 {
		return false
	}
	for _, r := range snapshot {
		if (r < '0' || r > '9') && (r < 'a' || r > 'f') {
			return false
		}
	}
	return true
}

func legacyFilterThenTake(start, limit int) []int {
	valid := make([]int, 0, 73)
	for number := 74; number >= 1; number-- {
		if number != 38 {
			valid = append(valid, number)
		}
	}
	if start > len(valid) {
		return nil
	}
	end := start + limit
	if end > len(valid) {
		end = len(valid)
	}
	return valid[start:end]
}

func legacyHasMore(start, limit int) bool {
	return start+len(legacyFilterThenTake(start, limit)) < 73
}

func legacyTakeThenFilter(excludedAt int) ([]int, bool) {
	valid := legacyFilterThenTake(0, 73)
	raw := make([]*int, 0, len(valid)+1)
	cursor := 0
	for index := 0; index < len(valid)+1; index++ {
		if index == excludedAt {
			raw = append(raw, nil)
			continue
		}
		number := valid[cursor]
		cursor++
		raw = append(raw, &number)
	}
	page := []int{}
	hasMore := false
	ask := len(raw)
	if ask > 37 {
		ask = 37
	}
	for index := 0; index < ask; index++ {
		if raw[index] == nil {
			continue
		}
		if len(page) == 36 {
			hasMore = true
			break
		}
		page = append(page, *raw[index])
	}
	return page, hasMore
}

func toolPayload(t *testing.T, body []byte) map[string]any {
	t.Helper()
	var reply struct {
		Result struct {
			Content []struct {
				Text string `json:"text"`
			} `json:"content"`
		} `json:"result"`
	}
	if json.Unmarshal(body, &reply) != nil || len(reply.Result.Content) == 0 {
		t.Fatalf("payload %s", body)
	}
	var payload map[string]any
	if json.Unmarshal([]byte(reply.Result.Content[0].Text), &payload) != nil {
		t.Fatal(reply.Result.Content[0].Text)
	}
	return payload
}

func toolText(payload string) []byte {
	raw, err := json.Marshal(struct {
		Content []struct {
			Type string `json:"type"`
			Text string `json:"text"`
		} `json:"content"`
	}{Content: []struct {
		Type string `json:"type"`
		Text string `json:"text"`
	}{{Type: "text", Text: payload}}})
	if err != nil {
		panic(err)
	}
	return raw
}

func TestGalleryGatewayForwardsRaw(t *testing.T) {
	g := testGateway("ws://127.0.0.1:9/v2/link", nil)
	ctx := context.Background()
	listed, status := g.oneCaller(ctx, []byte(`{"jsonrpc":"2.0","id":"list","method":"tools/list"}`), func(context.Context, string, string, []byte) (string, []byte, error) {
		t.Fatal("catalog called the phone")
		return "", nil, errors.New("phone")
	})
	if status != http.StatusOK || !bytes.Contains(listed, []byte("Version 1")) || !bytes.Contains(listed, []byte("Version 2")) {
		t.Fatal(status, string(listed))
	}
	var catalog struct {
		Result struct {
			Tools []struct {
				Name        string `json:"name"`
				Description string `json:"description"`
				InputSchema struct {
					Properties map[string]struct {
						Type string `json:"type"`
					} `json:"properties"`
					Required []string `json:"required"`
				} `json:"inputSchema"`
				Annotations struct {
					ReadOnly    bool `json:"readOnlyHint"`
					Destructive bool `json:"destructiveHint"`
				} `json:"annotations"`
			} `json:"tools"`
		} `json:"result"`
	}
	if json.Unmarshal(listed, &catalog) != nil {
		t.Fatal("list")
	}
	var albums, items bool
	for _, tool := range catalog.Result.Tools {
		if tool.Name != "media_albums" && tool.Name != "media_items" {
			continue
		}
		if !tool.Annotations.ReadOnly || tool.Annotations.Destructive || len(tool.InputSchema.Required) != 0 {
			t.Fatal(tool.Name, "flags")
		}
		if tool.Name == "media_albums" {
			albums = true
			if tool.InputSchema.Properties["fresh"].Type != "boolean" || tool.InputSchema.Properties["galleryVersion"].Type != "integer" || len(tool.InputSchema.Properties) != 2 {
				t.Fatal("album fields")
			}
		}
		if tool.Name == "media_items" {
			items = true
			want := map[string]string{
				"album": "string", "fresh": "boolean", "offset": "integer", "limit": "integer",
				"includeAlbums": "boolean", "galleryVersion": "integer", "snapshot": "string", "cursor": "string",
			}
			if len(tool.InputSchema.Properties) != len(want) {
				t.Fatal("item fields", len(tool.InputSchema.Properties))
			}
			for key, kind := range want {
				if tool.InputSchema.Properties[key].Type != kind {
					t.Fatal(key, tool.InputSchema.Properties[key].Type)
				}
			}
		}
	}
	if !albums || !items {
		t.Fatal("tools")
	}

	const cursor = "0123456789abcdef0123456789abcdef.1.1"
	page := `{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":1,"items":[],"hasMore":true,"nextCursor":"` + cursor + `","truncated":false}`
	cases := []struct {
		name string
		args string
		keep map[string]string
		drop []string
	}{
		{"media_albums", `{}`, map[string]string{}, []string{"galleryVersion", "snapshot", "cursor", "fresh"}},
		{"media_albums", `{"fresh":true}`, map[string]string{"fresh": "true"}, []string{"galleryVersion", "snapshot", "cursor"}},
		{"media_albums", `{"galleryVersion":2,"fresh":true}`, map[string]string{"galleryVersion": "2", "fresh": "true"}, []string{"snapshot", "cursor"}},
		{"media_items", `{"album":"all","offset":0,"limit":200,"includeAlbums":false,"fresh":false}`, map[string]string{"album": `"all"`, "offset": "0", "limit": "200", "includeAlbums": "false", "fresh": "false"}, []string{"galleryVersion", "snapshot", "cursor"}},
		{"media_items", `{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","limit":1}`, map[string]string{"galleryVersion": "2", "snapshot": `"0123456789abcdef0123456789abcdef"`, "album": `"dir/DCIM/Camera"`, "limit": "1"}, []string{"cursor", "fresh", "offset", "includeAlbums"}},
		{"media_items", `{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","cursor":"` + cursor + `","limit":1}`, map[string]string{"cursor": `"` + cursor + `"`, "galleryVersion": "2", "limit": "1"}, []string{"fresh", "offset"}},
		{"media_items", `{"cursor":null,"limit":9007199254740993}`, map[string]string{"cursor": "null", "limit": "9007199254740993"}, []string{"galleryVersion"}},
		{"media_items", `{"album":".","offset":0,"limit":36}`, map[string]string{"album": `"."`, "offset": "0", "limit": "36"}, []string{"galleryVersion", "snapshot", "cursor"}},
		{"media_items", `{"album":"./all","offset":9,"limit":1}`, map[string]string{"album": `"./all"`, "offset": "9", "limit": "1"}, []string{"galleryVersion", "snapshot", "cursor"}},
	}
	for _, item := range cases {
		var got []byte
		body, code := g.oneCaller(ctx, []byte(`{"jsonrpc":"2.0","id":"g09","method":"tools/call","params":{"name":"`+item.name+`","arguments":`+item.args+`}}`), func(_ context.Context, op, method string, args []byte) (string, []byte, error) {
			wantMethod := "media.albums"
			if item.name == "media_items" {
				wantMethod = "media.items"
			}
			if got != nil || op == "" || method != wantMethod {
				t.Fatal("call", method, op)
			}
			got = append([]byte(nil), args...)
			if item.name == "media_items" && strings.Contains(item.args, cursor) {
				return "complete", []byte(page), nil
			}
			return "complete", []byte(`{"albums":[{"id":"all","name":"全部","count":0,"bytes":0}],"truncated":false}`), nil
		})
		if code != http.StatusOK || got == nil {
			t.Fatal(item.name, code, string(body))
		}
		fields := map[string]json.RawMessage{}
		if json.Unmarshal(got, &fields) != nil {
			t.Fatal(string(got))
		}
		for key, raw := range item.keep {
			if string(fields[key]) != raw {
				t.Fatal(item.name, key, string(fields[key]), raw)
			}
		}
		for _, key := range item.drop {
			if _, ok := fields[key]; ok {
				t.Fatal(item.name, "added", key, string(got))
			}
		}
		if item.args == `{}` && !bytes.Contains(body, []byte("全部")) {
			t.Fatal("chinese name", string(body))
		}
	}

	alias := []byte(`{"albums":[{"id":"all","name":"全部","count":2,"bytes":2},{"id":"./all","name":"全部照片","count":1,"bytes":1,"path":"/storage/emulated/0/all"},{"id":".","name":"手机存储","count":1,"bytes":1}],"truncated":false}`)
	passed, passedCode := g.oneCaller(ctx, []byte(`{"jsonrpc":"2.0","id":"alias","method":"tools/call","params":{"name":"media_albums","arguments":{}}}`), func(context.Context, string, string, []byte) (string, []byte, error) {
		return "complete", alias, nil
	})
	if passedCode != http.StatusOK || !bytes.Contains(passed, []byte(`"./all"`)) || !bytes.Contains(passed, []byte(`"."`)) || bytes.Contains(passed, []byte("dir/")) || bytes.Contains(passed, []byte("galleryVersion")) {
		t.Fatal(passedCode, string(passed))
	}

	denied := []byte(`{"content":[{"type":"text","text":"{\"error\":\"当前手机暂不支持这个图库版本。\",\"code\":\"UNSUPPORTED_GALLERY_VERSION\"}"}],"isError":true}`)
	body, code := g.oneCaller(ctx, []byte(`{"jsonrpc":"2.0","id":"err","method":"tools/call","params":{"name":"media_albums","arguments":{"galleryVersion":2,"fresh":true}}}`), func(context.Context, string, string, []byte) (string, []byte, error) {
		return "complete", denied, nil
	})
	if code != http.StatusOK || !bytes.Contains(body, []byte(`"isError":true`)) || !bytes.Contains(body, []byte("UNSUPPORTED_GALLERY_VERSION")) || !bytes.Contains(body, []byte("当前手机暂不支持这个图库版本。")) {
		t.Fatal(code, string(body))
	}
	down, _ := g.oneCaller(ctx, []byte(`{"jsonrpc":"2.0","id":"down","method":"tools/call","params":{"name":"media_items","arguments":{"galleryVersion":2}}}`), func(context.Context, string, string, []byte) (string, []byte, error) {
		return "", nil, errors.New("down")
	})
	if bytes.Contains(down, []byte("UNSUPPORTED_GALLERY_VERSION")) || !bytes.Contains(down, []byte("无法连接手机")) {
		t.Fatal(string(down))
	}
	failed, _ := g.oneCaller(ctx, []byte(`{"jsonrpc":"2.0","id":"fail","method":"tools/call","params":{"name":"media_albums","arguments":{}}}`), func(context.Context, string, string, []byte) (string, []byte, error) {
		return "failed", []byte(`{"error":"系统图库暂时读不出来。"}`), nil
	})
	if bytes.Contains(failed, []byte("UNSUPPORTED_GALLERY_VERSION")) || !bytes.Contains(failed, []byte("系统图库暂时读不出来。")) {
		t.Fatal(string(failed))
	}
	broken, _ := g.oneCaller(ctx, []byte(`{"jsonrpc":"2.0","id":"bad","method":"tools/call","params":{"name":"media_items","arguments":{}}}`), func(context.Context, string, string, []byte) (string, []byte, error) {
		return "complete", []byte("not-json"), nil
	})
	if bytes.Contains(broken, []byte("UNSUPPORTED_GALLERY_VERSION")) || !bytes.Contains(broken, []byte("badReply")) {
		t.Fatal(string(broken))
	}
}
