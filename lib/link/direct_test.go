package link

import (
	"bytes"
	"errors"
	"net"
	"testing"
	"time"
)

func TestPrivateUnicast(t *testing.T) {
	allowed := []string{"10.1.2.3", "172.16.0.1", "172.31.255.1", "192.168.0.8", "fd00::1"}
	for _, raw := range allowed {
		if !PrivateUnicast(net.ParseIP(raw)) {
			t.Fatalf("allowed %s", raw)
		}
	}
	refused := []string{"127.0.0.1", "::1", "0.0.0.0", "::", "8.8.8.8", "192.0.2.1", "169.254.1.1", "fe80::1", "224.0.0.1", "100.64.0.1", "255.255.255.255"}
	for _, raw := range refused {
		if PrivateUnicast(net.ParseIP(raw)) {
			t.Fatalf("refused %s", raw)
		}
	}
	if PrivateUnicast(nil) {
		t.Fatal("nil")
	}
	for _, ip := range []net.IP{net.ParseIP("8.8.8.8"), net.ParseIP("127.0.0.1"), net.ParseIP("0.0.0.0"), nil} {
		if _, err := ListenDirect(ip, Identity{}, nil); err == nil || err.Error() != "bind" {
			t.Fatalf("bind %v %v", ip, err)
		}
	}
}

func TestAdmitDirect(t *testing.T) {
	if err := AdmitDirect("GET", "/v2/link", "192.168.1.9:43123", false); err != nil {
		t.Fatal(err)
	}
	if err := AdmitDirect("GET", "/v2/link", "127.0.0.1:9", false); err == nil || err.Error() != "host" {
		t.Fatal(err)
	}
	if err := AdmitDirect("GET", "/v2/link", "8.8.8.8:9", false); err == nil || err.Error() != "host" {
		t.Fatal(err)
	}
	if err := AdmitDirect("GET", "/v2/link", "192.168.1.9:9", true); err == nil || err.Error() != "origin" {
		t.Fatal(err)
	}
	if err := AdmitDirect("POST", "/v2/link", "192.168.1.9:9", false); err == nil || err.Error() != "method" {
		t.Fatal(err)
	}
	if err := AdmitDirect("GET", "/v2/link?token=1", "192.168.1.9:9", false); err == nil || err.Error() != "path" {
		t.Fatal(err)
	}
	if err := AdmitDirect("GET", "/v1/mic", "192.168.1.9:43123", false); err != nil {
		t.Fatal(err)
	}
	if err := AdmitDirect("GET", "/v1/mic?x=1", "192.168.1.9:9", false); err == nil || err.Error() != "path" {
		t.Fatal(err)
	}
	if err := AdmitDirect("GET", "/v1/other", "192.168.1.9:9", false); err == nil || err.Error() != "path" {
		t.Fatal(err)
	}
}

func TestDirectMicStaysOffTheCallSession(t *testing.T) {
	phone, mac := newPair(t)
	listener := listenDirectLoopback(t, mac, []PeerKey{phone.peer})
	defer listener.Close()
	got := make(chan []byte, 1)
	listener.onMic = func(frame []byte) { got <- append([]byte(nil), frame...) }
	accepted := acceptDirectAsync(listener)
	session, err := DialMic(listener.Addr(), phone.identity, []PeerKey{mac.peer})
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	_, result := awaitDirectErr(accepted)
	if !errors.Is(result, errYield) {
		t.Fatal(result)
	}
	payload := []byte("PSM1")
	if err := session.WriteRaw(payload); err != nil {
		t.Fatal(err)
	}
	select {
	case frame := <-got:
		if !bytes.Equal(frame, payload) {
			t.Fatal("frame")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("missing audio")
	}
}

func TestDirectDelay(t *testing.T) {
	var retry DirectRetry
	if retry.Failed() != 5*time.Second || retry.Failed() != 15*time.Second || retry.Failed() != 30*time.Second || retry.Failed() != 60*time.Second {
		t.Fatal(retry.Failures())
	}
	retry.Reset()
	if retry.Failures() != 0 || DirectDelay(0) != 0 {
		t.Fatal("reset")
	}
}

func TestDirectHandshakeReady(t *testing.T) {
	phone, mac := newPair(t)
	listener := listenDirectLoopback(t, mac, []PeerKey{phone.peer})
	defer listener.Close()
	accepted := acceptDirectAsync(listener)
	session, err := DialDirect(listener.Addr(), phone.identity, []PeerKey{mac.peer})
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	remote := awaitDirect(t, accepted)
	defer remote.Close()
	if !session.Ready() || !remote.Ready() || session.Peer() != mac.identity.ID || remote.Peer() != phone.identity.ID {
		t.Fatal("ready")
	}
	done := make(chan struct{})
	go func() {
		_ = remote.Serve()
		close(done)
	}()
	body := []byte(`{"type":"call","op":"direct"}`)
	if err := session.Send(body); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(2 * time.Second)
	var got []byte
	for time.Now().Before(deadline) {
		chunks := remote.Engine().Inbox()
		if len(chunks) > 0 {
			got = chunks[0].Payload
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if !bytes.Equal(got, body) {
		t.Fatal("message")
	}
	session.Close()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("serve")
	}
}

func TestDirectUnknownPhone(t *testing.T) {
	phone, mac := newPair(t)
	listener := listenDirectLoopback(t, mac, []PeerKey{phone.peer})
	defer listener.Close()
	stranger := mustIdentity(t)
	accepted := acceptDirectAsync(listener)
	_, err := DialDirect(listener.Addr(), stranger, []PeerKey{mac.peer})
	if err == nil || err.Error() != "unknown_device" {
		t.Fatal(err)
	}
	if _, err := awaitDirectErr(accepted); err == nil || err.Error() != "unknown_device" {
		t.Fatal(err)
	}
	accepted = acceptDirectAsync(listener)
	_, err = DialDirect(listener.Addr(), stranger, []PeerKey{mac.peer})
	if err == nil || err.Error() != "403" {
		t.Fatal(err)
	}
	if _, err := awaitDirectErr(accepted); err == nil || err.Error() != "backoff" {
		t.Fatal(err)
	}
}

func TestDirectHostMustMatchBind(t *testing.T) {
	_, mac := newPair(t)
	listener := listenDirectLoopback(t, mac, nil)
	defer listener.Close()
	accepted := acceptDirectAsync(listener)
	status := rawUpgrade(t, listener.Addr(), "192.168.1.9", false)
	if status != "403" {
		t.Fatalf("host %s", status)
	}
	if _, err := awaitDirectErr(accepted); err == nil || err.Error() != "host" {
		t.Fatal(err)
	}
}

func listenDirectLoopback(t *testing.T, mac party, allow []PeerKey) *DirectListener {
	t.Helper()
	listener, err := listenDirect(net.ParseIP("127.0.0.1"), 0, mac.identity, allow)
	if err != nil {
		t.Fatal(err)
	}
	if listener.Bound().String() != "127.0.0.1" {
		t.Fatal(listener.Bound())
	}
	return listener
}

func acceptDirectAsync(listener *DirectListener) <-chan acceptResult {
	out := make(chan acceptResult, 1)
	go func() {
		session, err := listener.Accept()
		out <- acceptResult{session, err}
	}()
	return out
}

func awaitDirect(t *testing.T, ch <-chan acceptResult) *LocalSession {
	t.Helper()
	select {
	case result := <-ch:
		if result.err != nil {
			t.Fatal(result.err)
		}
		return result.session
	case <-time.After(5 * time.Second):
		t.Fatal("accept")
		return nil
	}
}

func awaitDirectErr(ch <-chan acceptResult) (*LocalSession, error) {
	select {
	case result := <-ch:
		return result.session, result.err
	case <-time.After(5 * time.Second):
		return nil, errors.New("accept")
	}
}
