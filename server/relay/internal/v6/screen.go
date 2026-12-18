package v6

import (
	"encoding/hex"
	"net/http"
	"strings"

	"phone-station/link"
)

// admitScreen checks a device-signature bearer. The phone key may only take the
// phone role, and the Mac key may only take the desktop role. The session id is
// inside the signed message, so a captured proof cannot open another session.
func (s *Server) admitScreen(w http.ResponseWriter, r *http.Request, role, id string) bool {
	deviceID, raw, sig, ok := screenProof(r)
	if !ok {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return false
	}
	snap := s.reg.snapshot()
	device := findDevice(&snap, hex.EncodeToString(deviceID))
	if device == nil || device.Revoked {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return false
	}
	want := "phone"
	if role == "desktop" {
		want = "mac"
	}
	if device.Kind != want {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return false
	}
	spki, err := decodeKey(device.PublicKey)
	message, msgErr := link.ScreenAuthMessage(role, id, raw)
	if err != nil || msgErr != nil || link.VerifySignature(spki, message, sig) != nil {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return false
	}
	return true
}

func screenProof(r *http.Request) (deviceID, raw, sig []byte, ok bool) {
	headers := r.Header.Values("Authorization")
	if len(headers) != 1 || !strings.HasPrefix(headers[0], "Bearer ") {
		return nil, nil, nil, false
	}
	token := strings.TrimPrefix(headers[0], "Bearer ")
	deviceHex, sigHex, found := strings.Cut(token, ".")
	if !found {
		return nil, nil, nil, false
	}
	deviceHex = strings.ToLower(deviceHex)
	sigHex = strings.ToLower(sigHex)
	if len(deviceHex) != 32 || len(sigHex) < 16 || len(sigHex) > 160 || len(sigHex)%2 != 0 {
		return nil, nil, nil, false
	}
	raw, err := hex.DecodeString(deviceHex)
	sig, sigErr := hex.DecodeString(sigHex)
	if err != nil || sigErr != nil || len(raw) != 16 {
		return nil, nil, nil, false
	}
	return raw, raw, sig, true
}
