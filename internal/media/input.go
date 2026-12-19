package media

import (
	"bytes"
	"fmt"
	"os"
)

// InputArg returns what to hand ffmpeg/ffprobe as the input ("-i <arg>") for
// the audio file at path. It is path itself, except for a WAV that has an
// ID3v2 tag glued in front ("ID3" where RIFF should be, as some rips have):
// ffmpeg 8 refuses those with "invalid start code ID3 in RIFF header" (ffmpeg
// 6 skipped the tag), so neither probing, decoding nor measuring works. For
// those the answer is a subfile: URL that starts at the RIFF header, which any
// ffmpeg reads. The ID3 tags are then not read, which is what they were
// before; they never reached the library anyway.
func InputArg(path string) string {
	// Only regular files: opening a FIFO or a device would block.
	if st, err := os.Stat(path); err != nil || !st.Mode().IsRegular() {
		return path
	}
	f, err := os.Open(path)
	if err != nil {
		return path
	}
	defer f.Close()
	var h [10]byte
	if _, err := f.ReadAt(h[:], 0); err != nil || !bytes.Equal(h[:3], []byte("ID3")) {
		return path
	}
	if h[6]|h[7]|h[8]|h[9] > 0x7f { // each size byte is syncsafe: 7 bits
		return path
	}
	size := int64(h[6])<<21 | int64(h[7])<<14 | int64(h[8])<<7 | int64(h[9])
	off := 10 + size
	if h[5]&0x10 != 0 { // footer present
		off += 10
	}
	var riff [12]byte
	if _, err := f.ReadAt(riff[:], off); err != nil ||
		!bytes.Equal(riff[:4], []byte("RIFF")) || !bytes.Equal(riff[8:12], []byte("WAVE")) {
		return path
	}
	return fmt.Sprintf("subfile,,start,%d,end,0,,:%s", off, path)
}
