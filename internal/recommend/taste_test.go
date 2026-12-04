package recommend

import (
	"context"
	"fmt"
	"testing"

	"github.com/aaronsuns/lark-server/internal/ytdlp"
)

func rk(id, channel string, seed int, score float64) ranked {
	return ranked{video: vid(id, "t "+id, channel, 200), reason: seed, score: score}
}

// No channel fills the list, and no seed song takes more than its share.
func TestDiversifyCapsChannelsAndSeeds(t *testing.T) {
	var rs []ranked
	for i := range 8 { // one channel, one seed: the flood seen in a real list
		rs = append(rs, rk(fmt.Sprintf("flood%02d", i), "Boba", 0, 10-float64(i)*0.1))
	}
	for i := range 20 {
		rs = append(rs, rk(fmt.Sprintf("other%02d", i), fmt.Sprintf("ch%d", i), 1+i%5, 5-float64(i)*0.1))
	}
	got := diversify(rs, 30, nil)
	boba := 0
	for _, r := range got {
		if r.video.Channel == "Boba" {
			boba++
		}
	}
	if boba != maxPerChannel {
		t.Fatalf("%d from one channel, want %d", boba, maxPerChannel)
	}
	if got[0].video.ID != "flood00" {
		t.Fatalf("the best pick is still first: %s", got[0].video.ID)
	}
}

// A channel the user downloads from is not capped, and a thin list is topped up.
func TestDiversifyLikedChannelsAndThinLists(t *testing.T) {
	var rs []ranked
	for i := range 6 {
		rs = append(rs, rk(fmt.Sprintf("fan%02d", i), "Artist", 0, 9-float64(i)))
	}
	if got := diversify(rs, 30, map[string]float64{"Artist": 1.3}); len(got) != 6 {
		t.Fatalf("a liked channel is not capped: %d", len(got))
	}
	got := diversify(rs, 30, nil) // not liked: capped at 3, then topped up to minDiverse (here all 6)
	if len(got) != 6 {
		t.Fatalf("a thin list is topped up from the skipped: %d", len(got))
	}
}

// Dismissals lower a channel, finished downloads raise it, and the effect shows in a refresh.
func TestChannelTasteShapesTheList(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	u := e.user("u")
	s := e.track("Seed", "x", 200)
	e.play(u, s, 3, t0, 200)
	e.download(u, "seedvideo01", "done", s)
	e.yt.mix["seedvideo01"] = []ytdlp.Video{
		vid("junk0000001", "Junk one", "Reuploads", 200),
		vid("junk0000002", "Junk two", "Reuploads", 200),
		vid("good0000001", "Good", "Official", 200),
		vid("fave0000001", "Fave", "Rolling", 200),
	}
	if err := e.svc.Refresh(ctx, u); err != nil {
		t.Fatal(err)
	}
	res, _ := e.svc.List(ctx, u)
	if ids(res.Items) != "junk0000001,junk0000002,good0000001,fave0000001" {
		t.Fatalf("baseline is the Mix order: %s", ids(res.Items))
	}
	// The user dismisses both Reuploads picks and has downloaded from Rolling before.
	if err := e.svc.Dismiss(ctx, u, "junk0000001"); err != nil {
		t.Fatal(err)
	}
	if err := e.svc.Dismiss(ctx, u, "junk0000002"); err != nil {
		t.Fatal(err)
	}
	e.exec(`INSERT INTO downloads(user_id,url,video_id,channel,status,created_at,updated_at) VALUES (?,?,?,?,?,1,1)`,
		u, ytdlp.WatchURL("oldsong00001"), "oldsong00001", "Rolling", "done")
	e.exec(`INSERT INTO download_requests(download_id,user_id,created_at) SELECT id,user_id,1 FROM downloads WHERE video_id='oldsong00001'`)
	var ch string
	e.db.QueryRow(`SELECT channel FROM recommendation_dismissals WHERE video_id='junk0000001'`).Scan(&ch)
	if ch != "Reuploads" {
		t.Fatalf("the dismissal remembers the channel: %q", ch)
	}
	// Next night the Mix offers two more from the dismissed channel, one from Official, one from Rolling.
	e.yt.mix["seedvideo01"] = []ytdlp.Video{
		vid("junk0000003", "Junk three", "Reuploads", 200),
		vid("good0000002", "Good two", "Official", 200),
		vid("fave0000002", "Fave two", "Rolling", 200),
	}
	e.clock.Add(24 * 60 * 60 * 1e9)
	if err := e.svc.Refresh(ctx, u); err != nil {
		t.Fatal(err)
	}
	res, _ = e.svc.List(ctx, u)
	if ids(res.Items) != "fave0000002,good0000002,junk0000003" {
		t.Fatalf("liked first, dismissed last: %s", ids(res.Items))
	}
}
