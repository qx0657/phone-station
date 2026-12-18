package v6

import (
	"context"
	"encoding/hex"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"phone-station/link"
)

func TestShippingRelayAcceptsScreenUpgrade(t *testing.T) {
	server, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	mac := newIdentity(t)
	phone := newIdentity(t)
	revoked := newIdentity(t)
	if err = server.reg.mutate(func(f *fileFormat) error {
		f.Devices = append(f.Devices,
			deviceRec{ID: hex.EncodeToString(mac.id[:]), PublicKey: encodeKey(mac.spki), Name: "办公室", Kind: "mac"},
			deviceRec{ID: hex.EncodeToString(phone.id[:]), PublicKey: encodeKey(phone.spki), Name: "手机", Kind: "phone"},
			deviceRec{ID: hex.EncodeToString(revoked.id[:]), PublicKey: encodeKey(revoked.spki), Name: "旧手机", Kind: "phone", Revoked: true},
		)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	httpServer := httptest.NewServer(server)
	defer httpServer.Close()
	base := strings.Replace(httpServer.URL, "http://", "ws://", 1)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	linkConn, _, err := websocket.Dial(ctx, base+"/v2/link", nil)
	if err != nil {
		t.Fatal("v2 link", err)
	}
	linkConn.CloseNow()
	other, err := http.Get(httpServer.URL + "/v1/none")
	if err != nil {
		t.Fatal(err)
	}
	other.Body.Close()
	if other.StatusCode != http.StatusNotFound {
		t.Fatal(other.StatusCode)
	}

	id := strings.Repeat("a", 32)
	proof := func(who identity, role, session string) string {
		t.Helper()
		message, err := link.ScreenAuthMessage(role, session, who.id[:])
		if err != nil {
			t.Fatal(err)
		}
		return hex.EncodeToString(who.id[:]) + "." + sign(t, who.key, message)
	}
	dial := func(role, token, session string) (*websocket.Conn, *http.Response, error) {
		return websocket.Dial(ctx, base+"/v1/screen/"+role+"/"+session, &websocket.DialOptions{HTTPHeader: http.Header{"Authorization": []string{"Bearer " + token}}})
	}
	if c, r, e := dial("desktop", "desktop", id); e == nil || r.StatusCode != http.StatusUnauthorized {
		if c != nil {
			c.CloseNow()
		}
		t.Fatal("static token")
	}
	if c, r, e := dial("desktop", proof(phone, "desktop", id), id); e == nil || r.StatusCode != http.StatusUnauthorized {
		if c != nil {
			c.CloseNow()
		}
		t.Fatal("role swap")
	}
	if c, r, e := dial("phone", proof(revoked, "phone", id), id); e == nil || r.StatusCode != http.StatusUnauthorized {
		if c != nil {
			c.CloseNow()
		}
		t.Fatal("revoked")
	}
	if _, r, e := websocket.Dial(ctx, base+"/v1/screen/desktop/"+id, &websocket.DialOptions{HTTPHeader: http.Header{
		"Authorization": []string{"Bearer " + proof(mac, "desktop", id)},
		"Origin":        []string{"http://localhost"},
	}}); e == nil || r.StatusCode != http.StatusForbidden {
		t.Fatal("origin")
	}
	if _, r, e := websocket.Dial(ctx, base+"/v1/screen/desktop/invalid", &websocket.DialOptions{HTTPHeader: http.Header{"Authorization": []string{"Bearer " + proof(mac, "desktop", strings.Repeat("b", 32))}}}); e == nil || r.StatusCode != http.StatusNotFound {
		t.Fatal("invalid id")
	}
	desktop, _, err := dial("desktop", proof(mac, "desktop", id), id)
	if err != nil {
		t.Fatal(err)
	}
	defer desktop.CloseNow()
	if c, r, e := dial("desktop", proof(mac, "desktop", id), id); e == nil || r.StatusCode != http.StatusConflict {
		if c != nil {
			c.CloseNow()
		}
		t.Fatal("duplicate")
	}
	phoneConn, _, err := dial("phone", proof(phone, "phone", id), id)
	if err != nil {
		t.Fatal(err)
	}
	defer phoneConn.CloseNow()
	_, ack, err := phoneConn.Read(ctx)
	if err != nil || len(ack) != 0 {
		t.Fatal("handshake", err)
	}
	frame := []byte{9, 8, 7}
	if err = phoneConn.Write(ctx, websocket.MessageBinary, frame); err != nil {
		t.Fatal(err)
	}
	_, got, err := desktop.Read(ctx)
	if err != nil || string(got) != string(frame) {
		t.Fatal("video", err)
	}
	desktop.CloseNow()
	deadline := time.Now().Add(3 * time.Second)
	for !server.screens.Retired(id) {
		if time.Now().After(deadline) {
			t.Fatal("not retired")
		}
		time.Sleep(time.Millisecond)
	}
	if c, r, e := dial("phone", proof(phone, "phone", id), id); e == nil || r.StatusCode != http.StatusConflict {
		if c != nil {
			c.CloseNow()
		}
		t.Fatal("replay")
	}
}
