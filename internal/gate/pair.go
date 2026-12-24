package gate

import (
	"context"
	"strings"
	"time"
	"unicode"

	"github.com/hoangbacay/cayhb-remote/internal/device"
	"github.com/hoangbacay/cayhb-remote/internal/passkey"
)

const (
	codeDigits  = 10
	matchDigits = 6
	maxName     = 40
	noName      = "Thiết bị chưa đặt tên"
)

// The answers a waiting phone can get.
const (
	Pending = "pending" // the owner has not answered yet
	Denied  = "denied"
	Allowed = "allowed" // only this time; Token is set
	Enroll  = "enroll"  // to be remembered; the phone must create a key for Challenge
)

type Reply struct {
	State     string        `json:"state"`
	Token     string        `json:"token,omitempty"`
	Challenge passkey.Bytes `json:"challenge,omitempty"`
}

// code is shown on the Mac while the owner is adding a device.
type code struct {
	value string
	timer *time.Timer
}

// ask is a phone that knew the code and now waits for the owner.
type ask struct {
	id, ticket string // id is for the Mac app, ticket for the phone
	digits     string
	name       string
	wrong      int
	reply      Reply
	decided    chan struct{} // closed once reply is no longer pending
	timer      *time.Timer
}

// OpenPairing lets one new device ask to come in, for two minutes. It is refused during a
// session, so whoever controls the Mac from afar cannot approve more devices.
func (g *Gate) OpenPairing() (value string, seconds int, err error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	switch {
	case !g.on:
		return "", 0, ErrOff
	case g.session != nil:
		return "", 0, ErrBusy
	case g.store.Full():
		return "", 0, device.ErrFull
	}
	g.cancelPairing()
	c := &code{value: digits(codeDigits)}
	c.timer = time.AfterFunc(pairTime, func() {
		g.mu.Lock()
		defer g.mu.Unlock()
		if g.code == c {
			g.code = nil
		}
	})
	g.code = c
	return c.value, int(pairTime / time.Second), nil
}

func (g *Gate) ClosePairing() {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.pairing() {
		g.cancelPairing()
	}
}

// Enter is a new device typing the code. Every refusal looks the same to a stranger. Wrong codes
// do not use up the right one: with ten digits and two minutes, guessing is hopeless.
func (g *Gate) Enter(value, name string) (ticket, match string, err error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if !g.on || g.code == nil || !same(value, g.code.value) {
		return "", "", ErrDenied
	}
	g.code.timer.Stop()
	g.code = nil
	a := &ask{
		id: secret(), ticket: secret(), digits: digits(matchDigits), name: clean(name),
		reply: Reply{State: Pending}, decided: make(chan struct{}),
	}
	a.timer = time.AfterFunc(pairTime, func() { g.giveUp(a) })
	g.ask = a
	g.mac.Ask(a.id, a.name)
	return a.ticket, a.digits, nil
}

// Answer is the owner's decision, typed on the Mac.
func (g *Gate) Answer(id, match string, allow, keep bool) error {
	g.mu.Lock()
	defer g.mu.Unlock()
	a := g.ask
	switch {
	case a == nil || a.id != id || a.reply.State != Pending:
		return ErrDenied
	case !allow:
		g.cancelPairing()
		return nil
	case !same(match, a.digits):
		if a.wrong++; a.wrong >= maxWrong {
			g.cancelPairing()
		}
		return ErrWrong
	case keep:
		g.decide(a, Reply{State: Enroll, Challenge: random(32)})
		a.timer = time.AfterFunc(pairTime, func() { g.giveUp(a) })
		return nil
	}
	token := secret()
	g.decide(a, Reply{State: Allowed, Token: token})
	g.open(token, "", a.name)
	return nil
}

// Wait blocks until the owner has answered or ctx ends.
func (g *Gate) Wait(ctx context.Context, ticket string) Reply {
	g.mu.Lock()
	a := g.ask
	g.mu.Unlock()
	if a == nil || !same(ticket, a.ticket) {
		return Reply{State: Denied}
	}
	select {
	case <-a.decided:
	case <-ctx.Done():
	}
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.ask != a {
		return Reply{State: Denied}
	}
	return a.reply
}

// Enroll remembers the device with the key it just created and lets it in.
func (g *Gate) Enroll(ticket string, r passkey.Registration) (token, cookie string, err error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	a := g.ask
	if a == nil || a.reply.State != Enroll || !same(ticket, a.ticket) {
		return "", "", ErrDenied
	}
	keyID, key, err := g.site.Register(r, a.reply.Challenge)
	g.cancelPairing() // the challenge works once, right or wrong
	if err != nil {
		return "", "", ErrDenied
	}
	d, cookie, err := g.store.Add(a.name, keyID, key)
	if err != nil {
		return "", "", err
	}
	g.mac.Devices()
	return g.open(secret(), d.ID, d.Name), cookie, nil
}

// pairing reports whether a device is being added right now.
func (g *Gate) pairing() bool {
	return g.code != nil || g.ask != nil && (g.ask.reply.State == Pending || g.ask.reply.State == Enroll)
}

func (g *Gate) cancelPairing() {
	if g.code != nil {
		g.code.timer.Stop()
		g.code = nil
	}
	if a := g.ask; a != nil {
		g.ask = nil
		g.decide(a, Reply{State: Denied})
	}
}

func (g *Gate) giveUp(a *ask) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.ask == a && g.pairing() {
		g.cancelPairing()
	}
}

// decide wakes the waiting phone and takes the question off the Mac.
func (g *Gate) decide(a *ask, r Reply) {
	a.timer.Stop()
	if a.reply.State != Pending {
		return
	}
	a.reply = r
	close(a.decided)
	g.mac.Close(a.id)
}

func digits(n int) string {
	out := make([]byte, 0, n)
	for len(out) < n {
		for _, b := range random(n) {
			if b < 250 && len(out) < n { // 250 is a multiple of ten, so every digit is as likely
				out = append(out, '0'+b%10)
			}
		}
	}
	return string(out)
}

// clean makes a name from a stranger safe to show in the owner's dialog.
func clean(name string) string {
	name = strings.Map(func(r rune) rune {
		switch {
		case unicode.IsSpace(r):
			return ' '
		case !unicode.IsPrint(r): // control, invisible and direction-changing characters
			return -1
		}
		return r
	}, name)
	name = strings.Join(strings.Fields(name), " ")
	if r := []rune(name); len(r) > maxName {
		name = strings.TrimSpace(string(r[:maxName]))
	}
	if name == "" {
		return noName
	}
	return name
}
