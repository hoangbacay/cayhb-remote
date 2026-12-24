package passkey

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"testing"
)

var site = Site{Origin: "https://mac.example.ts.net", ID: "mac.example.ts.net"}

// phone plays the iPhone's key store.
type phone struct {
	key *ecdsa.PrivateKey
	id  []byte
}

func newPhone(t *testing.T) phone {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return phone{key, []byte("credential-0123456789")}
}

// answer is what the phone signs over, open to edits by the tests.
type answer struct {
	client map[string]any
	rp     string
	flags  byte
	extra  []byte
	cose   []byte
}

func (p phone) answer(kind string, challenge []byte, edit func(*answer)) (client, auth []byte) {
	a := answer{
		client: map[string]any{
			"type": kind, "challenge": base64.RawURLEncoding.EncodeToString(challenge),
			"origin": site.Origin, "crossOrigin": false, "khác": "trình duyệt có thể thêm trường",
		},
		rp:    site.ID,
		flags: 0x05,
	}
	if kind == "webauthn.create" {
		a.flags |= 0x40
		pub, _ := p.key.PublicKey.Bytes()
		a.cose = append([]byte{0xa5, 1, 2, 3, 0x26, 0x20, 1, 0x21, 0x58, 0x20}, pub[1:33]...)
		a.cose = append(append(a.cose, 0x22, 0x58, 0x20), pub[33:]...)
	}
	if edit != nil {
		edit(&a)
	}
	client, _ = json.Marshal(a.client)
	rp := sha256.Sum256([]byte(a.rp))
	auth = append(append(rp[:], a.flags), 0, 0, 0, 0)
	if a.cose != nil {
		auth = append(auth, make([]byte, 16)...)
		auth = binary.BigEndian.AppendUint16(auth, uint16(len(p.id)))
		auth = append(append(auth, p.id...), a.cose...)
	}
	return client, append(auth, a.extra...)
}

func (p phone) register(challenge []byte, edit func(*answer)) Registration {
	client, auth := p.answer("webauthn.create", challenge, edit)
	return Registration{ClientData: client, AuthData: auth}
}

func (p phone) sign(challenge []byte, edit func(*answer)) Assertion {
	client, auth := p.answer("webauthn.get", challenge, edit)
	hash := sha256.Sum256(client)
	digest := sha256.Sum256(append(bytes.Clone(auth), hash[:]...))
	sig, _ := ecdsa.SignASN1(rand.Reader, p.key, digest[:])
	return Assertion{KeyID: p.id, ClientData: client, AuthData: auth, Signature: sig}
}

func TestRegisterThenVerify(t *testing.T) {
	p, challenge := newPhone(t), []byte("0123456789abcdef0123456789abcdef")
	keyID, key, err := site.Register(p.register(challenge, nil), challenge)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(keyID, p.id) {
		t.Fatalf("key ID: got %q", keyID)
	}
	next := []byte("another challenge of 32 bytes...")
	if err := site.Verify(p.sign(next, nil), next, keyID, key); err != nil {
		t.Fatal(err)
	}
}

// Edits that make both a registration and a sign-in unacceptable.
var badAnswers = map[string]func(*answer){
	"wrong type":             func(a *answer) { a.client["type"] = "payment.get" },
	"other challenge":        func(a *answer) { a.client["challenge"] = base64.RawURLEncoding.EncodeToString([]byte("x")) },
	"no challenge":           func(a *answer) { delete(a.client, "challenge") },
	"other origin":           func(a *answer) { a.client["origin"] = "https://evil.example" },
	"plain http origin":      func(a *answer) { a.client["origin"] = "http://mac.example.ts.net" },
	"inside another site":    func(a *answer) { a.client["crossOrigin"] = true },
	"top origin present":     func(a *answer) { a.client["topOrigin"] = "https://evil.example" },
	"other relying party":    func(a *answer) { a.rp = "example.ts.net" },
	"nobody present":         func(a *answer) { a.flags &^= 0x01 },
	"no face or passcode":    func(a *answer) { a.flags &^= 0x04 },
	"unexplained extra data": func(a *answer) { a.extra = []byte{1} },
}

func TestRegisterRefuses(t *testing.T) {
	p, challenge := newPhone(t), []byte("0123456789abcdef0123456789abcdef")
	bad := map[string]Registration{"empty": {}}
	for name, edit := range badAnswers {
		bad[name] = p.register(challenge, edit)
	}
	bad["sign-in answer"] = Registration(func() Registration {
		a := p.sign(challenge, nil)
		return Registration{ClientData: a.ClientData, AuthData: a.AuthData}
	}())
	bad["no key inside"] = p.register(challenge, func(a *answer) { a.cose = nil })
	bad["flag without key"] = p.register(challenge, func(a *answer) { a.flags &^= 0x40 })
	bad["RSA key"] = p.register(challenge, func(a *answer) { a.cose[4] = 0x39 })
	bad["key cut short"] = p.register(challenge, func(a *answer) { a.cose = a.cose[:len(a.cose)-1] })
	bad["point not on the curve"] = p.register(challenge, func(a *answer) { a.cose[len(a.cose)-1] ^= 1 })
	for name, r := range bad {
		if _, _, err := site.Register(r, challenge); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
	good := p.register(challenge, nil)
	for n := range len(good.AuthData) {
		if _, _, err := site.Register(Registration{good.ClientData, good.AuthData[:n]}, challenge); err == nil {
			t.Fatalf("accepted authenticator data cut to %d bytes", n)
		}
	}
}

func TestVerifyRefuses(t *testing.T) {
	p, challenge := newPhone(t), []byte("0123456789abcdef0123456789abcdef")
	keyID, key, err := site.Register(p.register(challenge, nil), challenge)
	if err != nil {
		t.Fatal(err)
	}
	bad := map[string]Assertion{"empty": {}}
	for name, edit := range badAnswers {
		bad[name] = p.sign(challenge, edit)
	}
	other := newPhone(t)
	bad["another phone's key"] = other.sign(challenge, nil)
	wrongID := p.sign(challenge, nil)
	wrongID.KeyID = []byte("someone else")
	bad["another key ID"] = wrongID
	flipped := p.sign(challenge, nil)
	flipped.Signature[len(flipped.Signature)-1] ^= 1
	bad["signature changed"] = flipped
	unsigned := p.sign(challenge, nil)
	unsigned.Signature = nil
	bad["no signature"] = unsigned
	mixed := p.sign(challenge, nil)
	mixed.AuthData = bytes.Clone(mixed.AuthData)
	mixed.AuthData[36] ^= 1
	bad["signed data changed"] = mixed
	for name, a := range bad {
		if err := site.Verify(a, challenge, keyID, key); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
	if err := site.Verify(p.sign(nil, nil), nil, keyID, key); err == nil {
		t.Error("an empty challenge must never pass")
	}
	if err := site.Verify(p.sign(challenge, nil), challenge, keyID, key[:64]); err == nil {
		t.Error("a damaged stored key must never pass")
	}
}

func TestBytesInJSON(t *testing.T) {
	var a Assertion
	in := `{"keyId":"AQI","clientData":"e30","authData":"_-8","signature":""}`
	if err := json.Unmarshal([]byte(in), &a); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(a.KeyID, []byte{1, 2}) || string(a.ClientData) != "{}" || !bytes.Equal(a.AuthData, []byte{0xff, 0xef}) {
		t.Fatalf("got %+v", a)
	}
	if out, err := json.Marshal(Bytes{0xff, 0xef}); err != nil || string(out) != `"_-8"` {
		t.Fatalf("got %s, %v", out, err)
	}
	for _, bad := range []string{`"AQI="`, `"+/8"`, `"A"`, `5`} {
		if err := json.Unmarshal([]byte(bad), new(Bytes)); err == nil {
			t.Errorf("%s: accepted", bad)
		}
	}
}
