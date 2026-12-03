package api

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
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

// versionStub is a yt-dlp whose --version is ver and whose "-U" does nothing.
type versionStub struct{ ver string }

func (v versionStub) Output(_ context.Context, args []string) ([]byte, error) {
	if len(args) > 0 && args[0] == "--version" {
		return []byte(v.ver + "\n"), nil
	}
	return nil, nil
}
func (v versionStub) Stream(context.Context, []string, func(string)) error { return nil }

// failOutdated reports n out-of-date failures (a search that yt-dlp cannot read).
func failOutdated(h *ytdlp.Health, n int) {
	r := ytdlp.ObservedRunner{Runner: failingRunner{errors.New("ERROR: Unable to extract initial player response")}, Health: h}
	for range n {
		r.Output(context.Background(), []string{"ytsearch5:x"})
	}
}

// autoUpdateServer is a server whose yt-dlp update runs a script that counts
// its runs in the returned file and reports newVer.
func autoUpdateServer(t *testing.T, oldVer, newVer string) (*Server, string) {
	t.Helper()
	s, _ := newTestServer(t)
	counter := filepath.Join(t.TempDir(), "runs")
	src := filepath.Join(t.TempDir(), "image-yt-dlp")
	writeScript(t, src, `echo x >> `+counter+`; echo `+newVer)
	s.YtDlpPath = src
	s.YtDlpBin = filepath.Join(t.TempDir(), "bin", "yt-dlp")
	s.YT = &ytdlp.Client{Runner: versionStub{oldVer}}
	s.YtHealth = &ytdlp.Health{}
	return s, counter
}

func runCount(t *testing.T, counter string) int {
	t.Helper()
	b, err := os.ReadFile(counter)
	if errors.Is(err, os.ErrNotExist) {
		return 0
	}
	if err != nil {
		t.Fatal(err)
	}
	return strings.Count(string(b), "x")
}

func waitUntil(t *testing.T, what string, ok func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !ok() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for %s", what)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// A new yt-dlp starts with a clean record; the same version keeps the
// warning, because updating did not help.
func TestUpdateClearsHealthOnlyWhenTheVersionChanged(t *testing.T) {
	for _, c := range []struct {
		name, newVer string
		wantStreak   int
	}{{"new version", "2.0", 0}, {"same version", "1.0", 3}} {
		t.Run(c.name, func(t *testing.T) {
			s, _ := autoUpdateServer(t, "1.0", c.newVer)
			failOutdated(s.YtHealth, 3)
			if _, _, err := s.recordedUpdate(context.Background(), "admin"); err != nil {
				t.Fatal(err)
			}
			if got := s.YtHealth.Snapshot().Streak; got != c.wantStreak {
				t.Fatalf("streak after update = %d, want %d", got, c.wantStreak)
			}
		})
	}
}

// Three out-of-date failures in a row start one update, whatever the
// schedule says; a fourth does not start another within the cooldown.
func TestRepeatedOutdatedFailuresStartAnUpdate(t *testing.T) {
	s, counter := autoUpdateServer(t, "1.0", "2.0")
	s.installAutoUpdate(context.Background())

	failOutdated(s.YtHealth, 2)
	time.Sleep(50 * time.Millisecond)
	if runCount(t, counter) != 0 {
		t.Fatal("updated after two failures")
	}
	failOutdated(s.YtHealth, 1)
	waitUntil(t, "the automatic update", func() bool {
		s.ytdlpStatMu.Lock()
		defer s.ytdlpStatMu.Unlock()
		return s.ytdlpStat.Source == "auto" && s.ytdlpStat.Success != 0
	})
	if s.YtHealth.Snapshot().Streak != 0 {
		t.Fatal("the new version did not clear the failures")
	}
	failOutdated(s.YtHealth, 5) // a fresh run of failures inside the cooldown
	time.Sleep(100 * time.Millisecond)
	if n := runCount(t, counter); n != 1 {
		t.Fatalf("%d updates, want 1 (cooldown)", n)
	}
}

// Only an out-of-date yt-dlp is fixed by updating it: a refusal or a network
// problem is not.
func TestOtherFailuresDoNotStartAnUpdate(t *testing.T) {
	s, counter := autoUpdateServer(t, "1.0", "2.0")
	s.installAutoUpdate(context.Background())
	r := ytdlp.ObservedRunner{Runner: failingRunner{errors.New("HTTP Error 429: Too Many Requests")}, Health: s.YtHealth}
	for range 6 {
		r.Output(context.Background(), []string{"ytsearch5:x"})
	}
	time.Sleep(100 * time.Millisecond)
	if runCount(t, counter) != 0 {
		t.Fatal("updated because YouTube refused")
	}
}

// ytdlp_update_interval: 0s means no automatic updates, this one included.
func TestNoAutoUpdateWhenSchedulingIsOff(t *testing.T) {
	s, counter := autoUpdateServer(t, "1.0", "2.0")
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	s.StartYtDlpMaintenance(ctx, 0)
	waitUntil(t, "the startup update", func() bool { return runCount(t, counter) == 1 })
	failOutdated(s.YtHealth, 5)
	time.Sleep(100 * time.Millisecond)
	if n := runCount(t, counter); n != 1 {
		t.Fatalf("%d updates, want only the one at start", n)
	}
}
