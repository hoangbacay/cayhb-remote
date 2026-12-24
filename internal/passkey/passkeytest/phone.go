// Package passkeytest plays an iPhone's Face ID key in tests. The product never imports it.
package passkeytest

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"

	"github.com/hoangbacay/cayhb-remote/internal/passkey"
)

type Phone struct {
	Site passkey.Site
	Key  *ecdsa.PrivateKey
	ID   []byte
}

// Answer is what the phone is about to sign. Tests edit it to make bad answers.
type Answer struct {
	Client map[string]any
	RP     string
	Flags  byte
	COSE   []byte
	Extra  []byte
}

func New(site passkey.Site) *Phone {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		panic(err)
	}
	id := make([]byte, 20)
	rand.Read(id)
	return &Phone{site, key, id}
}

func (p *Phone) Register(challenge []byte, edits ...func(*Answer)) passkey.Registration {
	client, auth := p.answer("webauthn.create", challenge, edits)
	return passkey.Registration{ClientData: client, AuthData: auth}
}

func (p *Phone) Sign(challenge []byte, edits ...func(*Answer)) passkey.Assertion {
	client, auth := p.answer("webauthn.get", challenge, edits)
	hash := sha256.Sum256(client)
	digest := sha256.Sum256(append(bytes.Clone(auth), hash[:]...))
	sig, err := ecdsa.SignASN1(rand.Reader, p.Key, digest[:])
	if err != nil {
		panic(err)
	}
	return passkey.Assertion{KeyID: p.ID, ClientData: client, AuthData: auth, Signature: sig}
}

func (p *Phone) answer(kind string, challenge []byte, edits []func(*Answer)) (client, auth []byte) {
	a := Answer{
		Client: map[string]any{
			"type": kind, "challenge": base64.RawURLEncoding.EncodeToString(challenge),
			"origin": p.Site.Origin, "crossOrigin": false, "khác": "trình duyệt có thể thêm trường",
		},
		RP:    p.Site.ID,
		Flags: 0x05,
	}
	if kind == "webauthn.create" {
		a.Flags |= 0x40
		pub, _ := p.Key.PublicKey.Bytes()
		a.COSE = append([]byte{0xa5, 1, 2, 3, 0x26, 0x20, 1, 0x21, 0x58, 0x20}, pub[1:33]...)
		a.COSE = append(append(a.COSE, 0x22, 0x58, 0x20), pub[33:]...)
	}
	for _, edit := range edits {
		edit(&a)
	}
	client, _ = json.Marshal(a.Client)
	rp := sha256.Sum256([]byte(a.RP))
	auth = append(append(rp[:], a.Flags), 0, 0, 0, 0)
	if a.COSE != nil {
		auth = append(auth, make([]byte, 16)...)
		auth = binary.BigEndian.AppendUint16(auth, uint16(len(p.ID)))
		auth = append(append(auth, p.ID...), a.COSE...)
	}
	return client, append(auth, a.Extra...)
}
