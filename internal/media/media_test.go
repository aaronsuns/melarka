package media

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/aaronsuns/lark-server/internal/testutil"
)

func TestProbeFormats(t *testing.T) {
	dir := t.TempDir()
	p := FFprobe{Path: "ffprobe"}
	cases := []struct {
		name     string
		args     []string
		codec    string
		lossless bool
	}{
		{"a.mp3", []string{"-b:a", "192k", "-metadata", "title=Tian Mi Mi", "-metadata", "artist=邓丽君", "-metadata", "track=3/12"}, "mp3", false},
		{"b.flac", nil, "flac", true},
		{"c.wav", nil, "pcm_s16le", true},
		{"d.wma", []string{"-c:a", "wmav2"}, "wmav2", false},
		{"e.m4a", []string{"-c:a", "aac", "-b:a", "128k"}, "aac", false},
	}
	for _, c := range cases {
		path := testutil.Sample(t, dir, c.name, c.args...)
		info, err := p.Probe(context.Background(), path)
		if err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		if info.Codec != c.codec || info.Lossless != c.lossless {
			t.Errorf("%s: codec=%q lossless=%v", c.name, info.Codec, info.Lossless)
		}
		if info.DurationMS < 1900 || info.DurationMS > 2200 {
			t.Errorf("%s: duration=%d", c.name, info.DurationMS)
		}
	}
	info, _ := p.Probe(context.Background(), filepath.Join(dir, "a.mp3"))
	if info.Title != "Tian Mi Mi" || info.Artist != "邓丽君" || info.TrackNo != 3 {
		t.Errorf("tags=%+v", info)
	}
	if info.BitrateKbps < 180 || info.BitrateKbps > 200 {
		t.Errorf("bitrate=%d", info.BitrateKbps)
	}
}

// A probe failure's error must carry ffprobe's own
// stderr (e.g. "Invalid data found when processing input"), not just the
// bare exit status, so broken_reason is actually useful for diagnosing why
// a file was marked broken.
func TestProbeBrokenFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "broken.mp3")
	os.WriteFile(path, []byte("not audio at all"), 0o644)
	_, err := (FFprobe{Path: "ffprobe"}).Probe(context.Background(), path)
	if err == nil {
		t.Fatal("expected error")
	}
	if !strings.Contains(err.Error(), "exit status") {
		t.Fatalf("expected the underlying exit status still present, got %q", err)
	}
	if len(err.Error()) <= len("ffprobe: exit status 1") {
		t.Fatalf("expected ffprobe's stderr folded into the error, got only %q", err)
	}
}

func TestFingerprintStableAcrossRename(t *testing.T) {
	dir := t.TempDir()
	a := filepath.Join(dir, "a.bin")
	data := make([]byte, 300_000)
	for i := range data {
		data[i] = byte(i % 251)
	}
	os.WriteFile(a, data, 0o644)
	f1, err := Fingerprint(a, int64(len(data)))
	if err != nil || len(f1) != 32 {
		t.Fatalf("fp=%q err=%v", f1, err)
	}
	b := filepath.Join(dir, "moved.bin")
	os.Rename(a, b)
	f2, _ := Fingerprint(b, int64(len(data)))
	if f1 != f2 {
		t.Fatal("fingerprint changed on rename")
	}
	data[len(data)-1] ^= 0xff
	os.WriteFile(b, data, 0o644)
	f3, _ := Fingerprint(b, int64(len(data)))
	if f3 == f1 {
		t.Fatal("fingerprint ignored tail change")
	}
}

// TestFingerprintDetectsTailChangeUnder128KiB guards against the off-by-one
// gate size > 2*fpChunk, which used to skip the tail read entirely for files
// between 64 KiB and 128 KiB (only the first chunk was ever hashed).
func TestFingerprintDetectsTailChangeUnder128KiB(t *testing.T) {
	dir := t.TempDir()
	const size = 100_000 // between fpChunk (64 KiB) and 2*fpChunk (128 KiB)
	data1 := make([]byte, size)
	for i := range data1 {
		data1[i] = byte(i % 251)
	}
	data2 := append([]byte(nil), data1...)
	data2[len(data2)-1] ^= 0xff // differs only near the very end, well past the first 64 KiB

	a := filepath.Join(dir, "a.bin")
	b := filepath.Join(dir, "b.bin")
	if err := os.WriteFile(a, data1, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(b, data2, 0o644); err != nil {
		t.Fatal(err)
	}

	f1, err := Fingerprint(a, size)
	if err != nil {
		t.Fatal(err)
	}
	f2, err := Fingerprint(b, size)
	if err != nil {
		t.Fatal(err)
	}
	if f1 == f2 {
		t.Fatal("fingerprint identical for files with identical first 64 KiB but different tails")
	}
}

func TestTagsReadsLyrics(t *testing.T) {
	path := testutil.Sample(t, t.TempDir(), "l.mp3", "-metadata", "lyrics=hello")
	tags, err := FFprobe{Path: "ffprobe"}.Tags(context.Background(), path)
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for k, v := range tags {
		if strings.HasPrefix(k, "lyrics") && v == "hello" {
			found = true
		}
	}
	if !found {
		t.Fatalf("tags %v", tags)
	}
}

func TestAttachedPicture(t *testing.T) {
	dir := t.TempDir()
	plain := testutil.Sample(t, dir, "plain.mp3")
	pic := filepath.Join(dir, "pic.png")
	if out, err := exec.Command("ffmpeg", "-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i", "color=c=red:s=64x64", "-frames:v", "1", pic).CombinedOutput(); err != nil {
		t.Fatalf("%v %s", err, out)
	}
	with := filepath.Join(dir, "with.mp3")
	if out, err := exec.Command("ffmpeg", "-nostdin", "-v", "error", "-y", "-i", plain, "-i", pic, "-map", "0:a", "-map", "1:v",
		"-c:a", "copy", "-c:v", "mjpeg", "-disposition:v:0", "attached_pic", "-id3v2_version", "3", with).CombinedOutput(); err != nil {
		t.Fatalf("%v %s", err, out)
	}
	p := FFprobe{Path: "ffprobe"}
	if idx, ok, err := p.AttachedPicture(context.Background(), with); err != nil || !ok || idx != 1 {
		t.Fatalf("with: %d %v %v", idx, ok, err)
	}
	if _, ok, err := p.AttachedPicture(context.Background(), plain); err != nil || ok {
		t.Fatalf("plain: %v %v", ok, err)
	}
}

// Some rips are a real WAV with an ID3v2 tag glued in front ("ID3" where RIFF
// should be). ffprobe's auto-detection picks the wav demuxer for the .wav name
// and fails with "invalid start code ID3 in RIFF header"; Probe and
// AttachedPicture must still read the file (seen on 206 files of one library).
func TestProbeWavWithID3PrefixedHeader(t *testing.T) {
	dir := t.TempDir()
	plain := testutil.Sample(t, dir, "plain.wav")
	raw, err := os.ReadFile(plain)
	if err != nil {
		t.Fatal(err)
	}
	// ID3v2.3 header: "ID3", version 3.0, no flags, syncsafe size 256, then padding.
	prefix := append([]byte{'I', 'D', '3', 3, 0, 0, 0, 0, 2, 0}, make([]byte, 256)...)
	path := filepath.Join(dir, "tagged.wav")
	if err := os.WriteFile(path, append(prefix, raw...), 0o644); err != nil {
		t.Fatal(err)
	}
	p := FFprobe{Path: "ffprobe"}
	info, err := p.Probe(context.Background(), path)
	if err != nil {
		t.Fatalf("Probe: %v", err)
	}
	if info.Codec != "pcm_s16le" || !info.Lossless || info.DurationMS < 1900 || info.DurationMS > 2200 {
		t.Fatalf("%+v", info)
	}
	if _, ok, err := p.AttachedPicture(context.Background(), path); err != nil || ok {
		t.Fatalf("AttachedPicture: %v %v", ok, err)
	}
}

func TestInputArg(t *testing.T) {
	dir := t.TempDir()
	mp3 := testutil.Sample(t, dir, "plain.mp3") // a real MP3 may start with ID3 too: never a subfile
	if got := InputArg(mp3); got != mp3 {
		t.Fatalf("mp3: %q", got)
	}
	wav := testutil.Sample(t, dir, "plain.wav")
	if got := InputArg(wav); got != wav {
		t.Fatalf("plain wav: %q", got)
	}
	if got := InputArg(filepath.Join(dir, "missing.wav")); got != filepath.Join(dir, "missing.wav") {
		t.Fatalf("missing: %q", got)
	}
	raw, _ := os.ReadFile(wav)
	tagged := filepath.Join(dir, "a,b: tagged.wav") // commas and colons in the name stay verbatim after ":"
	os.WriteFile(tagged, append(append([]byte{'I', 'D', '3', 3, 0, 0, 0, 0, 2, 0}, make([]byte, 256)...), raw...), 0o644)
	if got, want := InputArg(tagged), "subfile,,start,266,end,0,,:"+tagged; got != want {
		t.Fatalf("got %q want %q", got, want)
	}
	// What the server does with it: decode to FLAC, as the transcoder does.
	out := filepath.Join(dir, "out.flac")
	if b, err := exec.Command("ffmpeg", "-nostdin", "-v", "error", "-y", "-i", InputArg(tagged), "-map", "0:a:0", "-c:a", "flac", out).CombinedOutput(); err != nil {
		t.Fatalf("decode: %v %s", err, b)
	}
	if st, err := os.Stat(out); err != nil || st.Size() < 1000 {
		t.Fatalf("flac: %v %v", st, err)
	}
}

// A FIFO must come back untouched at once: opening it would block forever
// (the loudness timeout test feeds ffmpeg one).
func TestInputArgIgnoresFIFO(t *testing.T) {
	fifo := filepath.Join(t.TempDir(), "pipe.wav")
	if err := syscall.Mkfifo(fifo, 0o600); err != nil {
		t.Skip(err)
	}
	done := make(chan string, 1)
	go func() { done <- InputArg(fifo) }()
	select {
	case got := <-done:
		if got != fifo {
			t.Fatalf("%q", got)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("InputArg blocked on a FIFO")
	}
}
