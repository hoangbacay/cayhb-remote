package device

import (
	"bytes"
	"encoding/base64"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func open(t *testing.T, dir string) *Store {
	t.Helper()
	s, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func add(t *testing.T, s *Store, name string) (Device, string) {
	t.Helper()
	d, cookie, err := s.Add(name, []byte("key id"), []byte("public key"))
	if err != nil {
		t.Fatal(err)
	}
	return d, cookie
}

func TestSurvivesRestart(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "state")
	d, cookie := add(t, open(t, dir), "iPhone của anh")

	got, ok := open(t, dir).ByCookie(cookie)
	if !ok {
		t.Fatal("the device is gone after a restart")
	}
	if got.ID != d.ID || got.Name != "iPhone của anh" || string(got.KeyID) != "key id" ||
		string(got.Key) != "public key" || !got.Added.Equal(d.Added) {
		t.Fatalf("want %+v, got %+v", d, got)
	}
}

func TestOnlyTheRightCookieWorks(t *testing.T) {
	s := open(t, t.TempDir())
	_, first := add(t, s, "một")
	_, second := add(t, s, "hai")
	if first == second {
		t.Fatal("two devices got the same cookie")
	}
	if d, ok := s.ByCookie(second); !ok || d.Name != "hai" {
		t.Fatalf("got %+v, %v", d, ok)
	}
	for _, bad := range []string{"", "x", first[1:], first + "A", second[:10]} {
		if d, ok := s.ByCookie(bad); ok {
			t.Errorf("cookie %q matched %q", bad, d.Name)
		}
	}
}

func TestCookieIsNotOnDisk(t *testing.T) {
	dir := t.TempDir()
	_, cookie := add(t, open(t, dir), "iPhone")
	raw, err := base64.RawURLEncoding.DecodeString(cookie)
	if err != nil || len(raw) != 32 {
		t.Fatalf("cookie should be 32 random bytes: %d, %v", len(raw), err)
	}
	disk, err := os.ReadFile(filepath.Join(dir, "devices.json"))
	if err != nil {
		t.Fatal(err)
	}
	for _, form := range [][]byte{[]byte(cookie), raw, []byte(base64.StdEncoding.EncodeToString(raw))} {
		if bytes.Contains(disk, form) {
			t.Fatal("whoever reads the file could sign in with it")
		}
	}
}

func TestPrivateModes(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "state")
	if err := os.Mkdir(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	add(t, open(t, dir), "iPhone")
	for path, want := range map[string]os.FileMode{dir: 0o700, filepath.Join(dir, "devices.json"): 0o600} {
		info, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		if got := info.Mode().Perm(); got != want {
			t.Errorf("%s: want %o, got %o", filepath.Base(path), want, got)
		}
	}
}

func TestDamagedFileIsRefused(t *testing.T) {
	for _, damaged := range []string{"", "{", `[{"id":""}]`, `[{"id":"a","nam":"x"}]`} {
		dir := t.TempDir()
		path := filepath.Join(dir, "devices.json")
		if err := os.WriteFile(path, []byte(damaged), 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := Open(dir); err == nil {
			t.Errorf("%q: opened as if nothing was wrong", damaged)
		}
		if kept, _ := os.ReadFile(path); string(kept) != damaged {
			t.Errorf("%q: the file was changed", damaged)
		}
	}
}

func TestRemove(t *testing.T) {
	dir := t.TempDir()
	s := open(t, dir)
	gone, cookie := add(t, s, "cũ")
	_, kept := add(t, s, "mới")
	if err := s.Remove(gone.ID); err != nil {
		t.Fatal(err)
	}
	for _, s := range []*Store{s, open(t, dir)} {
		if _, ok := s.ByCookie(cookie); ok {
			t.Fatal("a removed device is still known")
		}
		if _, ok := s.ByCookie(kept); !ok {
			t.Fatal("another device was removed too")
		}
	}
	if err := s.Remove(gone.ID); !errors.Is(err, ErrUnknown) {
		t.Fatalf("removing twice: want ErrUnknown, got %v", err)
	}
}

func TestSeenIsRemembered(t *testing.T) {
	dir := t.TempDir()
	s := open(t, dir)
	d, cookie := add(t, s, "iPhone")
	time.Sleep(2 * time.Millisecond)
	if err := s.Seen(d.ID); err != nil {
		t.Fatal(err)
	}
	if got, _ := open(t, dir).ByCookie(cookie); !got.Seen.After(d.Seen) {
		t.Fatalf("last use not updated: %v, was %v", got.Seen, d.Seen)
	}
}

func TestAtMost20(t *testing.T) {
	s := open(t, t.TempDir())
	for range 20 {
		add(t, s, "iPhone")
	}
	if _, _, err := s.Add("thừa", []byte("k"), []byte("p")); !errors.Is(err, ErrFull) {
		t.Fatalf("want ErrFull, got %v", err)
	}
	if n := len(s.List()); n != 20 {
		t.Fatalf("want 20 devices, got %d", n)
	}
}

func TestListIsACopy(t *testing.T) {
	s := open(t, t.TempDir())
	add(t, s, "iPhone")
	s.List()[0].Name = "đổi"
	if got := s.List()[0].Name; got != "iPhone" {
		t.Fatalf("a caller changed the store: %q", got)
	}
}
