// Package recommend builds each user's "为你推荐" list: seeds from the
// tracks the user likes most (favorites, and what they play to the end
// again and again, minus what they skip), candidates from each
// seed's YouTube Mix and Last.fm's similar tracks, filtered against the
// library, downloads and dismissals, ranked by how many seeds agree.
//
// All yt-dlp work goes through Gate (the search limiter's low-priority
// path, so interactive searches are never starved) and runs niced (the
// caller wires a niced yt-dlp runner). Refreshes happen one user at a time
// in Run: nightly at RefreshAt and on demand.
package recommend

import (
	"context"
	"database/sql"
	"errors"
	"log/slog"
	"sync"
	"time"

	"github.com/aaronsuns/lark-server/internal/lastfm"
	"github.com/aaronsuns/lark-server/internal/library"
	"github.com/aaronsuns/lark-server/internal/ytdlp"
)

// YouTube is the yt-dlp surface recommendations use (*ytdlp.Client).
type YouTube interface {
	SearchTop(ctx context.Context, q string, n int) ([]ytdlp.Video, error)
	Mix(ctx context.Context, videoID string, max int) ([]ytdlp.Video, error)
	// Stats: a video's view and like counts (a full extraction; see boost).
	Stats(ctx context.Context, videoID string) (views, likes int64, err error)
}

// Similar is the Last.fm surface recommendations use (*lastfm.Client).
type Similar interface {
	TrackSimilar(ctx context.Context, artist, track string, limit int) ([]lastfm.SimilarTrack, error)
	ArtistSimilar(ctx context.Context, artist string, limit int) ([]lastfm.SimilarArtist, error)
}

// Gate runs background yt-dlp work at low priority (one search token, only
// while no interactive search waits).
type Gate interface {
	Low(ctx context.Context, fn func(ctx context.Context) error) error
}

// Seed kinds; also the reason shown ("因为你常听 X" / "因为你收藏了 X").
const (
	KindPlayed   = "played"
	KindFavorite = "favorite"
)

// Limits.
const (
	maxSeeds          = 10
	coreSeeds         = 5 // the best liked; the rest a daily weighted draw
	maxSeedsPerArtist = 2
	playWindow        = 90 * 24 * time.Hour
	playHalfLife      = 30 * 24 * time.Hour // a listen counts half after 30 days
	minPlayedSeconds  = 30
	skipPenalty       = 0.5 // a skip in the first 30 s
	favoriteAffinity  = 1   // a favorite, before any listening
	seedWeightSpread  = 0.5 // seed weights run from 1 to 1.5 with affinity
	mixEntries        = 50
	lastfmPerSeed     = 5
	lastfmArtists     = 2  // artist.getSimilar fallback
	keepTop           = 30 // about 30 shown
	partialAfter      = 2  // seeds read before the first partial list is shown during a refresh
	seedSearchesDay   = 20
	otherSearchesDay  = 20 // Last.fm suggestions resolved to YouTube
	missRetry         = 30 * 24 * time.Hour
	hitRetry          = 90 * 24 * time.Hour
	durationTolerance = 10 // seconds, seed search match
	ytTimeout         = 90 * time.Second
	minDurationS      = 60
	maxDurationS      = 600
	lastfmAgreement   = 0.5
)

var (
	ErrBadVideo = errors.New("recommend: bad video id")
	ErrNoTrack  = errors.New("recommend: no such track")
)

type Service struct {
	DB      *sql.DB
	Library *library.Store
	YT      YouTube
	LastFM  Similar // nil: Last.fm suggestions off
	// Sources says whether YouTube is on (nil: on); off, the worker idles.
	Sources ytdlp.SourceGate
	Gate    Gate // nil: yt-dlp runs directly (tests)
	// Breaker is the server-wide YouTube push-back state (nil: none). While
	// it is open no refresh starts, a running one stops, and no daily lookup
	// budget is spent on a call that would be refused.
	Breaker *ytdlp.Breaker
	Log     *slog.Logger
	Now     func() time.Time

	RefreshAt  string        // nightly refresh, "HH:MM" server time; default "02:30"
	ErrBackoff time.Duration // after a failed refresh; default 1m
	Pause      time.Duration // between two users; default 2s

	once    sync.Once
	wake    chan struct{}
	mu      sync.Mutex
	running int64 // user being refreshed now
	// progress is how many of the running user's seeds are read (for the "3 of 10" line on the page).
	progDone, progTotal int
}

// Progress is how far the running refresh is: Done of Total seed songs read.
type Progress struct {
	Done  int `json:"done"`
	Total int `json:"total"`
}

func (s *Service) setProgress(userID int64, done, total int) {
	s.mu.Lock()
	if s.running == userID {
		s.progDone, s.progTotal = done, total
	}
	s.mu.Unlock()
}

func (s *Service) clearProgress(userID int64) {
	s.mu.Lock()
	if s.running == userID {
		s.progDone, s.progTotal = 0, 0
	}
	s.mu.Unlock()
}

func (s *Service) init() {
	s.once.Do(func() { s.wake = make(chan struct{}, 1) })
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

func (s *Service) log() *slog.Logger {
	if s.Log != nil {
		return s.Log
	}
	return slog.Default()
}

// low runs one yt-dlp call through the gate with its own timeout.
// blocked is ErrYouTubeBlocked while the breaker is open, else nil.
func (s *Service) blocked() error {
	if s.Breaker.OpenFor() > 0 {
		return ytdlp.ErrYouTubeBlocked
	}
	return nil
}

func (s *Service) low(ctx context.Context, fn func(ctx context.Context) error) error {
	run := func(ctx context.Context) error {
		ctx, cancel := context.WithTimeout(ctx, ytTimeout)
		defer cancel()
		return fn(ctx)
	}
	if s.Gate == nil {
		return run(ctx)
	}
	return s.Gate.Low(ctx, run)
}
