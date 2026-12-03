package api

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/aaronsuns/lark-server/internal/ytdlp"
)

func TestNewerYtDlpVersion(t *testing.T) {
	cases := []struct {
		a, b string
		want bool
	}{
		{"2026.08.01", "2026.07.04", true},
		{"2026.07.04", "2026.08.01", false},
		{"2026.07.04", "2026.07.04", false},
		{"2026.07.04.1", "2026.07.04", true},
		{"2026.07.04", "2026.07.04.1", false},
		{"2026.07.04.10", "2026.07.04.9", true},
		{"2027.01.01", "2026.12.31", true},
		{"", "2026.07.04", false},
	}
	for _, c := range cases {
		if got := newerYtDlpVersion(c.a, c.b); got != c.want {
			t.Errorf("newerYtDlpVersion(%q, %q) = %v, want %v", c.a, c.b, got, c.want)
		}
	}
}

// At startup a data-dir copy older than the image's own yt-dlp (the image
// was upgraded since the copy was made) is removed, so the newer image
// binary wins; anything else keeps the copy.
func TestPreferImageYtDlp(t *testing.T) {
	cases := []struct {
		name        string
		image, data string
		dataErr     error
		wantRemoved bool
	}{
		{"image newer", "2026.08.01", "2026.07.04", nil, true},
		{"same", "2026.07.04", "2026.07.04", nil, false},
		{"data newer", "2026.07.04", "2026.09.01", nil, false},
		{"data copy does not run", "2026.07.04", "", errors.New("exec format error"), false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			s, _ := newTestServer(t)
			s.YtDlpPath = "/image/yt-dlp"
			s.YtDlpBin = filepath.Join(t.TempDir(), "bin", "yt-dlp")
			writeScript(t, s.YtDlpBin, "echo data")
			s.preferImageYtDlp(context.Background(), func(_ context.Context, bin string) (string, error) {
				if bin == s.YtDlpBin {
					return c.data, c.dataErr
				}
				return c.image, nil
			})
			_, err := os.Stat(s.YtDlpBin)
			if removed := errors.Is(err, os.ErrNotExist); removed != c.wantRemoved {
				t.Fatalf("data copy removed=%v, want %v", removed, c.wantRemoved)
			}
		})
	}
}

// No data-dir copy: nothing to compare, no binary is even run.
func TestPreferImageYtDlpWithoutDataCopy(t *testing.T) {
	s, _ := newTestServer(t)
	s.preferImageYtDlp(context.Background(), func(context.Context, string) (string, error) {
		t.Fatal("version probed although there is no data-dir copy")
		return "", nil
	})
}

// The startup self-update runs the same code path as the admin endpoint:
// it creates the data-dir copy and reports its version.
func TestUpdateYtDlpSharedPath(t *testing.T) {
	s, _ := newTestServer(t)
	src := filepath.Join(t.TempDir(), "image-yt-dlp")
	writeScript(t, src, `echo 9.9.9`)
	s.YtDlpPath = src
	s.YtDlpBin = filepath.Join(t.TempDir(), "bin", "yt-dlp")
	v, path, err := s.updateYtDlp(context.Background())
	if err != nil || v != "9.9.9" || path != s.YtDlpBin {
		t.Fatalf("updateYtDlp = %q, %q, %v", v, path, err)
	}
}

// An update, whoever starts it, leaves its result for Admin → System: the
// time, the source, and on failure one short line without paths.
func TestRecordedUpdateKeepsStatus(t *testing.T) {
	s, _ := newTestServer(t)
	src := filepath.Join(t.TempDir(), "image-yt-dlp")
	writeScript(t, src, `echo 9.9.9`)
	s.YtDlpPath = src
	s.YtDlpBin = filepath.Join(t.TempDir(), "bin", "yt-dlp")

	if body := s.ytdlpInfoBody("1", "/p"); body["last_attempt"] != nil {
		t.Fatalf("status before any update: %v", body)
	}
	if _, _, err := s.recordedUpdate(context.Background(), "scheduled"); err != nil {
		t.Fatal(err)
	}
	body := s.ytdlpInfoBody("9.9.9", s.YtDlpBin)
	if body["last_source"] != "scheduled" || body["last_error"] != "" || body["last_success"] == nil || body["last_attempt"] == nil {
		t.Fatalf("after success: %v", body)
	}

	s.YtDlpPath = filepath.Join(t.TempDir(), "missing-yt-dlp")
	if err := os.Remove(s.YtDlpBin); err != nil {
		t.Fatal(err)
	}
	if _, _, err := s.recordedUpdate(context.Background(), "admin"); err == nil {
		t.Fatal("update of a missing binary did not fail")
	}
	body = s.ytdlpInfoBody("", "")
	if body["last_source"] != "admin" || body["last_error"] == "" || body["last_success"] == nil {
		t.Fatalf("after failure the error is recorded and the earlier success kept: %v", body)
	}
}

// The loop updates at start and then on every tick, and stops with its context.
func TestYtDlpUpdateLoopRepeats(t *testing.T) {
	s, _ := newTestServer(t)
	counter := filepath.Join(t.TempDir(), "runs")
	src := filepath.Join(t.TempDir(), "image-yt-dlp")
	writeScript(t, src, `echo x >> `+counter+`; echo 9.9.9`)
	s.YtDlpPath = src
	s.YtDlpBin = filepath.Join(t.TempDir(), "bin", "yt-dlp")
	s.YT.Runner.(*fakeYTRunner).out = []byte("9.9.9\n") // the "-U" run

	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { s.ytdlpUpdateLoop(ctx, 20*time.Millisecond); close(done) }()
	deadline := time.Now().Add(5 * time.Second)
	for {
		s.ytdlpStatMu.Lock()
		src, at := s.ytdlpStat.Source, s.ytdlpStat.Attempt
		s.ytdlpStatMu.Unlock()
		if src == "scheduled" && at != 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("no scheduled update ran")
		}
		time.Sleep(10 * time.Millisecond)
	}
	cancel()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("loop did not stop with its context")
	}
}

// Interval 0: the startup update only, and the loop returns by itself.
func TestYtDlpUpdateLoopOffRunsOnce(t *testing.T) {
	s, _ := newTestServer(t)
	src := filepath.Join(t.TempDir(), "image-yt-dlp")
	writeScript(t, src, `echo 9.9.9`)
	s.YtDlpPath = src
	s.YtDlpBin = filepath.Join(t.TempDir(), "bin", "yt-dlp")
	s.YT.Runner.(*fakeYTRunner).out = []byte("9.9.9\n")
	done := make(chan struct{})
	go func() { s.ytdlpUpdateLoop(context.Background(), 0); close(done) }()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("loop with interval 0 did not return")
	}
	if got := s.ytdlpInfoBody("", "")["last_source"]; got != "startup" {
		t.Fatalf("last_source = %v", got)
	}
}

// Admin → System learns that yt-dlp is failing (and why) from the health
// record, and only while the failure run lasts.
func TestYtdlpInfoReportsHealth(t *testing.T) {
	s, _ := newTestServer(t)
	s.YtHealth = &ytdlp.Health{}
	if _, ok := s.ytdlpInfoBody("1", "/p")["health"]; ok {
		t.Fatal("health reported with no failures")
	}
	bad := ytdlp.ObservedRunner{Runner: failingRunner{errors.New("ERROR: nsig extraction failed")}, Health: s.YtHealth}
	for range 3 {
		bad.Output(context.Background(), []string{"ytsearch5:x"})
	}
	h, ok := s.ytdlpInfoBody("1", "/p")["health"].(map[string]any)
	if !ok || h["kind"] != "outdated" || h["streak"] != 3 || h["last"] == nil {
		t.Fatalf("health = %v", s.ytdlpInfoBody("1", "/p")["health"])
	}
	ytdlp.ObservedRunner{Runner: failingRunner{}, Health: s.YtHealth}.Output(context.Background(), []string{"ytsearch5:x"})
	if _, ok := s.ytdlpInfoBody("1", "/p")["health"]; ok {
		t.Fatal("health still reported after a success")
	}
}

type failingRunner struct{ err error }

func (f failingRunner) Output(context.Context, []string) ([]byte, error)     { return nil, f.err }
func (f failingRunner) Stream(context.Context, []string, func(string)) error { return f.err }
