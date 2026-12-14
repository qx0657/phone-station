package stationd

import (
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestStartLocalScreenEndToEnd(t *testing.T) {
	serverFile := filepath.Join(t.TempDir(), "scrcpy-server-4.1")
	payload := []byte("fake-scrcpy-server-jar-bytes")
	if err := os.WriteFile(serverFile, payload, 0o644); err != nil {
		t.Fatal(err)
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()

	var (
		mu          sync.Mutex
		pushedBytes []byte
		shellCmd    string
		abstractIdx int
		controlGot  = make(chan []byte, 4)
		videoDone   = make(chan struct{})
	)

	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				defer c.Close()
				svc := readService(t, c)
				if svc != "host:transport:FAKE123" {
					t.Errorf("unexpected transport: %s", svc)
					return
				}
				writeOK(t, c)
				next := readService(t, c)
				switch {
				case next == "sync:":
					writeOK(t, c)
					var head [8]byte
					if _, err := io.ReadFull(c, head[:]); err != nil {
						return
					}
					op := string(head[:4])
					arg := binary.LittleEndian.Uint32(head[4:8])
					if op == "STAT" {
						buf := make([]byte, arg)
						_, _ = io.ReadFull(c, buf)
						// Report missing file (mode=0, size=0)
						var rep [16]byte
						copy(rep[:4], "STAT")
						_, _ = c.Write(rep[:])
						return
					}
					if op == "SEND" {
						target := make([]byte, arg)
						_, _ = io.ReadFull(c, target)
						var data bytes.Buffer
						for {
							var ch [8]byte
							if _, err := io.ReadFull(c, ch[:]); err != nil {
								return
							}
							kind := string(ch[:4])
							n := binary.LittleEndian.Uint32(ch[4:8])
							if kind == "DATA" {
								chunk := make([]byte, n)
								_, _ = io.ReadFull(c, chunk)
								data.Write(chunk)
							} else if kind == "DONE" {
								break
							}
						}
						mu.Lock()
						pushedBytes = data.Bytes()
						mu.Unlock()
						var ok [8]byte
						copy(ok[:4], "OKAY")
						_, _ = c.Write(ok[:])
					}
				case strings.HasPrefix(next, "shell,v2,raw:"):
					writeOK(t, c)
					mu.Lock()
					shellCmd = next
					mu.Unlock()
					// Keep shell alive until closed
					_, _ = io.Copy(io.Discard, c)
				case strings.HasPrefix(next, "localabstract:scrcpy_"):
					writeOK(t, c)
					mu.Lock()
					idx := abstractIdx
					abstractIdx++
					mu.Unlock()
					switch idx {
					case 0: // video
						var v bytes.Buffer
						v.Write([]byte("h264"))
						var hdr [12]byte
						binary.BigEndian.PutUint64(hdr[:8], 1<<62)
						binary.BigEndian.PutUint32(hdr[8:], 4)
						v.Write(hdr[:])
						v.Write([]byte{0, 0, 0, 1})
						_, _ = c.Write(v.Bytes())
						<-videoDone
					case 1: // audio disabled marker
						_, _ = c.Write([]byte{0, 0, 0, 1})
						<-videoDone
					case 2: // control
						buf := make([]byte, 14)
						if _, err := io.ReadFull(c, buf); err == nil {
							controlGot <- buf
						}
						<-videoDone
					}
				}
			}(conn)
		}
	}()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	bridge, err := StartLocalScreen(ctx, LocalScreenOptions{
		AdbAddr:    ln.Addr().String(),
		Serial:     "FAKE123",
		ServerPath: serverFile,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer func() {
		close(videoDone)
		_ = bridge.Close()
	}()

	mu.Lock()
	gotPushed := append([]byte(nil), pushedBytes...)
	gotShell := shellCmd
	mu.Unlock()
	if !bytes.Equal(gotPushed, payload) {
		t.Fatalf("pushed mismatch: %q", gotPushed)
	}
	if !strings.Contains(gotShell, "com.genymobile.scrcpy.Server 4.1") {
		t.Fatalf("shell command mismatch: %s", gotShell)
	}

	client, err := net.DialTimeout("tcp", bridge.Addr, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	_ = client.SetDeadline(time.Now().Add(2 * time.Second))

	seenVideoCodec := false
	seenVideoConfig := false
	seenAudioDisabled := false
	for !(seenVideoCodec && seenVideoConfig && seenAudioDisabled) {
		var head [4]byte
		if _, err := io.ReadFull(client, head[:]); err != nil {
			t.Fatal(err)
		}
		n := binary.BigEndian.Uint32(head[:])
		pkt := make([]byte, n)
		if _, err := io.ReadFull(client, pkt); err != nil {
			t.Fatal(err)
		}
		if len(pkt) == 5 && pkt[0] == 0 && string(pkt[1:]) == "h264" {
			seenVideoCodec = true
		}
		if len(pkt) == 17 && pkt[0] == 1 {
			seenVideoConfig = true
		}
		if len(pkt) == 5 && pkt[0] == 2 && binary.BigEndian.Uint32(pkt[1:]) == 0 {
			seenAudioDisabled = true
		}
	}

	// Send a valid KEYCODE_BACK down control packet (14 bytes)
	keyPkt := make([]byte, 14)
	keyPkt[0] = 0
	keyPkt[1] = 0
	binary.BigEndian.PutUint32(keyPkt[2:6], 4)
	var cHead [4]byte
	binary.BigEndian.PutUint32(cHead[:], uint32(len(keyPkt)))
	if _, err := client.Write(append(cHead[:], keyPkt...)); err != nil {
		t.Fatal(err)
	}

	select {
	case got := <-controlGot:
		if !bytes.Equal(got, keyPkt) {
			t.Fatalf("control mismatch: %x", got)
		}
	case <-time.After(time.Second):
		t.Fatal("control packet did not arrive")
	}
}

func TestHalfControlFrameIsDropped(t *testing.T) {
	if validLocalControl([]byte{0, 1, 0, 0}) {
		t.Fatal("half key packet accepted")
	}
	var head [4]byte
	binary.BigEndian.PutUint32(head[:], 14)
	short := append(head[:], []byte{0, 1, 0, 0}...)
	var out bytes.Buffer
	err := pumpControlUplink(bytes.NewReader(short), &out)
	if err == nil {
		t.Fatal("truncated control frame accepted")
	}
	if out.Len() != 0 {
		t.Fatal("truncated control frame was forwarded")
	}
}

func TestValidLocalControl(t *testing.T) {
	key := make([]byte, 14)
	key[0] = 0
	key[1] = 1
	if !validLocalControl(key) {
		t.Fatal("valid key rejected")
	}
	touch := make([]byte, 32)
	touch[0] = 2
	touch[1] = 0
	if !validLocalControl(touch) {
		t.Fatal("valid touch rejected")
	}
	text := append([]byte{1, 0, 0, 0, 2}, []byte("hi")...)
	if !validLocalControl(text) {
		t.Fatal("valid text rejected")
	}
	// Clipboard injection (type 9) must be rejected
	if validLocalControl([]byte{9, 0, 0, 0, 1, 'a'}) {
		t.Fatal("clipboard type must be rejected")
	}
}
