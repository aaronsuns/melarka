package ytdlp

import (
	"context"
	"errors"
	"fmt"
	"math/rand/v2"
	"net/url"
	"strings"
	"sync"
	"time"
)

// Breaker is the one server-wide "YouTube pushed back" state. When YouTube
// answers a run with a bot check or "try again later", the breaker opens for
// 5 minutes, doubling (10, 20) each time a probe run after the pause is
// pushed back again, and every YouTube yt-dlp call fails at once, without
// running yt-dlp, until it closes. After the pause exactly one probe run
// goes through; any answer from YouTube that is not a push-back closes the
// breaker and clears the backoff. Bilibili and local runs never touch it.
//
// It also spaces background yt-dlp runs (BreakerRunner.MinGap), so Melarka's
// own housekeeping never looks like a burst of requests.
//
// The zero value is ready to use and safe for concurrent use.
type Breaker struct {
	// Now, Base and Max are overridable in tests; zero means time.Now, 5 min
	// and 20 min (the channel episode worker's cooldown starts at the same
	// 5 minutes; this one stops at 20 so a member's search is never refused
	// for hours).
	Now  func() time.Time
	Base time.Duration
	Max  time.Duration

	mu      sync.Mutex
	wait    time.Duration // current backoff step; 0 = closed
	until   time.Time     // open until
	probing bool
	probeAt time.Time
	last    time.Time // start of the latest spaced run
}

const (
	breakerBase = 5 * time.Minute
	breakerMax  = 20 * time.Minute
	// probeMax: a probe that never reports (it hung) frees the slot after this.
	probeMax = 2 * time.Minute
)

// ErrYouTubeBlocked: the call was refused without running yt-dlp because
// YouTube pushed back recently. errors.Is matches it; PushBack and Classify
// read it as the push-back it stands for.
var ErrYouTubeBlocked = errors.New("YouTube pushed back, try again later")

type blockedError struct{ retry time.Duration }

func (e blockedError) Error() string {
	mins := int((e.retry + time.Minute - 1) / time.Minute)
	return fmt.Sprintf("%v (paused for about %d min)", ErrYouTubeBlocked, max(mins, 1))
}
func (e blockedError) Is(target error) bool { return target == ErrYouTubeBlocked }

func (b *Breaker) now() time.Time {
	if b.Now != nil {
		return b.Now()
	}
	return time.Now()
}

func (b *Breaker) base() time.Duration {
	if b.Base > 0 {
		return b.Base
	}
	return breakerBase
}

func (b *Breaker) max() time.Duration {
	if b.Max > 0 {
		return b.Max
	}
	return breakerMax
}

// OpenFor is how long YouTube calls are refused still (0: calls may run).
// Safe on a nil Breaker.
func (b *Breaker) OpenFor() time.Duration {
	if b == nil {
		return 0
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	return max(b.until.Sub(b.now()), 0)
}

// Trip opens the breaker (or doubles its pause when a probe was pushed back)
// and returns the pause. While it is already open it changes nothing.
func (b *Breaker) Trip() time.Duration {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.tripLocked()
}

func (b *Breaker) tripLocked() time.Duration {
	now := b.now()
	if now.Before(b.until) {
		return b.until.Sub(now)
	}
	if b.wait == 0 {
		b.wait = b.base()
	} else {
		b.wait = min(b.wait*2, b.max())
	}
	b.until = now.Add(b.wait)
	b.probing = false
	return b.wait
}

// Reset closes the breaker.
func (b *Breaker) Reset() {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.wait, b.until, b.probing = 0, time.Time{}, false
}

// allow decides one YouTube call: refused while open, one probe after the
// pause, everything while closed.
func (b *Breaker) allow() (probe bool, err error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	now := b.now()
	if now.Before(b.until) {
		return false, blockedError{b.until.Sub(now)}
	}
	if b.wait == 0 {
		return false, nil
	}
	if b.probing && now.Sub(b.probeAt) < probeMax {
		return false, blockedError{time.Minute}
	}
	b.probing, b.probeAt = true, now
	return true, nil
}

// done reports a run's result. Only a probe can close the breaker; a
// push-back trips it. A cancelled or timed-out run says nothing.
func (b *Breaker) done(probe bool, err error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if err != nil && IsPushedBack(err) {
		b.tripLocked()
		return
	}
	if probe {
		b.probing = false
		if err == nil || !(errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded)) {
			b.wait, b.until = 0, time.Time{}
		}
	}
}

// slot reserves the start of the next spaced run: at least gap (plus up to
// jitter) after the previous one. The caller sleeps until the returned time.
func (b *Breaker) slot(gap, jitter time.Duration) time.Time {
	b.mu.Lock()
	defer b.mu.Unlock()
	now := b.now()
	at := b.last.Add(gap)
	if jitter > 0 {
		at = at.Add(rand.N(jitter))
	}
	if at.Before(now) {
		at = now
	}
	b.last = at
	return at
}

// touch notes a run that was not spaced (a member's search), so background
// runs keep their distance from it too.
func (b *Breaker) touch() {
	b.mu.Lock()
	defer b.mu.Unlock()
	if now := b.now(); now.After(b.last) {
		b.last = now
	}
}

// IsPushedBack reports whether err is YouTube refusing this server for now
// (a bot check, "try again later", 429), the signature the breaker opens on.
// A timeout, a network error or one file's 403 is not: they say nothing about
// the server being distrusted. The breaker's own refusal is not either (it
// never ran yt-dlp).
func IsPushedBack(err error) bool {
	return err != nil && !errors.Is(err, ErrYouTubeBlocked) && transientRe.MatchString(err.Error())
}

// IsYouTubeCall reports whether a yt-dlp argv talks to YouTube: a ytsearch
// query or a youtube.com / youtu.be URL. Bilibili calls, --version and -U
// are not.
func IsYouTubeCall(args []string) bool {
	for _, a := range args {
		if strings.HasPrefix(a, "ytsearch") {
			return true
		}
		if !strings.HasPrefix(a, "http") {
			continue
		}
		if u, err := url.Parse(a); err == nil {
			switch strings.ToLower(u.Hostname()) {
			case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be":
				return true
			}
		}
	}
	return false
}

// Background runs (recommendations, channel polling, episode downloads) start
// at least BackgroundGap plus up to BackgroundJitter after the previous
// YouTube run.
const (
	BackgroundGap    = 4 * time.Second
	BackgroundJitter = 3 * time.Second
)

// BreakerRunner puts Breaker in front of Runner for YouTube calls.
type BreakerRunner struct {
	Runner  Runner
	Breaker *Breaker
	// MinGap and Jitter, when set, space this runner's YouTube runs: each
	// starts at least MinGap (plus up to Jitter) after the previous one
	// started, whoever ran that. Set on the background runners only; a
	// member's search or play never waits.
	MinGap, Jitter time.Duration
	// Sleep waits d or until ctx ends (nil: a real timer); tests replace it.
	Sleep func(ctx context.Context, d time.Duration) error
}

func (r BreakerRunner) Output(ctx context.Context, args []string) ([]byte, error) {
	if !IsYouTubeCall(args) {
		return r.Runner.Output(ctx, args)
	}
	probe, err := r.begin(ctx)
	if err != nil {
		return nil, err
	}
	out, err := r.Runner.Output(ctx, args)
	r.Breaker.done(probe, err)
	return out, err
}

func (r BreakerRunner) Stream(ctx context.Context, args []string, onLine func(string)) error {
	if !IsYouTubeCall(args) {
		return r.Runner.Stream(ctx, args, onLine)
	}
	probe, err := r.begin(ctx)
	if err != nil {
		return err
	}
	err = r.Runner.Stream(ctx, args, onLine)
	r.Breaker.done(probe, err)
	return err
}

// begin: refused while open, then the spacing wait, then the breaker is
// asked again (it may have opened while this run waited its turn).
func (r BreakerRunner) begin(ctx context.Context) (bool, error) {
	if _, err := r.Breaker.peek(); err != nil {
		return false, err
	}
	if r.MinGap > 0 {
		if d := r.Breaker.slot(r.MinGap, r.Jitter).Sub(r.Breaker.now()); d > 0 {
			sleep := r.Sleep
			if sleep == nil {
				sleep = sleepCtx
			}
			if err := sleep(ctx, d); err != nil {
				return false, err
			}
		}
	} else {
		r.Breaker.touch()
	}
	return r.Breaker.allow()
}

// peek is allow without taking the probe slot.
func (b *Breaker) peek() (bool, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if now := b.now(); now.Before(b.until) {
		return false, blockedError{b.until.Sub(now)}
	}
	return false, nil
}

func sleepCtx(ctx context.Context, d time.Duration) error {
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-t.C:
		return nil
	}
}
