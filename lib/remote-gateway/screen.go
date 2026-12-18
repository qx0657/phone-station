package main

import (
	"context"
	"encoding/hex"
	"net/http"
	"strings"
	"time"

	"github.com/coder/websocket"
	"github.com/qx0657/phone-station/server/relay/media"
	"phone-station/link"
)

func (g *gateway) screen(w http.ResponseWriter, r *http.Request, value config) {
	id := strings.TrimPrefix(r.URL.Path, "/__screen/")
	if r.Method != http.MethodGet || !media.ID.MatchString(id) || r.URL.RawQuery != "" {
		http.NotFound(w, r)
		return
	}
	// Screen viewing and remote input require the full native App identity.
	if !authorized(r, value.GatewayToken) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	if value.RemoteURL == "" || value.RemotePin == "" {
		http.Error(w, "remote relay not configured", http.StatusServiceUnavailable)
		return
	}
	token, err := g.desktopScreenToken(id, value)
	if err != nil {
		http.Error(w, "remote credential unavailable", http.StatusServiceUnavailable)
		return
	}
	dialCtx, stop := context.WithTimeout(r.Context(), 10*time.Second)
	remote, _, err := websocket.Dial(dialCtx, strings.Replace(value.RemoteURL, "https://", "wss://", 1)+"/v1/screen/desktop/"+id, &websocket.DialOptions{
		HTTPClient: &http.Client{Transport: relayTransport(value.RemotePin), CheckRedirect: rejectRelayRedirect},
		HTTPHeader: http.Header{"Authorization": []string{"Bearer " + token}},
	})
	stop()
	if err != nil {
		http.Error(w, "screen channel unavailable; relay upgrade required", http.StatusBadGateway)
		return
	}
	defer remote.CloseNow()
	remote.SetReadLimit(media.MaxPacket)
	local, err := media.Accept(w, r)
	if err != nil {
		return
	}
	media.Bridge(r.Context(), local, remote)
}

// desktopScreenToken keeps an injected relay-5 bearer for tests. Production
// signs the screen session with the Mac device key, which relay 6 can check.
func (g *gateway) desktopScreenToken(sessionID string, value config) (string, error) {
	if g.screenToken != nil {
		return g.screenToken(value)
	}
	if g.screenCredential != nil {
		return g.screenCredential(sessionID)
	}
	identity, err := macDeviceIdentity()
	if err != nil {
		return "", err
	}
	message, err := link.ScreenAuthMessage("desktop", sessionID, identity.ID[:])
	if err != nil {
		return "", err
	}
	sig, err := identity.Sign(message)
	if err != nil {
		return "", err
	}
	return hex.EncodeToString(identity.ID[:]) + "." + hex.EncodeToString(sig), nil
}
