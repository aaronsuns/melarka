package api

import "net/http"

// LastFMStatus is what Admin → System shows about Last.fm (*lastfm.Client).
type LastFMStatus interface{ ProRequired() bool }

// GET /admin/lastfm: whether a Last.fm key is set, and whether Last.fm refuses it
// for lack of Pro. Admins only; it never makes a request itself.
func (s *Server) lastfmGet(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, struct {
		Configured  bool `json:"configured"`
		ProRequired bool `json:"pro_required"`
	}{s.LastFM != nil, s.LastFM != nil && s.LastFM.ProRequired()})
}
