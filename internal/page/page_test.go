package page

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/hoangbacay/cayhb-remote/internal/device"
	"github.com/hoangbacay/cayhb-remote/internal/gate"
	"github.com/hoangbacay/cayhb-remote/internal/limit"
	"github.com/hoangbacay/cayhb-remote/internal/passkey"
	"github.com/hoangbacay/cayhb-remote/internal/passkey/passkeytest"
)

var site = passkey.Site{Origin: "http://localhost:8787", ID: "localhost"}

type mac struct {
	mu   sync.Mutex
	ask  string
	gate *gate.Gate
	list []device.Device
	full bool // it does not remember any more devices
}

func (m *mac) Ask(id, _ string)                                        { m.mu.Lock(); m.ask = id; m.mu.Unlock() }
func (m *mac) Close(string, bool)                                      {}
func (m *mac) Session(uint64, bool, device.Device, *passkey.Assertion) {}
func (m *mac) Key(id string, d device.Device) {
	go func() {
		if !m.full {
			m.list = append(m.list, d)
			m.gate.Devices(m.list)
		}
		m.gate.Kept(id, !m.full)
	}()
}

type world struct {
	*testing.T
	http.Handler
	gate *gate.Gate
	mac  *mac
	from string // address requests come from

	round, asked uint64
}

// access is the switch on the Mac.
func (w *world) access(round uint64) {
	w.round = round
	w.gate.Access(true, round, w.question())
}

// question is what the Mac app asks the keys next.
func (w *world) question() []byte {
	w.asked++
	return fmt.Appendf(nil, "question %d", w.asked)
}

func open(t *testing.T) *world {
	t.Helper()
	w := &world{T: t, mac: &mac{}, from: "203.0.113.9:4000"}
	w.gate = gate.New(site, w.mac)
	w.mac.gate = w.gate
	connect := func(_ *gate.Session, offer string) (string, error) { return "answer to " + offer, nil }
	w.Handler = New(w.gate, site, connect, func(r *http.Request) string { return limit.Source(r.RemoteAddr) })
	return w
}

func (w *world) send(method, path, body string, edits ...func(*http.Request)) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, site.Origin+path, strings.NewReader(body))
	r.RemoteAddr = w.from
	if method == http.MethodPost {
		r.Header.Set("Origin", site.Origin)
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("Sec-Fetch-Site", "same-origin")
	}
	for _, edit := range edits {
		edit(r)
	}
	out := httptest.NewRecorder()
	w.ServeHTTP(out, r)
	return out
}

// call posts a message and reads the answer.
func (w *world) call(path string, in any, edits ...func(*http.Request)) (status int, out map[string]any, header http.Header) {
	w.Helper()
	body, err := json.Marshal(in)
	if err != nil {
		w.Fatal(err)
	}
	r := w.send("POST", path, string(body), edits...)
	if r.Body.Len() > 0 {
		if err := json.Unmarshal(r.Body.Bytes(), &out); err != nil {
			w.Fatalf("%s answered %q", path, r.Body)
		}
	}
	return r.Code, out, r.Header()
}

func header(name, value string) func(*http.Request) {
	return func(r *http.Request) {
		if value == "" {
			r.Header.Del(name)
		} else {
			r.Header.Set(name, value)
		}
	}
}

func bytes(w *world, v any) []byte {
	w.Helper()
	var b passkey.Bytes
	text, _ := json.Marshal(v)
	if err := json.Unmarshal(text, &b); err != nil {
		w.Fatalf("not bytes: %v", v)
	}
	return b
}

// enroll adds a phone the way a person does.
func (w *world) enroll(phone *passkeytest.Phone) (status int, out map[string]any, h http.Header) {
	w.Helper()
	code, _, err := w.gate.OpenPairing()
	if err != nil {
		w.Fatal(err)
	}
	_, in, _ := w.call("/api/code", map[string]string{"code": code, "name": "iPhone"})
	ticket, digits := in["ticket"], in["digits"].(string)
	if err := w.gate.Answer(w.mac.ask, digits, true, true); err != nil {
		w.Fatal(err)
	}
	_, reply, _ := w.call("/api/wait", map[string]any{"ticket": ticket})
	made := phone.Register(bytes(w, reply["challenge"]))
	return w.call("/api/enroll", struct {
		Ticket any `json:"ticket"`
		passkey.Registration
	}{ticket, made})
}

// remember returns the cookie of a phone that was added.
func (w *world) remember(phone *passkeytest.Phone) (cookie string, h http.Header) {
	w.Helper()
	status, out, h := w.enroll(phone)
	if status != 200 || out["token"] == nil {
		w.Fatalf("enroll: %d %v", status, out)
	}
	w.gate.Leave(out["token"].(string))
	line := h.Get("Set-Cookie")
	return line[:strings.Index(line, ";")], h
}

func TestNoCookieWhenTheMacDoesNotRemember(t *testing.T) {
	w := open(t)
	w.access(1)
	w.mac.full = true
	status, out, h := w.enroll(passkeytest.New(site))
	if status != 500 || out["error"] != "failed" || out["token"] != nil || h.Get("Set-Cookie") != "" {
		t.Fatalf("got %d %v %q", status, out, h.Get("Set-Cookie"))
	}
}

func (w *world) login(phone *passkeytest.Phone, cookie string) (status int, out map[string]any, h http.Header) {
	w.Helper()
	w.gate.Renew(w.round, w.question())
	status, out, h = w.call("/api/hello", struct{}{}, header("Cookie", cookie))
	if out["state"] != "known" {
		return
	}
	return w.call("/api/login", phone.Sign(bytes(w, out["challenge"])), header("Cookie", cookie))
}

func TestRefusesWrongHost(t *testing.T) {
	w := open(t)
	for _, host := range []string{"evil.example", "localhost", "127.0.0.1:8787", "localhost:8787.evil.example", ""} {
		edit := func(r *http.Request) { r.Host = host }
		for _, r := range []*httptest.ResponseRecorder{w.send("GET", "/", "", edit), w.send("POST", "/api/hello", "{}", edit)} {
			if r.Code != http.StatusForbidden || strings.Contains(r.Body.String(), "html") {
				t.Errorf("host %q: %d %q", host, r.Code, r.Body)
			}
		}
	}
}

func TestRefusesWrongOrigin(t *testing.T) {
	w := open(t)
	if r := w.send("POST", "/api/hello", "{}"); r.Code != 200 {
		t.Fatalf("own page refused: %d", r.Code)
	}
	for name, edit := range map[string]func(*http.Request){
		"none":       header("Origin", ""),
		"null":       header("Origin", "null"),
		"other site": header("Origin", "https://evil.example"),
		"other port": header("Origin", "http://localhost:9999"),
		"cross-site": header("Sec-Fetch-Site", "cross-site"),
		"same-site":  header("Sec-Fetch-Site", "same-site"),
	} {
		if r := w.send("POST", "/api/hello", "{}", edit); r.Code != http.StatusForbidden {
			t.Errorf("%s: %d", name, r.Code)
		}
	}
}

func TestRefusesNonJSON(t *testing.T) {
	w := open(t)
	for _, kind := range []string{"", "text/plain", "application/x-www-form-urlencoded", "application/jsonx"} {
		if r := w.send("POST", "/api/hello", "{}", header("Content-Type", kind)); r.Code != http.StatusUnsupportedMediaType {
			t.Errorf("type %q: %d", kind, r.Code)
		}
	}
	for _, body := range []string{"", "hello", "[]", `{"code":1}`, `{"code":"1","name":"a","more":1}`, `{"code":"1","name":"a"}{}`} {
		if r := w.send("POST", "/api/code", body); r.Code != http.StatusBadRequest {
			t.Errorf("body %q: %d", body, r.Code)
		}
	}
}

func TestRefusesBigBody(t *testing.T) {
	w := open(t)
	big := `{"token":"","offer":"` + strings.Repeat("a", 64<<10) + `"}`
	if r := w.send("POST", "/api/connect", big); r.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("got %d", r.Code)
	}
}

func TestSecurityHeaders(t *testing.T) {
	w := open(t)
	for _, r := range []*httptest.ResponseRecorder{w.send("GET", "/", ""), w.send("POST", "/api/hello", "{}"), w.send("GET", "/nothing", "")} {
		csp := r.Header().Get("Content-Security-Policy")
		for _, need := range []string{"default-src 'none'", "script-src 'self'", "frame-ancestors 'none'", "base-uri 'none'", "form-action 'none'"} {
			if !strings.Contains(csp, need) {
				t.Errorf("policy %q lacks %q", csp, need)
			}
		}
		if strings.Contains(csp, "unsafe") || strings.Contains(csp, "*") {
			t.Errorf("policy %q is too open", csp)
		}
		for name, want := range map[string]string{
			"Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer",
			"X-Frame-Options": "DENY", "Cross-Origin-Resource-Policy": "same-origin", "Cross-Origin-Opener-Policy": "same-origin",
		} {
			if got := r.Header().Get(name); got != want {
				t.Errorf("%s: %q", name, got)
			}
		}
	}
}

func TestOnlyKnownFiles(t *testing.T) {
	w := open(t)
	if r := w.send("GET", "/", ""); r.Code != 200 || !strings.HasPrefix(r.Header().Get("Content-Type"), "text/html") {
		t.Fatalf("page: %d %s", r.Code, r.Header().Get("Content-Type"))
	}
	if r := w.send("GET", "/app.js", ""); r.Code != 200 || !strings.HasPrefix(r.Header().Get("Content-Type"), "text/javascript") {
		t.Fatalf("script: %d %s", r.Code, r.Header().Get("Content-Type"))
	}
	for _, path := range []string{"/static/", "/static/app.js", "/page.go", "/%2e%2e/page.go", "/..%2fpage.go", "//app.js", "/devices.json", "/api", "/api/", "/api/nothing"} {
		if r := w.send("GET", path, ""); r.Code != http.StatusNotFound {
			t.Errorf("GET %s: %d", path, r.Code)
		}
	}
	for _, try := range [][2]string{{"GET", "/api/hello"}, {"PUT", "/api/hello"}, {"POST", "/"}, {"DELETE", "/app.js"}} {
		if r := w.send(try[0], try[1], "{}", header("Origin", site.Origin), header("Content-Type", "application/json")); r.Code != http.StatusMethodNotAllowed {
			t.Errorf("%v: %d", try, r.Code)
		}
	}
}

func TestStrangerLearnsNothing(t *testing.T) {
	w := open(t)
	n := 0
	probe := func() string {
		var all []string
		for _, try := range []struct {
			path string
			in   any
		}{
			{"/api/hello", struct{}{}},
			{"/api/code", map[string]string{"code": "0000000000", "name": "x"}},
			{"/api/wait", map[string]string{"ticket": "x"}},
			{"/api/enroll", map[string]string{"ticket": "x", "clientData": "", "authData": ""}},
			{"/api/login", map[string]string{"keyId": "", "clientData": "", "authData": "", "signature": ""}},
			{"/api/connect", map[string]string{"token": "x", "offer": "x"}},
			{"/api/leave", map[string]string{"token": "x"}},
		} {
			n++
			w.from = "[2001:db8:" + string(rune('a'+n%6)) + "::1]:1" // not about the limit here
			body, _ := json.Marshal(try.in)
			r := w.send("POST", try.path, string(body), header("Cookie", "__Host-cayhb=guess"))
			all = append(all, try.path+" "+r.Result().Status+" "+r.Body.String())
		}
		return strings.Join(all, "\n")
	}
	off := probe()
	w.access(1)
	on := probe()
	w.gate.OpenPairing()
	adding := probe()
	if off != on || on != adding {
		t.Fatalf("a stranger can tell the difference:\noff\n%s\non\n%s\nadding\n%s", off, on, adding)
	}
	for _, secret := range []string{"iPhone", "off", "busy"} {
		if strings.Contains(adding, secret) {
			t.Fatalf("a stranger is told %q:\n%s", secret, adding)
		}
	}
}

func TestStrangerCannotLockOutOwner(t *testing.T) {
	w := open(t)
	w.access(1)
	phone := passkeytest.New(site)
	cookie, _ := w.remember(phone)

	w.from = "198.51.100.7:1"
	var last int
	for range 30 {
		last, _, _ = w.call("/api/code", map[string]string{"code": "1234567890", "name": "x"})
		w.call("/api/login", phone.Sign([]byte("x")), header("Cookie", "__Host-cayhb=guess"))
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("30 guesses in a row ended with %d", last)
	}
	// Behind the same address (a shared mobile network) the owner's phone still gets in.
	if status, out, _ := w.login(phone, cookie); status != 200 || out["token"] == nil {
		t.Fatalf("the owner is locked out: %d %v", status, out)
	}
	w.from = "192.0.2.1:1"
	if status, out, _ := w.call("/api/code", map[string]string{"code": "1234567890", "name": "x"}); status != 403 || out["error"] != "denied" {
		t.Fatalf("another address: %d %v", status, out)
	}
}

func TestKnownDeviceHasItsOwnLimit(t *testing.T) {
	w := open(t)
	w.access(1)
	phone := passkeytest.New(site)
	cookie, _ := w.remember(phone)
	var last int
	for range 100 {
		last, _, _ = w.call("/api/hello", struct{}{}, header("Cookie", cookie))
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("100 calls in a row ended with %d", last)
	}
	if status, out, _ := w.call("/api/hello", struct{}{}); status != 200 || out["state"] != "stranger" {
		t.Fatalf("others are held up too: %d %v", status, out)
	}
}

// Somebody has a copy of the cookie, but not the key. That must not keep the owner out.
func TestAStolenCookieDoesNotKeepTheOwnerOut(t *testing.T) {
	w := open(t)
	w.access(1)
	phone := passkeytest.New(site)
	cookie, _ := w.remember(phone)
	owner, thief := w.from, "198.51.100.7:1"

	_, out, _ := w.call("/api/hello", struct{}{}, header("Cookie", cookie))
	w.from = thief
	for range 100 {
		w.call("/api/hello", struct{}{}, header("Cookie", cookie))
		w.call("/api/login", passkeytest.New(site).Sign(bytes(w, out["challenge"])), header("Cookie", cookie))
	}
	w.from = owner
	if status, got, _ := w.call("/api/login", phone.Sign(bytes(w, out["challenge"])), header("Cookie", cookie)); status != 200 {
		t.Fatalf("Face ID of the owner: %d %v", status, got)
	}
	if status, got, _ := w.login(phone, cookie); status != 200 {
		t.Fatalf("the owner once more: %d %v", status, got)
	}
}

func TestCookieFlags(t *testing.T) {
	w := open(t)
	w.access(1)
	phone := passkeytest.New(site)
	cookie, made := w.remember(phone)
	status, _, renewed := w.login(phone, cookie)
	if status != 200 {
		t.Fatalf("login: %d", status)
	}
	for _, h := range []http.Header{made, renewed} {
		line := h.Get("Set-Cookie")
		if !strings.HasPrefix(line, cookie+";") {
			t.Fatalf("cookie changed: %q", line)
		}
		c, err := http.ParseSetCookie(line)
		if err != nil {
			t.Fatal(err)
		}
		if c.Name != "__Host-cayhb" || c.Path != "/" || c.Domain != "" || !c.HttpOnly || !c.Secure ||
			c.SameSite != http.SameSiteStrictMode || c.MaxAge != 400*24*3600 {
			t.Fatalf("got %q", line)
		}
	}
}

func TestComingBack(t *testing.T) {
	w := open(t)
	w.access(1)
	phone := passkeytest.New(site)
	cookie, _ := w.remember(phone)

	w.gate.Access(false, 0, nil)
	if status, out, _ := w.call("/api/hello", struct{}{}, header("Cookie", cookie)); status != 200 || out["state"] != "off" || out["name"] != "iPhone" {
		t.Fatalf("switched off: %d %v", status, out)
	}
	w.access(2)
	status, out, _ := w.login(phone, cookie)
	if status != 200 {
		t.Fatalf("login: %d %v", status, out)
	}
	token := out["token"]
	if status, out, _ := w.call("/api/connect", map[string]any{"token": token, "offer": "O"}); status != 200 || out["answer"] != "answer to O" {
		t.Fatalf("connect: %d %v", status, out)
	}
	// Without the cookie the key alone is worth nothing: another device may share the Apple account.
	if status, _, _ := w.call("/api/login", phone.Sign([]byte("x"))); status != 403 {
		t.Fatalf("key without cookie: %d", status)
	}
	if status, _, _ := w.call("/api/leave", map[string]any{"token": token}); status != 204 {
		t.Fatalf("leave: %d", status)
	}
	if status, _, _ := w.call("/api/connect", map[string]any{"token": token, "offer": "O"}); status != 403 {
		t.Fatalf("connect after leaving: %d", status)
	}
}

// A PC whose Windows Hello knows only RSA. Its key is larger, also in the list of devices.
func TestComingBackWithWindowsHello(t *testing.T) {
	w := open(t)
	w.access(1)
	pc := passkeytest.NewRSA(site)
	cookie, _ := w.remember(pc)
	if status, out, _ := w.login(pc, cookie); status != 200 || out["token"] == nil {
		t.Fatalf("login: %d %v", status, out)
	}
	thief := passkeytest.NewRSA(site)
	thief.ID = pc.ID
	if status, out, _ := w.login(thief, cookie); status == 200 {
		t.Fatalf("somebody else's key came in: %v", out)
	}
}

func TestBusyWithAnotherDevice(t *testing.T) {
	w := open(t)
	w.access(1)
	first, second := passkeytest.New(site), passkeytest.New(site)
	a, _ := w.remember(first)
	b, _ := w.remember(second)
	if status, _, _ := w.login(first, a); status != 200 {
		t.Fatalf("first: %d", status)
	}
	if status, out, _ := w.login(second, b); status != 409 || out["error"] != "busy" {
		t.Fatalf("second: %d %v", status, out)
	}
}

func TestWaitEndsWhenThePhoneLeaves(t *testing.T) {
	w := open(t)
	w.access(1)
	code, _, _ := w.gate.OpenPairing()
	_, in, _ := w.call("/api/code", map[string]string{"code": code, "name": "x"})
	begin := time.Now()
	server := httptest.NewUnstartedServer(w.Handler)
	server.Start()
	defer server.Close()
	client := &http.Client{Timeout: 100 * time.Millisecond}
	r, _ := http.NewRequest("POST", server.URL+"/api/wait", strings.NewReader(`{"ticket":"`+in["ticket"].(string)+`"}`))
	r.Host = "localhost:8787"
	r.Header.Set("Origin", site.Origin)
	r.Header.Set("Content-Type", "application/json")
	if _, err := client.Do(r); err == nil {
		t.Fatal("answered before the owner did")
	}
	server.Close() // waits for running requests
	if took := time.Since(begin); took > 2*time.Second {
		t.Fatalf("the request stayed for %v", took)
	}
}
