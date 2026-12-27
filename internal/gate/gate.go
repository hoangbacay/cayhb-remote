// Package gate decides who may control the Mac. Everything is refused unless the owner allowed it.
// The Mac app does not take its word for that: it asks the keys and checks their answers itself.
//
// All state sits behind one lock. A stop clears the code, the question, the challenges and the
// session while holding it, so nothing that began before a stop can finish after it.
package gate

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"errors"
	"slices"
	"sync"
	"time"

	"github.com/hoangbacay/cayhb-remote/internal/device"
	"github.com/hoangbacay/cayhb-remote/internal/passkey"
)

const (
	pairTime = 120 * time.Second // for the code, for the owner's answer and for the new key
	keepTime = 20 * time.Second  // for the Mac app to write a device down
	dropTime = 60 * time.Second  // how long a session waits for a lost phone
	idleTime = 10 * time.Minute  // how long it lasts when nobody touches the phone
	maxWrong = 3                 // wrong tries at the six digits
	maxAsked = 3                 // challenges that count; the Mac app sends a new one every minute
)

var (
	ErrOff    = errors.New("gate: remote access is off")
	ErrDenied = errors.New("gate: not allowed")
	ErrBusy   = errors.New("gate: the Mac is busy with another device")
	ErrWrong  = errors.New("gate: the digits do not match")
	ErrKeep   = errors.New("gate: the Mac did not remember the device")
)

// Mac is what the gate asks of the Mac app. The methods run with the lock held:
// they must return at once and must not call the gate.
type Mac interface {
	Ask(id, name string)            // ask the owner for the six digits shown on the phone
	Close(id string, enroll bool)   // take that question down; if enroll, Key or Close follows
	Key(id string, d device.Device) // remember this device and answer with Devices and Kept
	// start or end control; the ID is empty when allowed only this time, and a new device has no answer yet
	Session(round uint64, on bool, d device.Device, a *passkey.Assertion)
}

type Gate struct {
	site  passkey.Site
	store device.Store
	mac   Mac

	mu         sync.Mutex
	on         bool
	round      uint64 // counts how often the owner turned access on
	code       *code
	ask        *ask
	challenges [][]byte // from the Mac app for the keys of all devices, the newest last
	session    *Session
}

func New(site passkey.Site, mac Mac) *Gate { return &Gate{site: site, mac: mac} }

// Devices takes the list of remembered devices from the Mac app. One that is missing is out at once.
func (g *Gate) Devices(list []device.Device) error {
	g.mu.Lock()
	defer g.mu.Unlock()
	if err := g.store.Set(list); err != nil {
		return err
	}
	if s := g.session; s != nil && s.device != "" && !g.store.Has(s.device) {
		g.end()
	}
	return nil
}

// Access is the owner's switch on the Mac. Turning it off is the stop button.
func (g *Gate) Access(on bool, round uint64, challenge []byte) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.on = false
	g.cancelPairing()
	g.end()
	g.on, g.round, g.challenges = on, round, [][]byte{challenge}
}

// Renew takes the next challenge from the Mac app. One that is still on somebody's phone keeps
// counting for a while.
func (g *Gate) Renew(round uint64, challenge []byte) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if !g.on || round != g.round {
		return
	}
	g.challenges = append(g.challenges, challenge)
	g.challenges = g.challenges[max(0, len(g.challenges)-maxAsked):]
}

func (g *Gate) On() bool {
	g.mu.Lock()
	defer g.mu.Unlock()
	return g.on
}

func (g *Gate) Known(cookie string) (device.Device, bool) { return g.store.ByCookie(cookie) }

// Challenge starts a sign-in of a remembered device. Whoever asks gets the same one, so nobody can
// spoil it for the owner, and only the right key can answer it.
func (g *Gate) Challenge(d device.Device) ([]byte, error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if err := g.mayEnter(d); err != nil {
		return nil, err
	}
	if len(g.challenges) == 0 {
		return nil, ErrOff // for the moment until the Mac app sends one
	}
	return g.challenges[len(g.challenges)-1], nil
}

// Login finishes a sign-in and returns the token of the new session.
func (g *Gate) Login(d device.Device, a passkey.Assertion) (token string, err error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if err := g.mayEnter(d); err != nil {
		return "", err
	}
	i := slices.IndexFunc(g.challenges, func(c []byte) bool { return g.site.Verify(a, c, d.KeyID, d.Key) == nil })
	if i < 0 {
		return "", ErrDenied
	}
	g.challenges = slices.Delete(g.challenges, i, i+1) // it works once
	return g.open(secret(), d, &a), nil
}

func (g *Gate) mayEnter(d device.Device) error {
	switch {
	case !g.on:
		return ErrOff
	case !g.store.Has(d.ID):
		return ErrDenied
	case g.pairing(), g.session != nil && g.session.device != d.ID:
		return ErrBusy
	}
	return nil
}

func random(n int) []byte {
	b := make([]byte, n)
	rand.Read(b)
	return b
}

func secret() string { return base64.RawURLEncoding.EncodeToString(random(32)) }

func same(a, b string) bool { return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1 }

// Session is one phone in control of the Mac.
type Session struct {
	gate   *Gate
	token  string
	device string // empty when allowed only this time
	ctx    context.Context
	cancel context.CancelFunc
	links  int         // live connections
	grace  *time.Timer // runs while there are none
	idle   *time.Timer // runs since somebody touched the phone
}

// open starts a session. The same device may take over its own older session.
func (g *Gate) open(token string, d device.Device, a *passkey.Assertion) string {
	if g.session != nil {
		g.session.close()
	}
	s := &Session{gate: g, token: token, device: d.ID}
	s.ctx, s.cancel = context.WithCancel(context.Background())
	s.grace = time.AfterFunc(dropTime, s.expire)
	s.idle = time.AfterFunc(idleTime, s.tire)
	g.session = s
	g.mac.Session(g.round, true, d, a)
	return token
}

// end closes the session, if there is one, and tells the Mac app.
func (g *Gate) end() {
	if g.session == nil {
		return
	}
	g.session.close()
	g.session = nil
	if !g.pairing() {
		g.ask = nil // an "allow once" answer still held the token
	}
	g.mac.Session(g.round, false, device.Device{}, nil)
}

func (s *Session) close() {
	s.cancel()
	s.grace.Stop()
	s.idle.Stop()
}

func (s *Session) expire() {
	s.gate.mu.Lock()
	defer s.gate.mu.Unlock()
	if s.gate.session == s && s.links == 0 {
		s.gate.end()
	}
}

func (s *Session) tire() {
	s.gate.mu.Lock()
	defer s.gate.mu.Unlock()
	if s.gate.session == s {
		s.gate.end()
	}
}

// Find returns the running session with this token.
func (g *Gate) Find(token string) (*Session, error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.session == nil || !same(token, g.session.token) {
		return nil, ErrDenied
	}
	return g.session, nil
}

// Leave ends the session with this token, when the person leaves on the phone.
func (g *Gate) Leave(token string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.session != nil && same(token, g.session.token) {
		g.end()
	}
}

// Context ends with the session.
func (s *Session) Context() context.Context { return s.ctx }

// Used reports that somebody touched the phone. Safari keeps the screen on while it shows the Mac,
// so a phone that was left on a table would never lock and stay open to whoever picks it up.
func (s *Session) Used() { s.idle.Reset(idleTime) }

// Attach reports a live connection to the phone until detach is called. A session without any
// connection ends after a minute.
func (s *Session) Attach() (detach func()) {
	s.gate.mu.Lock()
	defer s.gate.mu.Unlock()
	s.links++
	s.grace.Stop()
	return sync.OnceFunc(func() {
		s.gate.mu.Lock()
		defer s.gate.mu.Unlock()
		s.links--
		if s.links == 0 && s.gate.session == s {
			s.grace.Reset(dropTime)
		}
	})
}
