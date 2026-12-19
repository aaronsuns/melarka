package ytdlp

import (
	"context"
	"errors"
	"sync"
	"testing"
	"time"
)

type clock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *clock) now() time.Time { c.mu.Lock(); defer c.mu.Unlock(); return c.t }
func (c *clock) add(d time.Duration) {
	c.mu.Lock()
	c.t = c.t.Add(d)
	c.mu.Unlock()
}

// scriptRunner answers each call with the next error and counts the runs.
type scriptRunner struct {
	mu   sync.Mutex
	errs []error
	runs int
}

func (s *scriptRunner) next() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.runs++
	if len(s.errs) == 0 {
		return nil
	}
	e := s.errs[0]
	s.errs = s.errs[1:]
	return e
}
func (s *scriptRunner) Output(context.Context, []string) ([]byte, error) { return nil, s.next() }
func (s *scriptRunner) Stream(context.Context, []string, func(string)) error {
	return s.next()
}
func (s *scriptRunner) count() int { s.mu.Lock(); defer s.mu.Unlock(); return s.runs }

var (
	botErr  = errors.New("yt-dlp: exit status 1: ERROR: [youtube] abc: Sign in to confirm you're not a bot")
	ytArgs  = []string{"--js-runtimes", "node", "https://www.youtube.com/watch?v=dQw4w9WgXcQ"}
	biliArg = []string{"https://www.bilibili.com/video/BV1xx411c7mD"}
)

func newBreaker() (*Breaker, *clock) {
	c := &clock{t: time.Unix(1_700_000_000, 0)}
	return &Breaker{Now: c.now}, c
}

func TestIsYouTubeCall(t *testing.T) {
	for _, c := range []struct {
		args []string
		want bool
	}{
		{ytArgs, true},
		{[]string{"-J", "ytsearch10:foo bar"}, true},
		{[]string{"https://music.youtube.com/watch?v=x"}, true},
		{[]string{"https://youtu.be/dQw4w9WgXcQ"}, true},
		{biliArg, false},
		{[]string{"--version"}, false},
		{[]string{"-U"}, false},
		{[]string{"--cookies", "/tmp/x", "https://example.com/youtube.com"}, false},
	} {
		if got := IsYouTubeCall(c.args); got != c.want {
			t.Errorf("IsYouTubeCall(%v) = %v, want %v", c.args, got, c.want)
		}
	}
}

func TestBreakerOpensAndFailsFast(t *testing.T) {
	b, _ := newBreaker()
	run := &scriptRunner{errs: []error{botErr}}
	r := BreakerRunner{Runner: run, Breaker: b}
	ctx := context.Background()

	if _, err := r.Output(ctx, ytArgs); !errors.Is(err, botErr) {
		t.Fatalf("first call: %v", err)
	}
	if got := b.OpenFor(); got != 5*time.Minute {
		t.Fatalf("open for %v, want 5m", got)
	}
	// Every YouTube call now fails without running yt-dlp.
	for i := 0; i < 5; i++ {
		_, err := r.Output(ctx, ytArgs)
		if !errors.Is(err, ErrYouTubeBlocked) || !PushBack(err) || Classify(err.Error()) != KindBlocked {
			t.Fatalf("blocked call %d: %v", i, err)
		}
		if err := r.Stream(ctx, ytArgs, nil); !errors.Is(err, ErrYouTubeBlocked) {
			t.Fatalf("blocked stream: %v", err)
		}
	}
	if run.count() != 1 {
		t.Fatalf("yt-dlp ran %d times while open, want 1", run.count())
	}
	// Bilibili and non-YouTube runs are untouched.
	if _, err := r.Output(ctx, biliArg); err != nil {
		t.Fatalf("bilibili: %v", err)
	}
	if _, err := r.Output(ctx, []string{"--version"}); err != nil {
		t.Fatalf("version: %v", err)
	}
	if run.count() != 3 {
		t.Fatalf("runs = %d, want 3", run.count())
	}
}

func TestBreakerBackoffGrowsAndCaps(t *testing.T) {
	b, c := newBreaker()
	run := &scriptRunner{errs: []error{botErr, botErr, botErr, botErr}}
	r := BreakerRunner{Runner: run, Breaker: b}
	ctx := context.Background()
	for _, want := range []time.Duration{5 * time.Minute, 10 * time.Minute, 20 * time.Minute, 20 * time.Minute} {
		r.Output(ctx, ytArgs) // the probe after each pause is pushed back again
		if got := b.OpenFor(); got != want {
			t.Fatalf("open for %v, want %v", got, want)
		}
		c.add(want + time.Second)
	}
}

func TestBreakerOneProbeThenCloses(t *testing.T) {
	b, c := newBreaker()
	run := &scriptRunner{errs: []error{botErr}}
	r := BreakerRunner{Runner: run, Breaker: b}
	ctx := context.Background()
	r.Output(ctx, ytArgs)
	c.add(6 * time.Minute)

	// The probe is in flight: others are still refused.
	gate := make(chan struct{})
	started := make(chan struct{})
	slow := BreakerRunner{Runner: blockingRunner{started, gate}, Breaker: b}
	done := make(chan error)
	go func() { _, err := slow.Output(ctx, ytArgs); done <- err }()
	<-started
	if _, err := r.Output(ctx, ytArgs); !errors.Is(err, ErrYouTubeBlocked) {
		t.Fatalf("second caller during the probe: %v", err)
	}
	close(gate)
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	// The probe succeeded: closed, backoff forgotten.
	if _, err := r.Output(ctx, ytArgs); err != nil {
		t.Fatalf("after the probe: %v", err)
	}
	r.Output(ctx, ytArgs)
	run.errs = []error{botErr}
	r.Output(ctx, ytArgs)
	if got := b.OpenFor(); got != 5*time.Minute {
		t.Fatalf("backoff after a recovery restarts at 5m, got %v", got)
	}
}

type blockingRunner struct {
	started chan struct{}
	gate    chan struct{}
}

func (b blockingRunner) Output(context.Context, []string) ([]byte, error) {
	close(b.started)
	<-b.gate
	return nil, nil
}
func (b blockingRunner) Stream(context.Context, []string, func(string)) error { return nil }

// A probe YouTube answers with a per-video error (not a push-back) shows it
// is talking to us again: the breaker closes.
func TestBreakerClosesOnOtherAnswer(t *testing.T) {
	b, c := newBreaker()
	run := &scriptRunner{errs: []error{botErr, errors.New("yt-dlp: exit status 1: ERROR: Video unavailable")}}
	r := BreakerRunner{Runner: run, Breaker: b}
	r.Output(context.Background(), ytArgs)
	c.add(6 * time.Minute)
	r.Output(context.Background(), ytArgs)
	if b.OpenFor() != 0 {
		t.Fatal("still open after YouTube answered")
	}
	if _, err := r.Output(context.Background(), ytArgs); errors.Is(err, ErrYouTubeBlocked) {
		t.Fatal("refused after it closed")
	}
}

// A timeout, a network error or one file's 403 do not open the breaker.
func TestBreakerIgnoresOtherFailures(t *testing.T) {
	b, _ := newBreaker()
	run := &scriptRunner{errs: []error{
		context.DeadlineExceeded,
		errors.New("yt-dlp: exit status 1: ERROR: Unable to download webpage: <urlopen error timed out>"),
		errors.New("yt-dlp: exit status 1: ERROR: unable to download video data: HTTP Error 403: Forbidden"),
	}}
	r := BreakerRunner{Runner: run, Breaker: b}
	for i := 0; i < 3; i++ {
		r.Output(context.Background(), ytArgs)
	}
	if b.OpenFor() != 0 || run.count() != 3 {
		t.Fatalf("open for %v after %d runs", b.OpenFor(), run.count())
	}
}

func TestBreakerNilIsClosed(t *testing.T) {
	var b *Breaker
	if b.OpenFor() != 0 {
		t.Fatal("nil breaker open")
	}
}

func TestBackgroundRunsAreSpaced(t *testing.T) {
	b, c := newBreaker()
	var slept []time.Duration
	run := &scriptRunner{}
	r := BreakerRunner{Runner: run, Breaker: b, MinGap: 4 * time.Second,
		Sleep: func(_ context.Context, d time.Duration) error { slept = append(slept, d); c.add(d); return nil }}
	ctx := context.Background()
	for i := 0; i < 3; i++ {
		if _, err := r.Output(ctx, ytArgs); err != nil {
			t.Fatal(err)
		}
	}
	// The first run starts at once; each next waits out the gap.
	if len(slept) != 2 || slept[0] != 4*time.Second || slept[1] != 4*time.Second {
		t.Fatalf("sleeps = %v", slept)
	}
	// Bilibili is not spaced.
	if _, err := r.Output(ctx, biliArg); err != nil || len(slept) != 2 {
		t.Fatalf("bilibili slept: %v %v", err, slept)
	}
	// A member's (unspaced) run is a run too: the background one keeps its distance.
	member := BreakerRunner{Runner: run, Breaker: b}
	member.Output(ctx, ytArgs)
	slept = nil
	r.Output(ctx, ytArgs)
	if len(slept) != 1 || slept[0] != 4*time.Second {
		t.Fatalf("after a member's run: %v", slept)
	}
}

func TestSpacingWaitIsCancellable(t *testing.T) {
	b, _ := newBreaker()
	r := BreakerRunner{Runner: &scriptRunner{}, Breaker: b, MinGap: time.Hour}
	ctx, cancel := context.WithCancel(context.Background())
	r.Output(ctx, ytArgs) // first: no wait
	cancel()
	if _, err := r.Output(ctx, ytArgs); !errors.Is(err, context.Canceled) {
		t.Fatalf("err = %v", err)
	}
}

// A run that was waiting for its turn when the breaker opened is refused, not run.
func TestBreakerOpensWhileWaitingForSpacing(t *testing.T) {
	b, c := newBreaker()
	run := &scriptRunner{}
	r := BreakerRunner{Runner: run, Breaker: b, MinGap: 4 * time.Second,
		Sleep: func(_ context.Context, d time.Duration) error { c.add(d); b.Trip(); return nil }}
	r.Output(context.Background(), ytArgs)
	_, err := r.Output(context.Background(), ytArgs)
	if !errors.Is(err, ErrYouTubeBlocked) || run.count() != 1 {
		t.Fatalf("err %v, runs %d", err, run.count())
	}
}
