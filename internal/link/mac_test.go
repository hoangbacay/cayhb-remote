package link

import (
	"bytes"
	"os"
	"reflect"
	"testing"
	"time"

	"github.com/hoangbacay/cayhb-remote/internal/device"
)

// The Mac app reads to-mac.bin and writes from-mac.bin in mac/Tests/CayhbCoreTests/LinkTests.swift.
// UPDATE=1 writes to-mac.bin anew.
func TestSharedWithTheMacApp(t *testing.T) {
	phone := device.Device{ID: "d1", Name: "iPhone", KeyID: []byte{1, 0xfe}, Key: []byte{4, 0xff}, CookieHash: []byte{0xfb, 0xff}, Added: 1_800_000_000}
	var out bytes.Buffer
	w := NewWriter(&out)
	for _, m := range []Msg{
		{T: "ready"},
		{T: "pair-code", Code: "0123456789", Seconds: 120},
		{T: "pair-ask", ID: "abc", Name: "iPhone của tôi"},
		{T: "pair-done", ID: "abc", Allow: true},
		{T: "pair-key", ID: "abc", Device: &phone},
		{T: "session", On: true, Round: 3, ID: "d1", Name: "iPhone", Proof: &Proof{[]byte{0x7b, 0xfe}, []byte{0xff}, []byte{0x30, 0xfb}}},
		{T: "session", On: true, Round: 3, Name: "iPad"},
		{T: "input", Input: &Input{T: "text", S: "Tiếng Việt 👨‍👩‍👧‍👦 \"/\\ ", Q: 1}},
		{T: "input", Input: &Input{T: "key", K: 36, F: 9, Down: true, Q: 2}},
		{T: "input", Input: &Input{T: "move", X: 0.25, Y: 1, N: 7, Q: 2}},
		{T: "bitrate", Kbps: 4000},
		{T: "session", Round: 3},
	} {
		if err := w.JSON(m); err != nil {
			t.Fatal(err)
		}
	}
	if os.Getenv("UPDATE") != "" {
		if err := os.WriteFile("testdata/to-mac.bin", out.Bytes(), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if want, err := os.ReadFile("testdata/to-mac.bin"); err != nil || !bytes.Equal(out.Bytes(), want) {
		t.Errorf("the Mac app would not read this any more: %q, %v", out.Bytes(), err)
	}

	written, err := os.Open("testdata/from-mac.bin")
	if err != nil {
		t.Fatal(err)
	}
	defer written.Close()
	r := NewReader(written)
	for _, want := range []any{
		Msg{T: "access", On: true, Round: 3, Challenge: []byte{0xfb, 0xff, 0}},
		Msg{T: "challenge", Round: 3, Challenge: []byte{0xfe, 1}},
		Msg{T: "pair-open"},
		Msg{T: "pair-answer", ID: "abc", Digits: "001234", Allow: true, Keep: true},
		Msg{T: "devices", Devices: []device.Device{phone}},
		Msg{T: "devices"},
		Msg{T: "pair-kept", ID: "abc", Allow: true},
		Msg{T: "screen", W: 1440, H: 900},
		Msg{T: "pointer", X: 0.5, Y: 0.25},
		Msg{T: "cursor", X: 4, Y: 8.5, W: 17, H: 23, PNG: []byte{0x89, 'P', 0xff, 0}},
		Msg{T: "secret", On: true},
		Msg{T: "access"},
		Video{Key: true, Time: 1_234_567 * time.Microsecond, Data: []byte{0, 0, 0, 1, 0x65, 0xff}},
		Video{Time: 1_267_900 * time.Microsecond, Data: []byte{0, 0, 0, 1, 0x41, 0}},
	} {
		kind, body, err := r.Next()
		if err != nil {
			t.Fatal(err)
		}
		var got any
		if kind == KindVideo {
			got, err = ParseVideo(body)
		} else {
			got, err = ParseMsg(body)
		}
		if err != nil || !reflect.DeepEqual(got, want) {
			t.Errorf("got %+v, %v, want %+v", got, err, want)
		}
	}
}
