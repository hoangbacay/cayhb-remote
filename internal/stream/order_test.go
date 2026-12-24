package stream

import (
	"slices"
	"testing"
)

func TestOrderDeliversOnce(t *testing.T) {
	var o Order
	var got []uint64
	take := func(q uint64) error { return o.Next(q, func() { got = append(got, q) }) }
	for _, q := range []uint64{1, 2, 3, 2, 3, 4, 1, 5} {
		if err := take(q); err != nil {
			t.Fatalf("message %d: %v", q, err)
		}
	}
	if want := []uint64{1, 2, 3, 4, 5}; !slices.Equal(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}
	for _, q := range []uint64{0, 7} {
		if take(q) == nil {
			t.Fatalf("message %d after 5 was accepted", q)
		}
	}
	if len(got) != 5 {
		t.Fatalf("a message out of order was delivered: %v", got)
	}
}

// A move belongs between two clicks. After or before them it would drag something.
func TestMoveOnlyInItsPlace(t *testing.T) {
	var o Order
	moves := 0
	move := func(q uint64) { o.Move(q, func() { moves++ }) }
	move(0)
	o.Next(1, func() {})
	move(0)
	move(1)
	move(2)
	if moves != 2 {
		t.Fatalf("%d moves went through, want 2", moves)
	}
}
