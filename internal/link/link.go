// Package link is the private pipe between the Mac app and the network part.
//
// Each frame is one byte of kind, four bytes of big-endian length and the body.
// The Mac app writes the same format in mac/Sources/CayhbCore/Link.swift.
package link

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"sync"
	"time"

	"github.com/hoangbacay/cayhb-remote/internal/device"
)

const (
	KindJSON  byte = 'J'
	KindVideo byte = 'V'

	// MaxFrame bounds one frame. A key frame of a full screen stays far below it.
	MaxFrame = 8 << 20

	headSize      = 5
	videoHeadSize = 9
	flagKey       = 1
)

var ErrTooBig = errors.New("link: frame too big")

// Msg is every JSON message in either direction. T names it; each message uses only some fields.
type Msg struct {
	T       string  `json:"t"`
	On      bool    `json:"on,omitempty"`
	Round   uint64  `json:"round,omitempty"`
	ID      string  `json:"id,omitempty"`
	Name    string  `json:"name,omitempty"`
	Code    string  `json:"code,omitempty"`
	Seconds int     `json:"seconds,omitempty"`
	Digits  string  `json:"digits,omitempty"`
	Allow   bool    `json:"allow,omitempty"`
	Keep    bool    `json:"keep,omitempty"`
	Kbps    int     `json:"kbps,omitempty"`
	X       float64 `json:"x,omitempty"`
	Y       float64 `json:"y,omitempty"`
	W       int     `json:"w,omitempty"`
	H       int     `json:"h,omitempty"`
	PNG     []byte  `json:"png,omitempty"` // the pointer as the Mac draws it
	Error   string  `json:"error,omitempty"`

	Challenge []byte `json:"challenge,omitempty"` // what the keys of devices have to sign now
	Proof     *Proof `json:"proof,omitempty"`

	Device  *device.Device  `json:"device,omitempty"`
	Devices []device.Device `json:"devices,omitempty"`
	Input   *Input          `json:"input,omitempty"`
}

// Proof is what the key of a remembered device signed to come in. The Mac app checks it once more.
type Proof struct {
	ClientData []byte `json:"clientData"`
	AuthData   []byte `json:"authData"`
	Signature  []byte `json:"signature"`
}

// Video is one H.264 access unit in Annex B form. Time is when the screen was captured.
type Video struct {
	Key  bool
	Time time.Duration
	Data []byte
}

func ParseMsg(body []byte) (Msg, error) {
	var m Msg
	err := strict(body, &m)
	if err == nil && m.T == "" {
		err = errors.New("link: message without a type")
	}
	return m, err
}

func ParseVideo(body []byte) (Video, error) {
	if len(body) <= videoHeadSize {
		return Video{}, errors.New("link: empty video frame")
	}
	return Video{
		Key:  body[0]&flagKey != 0,
		Time: time.Duration(binary.BigEndian.Uint64(body[1:])) * time.Microsecond,
		Data: body[videoHeadSize:],
	}, nil
}

type Reader struct{ r io.Reader }

func NewReader(r io.Reader) *Reader { return &Reader{r} }

// Next returns io.EOF only between frames. A frame cut short is io.ErrUnexpectedEOF.
func (r *Reader) Next() (kind byte, body []byte, err error) {
	var head [headSize]byte
	if _, err := io.ReadFull(r.r, head[:]); err != nil {
		return 0, nil, err
	}
	kind = head[0]
	if kind != KindJSON && kind != KindVideo {
		return 0, nil, fmt.Errorf("link: unknown frame kind %#x", kind)
	}
	size := binary.BigEndian.Uint32(head[1:])
	if size > MaxFrame {
		return 0, nil, ErrTooBig
	}
	body = make([]byte, size)
	if _, err := io.ReadFull(r.r, body); err != nil {
		if err == io.EOF {
			err = io.ErrUnexpectedEOF
		}
		return 0, nil, err
	}
	return kind, body, nil
}

// Writer may be used from several goroutines.
type Writer struct {
	mu sync.Mutex
	w  io.Writer
}

func NewWriter(w io.Writer) *Writer { return &Writer{w: w} }

func (w *Writer) JSON(m Msg) error {
	body, err := json.Marshal(m)
	if err != nil {
		return err
	}
	return w.frame(KindJSON, nil, body)
}

func (w *Writer) Video(v Video) error {
	var head [videoHeadSize]byte
	if v.Key {
		head[0] = flagKey
	}
	binary.BigEndian.PutUint64(head[1:], uint64(v.Time/time.Microsecond))
	return w.frame(KindVideo, head[:], v.Data)
}

func (w *Writer) frame(kind byte, head, body []byte) error {
	size := len(head) + len(body)
	if size > MaxFrame {
		return ErrTooBig
	}
	out := make([]byte, 0, headSize+size)
	out = append(out, kind)
	out = binary.BigEndian.AppendUint32(out, uint32(size))
	out = append(append(out, head...), body...)
	w.mu.Lock()
	defer w.mu.Unlock()
	_, err := w.w.Write(out)
	return err
}

// strict decodes exactly one JSON value and refuses fields the type does not have.
func strict(body []byte, into any) error {
	d := json.NewDecoder(bytes.NewReader(body))
	d.DisallowUnknownFields()
	if err := d.Decode(into); err != nil {
		return err
	}
	if _, err := d.Token(); err != io.EOF {
		return errors.New("link: more than one JSON value")
	}
	return nil
}
