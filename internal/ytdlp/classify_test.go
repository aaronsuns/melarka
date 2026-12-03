package ytdlp

import (
	"context"
	"errors"
	"testing"
)

func TestClassify(t *testing.T) {
	for _, c := range []struct {
		msg  string
		want Kind
	}{
		{"[youtube] abc: Sign in to confirm you’re not a bot. Use --cookies-from-browser", KindBlocked},
		{"[youtube] abc: Sign in to confirm you're not a bot", KindBlocked},
		{"unable to download video data: HTTP Error 403: Forbidden", KindBlocked},
		{"Unable to download webpage: HTTP Error 429: Too Many Requests", KindBlocked},
		{"[BiliBili] x: HTTP Error 412: Precondition Failed", KindBlocked},
		{"[youtube] abc: Unable to extract initial player response; please report this issue on https://github.com/yt-dlp/yt-dlp/issues", KindOutdated},
		{"[youtube] abc: nsig extraction failed: Some formats may be missing", KindOutdated},
		{"[youtube] abc: Video unavailable. This video is private", KindUnavailable},
		{"[youtube] abc: The uploader has not made this video available in your country", KindUnavailable},
		{"[youtube] abc: This video has been removed by the uploader", KindUnavailable},
		{"[youtube] abc: Join this channel to get access to members-only content", KindUnavailable},
		{"[youtube] abc: Sign in to confirm your age. This video may be inappropriate", KindUnavailable},
		{"[youtube] Unable to download API page: <urlopen error [Errno -3] Temporary failure in name resolution>", KindNetwork},
		{"[youtube] abc: Unable to download webpage: The read operation timed out", KindNetwork},
		{"ProxyError('Cannot connect to proxy.')", KindNetwork},
		{"something nobody has seen before", KindUnknown},
		{"", KindUnknown},
	} {
		if got := Classify(c.msg); got != c.want {
			t.Errorf("Classify(%q) = %q, want %q", c.msg, got, c.want)
		}
	}
}

// Age and per-video errors must not read as the server being blocked: the
// age check says "Sign in to confirm your age", the bot check "…you're not a bot".
func TestClassifyAgeIsNotBotCheck(t *testing.T) {
	if Classify("Sign in to confirm your age") == KindBlocked {
		t.Fatal("age check read as a bot check")
	}
}

type stubRunner struct{ err error }

func (f stubRunner) Output(context.Context, []string) ([]byte, error)     { return nil, f.err }
func (f stubRunner) Stream(context.Context, []string, func(string)) error { return f.err }

func TestHealthStreak(t *testing.T) {
	h := &Health{}
	run := func(err error) {
		ObservedRunner{Runner: stubRunner{err}, Health: h}.Output(context.Background(), nil)
	}
	run(errors.New("yt-dlp: exit status 1: ERROR: Unable to extract player response"))
	run(errors.New("yt-dlp: exit status 1: ERROR: nsig extraction failed"))
	if s := h.Snapshot(); s.Kind != KindOutdated || s.Streak != 2 || s.Last.IsZero() {
		t.Fatalf("after two extractor failures: %+v", s)
	}
	run(errors.New("yt-dlp: exit status 1: ERROR: Video unavailable")) // one video: neither extends nor ends the run
	run(errors.New("yt-dlp: exit status 1: ERROR: something new"))
	if s := h.Snapshot(); s.Streak != 2 {
		t.Fatalf("a failure about one video changed the streak: %+v", s)
	}
	run(nil)
	if s := h.Snapshot(); s.Streak != 0 {
		t.Fatalf("a success did not end the streak: %+v", s)
	}
}

func TestHealthIgnoresCancelledCalls(t *testing.T) {
	h := &Health{}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	ObservedRunner{Runner: stubRunner{errors.New("HTTP Error 429")}, Health: h}.Output(ctx, nil)
	ObservedRunner{Runner: stubRunner{context.Canceled}, Health: h}.Output(context.Background(), nil)
	if s := h.Snapshot(); s.Streak != 0 {
		t.Fatalf("cancelled calls counted: %+v", s)
	}
}

func TestHealthIgnoresVersionAndUpdateCalls(t *testing.T) {
	h := &Health{}
	bad := ObservedRunner{Runner: stubRunner{errors.New("HTTP Error 429")}, Health: h}
	bad.Output(context.Background(), []string{"ytsearch5:x"})
	good := ObservedRunner{Runner: stubRunner{}, Health: h}
	good.Output(context.Background(), []string{"--version"})
	good.Output(context.Background(), []string{"-U"})
	if s := h.Snapshot(); s.Streak != 1 {
		t.Fatalf("--version or -U ended the run: %+v", s)
	}
}
