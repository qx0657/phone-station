package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"phone-station/link"
)

// TestRelay6ProcessRestart starts the current v6 command on 127.0.0.1, drops a
// counted change before its answer, restarts the same state directory, and only
// queries. The relay does not store or replay the call. A missing result is unknown.
func TestRelay6ProcessRestart(t *testing.T) {
	dir := t.TempDir()
	certFile, keyFile := writeCert(t)
	pin := certPin(t, certFile)
	first, err := start("127.0.0.1:0", certFile, keyFile, dir, "")
	if err != nil {
		t.Fatal(err)
	}
	requireLoopback(t, first.addr)
	macID := relayIdentity(t)
	phoneID := relayIdentity(t)
	enrollDevice(t, first, pin, macID)
	enrollDevice(t, first, pin, phoneID)

	const (
		readOp   = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
		changeOp = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
		neverOp  = "cccccccccccccccccccccccccccccccc"
	)
	desk := newRestartDesk()
	macSession, phoneSession := bindPair(t, first.addr, pin, macID, phoneID)
	phoneDone := make(chan error, 1)
	go func() { phoneDone <- serveRestartPhone(phoneSession, desk) }()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	state, body, err := macSession.Call(ctx, readOp, "station.read", []byte("{}"))
	if err != nil || state != "complete" || string(body) != "ok" {
		t.Fatalf("read %s %q %v", state, body, err)
	}
	select {
	case serveErr := <-phoneDone:
		t.Fatalf("phone before the change: %v", serveErr)
	default:
	}
	reads, changes := desk.counts()
	if reads != 1 || changes != 0 {
		t.Fatalf("after read: reads %d changes %d", reads, changes)
	}

	callDone := make(chan error, 1)
	go func() {
		changeCtx, changeCancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer changeCancel()
		_, _, callErr := macSession.Call(changeCtx, changeOp, "station.change", []byte("{}"))
		callDone <- callErr
	}()
	select {
	case <-desk.entered:
	case <-time.After(5 * time.Second):
		t.Fatal("change did not start")
	}
	reads, changes = desk.counts()
	if reads != 1 || changes != 1 {
		t.Fatalf("at change: reads %d changes %d", reads, changes)
	}
	macSession.Close()
	phoneSession.Close()
	close(desk.release)
	select {
	case callErr := <-callDone:
		if callErr == nil {
			t.Fatal("change was answered")
		}
	case <-time.After(5 * time.Second):
		t.Fatal("change call hung")
	}
	select {
	case serveErr := <-phoneDone:
		if serveErr != nil {
			t.Fatal(serveErr)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("phone hung")
	}
	reads, changes = desk.counts()
	if reads != 1 || changes != 1 {
		t.Fatalf("after disconnect: reads %d changes %d", reads, changes)
	}
	assertRelayKeptNoCall(t, dir, changeOp)

	firstAddr := first.addr
	if err := first.close(); err != nil {
		t.Fatal(err)
	}
	if err := probeLoopback(firstAddr); err != nil {
		t.Fatal(err)
	}
	second, err := start("127.0.0.1:0", certFile, keyFile, dir, "")
	if err != nil {
		t.Fatal(err)
	}
	secondClosed := false
	t.Cleanup(func() {
		if !secondClosed {
			_ = second.close()
		}
	})
	requireLoopback(t, second.addr)
	assertRelayKeptNoCall(t, dir, changeOp)

	macSession, phoneSession = bindPair(t, second.addr, pin, macID, phoneID)
	phoneDone = make(chan error, 1)
	go func() { phoneDone <- serveRestartPhone(phoneSession, desk) }()
	queryCtx, queryCancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer queryCancel()
	assertQuery(t, macSession, queryCtx, changeOp, "unknown", nil)
	assertQuery(t, macSession, queryCtx, changeOp, "unknown", nil)
	assertQuery(t, macSession, queryCtx, neverOp, "unknown", nil)
	assertQuery(t, macSession, queryCtx, readOp, "complete", []byte("ok"))
	reads, changes = desk.counts()
	if reads != 1 || changes != 1 {
		t.Fatalf("after query: reads %d changes %d", reads, changes)
	}
	macSession.Close()
	phoneSession.Close()
	select {
	case serveErr := <-phoneDone:
		if serveErr != nil {
			t.Fatal(serveErr)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("phone hung after query")
	}
	secondAddr := second.addr
	if err := second.close(); err != nil {
		t.Fatal(err)
	}
	secondClosed = true
	if err := probeLoopback(secondAddr); err != nil {
		t.Fatal(err)
	}
}

func assertQuery(t *testing.T, session *link.LocalSession, ctx context.Context, op, want string, body []byte) {
	t.Helper()
	replies, err := session.Query(ctx, []string{op})
	if err != nil || len(replies) != 1 || replies[0].Op != op || replies[0].State != want || string(replies[0].Body) != string(body) {
		t.Fatalf("query %s got %+v %v", op, replies, err)
	}
}

func probeLoopback(addr string) error {
	listener, err := net.Listen("tcp", addr)
	if err != nil {
		return err
	}
	return listener.Close()
}

func requireLoopback(t *testing.T, addr string) {
	t.Helper()
	host, port, err := net.SplitHostPort(addr)
	if err != nil || host != "127.0.0.1" || port == "" || port == "0" {
		t.Fatalf("addr %s", addr)
	}
}

func certPin(t *testing.T, certFile string) []byte {
	t.Helper()
	raw, err := os.ReadFile(certFile)
	if err != nil {
		t.Fatal(err)
	}
	block, _ := pem.Decode(raw)
	if block == nil {
		t.Fatal("cert")
	}
	cert, err := x509.ParseCertificate(block.Bytes)
	if err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256(cert.RawSubjectPublicKeyInfo)
	return sum[:]
}

func relayIdentity(t *testing.T) link.Identity {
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
	return link.Identity{
		ID:   id,
		SPKI: spki,
		Sign: func(message []byte) ([]byte, error) {
			sum := sha256.Sum256(message)
			return ecdsa.SignASN1(rand.Reader, key, sum[:])
		},
	}
}

func enrollDevice(t *testing.T, running *running, pin []byte, id link.Identity) {
	t.Helper()
	code, err := running.server.IssueEnroll()
	if err != nil {
		t.Fatal(err)
	}
	raw, err := hex.DecodeString(code)
	if err != nil || len(raw) != 16 {
		t.Fatal("code")
	}
	session, err := link.DialRelayEnroll(running.addr, pin, id, raw, "办公室", "main")
	if err != nil || !session.Ready() {
		t.Fatal(err)
	}
	if err := session.Close(); err != nil {
		t.Fatal(err)
	}
}

func bindPair(t *testing.T, addr string, pin []byte, macID, phoneID link.Identity) (*link.LocalSession, *link.LocalSession) {
	t.Helper()
	macRelay, err := link.DialRelay(addr, pin, macID, "main", "test")
	if err != nil {
		t.Fatal(err)
	}
	phoneRelay, err := link.DialRelay(addr, pin, phoneID, "main", "test")
	if err != nil {
		t.Fatal(err)
	}
	mac := macRelay.Bind(phoneID.ID, true)
	phone := phoneRelay.Bind(macID.ID, false)
	if mac == nil || phone == nil {
		t.Fatal("bind")
	}
	return mac, phone
}

func assertRelayKeptNoCall(t *testing.T, dir, op string) {
	t.Helper()
	body, err := os.ReadFile(filepath.Join(dir, "registry.json"))
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(body), op) || strings.Contains(string(body), "station.change") {
		t.Fatal("relay stored the call")
	}
}

type restartReceipt struct {
	state string
	body  []byte
}

type restartDesk struct {
	mu       sync.Mutex
	reads    int
	changes  int
	receipts map[string]restartReceipt
	entered  chan struct{}
	release  chan struct{}
	once     sync.Once
}

func newRestartDesk() *restartDesk {
	return &restartDesk{
		receipts: map[string]restartReceipt{},
		entered:  make(chan struct{}),
		release:  make(chan struct{}),
	}
}

func (d *restartDesk) counts() (int, int) {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.reads, d.changes
}

func (d *restartDesk) read(op string) (string, []byte) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.reads++
	body := []byte("ok")
	d.receipts[op] = restartReceipt{state: "complete", body: append([]byte(nil), body...)}
	return "complete", body
}

func (d *restartDesk) changed(op string) {
	d.mu.Lock()
	d.changes++
	d.receipts[op] = restartReceipt{state: "running"}
	d.mu.Unlock()
	d.once.Do(func() { close(d.entered) })
	<-d.release
	d.mu.Lock()
	if got := d.receipts[op]; got.state == "running" {
		d.receipts[op] = restartReceipt{state: "unknown"}
	}
	d.mu.Unlock()
}

func (d *restartDesk) lookup(op string) (string, []byte) {
	d.mu.Lock()
	defer d.mu.Unlock()
	got, ok := d.receipts[op]
	if !ok || got.state == "running" {
		return "unknown", nil
	}
	return got.state, append([]byte(nil), got.body...)
}

type restartMsg struct {
	Type   string   `json:"type"`
	Op     string   `json:"op,omitempty"`
	Method string   `json:"method,omitempty"`
	State  string   `json:"state,omitempty"`
	Result string   `json:"result,omitempty"`
	Ops    []string `json:"ops,omitempty"`
}

func (d *restartDesk) dispatch(session *link.LocalSession, raw []byte) error {
	var msg restartMsg
	if err := json.Unmarshal(raw, &msg); err != nil {
		return err
	}
	switch msg.Type {
	case "call":
		switch msg.Method {
		case "station.read":
			state, body := d.read(msg.Op)
			return writeRestart(session, restartMsg{Type: "result", Op: msg.Op, State: state, Result: base64.StdEncoding.EncodeToString(body)})
		case "station.change":
			d.changed(msg.Op)
			return nil
		default:
			return errors.New("method")
		}
	case "query":
		for _, op := range msg.Ops {
			state, body := d.lookup(op)
			reply := restartMsg{Type: "status", Op: op, State: state}
			if len(body) > 0 {
				reply.Result = base64.StdEncoding.EncodeToString(body)
			}
			if err := writeRestart(session, reply); err != nil {
				return err
			}
		}
		return nil
	default:
		return nil
	}
}

func writeRestart(session *link.LocalSession, msg restartMsg) error {
	raw, err := json.Marshal(msg)
	if err != nil {
		return err
	}
	return session.Send(raw)
}

func serveRestartPhone(session *link.LocalSession, desk *restartDesk) error {
	for {
		raw, err := session.ReadRaw()
		if err != nil {
			return nil
		}
		frame, err := link.Decode(raw, link.MainPayload)
		if err != nil {
			return err
		}
		if err := session.Engine().Accept(frame); err != nil {
			return err
		}
		chunks := session.Engine().Inbox()
		if err := drainRestart(session); err != nil {
			return err
		}
		for _, chunk := range chunks {
			if chunk.Channel != 0 {
				continue
			}
			if err := desk.dispatch(session, chunk.Payload); err != nil {
				return err
			}
		}
	}
}

func drainRestart(session *link.LocalSession) error {
	for {
		frame, ok := session.Mux().Pull()
		if !ok {
			return session.Engine().Fail()
		}
		raw, err := link.Encode(frame, link.MainPayload)
		if err != nil {
			return err
		}
		if err := session.WriteRaw(raw); err != nil {
			return err
		}
	}
}
