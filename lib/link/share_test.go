package link

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestSharePaths(t *testing.T) {
	got, err := DropPhonePath("photo.png")
	if err != nil || got != "/storage/emulated/0/Download/手机工位/photo.png" {
		t.Fatalf("%v %s", err, got)
	}
	for _, name := range []string{"", ".", "..", "a/b", `a\b`} {
		if _, err := DropPhonePath(name); err == nil {
			t.Fatalf("accepted %q", name)
		}
	}
	name, err := ShareMacName("/storage/emulated/0/Download/手机工位/photo.png")
	if err != nil || name != "photo.png" {
		t.Fatalf("%v %s", err, name)
	}
	for _, phone := range []string{"/storage/emulated/0", "/storage/emulated/0/Android/data/secret", "/tmp/a", "../a"} {
		if _, err := ShareMacName(phone); err == nil {
			t.Fatalf("accepted %s", phone)
		}
	}
}

func TestShareResumeAndFrames(t *testing.T) {
	if off, err := ResumeOffset(true, 4, 9); err != nil || off != 0 {
		t.Fatalf("upload resume %v %d", err, off)
	}
	if off, err := ResumeOffset(false, 4, 9); err != nil || off != 0 {
		t.Fatalf("download resume %v %d", err, off)
	}
	if _, err := ResumeOffset(false, 10, 9); err == nil {
		t.Fatal("offset past the end")
	}
	payload := bytes.Repeat([]byte("ab"), 50)
	frames, err := DataFrames(7, payload, 30)
	if err != nil {
		t.Fatal(err)
	}
	var joined []byte
	for i, frame := range frames {
		if frame.Kind != KindData || frame.Channel != 7 || len(frame.Payload) > 30 {
			t.Fatalf("frame %d %#v", i, frame)
		}
		last := i == len(frames)-1
		if last && frame.Flags != FlagEnd {
			t.Fatal("last frame does not end")
		}
		if !last && frame.Flags != FlagMore {
			t.Fatal("middle frame ends early")
		}
		joined = append(joined, frame.Payload...)
	}
	if !bytes.Equal(joined, payload) {
		t.Fatal("frames did not reassemble")
	}
}

func TestShareOverLink(t *testing.T) {
	dest, err := DropPhonePath("note.txt")
	if err != nil || dest != "/storage/emulated/0/Download/手机工位/note.txt" {
		t.Fatal(err)
	}
	body := []byte("hello phone")
	frames, err := DataFrames(3, body, 4)
	if err != nil {
		t.Fatal(err)
	}
	left := make(chan Frame, 8)
	right := make(chan Frame, 8)
	mac := NewEndpoint(true, 64, 64, 0, time.Now())
	phone := NewEndpoint(false, 64, 64, 0, time.Now())
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan error, 2)
	go func() { done <- mac.Serve(ctx, memConn{r: right, w: left}, time.Now) }()
	go func() { done <- phone.Serve(ctx, memConn{r: left, w: right}, time.Now) }()
	if err := mac.Open(3); err != nil {
		t.Fatal(err)
	}
	for _, frame := range frames {
		if err := mac.Send(PriorityFile, frame); err != nil {
			t.Fatal(err)
		}
	}
	deadline := time.Now().Add(2 * time.Second)
	var got Chunk
	for time.Now().Before(deadline) {
		items := phone.Inbox()
		if len(items) == 1 && items[0].End {
			got = items[0]
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	if got.Channel != 3 || !bytes.Equal(got.Payload, body) {
		t.Fatalf("phone received %#v", got)
	}
	cancel()
	for i := 0; i < 2; i++ {
		select {
		case <-done:
		case <-time.After(2 * time.Second):
			t.Fatal("serve did not stop")
		}
	}
}

func TestPutFile(t *testing.T) {
	if _, _, err := shareHeader("../x", 1, 7); err == nil {
		t.Fatal("escaped")
	}
	phone, mac := newPair(t)
	listener := listenPair(t, phone, mac)
	defer listener.Close()
	accepted := acceptAsync(listener)
	session, err := DialLocal(listener.Addr(), mac.identity, phone.peer)
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	remote := awaitSession(t, accepted)
	defer remote.Close()
	dir := t.TempDir()
	done := make(chan struct{})
	go func() {
		defer close(done)
		receiveShare(t, remote, dir)
	}()
	body := []byte("hello phone")
	if err := session.PutFile(context.Background(), "note.txt", body); err != nil {
		t.Fatal(err)
	}
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("receive")
	}
	got, err := os.ReadFile(filepath.Join(dir, "note.txt"))
	if err != nil || !bytes.Equal(got, body) {
		t.Fatalf("saved %v %q", err, got)
	}
}

func TestPutFileLargerThanWindow(t *testing.T) {
	body := bytes.Repeat([]byte("w"), InitialWindow+100)
	phone, mac := newPair(t)
	listener := listenPair(t, phone, mac)
	defer listener.Close()
	accepted := acceptAsync(listener)
	session, err := DialLocal(listener.Addr(), mac.identity, phone.peer)
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	remote := awaitSession(t, accepted)
	defer remote.Close()
	dir := t.TempDir()
	remote.SetShareDir(dir)
	if err := session.PutFile(context.Background(), "wide.bin", body); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(filepath.Join(dir, "wide.bin"))
	if err != nil || !bytes.Equal(got, body) {
		t.Fatalf("saved %v %d", err, len(got))
	}

	back := t.TempDir()
	session.SetShareDir(back)
	if err := remote.PutFile(context.Background(), "back.bin", body); err != nil {
		t.Fatal(err)
	}
	got, err = os.ReadFile(filepath.Join(back, "back.bin"))
	if err != nil || !bytes.Equal(got, body) {
		t.Fatalf("return %v %d", err, len(got))
	}
}

func TestOfferFileToMac(t *testing.T) {
	phone, mac := newPair(t)
	listener := listenPair(t, phone, mac)
	defer listener.Close()
	accepted := acceptAsync(listener)
	session, err := DialLocal(listener.Addr(), mac.identity, phone.peer)
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	remote := awaitSession(t, accepted)
	defer remote.Close()
	dir := t.TempDir()
	session.SetShareDir(dir)
	body := []byte("from phone")
	if err := remote.PutFile(context.Background(), "note.txt", body); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(filepath.Join(dir, "note.txt"))
	if err != nil || !bytes.Equal(got, body) {
		t.Fatalf("saved %v %q", err, got)
	}
}

func receiveShare(t *testing.T, phone *LocalSession, dir string) {
	t.Helper()
	var header struct {
		Type string `json:"type"`
		Name string `json:"name"`
		Size int    `json:"size"`
	}
	var body []byte
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) && (header.Type != "share" || len(body) < header.Size) {
		messages, err := phone.readMessages()
		if err != nil {
			t.Error(err)
			return
		}
		for _, raw := range messages {
			if len(raw) > 0 && raw[0] == '{' && json.Unmarshal(raw, &header) == nil && header.Type == "share" {
				continue
			}
			body = append(body, raw...)
		}
	}
	if header.Type != "share" || header.Name != "note.txt" || len(body) != header.Size {
		t.Errorf("share %s %d", header.Type, len(body))
		return
	}
	if err := os.WriteFile(filepath.Join(dir, header.Name), body, 0o600); err != nil {
		t.Error(err)
		return
	}
	reply := []byte(fmt.Sprintf(`{"type":"shared","name":"%s","size":%d}`, header.Name, len(body)))
	if err := phone.Send(reply); err != nil {
		t.Error(err)
	}
}

func TestPullOriginalLargerThanEightMiB(t *testing.T) {
	payload := bytes.Repeat([]byte{0xab}, (8<<20)+1)
	payload[0] = 0xff
	payload[len(payload)-1] = 0x10
	phone, mac := newPair(t)
	listener := listenPair(t, phone, mac)
	defer listener.Close()
	host, _, err := net.SplitHostPort(listener.Addr())
	if err != nil || !net.ParseIP(host).IsLoopback() {
		t.Fatal(listener.Addr())
	}
	accepted := acceptAsync(listener)
	session, err := DialLocal(listener.Addr(), mac.identity, phone.peer)
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	remote := awaitSession(t, accepted)
	defer remote.Close()
	opens := 0
	smallPath := "/storage/emulated/0/DCIM/small.jpg"
	widePath := "/storage/emulated/0/DCIM/wide.jpg"
	small := []byte{0xff, 0x10}
	remote.SetShareSource(func(path string) (io.ReadCloser, int, error) {
		switch path {
		case smallPath:
			opens++
			return io.NopCloser(bytes.NewReader(small)), len(small), nil
		case widePath:
			opens++
			return io.NopCloser(bytes.NewReader(payload)), len(payload), nil
		default:
			t.Errorf("path %s", path)
			return nil, 0, os.ErrNotExist
		}
	})
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	got, err := session.Pull(ctx, smallPath)
	if err != nil || opens != 1 || !bytes.Equal(got, small) {
		t.Fatalf("small opens=%d err=%v got=%d", opens, err, len(got))
	}
	if _, err := session.Pull(ctx, widePath); !errors.Is(err, ErrFileLimit) || opens != 2 {
		t.Fatalf("byte adapter opens=%d err=%v", opens, err)
	}
	file, err := session.PullFile(ctx, widePath)
	if err != nil || opens != 3 {
		t.Fatalf("file opens=%d err=%v", opens, err)
	}
	got, err = io.ReadAll(file)
	if err != nil || file.Size() != int64(len(payload)) || !bytes.Equal(got, payload) {
		t.Fatalf("file err=%v size=%d got=%d", err, file.Size(), len(got))
	}
	if err := file.Close(); err != nil {
		t.Fatal(err)
	}
	if _, err := session.Pull(ctx, "/storage/emulated/0/Android/data/secret"); err == nil || opens != 3 {
		t.Fatal("android path", err, opens)
	}
}

func TestPullFileReclaimsFailureAndRetries(t *testing.T) {
	root := t.TempDir()
	prev := pullTempRoot
	pullTempRoot = func() string { return root }
	defer func() { pullTempRoot = prev }()
	phone, mac := newPair(t)
	listener := listenPair(t, phone, mac)
	defer listener.Close()
	accepted := acceptAsync(listener)
	session, err := DialLocal(listener.Addr(), mac.identity, phone.peer)
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	remote := awaitSession(t, accepted)
	defer remote.Close()
	remote.SetShareSource(func(string) (io.ReadCloser, int, error) {
		return nil, 0, os.ErrNotExist
	})
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := session.PullFile(ctx, "/storage/emulated/0/DCIM/wide.jpg"); err == nil {
		t.Fatal("cancelled pull delivered a file")
	}
	if leftover(t, root) {
		t.Fatal("cancelled pull left a temp file")
	}
	remote.SetShareSource(func(path string) (io.ReadCloser, int, error) {
		if path != "/storage/emulated/0/DCIM/wide.jpg" {
			return nil, 0, os.ErrNotExist
		}
		return io.NopCloser(bytes.NewReader([]byte{9})), 1, nil
	})
	ctx, cancel = context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	file, err := session.PullFile(ctx, "/storage/emulated/0/DCIM/wide.jpg")
	if err != nil {
		t.Fatal(err)
	}
	got, err := io.ReadAll(file)
	if err != nil || !bytes.Equal(got, []byte{9}) || file.Size() != 1 {
		t.Fatalf("retry %v %v size %d", got, err, file.Size())
	}
	if err := file.Close(); err != nil {
		t.Fatal(err)
	}
	if err := file.Close(); err != nil {
		t.Fatal(err)
	}
	if leftover(t, root) {
		t.Fatal("closed pull left a temp file")
	}
}

func TestPeerCandidateRefusesWithoutListening(t *testing.T) {
	local, err := PeerCandidate()
	if err != nil {
		t.Fatal(err)
	}
	local.Close()
	host, portText, err := net.SplitHostPort(local.Address)
	port, portErr := strconv.Atoi(portText)
	if err != nil || portErr != nil || port <= 0 || !PrivateUnicast(net.ParseIP(host)) {
		t.Fatal(local.Address)
	}
	conn, err := DialPeer(context.Background(), local.Address, nil)
	if conn != nil {
		conn.Close()
		t.Fatal("accepted")
	}
	var op *net.OpError
	if !errors.As(err, &op) {
		t.Fatal(err)
	}
	listener, err := PhoneListener(local.Address)
	if listener != nil || err == nil || !strings.Contains(err.Error(), "listen") {
		t.Fatal(listener, err)
	}
}

func pipeShare(t *testing.T, payload []byte) (io.Reader, <-chan error) {
	t.Helper()
	left, right := net.Pipe()
	errCh := make(chan error, 1)
	go func() {
		errCh <- WriteShareFrames(left, pullShareName, bytes.NewReader(payload), len(payload))
		left.Close()
	}()
	return right, errCh
}

func TestOutboundDialCarriesShareFrames(t *testing.T) {
	small := []byte{0xff, 0x11}
	right, errCh := pipeShare(t, small)
	got, err := ReadShareFrames(right)
	writeErr := <-errCh
	if writeErr != nil || err != nil || !bytes.Equal(got, small) {
		t.Fatalf("small write=%v read=%v len=%d", writeErr, err, len(got))
	}
	payload := bytes.Repeat([]byte{0x11}, (8<<20)+1)
	payload[0] = 0xff
	right, errCh = pipeShare(t, payload)
	file, err := ReadShareFile(right)
	writeErr = <-errCh
	if writeErr != nil || err != nil {
		t.Fatalf("file write=%v read=%v", writeErr, err)
	}
	got, err = io.ReadAll(file)
	if err != nil || file.Size() != int64(len(payload)) || !bytes.Equal(got, payload) {
		t.Fatalf("file err=%v size=%d got=%d", err, file.Size(), len(got))
	}
	if err := file.Close(); err != nil {
		t.Fatal(err)
	}
	right, errCh = pipeShare(t, payload)
	if _, err := ReadShareFrames(right); !errors.Is(err, ErrFileLimit) {
		t.Fatal(err)
	}
	if writeErr = <-errCh; writeErr != nil {
		t.Fatal(writeErr)
	}
	conn, err := DialPeer(context.Background(), "203.0.113.9:9", func(ctx context.Context, address string) (net.Conn, error) {
		if address != "203.0.113.9:9" {
			t.Errorf("address %s", address)
		}
		return nil, os.ErrDeadlineExceeded
	})
	if conn != nil || err == nil {
		t.Fatal(conn, err)
	}
	listener, err := PhoneListener("10.1.2.3:9")
	if listener != nil || err == nil || !strings.Contains(err.Error(), "listen") {
		t.Fatal(listener, err)
	}
}
