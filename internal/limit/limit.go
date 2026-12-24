// Package limit slows down repeated attempts, separately for each source.
package limit

import (
	"net/netip"
	"sync"
	"time"
)

// maxSources bounds memory when a flood comes from many addresses.
const maxSources = 4096

// Limiter allows a burst of attempts per source, then one more per interval.
type Limiter struct {
	burst int
	every time.Duration
	mu    sync.Mutex
	table map[string]*bucket
}

type bucket struct {
	left   int
	filled time.Time // when attempts were last added
	used   time.Time
}

func New(burst int, every time.Duration) *Limiter {
	return &Limiter{burst: burst, every: every, table: map[string]*bucket{}}
}

func (l *Limiter) Allow(source string) bool {
	now := time.Now()
	l.mu.Lock()
	defer l.mu.Unlock()
	b := l.table[source]
	if b == nil {
		if len(l.table) >= maxSources {
			l.dropOldest()
		}
		b = &bucket{left: l.burst, filled: now}
		l.table[source] = b
	}
	b.used = now
	if n := now.Sub(b.filled) / l.every; n > 0 {
		b.left = int(min(int64(l.burst), int64(b.left)+int64(n)))
		b.filled = b.filled.Add(n * l.every)
	}
	if b.left == l.burst {
		b.filled = now
	}
	if b.left == 0 {
		return false
	}
	b.left--
	return true
}

func (l *Limiter) dropOldest() {
	var oldest string
	var at time.Time
	for source, b := range l.table {
		if at.IsZero() || b.used.Before(at) {
			oldest, at = source, b.used
		}
	}
	delete(l.table, oldest)
}

// Source is the key for a network address. IPv6 is grouped by /64, because one home or phone
// can use any address inside its own.
func Source(hostport string) string {
	ap, err := netip.ParseAddrPort(hostport)
	if err != nil {
		return hostport
	}
	addr := ap.Addr().Unmap().WithZone("")
	if addr.Is4() {
		return addr.String()
	}
	prefix, _ := addr.Prefix(64)
	return prefix.String()
}
