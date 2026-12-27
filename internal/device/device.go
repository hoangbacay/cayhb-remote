// Package device knows the devices the owner allowed.
//
// The Mac app keeps the list, where only an administrator of the Mac can change it. It holds public
// keys and hashes, so reading it is not enough to sign in.
package device

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"slices"
	"sync"
	"time"
)

const maxDevices = 20

var (
	ErrFull    = errors.New("device: the list is full")
	ErrDamaged = errors.New("device: the list is damaged")
)

type Device struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	KeyID      []byte `json:"keyId"`      // names the Face ID key on the phone
	Key        []byte `json:"key"`        // its public half
	CookieHash []byte `json:"cookieHash"` // SHA-256 of the cookie, never the cookie itself
	Added      int64  `json:"added"`      // Unix seconds
}

// New makes an entry for the list and the cookie value that recognises the device from then on.
func New(name string, keyID, key []byte) (Device, string) {
	id, secret := make([]byte, 16), make([]byte, 32)
	rand.Read(id)
	rand.Read(secret)
	cookie := base64.RawURLEncoding.EncodeToString(secret)
	hash := sha256.Sum256([]byte(cookie))
	return Device{
		ID: hex.EncodeToString(id), Name: name,
		KeyID: slices.Clone(keyID), Key: slices.Clone(key), CookieHash: hash[:],
		Added: time.Now().Unix(),
	}, cookie
}

type Store struct {
	mu   sync.Mutex
	list []Device
}

// Set takes the whole list anew. An incomplete one is refused.
func (s *Store) Set(list []Device) error {
	for _, d := range list {
		if d.ID == "" || len(d.KeyID) == 0 || len(d.Key) == 0 || len(d.CookieHash) != sha256.Size {
			return ErrDamaged
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.list = slices.Clone(list)
	return nil
}

func (s *Store) ByCookie(cookie string) (Device, bool) {
	hash := sha256.Sum256([]byte(cookie))
	return s.find(func(d Device) bool { return subtle.ConstantTimeCompare(d.CookieHash, hash[:]) == 1 })
}

func (s *Store) Get(id string) (Device, bool) {
	return s.find(func(d Device) bool { return d.ID == id })
}

func (s *Store) Has(id string) bool {
	_, ok := s.Get(id)
	return ok
}

func (s *Store) find(it func(Device) bool) (Device, bool) {
	list := s.List()
	if i := slices.IndexFunc(list, it); i >= 0 {
		return list[i], true
	}
	return Device{}, false
}

func (s *Store) List() []Device {
	s.mu.Lock()
	defer s.mu.Unlock()
	return slices.Clone(s.list)
}

func (s *Store) Full() bool { return len(s.List()) >= maxDevices }
