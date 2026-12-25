package passkey_test

import (
	"bytes"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"slices"
	"testing"

	"github.com/hoangbacay/cayhb-remote/internal/passkey"
	"github.com/hoangbacay/cayhb-remote/internal/passkey/passkeytest"
)

var site = passkey.Site{Origin: "https://mac.example.ts.net", ID: "mac.example.ts.net"}

// Every test of answers runs with the key of an iPhone and with one that only old Windows Hello makes.
var kinds = map[string]func(passkey.Site) *passkeytest.Phone{"ES256": passkeytest.New, "RS256": passkeytest.NewRSA}

func each(t *testing.T, test func(*testing.T, *passkeytest.Phone)) {
	for name, make := range kinds {
		t.Run(name, func(t *testing.T) { test(t, make(site)) })
	}
}

func TestRegisterThenVerify(t *testing.T) { each(t, registerThenVerify) }

func registerThenVerify(t *testing.T, p *passkeytest.Phone) {
	challenge := []byte("0123456789abcdef0123456789abcdef")
	keyID, key, err := site.Register(p.Register(challenge), challenge)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(keyID, p.ID) {
		t.Fatalf("key ID: got %q", keyID)
	}
	next := []byte("another challenge of 32 bytes...")
	if err := site.Verify(p.Sign(next), next, keyID, key); err != nil {
		t.Fatal(err)
	}
}

// Edits that make both a registration and a sign-in unacceptable.
var badAnswers = map[string]func(*passkeytest.Answer){
	"wrong type":             func(a *passkeytest.Answer) { a.Client["type"] = "payment.get" },
	"other challenge":        func(a *passkeytest.Answer) { a.Client["challenge"] = base64.RawURLEncoding.EncodeToString([]byte("x")) },
	"no challenge":           func(a *passkeytest.Answer) { delete(a.Client, "challenge") },
	"other origin":           func(a *passkeytest.Answer) { a.Client["origin"] = "https://evil.example" },
	"plain http origin":      func(a *passkeytest.Answer) { a.Client["origin"] = "http://mac.example.ts.net" },
	"inside another site":    func(a *passkeytest.Answer) { a.Client["crossOrigin"] = true },
	"top origin present":     func(a *passkeytest.Answer) { a.Client["topOrigin"] = "https://evil.example" },
	"other relying party":    func(a *passkeytest.Answer) { a.RP = "example.ts.net" },
	"nobody present":         func(a *passkeytest.Answer) { a.Flags &^= 0x01 },
	"no face or passcode":    func(a *passkeytest.Answer) { a.Flags &^= 0x04 },
	"unexplained extra data": func(a *passkeytest.Answer) { a.Extra = []byte{1} },
}

func TestRegisterRefuses(t *testing.T) { each(t, registerRefuses) }

func registerRefuses(t *testing.T, p *passkeytest.Phone) {
	challenge := []byte("0123456789abcdef0123456789abcdef")
	bad := map[string]passkey.Registration{"empty": {}}
	for name, edit := range badAnswers {
		bad[name] = p.Register(challenge, edit)
	}
	bad["sign-in answer"] = passkey.Registration(func() passkey.Registration {
		a := p.Sign(challenge)
		return passkey.Registration{ClientData: a.ClientData, AuthData: a.AuthData}
	}())
	bad["no key inside"] = p.Register(challenge, func(a *passkeytest.Answer) { a.COSE = nil })
	bad["flag without key"] = p.Register(challenge, func(a *passkeytest.Answer) { a.Flags &^= 0x40 })
	bad["another algorithm"] = p.Register(challenge, func(a *passkeytest.Answer) { a.COSE[4] ^= 1 })
	bad["key cut short"] = p.Register(challenge, func(a *passkeytest.Answer) { a.COSE = a.COSE[:len(a.COSE)-1] })
	bad["point not on the curve, or another exponent"] = p.Register(challenge, func(a *passkeytest.Answer) { a.COSE[len(a.COSE)-1] ^= 1 })
	for name, r := range bad {
		if _, _, err := site.Register(r, challenge); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
	good := p.Register(challenge)
	for n := range len(good.AuthData) {
		if _, _, err := site.Register(passkey.Registration{good.ClientData, good.AuthData[:n]}, challenge); err == nil {
			t.Fatalf("accepted authenticator data cut to %d bytes", n)
		}
	}
}

// The number that an RSA key stands on has 2048 bits, no fewer, and is odd.
func TestRegisterRefusesWeakRSA(t *testing.T) {
	p, challenge := passkeytest.NewRSA(site), []byte("0123456789abcdef0123456789abcdef")
	const first = 11 // byte of the number
	for name, edit := range map[string]func(*passkeytest.Answer){
		"2047 bits": func(a *passkeytest.Answer) { a.COSE[first] &= 0x7f },
		"even":      func(a *passkeytest.Answer) { a.COSE[first+255] &^= 1 },
		"1024 bits": func(a *passkeytest.Answer) {
			a.COSE = slices.Concat(a.COSE[:first-2], []byte{0, 0x80}, a.COSE[first+128:])
		},
		"exponent 3": func(a *passkeytest.Answer) { a.COSE = append(a.COSE[:first+256], 0x21, 0x41, 3) },
	} {
		if _, _, err := site.Register(p.Register(challenge, edit), challenge); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

// Another way to sign with the same RSA key is not the one that was agreed on.
func TestVerifyRefusesOtherRSASignatures(t *testing.T) {
	p, challenge := passkeytest.NewRSA(site), []byte("0123456789abcdef0123456789abcdef")
	keyID, key, err := site.Register(p.Register(challenge), challenge)
	if err != nil {
		t.Fatal(err)
	}
	client := sha256.Sum256(p.Sign(challenge).ClientData)
	for name, options := range map[string]crypto.SignerOpts{
		"PSS": &rsa.PSSOptions{SaltLength: rsa.PSSSaltLengthEqualsHash, Hash: crypto.SHA256}, "no hash named": crypto.Hash(0),
	} {
		a := p.Sign(challenge)
		digest := sha256.Sum256(append(bytes.Clone(a.AuthData), client[:]...))
		if a.Signature, err = p.Key.Sign(rand.Reader, digest[:], options); err != nil {
			t.Fatal(err)
		}
		if err := site.Verify(a, challenge, keyID, key); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestVerifyRefuses(t *testing.T) { each(t, verifyRefuses) }

func verifyRefuses(t *testing.T, p *passkeytest.Phone) {
	challenge := []byte("0123456789abcdef0123456789abcdef")
	keyID, key, err := site.Register(p.Register(challenge), challenge)
	if err != nil {
		t.Fatal(err)
	}
	bad := map[string]passkey.Assertion{"empty": {}}
	for name, edit := range badAnswers {
		bad[name] = p.Sign(challenge, edit)
	}
	for name, make := range kinds {
		other := make(site)
		other.ID = p.ID
		bad["another device's key, "+name] = other.Sign(challenge)
	}
	wrongID := p.Sign(challenge)
	wrongID.KeyID = []byte("someone else")
	bad["another key ID"] = wrongID
	flipped := p.Sign(challenge)
	flipped.Signature[len(flipped.Signature)-1] ^= 1
	bad["signature changed"] = flipped
	unsigned := p.Sign(challenge)
	unsigned.Signature = nil
	bad["no signature"] = unsigned
	mixed := p.Sign(challenge)
	mixed.AuthData = bytes.Clone(mixed.AuthData)
	mixed.AuthData[36] ^= 1
	bad["signed data changed"] = mixed
	for name, a := range bad {
		if err := site.Verify(a, challenge, keyID, key); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
	if err := site.Verify(p.Sign(nil), nil, keyID, key); err == nil {
		t.Error("an empty challenge must never pass")
	}
	if err := site.Verify(p.Sign(challenge), challenge, keyID, key[:len(key)-1]); err == nil {
		t.Error("a damaged stored key must never pass")
	}
}

func TestBytesInJSON(t *testing.T) {
	var a passkey.Assertion
	in := `{"keyId":"AQI","clientData":"e30","authData":"_-8","signature":""}`
	if err := json.Unmarshal([]byte(in), &a); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(a.KeyID, []byte{1, 2}) || string(a.ClientData) != "{}" || !bytes.Equal(a.AuthData, []byte{0xff, 0xef}) {
		t.Fatalf("got %+v", a)
	}
	if out, err := json.Marshal(passkey.Bytes{0xff, 0xef}); err != nil || string(out) != `"_-8"` {
		t.Fatalf("got %s, %v", out, err)
	}
	for _, bad := range []string{`"AQI="`, `"+/8"`, `"A"`, `5`} {
		if err := json.Unmarshal([]byte(bad), new(passkey.Bytes)); err == nil {
			t.Errorf("%s: accepted", bad)
		}
	}
}
