package link

import (
	"bytes"
	"context"
	"errors"
	"net"
	"strings"
	"testing"
)

func TestBulkRouteKeepsShellOnAdb(t *testing.T) {
	if BulkRoute("media.thumbnail", true, true) != "direct" || BulkRoute("media.items", true, true) != "direct" {
		t.Fatal("thumbnail page")
	}
	if BulkRoute("file.list", true, true) != "direct" || BulkRoute("file.list", true, false) != "" {
		t.Fatal("directory")
	}
	if BulkRoute("file.readbytes", true, true) != "direct" || BulkRoute("file.bytes", true, true) != "direct" {
		t.Fatal("file bytes")
	}
	if BulkRoute("shell.exec", true, true) != "adb" || BulkRoute("shell.start", true, true) != "adb" || BulkRoute("shell.call", true, true) != "adb" {
		t.Fatal("shell")
	}
	if BulkRoute("install.run", true, true) != "adb" || BulkRoute("install.call", true, true) != "adb" {
		t.Fatal("install")
	}
	if BulkRoute("file.stat", true, true) != "" || BulkRoute("meta.ping", true, true) != "" {
		t.Fatal("control")
	}
	if BulkRoute("media.thumbnail", true, false) != "" || BulkRoute("shell.exec", false, true) != "" {
		t.Fatal("missing session")
	}
}

func TestFetchOriginalFallsBackWithoutListening(t *testing.T) {
	listener, err := PhoneListener("0.0.0.0:9")
	if listener != nil || err == nil || !strings.Contains(err.Error(), "listen") {
		t.Fatal(listener, err)
	}
	dialed := false
	relayed := false
	_, _, err = FetchOriginal(context.Background(), OriginalPlan{
		Listen: func(string) error {
			t.Fatal("listen was invoked")
			return nil
		},
		Dial: func(context.Context) ([]byte, error) {
			dialed = true
			return []byte("peer"), nil
		},
		Relay: func(context.Context) ([]byte, error) {
			relayed = true
			return []byte("relay"), nil
		},
	})
	if err == nil || !strings.Contains(err.Error(), "listen") || dialed || relayed {
		t.Fatal(err, dialed, relayed)
	}
	body, via, err := FetchOriginal(context.Background(), OriginalPlan{
		Dial: func(context.Context) ([]byte, error) {
			return []byte("punched"), nil
		},
		Relay: func(context.Context) ([]byte, error) {
			t.Fatal("relay after a successful dial")
			return nil, errors.New("relay")
		},
	})
	if err != nil || via != "peer" || string(body) != "punched" {
		t.Fatalf("peer %s %q %v", via, body, err)
	}
	body, via, err = FetchOriginal(context.Background(), OriginalPlan{
		Dial: func(context.Context) ([]byte, error) {
			return nil, errors.New("symmetric nat")
		},
		Relay: func(context.Context) ([]byte, error) {
			return []byte("original"), nil
		},
	})
	if err != nil || via != "relay" || string(body) != "original" {
		t.Fatalf("relay %s %q %v", via, body, err)
	}
}

func TestFetchFileDoesNotWalkAfterDenied(t *testing.T) {
	next := 0
	_, route, err := FetchFile(context.Background(), "/storage/emulated/0/DCIM/a.jpg", FilePlan{
		Direct: func(context.Context, string) (OriginalFile, error) {
			return nil, ErrFileDenied
		},
		Peer: func(context.Context, string) (OriginalFile, error) {
			next++
			return nil, nil
		},
		Relay: func(context.Context, string) (OriginalFile, error) {
			next++
			return nil, nil
		},
	})
	if !errors.Is(err, ErrFileDenied) || route != FileDirect || next != 0 {
		t.Fatalf("route %s err %v next %d", route, err, next)
	}
}

func TestFetchOriginalRefusesTheByteAdapterOverEightMiB(t *testing.T) {
	relayed := false
	body, via, err := FetchOriginal(context.Background(), OriginalPlan{
		Dial: func(context.Context) ([]byte, error) {
			return bytes.Repeat([]byte{1}, legacyByteLimit+1), nil
		},
		Relay: func(context.Context) ([]byte, error) {
			relayed = true
			return []byte("no"), nil
		},
	})
	if body != nil || via != "peer" || !errors.Is(err, ErrFileLimit) || relayed {
		t.Fatalf("over %s %v relayed %v len %d", via, err, relayed, len(body))
	}
	body, via, err = FetchOriginal(context.Background(), OriginalPlan{
		Dial: func(context.Context) ([]byte, error) {
			return []byte("ok"), nil
		},
	})
	if err != nil || via != "peer" || string(body) != "ok" {
		t.Fatalf("small %s %q %v", via, body, err)
	}
}

func TestDialPeerOnlyDials(t *testing.T) {
	conn, err := DialPeer(context.Background(), "203.0.113.5:9", func(ctx context.Context, address string) (net.Conn, error) {
		if address != "203.0.113.5:9" {
			t.Fatal(address)
		}
		return nil, errors.New("refused")
	})
	if conn != nil || err == nil {
		t.Fatal(conn, err)
	}
	if _, err := DialPeer(context.Background(), "", nil); err == nil {
		t.Fatal("empty dial")
	}
}
