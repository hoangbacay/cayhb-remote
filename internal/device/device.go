// Package device remembers the devices the owner allowed.
//
// The list lives in one file that only the owner's account can read. It holds public keys
// and hashes, so reading it is not enough to sign in.
package device

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"
)

const (
	fileName   = "devices.json"
	maxDevices = 20
)

var (
	ErrFull    = errors.New("device: the list is full")
	ErrUnknown = errors.New("device: no such device")
)

type Device struct {
	ID         string    `json:"id"`
	Name       string    `json:"name"`
	KeyID      []byte    `json:"keyId"`      // names the Face ID key on the phone
	Key        []byte    `json:"key"`        // its public half
	CookieHash []byte    `json:"cookieHash"` // SHA-256 of the cookie, never the cookie itself
	Added      time.Time `json:"added"`
	Seen       time.Time `json:"seen"`
}

type Store struct {
	path string
	mu   sync.Mutex
	list []Device
}

// Open reads the list in dir, creating dir when needed. A damaged list is an error:
// starting with an empty one would silently forget every device.
func Open(dir string) (*Store, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	if err := os.Chmod(dir, 0o700); err != nil {
		return nil, err
	}
	s := &Store{path: filepath.Join(dir, fileName)}
	data, err := os.ReadFile(s.path)
	if errors.Is(err, fs.ErrNotExist) {
		return s, nil
	}
	if err != nil {
		return nil, err
	}
	if err := parse(data, &s.list); err != nil {
		return nil, fmt.Errorf("device: %s is damaged: %w", fileName, err)
	}
	return s, nil
}

func parse(data []byte, list *[]Device) error {
	d := json.NewDecoder(strings.NewReader(string(data)))
	d.DisallowUnknownFields()
	if err := d.Decode(list); err != nil {
		return err
	}
	for _, v := range *list {
		if v.ID == "" || len(v.KeyID) == 0 || len(v.Key) == 0 || len(v.CookieHash) != sha256.Size {
			return errors.New("incomplete device")
		}
	}
	return nil
}

// Add remembers a device and returns the cookie value that recognises it from now on.
func (s *Store) Add(name string, keyID, key []byte) (Device, string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.list) >= maxDevices {
		return Device{}, "", ErrFull
	}
	id, secret := make([]byte, 16), make([]byte, 32)
	rand.Read(id)
	rand.Read(secret)
	cookie := base64.RawURLEncoding.EncodeToString(secret)
	hash := sha256.Sum256([]byte(cookie))
	now := time.Now()
	d := Device{
		ID: hex.EncodeToString(id), Name: name,
		KeyID: slices.Clone(keyID), Key: slices.Clone(key), CookieHash: hash[:],
		Added: now, Seen: now,
	}
	if err := s.save(append(slices.Clone(s.list), d)); err != nil {
		return Device{}, "", err
	}
	return d, cookie, nil
}

func (s *Store) ByCookie(cookie string) (Device, bool) {
	hash := sha256.Sum256([]byte(cookie))
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, d := range s.list {
		if subtle.ConstantTimeCompare(d.CookieHash, hash[:]) == 1 {
			return d, true
		}
	}
	return Device{}, false
}

// Seen records that the device was just used.
func (s *Store) Seen(id string) error {
	return s.change(id, func(list []Device, i int) []Device {
		list[i].Seen = time.Now()
		return list
	})
}

func (s *Store) Remove(id string) error {
	return s.change(id, func(list []Device, i int) []Device { return slices.Delete(list, i, i+1) })
}

func (s *Store) List() []Device {
	s.mu.Lock()
	defer s.mu.Unlock()
	return slices.Clone(s.list)
}

func (s *Store) Full() bool { return len(s.List()) >= maxDevices }

func (s *Store) change(id string, edit func(list []Device, i int) []Device) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	i := slices.IndexFunc(s.list, func(d Device) bool { return d.ID == id })
	if i < 0 {
		return ErrUnknown
	}
	return s.save(edit(slices.Clone(s.list), i))
}

// save replaces the file in one step, so a crash leaves either the old list or the new one.
func (s *Store) save(list []Device) error {
	data, err := json.MarshalIndent(list, "", "  ")
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(s.path), fileName+".*") // created with mode 0600
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(data)
	if err = errors.Join(err, tmp.Sync(), tmp.Close()); err != nil {
		return err
	}
	if err := os.Rename(tmp.Name(), s.path); err != nil {
		return err
	}
	s.list = list
	return nil
}
