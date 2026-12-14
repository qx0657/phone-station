package link

import (
	"context"
	"errors"
	"io"
	"net"
	"time"
)

var errPeer = errors.New("peer")

// BulkRoute chooses the pipe for one call when adb and LAN direct may both be up.
// Shell and install stay on adb. Directory lists, thumbnails, and file-byte calls
// prefer the direct session. An empty result leaves the call on the gateway's existing mode.
func BulkRoute(method string, localOnline, directOnline bool) string {
	switch method {
	case "shell.exec", "shell.start", "shell.call", "install.run", "install.call":
		if localOnline {
			return "adb"
		}
	case "file.list", "media.thumbnail", "media.items", "file.readbytes", "file.bytes":
		if directOnline {
			return "direct"
		}
	}
	return ""
}

// OriginalPlan moves one original file. Listen must stay nil: the phone only dials outward.
type OriginalPlan struct {
	Dial   func(context.Context) ([]byte, error)
	Relay  func(context.Context) ([]byte, error)
	Listen func(string) error
}

// FetchOriginal is the legacy byte adapter. A body above legacyByteLimit is
// refused instead of returned. Production downloads use FetchFile.
// A Listen hook is rejected so this path cannot bind a public address.
func FetchOriginal(ctx context.Context, plan OriginalPlan) ([]byte, string, error) {
	if plan.Listen != nil {
		return nil, "", errors.New("listen")
	}
	if plan.Dial != nil {
		if body, err := plan.Dial(ctx); err == nil {
			return limitLegacyBody(body, "peer")
		}
	}
	if plan.Relay == nil {
		return nil, "relay", errors.New("relay")
	}
	body, err := plan.Relay(ctx)
	if err != nil {
		return nil, "relay", err
	}
	return limitLegacyBody(body, "relay")
}

func limitLegacyBody(body []byte, via string) ([]byte, string, error) {
	if int64(len(body)) > legacyByteLimit {
		return nil, via, ErrFileLimit
	}
	return body, via, nil
}

// DialPeer opens an outbound connection. It never listens.
// A nil dial uses a short TCP dial to address.
func DialPeer(ctx context.Context, address string, dial func(context.Context, string) (net.Conn, error)) (net.Conn, error) {
	if address == "" {
		return nil, errPeer
	}
	if dial == nil {
		dialer := &net.Dialer{Timeout: 2 * time.Second}
		dial = func(ctx context.Context, address string) (net.Conn, error) {
			return dialer.DialContext(ctx, "tcp", address)
		}
	}
	return dial(ctx, address)
}

// FetchFile walks direct, then peer, then relay. A route advances only when the
// previous attempt delivered nothing and the error is a recoverable connection
// failure. Permission, cancellation, a short body, a full disk and a size cap
// stop the walk. The returned file is the caller's to close.
func FetchFile(ctx context.Context, phonePath string, plan FilePlan) (OriginalFile, FileRoute, error) {
	if err := ctx.Err(); err != nil {
		return nil, "", err
	}
	steps := []struct {
		route FileRoute
		fetch OriginalFetcher
	}{
		{FileDirect, plan.Direct},
		{FilePeer, plan.Peer},
		{FileRelay, plan.Relay},
	}
	var last error
	for _, step := range steps {
		if step.fetch == nil {
			continue
		}
		if err := ctx.Err(); err != nil {
			return nil, "", err
		}
		file, err := step.fetch(ctx, phonePath)
		if err != nil {
			discardOriginal(file)
			last = err
			if !recoverableFetch(err) {
				return nil, step.route, err
			}
			continue
		}
		if file == nil {
			last = errors.New("share")
			continue
		}
		return file, step.route, nil
	}
	if last == nil {
		last = errors.New("share")
	}
	return nil, "", last
}

func recoverableFetch(err error) bool {
	if err == nil || errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
		return false
	}
	if errors.Is(err, ErrFileDenied) || errors.Is(err, ErrFileLimit) || errors.Is(err, ErrFileSpace) || errors.Is(err, ErrFileIncomplete) {
		return false
	}
	if errors.Is(err, errPeer) || errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) || errors.Is(err, io.ErrClosedPipe) {
		return true
	}
	var netErr net.Error
	return errors.As(err, &netErr)
}

// PhoneListener refuses every bind. The phone does not listen for peers.
func PhoneListener(addr string) (net.Listener, error) {
	if addr == "" {
		return nil, errors.New("listen")
	}
	return nil, errors.New("phone does not listen")
}
