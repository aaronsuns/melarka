package download

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/aaronsuns/lark-server/internal/ytdlp"
)

// While YouTube has pushed back, the workers leave YouTube jobs queued (not
// failed, no yt-dlp run) and still take Bilibili ones; when it closes they go on.
func TestBreakerOpenLeavesYouTubeJobsQueued(t *testing.T) {
	e := newEnv(t, true)
	br := &ytdlp.Breaker{}
	e.svc.Breaker = br
	e.svc.YT = &ytdlp.Client{Runner: ytdlp.BreakerRunner{Runner: e.fake, Breaker: br}}
	ctx := context.Background()
	yt, err := e.svc.insertOrExisting(ctx, e.alice, ytdlp.Video{ID: "y1_0000000x", URL: watchURL("y1_0000000x"), Title: "Song", Channel: "Chan"})
	if err != nil {
		t.Fatal(err)
	}
	bili, err := e.svc.insertOrExisting(ctx, e.alice, ytdlp.Video{ID: "BV1xx411c7mD", URL: "https://www.bilibili.com/video/BV1xx411c7mD", Title: "B", Channel: "C"})
	if err != nil {
		t.Fatal(err)
	}
	br.Trip()

	j, ok, err := e.svc.claim(ctx, br.OpenFor() > 0)
	if err != nil || !ok || j.ID != bili.ID {
		t.Fatalf("claim while open = %+v %v %v, want the Bilibili job %d", j, ok, err, bili.ID)
	}
	if _, ok, _ := e.svc.claim(ctx, true); ok {
		t.Fatal("a YouTube job was claimed while the breaker is open")
	}
	if got := e.job(t, yt.ID); got.Status != StatusQueued {
		t.Fatalf("youtube job %q", got.Status)
	}

	// Closed again: the YouTube job runs.
	e.svc.setStatusFrom(ctx, bili.ID, StatusCancelled, StatusDownloading)
	br.Reset()
	e.start(t)
	e.waitStatus(t, yt.ID, StatusDone)
}

// A job refused by the breaker after it was claimed goes back to the queue
// with no error, and is not re-claimed until the breaker closes.
func TestBreakerRefusalRequeuesNotFails(t *testing.T) {
	e := newEnv(t, true)
	br := &ytdlp.Breaker{}
	e.svc.Breaker = br
	e.svc.YT = &ytdlp.Client{Runner: refusingRunner{br}}
	ctx := context.Background()
	yt, err := e.svc.insertOrExisting(ctx, e.alice, ytdlp.Video{ID: "y2_0000000x", URL: watchURL("y2_0000000x"), Title: "Song", Channel: "Chan"})
	if err != nil {
		t.Fatal(err)
	}
	e.start(t)
	deadline := time.Now().Add(5 * time.Second)
	for br.OpenFor() == 0 {
		if time.Now().After(deadline) {
			t.Fatal("the job never ran")
		}
		time.Sleep(10 * time.Millisecond)
	}
	time.Sleep(300 * time.Millisecond)
	got := e.job(t, yt.ID)
	if got.Status != StatusQueued || got.Error != "" {
		t.Fatalf("job = %q (error %q), want queued with no error", got.Status, got.Error)
	}
}

type refusingRunner struct{ br *ytdlp.Breaker }

func (r refusingRunner) Output(context.Context, []string) ([]byte, error) {
	return nil, errors.New("not used")
}
func (r refusingRunner) Stream(context.Context, []string, func(string)) error {
	r.br.Trip()
	return ytdlp.ErrYouTubeBlocked
}
