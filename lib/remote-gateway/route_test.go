package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strconv"
	"sync/atomic"
	"testing"

	"phone-station/link"
)

func TestGatewayBulkBytesUseDirectAndShellStaysOnAdb(t *testing.T) {
	var saw []string
	g := testGateway("", func(ctx context.Context, cfg config, body []byte) (relayResponse, error) {
		saw = append(saw, "relay")
		return relayResponse{Status: http.StatusOK, Body: []byte(`{"jsonrpc":"2.0","id":"1","result":{}}`)}, nil
	})
	g.state.mode = "remote"
	g.state.localOnline = true
	g.state.remoteOnline = true
	g.state.directOnline = true
	g.linkLocal = true
	g.linkCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		saw = append(saw, "adb:"+method)
		return "complete", []byte(`{}`), nil
	}
	g.directCall = func(ctx context.Context, op, method string, body []byte) (string, []byte, error) {
		saw = append(saw, "direct:"+method)
		return "complete", []byte(`{}`), nil
	}
	cases := []struct {
		body string
		want string
	}{
		{`{"jsonrpc":"2.0","id":"1","method":"ping"}`, "relay"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"files_list","arguments":{"path":"/storage/emulated/0"}}}`, "direct:file.list"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"files_stat","arguments":{"path":"/storage/emulated/0/a.jpg"}}}`, "relay"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"media_thumbnail","arguments":{"path":"/storage/emulated/0/a.jpg"}}}`, "direct:media.thumbnail"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"media_items","arguments":{"album":"all"}}}`, "direct:media.items"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"files_read","arguments":{"path":"/storage/emulated/0/a.jpg","action":"bytes"}}}`, "direct:file.readbytes"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"station_file_bytes","arguments":{"path":"/storage/emulated/0/a.jpg"}}}`, "direct:file.bytes"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"shell_run","arguments":{"command":"id"}}}`, "adb:shell.exec"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"shell_run","arguments":{"action":"start","command":"id"}}}`, "adb:shell.start"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"app_install","arguments":{"path":"/storage/emulated/0/Download/a.apk"}}}`, "adb:install.run"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"station_shell_exec","arguments":{"command":"id"}}}`, "adb:shell.exec"},
		{`{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"station_install_run","arguments":{"path":"/storage/emulated/0/Download/a.apk"}}}`, "adb:install.run"},
	}
	for _, item := range cases {
		saw = nil
		response := callGateway(g, item.body)
		if response.Code != http.StatusOK || len(saw) != 1 || saw[0] != item.want {
			t.Fatalf("%s -> %d %v %s", item.want, response.Code, saw, response.Body.String())
		}
	}
}

func TestDirectoryListUsesDirectWithoutLocalPing(t *testing.T) {
	var pings atomic.Int32
	g := testGateway("", func(context.Context, config, []byte) (relayResponse, error) {
		t.Fatal("relay")
		return relayResponse{}, nil
	})
	g.state.mode = "local"
	g.state.localOnline = true
	g.state.remoteOnline = true
	g.state.directOnline = true
	g.linkLocal = true
	g.linkCall = func(context.Context, string, string, []byte) (string, []byte, error) {
		pings.Add(1)
		return "complete", []byte(`{}`), nil
	}
	g.directCall = func(_ context.Context, _, method string, _ []byte) (string, []byte, error) {
		if method != "file.list" {
			t.Fatalf("method %s", method)
		}
		return "complete", []byte(`{}`), nil
	}
	body := `{"jsonrpc":"2.0","id":"1","method":"tools/call","params":{"name":"files_list","arguments":{"path":"/storage/emulated/0"}}}`
	response := callGateway(g, body)
	if response.Code != http.StatusOK || pings.Load() != 0 {
		t.Fatalf("status=%d pings=%d %s", response.Code, pings.Load(), response.Body.String())
	}
}

func TestShareDownloadPeerThenRelay(t *testing.T) {
	phonePath := "/storage/emulated/0/DCIM/wide.jpg"
	payload := bytes.Repeat([]byte{0xab}, 200<<10)
	payload[0] = 0xff
	payload[len(payload)-1] = 0x10
	relayMac, relayPhone, relayStop := dialSharePair(t)
	defer relayStop()
	directMac, directPhone, directStop := dialSharePair(t)
	defer directStop()
	var relayOpens atomic.Int32
	var directOpens atomic.Int32
	var dials atomic.Int32
	relayPhone.SetShareSource(shareFile(t, phonePath, payload, &relayOpens))
	directBody := []byte{0xff, 'd', 'i', 'r', 'e', 'c', 't', 0x10}
	directPhone.SetShareSource(shareFile(t, phonePath, directBody, &directOpens))
	var phoneSaw atomic.Value
	var macSaw atomic.Value
	relayPhone.SetPeerDialer(func(ctx context.Context, address string) (net.Conn, error) {
		dials.Add(1)
		wantPrivate(t, address)
		phoneSaw.Store(address)
		return nil, context.DeadlineExceeded
	})
	g := testGateway("", nil)
	g.relaySession = relayMac
	g.peerDialer = func(ctx context.Context, address string) (net.Conn, error) {
		dials.Add(1)
		wantPrivate(t, address)
		macSaw.Store(address)
		return nil, context.DeadlineExceeded
	}
	body := shareGET(t, g, phonePath)
	phoneAt, _ := phoneSaw.Load().(string)
	macAt, _ := macSaw.Load().(string)
	if !bytes.Equal(body, payload) || relayOpens.Load() != 1 || directOpens.Load() != 0 || dials.Load() < 2 || phoneAt == "" || macAt == "" || phoneAt == macAt {
		t.Fatalf("relay opens=%d direct=%d dials=%d phone=%s mac=%s len=%d", relayOpens.Load(), directOpens.Load(), dials.Load(), phoneAt, macAt, len(body))
	}
	left, right := net.Pipe()
	defer left.Close()
	defer right.Close()
	relayOpens.Store(0)
	dials.Store(0)
	relayPhone.SetPeerDialer(func(ctx context.Context, address string) (net.Conn, error) {
		dials.Add(1)
		wantPrivate(t, address)
		return left, nil
	})
	g.peerDialer = func(ctx context.Context, address string) (net.Conn, error) {
		dials.Add(1)
		wantPrivate(t, address)
		return right, nil
	}
	body = shareGET(t, g, phonePath)
	if !bytes.Equal(body, payload) || relayOpens.Load() != 1 || dials.Load() != 2 {
		t.Fatalf("peer opens=%d dials=%d len=%d", relayOpens.Load(), dials.Load(), len(body))
	}
	g.state.directOnline = true
	g.directSession = directMac
	relayOpens.Store(0)
	body = shareGET(t, g, phonePath)
	if !bytes.Equal(body, directBody) || directOpens.Load() != 1 || relayOpens.Load() != 0 {
		t.Fatalf("direct opens=%d relay=%d %q", directOpens.Load(), relayOpens.Load(), body)
	}
	g.directSession = nil
	relayOpens.Store(0)
	directOpens.Store(0)
	dials.Store(0)
	relayPhone.SetPeerDialer(func(ctx context.Context, address string) (net.Conn, error) {
		dials.Add(1)
		wantPrivate(t, address)
		return nil, context.DeadlineExceeded
	})
	g.peerDialer = func(ctx context.Context, address string) (net.Conn, error) {
		dials.Add(1)
		wantPrivate(t, address)
		return nil, context.DeadlineExceeded
	}
	body = shareGET(t, g, phonePath)
	if !bytes.Equal(body, payload) || relayOpens.Load() != 1 || directOpens.Load() != 0 || dials.Load() < 2 {
		t.Fatalf("missing direct opens=%d relay=%d dials=%d len=%d", directOpens.Load(), relayOpens.Load(), dials.Load(), len(body))
	}
	denied := httptest.NewRequest(http.MethodGet, "/v2/share", nil)
	denied.Host = "127.0.0.1:18765"
	denied.Header.Set("Authorization", "Bearer test")
	denied.Header.Set("Phone-Station-Path", "/storage/emulated/0/../DCIM/a.jpg")
	rejected := httptest.NewRecorder()
	g.ServeHTTP(rejected, denied)
	if rejected.Code != http.StatusBadRequest {
		t.Fatal(rejected.Code)
	}
	listener, err := link.PhoneListener("10.1.2.3:9")
	if listener != nil || err == nil {
		t.Fatal(listener, err)
	}
}

func wantPrivate(t *testing.T, address string) {
	t.Helper()
	host, portText, err := net.SplitHostPort(address)
	if err != nil {
		t.Errorf("candidate %s", address)
		return
	}
	port, err := strconv.Atoi(portText)
	if err != nil || port <= 0 || !link.PrivateUnicast(net.ParseIP(host)) {
		t.Errorf("candidate %s", address)
	}
}

func shareFile(t *testing.T, want string, payload []byte, opens *atomic.Int32) link.ShareOpen {
	t.Helper()
	return func(path string) (io.ReadCloser, int, error) {
		if path != want {
			t.Errorf("path %s", path)
			return nil, 0, os.ErrNotExist
		}
		opens.Add(1)
		return io.NopCloser(bytes.NewReader(append([]byte(nil), payload...))), len(payload), nil
	}
}

func dialSharePair(t *testing.T) (mac, phone *link.LocalSession, stop func()) {
	t.Helper()
	phoneID := testIdentity(t)
	macID := testIdentity(t)
	listener, err := link.ListenLocal(phoneID, []link.PeerKey{{ID: macID.ID, SPKI: macID.SPKI}})
	if err != nil {
		t.Fatal(err)
	}
	host, _, err := net.SplitHostPort(listener.Addr())
	if err != nil || !net.ParseIP(host).IsLoopback() {
		t.Fatal(listener.Addr())
	}
	accepted := make(chan *link.LocalSession, 1)
	go func() {
		session, err := listener.Accept()
		if err != nil {
			accepted <- nil
			return
		}
		accepted <- session
	}()
	macSession, err := link.DialLocal(listener.Addr(), macID, link.PeerKey{ID: phoneID.ID, SPKI: phoneID.SPKI})
	if err != nil {
		t.Fatal(err)
	}
	phoneSession := <-accepted
	if phoneSession == nil {
		t.Fatal("accept")
	}
	return macSession, phoneSession, func() {
		_ = macSession.Close()
		_ = phoneSession.Close()
		_ = listener.Close()
	}
}

func testIdentity(t *testing.T) link.Identity {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	spki, err := x509.MarshalPKIXPublicKey(&key.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	var id [16]byte
	copy(id[:], link.DeviceID(spki))
	return link.Identity{ID: id, SPKI: spki, Sign: func(message []byte) ([]byte, error) {
		sum := sha256.Sum256(message)
		return ecdsa.SignASN1(rand.Reader, key, sum[:])
	}}
}

func shareGET(t *testing.T, g *gateway, path string) []byte {
	t.Helper()
	request := httptest.NewRequest(http.MethodGet, "/v2/share", nil)
	request.Host = "127.0.0.1:18765"
	request.Header.Set("Authorization", "Bearer test")
	request.Header.Set("Phone-Station-Path", path)
	response := httptest.NewRecorder()
	g.ServeHTTP(response, request)
	if response.Code != http.StatusOK {
		t.Fatalf("%d %s", response.Code, response.Body.String())
	}
	if response.Header().Get("Content-Type") != "application/octet-stream" || response.Header().Get("Content-Length") != strconv.Itoa(response.Body.Len()) {
		t.Fatalf("headers %v", response.Header())
	}
	return response.Body.Bytes()
}
