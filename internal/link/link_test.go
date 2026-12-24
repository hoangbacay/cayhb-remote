package link

import (
	"bytes"
	"encoding/binary"
	"errors"
	"io"
	"reflect"
	"sync"
	"testing"
	"time"
)

func TestRoundTrip(t *testing.T) {
	var pipe bytes.Buffer
	w := NewWriter(&pipe)
	msg := Msg{T: "session", Round: 7, On: true, Name: "iPhone của anh"}
	video := Video{Key: true, Time: 1234567 * time.Microsecond, Data: []byte{0, 0, 0, 1, 0x65, 9}}
	if err := errors.Join(w.JSON(msg), w.Video(video)); err != nil {
		t.Fatal(err)
	}

	r := NewReader(&pipe)
	kind, body, err := r.Next()
	if err != nil || kind != KindJSON {
		t.Fatalf("first frame: kind %q, err %v", kind, err)
	}
	if got, err := ParseMsg(body); err != nil || !reflect.DeepEqual(got, msg) {
		t.Fatalf("message: got %+v, err %v", got, err)
	}
	kind, body, err = r.Next()
	if err != nil || kind != KindVideo {
		t.Fatalf("second frame: kind %q, err %v", kind, err)
	}
	if got, err := ParseVideo(body); err != nil || !reflect.DeepEqual(got, video) {
		t.Fatalf("video: got %+v, err %v", got, err)
	}
	if _, _, err := r.Next(); err != io.EOF {
		t.Fatalf("after the last frame: want io.EOF, got %v", err)
	}
}

func TestTooBig(t *testing.T) {
	head := binary.BigEndian.AppendUint32([]byte{KindVideo}, MaxFrame+1)
	if _, _, err := NewReader(bytes.NewReader(head)).Next(); !errors.Is(err, ErrTooBig) {
		t.Fatalf("reading: want ErrTooBig, got %v", err)
	}
	if err := NewWriter(io.Discard).Video(Video{Data: make([]byte, MaxFrame)}); !errors.Is(err, ErrTooBig) {
		t.Fatalf("writing: want ErrTooBig, got %v", err)
	}
}

func TestUnknownKind(t *testing.T) {
	if _, _, err := NewReader(bytes.NewReader([]byte{'X', 0, 0, 0, 0})).Next(); err == nil {
		t.Fatal("a frame of unknown kind means the pipe is out of step and must be an error")
	}
}

func TestCutShort(t *testing.T) {
	var pipe bytes.Buffer
	if err := NewWriter(&pipe).JSON(Msg{T: "ready"}); err != nil {
		t.Fatal(err)
	}
	whole := pipe.Bytes()
	for n := 1; n < len(whole); n++ {
		if _, _, err := NewReader(bytes.NewReader(whole[:n])).Next(); err != io.ErrUnexpectedEOF {
			t.Fatalf("cut after %d bytes: want io.ErrUnexpectedEOF, got %v", n, err)
		}
	}
}

func TestEmptyVideoIsRefused(t *testing.T) {
	if _, err := ParseVideo(make([]byte, 9)); err == nil {
		t.Fatal("a video frame without data must be an error")
	}
}

func TestManyWriters(t *testing.T) {
	const writers, each = 50, 100
	in, out := io.Pipe()
	w := NewWriter(out)
	var all sync.WaitGroup
	for range writers {
		all.Go(func() {
			for i := range each {
				if err := w.JSON(Msg{T: "bitrate", Kbps: i + 1}); err != nil {
					t.Error(err)
				}
			}
		})
	}
	go func() { all.Wait(); out.Close() }()

	r, n := NewReader(in), 0
	for {
		_, body, err := r.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			t.Fatal(err)
		}
		if m, err := ParseMsg(body); err != nil || m.T != "bitrate" {
			t.Fatalf("frame %d: %+v, %v", n, m, err)
		}
		n++
	}
	if n != writers*each {
		t.Fatalf("want %d frames, got %d", writers*each, n)
	}
}
