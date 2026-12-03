package ytdlp

import (
	"context"
	"errors"
	"regexp"
	"sync"
	"time"
)

// Kind says what a yt-dlp failure means for whoever has to act on it.
type Kind string

const (
	// KindUnknown: none of the patterns below; shown as yt-dlp's own line.
	KindUnknown Kind = ""
	// KindBlocked: YouTube refuses this server (bot check, 403, 429).
	// Usually passes; if it lasts, the server's address is flagged.
	KindBlocked Kind = "blocked"
	// KindOutdated: yt-dlp can no longer read YouTube's pages (extractor or
	// signature errors): the fix is a newer yt-dlp.
	KindOutdated Kind = "outdated"
	// KindNetwork: this server cannot reach YouTube (DNS, timeout, proxy).
	KindNetwork Kind = "network"
	// KindUnavailable: this one video is private, removed or region-locked;
	// says nothing about the server or yt-dlp.
	KindUnavailable Kind = "unavailable"
)

// Systemic reports whether the kind means the server or yt-dlp is the
// problem (so an admin should act), not one video.
func (k Kind) Systemic() bool { return k == KindBlocked || k == KindOutdated || k == KindNetwork }

// Classify builds on the patterns channels.go already uses (transientRe,
// unavailableRe, networkRe: what background work retries or gives up on) and
// adds only what they lack, so the two never disagree about one message. The
// patterns match yt-dlp's English diagnostics, case-insensitively.
var (
	blockedExtraRe = regexp.MustCompile(`(?i)HTTP Error 403`)
	outdatedRe     = regexp.MustCompile(`(?i)unable to extract|extraction failed|failed to extract|nsig|signature extraction|please report this issue|update yt-dlp|yt-dlp -U|player response`)
	geoRe          = regexp.MustCompile(`(?i)in your country|geo.?restrict|not made this video available|no longer available|copyright|this video is not available`)
	networkExtraRe = regexp.MustCompile(`(?i)proxy|ssl|errno|network is unreachable|no route to host|no such host|nodename nor servname|connection aborted`)
)

// Classify reads a yt-dlp failure (err.Error() of a Runner call, or LastLine
// of it) as a Kind. Order matters: refusals first (they often say "Unable to
// download"), then a stale yt-dlp, then one unavailable video, then the
// network.
func Classify(msg string) Kind {
	switch {
	case transientRe.MatchString(msg) || blockedExtraRe.MatchString(msg):
		return KindBlocked
	case outdatedRe.MatchString(msg):
		return KindOutdated
	case unavailableRe.MatchString(msg) || geoRe.MatchString(msg):
		return KindUnavailable
	case networkRe.MatchString(msg) || networkExtraRe.MatchString(msg):
		return KindNetwork
	}
	return KindUnknown
}

// Health remembers whether yt-dlp is working right now: the run of systemic
// failures since the last success. A failure about one video (unavailable,
// unknown) neither extends nor ends the run; a success ends it.
type Health struct {
	mu     sync.Mutex
	kind   Kind
	streak int
	last   time.Time
	onFail func(HealthSnapshot)
}

// HealthSnapshot is Health at one moment; Streak 0 means no current problem.
type HealthSnapshot struct {
	Kind   Kind
	Streak int
	Last   time.Time
}

func (h *Health) record(err error, now time.Time) {
	h.mu.Lock()
	if err == nil {
		h.kind, h.streak = KindUnknown, 0
		h.mu.Unlock()
		return
	}
	k := Classify(err.Error())
	if !k.Systemic() {
		h.mu.Unlock()
		return
	}
	h.kind, h.streak, h.last = k, h.streak+1, now
	snap, f := HealthSnapshot{Kind: h.kind, Streak: h.streak, Last: h.last}, h.onFail
	h.mu.Unlock()
	if f != nil {
		f(snap) // outside the lock: f may read the Health again
	}
}

// Reset ends the run of failures: used when yt-dlp was replaced, so the
// new binary starts with a clean record.
func (h *Health) Reset() {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.kind, h.streak = KindUnknown, 0
}

// OnFailure sets f to be called after every systemic failure with the
// updated run (nil removes it). f runs on the failing call's goroutine, so
// it must be quick and must not block.
func (h *Health) OnFailure(f func(HealthSnapshot)) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.onFail = f
}

// Snapshot is the current run of systemic failures.
func (h *Health) Snapshot() HealthSnapshot {
	h.mu.Lock()
	defer h.mu.Unlock()
	return HealthSnapshot{Kind: h.kind, Streak: h.streak, Last: h.last}
}

// ObservedRunner feeds every result of Runner to Health. A call the caller
// cancelled says nothing about yt-dlp and is not counted.
type ObservedRunner struct {
	Runner Runner
	Health *Health
}

func (o ObservedRunner) Output(ctx context.Context, args []string) ([]byte, error) {
	out, err := o.Runner.Output(ctx, args)
	o.observe(ctx, args, err)
	return out, err
}

func (o ObservedRunner) Stream(ctx context.Context, args []string, onLine func(string)) error {
	err := o.Runner.Stream(ctx, args, onLine)
	o.observe(ctx, args, err)
	return err
}

// observe skips what says nothing about reaching YouTube: --version (always
// works locally, so it would end every run of failures each time the admin
// page loads) and -U (the updater, which has its own result in Admin → System).
func (o ObservedRunner) observe(ctx context.Context, args []string, err error) {
	if len(args) > 0 && (args[0] == "--version" || args[0] == "-U") {
		return
	}
	if err != nil && (ctx.Err() != nil || errors.Is(err, context.Canceled)) {
		return
	}
	o.Health.record(err, time.Now())
}
