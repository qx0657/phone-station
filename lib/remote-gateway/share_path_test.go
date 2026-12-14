package main

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

func TestSharePathUnescapeAndDirectFallback(t *testing.T) {
	raw := "/storage/emulated/0/BaiduNetdisk/来自：ALI-AN00/DCIM/Camera/摩的师傅二维码.jpg"
	encoded := encodeSharePath(raw)
	if strings.Contains(encoded, "来") || !strings.Contains(encoded, "%") {
		t.Fatal(encoded)
	}
	if decode, err := decodeSharePath(encoded); err != nil || decode != raw {
		t.Fatal(decode, err)
	}
	plain := "/storage/emulated/0/DCIM/Camera/a.jpg"
	if decode, err := decodeSharePath(plain); err != nil || decode != plain {
		t.Fatal(decode, err)
	}
	if _, err := decodeSharePath("/storage/emulated/0/%2e%2e/DCIM/a.jpg"); err == nil {
		t.Fatal("encoded dotdot accepted")
	}

	g := testGateway("", nil)
	g.state.directOnline = true
	var relayCalls atomic.Int32
	g.directShare = func(ctx context.Context, path string) ([]byte, error) {
		if path != raw {
			t.Errorf("direct path %q", path)
		}
		return nil, errors.New("direct")
	}
	g.relayShare = func(ctx context.Context, path string) ([]byte, error) {
		relayCalls.Add(1)
		if path != raw {
			t.Errorf("relay path %q", path)
		}
		return []byte("jpeg-bytes"), nil
	}
	body := shareGET(t, g, encoded)
	if string(body) != "jpeg-bytes" || relayCalls.Load() != 1 {
		t.Fatalf("body %q relay %d", body, relayCalls.Load())
	}

	g.directShare = func(ctx context.Context, path string) ([]byte, error) {
		return []byte("direct-ok"), nil
	}
	relayCalls.Store(0)
	request := httptest.NewRequest(http.MethodGet, "/v2/share", nil)
	request.Host = "127.0.0.1:18765"
	request.Header.Set("Authorization", "Bearer test")
	request.Header.Set("Phone-Station-Path", encoded)
	response := httptest.NewRecorder()
	g.ServeHTTP(response, request)
	if response.Code != http.StatusOK || response.Body.String() != "direct-ok" || relayCalls.Load() != 0 {
		t.Fatalf("success fell through %q relay %d code %d", response.Body.String(), relayCalls.Load(), response.Code)
	}
	if response.Header().Get("Content-Type") != "application/octet-stream" || response.Header().Get("Content-Length") != "9" {
		t.Fatalf("headers %v", response.Header())
	}

	denied := httptest.NewRequest(http.MethodGet, "/v2/share", nil)
	denied.Host = "127.0.0.1:18765"
	denied.Header.Set("Authorization", "Bearer test")
	denied.Header.Set("Phone-Station-Path", "/storage/emulated/0/%2e%2e/DCIM/a.jpg")
	rejected := httptest.NewRecorder()
	g.ServeHTTP(rejected, denied)
	if rejected.Code != http.StatusBadRequest {
		t.Fatal(rejected.Code)
	}
}

func encodeSharePath(path string) string {
	var b strings.Builder
	for _, c := range []byte(path) {
		switch {
		case c >= 'A' && c <= 'Z', c >= 'a' && c <= 'z', c >= '0' && c <= '9', strings.ContainsRune("/-._~", rune(c)):
			b.WriteByte(c)
		default:
			fmt.Fprintf(&b, "%%%02X", c)
		}
	}
	return b.String()
}
