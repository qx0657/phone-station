package media

import (
	"context"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
)

// Screen pairs one phone socket with one desktop socket. It does not touch the
// link queue. Admit runs before the socket is accepted; a false result means
// Admit already wrote the HTTP error.
type Screen struct {
	mu      sync.Mutex
	current *screenPair
	retired map[string]time.Time
	closed  bool
}

type screenPair struct {
	id             string
	phone, desktop *websocket.Conn
	ready          chan struct{}
	done           chan struct{}
	paired         bool
}

// ScreenBearer accepts a legacy 64-hex role token or a device-signature bearer
// (32-hex device id, a dot, then the hex signature). The shell helper only
// checks the shape; the relay decides which form it honors.
func ScreenBearer(token string) bool {
	if token == "" || strings.ContainsAny(token, " \t\r\n") {
		return false
	}
	if len(token) == 64 && hexToken(token) {
		return true
	}
	device, sig, ok := strings.Cut(token, ".")
	if !ok || len(device) != 32 || len(sig) < 16 || len(sig) > 160 || len(sig)%2 != 0 {
		return false
	}
	return hexToken(device) && hexToken(sig)
}

func hexToken(value string) bool {
	for i := 0; i < len(value); i++ {
		c := value[i]
		if (c < '0' || c > '9') && (c < 'a' || c > 'f') && (c < 'A' || c > 'F') {
			return false
		}
	}
	return true
}

func (h *Screen) Serve(w http.ResponseWriter, r *http.Request, admit func(http.ResponseWriter, *http.Request, string, string) bool) {
	pieces := strings.Split(strings.TrimPrefix(r.URL.Path, "/v1/screen/"), "/")
	if r.Method != http.MethodGet || len(pieces) != 2 || !ID.MatchString(pieces[1]) || r.URL.RawQuery != "" {
		http.NotFound(w, r)
		return
	}
	role, id := pieces[0], pieces[1]
	if role != "phone" && role != "desktop" {
		http.NotFound(w, r)
		return
	}
	if admit == nil || !admit(w, r, role, id) {
		return
	}
	h.mu.Lock()
	for previous, at := range h.retired {
		if time.Since(at) >= 24*time.Hour {
			delete(h.retired, previous)
		}
	}
	_, retired := h.retired[id]
	if h.closed || retired || (h.current != nil && h.current.id != id) || len(h.retired) >= 4096 {
		h.mu.Unlock()
		http.Error(w, "screen unavailable or session ended", http.StatusConflict)
		return
	}
	if h.current == nil {
		h.current = &screenPair{id: id, ready: make(chan struct{}), done: make(chan struct{})}
	}
	p := h.current
	if (role == "phone" && p.phone != nil) || (role == "desktop" && p.desktop != nil) {
		h.mu.Unlock()
		http.Error(w, "role already connected", http.StatusConflict)
		return
	}
	c, err := Accept(w, r)
	if err != nil {
		if p.phone == nil && p.desktop == nil {
			h.current = nil
		}
		h.mu.Unlock()
		return
	}
	if role == "phone" {
		p.phone = c
	} else {
		p.desktop = c
	}
	if p.phone != nil && p.desktop != nil && !p.paired {
		p.paired = true
		close(p.ready)
		go func() {
			ctx, stop := context.WithTimeout(context.Background(), 5*time.Second)
			err := p.phone.Write(ctx, websocket.MessageBinary, nil)
			stop()
			if err == nil {
				Bridge(context.Background(), p.phone, p.desktop)
			}
			h.finish(p)
		}()
	}
	h.mu.Unlock()
	timer := time.NewTimer(20 * time.Second)
	defer timer.Stop()
	select {
	case <-p.ready:
		<-p.done
	case <-p.done:
	case <-timer.C:
		h.finish(p)
	case <-r.Context().Done():
		h.finish(p)
	}
}

func (h *Screen) finish(p *screenPair) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.current != p {
		return
	}
	if p.phone != nil {
		p.phone.CloseNow()
	}
	if p.desktop != nil {
		p.desktop.CloseNow()
	}
	if h.retired == nil {
		h.retired = map[string]time.Time{}
	}
	h.retired[p.id] = time.Now()
	h.current = nil
	close(p.done)
}

func (h *Screen) Close() {
	h.mu.Lock()
	h.closed = true
	p := h.current
	h.mu.Unlock()
	if p != nil {
		h.finish(p)
	}
}

// Retired reports whether this session id is still inside the 24-hour window.
func (h *Screen) Retired(id string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	_, ok := h.retired[id]
	return ok
}

// SeedRetired installs a retirement time. Tests use it to age a receipt past 24 hours.
func (h *Screen) SeedRetired(id string, at time.Time) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.retired == nil {
		h.retired = map[string]time.Time{}
	}
	h.retired[id] = at
}
