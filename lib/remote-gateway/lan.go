package main

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/coder/websocket"
	"phone-station/link"
)

// directService is the mDNS type. The port is whatever the listener was given.
const directService = "_phonestation._tcp"

func (g *gateway) ensureLan() {
	if g.lanAddresses == nil {
		g.lanAddresses = link.PrivateIPs
	}
	if g.lanIdentity == nil {
		g.lanIdentity = macDeviceIdentity
	}
	if g.lanPeers == nil {
		g.lanPeers = gatewayPhonePeers
	}
	if g.lanStart == nil || g.lanStop == nil {
		hub := link.NewDirectHub(g.adoptDirect)
		hub.Mic = g.deliverMic
		g.lanStart = hub.Start
		g.lanStop = hub.Stop
	}
	if g.lanAdvertise == nil {
		g.lanAdvertise = advertiseDirect
	}
}

func gatewayPhonePeers() ([]link.PeerKey, error) {
	peer, err := loadPhonePeer()
	if err != nil {
		return nil, nil
	}
	return []link.PeerKey{peer}, nil
}

// applyLan starts or stops the listener. The saved choice is separate from whether a phone is connected.
func (g *gateway) applyLan(enabled bool) bool {
	g.ensureLan()
	g.stopLan()
	if !enabled {
		g.noteLan(false, "", "")
		return false
	}
	var usable []net.IP
	for _, ip := range g.lanAddresses() {
		if link.PrivateUnicast(ip) {
			usable = append(usable, ip)
		}
	}
	if len(usable) == 0 {
		g.noteLan(false, "", "no-private")
		return false
	}
	identity, err := g.lanIdentity()
	if err != nil || identity.Sign == nil {
		g.noteLan(false, "", "identity")
		return false
	}
	peers, _ := g.lanPeers()
	g.directMu.Lock()
	g.directRunning = true
	g.directMu.Unlock()
	port, err := g.lanStart(usable, identity, peers)
	if err != nil || port < 1 || port > 65535 {
		g.directMu.Lock()
		g.directRunning = false
		g.directMu.Unlock()
		g.noteLan(false, "", "bind")
		return false
	}
	if g.lanAdvertise != nil {
		stop, err := g.lanAdvertise(port, hex.EncodeToString(identity.ID[:]))
		if err == nil {
			g.directMu.Lock()
			g.lanUnadvertise = stop
			g.directMu.Unlock()
		}
	}
	addrs := make([]string, 0, len(usable))
	for _, ip := range usable {
		addrs = append(addrs, net.JoinHostPort(ip.String(), strconv.Itoa(port)))
	}
	g.noteLan(true, strings.Join(addrs, ","), "")
	return true
}

func (g *gateway) stopLan() {
	g.directMu.Lock()
	g.directRunning = false
	session := g.directSession
	g.directSession = nil
	unadvertise := g.lanUnadvertise
	g.lanUnadvertise = nil
	g.directMu.Unlock()
	if session != nil {
		_ = session.Close()
	}
	if unadvertise != nil {
		unadvertise()
	}
	if g.lanStop != nil {
		g.lanStop()
	}
	g.state.mu.Lock()
	g.state.directOnline = false
	g.state.selectMode(false)
	g.state.mu.Unlock()
}

func (g *gateway) noteLan(listening bool, addrs, note string) {
	g.state.mu.Lock()
	g.state.directListening = listening
	g.state.directAddrs = addrs
	g.state.directNote = note
	g.state.mu.Unlock()
}

func (g *gateway) deliverMic(frame []byte) {
	if len(frame) == 0 {
		return
	}
	g.micMu.Lock()
	defer g.micMu.Unlock()
	for _, sub := range g.micSubs {
		select {
		case sub <- append([]byte(nil), frame...):
		default:
		}
	}
}

func (g *gateway) mic(w http.ResponseWriter, r *http.Request, value config) {
	if r.Method != http.MethodGet || r.URL.RawQuery != "" {
		http.NotFound(w, r)
		return
	}
	if !authorized(r, value.GatewayToken) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled})
	if err != nil {
		return
	}
	defer conn.CloseNow()
	sub := make(chan []byte, 8)
	g.micMu.Lock()
	g.micSubs = append(g.micSubs, sub)
	g.micMu.Unlock()
	defer func() {
		g.micMu.Lock()
		next := g.micSubs[:0]
		for _, item := range g.micSubs {
			if item != sub {
				next = append(next, item)
			}
		}
		g.micSubs = next
		g.micMu.Unlock()
	}()
	for {
		select {
		case <-r.Context().Done():
			return
		case frame := <-sub:
			writeCtx, cancel := context.WithTimeout(r.Context(), time.Second)
			err := conn.Write(writeCtx, websocket.MessageBinary, frame)
			cancel()
			if err != nil {
				return
			}
		}
	}
}

func (g *gateway) adoptDirect(session *link.LocalSession) {
	if session == nil {
		return
	}
	g.directMu.Lock()
	if !g.directRunning {
		g.directMu.Unlock()
		_ = session.Close()
		return
	}
	previous := g.directSession
	g.directSession = session
	g.directMu.Unlock()
	if previous != nil && previous != session {
		_ = previous.Close()
	}
	g.state.mu.Lock()
	g.state.directOnline = true
	g.state.selectMode(false)
	g.state.mu.Unlock()
}

func (g *gateway) watchLan() {
	g.ensureLan()
	if g.lanWake == nil {
		g.lanWake = make(chan struct{}, 1)
	}
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	var want, have bool
	for {
		value, err := g.config()
		next := err == nil && value.LanEnabled
		if next != want || (next && !have) {
			have = g.applyLan(next)
			want = next
		} else if have {
			g.probeDirect()
		}
		select {
		case <-g.lanWake:
		case <-ticker.C:
		}
	}
}

func (g *gateway) probeDirect() {
	g.directMu.Lock()
	session := g.directSession
	running := g.directRunning
	if !running || session == nil {
		g.directMu.Unlock()
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), linkProbeTimeout)
	state, _, err := session.Call(ctx, "00000000000000000000000000000001", "meta.ping", []byte("{}"))
	cancel()
	if err == nil && state == "complete" {
		g.directMu.Unlock()
		return
	}
	g.directSession = nil
	g.directMu.Unlock()
	_ = session.Close()
	g.state.mu.Lock()
	g.state.directOnline = false
	g.state.selectMode(false)
	g.state.mu.Unlock()
}

func (g *gateway) callDirect(ctx context.Context, op, method string, params []byte) (string, []byte, error) {
	g.directMu.Lock()
	defer g.directMu.Unlock()
	if g.directCall != nil {
		return g.directCall(ctx, op, method, params)
	}
	if g.directSession == nil {
		return "", nil, errors.New("direct")
	}
	state, body, err := g.directSession.Call(ctx, op, method, params)
	if err != nil {
		_ = g.directSession.Close()
		g.directSession = nil
		g.state.mu.Lock()
		g.state.directOnline = false
		g.state.selectMode(false)
		g.state.mu.Unlock()
	}
	return state, body, err
}

func (g *gateway) proxyDirect(parent context.Context, w http.ResponseWriter, body []byte) {
	ctx, cancel := context.WithTimeout(parent, 4*time.Minute)
	defer cancel()
	g.usage.request("direct")
	trimmed := bytes.TrimSpace(body)
	if len(trimmed) > 0 && trimmed[0] == '[' {
		g.proxyCallerBatch(ctx, w, body, g.callDirect)
		return
	}
	reply, status := g.oneCaller(ctx, body, g.callDirect)
	writeRaw(w, status, reply)
}

func (g *gateway) configureLan(enabled bool) error {
	if g.writeConfig != nil {
		value, err := g.config()
		if err != nil {
			return err
		}
		value.LanEnabled = enabled
		return g.writeConfig(value)
	}
	return updateConfig(func(value *config) error {
		value.LanEnabled = enabled
		return nil
	})
}

func (g *gateway) setLan(w http.ResponseWriter, r *http.Request, value config) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	if !authorized(r, value.GatewayToken) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	body, err := readBody(r.Body, 1024)
	var input struct {
		Enabled bool `json:"enabled"`
	}
	if err != nil || json.Unmarshal(body, &input) != nil {
		http.Error(w, "lan", http.StatusBadRequest)
		return
	}
	if err := g.configureLan(input.Enabled); err != nil {
		http.Error(w, "lan", http.StatusInternalServerError)
		return
	}
	if g.lanWake != nil {
		select {
		case g.lanWake <- struct{}{}:
		default:
		}
	} else {
		g.applyLan(input.Enabled)
	}
	w.WriteHeader(http.StatusNoContent)
}

func setLanCommand(enabled bool) error {
	value, err := loadConfig()
	if err != nil {
		return err
	}
	body, err := json.Marshal(map[string]bool{"enabled": enabled})
	if err != nil {
		return err
	}
	request, err := http.NewRequest(http.MethodPost, "http://"+listenAddress+"/__lan", bytes.NewReader(body))
	if err != nil {
		return err
	}
	request.Header.Set("Authorization", "Bearer "+value.GatewayToken)
	request.Header.Set("Content-Type", "application/json")
	response, err := (&http.Client{Timeout: 2 * time.Second, CheckRedirect: rejectRelayRedirect}).Do(request)
	if err == nil {
		response.Body.Close()
		if response.StatusCode == http.StatusNoContent {
			return nil
		}
	}
	return updateConfig(func(current *config) error {
		current.LanEnabled = enabled
		return nil
	})
}

func directAdvertiseArgs(port int, id string) ([]string, error) {
	if port < 1 || port > 65535 || len(id) != 32 {
		return nil, errors.New("advertise")
	}
	for _, c := range id {
		if (c < '0' || c > '9') && (c < 'a' || c > 'f') {
			return nil, errors.New("advertise")
		}
	}
	return []string{"-R", "phone-station", directService, "local", strconv.Itoa(port), "id=" + id}, nil
}

func advertiseDirect(port int, id string) (func(), error) {
	args, err := directAdvertiseArgs(port, id)
	if err != nil {
		return nil, err
	}
	cmd := exec.Command("dns-sd", args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	return func() {
		if cmd.Process != nil {
			_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGTERM)
		}
	}, nil
}
