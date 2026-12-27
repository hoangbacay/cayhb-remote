package helper

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/hoangbacay/cayhb-remote/internal/device"
	"github.com/hoangbacay/cayhb-remote/internal/link"
	"github.com/hoangbacay/cayhb-remote/internal/passkey"
	"github.com/hoangbacay/cayhb-remote/internal/passkey/passkeytest"
	"github.com/hoangbacay/cayhb-remote/internal/stream/streamtest"
)

const origin = "http://localhost:8787"

// app plays the Mac app at the other end of the pipes, and a phone's browser.
type app struct {
	*testing.T
	*link.Writer
	stdin io.Closer
	url   string
	log   *safeBuffer
	done  chan error

	name string // of the phone
	list []device.Device

	mu     sync.Mutex
	got    []link.Msg
	cookie string
	secret []string // everything that must never be in the log
}

type safeBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *safeBuffer) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}
func (s *safeBuffer) String() string { s.mu.Lock(); defer s.mu.Unlock(); return s.b.String() }

func start(t *testing.T) *app {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	fromMac, stdin := io.Pipe()
	stdout, toMac := io.Pipe()
	a := &app{T: t, Writer: link.NewWriter(stdin), stdin: stdin, url: "http://" + ln.Addr().String(), log: &safeBuffer{}, done: make(chan error, 1), name: "iPhone"}
	go func() {
		a.done <- Run(context.Background(), Config{Origin: origin, Listeners: []net.Listener{ln}, Log: a.log}, fromMac, toMac)
		toMac.Close()
	}()
	go func() {
		for r := link.NewReader(stdout); ; {
			_, body, err := r.Next()
			if err != nil {
				return
			}
			m, err := link.ParseMsg(body)
			if err != nil {
				t.Errorf("the Mac app cannot read %q: %v", body, err)
			}
			a.mu.Lock()
			a.got = append(a.got, m)
			a.mu.Unlock()
		}
	}()
	t.Cleanup(func() {
		stdin.Close()
		select {
		case err := <-a.done:
			if err != nil {
				t.Errorf("ended with %v", err)
			}
		case <-time.After(5 * time.Second):
			t.Error("still running after the Mac app is gone")
		}
	})
	a.expect("ready")
	return a
}

func (a *app) say(m link.Msg) {
	a.Helper()
	if err := a.JSON(m); err != nil {
		a.Fatal(err)
	}
}

// expect takes the next message of this kind; earlier ones of other kinds stay.
func (a *app) expect(kind string) link.Msg {
	a.Helper()
	for end := time.Now().Add(10 * time.Second); time.Now().Before(end); time.Sleep(2 * time.Millisecond) {
		a.mu.Lock()
		i := slices.IndexFunc(a.got, func(m link.Msg) bool { return m.T == kind })
		if i >= 0 {
			m := a.got[i]
			a.got = slices.Delete(a.got, i, i+1)
			a.mu.Unlock()
			return m
		}
		a.mu.Unlock()
	}
	a.Fatalf("the Mac app never got %q", kind)
	return link.Msg{}
}

func (a *app) count(kind string) (n int) {
	a.mu.Lock()
	defer a.mu.Unlock()
	for _, m := range a.got {
		if m.T == kind {
			n++
		}
	}
	return
}

// post makes a call as the page does.
func (a *app) post(path string, in any) (status int, out map[string]string) {
	a.Helper()
	body, _ := json.Marshal(in)
	r, _ := http.NewRequest("POST", a.url+path, bytes.NewReader(body))
	r.Host = "localhost:8787"
	r.Header.Set("Origin", origin)
	r.Header.Set("Content-Type", "application/json")
	if a.cookie != "" {
		r.Header.Set("Cookie", a.cookie)
	}
	res, err := http.DefaultClient.Do(r)
	if err != nil {
		a.Fatal(err)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusNoContent {
		if err := json.NewDecoder(res.Body).Decode(&out); err != nil {
			a.Fatal(err)
		}
	}
	if line := res.Header.Get("Set-Cookie"); line != "" {
		a.cookie = line[:strings.Index(line, ";")]
	}
	for _, v := range out {
		if len(v) > 5 && v != "known" && v != "allowed" && v != "enroll" && v != "stranger" && v != "denied" {
			a.secret = append(a.secret, v)
		}
	}
	return res.StatusCode, out
}

func (a *app) add(phone *passkeytest.Phone, keep bool) (token string) {
	a.Helper()
	a.say(link.Msg{T: "pair-open"})
	code := a.expect("pair-code")
	if len(code.Code) != 10 || code.Seconds != 120 {
		a.Fatalf("got code %q for %d s", code.Code, code.Seconds)
	}
	_, in := a.post("/api/code", map[string]string{"code": code.Code, "name": a.name})
	ask := a.expect("pair-ask")
	if ask.Name != a.name || ask.ID == "" {
		a.Fatalf("asked %+v", ask)
	}
	a.secret = append(a.secret, code.Code, in["digits"], in["ticket"])
	wrong := "000000"
	if in["digits"] == wrong {
		wrong = "111111"
	}
	a.say(link.Msg{T: "pair-answer", ID: ask.ID, Digits: wrong, Allow: true, Keep: keep})
	if m := a.expect("pair-wrong"); m.ID != ask.ID {
		a.Fatalf("got %+v", m)
	}
	a.say(link.Msg{T: "pair-answer", ID: ask.ID, Digits: in["digits"], Allow: true, Keep: keep})
	if m := a.expect("pair-done"); m.ID != ask.ID || m.Allow != keep {
		a.Fatalf("got %+v", m)
	}
	_, reply := a.post("/api/wait", map[string]string{"ticket": in["ticket"]})
	if !keep {
		return reply["token"]
	}
	if reply["state"] != "enroll" {
		a.Fatalf("the phone was told %v", reply)
	}
	challenge, _ := base64.RawURLEncoding.DecodeString(reply["challenge"])
	kept := make(chan struct{})
	go func() {
		defer close(kept)
		m := a.expect("pair-key")
		if m.ID != ask.ID || m.Device == nil || m.Device.Name != a.name {
			a.Errorf("to remember: %+v", m)
			return
		}
		a.list = append(a.list, *m.Device)
		a.say(link.Msg{T: "devices", Devices: a.list})
		a.say(link.Msg{T: "pair-kept", ID: m.ID, Allow: true})
	}()
	_, out := a.post("/api/enroll", struct {
		Ticket string `json:"ticket"`
		passkey.Registration
	}{in["ticket"], phone.Register(challenge)})
	<-kept
	a.secret = append(a.secret, strings.TrimPrefix(a.cookie, "__Host-cayhb="))
	return out["token"]
}

func (a *app) connect(token string) *streamtest.Phone {
	a.Helper()
	return streamtest.Dial(a.T, nil, func(offer string) (string, error) {
		status, out := a.post("/api/connect", map[string]string{"token": token, "offer": offer})
		if status != 200 {
			a.Fatalf("connect: %d %v", status, out)
		}
		return out["answer"], nil
	})
}

func (a *app) until(what string, ok func() bool) {
	a.Helper()
	for end := time.Now().Add(10 * time.Second); time.Now().Before(end); time.Sleep(2 * time.Millisecond) {
		if ok() {
			return
		}
	}
	a.Fatal("never happened: " + what)
}

func picture(key bool) link.Video {
	return link.Video{Key: key, Time: time.Hour, Data: append([]byte{0, 0, 0, 1, 0x67, 1, 2, 0, 0, 0, 1, 0x68, 3, 4, 0, 0, 0, 1, 0x65}, bytes.Repeat([]byte{7}, 2000)...)}
}

func TestWholeFlowOverPipes(t *testing.T) {
	a := start(t)
	a.say(link.Msg{T: "pair-open"})
	if m := a.expect("error"); m.Error != "off" {
		t.Fatalf("adding a device while switched off: %+v", m)
	}
	a.say(link.Msg{T: "access", On: true, Round: 7})
	a.say(link.Msg{T: "screen", W: 1440, H: 900})
	a.say(link.Msg{T: "pointer", X: 0.25, Y: 0.5})

	key := passkeytest.New(passkey.Site{Origin: origin, ID: "localhost"})
	token := a.add(key, true)
	if m := a.expect("session"); !m.On || m.Round != 7 || m.Name != "iPhone" || m.ID != a.list[0].ID {
		t.Fatalf("got %+v", m)
	}

	phone := a.connect(token)
	a.expect("bitrate")
	a.expect("keyframe")
	if err := a.Video(picture(true)); err != nil {
		t.Fatal(err)
	}
	a.until("the picture arrives", func() bool { return len(phone.Frames()) == 1 })
	phone.Keys.SendText(`{"t":"text","s":"Nguyễn Huệ","q":1}`)
	if m := a.expect("input"); m.Input == nil || m.Input.S != "Nguyễn Huệ" {
		t.Fatalf("got %+v", m)
	}
	a.until("the page knows screen and pointer", func() bool {
		return slices.Equal(phone.Told(), []string{`{"t":"screen","w":1440,"h":900}`, `{"t":"pointer","x":0.25,"y":0.5}`})
	})

	// The phone loses the network and comes back without Face ID. Nothing is typed twice.
	phone.PC.Close()
	again := a.connect(token)
	again.Keys.SendText(`{"t":"text","s":"Nguyễn Huệ","q":1}`)
	again.Keys.SendText(`{"t":"text","s":"xong","q":2}`)
	a.until("both acknowledged", func() bool { return slices.Equal(again.Acks(), []uint64{1, 2}) })
	var typed []string
	a.until("the last word", func() bool {
		if a.count("input") > 0 {
			if m := a.expect("input"); m.Input.T == "text" {
				typed = append(typed, m.Input.S)
			}
		}
		return slices.Equal(typed, []string{"xong"})
	})

	a.say(link.Msg{T: "devices"})
	if m := a.expect("session"); m.On {
		t.Fatalf("got %+v", m)
	}
	a.until("the phone is cut off", again.Closed.Load)
	if _, out := a.post("/api/hello", struct{}{}); out["state"] != "stranger" {
		t.Fatalf("a removed device is greeted with %v", out)
	}
}

// The Mac app asks and checks the answer itself.
func TestTheMacAppSeesWhoComesIn(t *testing.T) {
	a := start(t)
	a.say(link.Msg{T: "access", On: true, Round: 1, Challenge: []byte("the first question")})
	site := passkey.Site{Origin: origin, ID: "localhost"}
	key := passkeytest.New(site)
	token := a.add(key, true)
	if m := a.expect("session"); m.Proof != nil {
		t.Fatalf("it has signed nothing yet: %+v", m)
	}
	a.post("/api/leave", map[string]string{"token": token})
	a.expect("session")
	a.say(link.Msg{T: "challenge", Round: 1, Challenge: []byte("the second question")})
	var out map[string]string
	a.until("the new question", func() bool {
		_, out = a.post("/api/hello", struct{}{})
		return out["challenge"] == base64.RawURLEncoding.EncodeToString([]byte("the second question"))
	})
	if status, _ := a.post("/api/login", key.Sign([]byte("the second question"))); status != 200 {
		t.Fatalf("got %d", status)
	}
	m := a.expect("session")
	if m.ID != a.list[0].ID || m.Proof == nil {
		t.Fatalf("got %+v", m)
	}
	proof := passkey.Assertion{KeyID: key.ID, ClientData: m.Proof.ClientData, AuthData: m.Proof.AuthData, Signature: m.Proof.Signature}
	if err := site.Verify(proof, []byte("the second question"), a.list[0].KeyID, a.list[0].Key); err != nil {
		t.Fatal(err)
	}
}

func TestPhoneIsToldWhatItMissed(t *testing.T) {
	a := start(t)
	a.say(link.Msg{T: "access", On: true, Round: 1})
	token := a.add(nil, false)
	a.say(link.Msg{T: "screen", W: 1440, H: 900})
	a.say(link.Msg{T: "cursor", X: 4, Y: 5, W: 17, H: 23, PNG: []byte("arrow")})
	a.say(link.Msg{T: "secret", On: true})
	a.say(link.Msg{T: "pointer", X: 0.25, Y: 0.5})
	const screen, place = `{"t":"screen","w":1440,"h":900}`, `{"t":"pointer","x":0.25,"y":0.5}`
	const hidden, shown = `{"t":"secret","on":true}`, `{"t":"secret"}`
	const arrow, beam = `{"t":"cursor","x":4,"y":5,"w":17,"h":23,"png":"YXJyb3c="}`, `{"t":"cursor","x":4,"y":9,"w":9,"h":18,"png":"YmVhbQ=="}`
	phone := a.connect(token)
	a.until("all of it", func() bool { return slices.Equal(phone.Told(), []string{screen, arrow, hidden, place}) })

	a.say(link.Msg{T: "cursor", X: 4, Y: 9, W: 9, H: 18, PNG: []byte("beam")})
	a.say(link.Msg{T: "secret"})
	a.until("the changes", func() bool { return slices.Equal(phone.Told(), []string{screen, arrow, hidden, place, beam, shown}) })
	phone.PC.Close() // it was away for a moment
	phone = a.connect(token)
	a.until("only the last ones", func() bool { return slices.Equal(phone.Told(), []string{screen, beam, shown, place}) })

	// What the pointer looked like in this session is nothing for the next one.
	a.expect("session")
	a.say(link.Msg{T: "access", On: false, Round: 2})
	a.expect("session")
	a.say(link.Msg{T: "access", On: true, Round: 3})
	token = a.add(nil, false)
	a.expect("session")
	phone = a.connect(token)
	a.say(link.Msg{T: "secret"}) // comes after everything that was kept
	a.until("nothing old", func() bool { return slices.Equal(phone.Told(), []string{screen, place, shown}) })
}

func TestPointerStaysWhereThePhoneLeftIt(t *testing.T) {
	a := start(t)
	a.say(link.Msg{T: "access", On: true, Round: 1})
	token := a.add(nil, false)
	a.say(link.Msg{T: "pointer", X: 0.25, Y: 0.5}) // when the session begins
	phone := a.connect(token)
	a.until("the first place", func() bool { return slices.Equal(phone.Told(), []string{`{"t":"pointer","x":0.25,"y":0.5}`}) })

	for i, c := range []struct{ text, want string }{
		{`{"t":"move","x":0.75,"y":0.125,"q":1}`, `{"t":"pointer","x":0.75,"y":0.125}`},
		{`{"t":"wheel","x":3,"y":40,"q":2}`, `{"t":"pointer","x":0.75,"y":0.125}`},
		{`{"t":"down","x":0,"y":1,"q":3}`, `{"t":"pointer","y":1}`},
		{`{"t":"up","x":0.5,"y":0,"q":4}`, `{"t":"pointer","x":0.5}`},
		{`{"t":"key","k":53,"q":5}`, `{"t":"pointer","x":0.5}`},
	} {
		phone.Keys.SendText(c.text)
		a.until("acknowledged", func() bool { return slices.Contains(phone.Acks(), uint64(i+1)) })
		phone.PC.Close() // it was away for a moment
		phone = a.connect(token)
		a.until("the place after "+c.text, func() bool { return slices.Equal(phone.Told(), []string{c.want}) })
	}
}

func TestStopCutsVideoAndInput(t *testing.T) {
	a := start(t)
	a.say(link.Msg{T: "access", On: true, Round: 1})
	token := a.add(nil, false)
	a.expect("session")
	phone := a.connect(token)
	phone.Keys.SendText(`{"t":"text","s":"một","q":1}`)
	a.expect("input")
	a.Video(picture(true))
	a.until("the picture arrives", func() bool { return len(phone.Frames()) == 1 })

	a.say(link.Msg{T: "access", On: false, Round: 2})
	a.expect("session")
	phone.Keys.SendText(`{"t":"text","s":"hai","q":2}`)
	a.Video(picture(true))
	a.until("the phone is cut off", phone.Closed.Load)
	time.Sleep(100 * time.Millisecond)
	if n := a.count("input"); n != 0 {
		t.Fatalf("%d actions after the stop", n)
	}
	if n := len(phone.Frames()); n != 1 {
		t.Fatalf("%d pictures after the stop", n-1)
	}
	if status, out := a.post("/api/connect", map[string]string{"token": token, "offer": "x"}); status != 403 || out["error"] != "denied" {
		t.Fatalf("coming back after the stop: %d %v", status, out)
	}
}

func TestExitsWhenMacAppGoesAway(t *testing.T) {
	a := start(t)
	a.say(link.Msg{T: "access", On: true, Round: 1})
	phone := a.connect(a.add(nil, false))
	a.stdin.Close()
	a.until("the phone is cut off", phone.Closed.Load)
	select {
	case err := <-a.done:
		a.done <- err
	case <-time.After(3 * time.Second):
		t.Fatal("still running")
	}
	if c, err := net.Dial("tcp", strings.TrimPrefix(a.url, "http://")); err == nil {
		c.Close()
		t.Fatal("still listening")
	}
}

func TestLogHasNoSecrets(t *testing.T) {
	a := start(t)
	a.name = "Máy của Tèo"
	a.say(link.Msg{T: "access", On: true, Round: 1})
	phone := a.connect(a.add(passkeytest.New(passkey.Site{Origin: origin, ID: "localhost"}), true))
	phone.Keys.SendText(`{"t":"text","s":"mật khẩu của tôi","q":1}`)
	a.expect("input")
	a.post("/api/code", map[string]string{"code": "5551234567", "name": "Tên lạ"})
	a.say(link.Msg{T: "access", On: false, Round: 2})
	a.until("the phone is cut off", phone.Closed.Load)

	log := a.log.String()
	if strings.Count(log, "\n") < 3 {
		t.Fatalf("the log should show what happened, got %q", log)
	}
	a.secret = append(a.secret, "mật khẩu", "5551234567", "Tên lạ", a.name, "candidate", "fingerprint", "127.0.0.1")
	if len(a.secret) < 12 {
		t.Fatalf("the test knows only %d secrets", len(a.secret))
	}
	for _, secret := range a.secret {
		if secret != "" && strings.Contains(log, secret) {
			t.Errorf("the log contains %q:\n%s", secret, log)
		}
	}
}

func TestOnlyListensOnThisMac(t *testing.T) {
	ln, err := net.Listen("tcp4", "0.0.0.0:0")
	if err != nil {
		t.Fatal(err)
	}
	in := strings.NewReader("") // it would end by itself, without an error
	if err := Run(t.Context(), Config{Origin: origin, Listeners: []net.Listener{ln}, Log: io.Discard}, in, io.Discard); err == nil {
		t.Fatal("served the whole network")
	}
}

func TestKnowsTheDevicesOfTheMacApp(t *testing.T) {
	a := start(t)
	d, cookie := device.New("iPad", []byte("key id"), []byte("public key"))
	a.say(link.Msg{T: "devices", Devices: []device.Device{d}})
	a.say(link.Msg{T: "access", On: true, Round: 1})
	a.cookie = "__Host-cayhb=" + cookie
	a.until("the device is greeted", func() bool {
		_, out := a.post("/api/hello", struct{}{})
		return out["state"] == "known" && out["name"] == "iPad"
	})
}

func TestStrangeMessageEndsIt(t *testing.T) {
	for _, m := range []link.Msg{{T: "surprise"}, {T: "devices", Devices: []device.Device{{ID: "a", Name: "no key"}}}} {
		ln, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		var in bytes.Buffer
		link.NewWriter(&in).JSON(m)
		if err := Run(t.Context(), Config{Origin: origin, Listeners: []net.Listener{ln}, Log: io.Discard}, &in, io.Discard); err == nil {
			t.Fatalf("went on with a Mac app it does not understand: %+v", m)
		}
	}
}
