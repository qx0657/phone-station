package main

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestOperationContractFixture(t *testing.T) {
	body, err := os.ReadFile(contractFixture(t))
	if err != nil {
		t.Fatal(err)
	}
	var document map[string]json.RawMessage
	if json.Unmarshal(body, &document) != nil {
		t.Fatal("fixture")
	}
	if len(document) != 2 || document["schema"] == nil || document["cases"] == nil {
		t.Fatal("root keys")
	}
	var cases []map[string]json.RawMessage
	if json.Unmarshal(document["cases"], &cases) != nil || len(cases) == 0 {
		t.Fatal("cases")
	}
	required := map[string]bool{}
	for _, id := range []string{
		"clean-interrupt-two", "clean-duplicate-packages", "clean-old-receipt",
		"install-exit-zero", "install-exit-nonzero", "install-empty", "install-null-timeout",
		"install-zero-timeout", "install-bool-exit", "tool-error-unsupported",
		"rpc-error-unsupported", "move-trash-lost", "unknown-response-code",
		"gallery-version-rejected", "audit-c-control-deadline", "malformed-reply",
	} {
		required[id] = false
	}
	keys := []string{"id", "tool", "inputText", "replyText", "phase", "expectedLayer", "expectedState", "expectedCode", "expectedDispatches"}
	for _, item := range cases {
		if len(item) != len(keys) {
			t.Fatalf("keys %s", item["id"])
		}
		for _, key := range keys {
			if item[key] == nil {
				t.Fatalf("missing %s", key)
			}
		}
		var id, tool, input, phase, state string
		if json.Unmarshal(item["id"], &id) != nil || json.Unmarshal(item["tool"], &tool) != nil || json.Unmarshal(item["inputText"], &input) != nil || json.Unmarshal(item["phase"], &phase) != nil || json.Unmarshal(item["expectedState"], &state) != nil {
			t.Fatal("fields")
		}
		reply, missing := rawString(item["replyText"])
		verdict := classifyOperation(tool, phase, input, reply, missing)
		if !sameOptional(verdict.HasLayer, verdict.Layer, item["expectedLayer"]) {
			t.Fatalf("%s layer %s", id, verdict.Layer)
		}
		if verdict.State != state {
			t.Fatalf("%s state %s", id, verdict.State)
		}
		if !sameOptional(verdict.HasCode, verdict.Code, item["expectedCode"]) {
			t.Fatalf("%s code %s", id, verdict.Code)
		}
		var dispatches int
		if json.Unmarshal(item["expectedDispatches"], &dispatches) != nil || verdict.Dispatches != dispatches {
			t.Fatalf("%s dispatches %d", id, verdict.Dispatches)
		}
		rawBytes := 0
		if !missing {
			rawBytes = len([]byte(reply))
		}
		if verdict.Bytes != rawBytes {
			t.Fatalf("%s bytes %d", id, verdict.Bytes)
		}
		if state != "completed" && verdict.Completed() {
			t.Fatalf("%s became success", id)
		}
		if _, known := required[id]; !known {
			t.Fatalf("unexpected %s", id)
		}
		required[id] = true
	}
	for id, seen := range required {
		if !seen {
			t.Fatalf("missing %s", id)
		}
	}
	plain := classifyOperation("storage_clean", "replied", "{}", `{"content":[{"type":"text","text":"没有这个文件"}],"isError":true}`, false)
	if plain.Layer != "tool" || plain.State != "rejected" || plain.HasCode || plain.Message != "没有这个文件" || plain.Completed() {
		t.Fatal(plain)
	}
	missingText := classifyOperation("app_install", "replied", "{}", `{"content":[],"isError":true}`, false)
	if missingText.Code != "badReply" || missingText.Completed() {
		t.Fatal(missingText)
	}
	broken := classifyOperation("app_install", "replied", "{}", "{", false)
	if broken.Code != "badReply" || broken.Completed() {
		t.Fatal(broken)
	}
	albums := classifyOperation("media_albums", "replied", "{}", `{"albums":[]}`, false)
	if !albums.Completed() || albums.HasCode {
		t.Fatal(albums)
	}
	ping := classifyOperation("meta.ping", "replied", "{}", `{}`, false)
	if !ping.Completed() || ping.HasCode {
		t.Fatal(ping)
	}
	for _, sample := range []string{`{"exitCode":0.0,"timedOut":false}`, `{"exitCode":1e1,"timedOut":false}`, `{"exitCode":"0","timedOut":false}`, `{"exitCode":0,"timedOut":false}x`} {
		got := classifyOperation("app_install", "replied", "{}", sample, false)
		if got.Code != "badReply" || got.Completed() {
			t.Fatal(sample, got)
		}
	}
	if string(admitToolResult("install.run", []byte("{}"))) == "{}" || !bytesContains(admitToolResult("install.run", nil), "badReply") {
		t.Fatal("admit install")
	}
	if string(admitToolResult("meta.ping", []byte("{}"))) != "{}" || string(admitToolResult("meta.ping", nil)) != "{}" {
		t.Fatal("admit ping")
	}
	if string(admitToolResult("media.albums", []byte(`{"albums":[]}`))) != `{"albums":[]}` {
		t.Fatal("admit albums")
	}
}

func TestStructuredReplyDoesNotHidePing(t *testing.T) {
	g := testGateway("ws://127.0.0.1:9/v2/link", nil)
	g.linkLocal = true
	albums := 0
	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		switch method {
		case "meta.ping":
			return "complete", []byte("{}"), nil
		case "install.run":
			return "complete", nil, nil
		case "media.albums":
			albums++
			if albums == 1 {
				return "complete", []byte(`{"albums":[]}`), nil
			}
			return "failed", []byte(`{"error":"没有完成"}`), nil
		default:
			t.Errorf("method %s", method)
			return "failed", nil, nil
		}
	}
	ping := callGateway(g, `{"jsonrpc":"2.0","id":"p","method":"ping"}`)
	if ping.Code != 200 || bytesContains(ping.Body.Bytes(), "badReply") || bytesContains(ping.Body.Bytes(), "isError") {
		t.Fatal(ping.Code, ping.Body.String())
	}
	install := callGateway(g, `{"jsonrpc":"2.0","id":"i","method":"tools/call","params":{"name":"app_install","arguments":{"path":"/storage/emulated/0/Download/a.apk"}}}`)
	if install.Code != 200 || !bytesContains(install.Body.Bytes(), "badReply") {
		t.Fatal(install.Code, install.Body.String())
	}
	albumsReply := callGateway(g, `{"jsonrpc":"2.0","id":"a","method":"tools/call","params":{"name":"media_albums","arguments":{}}}`)
	if albumsReply.Code != 200 || !bytesContains(albumsReply.Body.Bytes(), `"albums":[]`) || bytesContains(albumsReply.Body.Bytes(), "badReply") {
		t.Fatal(albumsReply.Code, albumsReply.Body.String())
	}
	failed := callGateway(g, `{"jsonrpc":"2.0","id":"f","method":"tools/call","params":{"name":"media_albums","arguments":{}}}`)
	if failed.Code != 200 || bytesContains(failed.Body.Bytes(), "badReply") || !bytesContains(failed.Body.Bytes(), "没有完成") || bytesContains(failed.Body.Bytes(), `"result"`) {
		t.Fatal(failed.Code, failed.Body.String())
	}
}

func contractFixture(t *testing.T) string {
	t.Helper()
	if root := os.Getenv("PHONE_TEST_ROOT"); root != "" {
		return filepath.Join(root, "lib", "android", "testdata", "operation-contract.json")
	}
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	return filepath.Join(filepath.Dir(file), "..", "android", "testdata", "operation-contract.json")
}

func rawString(raw json.RawMessage) (string, bool) {
	if string(raw) == "null" {
		return "", true
	}
	var text string
	if json.Unmarshal(raw, &text) != nil {
		return "", true
	}
	return text, false
}

func sameOptional(present bool, actual string, raw json.RawMessage) bool {
	if string(raw) == "null" {
		return !present
	}
	var text string
	return json.Unmarshal(raw, &text) == nil && present && actual == text
}

func bytesContains(body []byte, part string) bool {
	return len(body) > 0 && len(part) > 0 && bytesIndex(body, part)
}

func bytesIndex(body []byte, part string) bool {
	return len(body) >= len(part) && (string(body) == part || len(part) < len(body) && indexOf(body, part))
}

func indexOf(body []byte, part string) bool {
	for i := 0; i+len(part) <= len(body); i++ {
		if string(body[i:i+len(part)]) == part {
			return true
		}
	}
	return false
}
