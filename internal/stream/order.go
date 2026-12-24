// Package stream carries the picture to the phone and the phone's actions to the Mac.
package stream

import (
	"errors"
	"sync"
)

// Order makes every action reach the Mac exactly once and in the order it was made, also when
// the phone reconnects and repeats what it is not sure about. One Order belongs to one session.
type Order struct {
	mu   sync.Mutex
	last uint64
}

var errGap = errors.New("stream: an action is missing")

// Next delivers action q unless it was delivered before.
func (o *Order) Next(q uint64, deliver func()) error {
	o.mu.Lock()
	defer o.mu.Unlock()
	switch {
	case q == 0 || q > o.last+1:
		return errGap
	case q == o.last+1:
		o.last = q
		deliver()
	}
	return nil
}

// Move delivers a pointer move made right after action q. It is dropped when another action came
// in between, because then it would drag something or move the pointer back.
func (o *Order) Move(q uint64, deliver func()) {
	o.mu.Lock()
	defer o.mu.Unlock()
	if q == o.last {
		deliver()
	}
}
