package relay

import (
	"net/http"

	"github.com/qx0657/phone-station/server/relay/media"
)

func (s *Server) screen(w http.ResponseWriter, r *http.Request) {
	s.screens.Serve(w, r, s.admitScreen)
}

func (s *Server) admitScreen(w http.ResponseWriter, r *http.Request, role, _ string) bool {
	token := s.config.DesktopToken
	if role == "phone" {
		token = s.config.PhoneToken
	}
	return s.authorized(w, r, token)
}

// The screen hub lives in media so relay 5 tokens and relay 6 device signatures
// share one pairing rule. This alias keeps the field name used by the server.
type screenHub = media.Screen
