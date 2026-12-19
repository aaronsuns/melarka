package channels

import (
	"context"
	"os"
	"testing"
	"time"

	"github.com/aaronsuns/lark-server/internal/ytdlp"
)

// With the server-wide YouTube breaker open the worker and the poller start
// nothing (no claim, no feed read), and wait for it.
func TestBreakerOpenPausesWorkerAndPoller(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	br := &ytdlp.Breaker{Now: e.clock.Now}
	e.svc.Breaker = br
	e.seedQueued(chA, 1, time.Hour, "audio")
	os.MkdirAll(e.path(chA, ""), 0o755)
	br.Trip()

	if w := e.svc.workStep(ctx); w < 5*time.Minute || len(e.yt.downloads()) != 0 {
		t.Fatalf("worker with the breaker open: wait %s, downloads %v", w, e.yt.downloads())
	}
	e.follow(e.user("alice"), chA)
	if w := e.svc.pollStep(ctx); w < 5*time.Minute {
		t.Fatalf("poller with the breaker open waited %s", w)
	}
	e.clock.Add(6 * time.Minute)
	br.Reset()
	e.svc.workStep(ctx)
	if len(e.yt.downloads()) != 1 {
		t.Fatal("after the breaker closed the worker downloads again")
	}
}

// A download the breaker refused (no yt-dlp run) is requeued without spending
// an attempt, waits out the breaker's pause, and does not grow the worker's own cooldown.
func TestBreakerRefusalDoesNotGrowOwnCooldown(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	br := &ytdlp.Breaker{Now: e.clock.Now}
	e.svc.Breaker = br
	e.seedQueued(chA, 1, time.Hour, "audio")
	os.MkdirAll(e.path(chA, ""), 0o755)
	e.yt.dlErr[vid(1)] = ytdlp.ErrYouTubeBlocked
	w := e.svc.workStep(ctx)
	if w < time.Minute {
		t.Fatalf("wait %s", w)
	}
	if e.svc.coolWait != 0 {
		t.Fatalf("own cooldown grew to %s", e.svc.coolWait)
	}
	if e.fileStatus(vid(1), "audio") != "queued" || e.count(`SELECT COUNT(*) FROM episode_files WHERE video_id=? AND attempts>0`, vid(1)) != 0 {
		t.Fatal("not requeued for free")
	}
}
