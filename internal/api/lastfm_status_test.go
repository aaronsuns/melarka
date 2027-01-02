package api

import (
	"strings"
	"testing"
)

type fakeLastFM bool

func (f fakeLastFM) ProRequired() bool { return bool(f) }

func TestLastFMStatusAdminOnly(t *testing.T) {
	s, ts := newTestServer(t)
	admin := loginAs(t, s, "boss", "admin")
	kid := loginAs(t, s, "kid", "member")
	if resp, _ := do(t, ts, kid, "GET", "/api/v1/admin/lastfm", nil); resp.StatusCode != 403 {
		t.Fatalf("member: %d", resp.StatusCode)
	}
	for _, tc := range []struct {
		lastfm LastFMStatus
		want   string
	}{
		{nil, `{"configured":false,"pro_required":false}`},
		{fakeLastFM(false), `{"configured":true,"pro_required":false}`},
		{fakeLastFM(true), `{"configured":true,"pro_required":true}`},
	} {
		s.LastFM = tc.lastfm
		resp, b := do(t, ts, admin, "GET", "/api/v1/admin/lastfm", nil)
		if resp.StatusCode != 200 || strings.TrimSpace(string(b)) != tc.want {
			t.Fatalf("%d %s, want %s", resp.StatusCode, b, tc.want)
		}
	}
}
