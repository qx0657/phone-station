package main

import (
	"bytes"
	"encoding/json"
	"io"
	"strconv"
	"strings"
)

// OperationVerdict is the shared reading of one fixture reply.
// A null layer or code is a business success, or a definite failure with no stable code.
type OperationVerdict struct {
	Layer       string
	State       string
	Code        string
	RawCode     string
	Message     string
	Bytes       int
	Dispatches  int
	HasLayer    bool
	HasCode     bool
}

func (v OperationVerdict) Completed() bool { return v.State == "completed" }

func classifyOperation(tool, phase, inputText, replyText string, replyMissing bool) OperationVerdict {
	rawBytes := 0
	if !replyMissing {
		rawBytes = len([]byte(replyText))
	}
	dispatches := 1
	if phase == "queued" {
		dispatches = 0
	}
	var verdict OperationVerdict
	if replyMissing {
		verdict = missingOperation(tool, phase, inputText, dispatches)
	} else {
	value, ok := decodeStrict(replyText)
	if !ok {
		return faultVerdict("payload", "uncertain", "badReply", "", "结果无法读取", rawBytes, dispatches)
	}
	if object, ok := value.(map[string]any); ok {
		if _, rpc := object["jsonrpc"]; rpc {
			if errorValue, exists := object["error"].(map[string]any); exists {
				return rpcVerdict(errorValue, rawBytes, dispatches)
			}
		}
		if _, exists := object["content"]; exists {
			return mcpVerdict(object, rawBytes, dispatches)
		}
	}
		verdict = payloadVerdict(tool, value, rawBytes, dispatches)
	}
	if verdict.Completed() && statusRead(tool, inputText) {
		verdict.Dispatches = 0
	}
	return verdict
}

func admitToolResult(method string, result []byte) []byte {
	if method == "meta.ping" {
		if len(bytes.TrimSpace(result)) == 0 || !json.Valid(result) {
			return []byte("{}")
		}
		return result
	}
	tool := toolName(method)
	if structuredTool(tool) {
		if len(result) == 0 {
			return badReplyEnvelope()
		}
		verdict := classifyOperation(tool, "replied", "{}", string(result), false)
		if !verdict.Completed() && verdict.HasCode && verdict.Code == "badReply" {
			return badReplyEnvelope()
		}
		return result
	}
	if len(result) == 0 || !json.Valid(result) {
		return []byte("{}")
	}
	return result
}

func badReplyEnvelope() []byte {
	return []byte(`{"content":[{"type":"text","text":"{\"error\":\"结果无法读取\",\"code\":\"badReply\"}"}],"isError":true}`)
}

func missingOperation(tool, phase, inputText string, dispatches int) OperationVerdict {
	if phase == "queued" {
		if duplicatePackages(tool, inputText) {
			return faultVerdict("tool", "rejected", "invalid", "", "这次没有执行", 0, dispatches)
		}
		return faultVerdict("local", "rejected", "timedOut", "", "这次没有执行", 0, dispatches)
	}
	if phase == "dispatched" && strings.HasPrefix(tool, "trash_") {
		return faultVerdict("transport", "uncertain", "unknown", "", "这次没有查到结果", 0, dispatches)
	}
	return faultVerdict("tool", "uncertain", "unknown", "", "这次没有查到结果", 0, dispatches)
}

func rpcVerdict(errorValue map[string]any, rawBytes, dispatches int) OperationVerdict {
	raw := ""
	if data, ok := errorValue["data"].(map[string]any); ok {
		if code, ok := data["code"].(string); ok {
			raw = code
		}
	}
	message := "请更新手机工位后重试"
	if text, ok := errorValue["message"].(string); ok && hasHan(text) {
		message = text
	}
	mapped, known := mapOperationCode(raw)
	if !known {
		mapped = ""
	}
	return faultVerdict("rpc", "rejected", mapped, raw, message, rawBytes, dispatches)
}

func mcpVerdict(object map[string]any, rawBytes, dispatches int) OperationVerdict {
	text, ok := firstText(object["content"])
	isError, _ := object["isError"].(bool)
	if !ok {
		return faultVerdict("payload", "uncertain", "badReply", "", "结果无法读取", rawBytes, dispatches)
	}
	if !isError {
		inner, parsed := decodeStrict(text)
		if !parsed {
			return faultVerdict("payload", "uncertain", "badReply", "", "结果无法读取", rawBytes, dispatches)
		}
		return payloadVerdict("", inner, rawBytes, dispatches)
	}
	inner, parsed := decodeStrict(text)
	if parsed {
		if fields, ok := inner.(map[string]any); ok {
			shown, _ := fields["error"].(string)
			raw, _ := fields["code"].(string)
			mapped, known := mapOperationCode(raw)
			if raw != "" && !known && !hasHan(shown) {
				shown = "请更新手机工位后重试"
			}
			if strings.TrimSpace(shown) == "" {
				shown = "请更新手机工位后重试"
			}
			if !known {
				mapped = ""
			}
			return faultVerdict("tool", "rejected", mapped, raw, shown, rawBytes, dispatches)
		}
	}
	plain := strings.TrimSpace(text)
	if plain == "" {
		plain = "请更新手机工位后重试"
	}
	return faultVerdict("tool", "rejected", "", "", plain, rawBytes, dispatches)
}

func payloadVerdict(tool string, value any, rawBytes, dispatches int) OperationVerdict {
	if tool == "app_install" {
		return installVerdict(value, rawBytes, dispatches)
	}
	if tool == "meta.ping" {
		return OperationVerdict{State: "completed", Bytes: rawBytes, Dispatches: dispatches}
	}
	object, isObject := value.(map[string]any)
	if isObject {
		if errorText, ok := object["error"].(string); ok && !hasList(object) {
			raw, _ := object["code"].(string)
			mapped, known := mapOperationCode(raw)
			shown := errorText
			if raw != "" && !known && !hasHan(shown) {
				shown = "请更新手机工位后重试"
			}
			if !known {
				mapped = ""
			}
			return faultVerdict("tool", "rejected", mapped, raw, shown, rawBytes, dispatches)
		}
		if hasList(object) {
			return OperationVerdict{State: "completed", Bytes: rawBytes, Dispatches: dispatches}
		}
	}
	if _, isArray := value.([]any); isArray {
		return OperationVerdict{State: "completed", Bytes: rawBytes, Dispatches: dispatches}
	}
	return faultVerdict("payload", "uncertain", "badReply", "", "结果无法读取", rawBytes, dispatches)
}

func installVerdict(value any, rawBytes, dispatches int) OperationVerdict {
	object, ok := value.(map[string]any)
	if !ok {
		return faultVerdict("payload", "uncertain", "badReply", "", "结果无法读取", rawBytes, dispatches)
	}
	if timed, exists := object["timedOut"]; exists {
		flag, isBool := timed.(bool)
		if !isBool {
			return faultVerdict("payload", "uncertain", "badReply", "", "结果无法读取", rawBytes, dispatches)
		}
		if flag {
			return faultVerdict("payload", "uncertain", "timedOut", "", "这次还没有完成", rawBytes, dispatches)
		}
	}
	exit, exists := object["exitCode"]
	if !exists {
		return faultVerdict("payload", "uncertain", "badReply", "", "结果无法读取", rawBytes, dispatches)
	}
	code, integer := lexicalExit(exit)
	if !integer {
		return faultVerdict("payload", "uncertain", "badReply", "", "结果无法读取", rawBytes, dispatches)
	}
	if code != 0 {
		return faultVerdict("payload", "failed", "", "", "安装没有完成", rawBytes, dispatches)
	}
	if timed, exists := object["timedOut"].(bool); exists && !timed {
		return OperationVerdict{State: "completed", Bytes: rawBytes, Dispatches: dispatches}
	}
	return faultVerdict("payload", "uncertain", "badReply", "", "结果无法读取", rawBytes, dispatches)
}

func lexicalExit(value any) (int64, bool) {
	number, ok := value.(json.Number)
	if !ok {
		return 0, false
	}
	text := number.String()
	if text == "0" {
		return 0, true
	}
	if len(text) == 0 || text[0] < '1' || text[0] > '9' {
		return 0, false
	}
	for i := 1; i < len(text); i++ {
		if text[i] < '0' || text[i] > '9' {
			return 0, false
		}
	}
	code, err := strconv.ParseInt(text, 10, 64)
	if err != nil || code < 0 || code > 255 {
		return 0, false
	}
	return code, true
}

func decodeStrict(text string) (any, bool) {
	dec := json.NewDecoder(strings.NewReader(text))
	dec.UseNumber()
	var value any
	if err := dec.Decode(&value); err != nil {
		return nil, false
	}
	var extra any
	if err := dec.Decode(&extra); err != io.EOF {
		return nil, false
	}
	return value, true
}

func firstText(content any) (string, bool) {
	rows, ok := content.([]any)
	if !ok {
		return "", false
	}
	for _, row := range rows {
		item, ok := row.(map[string]any)
		if !ok || item["type"] != "text" {
			continue
		}
		text, ok := item["text"].(string)
		if ok {
			return text, true
		}
	}
	return "", false
}

func hasList(object map[string]any) bool {
	for _, value := range object {
		if _, ok := value.([]any); ok {
			return true
		}
	}
	return false
}

func duplicatePackages(tool, inputText string) bool {
	if tool != "storage_clean" && tool != "storage_batch" {
		return false
	}
	value, ok := decodeStrict(inputText)
	if !ok {
		return false
	}
	object, ok := value.(map[string]any)
	if !ok {
		return false
	}
	rows, ok := object["packages"].([]any)
	if !ok {
		return false
	}
	seen := map[string]bool{}
	for _, row := range rows {
		name, ok := row.(string)
		if !ok || seen[name] {
			return true
		}
		seen[name] = true
	}
	return false
}

func statusRead(tool, inputText string) bool {
	if tool != "storage_clean" && tool != "storage_batch" {
		return false
	}
	return statusAction(inputText)
}

func statusAction(inputText string) bool {
	value, ok := decodeStrict(inputText)
	if !ok {
		return false
	}
	object, ok := value.(map[string]any)
	if !ok {
		return false
	}
	action, _ := object["action"].(string)
	return action == "status"
}

func structuredTool(tool string) bool {
	switch tool {
	case "app_install", "storage_clean", "storage_batch", "media_albums", "media_items", "media_thumbnail", "media_delete", "trash_put", "trash_list", "trash_restore", "trash_purge":
		return true
	default:
		return false
	}
}

func toolName(method string) string {
	switch method {
	case "install.run":
		return "app_install"
	case "storage.clean":
		return "storage_clean"
	case "storage.batch":
		return "storage_batch"
	case "media.albums":
		return "media_albums"
	case "media.items":
		return "media_items"
	case "media.thumbnail":
		return "media_thumbnail"
	case "media.delete":
		return "media_delete"
	case "trash.put":
		return "trash_put"
	case "trash.list":
		return "trash_list"
	case "trash.restore":
		return "trash_restore"
	case "trash.purge":
		return "trash_purge"
	default:
		return method
	}
}

func mapOperationCode(raw string) (string, bool) {
	if raw == "" {
		return "", false
	}
	if raw == "UNSUPPORTED_GALLERY_VERSION" {
		return "unsupported", true
	}
	switch raw {
	case "invalid", "unsupported", "targetChanged", "denied", "busy", "timedOut", "badReply", "conflict", "notFound", "expired", "unavailable", "incomplete", "diskFull", "cancelled", "partial", "unknown":
		return raw, true
	default:
		return "", false
	}
}

func hasHan(text string) bool {
	for _, r := range text {
		if r > 127 {
			return true
		}
	}
	return false
}

func faultVerdict(layer, state, code, raw, message string, rawBytes, dispatches int) OperationVerdict {
	return OperationVerdict{
		Layer: layer, State: state, Code: code, RawCode: raw, Message: message,
		Bytes: rawBytes, Dispatches: dispatches, HasLayer: layer != "", HasCode: code != "",
	}
}
