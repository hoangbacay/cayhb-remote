// Package page serves the web page for the phone and the few calls it makes.
package page

import (
	"context"
	"embed"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"path"
	"strings"
	"time"

	"github.com/hoangbacay/cayhb-remote/internal/device"
	"github.com/hoangbacay/cayhb-remote/internal/gate"
	"github.com/hoangbacay/cayhb-remote/internal/limit"
	"github.com/hoangbacay/cayhb-remote/internal/passkey"
)

const (
	cookieName = "__Host-cayhb"
	cookieDays = 400 // the longest browsers accept
	maxBody    = 64 << 10
	waitTime   = 25 * time.Second
)

//go:embed static
var static embed.FS

var kinds = map[string]string{
	".html": "text/html; charset=utf-8",
	".js":   "text/javascript; charset=utf-8",
	".css":  "text/css; charset=utf-8",
	".svg":  "image/svg+xml",
	".png":  "image/png",
}

var headers = map[string]string{
	"Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; " +
		"connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
	"Cache-Control":                "no-store",
	"Cross-Origin-Opener-Policy":   "same-origin",
	"Cross-Origin-Resource-Policy": "same-origin",
	"Permissions-Policy":           "camera=(), microphone=(), geolocation=(), display-capture=()",
	"Referrer-Policy":              "no-referrer",
	"X-Content-Type-Options":       "nosniff",
	"X-Frame-Options":              "DENY",
}

// Connect opens the picture and control connection of a session.
type Connect func(s *gate.Session, offer string) (answer string, err error)

type page struct {
	gate      *gate.Gate
	origin    string
	connect   Connect
	source    func(*http.Request) string
	files     map[string]file
	calls     map[string]http.HandlerFunc
	strangers *limit.Limiter // by address, only for guessing codes
	devices   *limit.Limiter // by remembered device and address, so that nobody else uses it up
}

type file struct {
	kind string
	body []byte
}

// New makes the handler. source names where a request comes from, for limits.
func New(g *gate.Gate, site passkey.Site, connect Connect, source func(*http.Request) string) http.Handler {
	p := &page{
		gate: g, origin: site.Origin, connect: connect, source: source,
		files:     map[string]file{},
		strangers: limit.New(5, 12*time.Second),
		devices:   limit.New(30, 2*time.Second),
	}
	list, err := static.ReadDir("static")
	if err != nil {
		panic(err) // it is part of the program
	}
	for _, entry := range list {
		body, err := static.ReadFile("static/" + entry.Name())
		if err != nil {
			panic(err)
		}
		name := "/" + entry.Name()
		if name == "/index.html" {
			name = "/"
		}
		p.files[name] = file{kinds[path.Ext(entry.Name())], body}
	}
	p.calls = map[string]http.HandlerFunc{
		"/api/hello":   post(p, p.hello),
		"/api/code":    post(p, p.code),
		"/api/wait":    post(p, p.wait),
		"/api/enroll":  post(p, p.enroll),
		"/api/login":   post(p, p.login),
		"/api/connect": post(p, p.open),
		"/api/leave":   post(p, p.leave),
	}
	return p
}

func (p *page) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	for name, value := range headers {
		w.Header().Set(name, value)
	}
	if "http://"+r.Host != p.origin && "https://"+r.Host != p.origin {
		fail(w, gate.ErrDenied) // another name pointing at this Mac
		return
	}
	if call, ok := p.calls[r.URL.Path]; ok {
		call(w, r)
		return
	}
	f, ok := p.files[r.URL.Path]
	switch {
	case !ok:
		reply(w, http.StatusNotFound, problem{"missing"})
	case r.Method != http.MethodGet:
		w.Header().Set("Allow", http.MethodGet)
		reply(w, http.StatusMethodNotAllowed, problem{"method"})
	default:
		w.Header().Set("Content-Type", f.kind)
		w.Write(f.body)
	}
}

type problem struct {
	Error string `json:"error"`
}

var errSlow = errors.New("page: too many tries")

func fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, gate.ErrDenied):
		reply(w, http.StatusForbidden, problem{"denied"})
	case errors.Is(err, gate.ErrOff):
		reply(w, http.StatusForbidden, problem{"off"})
	case errors.Is(err, gate.ErrBusy):
		reply(w, http.StatusConflict, problem{"busy"})
	case errors.Is(err, device.ErrFull):
		reply(w, http.StatusConflict, problem{"full"})
	case errors.Is(err, errSlow):
		reply(w, http.StatusTooManyRequests, problem{"slow"})
	default:
		reply(w, http.StatusInternalServerError, problem{"failed"})
	}
}

func reply(w http.ResponseWriter, status int, out any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(out)
}

// post accepts only JSON sent by our own page.
func post[In any](p *page, do func(http.ResponseWriter, *http.Request, In) (any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		from := r.Header.Get("Sec-Fetch-Site")
		switch {
		case r.Method != http.MethodPost:
			w.Header().Set("Allow", http.MethodPost)
			reply(w, http.StatusMethodNotAllowed, problem{"method"})
			return
		case r.Header.Get("Origin") != p.origin, from != "" && from != "same-origin":
			fail(w, gate.ErrDenied)
			return
		case r.Header.Get("Content-Type") != "application/json":
			reply(w, http.StatusUnsupportedMediaType, problem{"type"})
			return
		}
		var in In
		if err := read(http.MaxBytesReader(w, r.Body, maxBody), &in); err != nil {
			status := http.StatusBadRequest
			if big := (*http.MaxBytesError)(nil); errors.As(err, &big) {
				status = http.StatusRequestEntityTooLarge
			}
			reply(w, status, problem{"format"})
			return
		}
		out, err := do(w, r, in)
		switch {
		case err != nil:
			fail(w, err)
		case out == nil:
			w.WriteHeader(http.StatusNoContent)
		default:
			reply(w, http.StatusOK, out)
		}
	}
}

func read(from io.Reader, into any) error {
	d := json.NewDecoder(from)
	d.DisallowUnknownFields()
	if err := d.Decode(into); err != nil {
		return err
	}
	if _, err := d.Token(); err != io.EOF {
		return errors.Join(errors.New("page: more than one message"), err)
	}
	return nil
}

// known finds the remembered device behind a request.
func (p *page) known(r *http.Request) (d device.Device, cookie string, err error) {
	c, err := r.Cookie(cookieName)
	if err != nil {
		return d, "", gate.ErrDenied
	}
	d, ok := p.gate.Known(c.Value)
	switch {
	case !ok:
		return d, "", gate.ErrDenied
	case !p.devices.Allow(d.ID + " " + p.source(r)):
		return d, "", errSlow
	}
	return d, c.Value, nil
}

func setCookie(w http.ResponseWriter, value string) {
	http.SetCookie(w, &http.Cookie{
		Name: cookieName, Value: value, Path: "/", MaxAge: cookieDays * 24 * 3600,
		Secure: true, HttpOnly: true, SameSite: http.SameSiteStrictMode,
	})
}

type greeting struct {
	State     string        `json:"state"` // stranger, off or known
	Name      string        `json:"name,omitempty"`
	Challenge passkey.Bytes `json:"challenge,omitempty"`
	Key       passkey.Bytes `json:"key,omitempty"`
}

func (p *page) hello(_ http.ResponseWriter, r *http.Request, _ struct{}) (any, error) {
	d, _, err := p.known(r)
	if errors.Is(err, gate.ErrDenied) {
		return greeting{State: "stranger"}, nil
	} else if err != nil {
		return nil, err
	}
	challenge, err := p.gate.Challenge(d)
	if errors.Is(err, gate.ErrOff) {
		return greeting{State: "off", Name: d.Name}, nil
	} else if err != nil {
		return nil, err
	}
	return greeting{"known", d.Name, challenge, d.KeyID}, nil
}

func (p *page) code(_ http.ResponseWriter, r *http.Request, in struct {
	Code string `json:"code"`
	Name string `json:"name"`
}) (any, error) {
	if !p.strangers.Allow(p.source(r)) {
		return nil, errSlow
	}
	ticket, digits, err := p.gate.Enter(strings.TrimSpace(in.Code), in.Name)
	return struct {
		Ticket string `json:"ticket"`
		Digits string `json:"digits"`
	}{ticket, digits}, err
}

func (p *page) wait(_ http.ResponseWriter, r *http.Request, in struct {
	Ticket string `json:"ticket"`
}) (any, error) {
	ctx, cancel := context.WithTimeout(r.Context(), waitTime)
	defer cancel()
	return p.gate.Wait(ctx, in.Ticket), nil
}

type entry struct {
	Token string `json:"token"`
}

func (p *page) enroll(w http.ResponseWriter, r *http.Request, in struct {
	Ticket string `json:"ticket"`
	passkey.Registration
}) (any, error) {
	token, cookie, err := p.gate.Enroll(r.Context(), in.Ticket, in.Registration)
	if err != nil {
		return nil, err
	}
	setCookie(w, cookie)
	return entry{token}, nil
}

func (p *page) login(w http.ResponseWriter, r *http.Request, in passkey.Assertion) (any, error) {
	d, cookie, err := p.known(r)
	if err != nil {
		return nil, err
	}
	token, err := p.gate.Login(d, in)
	if err != nil {
		return nil, err
	}
	setCookie(w, cookie)
	return entry{token}, nil
}

func (p *page) open(_ http.ResponseWriter, _ *http.Request, in struct {
	Token string `json:"token"`
	Offer string `json:"offer"`
}) (any, error) {
	s, err := p.gate.Find(in.Token)
	if err != nil {
		return nil, err
	}
	answer, err := p.connect(s, in.Offer)
	return struct {
		Answer string `json:"answer"`
	}{answer}, err
}

func (p *page) leave(_ http.ResponseWriter, _ *http.Request, in entry) (any, error) {
	p.gate.Leave(in.Token)
	return nil, nil
}
