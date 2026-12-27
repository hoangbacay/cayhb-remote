package passkey_test

import (
	"encoding/json"
	"os"
	"testing"

	"github.com/hoangbacay/cayhb-remote/internal/passkey"
)

type signed struct {
	Kind       string `json:"kind"`
	Challenge  []byte `json:"challenge"`
	Key        []byte `json:"key"`
	KeyID      []byte `json:"keyId"`
	ClientData []byte `json:"clientData"`
	AuthData   []byte `json:"authData"`
	Signature  []byte `json:"signature"`
}

// The Mac app checks the same answers in mac/Tests. UPDATE=1 makes new ones.
func TestSharedWithTheMacApp(t *testing.T) {
	const file = "testdata/signed.json"
	if os.Getenv("UPDATE") != "" {
		var list []signed
		for _, kind := range []string{"ES256", "RS256"} {
			p, challenge := kinds[kind](site), []byte("0123456789abcdef\xfb\xff0123456789abcd")
			id, key, err := site.Register(p.Register(challenge), challenge)
			if err != nil {
				t.Fatal(err)
			}
			a := p.Sign(challenge)
			list = append(list, signed{kind, challenge, key, id, a.ClientData, a.AuthData, a.Signature})
		}
		body, _ := json.MarshalIndent(list, "", "  ")
		if err := os.WriteFile(file, append(body, '\n'), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	body, err := os.ReadFile(file)
	if err != nil {
		t.Fatal(err)
	}
	var list []signed
	if err := json.Unmarshal(body, &list); err != nil || len(list) != 2 {
		t.Fatalf("%d answers, %v", len(list), err)
	}
	for _, s := range list {
		a := passkey.Assertion{KeyID: s.KeyID, ClientData: s.ClientData, AuthData: s.AuthData, Signature: s.Signature}
		if err := site.Verify(a, s.Challenge, s.KeyID, s.Key); err != nil {
			t.Errorf("%s: %v", s.Kind, err)
		}
	}
}
