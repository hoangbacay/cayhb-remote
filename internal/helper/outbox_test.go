package helper

import (
	"bytes"
	"io"
	"log"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/hoangbacay/cayhb-remote/internal/device"
	"github.com/hoangbacay/cayhb-remote/internal/gate"
	"github.com/hoangbacay/cayhb-remote/internal/link"
	"github.com/hoangbacay/cayhb-remote/internal/passkey"
)

// enter lets a phone in for once, as the owner does it.
func enter(t *testing.T) (g *gate.Gate, token string, phone sink) {
	t.Helper()
	store, err := device.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	mac := &helper{log: log.New(io.Discard, "", 0), store: store, out: newOutbox()}
	g = gate.New(passkey.Site{Origin: origin, ID: "localhost"}, store, mac)
	g.Access(true, 1)
	code, _, _ := g.OpenPairing()
	ticket, digits, _ := g.Enter(code, "iPhone")
	question := mac.out.list[len(mac.out.list)-1]
	if err := g.Answer(question.ID, digits, true, false); err != nil {
		t.Fatal(err)
	}
	token = g.Wait(t.Context(), ticket).Token
	s, err := g.Find(token)
	if err != nil {
		t.Fatal(err)
	}
	s.Attach()
	return g, token, sink{newOutbox(), s, new(atomic.Pointer[link.Msg])}
}

func TestOnlyTouchesKeepTheSession(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		g, token, phone := enter(t)
		for range 5 {
			time.Sleep(9 * time.Minute)
			phone.Input(link.Input{T: "move"})
		}
		if _, err := g.Find(token); err != nil {
			t.Fatal("it ended although somebody used it")
		}
		for range 2 {
			time.Sleep(6 * time.Minute)
			phone.Bitrate(5000)
			phone.KeyFrame()
			phone.Input(link.Input{T: "reset"}) // after each lost connection
		}
		if _, err := g.Find(token); err == nil {
			t.Fatal("the connection itself keeps it open")
		}
	})
}

// An action comes with the connection locked. Whoever connects a phone holds another lock while it
// uses the connection, so an action that waited for that one could stop both for good.
func TestAnActionWaitsForNobodyWhoConnects(t *testing.T) {
	_, _, phone := enter(t)
	h := &helper{}
	phone.pointer = &h.pointer
	h.mu.Lock()
	defer h.mu.Unlock()
	done := make(chan struct{})
	go func() {
		phone.Input(link.Input{T: "move", X: 0.5})
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("it waits")
	}
}

func TestNothingFollowsTheEndOfASession(t *testing.T) {
	g, token, phone := enter(t)
	o := phone.out
	phone.Input(link.Input{T: "text", S: "a"})
	g.Leave(token)
	o.put(link.Msg{T: "session"}, nil)
	phone.Input(link.Input{T: "text", S: "late"})
	phone.Bitrate(5000)
	phone.KeyFrame()
	o.close()

	var out bytes.Buffer
	if err := o.run(link.NewWriter(&out)); err != nil {
		t.Fatal(err)
	}
	var got []string
	for r := link.NewReader(&out); ; {
		_, body, err := r.Next()
		if err != nil {
			break
		}
		m, _ := link.ParseMsg(body)
		got = append(got, m.T)
	}
	if len(got) != 2 || got[0] != "input" || got[1] != "session" {
		t.Fatalf("the Mac app got %v", got)
	}
}

func TestNoticesAMacAppThatHangs(t *testing.T) {
	o := newOutbox()
	for range maxWaiting {
		o.put(link.Msg{T: "keyframe"}, nil)
	}
	select {
	case <-o.stuck:
		t.Fatal("gave up too early")
	default:
	}
	o.put(link.Msg{T: "keyframe"}, nil)
	o.put(link.Msg{T: "keyframe"}, nil)
	select {
	case <-o.stuck:
	default:
		t.Fatal("did not notice")
	}
}
