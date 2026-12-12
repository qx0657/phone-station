package link

import (
	"context"
	"errors"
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

// FetchOriginal tries an outbound peer dial, then the existing relay.
// A Listen hook is rejected so this path cannot bind a public address.
func FetchOriginal(ctx context.Context, plan OriginalPlan) ([]byte, string, error) {
	if plan.Listen != nil {
		return nil, "", errors.New("listen")
	}
	if plan.Dial != nil {
		if body, err := plan.Dial(ctx); err == nil {
			return body, "peer", nil
		}
	}
	if plan.Relay == nil {
		return nil, "relay", errors.New("relay")
	}
	body, err := plan.Relay(ctx)
	if err != nil {
		return nil, "relay", err
	}
	return body, "relay", nil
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

// PhoneListener refuses every bind. The phone does not listen for peers.
func PhoneListener(addr string) (net.Listener, error) {
	if addr == "" {
		return nil, errors.New("listen")
	}
	return nil, errors.New("phone does not listen")
}
