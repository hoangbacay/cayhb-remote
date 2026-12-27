package gate

import (
	"bytes"
	"context"
	"errors"
	"slices"
	"strings"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"github.com/hoangbacay/cayhb-remote/internal/device"
	"github.com/hoangbacay/cayhb-remote/internal/passkey"
	"github.com/hoangbacay/cayhb-remote/internal/passkey/passkeytest"
)

var site = passkey.Site{Origin: "https://mac.example.ts.net", ID: "mac.example.ts.net"}

// mac records what the gate asks of the Mac app.
type mac struct {
	mu     sync.Mutex
	asks   []string // IDs of questions shown to the owner
	names  []string
	closed []string
	inside bool     // the last question was taken down when its phone was in already
	keys   chan key // devices that the Mac app shall remember
	on     bool
	round  uint64
	name   string
	device string // its ID
	proof  *passkey.Assertion
}

type key struct {
	id     string
	device device.Device
}

func (m *mac) Ask(id, name string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.asks, m.names = append(m.asks, id), append(m.names, name)
}
func (m *mac) Close(id string, enroll bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if enroll {
		id += " enrolls"
	}
	m.closed, m.inside = append(m.closed, id), m.on
}
func (m *mac) Key(id string, d device.Device) { m.keys <- key{id, d} }
func (m *mac) Session(round uint64, on bool, d device.Device, proof *passkey.Assertion) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.round, m.on, m.name, m.device, m.proof = round, on, d.Name, d.ID, proof
}

func (m *mac) controlled() bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.on
}

func (m *mac) lastAsk(t *testing.T) string {
	t.Helper()
	m.mu.Lock()
	defer m.mu.Unlock()
	if len(m.asks) == 0 {
		t.Fatal("the owner was never asked")
	}
	return m.asks[len(m.asks)-1]
}

type world struct {
	*testing.T
	*Gate
	mac *mac
}

func build(t *testing.T) world {
	m := &mac{keys: make(chan key, 1)}
	return world{t, New(site, m), m}
}

// Access is the switch on the Mac, which has a question for the keys whenever it is on.
func (w world) Access(on bool, round uint64) {
	if on {
		w.Gate.Access(true, round, random(32))
	} else {
		w.Gate.Access(false, round, nil)
	}
}

// run gives each test a gate with access on, and its own clock.
func run(t *testing.T, test func(w world)) {
	synctest.Test(t, func(t *testing.T) {
		w := build(t)
		w.Access(true, 1)
		test(w)
		w.Access(false, 0)
	})
}

func (w world) must(err error) {
	w.Helper()
	if err != nil {
		w.Fatal(err)
	}
}

func (w world) want(err, target error) {
	w.Helper()
	if !errors.Is(err, target) {
		w.Fatalf("want %v, got %v", target, err)
	}
}

func (w world) wait(ticket string) Reply {
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	return w.Wait(ctx, ticket)
}

// knock opens pairing on the Mac and types the code on a new phone.
func (w world) knock(name string) (ticket, digits string) {
	w.Helper()
	code, _, err := w.OpenPairing()
	w.must(err)
	ticket, digits, err = w.Enter(code, name)
	w.must(err)
	return ticket, digits
}

type entry struct {
	token, cookie string
	err           error
}

// enroll takes a new phone up to the point where the Mac app shall remember it.
func (w world) enroll(name string) (p *passkeytest.Phone, k key, in <-chan entry) {
	w.Helper()
	ticket, digits := w.knock(name)
	w.must(w.Answer(w.mac.lastAsk(w.T), digits, true, true))
	reply := w.wait(ticket)
	if reply.State != "enroll" {
		w.Fatalf("want enroll, got %+v", reply)
	}
	w.Kept(w.mac.lastAsk(w.T), true) // without a key it means nothing
	p = passkeytest.New(site)
	answer := make(chan entry, 1)
	go func() {
		token, cookie, err := w.Enroll(context.Background(), ticket, p.Register(reply.Challenge))
		answer <- entry{token, cookie, err}
	}()
	return p, <-w.mac.keys, answer
}

// remember takes a new phone through pairing with "remember this device".
func (w world) remember(name string) (p *passkeytest.Phone, cookie, token string) {
	w.Helper()
	p, k, in := w.enroll(name)
	w.must(w.Devices(append(w.store.List(), k.device)))
	w.Kept(k.id, true)
	got := <-in
	w.must(got.err)
	return p, got.cookie, got.token
}

func (w world) forget(id string) {
	w.Helper()
	w.must(w.Devices(slices.DeleteFunc(w.store.List(), func(d device.Device) bool { return d.ID == id })))
}

func (w world) known(cookie string) device.Device {
	w.Helper()
	d, ok := w.Known(cookie)
	if !ok {
		w.Fatal("the device is not known")
	}
	return d
}

func (w world) login(p *passkeytest.Phone, cookie string) (string, error) {
	w.Helper()
	d := w.known(cookie)
	challenge, err := w.Challenge(d)
	if err != nil {
		return "", err
	}
	token, err := w.Login(d, p.Sign(challenge))
	if err == nil {
		w.Renew(w.mac.round, random(32))
	}
	return token, err
}

func (w world) session(token string) *Session {
	w.Helper()
	s, err := w.Find(token)
	w.must(err)
	return s
}

func (w world) noSession(why string) {
	w.Helper()
	synctest.Wait()
	if w.mac.controlled() {
		w.Fatal(why)
	}
}

func TestDeniedByDefault(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		w := build(t)
		if w.On() {
			t.Fatal("access must be off until the owner turns it on")
		}
		_, _, err := w.OpenPairing()
		w.want(err, ErrOff)
		_, _, err = w.Enter("0000000000", "lạ")
		w.want(err, ErrDenied)

		w.Access(true, 1)
		for _, code := range []string{"", "0000000000", "1234567890"} {
			_, _, err = w.Enter(code, "lạ")
			w.want(err, ErrDenied)
		}
		if len(w.mac.asks) != 0 {
			t.Fatal("a stranger could bother the owner without being invited")
		}
	})
}

func TestAllowOnce(t *testing.T) {
	run(t, func(w world) {
		ticket, digits := w.knock("iPhone")
		if len(digits) != 6 {
			w.Fatalf("want six digits, got %q", digits)
		}
		if r := w.wait(ticket); r.State != "pending" || w.mac.controlled() {
			w.Fatalf("before the owner answers: %+v, controlled %v", r, w.mac.controlled())
		}
		w.must(w.Answer(w.mac.lastAsk(w.T), digits, true, false))
		r := w.wait(ticket)
		if r.State != "allowed" || r.Token == "" {
			w.Fatalf("after the owner allowed it: %+v", r)
		}
		if !w.mac.inside {
			w.Fatal("the Mac app forgets that the owner allowed it before it hears who comes in")
		}
		s := w.session(r.Token)
		w.must(w.Devices(nil))
		if s.Context().Err() != nil {
			w.Fatal("a change of the list ended it, though it never was on the list")
		}
		if !w.mac.controlled() || w.mac.name != "iPhone" || w.mac.device != "" || w.mac.round != 1 {
			w.Fatalf("the Mac was not told: %+v", w.mac)
		}
		if n := len(w.store.List()); n != 0 {
			w.Fatalf("allowed once, but %d devices were remembered", n)
		}
	})
}

func TestRememberThenReturn(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone của anh")
		w.session(token)
		w.Leave(token)
		w.noSession("leaving did not end the session")

		again, err := w.login(p, cookie)
		w.must(err)
		w.session(again)
		if again == token || w.mac.name != "iPhone của anh" || w.mac.device != w.known(cookie).ID {
			w.Fatalf("second visit: same token %v, name %q", again == token, w.mac.name)
		}
	})
}

func TestCodeExpires(t *testing.T) {
	run(t, func(w world) {
		code, seconds, err := w.OpenPairing()
		w.must(err)
		if len(code) != 10 || strings.Trim(code, "0123456789") != "" || seconds != 120 {
			w.Fatalf("code %q for %d seconds", code, seconds)
		}
		time.Sleep(120 * time.Second)
		synctest.Wait()
		_, _, err = w.Enter(code, "iPhone")
		w.want(err, ErrDenied)
	})
}

func TestCodeSurvivesWrongGuesses(t *testing.T) {
	run(t, func(w world) {
		code, _, err := w.OpenPairing()
		w.must(err)
		for range 1000 {
			_, _, err := w.Enter("x"+code[1:], "lạ")
			w.want(err, ErrDenied)
		}
		_, _, err = w.Enter(code, "iPhone")
		w.must(err)
	})
}

func TestCodeWorksOnce(t *testing.T) {
	run(t, func(w world) {
		code, _, err := w.OpenPairing()
		w.must(err)
		_, _, err = w.Enter(code, "iPhone")
		w.must(err)
		_, _, err = w.Enter(code, "lạ")
		w.want(err, ErrDenied)
	})
}

func TestThreeWrongDigitsCancel(t *testing.T) {
	run(t, func(w world) {
		ticket, digits := w.knock("iPhone")
		id := w.mac.lastAsk(w.T)
		for range 3 {
			w.want(w.Answer(id, "x"+digits[1:], true, true), ErrWrong)
		}
		if r := w.wait(ticket); r.State != "denied" {
			w.Fatalf("got %+v", r)
		}
		w.want(w.Answer(id, digits, true, true), ErrDenied)
		w.noSession("the right digits still worked after three wrong tries")
	})
}

func TestDeny(t *testing.T) {
	run(t, func(w world) {
		ticket, digits := w.knock("lạ")
		id := w.mac.lastAsk(w.T)
		w.must(w.Answer(id, "", false, false))
		if r := w.wait(ticket); r.State != "denied" {
			w.Fatalf("got %+v", r)
		}
		w.want(w.Answer(id, digits, true, true), ErrDenied)
		w.noSession("a denied phone got in")
	})
}

func TestOwnerDoesNotAnswer(t *testing.T) {
	run(t, func(w world) {
		ticket, digits := w.knock("iPhone")
		id := w.mac.lastAsk(w.T)
		time.Sleep(120 * time.Second)
		synctest.Wait()
		if r := w.wait(ticket); r.State != "denied" {
			w.Fatalf("got %+v", r)
		}
		if len(w.mac.closed) != 1 || w.mac.closed[0] != id {
			w.Fatal("the question stayed on the Mac")
		}
		w.want(w.Answer(id, digits, true, true), ErrDenied)
	})
}

func TestStopDuringWait(t *testing.T) {
	run(t, func(w world) {
		ticket, digits := w.knock("iPhone")
		id := w.mac.lastAsk(w.T)
		got := make(chan Reply, 1)
		go func() { got <- w.wait(ticket) }()
		synctest.Wait()
		w.Access(false, 0)
		if r := <-got; r.State != "denied" {
			w.Fatalf("got %+v", r)
		}
		w.want(w.Answer(id, digits, true, false), ErrDenied)
		w.Access(true, 2)
		w.want(w.Answer(id, digits, true, false), ErrDenied)
		w.noSession("an answer from before the stop opened a session")
	})
}

func TestStopDuringEnroll(t *testing.T) {
	run(t, func(w world) {
		ticket, digits := w.knock("iPhone")
		w.must(w.Answer(w.mac.lastAsk(w.T), digits, true, true))
		r := w.wait(ticket)
		w.Access(false, 0)
		w.Access(true, 2)
		_, _, err := w.Enroll(w.Context(), ticket, passkeytest.New(site).Register(r.Challenge))
		w.want(err, ErrDenied)
		if len(w.mac.keys) != 0 {
			w.Fatal("the Mac was to remember a device after the stop")
		}
		w.noSession("enrolling from before the stop opened a session")
	})
}

func TestStopDuringFaceID(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		w.Leave(token)
		d := w.known(cookie)
		challenge, err := w.Challenge(d)
		w.must(err)
		w.Access(false, 0)
		_, err = w.Login(d, p.Sign(challenge))
		w.want(err, ErrOff)
		w.Access(true, 2)
		_, err = w.Login(d, p.Sign(challenge))
		w.want(err, ErrDenied)
		w.noSession("a sign-in from before the stop opened a session")

		_, err = w.login(p, cookie)
		w.must(err)
		if w.mac.round != 2 {
			w.Fatalf("the new session belongs to round %d", w.mac.round)
		}
	})
}

func TestStopEndsSession(t *testing.T) {
	run(t, func(w world) {
		_, _, token := w.remember("iPhone")
		s := w.session(token)
		w.Access(false, 0)
		if s.Context().Err() == nil {
			w.Fatal("the session is still running")
		}
		w.noSession("the Mac still thinks it is controlled")
		_, err := w.Find(token)
		w.want(err, ErrDenied)
		w.Access(true, 2)
		_, err = w.Find(token)
		w.want(err, ErrDenied)
	})
}

// The bug in the old draft: a sign-in that finished just after the stop still opened a session.
func TestStopAgainstManySignIns(t *testing.T) {
	w := build(t)
	w.Access(true, 1)
	p, cookie, _ := w.remember("iPhone")
	for round := uint64(2); round < 200; round++ {
		w.Access(true, round)
		var all sync.WaitGroup
		for range 4 {
			all.Go(func() {
				d, _ := w.Known(cookie)
				if c, err := w.Challenge(d); err == nil {
					w.Login(d, p.Sign(c))
				}
			})
		}
		w.Access(false, 0)
		if w.mac.controlled() {
			t.Fatal("controlled right after a stop")
		}
		all.Wait()
		if w.mac.controlled() {
			t.Fatal("a late sign-in opened a session after the stop")
		}
	}
}

func TestReplayRefused(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		w.Leave(token)
		d := w.known(cookie)
		challenge, err := w.Challenge(d)
		w.must(err)
		answer := p.Sign(challenge)
		token, err = w.Login(d, answer)
		w.must(err)
		w.Leave(token)
		_, err = w.Login(d, answer)
		w.want(err, ErrDenied)
		w.noSession("the same answer worked twice")
	})
}

// The Mac app asks something new every minute.
func TestFaceIDChallengeExpires(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		w.Leave(token)
		d := w.known(cookie)
		challenge, err := w.Challenge(d)
		w.must(err)
		w.Renew(1, random(32))
		w.Renew(1, random(32))
		token, err = w.Login(d, p.Sign(challenge))
		w.must(err)
		w.Leave(token)
		challenge, err = w.Challenge(d)
		w.must(err)
		for range 3 {
			w.Renew(1, random(32))
		}
		_, err = w.Login(d, p.Sign(challenge))
		w.want(err, ErrDenied)
	})
}

// Somebody who has a copy of the cookie, but not the key, must not keep the owner out.
func TestAStrangeAnswerSpoilsNothing(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		w.Leave(token)
		d := w.known(cookie)
		mine, err := w.Challenge(d)
		w.must(err)
		for range 5 {
			_, err = w.login(passkeytest.New(site), cookie)
			w.want(err, ErrDenied)
		}
		_, err = w.Login(d, p.Sign(mine))
		w.must(err)
	})
}

func TestQuestionsComeFromTheMac(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		w.Leave(token)
		d := w.known(cookie)
		w.Access(false, 0)
		w.Access(true, 2)
		w.Renew(1, []byte("a late one of the round before"))
		first, err := w.Challenge(d)
		w.must(err)
		w.Renew(2, []byte("the newest"))
		got, err := w.Challenge(d)
		w.must(err)
		if string(got) != "the newest" || len(first) != 32 {
			w.Fatalf("got %q, then %q", first, got)
		}
		answer := p.Sign(got)
		token, err = w.Login(d, answer)
		w.must(err)
		if w.mac.proof == nil || !bytes.Equal(w.mac.proof.Signature, answer.Signature) {
			w.Fatalf("the Mac app cannot see who came in: %+v", w.mac.proof)
		}
		w.Leave(token)
		_, err = w.Login(d, p.Sign(first))
		w.must(err)
		_, err = w.Challenge(d) // until the Mac app asks something new
		w.want(err, ErrOff)
		w.Access(false, 0)
		w.Renew(0, random(32))
		_, err = w.Challenge(d)
		w.want(err, ErrOff)
	})
}

// A phone that shares the Apple account has the key but not the cookie, or the other way round.
func TestBothCookieAndKeyAreNeeded(t *testing.T) {
	run(t, func(w world) {
		_, cookie, token := w.remember("iPhone")
		w.Leave(token)
		if _, ok := w.Known("khác"); ok {
			w.Fatal("known without the cookie")
		}
		_, err := w.login(passkeytest.New(site), cookie)
		w.want(err, ErrDenied)
		w.noSession("the cookie alone was enough")
	})
}

func TestSecondDeviceIsBusy(t *testing.T) {
	run(t, func(w world) {
		p, cookie, first := w.remember("iPhone")
		w.Leave(first)
		_, _, second := w.remember("iPad")
		s := w.session(second)
		_, err := w.login(p, cookie)
		w.want(err, ErrBusy)
		if s.Context().Err() != nil || w.mac.name != "iPad" {
			w.Fatal("the running session was disturbed")
		}
	})
}

func TestSameDeviceTakesOver(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		old := w.session(token)
		fresh, err := w.login(p, cookie)
		w.must(err)
		if old.Context().Err() == nil {
			w.Fatal("two sessions at once")
		}
		if w.session(fresh).Context().Err() != nil || !w.mac.controlled() {
			w.Fatal("the new session is not running")
		}
		_, err = w.Find(token)
		w.want(err, ErrDenied)
	})
}

func TestNoPairingDuringSession(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		_, _, err := w.OpenPairing()
		w.want(err, ErrBusy)
		w.Leave(token)

		_, _, err = w.OpenPairing()
		w.must(err)
		_, err = w.login(p, cookie)
		w.want(err, ErrBusy)
		w.ClosePairing()
		_, err = w.login(p, cookie)
		w.must(err)
	})
}

func TestNoSignInWhileOwnerIsApproving(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		w.Leave(token)
		w.knock("lạ")
		_, err := w.login(p, cookie)
		w.want(err, ErrBusy)
		w.noSession("someone could have pressed Allow from the phone")
	})
}

func TestDropGrace(t *testing.T) {
	run(t, func(w world) {
		_, _, token := w.remember("iPhone")
		s := w.session(token)
		drop := s.Attach()
		time.Sleep(3 * time.Minute)
		w.session(token)

		drop()
		time.Sleep(59 * time.Second)
		drop = w.session(token).Attach()
		time.Sleep(3 * time.Minute)
		w.session(token)

		drop()
		time.Sleep(61 * time.Second)
		_, err := w.Find(token)
		w.want(err, ErrDenied)
		w.noSession("the session outlived a lost connection")
	})
}

func TestLateDropOfOldConnection(t *testing.T) {
	run(t, func(w world) {
		_, _, token := w.remember("iPhone")
		s := w.session(token)
		dropOld := s.Attach()
		s.Attach()
		dropOld()
		dropOld()
		time.Sleep(3 * time.Minute)
		w.session(token)
	})
}

func TestNeverConnected(t *testing.T) {
	run(t, func(w world) {
		_, _, token := w.remember("iPhone")
		time.Sleep(61 * time.Second)
		_, err := w.Find(token)
		w.want(err, ErrDenied)
	})
}

func TestNobodyTouchesThePhone(t *testing.T) {
	run(t, func(w world) {
		_, _, token := w.remember("iPhone")
		s := w.session(token)
		s.Attach()
		for range 3 {
			time.Sleep(9 * time.Minute)
			s.Used()
		}
		time.Sleep(9 * time.Minute)
		w.session(token)

		time.Sleep(61 * time.Second)
		_, err := w.Find(token)
		w.want(err, ErrDenied)
		if s.Context().Err() == nil {
			w.Fatal("the phone still sees the Mac")
		}
		w.noSession("a phone that was left on a table kept the Mac open")
	})
}

func TestLateTouchInOldSession(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		old := w.session(token)
		old.Attach()
		time.Sleep(5 * time.Minute)
		token, err := w.login(p, cookie)
		w.must(err)
		s := w.session(token)
		s.Attach()
		old.Used()
		time.Sleep(8 * time.Minute)
		s.Used()
		time.Sleep(8 * time.Minute)
		w.session(token)
	})
}

func TestForgetEndsItsSession(t *testing.T) {
	run(t, func(w world) {
		_, oldCookie, token := w.remember("cũ")
		w.Leave(token)
		_, cookie, token := w.remember("iPhone")
		s := w.session(token)
		w.forget(w.known(oldCookie).ID)
		if s.Context().Err() != nil {
			w.Fatal("forgetting another device ended this session")
		}
		w.forget(w.known(cookie).ID)
		if s.Context().Err() == nil {
			w.Fatal("a forgotten device is still in control")
		}
		if _, ok := w.Known(cookie); ok {
			w.Fatal("the cookie still works")
		}
		w.noSession("the Mac was not told")
	})
}

func TestForgetDuringFaceID(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		w.Leave(token)
		d := w.known(cookie)
		challenge, err := w.Challenge(d)
		w.must(err)
		w.forget(d.ID)
		_, err = w.Login(d, p.Sign(challenge))
		w.want(err, ErrDenied)
		_, err = w.Challenge(d)
		w.want(err, ErrDenied)
	})
}

func TestNamesCannotTrickTheOwner(t *testing.T) {
	run(t, func(w world) {
		w.knock("  iPhone\n\u202eCho phép\x07 " + strings.Repeat("dài", 50))
		got := w.mac.names[0]
		if strings.ContainsAny(got, "\n\x07\u202e") || len([]rune(got)) > 40 || !strings.HasPrefix(got, "iPhone") {
			w.Fatalf("got %q", got)
		}
		w.ClosePairing()
		w.knock("\u200b \n")
		if got := w.mac.names[1]; got != "Thiết bị chưa đặt tên" {
			w.Fatalf("got %q", got)
		}
	})
}

func TestFullListIsToldBeforePairing(t *testing.T) {
	run(t, func(w world) {
		var list []device.Device
		for range 20 {
			d, _ := device.New("cũ", []byte("k"), []byte("p"))
			list = append(list, d)
		}
		w.must(w.Devices(list))
		_, _, err := w.OpenPairing()
		w.want(err, device.ErrFull)
	})
}

func TestOnlyTheApprovedPhoneCanEnroll(t *testing.T) {
	run(t, func(w world) {
		ticket, digits := w.knock("iPhone")
		if r := w.wait("vé khác"); r.State != "denied" {
			w.Fatalf("someone else's ticket got %+v", r)
		}
		w.must(w.Answer(w.mac.lastAsk(w.T), digits, true, true))
		challenge := w.wait(ticket).Challenge
		if r := w.wait("vé khác"); r.State != "denied" {
			w.Fatalf("someone else's ticket got %+v", r)
		}
		p := passkeytest.New(site)
		_, _, err := w.Enroll(w.Context(), "vé khác", p.Register(challenge))
		w.want(err, ErrDenied)
		w.noSession("let in with someone else's ticket")

		_, _, err = w.Enroll(w.Context(), ticket, p.Register([]byte("thử thách khác")))
		w.want(err, ErrDenied)
		_, _, err = w.Enroll(w.Context(), ticket, p.Register(challenge))
		w.want(err, ErrDenied)
		if len(w.mac.keys) != 0 {
			w.Fatal("the Mac was to remember a device without a valid key")
		}
		w.noSession("let in without a valid key")
	})
}

func TestNobodyComesInBeforeTheMacRemembersIt(t *testing.T) {
	run(t, func(w world) {
		p, k, in := w.enroll("iPhone")
		if k.id != w.mac.lastAsk(w.T) || k.device.Name != "iPhone" || len(k.device.Key) == 0 {
			w.Fatalf("the Mac shall remember %+v", k)
		}
		time.Sleep(5 * time.Second)
		if len(in) != 0 || len(w.store.List()) != 0 {
			w.Fatal("remembered without the Mac")
		}
		w.noSession("let in before the Mac remembered it")
		_, _, err := w.OpenPairing() // which would take the question away
		w.must(err)
		if got := <-in; got.err == nil {
			w.Fatal("let in although the owner began anew")
		}
		w.want(w.Devices([]device.Device{{ID: "x"}}), device.ErrDamaged)
		w.Kept(k.id, true)
		w.noSession("a late answer opened a session")
		w.ClosePairing()
		_, err = w.Challenge(k.device)
		w.want(err, ErrDenied)
		_ = p
	})
}

func TestTheMacDoesNotRememberIt(t *testing.T) {
	for name, answer := range map[string]func(w world, k key){
		"refused": func(w world, k key) { w.Kept(k.id, false) },
		"in list, but refused": func(w world, k key) {
			w.must(w.Devices([]device.Device{k.device}))
			w.Kept(k.id, false)
		},
		"not in list": func(w world, k key) { w.Kept(k.id, true) },
		"no answer":   func(w world, k key) { time.Sleep(30 * time.Second) },
		"stop":        func(w world, k key) { w.Access(false, 0); w.Access(true, 2); w.Kept(k.id, true) },
		"another list": func(w world, k key) {
			d := k.device
			d.Key = []byte("other")
			w.must(w.Devices([]device.Device{d}))
			w.Kept(k.id, true)
		},
	} {
		t.Run(name, func(t *testing.T) {
			run(t, func(w world) {
				_, k, in := w.enroll("iPhone")
				w.Kept("another question", true)
				synctest.Wait()
				if len(in) != 0 {
					w.Fatal("took the answer to another question")
				}
				answer(w, k)
				if got := <-in; got.err == nil || got.token != "" || got.cookie != "" {
					w.Fatalf("got %+v", got)
				}
				w.noSession("let in although the Mac does not remember it")
				_, _, err := w.OpenPairing()
				w.must(err)
			})
		})
	}
}

// The Mac app holds the owner's permission to change the list until it hears the end.
func TestTheMacHearsHowTheQuestionEnds(t *testing.T) {
	run(t, func(w world) {
		_, _, token := w.remember("iPhone")
		w.Leave(token)
		w.enroll("iPad")
		w.ClosePairing()
		ticket, digits := w.knock("lạ")
		w.must(w.Answer(w.mac.lastAsk(w.T), digits, true, true))
		time.Sleep(2 * time.Minute)
		synctest.Wait()
		if r := w.wait(ticket); r.State != "denied" {
			w.Fatalf("got %+v", r)
		}
		a, b, c := w.mac.asks[0], w.mac.asks[1], w.mac.asks[2]
		if want := []string{a + " enrolls", b + " enrolls", b, c + " enrolls", c}; !slices.Equal(w.mac.closed, want) {
			w.Fatalf("want %q, got %q", want, w.mac.closed)
		}
	})
}
