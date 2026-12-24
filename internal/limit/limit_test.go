package limit

import (
	"fmt"
	"testing"
	"testing/synctest"
	"time"
)

func TestBurstThenRefill(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		l := New(5, 12*time.Second)
		for i := range 5 {
			if !l.Allow("a") {
				t.Fatalf("attempt %d refused", i+1)
			}
		}
		if l.Allow("a") {
			t.Fatal("the sixth attempt in a row was allowed")
		}
		time.Sleep(11 * time.Second)
		if l.Allow("a") {
			t.Fatal("refilled too early")
		}
		time.Sleep(time.Second)
		if !l.Allow("a") {
			t.Fatal("not refilled after 12 seconds")
		}
		if l.Allow("a") {
			t.Fatal("refilled more than one")
		}
		time.Sleep(time.Hour)
		for range 5 {
			if !l.Allow("a") {
				t.Fatal("the burst should be back after a long pause")
			}
		}
		if l.Allow("a") {
			t.Fatal("a long pause must not save up more than the burst")
		}
	})
}

func TestSourcesAreSeparate(t *testing.T) {
	l := New(1, time.Hour)
	if !l.Allow("stranger") || l.Allow("stranger") {
		t.Fatal("the stranger should have exactly one attempt")
	}
	if !l.Allow("owner") {
		t.Fatal("the stranger used up the owner's attempts")
	}
}

func TestSource(t *testing.T) {
	for in, want := range map[string]string{
		"203.0.113.7:50000":              "203.0.113.7",
		"[::ffff:203.0.113.7]:50000":     "203.0.113.7",
		"[2001:db8:1:2:3:4:5:6]:443":     "2001:db8:1:2::/64",
		"[2001:db8:1:2:ffff::1%en0]:443": "2001:db8:1:2::/64",
		"[2001:db8:1:3::1]:443":          "2001:db8:1:3::/64",
		"not an address":                 "not an address",
	} {
		if got := Source(in); got != want {
			t.Errorf("%s: want %s, got %s", in, want, got)
		}
	}
}

func TestTableIsBounded(t *testing.T) {
	l := New(1, time.Hour)
	for i := range 10_000 {
		l.Allow(fmt.Sprint(i))
	}
	if n := len(l.table); n > maxSources {
		t.Fatalf("%d sources kept, limit is %d", n, maxSources)
	}
	if l.Allow("9999") {
		t.Fatal("a flood of new sources reset the newest one")
	}
}
