package main

import (
	"context"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"phone-station/link"
)

func TestLanStaysOffUntilEnabled(t *testing.T) {
	cfg := config{GatewayToken: "test"}
	var started []string
	var stopped int
	var advertised int
	var adverts int
	g := &gateway{
		readConfig: func() (config, error) { return cfg, nil },
		writeConfig: func(value config) error {
			cfg = value
			return nil
		},
		lanAddresses: func() []net.IP {
			return []net.IP{net.ParseIP("8.8.8.8"), net.ParseIP("10.1.2.3"), net.ParseIP("192.168.1.9")}
		},
		lanIdentity: func() (link.Identity, error) {
			return link.Identity{Sign: func([]byte) ([]byte, error) { return []byte{1}, nil }}, nil
		},
		lanPeers: func() ([]link.PeerKey, error) { return nil, nil },
		lanStart: func(ips []net.IP, _ link.Identity, _ []link.PeerKey) (int, error) {
			started = nil
			for _, ip := range ips {
				started = append(started, ip.String())
			}
			return 43111, nil
		},
		lanStop: func() { stopped++ },
		lanAdvertise: func(port int, id string) (func(), error) {
			args, err := directAdvertiseArgs(port, id)
			if err != nil || port == 8765 || !strings.Contains(strings.Join(args, " "), directService) {
				t.Fatalf("advertise %d %v", port, err)
			}
			advertised = port
			adverts++
			return func() { adverts-- }, nil
		},
	}
	if snap := g.snapshot(cfg); snap.LanEnabled || snap.DirectListening || snap.DirectOnline || snap.Mode == "direct" {
		t.Fatal(snap)
	}
	rec := lanPost(g, `{"enabled":true}`)
	if rec.Code != http.StatusNoContent || !cfg.LanEnabled {
		t.Fatal(rec.Code, cfg.LanEnabled)
	}
	if len(started) != 2 || started[0] != "10.1.2.3" || started[1] != "192.168.1.9" || advertised != 43111 {
		t.Fatal(started, advertised)
	}
	snap := g.snapshot(cfg)
	if !snap.LanEnabled || !snap.DirectListening || snap.DirectOnline || !strings.Contains(snap.DirectAddrs, "10.1.2.3:43111") || strings.Contains(snap.DirectAddrs, "8.8.8.8") {
		t.Fatal(snap)
	}
	if lanPost(g, `{"enabled":false}`).Code != http.StatusNoContent || cfg.LanEnabled {
		t.Fatal(cfg.LanEnabled)
	}
	snap = g.snapshot(cfg)
	if snap.LanEnabled || snap.DirectListening || snap.DirectOnline || adverts != 0 || stopped < 2 {
		t.Fatal(snap, adverts, stopped)
	}
}

func TestLanRefusesPublicAddresses(t *testing.T) {
	cfg := config{GatewayToken: "test"}
	g := &gateway{
		readConfig:  func() (config, error) { return cfg, nil },
		writeConfig: func(value config) error { cfg = value; return nil },
		lanAddresses: func() []net.IP {
			return []net.IP{net.ParseIP("8.8.8.8"), net.ParseIP("127.0.0.1")}
		},
		lanIdentity: func() (link.Identity, error) {
			return link.Identity{Sign: func([]byte) ([]byte, error) { return []byte{1}, nil }}, nil
		},
		lanPeers: func() ([]link.PeerKey, error) { return nil, nil },
		lanStart: func([]net.IP, link.Identity, []link.PeerKey) (int, error) {
			t.Fatal("listen")
			return 0, nil
		},
		lanStop:      func() {},
		lanAdvertise: func(int, string) (func(), error) { return func() {}, nil },
	}
	if lanPost(g, `{"enabled":true}`).Code != http.StatusNoContent {
		t.Fatal("status")
	}
	snap := g.snapshot(cfg)
	if !snap.LanEnabled || snap.DirectListening || snap.DirectNote != "no-private" {
		t.Fatal(snap)
	}
}

func TestDirectCallBeatsRelay(t *testing.T) {
	cfg := config{GatewayToken: "test", RemoteURL: "https://relay.example", RemotePin: "pin"}
	called := false
	g := &gateway{
		readConfig: func() (config, error) { return cfg, nil },
		directCall: func(context.Context, string, string, []byte) (string, []byte, error) {
			called = true
			return "complete", []byte(`{"ok":true}`), nil
		},
	}
	g.state.remoteOnline = true
	g.state.directOnline = true
	g.state.selectMode(false)
	if g.mode() != "direct" {
		t.Fatal(g.mode())
	}
	rec := scopedCall(g, "test", "/mcp", `{"jsonrpc":"2.0","id":"1","method":"ping"}`)
	if rec.Code != http.StatusOK || !called || !strings.Contains(rec.Body.String(), "ok") {
		t.Fatal(rec.Code, called, rec.Body.String())
	}
}

func TestDirectAdvertiseUsesGivenPort(t *testing.T) {
	args, err := directAdvertiseArgs(43111, "0123456789abcdef0123456789abcdef")
	if err != nil {
		t.Fatal(err)
	}
	joined := strings.Join(args, " ")
	if !strings.Contains(joined, "_phonestation._tcp") || !strings.Contains(joined, "43111") || strings.Contains(joined, "8765") {
		t.Fatal(joined)
	}
	if _, err := directAdvertiseArgs(0, "0123456789abcdef0123456789abcdef"); err == nil {
		t.Fatal("port")
	}
}

func TestMicRequiresGatewayToken(t *testing.T) {
	g := &gateway{readConfig: func() (config, error) { return config{GatewayToken: "test"}, nil }}
	request := httptest.NewRequest(http.MethodGet, "http://127.0.0.1:18765/__mic", nil)
	request.Host = "127.0.0.1:18765"
	response := httptest.NewRecorder()
	g.ServeHTTP(response, request)
	if response.Code != http.StatusUnauthorized {
		t.Fatal(response.Code)
	}
}

func lanPost(g *gateway, body string) *httptest.ResponseRecorder {
	request := httptest.NewRequest(http.MethodPost, "/__lan", strings.NewReader(body))
	request.Host = "127.0.0.1:18765"
	request.Header.Set("Authorization", "Bearer test")
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	g.ServeHTTP(response, request)
	return response
}
