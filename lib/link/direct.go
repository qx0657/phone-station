package link

import (
	"encoding/hex"
	"errors"
	"net"
	"strconv"
	"strings"
	"sync"
	"time"
)

// PrivateIPs lists up, non-loopback interface addresses the LAN listener may bind.
func PrivateIPs() []net.IP {
	ifaces, err := net.Interfaces()
	if err != nil {
		return nil
	}
	var out []net.IP
	seen := map[string]bool{}
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, addr := range addrs {
			ipnet, ok := addr.(*net.IPNet)
			if !ok || !PrivateUnicast(ipnet.IP) {
				continue
			}
			ip := normalizeIP(ipnet.IP)
			if ip == nil || seen[ip.String()] {
				continue
			}
			seen[ip.String()] = true
			out = append(out, ip)
		}
	}
	return out
}

// PrivateUnicast reports whether ip is an address the Mac LAN listener may bind.
// Loopback, unspecified, multicast, link-local, and public addresses are refused.
// Production never listens on 0.0.0.0 or a public interface.
func PrivateUnicast(ip net.IP) bool {
	ip = normalizeIP(ip)
	if ip == nil || ip.IsLoopback() || ip.IsUnspecified() || ip.IsMulticast() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() {
		return false
	}
	return ip.IsPrivate()
}

func normalizeIP(ip net.IP) net.IP {
	if ip == nil {
		return nil
	}
	if v4 := ip.To4(); v4 != nil {
		return v4
	}
	return ip
}

// DirectDelay is how long the phone waits, and how long the Mac ignores one
// remote address, after that many failed LAN attempts. The first attempt is immediate.
func DirectDelay(failures int) time.Duration {
	switch {
	case failures <= 0:
		return 0
	case failures == 1:
		return 5 * time.Second
	case failures == 2:
		return 15 * time.Second
	case failures == 3:
		return 30 * time.Second
	default:
		return 60 * time.Second
	}
}

// DirectRetry is the phone-side wait after a failed dial. Success resets it.
type DirectRetry struct {
	failures int
}

// Next returns the wait before the following attempt and counts this failure.
func (d *DirectRetry) Failed() time.Duration {
	d.failures++
	return DirectDelay(d.failures)
}

// Reset clears the wait after a successful session.
func (d *DirectRetry) Reset() { d.failures = 0 }

// Failures is the number of consecutive failures.
func (d *DirectRetry) Failures() int { return d.failures }

// AdmitDirect accepts GET /v2/link with an empty query, no Origin, and a private Host.
// The phone loopback listener keeps AdmitLocal. This check is for the Mac LAN listener.
func AdmitDirect(method, target, host string, origin bool) error {
	if err := admitDirectPath(method, target, origin); err != nil {
		return err
	}
	ip, ok := hostIP(host)
	if !ok || !PrivateUnicast(ip) {
		return &Failure{Code: "host"}
	}
	return nil
}

// MicPath is the paired-phone microphone stream. It is not a link call session.
const MicPath = "/v1/mic"

// errYield means Accept handled a microphone stream and the hub should keep listening.
var errYield = errors.New("yield")

func admitDirectPath(method, target string, origin bool) error {
	if method != httpGET {
		return &Failure{Code: "method"}
	}
	path, query, _ := strings.Cut(target, "?")
	if (path != LocalPath && path != MicPath) || query != "" {
		return &Failure{Code: "path"}
	}
	if origin {
		return &Failure{Code: "origin"}
	}
	return nil
}

func hostIP(host string) (net.IP, bool) {
	host = strings.TrimSpace(host)
	if host == "" {
		return nil, false
	}
	name := host
	if h, port, err := net.SplitHostPort(host); err == nil {
		if !portOK(port) {
			return nil, false
		}
		name = h
	}
	if strings.HasPrefix(name, "[") && strings.HasSuffix(name, "]") {
		name = name[1 : len(name)-1]
	}
	ip := net.ParseIP(name)
	if ip == nil {
		return nil, false
	}
	return normalizeIP(ip), true
}

// DirectListener is the Mac side of a LAN link. The phone opens TCP.
// After the upgrade the Mac still sends hello first, so this is the same trust
// relationship as the adb-forwarded local link, only the transport direction changes.
type DirectListener struct {
	ln    net.Listener
	bound net.IP
	self  Identity
	allow []PeerKey
	guard directGuard
	onMic func([]byte)
}

// ListenDirect binds one private unicast address and an ephemeral port.
// It refuses loopback, wildcards, and public addresses before opening a socket.
func ListenDirect(ip net.IP, self Identity, allow []PeerKey) (*DirectListener, error) {
	if !PrivateUnicast(ip) {
		return nil, errors.New("bind")
	}
	return listenDirect(ip, 0, self, allow)
}

// listenDirect binds ip. Port 0 lets the system choose. Tests use loopback; ListenDirect does not.
func listenDirect(ip net.IP, port int, self Identity, allow []PeerKey) (*DirectListener, error) {
	ip = normalizeIP(ip)
	if ip == nil || ip.IsUnspecified() || ip.IsMulticast() || port < 0 || port > 65535 {
		return nil, errors.New("bind")
	}
	network := "tcp4"
	if ip.To4() == nil {
		network = "tcp6"
	}
	ln, err := net.Listen(network, net.JoinHostPort(ip.String(), strconv.Itoa(port)))
	if err != nil {
		return nil, err
	}
	return &DirectListener{
		ln:    ln,
		bound: ip,
		self:  self,
		allow: append([]PeerKey(nil), allow...),
		guard: directGuard{bad: map[string]directStrike{}},
	}, nil
}

// Addr is host:port.
func (l *DirectListener) Addr() string { return l.ln.Addr().String() }

// Bound is the address the socket is listening on.
func (l *DirectListener) Bound() net.IP { return append(net.IP(nil), l.bound...) }

// Close stops accepting.
func (l *DirectListener) Close() error { return l.ln.Close() }

// Accept completes one phone handshake. An unpaired phone is refused with
// unknown_device. Repeated failures from the same address are ignored until DirectDelay elapses.
func (l *DirectListener) Accept() (*LocalSession, error) {
	conn, err := l.ln.Accept()
	if err != nil {
		return nil, err
	}
	remote := remoteKey(conn)
	if !l.guard.allow(remote, time.Now()) {
		writeStatus(conn, 403, "backoff")
		conn.Close()
		return nil, &Failure{Code: "backoff"}
	}
	ws, err := acceptUpgrade(conn, l.admit)
	if err != nil {
		conn.Close()
		l.guard.failed(remote, time.Now())
		return nil, err
	}
	if ws.requestPath == MicPath {
		session, err := macHandshakePeers(ws, l.self, l.allow)
		if err != nil {
			ws.Close()
			if failure, ok := err.(*Failure); ok && (failure.Code == "unknown_device" || failure.Code == "bad_signature") {
				l.guard.failed(remote, time.Now())
			}
			return nil, err
		}
		l.guard.succeeded(remote)
		ws.relax()
		go l.forwardMic(session)
		return nil, errYield
	}
	session, err := macHandshakePeers(ws, l.self, l.allow)
	if err != nil {
		ws.Close()
		if failure, ok := err.(*Failure); ok && (failure.Code == "unknown_device" || failure.Code == "bad_signature") {
			l.guard.failed(remote, time.Now())
		}
		return nil, err
	}
	l.guard.succeeded(remote)
	ws.relax()
	return session, nil
}

func (l *DirectListener) admit(method, target, host string, origin bool) error {
	if err := admitDirectPath(method, target, origin); err != nil {
		return err
	}
	ip, ok := hostIP(host)
	if !ok || !ip.Equal(l.bound) {
		return &Failure{Code: "host"}
	}
	return nil
}

func (l *DirectListener) forwardMic(session *LocalSession) {
	defer session.Close()
	for {
		payload, err := session.ReadRaw()
		if err != nil {
			return
		}
		if l.onMic != nil && len(payload) > 0 {
			l.onMic(payload)
		}
	}
}

// DialMic is the phone side of the microphone stream. The handshake is the same device
// key as the link, and the socket is not a call session.
func DialMic(addr string, self Identity, allow []PeerKey) (*LocalSession, error) {
	if self.Sign == nil {
		return nil, errors.New("sign")
	}
	ws, err := dialPath(addr, MicPath)
	if err != nil {
		return nil, err
	}
	session, err := phoneHandshake(ws, self, allow)
	if err != nil {
		ws.Close()
		return nil, err
	}
	ws.relax()
	return session, nil
}

// DialDirect is the phone side. It connects to the Mac listener and answers the Mac hello.
// allow is the paired Mac, not a new trust list.
func DialDirect(addr string, self Identity, allow []PeerKey) (*LocalSession, error) {
	if self.Sign == nil {
		return nil, errors.New("sign")
	}
	ws, err := dialWS(addr)
	if err != nil {
		return nil, err
	}
	session, err := phoneHandshake(ws, self, allow)
	if err != nil {
		ws.Close()
		return nil, err
	}
	ws.relax()
	return session, nil
}

func macHandshakePeers(ws *wsConn, self Identity, allow []PeerKey) (*LocalSession, error) {
	if self.Sign == nil {
		return nil, errors.New("sign")
	}
	nonce, err := randomNonce()
	if err != nil {
		return nil, err
	}
	if err := writeControl(ws, localMessage{
		Type: "hello", Protocol: 2, DeviceID: hex.EncodeToString(self.ID[:]), Nonce: hex.EncodeToString(nonce),
	}); err != nil {
		return nil, err
	}
	msg, err := readControl(ws)
	if err != nil {
		return nil, err
	}
	if code, bad := msg.failure(); bad {
		return nil, &Failure{Code: code}
	}
	phoneID, phoneNonce, sig, err := msg.phoneHello()
	if err != nil {
		return nil, err
	}
	peer, ok := findPeer(allow, phoneID)
	if !ok {
		_ = writeControl(ws, localMessage{Type: "error", Code: "unknown_device"})
		return nil, &Failure{Code: "unknown_device"}
	}
	if err := verifyLocal(peer.SPKI, self.ID[:], nonce, phoneID[:], sig); err != nil {
		_ = writeControl(ws, localMessage{Type: "error", Code: "bad_signature"})
		return nil, &Failure{Code: "bad_signature"}
	}
	auth, err := signLocal(self.Sign, phoneID[:], phoneNonce, self.ID[:])
	if err != nil {
		return nil, err
	}
	if err := writeControl(ws, localMessage{Type: "auth", Sig: auth}); err != nil {
		return nil, err
	}
	ready, err := readControl(ws)
	if err != nil {
		return nil, err
	}
	if code, bad := ready.failure(); bad {
		return nil, &Failure{Code: code}
	}
	if !ready.ready() {
		return nil, errors.New("ready")
	}
	return newSession(ws, true, phoneID), nil
}

func remoteKey(conn net.Conn) string {
	addr, ok := conn.RemoteAddr().(*net.TCPAddr)
	if !ok || addr.IP == nil {
		return conn.RemoteAddr().String()
	}
	return normalizeIP(addr.IP).String()
}

type directStrike struct {
	failures int
	until    time.Time
}

type directGuard struct {
	mu  sync.Mutex
	bad map[string]directStrike
}

func (g *directGuard) allow(ip string, now time.Time) bool {
	g.mu.Lock()
	defer g.mu.Unlock()
	strike, ok := g.bad[ip]
	if !ok {
		return true
	}
	return !now.Before(strike.until)
}

func (g *directGuard) failed(ip string, now time.Time) {
	g.mu.Lock()
	defer g.mu.Unlock()
	strike := g.bad[ip]
	strike.failures++
	strike.until = now.Add(DirectDelay(strike.failures))
	g.bad[ip] = strike
	if len(g.bad) > 64 {
		for key, item := range g.bad {
			if !now.Before(item.until) {
				delete(g.bad, key)
			}
		}
	}
}

func (g *directGuard) succeeded(ip string) {
	g.mu.Lock()
	delete(g.bad, ip)
	g.mu.Unlock()
}
