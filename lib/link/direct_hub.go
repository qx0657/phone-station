package link

import (
	"errors"
	"net"
	"strconv"
	"sync"
)

// DirectAccept is one bound LAN socket. The phone connects; the Mac still sends hello first.
type DirectAccept interface {
	Accept() (*LocalSession, error)
	Close() error
	Addr() string
}

// DirectHub listens on every private address with one shared ephemeral port.
// mDNS and the phone use that port; it is not a fixed constant.
type DirectHub struct {
	onSession func(*LocalSession)
	// Mic receives paired microphone payloads. It does not replace the call session.
	Mic    func([]byte)
	listen func(ip net.IP, port int, self Identity, allow []PeerKey) (DirectAccept, error)

	mu      sync.Mutex
	sockets []DirectAccept
	done    chan struct{}
	port    int
}

// NewDirectHub accepts paired phones and reports each ready session.
func NewDirectHub(onSession func(*LocalSession)) *DirectHub {
	h := &DirectHub{onSession: onSession}
	h.listen = func(ip net.IP, port int, self Identity, allow []PeerKey) (DirectAccept, error) {
		socket, err := listenPrivate(ip, port, self, allow)
		if err != nil {
			return nil, err
		}
		if listener, ok := socket.(*DirectListener); ok {
			listener.onMic = func(frame []byte) {
				if h.Mic != nil && len(frame) > 0 {
					h.Mic(append([]byte(nil), frame...))
				}
			}
		}
		return socket, nil
	}
	return h
}

func listenPrivate(ip net.IP, port int, self Identity, allow []PeerKey) (DirectAccept, error) {
	if !PrivateUnicast(ip) {
		return nil, errors.New("bind")
	}
	return listenDirect(ip, port, self, allow)
}

// Start binds the private addresses in ips. Public and loopback addresses are ignored.
// The first socket takes an ephemeral port; the rest use that same port.
func (h *DirectHub) Start(ips []net.IP, self Identity, allow []PeerKey) (int, error) {
	if h == nil || self.Sign == nil {
		return 0, errors.New("bind")
	}
	var usable []net.IP
	for _, ip := range ips {
		if PrivateUnicast(ip) {
			usable = append(usable, normalizeIP(ip))
		}
	}
	if len(usable) == 0 {
		return 0, errors.New("bind")
	}
	h.Stop()
	done := make(chan struct{})
	var sockets []DirectAccept
	port := 0
	for _, ip := range usable {
		socket, err := h.listen(ip, port, self, allow)
		if err != nil {
			if port == 0 {
				closeBound(sockets)
				return 0, err
			}
			continue
		}
		if port == 0 {
			parsed, err := portOf(socket.Addr())
			if err != nil || parsed < 1 {
				socket.Close()
				closeBound(sockets)
				return 0, errors.New("bind")
			}
			port = parsed
		}
		sockets = append(sockets, socket)
	}
	if len(sockets) == 0 || port < 1 {
		closeBound(sockets)
		return 0, errors.New("bind")
	}
	h.mu.Lock()
	h.sockets = sockets
	h.done = done
	h.port = port
	h.mu.Unlock()
	for _, socket := range sockets {
		go h.accept(socket, done)
	}
	return port, nil
}

// Stop closes the sockets and drops sessions that arrive after the close.
func (h *DirectHub) Stop() {
	if h == nil {
		return
	}
	h.mu.Lock()
	done := h.done
	sockets := h.sockets
	h.done = nil
	h.sockets = nil
	h.port = 0
	h.mu.Unlock()
	if done != nil {
		close(done)
	}
	closeBound(sockets)
}

func (h *DirectHub) accept(socket DirectAccept, done chan struct{}) {
	for {
		session, err := socket.Accept()
		if errors.Is(err, errYield) {
			continue
		}
		if err != nil || session == nil {
			return
		}
		select {
		case <-done:
			session.Close()
			return
		default:
		}
		if h.onSession != nil {
			h.onSession(session)
		}
	}
}

func closeBound(sockets []DirectAccept) {
	for _, socket := range sockets {
		socket.Close()
	}
}

func portOf(addr string) (int, error) {
	_, text, err := net.SplitHostPort(addr)
	if err != nil {
		return 0, err
	}
	port, err := strconv.Atoi(text)
	if err != nil || port < 1 || port > 65535 {
		return 0, errors.New("bind")
	}
	return port, nil
}
