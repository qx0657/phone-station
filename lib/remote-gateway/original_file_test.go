package main

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"phone-station/link"
)

func TestOriginalFileRoutesMatchOneSource(t *testing.T) {
	const phonePath = "/storage/emulated/0/DCIM/a.jpg"
	payload := []byte{0xff, 1, 2, 3, 0x10}

	t.Run("direct", func(t *testing.T) {
		g := testGateway("", nil)
		g.state.directOnline = true
		var peer, relay atomic.Int32
		g.directShare = func(context.Context, string) ([]byte, error) {
			return append([]byte(nil), payload...), nil
		}
		g.peerDial = func(context.Context, string) ([]byte, error) {
			peer.Add(1)
			return []byte("peer"), nil
		}
		g.relayShare = func(context.Context, string) ([]byte, error) {
			relay.Add(1)
			return []byte("relay"), nil
		}
		if body := shareGET(t, g, phonePath); !bytes.Equal(body, payload) || peer.Load() != 0 || relay.Load() != 0 {
			t.Fatalf("direct %q peer %d relay %d", body, peer.Load(), relay.Load())
		}
	})

	t.Run("peer", func(t *testing.T) {
		g := testGateway("", nil)
		var relay atomic.Int32
		g.peerDial = func(context.Context, string) ([]byte, error) {
			return append([]byte(nil), payload...), nil
		}
		g.relayShare = func(context.Context, string) ([]byte, error) {
			relay.Add(1)
			return []byte("relay"), nil
		}
		if body := shareGET(t, g, phonePath); !bytes.Equal(body, payload) || relay.Load() != 0 {
			t.Fatalf("peer %q relay %d", body, relay.Load())
		}
	})

	t.Run("relay", func(t *testing.T) {
		g := testGateway("", nil)
		g.peerDial = func(context.Context, string) ([]byte, error) {
			return nil, errors.New("peer down")
		}
		g.relayShare = func(context.Context, string) ([]byte, error) {
			return append([]byte(nil), payload...), nil
		}
		if body := shareGET(t, g, phonePath); !bytes.Equal(body, payload) {
			t.Fatalf("relay %q", body)
		}
	})
}

func TestOriginalFileStopsBeforeStatusOK(t *testing.T) {
	const phonePath = "/storage/emulated/0/DCIM/a.jpg"

	t.Run("partial", func(t *testing.T) {
		g := testGateway("", nil)
		g.state.directOnline = true
		dir := t.TempDir()
		var next atomic.Int32
		g.directShare = func(context.Context, string) ([]byte, error) {
			name := filepath.Join(dir, "partial")
			if err := os.WriteFile(name, []byte("part"), 0o600); err != nil {
				t.Error(err)
			}
			if err := os.Remove(name); err != nil {
				t.Error(err)
			}
			return nil, link.ErrFileIncomplete
		}
		g.peerDial = countShare(&next)
		g.relayShare = countShare(&next)
		code := shareStatus(t, g, phonePath, nil)
		if code != http.StatusBadGateway || next.Load() != 0 || leftoverDownload(t, dir) {
			t.Fatalf("partial code %d next %d", code, next.Load())
		}
	})

	t.Run("cancel", func(t *testing.T) {
		g := testGateway("", nil)
		g.state.directOnline = true
		ctx, cancel := context.WithCancel(context.Background())
		entered := make(chan struct{})
		var next atomic.Int32
		g.directShare = func(ctx context.Context, _ string) ([]byte, error) {
			close(entered)
			<-ctx.Done()
			return nil, ctx.Err()
		}
		g.peerDial = countShare(&next)
		g.relayShare = countShare(&next)
		done := make(chan int, 1)
		go func() {
			done <- shareStatus(t, g, phonePath, ctx)
		}()
		select {
		case <-entered:
			cancel()
		case <-time.After(2 * time.Second):
			cancel()
			t.Fatal("direct did not start")
		}
		if code := <-done; code != http.StatusGatewayTimeout || next.Load() != 0 {
			t.Fatalf("cancel code %d next %d", code, next.Load())
		}
	})

	t.Run("disk", func(t *testing.T) {
		g := testGateway("", nil)
		g.state.directOnline = true
		var next atomic.Int32
		g.directShare = func(context.Context, string) ([]byte, error) {
			return nil, link.ErrFileSpace
		}
		g.peerDial = countShare(&next)
		g.relayShare = countShare(&next)
		if code := shareStatus(t, g, phonePath, nil); code != http.StatusInsufficientStorage || next.Load() != 0 {
			t.Fatalf("disk code %d next %d", code, next.Load())
		}
	})

	t.Run("peer short", func(t *testing.T) {
		g := testGateway("", nil)
		var relay atomic.Int32
		g.peerDial = func(context.Context, string) ([]byte, error) {
			return []byte{1, 2}, link.ErrFileIncomplete
		}
		g.relayShare = func(context.Context, string) ([]byte, error) {
			relay.Add(1)
			return []byte("no"), nil
		}
		if code := shareStatus(t, g, phonePath, nil); code != http.StatusBadGateway || relay.Load() != 0 {
			t.Fatalf("short code %d relay %d", code, relay.Load())
		}
	})

	t.Run("limit", func(t *testing.T) {
		g := testGateway("", nil)
		g.state.directOnline = true
		var next atomic.Int32
		g.directShare = func(context.Context, string) ([]byte, error) {
			return nil, link.ErrFileLimit
		}
		g.peerDial = countShare(&next)
		g.relayShare = countShare(&next)
		if code := shareStatus(t, g, phonePath, nil); code != http.StatusRequestEntityTooLarge || next.Load() != 0 {
			t.Fatalf("limit code %d next %d", code, next.Load())
		}
	})
}

func TestOriginalFileClientDropDoesNotChangeRoute(t *testing.T) {
	const phonePath = "/storage/emulated/0/DCIM/a.jpg"
	g := testGateway("", nil)
	g.state.directOnline = true
	var direct, peer, relay atomic.Int32
	g.directShare = func(context.Context, string) ([]byte, error) {
		direct.Add(1)
		return bytes.Repeat([]byte{'a'}, 32), nil
	}
	g.peerDial = func(context.Context, string) ([]byte, error) {
		peer.Add(1)
		return []byte("peer"), nil
	}
	g.relayShare = func(context.Context, string) ([]byte, error) {
		relay.Add(1)
		return []byte("relay"), nil
	}
	writer := &closedClient{}
	request := shareRequest(phonePath)
	g.shareDownload(writer, request, config{GatewayToken: "test"})
	if writer.code != http.StatusOK || direct.Load() != 1 || peer.Load() != 0 || relay.Load() != 0 {
		t.Fatalf("code %d direct %d peer %d relay %d", writer.code, direct.Load(), peer.Load(), relay.Load())
	}
	if writer.Header().Get("Content-Type") != "application/octet-stream" || writer.Header().Get("Content-Length") != "32" {
		t.Fatalf("headers %v", writer.Header())
	}
}

func TestOriginalFileThirdDownloadIsBusy(t *testing.T) {
	const phonePath = "/storage/emulated/0/DCIM/a.jpg"
	payload := []byte("same-bytes")
	g := testGateway("", nil)
	g.state.directOnline = true
	release := make(chan struct{})
	ready := make(chan struct{})
	var calls atomic.Int32
	g.directShare = func(context.Context, string) ([]byte, error) {
		if calls.Add(1) == 2 {
			close(ready)
		}
		<-release
		return append([]byte(nil), payload...), nil
	}
	var wg sync.WaitGroup
	codes := make([]int, 2)
	bodies := make([][]byte, 2)
	for i := 0; i < 2; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			response := httptest.NewRecorder()
			g.ServeHTTP(response, shareRequest(phonePath))
			codes[i] = response.Code
			bodies[i] = response.Body.Bytes()
		}(i)
	}
	select {
	case <-ready:
	case <-time.After(2 * time.Second):
		close(release)
		t.Fatal("two downloads did not start")
	}
	busy := httptest.NewRecorder()
	g.ServeHTTP(busy, shareRequest(phonePath))
	close(release)
	wg.Wait()
	if busy.Code != http.StatusServiceUnavailable || calls.Load() != 2 {
		t.Fatalf("busy %d calls %d", busy.Code, calls.Load())
	}
	for i := 0; i < 2; i++ {
		if codes[i] != http.StatusOK || !bytes.Equal(bodies[i], payload) {
			t.Fatalf("slot %d code %d body %q", i, codes[i], bodies[i])
		}
	}
	g.downloadMu.Lock()
	left := g.downloads
	g.downloadMu.Unlock()
	if left != 0 {
		t.Fatal(left)
	}
}

func countShare(n *atomic.Int32) func(context.Context, string) ([]byte, error) {
	return func(context.Context, string) ([]byte, error) {
		n.Add(1)
		return []byte("next"), nil
	}
}

func shareRequest(path string) *http.Request {
	request := httptest.NewRequest(http.MethodGet, "/v2/share", nil)
	request.Host = "127.0.0.1:18765"
	request.Header.Set("Authorization", "Bearer test")
	request.Header.Set("Phone-Station-Path", path)
	return request
}

func shareStatus(t *testing.T, g *gateway, path string, ctx context.Context) int {
	t.Helper()
	request := shareRequest(path)
	if ctx != nil {
		request = request.WithContext(ctx)
	}
	response := httptest.NewRecorder()
	g.ServeHTTP(response, request)
	return response.Code
}

func leftoverDownload(t *testing.T, dir string) bool {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	return len(entries) != 0
}

type closedClient struct {
	header http.Header
	code   int
}

func (c *closedClient) Header() http.Header {
	if c.header == nil {
		c.header = http.Header{}
	}
	return c.header
}

func (c *closedClient) WriteHeader(code int) { c.code = code }

func (c *closedClient) Write([]byte) (int, error) { return 0, io.ErrClosedPipe }
