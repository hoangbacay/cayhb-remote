package gate

import (
	"context"
	"errors"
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
	on     bool
	round  uint64
	name   string
}

func (m *mac) Ask(id, name string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.asks, m.names = append(m.asks, id), append(m.names, name)
}
func (m *mac) Close(id string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.closed = append(m.closed, id)
}
func (m *mac) Session(round uint64, on bool, name string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.round, m.on, m.name = round, on, name
}
func (m *mac) Devices() {}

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
	mac   *mac
	store *device.Store
}

// run gives each test a gate with access on, and its own clock.
func run(t *testing.T, test func(w world)) {
	synctest.Test(t, func(t *testing.T) {
		store, err := device.Open(t.TempDir())
		if err != nil {
			t.Fatal(err)
		}
		m := &mac{}
		w := world{t, New(site, store, m), m, store}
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

// remember takes a new phone through pairing with "remember this device".
func (w world) remember(name string) (p *passkeytest.Phone, cookie, token string) {
	w.Helper()
	ticket, digits := w.knock(name)
	w.must(w.Answer(w.mac.lastAsk(w.T), digits, true, true))
	reply := w.wait(ticket)
	if reply.State != "enroll" {
		w.Fatalf("want enroll, got %+v", reply)
	}
	p = passkeytest.New(site)
	token, cookie, err := w.Enroll(ticket, p.Register(reply.Challenge))
	w.must(err)
	return p, cookie, token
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
	return w.Login(d, p.Sign(challenge))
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
		store, err := device.Open(t.TempDir())
		if err != nil {
			t.Fatal(err)
		}
		m := &mac{}
		w := world{t, New(site, store, m), m, store}
		if w.On() {
			t.Fatal("access must be off until the owner turns it on")
		}
		_, _, err = w.OpenPairing()
		w.want(err, ErrOff)
		_, _, err = w.Enter("0000000000", "lạ")
		w.want(err, ErrDenied)

		w.Access(true, 1)
		for _, code := range []string{"", "0000000000", "1234567890"} {
			_, _, err = w.Enter(code, "lạ")
			w.want(err, ErrDenied)
		}
		if len(m.asks) != 0 {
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
		w.session(r.Token)
		if !w.mac.controlled() || w.mac.name != "iPhone" || w.mac.round != 1 {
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
		if again == token || w.mac.name != "iPhone của anh" {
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
		_, _, err := w.Enroll(ticket, passkeytest.New(site).Register(r.Challenge))
		w.want(err, ErrDenied)
		if len(w.store.List()) != 0 {
			w.Fatal("a device was remembered after the stop")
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
	store, err := device.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	m := &mac{}
	w := world{t, New(site, store, m), m, store}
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
		if m.controlled() {
			t.Fatal("controlled right after a stop")
		}
		all.Wait()
		if m.controlled() {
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

func TestFaceIDChallengeExpires(t *testing.T) {
	run(t, func(w world) {
		p, cookie, token := w.remember("iPhone")
		w.Leave(token)
		d := w.known(cookie)
		challenge, err := w.Challenge(d)
		w.must(err)
		time.Sleep(121 * time.Second)
		_, err = w.Login(d, p.Sign(challenge))
		w.want(err, ErrDenied)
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
		w.must(w.Forget(w.known(oldCookie).ID))
		if s.Context().Err() != nil {
			w.Fatal("forgetting another device ended this session")
		}
		w.must(w.Forget(w.known(cookie).ID))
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
		w.must(w.Forget(d.ID))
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
		for range 20 {
			_, _, err := w.store.Add("cũ", []byte("k"), []byte("p"))
			w.must(err)
		}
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
		_, _, err := w.Enroll("vé khác", p.Register(challenge))
		w.want(err, ErrDenied)
		w.noSession("let in with someone else's ticket")

		_, _, err = w.Enroll(ticket, p.Register([]byte("thử thách khác")))
		w.want(err, ErrDenied)
		_, _, err = w.Enroll(ticket, p.Register(challenge))
		w.want(err, ErrDenied)
		if n := len(w.store.List()); n != 0 {
			w.Fatalf("%d devices remembered without a valid key", n)
		}
		w.noSession("let in without a valid key")
	})
}
