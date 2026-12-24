// Package passkey checks answers from Face ID keys (WebAuthn, ES256 only).
//
// It follows the verification steps of https://www.w3.org/TR/webauthn-3/#sctn-verifying-assertion
// and uses only Go's own cryptography. Attestation is not asked for: the owner approves each
// phone in person on the Mac, so the maker of the phone does not matter.
package passkey

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
)

const (
	flagPresent  = 0x01 // someone touched the phone
	flagVerified = 0x04 // Face ID, Touch ID or the passcode passed
	flagKey      = 0x40 // a new key is included
	flagExtra    = 0x80 // extension data follows

	fixedSize = 32 + 1 + 4 // site hash, flags, counter
	modelSize = 16
	maxKeyID  = 1023
)

// An ES256 key always has this exact encoding: a five-entry map, then x and y of 32 bytes.
var (
	coseHead = []byte{0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20}
	coseMid  = []byte{0x22, 0x58, 0x20}
)

// Bytes travels as unpadded base64url in JSON.
type Bytes []byte

func (b Bytes) MarshalJSON() ([]byte, error) {
	return json.Marshal(base64.RawURLEncoding.EncodeToString(b))
}

func (b *Bytes) UnmarshalJSON(in []byte) error {
	var s string
	if err := json.Unmarshal(in, &s); err != nil {
		return err
	}
	v, err := base64.RawURLEncoding.Strict().DecodeString(s)
	*b = v
	return err
}

// Site is the page the keys belong to.
type Site struct {
	Origin string // such as https://name.example.ts.net
	ID     string // the host name alone
}

// Registration is the phone's answer when it creates a key.
type Registration struct {
	ClientData Bytes `json:"clientData"`
	AuthData   Bytes `json:"authData"`
}

// Assertion is the phone's answer when it signs in.
type Assertion struct {
	KeyID      Bytes `json:"keyId"`
	ClientData Bytes `json:"clientData"`
	AuthData   Bytes `json:"authData"`
	Signature  Bytes `json:"signature"`
}

// Register returns the new key's ID and public key.
func (s Site) Register(r Registration, challenge []byte) (keyID, key []byte, err error) {
	flags, rest, err := s.check("webauthn.create", r.ClientData, r.AuthData, challenge)
	if err != nil {
		return nil, nil, err
	}
	if flags&flagKey == 0 || len(rest) < modelSize+2 {
		return nil, nil, errors.New("passkey: no key in the answer")
	}
	size := int(binary.BigEndian.Uint16(rest[modelSize:]))
	rest = rest[modelSize+2:]
	if size == 0 || size > maxKeyID || len(rest) < size {
		return nil, nil, errors.New("passkey: bad key ID")
	}
	keyID, rest = bytes.Clone(rest[:size]), rest[size:]

	x, rest, okHead := cut(rest, coseHead)
	y, rest, okMid := cut(rest, coseMid)
	if !okHead || !okMid {
		return nil, nil, errors.New("passkey: not an ES256 key")
	}
	if len(rest) != 0 && flags&flagExtra == 0 {
		return nil, nil, errors.New("passkey: unexpected data after the key")
	}
	key = append(append([]byte{4}, x...), y...)
	if _, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), key); err != nil {
		return nil, nil, fmt.Errorf("passkey: %w", err)
	}
	return keyID, key, nil
}

// Verify checks a sign-in made with the key that Register returned.
func (s Site) Verify(a Assertion, challenge, keyID, key []byte) error {
	flags, rest, err := s.check("webauthn.get", a.ClientData, a.AuthData, challenge)
	if err != nil {
		return err
	}
	if len(rest) != 0 && flags&flagExtra == 0 {
		return errors.New("passkey: unexpected data")
	}
	if !bytes.Equal(a.KeyID, keyID) {
		return errors.New("passkey: another key")
	}
	public, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), key)
	if err != nil {
		return fmt.Errorf("passkey: stored key: %w", err)
	}
	client := sha256.Sum256(a.ClientData)
	digest := sha256.Sum256(append(bytes.Clone(a.AuthData), client[:]...))
	if !ecdsa.VerifyASN1(public, digest[:], a.Signature) {
		return errors.New("passkey: bad signature")
	}
	return nil
}

// check covers what both answers share and returns the data after the fixed part.
func (s Site) check(kind string, client, auth, challenge []byte) (flags byte, rest []byte, err error) {
	var c struct {
		Type        string  `json:"type"`
		Challenge   Bytes   `json:"challenge"`
		Origin      string  `json:"origin"`
		CrossOrigin bool    `json:"crossOrigin"`
		TopOrigin   *string `json:"topOrigin"`
	}
	if err := json.Unmarshal(client, &c); err != nil {
		return 0, nil, fmt.Errorf("passkey: client data: %w", err)
	}
	site := sha256.Sum256([]byte(s.ID))
	switch {
	case c.Type != kind:
		return 0, nil, errors.New("passkey: wrong type of answer")
	case len(challenge) == 0 || subtle.ConstantTimeCompare(c.Challenge, challenge) != 1:
		return 0, nil, errors.New("passkey: wrong challenge")
	case c.Origin != s.Origin || c.CrossOrigin || c.TopOrigin != nil:
		return 0, nil, errors.New("passkey: answered on another site")
	case len(auth) < fixedSize || !bytes.Equal(auth[:32], site[:]):
		return 0, nil, errors.New("passkey: key of another site")
	}
	flags = auth[32]
	if flags&flagPresent == 0 || flags&flagVerified == 0 {
		return 0, nil, errors.New("passkey: the person was not verified")
	}
	return flags, auth[fixedSize:], nil
}

// cut takes a 32-byte number that follows the given prefix.
func cut(in, prefix []byte) (number, rest []byte, ok bool) {
	in, ok = bytes.CutPrefix(in, prefix)
	if !ok || len(in) < 32 {
		return nil, nil, false
	}
	return in[:32], in[32:], true
}
