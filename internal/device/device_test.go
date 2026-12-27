package device

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"testing"
	"time"
)

func add(t *testing.T, s *Store, name string) (Device, string) {
	t.Helper()
	d, cookie := New(name, []byte("key id"), []byte("public key"))
	if err := s.Set(append(s.List(), d)); err != nil {
		t.Fatal(err)
	}
	return d, cookie
}

func TestOnlyTheRightCookieWorks(t *testing.T) {
	var s Store
	_, first := add(t, &s, "một")
	want, second := add(t, &s, "hai")
	if first == second {
		t.Fatal("two devices got the same cookie")
	}
	d, ok := s.ByCookie(second)
	if !ok || d.ID != want.ID || d.Name != "hai" || string(d.KeyID) != "key id" || string(d.Key) != "public key" {
		t.Fatalf("got %+v, %v", d, ok)
	}
	if age := time.Now().Unix() - d.Added; age < 0 || age > 60 {
		t.Fatalf("added %d seconds ago", age)
	}
	for _, bad := range []string{"", "x", first[1:], first + "A", second[:10]} {
		if d, ok := s.ByCookie(bad); ok {
			t.Errorf("cookie %q matched %q", bad, d.Name)
		}
	}
}

func TestTheListDoesNotHoldTheCookie(t *testing.T) {
	d, cookie := New("iPhone", []byte("key id"), []byte("public key"))
	raw, err := base64.RawURLEncoding.DecodeString(cookie)
	if err != nil || len(raw) != 32 {
		t.Fatalf("cookie should be 32 random bytes: %d, %v", len(raw), err)
	}
	list, err := json.Marshal([]Device{d})
	if err != nil {
		t.Fatal(err)
	}
	for _, form := range [][]byte{[]byte(cookie), raw, []byte(base64.StdEncoding.EncodeToString(raw))} {
		if bytes.Contains(list, form) {
			t.Fatal("whoever reads the list could sign in with it")
		}
	}
}

func TestIncompleteListIsRefused(t *testing.T) {
	var s Store
	_, cookie := add(t, &s, "cũ")
	good, _ := New("mới", []byte("k"), []byte("p"))
	for _, spoil := range []func(*Device){
		func(d *Device) { d.ID = "" },
		func(d *Device) { d.KeyID = nil },
		func(d *Device) { d.Key = nil },
		func(d *Device) { d.CookieHash = nil },
		func(d *Device) { d.CookieHash = d.CookieHash[1:] },
	} {
		bad := good
		spoil(&bad)
		if err := s.Set([]Device{good, bad}); !errors.Is(err, ErrDamaged) {
			t.Errorf("%+v: want ErrDamaged, got %v", bad, err)
		}
		if _, ok := s.ByCookie(cookie); !ok || len(s.List()) != 1 {
			t.Fatal("the old list is gone")
		}
	}
}

func TestANewListReplacesTheOldOne(t *testing.T) {
	var s Store
	gone, cookie := add(t, &s, "cũ")
	left, kept := add(t, &s, "mới")
	if err := s.Set([]Device{left}); err != nil {
		t.Fatal(err)
	}
	if _, ok := s.ByCookie(cookie); ok || s.Has(gone.ID) {
		t.Fatal("a removed device is still known")
	}
	if _, ok := s.ByCookie(kept); !ok || !s.Has(left.ID) {
		t.Fatal("another device was removed too")
	}
}

func TestAtMost20(t *testing.T) {
	var s Store
	for i := range 20 {
		if s.Full() {
			t.Fatalf("full with %d", i)
		}
		add(t, &s, "iPhone")
	}
	if !s.Full() {
		t.Fatal("not full with 20")
	}
}

func TestListIsACopy(t *testing.T) {
	var s Store
	add(t, &s, "iPhone")
	s.List()[0].Name = "đổi"
	if got := s.List()[0].Name; got != "iPhone" {
		t.Fatalf("a caller changed the store: %q", got)
	}
}
