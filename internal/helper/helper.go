// Package helper is the network part. The Mac app starts it and talks to it over pipes.
package helper

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"sync"
	"sync/atomic"
	"time"

	"github.com/hoangbacay/cayhb-remote/internal/device"
	"github.com/hoangbacay/cayhb-remote/internal/gate"
	"github.com/hoangbacay/cayhb-remote/internal/limit"
	"github.com/hoangbacay/cayhb-remote/internal/link"
	"github.com/hoangbacay/cayhb-remote/internal/page"
	"github.com/hoangbacay/cayhb-remote/internal/passkey"
	"github.com/hoangbacay/cayhb-remote/internal/stream"
)

type Config struct {
	Origin    string         // address of the page, as the phone sees it
	Listeners []net.Listener // on this Mac only
	Log       io.Writer      // what happened, never what was typed, shown or used to sign in
}

type helper struct {
	log  *log.Logger
	gate *gate.Gate
	out  *outbox
	last atomic.Pointer[connection]

	joining sync.Mutex // one connection is made at a time
	session *gate.Session
	order   *stream.Order

	mu      sync.Mutex               // keeps what a new phone is told in order with what changes meanwhile
	kept    map[string]link.Msg      // the last of each kind
	pointer atomic.Pointer[link.Msg] // the same, also from the phone itself, whose connection is locked then
}

type connection struct {
	peer    *stream.Peer
	session context.Context
	forget  func() bool // the session no longer has to close it
}

// Run serves until the Mac app closes in.
func Run(ctx context.Context, c Config, in io.Reader, out io.Writer) error {
	for _, l := range c.Listeners {
		if a, ok := l.Addr().(*net.TCPAddr); !ok || !a.IP.IsLoopback() {
			return errors.New("helper: must listen on this Mac only")
		}
	}
	origin, err := url.Parse(c.Origin)
	if err != nil {
		return err
	}
	h := &helper{log: log.New(c.Log, "", log.LstdFlags), out: newOutbox(), kept: map[string]link.Msg{}}
	site := passkey.Site{Origin: c.Origin, ID: origin.Hostname()}
	h.gate = gate.New(site, h)
	server := &http.Server{
		Handler:           page.New(h.gate, site, h.connect, func(r *http.Request) string { return limit.Source(r.RemoteAddr) }),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      40 * time.Second, // longer than the page may wait for the owner
		IdleTimeout:       time.Minute,
		MaxHeaderBytes:    16 << 10,
		ErrorLog:          log.New(io.Discard, "", 0), // names addresses
	}

	h.out.put(link.Msg{T: "ready"}, nil)
	h.log.Print("phần mạng đã chạy")
	ended := make(chan error, 2+len(c.Listeners))
	for _, l := range c.Listeners {
		go func() { ended <- server.Serve(l) }()
	}
	go func() { ended <- h.out.run(link.NewWriter(out)) }()
	go func() { ended <- h.listen(link.NewReader(in)) }()
	select {
	case err = <-ended:
	case err = <-h.out.stuck:
	case <-ctx.Done():
	}

	h.gate.Access(false, 0, nil)
	h.drop()
	server.Close()
	h.out.close()
	h.log.Print("phần mạng đã dừng")
	return err
}

// listen obeys the Mac app. It returns nil when the app is gone.
func (h *helper) listen(in *link.Reader) error {
	for {
		kind, body, err := in.Next()
		if err == io.EOF {
			return nil
		} else if err != nil {
			return err
		}
		if kind == link.KindVideo {
			v, err := link.ParseVideo(body)
			if err != nil {
				return err
			}
			if p := h.phone(); p != nil {
				p.Video(v)
			}
			continue
		}
		m, err := link.ParseMsg(body)
		if err != nil {
			return err
		}
		if err := h.obey(m); err != nil {
			return err
		}
	}
}

func (h *helper) obey(m link.Msg) error {
	switch m.T {
	case "access":
		h.gate.Access(m.On, m.Round, m.Challenge)
		if m.On {
			h.log.Print("bật truy cập từ xa")
		} else {
			h.log.Print("tắt truy cập từ xa")
		}
	case "challenge":
		h.gate.Renew(m.Round, m.Challenge)
	case "pair-open":
		code, seconds, err := h.gate.OpenPairing()
		if err != nil {
			h.out.put(link.Msg{T: "error", Error: word(err)}, nil)
			return nil
		}
		h.log.Print("chủ máy mở thêm thiết bị")
		h.out.put(link.Msg{T: "pair-code", Code: code, Seconds: seconds}, nil)
	case "pair-close":
		h.gate.ClosePairing()
	case "pair-answer":
		switch err := h.gate.Answer(m.ID, m.Digits, m.Allow, m.Keep); {
		case errors.Is(err, gate.ErrWrong):
			h.log.Print("số xác nhận sai")
			h.out.put(link.Msg{T: "pair-wrong", ID: m.ID}, nil)
		case err == nil && m.Allow:
			h.log.Print("chủ máy cho phép thiết bị")
		case err == nil:
			h.log.Print("chủ máy từ chối thiết bị")
		}
	case "pair-kept":
		h.gate.Kept(m.ID, m.Allow)
	case "devices":
		h.log.Printf("số thiết bị được nhớ: %d", len(m.Devices))
		return h.gate.Devices(m.Devices)
	case "screen", "cursor", "secret", "pointer":
		h.keep(m)
		if p := h.phone(); p != nil {
			p.Tell(m)
		}
	default:
		return fmt.Errorf("helper: unknown message %q", m.T)
	}
	return nil
}

// keep is for a phone that connects later.
func (h *helper) keep(m link.Msg) {
	if m.T == "pointer" {
		h.pointer.Store(&m)
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.kept[m.T] = m
}

func word(err error) string {
	switch {
	case errors.Is(err, gate.ErrOff):
		return "off"
	case errors.Is(err, gate.ErrBusy):
		return "busy"
	case errors.Is(err, device.ErrFull):
		return "full"
	}
	return "failed"
}

// connect replaces the phone's connection, for the first time or after it lost the network.
func (h *helper) connect(s *gate.Session, offer string) (string, error) {
	h.joining.Lock()
	defer h.joining.Unlock()
	h.drop()
	if h.session != s {
		h.session, h.order = s, &stream.Order{}
	}
	var detach func()
	peer, answer, err := stream.Answer(offer, h.order, sink{h.out, s, &h.pointer}, func(on bool) {
		if on {
			detach = s.Attach()
			h.log.Print("thiết bị đã nối")
		} else {
			detach()
			h.log.Print("thiết bị đã ngắt")
		}
	}, nil)
	if err != nil {
		return "", err
	}
	h.last.Store(&connection{peer, s.Context(), context.AfterFunc(s.Context(), peer.Close)})
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, kind := range []string{"screen", "cursor", "secret"} {
		if m, ok := h.kept[kind]; ok {
			peer.Tell(m)
		}
	}
	if m := h.pointer.Load(); m != nil {
		peer.Tell(m)
	}
	return answer, nil
}

// phone is nil as soon as the session is over. The connection takes a moment longer to close.
func (h *helper) phone() *stream.Peer {
	if c := h.last.Load(); c != nil && c.session.Err() == nil {
		return c.peer
	}
	return nil
}

// drop closes the last connection, if it is still there.
func (h *helper) drop() {
	if old := h.last.Swap(nil); old != nil {
		old.peer.Close()
		old.forget()
	}
}

// sink passes on what a phone does, as long as its session lasts.
type sink struct {
	out     *outbox
	session *gate.Session
	pointer *atomic.Pointer[link.Msg]
}

func (s sink) Input(in link.Input) {
	if in.T != "reset" { // which is no touch: the phone is gone
		s.session.Used()
	}
	if in.T == "move" || in.T == "down" || in.T == "up" {
		s.pointer.Store(&link.Msg{T: "pointer", X: in.X, Y: in.Y})
	}
	s.put(link.Msg{T: "input", Input: &in})
}
func (s sink) KeyFrame()        { s.put(link.Msg{T: "keyframe"}) }
func (s sink) Bitrate(kbps int) { s.put(link.Msg{T: "bitrate", Kbps: kbps}) }

func (s sink) put(m link.Msg) { s.out.put(m, s.session.Context()) }

// The gate calls these with its lock held.

func (h *helper) Ask(id, name string) { h.out.put(link.Msg{T: "pair-ask", ID: id, Name: name}, nil) }
func (h *helper) Close(id string, enroll bool) {
	h.out.put(link.Msg{T: "pair-done", ID: id, Allow: enroll}, nil)
}
func (h *helper) Key(id string, d device.Device) {
	h.out.put(link.Msg{T: "pair-key", ID: id, Device: &d}, nil)
}

func (h *helper) Session(round uint64, on bool, d device.Device, a *passkey.Assertion) {
	if on { // the Mac app answers with how it is now
		h.mu.Lock()
		delete(h.kept, "cursor")
		delete(h.kept, "secret")
		h.mu.Unlock()
	}
	m := link.Msg{T: "session", Round: round, On: on, ID: d.ID, Name: d.Name}
	if a != nil {
		m.Proof = &link.Proof{ClientData: a.ClientData, AuthData: a.AuthData, Signature: a.Signature}
	}
	h.out.put(m, nil)
	if on {
		h.log.Print("bắt đầu phiên điều khiển")
	} else {
		h.log.Print("kết thúc phiên điều khiển")
	}
}
