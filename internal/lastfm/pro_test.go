package lastfm

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

// Since 2026-12-01 Last.fm answers every read method with error 33 (HTTP 403) unless the key's owner has Pro.
func TestProRequiredIsRecognisedAndForgotten(t *testing.T) {
	pro := false
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !pro {
			w.WriteHeader(403)
			w.Write([]byte(`{"error":33,"message":"Pro Required - The owner of this API key must have an active Pro subscription to call this method"}`))
			return
		}
		w.Write([]byte(`{"toptags":{"tag":[]}}`))
	}))
	defer srv.Close()
	c := &Client{BaseURL: srv.URL + "/", APIKey: "k", Interval: time.Millisecond}
	if c.ProRequired() {
		t.Fatal("pro required before any call")
	}
	_, err := c.TrackTopTags(context.Background(), "a", "b")
	if !errors.Is(err, ErrProRequired) || !errors.Is(err, ErrUnavailable) {
		t.Fatalf("err %v", err)
	}
	if !c.ProRequired() {
		t.Fatal("not remembered")
	}
	pro = true // the owner subscribed
	if _, err := c.TrackTopTags(context.Background(), "a", "b"); err != nil {
		t.Fatal(err)
	}
	if c.ProRequired() {
		t.Fatal("still marked after a good answer")
	}
}

// Asking again a minute later cannot help: the worker waits ProBackoff, not ErrBackoff.
func TestRunWaitsLongWhenProIsRequired(t *testing.T) {
	w, src, d := setup(t)
	addTrack(d, 1, "Tian Mi Mi", "Teresa Teng", 1)
	src.err = ErrProRequired
	w.ErrBackoff, w.ProBackoff = time.Millisecond, time.Hour
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	w.Run(ctx)
	if src.trackCalls != 1 {
		t.Fatalf("calls %d, want 1", src.trackCalls)
	}
	if v := lastfmAt(d, 1); v.Valid {
		t.Fatal("track marked as done: it must be tagged once Pro is there")
	}
}
