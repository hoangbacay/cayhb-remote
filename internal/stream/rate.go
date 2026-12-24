package stream

import (
	"sync"
	"time"
)

const (
	startRate = 4_000_000 // bits per second
	minRate   = 300_000
	maxRate   = 12_000_000

	busyWindow  = 500 * time.Millisecond // for how much was sent and lost
	pathWindow  = 250 * time.Millisecond // for how much got through
	queueWindow = 150 * time.Millisecond // a delay that lasts this long is a queue, not a hiccup

	fullQueue  = 50 * time.Millisecond // packets wait: slow down
	emptyQueue = 20 * time.Millisecond // packets do not wait: may speed up
	fullLoss   = 0.10
	emptyLoss  = 0.03

	fastStep = 0.08 // increase per 100 ms while the limit is unknown
	slowStep = 0.015
	backOff  = 0.85

	lateQueue  = 100 * time.Millisecond // the newest packet waited this long: pause at once
	holdMargin = 250 * time.Millisecond // unconfirmed data beyond one round trip
	holdLimit  = time.Second            // without any report, try again
)

// estimator follows how many bits per second the path to the phone carries.
//
// A screen stands still most of the time, so a quiet period says nothing about the path: the
// rate changes only while the picture really uses it. When data piles up on the way, hold asks
// for a pause, because a newer picture later is better than an old one now.
type estimator struct {
	mu    sync.Mutex
	epoch time.Time
	rate  float64
	limit float64 // what got through when the path was last full

	out    [1 << 13]departure // recent packets by sequence number
	total  int64              // bytes sent so far
	recent []departure        // sent within busyWindow

	got    []delivery // arrived within busyWindow, by the phone's clock
	lost   []time.Time
	newest int64 // value of total at the newest packet the phone reported
	seen   bool  // at least one report came
	late   bool  // the newest packet to arrive had waited in a queue

	base      [2]time.Duration // smallest delay of this quarter minute and the one before
	baseSince time.Time
	trip      time.Duration // smallest round trip, including the wait for the report
	lastHeard time.Time
	lastStep  time.Time
	waitUntil time.Time // let a slowdown take effect before judging again
}

type departure struct {
	seq   uint16
	at    time.Time
	size  int
	total int64
}

type delivery struct {
	at    time.Duration // phone's clock
	heard time.Time
	size  int
	delay time.Duration // meaningful only against other delays
}

// arrival is the phone's report about one packet.
type arrival struct {
	seq uint16
	at  time.Duration // phone's clock
	ok  bool
}

func newEstimator() *estimator { return &estimator{rate: startRate} }

func (e *estimator) bps() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	return int(e.rate)
}

func (e *estimator) sent(seq uint16, size int, now time.Time) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.epoch.IsZero() {
		e.epoch, e.lastHeard = now, now
	}
	e.total += int64(size)
	d := departure{seq, now, size, e.total}
	e.out[int(seq)%len(e.out)] = d
	e.recent = append(e.recent, d)
}

// hold reports whether new pictures should wait until the phone has more of what was sent.
func (e *estimator) hold(now time.Time) bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	if !e.seen || now.Sub(e.lastHeard) > holdLimit {
		return false
	}
	flight := float64(e.total-e.newest) * 8
	return e.late && flight > 0 || flight > e.rate*(e.trip+holdMargin).Seconds()
}

func (e *estimator) heard(report []arrival, now time.Time) {
	e.mu.Lock()
	defer e.mu.Unlock()
	var last departure
	for _, a := range report {
		d := e.out[int(a.seq)%len(e.out)]
		if d.size == 0 || d.seq != a.seq {
			continue
		}
		e.out[int(a.seq)%len(e.out)].size = 0
		if d.total > last.total {
			last = d
		}
		if !a.ok {
			e.lost = append(e.lost, now)
			continue
		}
		delay := a.at - d.at.Sub(e.epoch)
		e.got = append(e.got, delivery{a.at, now, d.size, delay})
		e.learnBase(delay, now)
		e.late = delay-e.quickest() > lateQueue
	}
	if last.total == 0 {
		return
	}
	trip := now.Sub(last.at)
	if !e.seen || trip < e.trip {
		e.trip = trip
	}
	e.trip += (trip - e.trip) / 256 // follows a path that became longer
	e.seen, e.newest, e.lastHeard = true, max(e.newest, last.total), now
	e.judge(now)
}

func (e *estimator) learnBase(delay time.Duration, now time.Time) {
	switch {
	case e.baseSince.IsZero():
		e.base, e.baseSince = [2]time.Duration{delay, delay}, now
	case now.Sub(e.baseSince) > 15*time.Second:
		e.base, e.baseSince = [2]time.Duration{delay, e.base[0]}, now
	default:
		e.base[0] = min(e.base[0], delay)
	}
}

func (e *estimator) quickest() time.Duration { return min(e.base[0], e.base[1]) }

func (e *estimator) judge(now time.Time) {
	e.recent = after(e.recent, func(d departure) bool { return now.Sub(d.at) <= busyWindow })
	e.got = after(e.got, func(d delivery) bool { return now.Sub(d.heard) <= busyWindow })
	e.lost = after(e.lost, func(at time.Time) bool { return now.Sub(at) <= busyWindow })
	if len(e.got) == 0 {
		return
	}

	var sent int
	for _, d := range e.recent {
		sent += d.size
	}
	busy := float64(sent*8)/busyWindow.Seconds() > e.rate/2

	var through int
	base, end := e.quickest(), e.got[len(e.got)-1].at
	first, queue := end, time.Hour
	for _, d := range e.got {
		if end-d.at <= pathWindow {
			through += d.size
			first = min(first, d.at)
		}
		if end-d.at <= queueWindow {
			queue = min(queue, d.delay-base)
		}
	}
	loss := float64(len(e.lost)) / float64(len(e.lost)+len(e.got))

	step := min(now.Sub(e.lastStep), 200*time.Millisecond).Seconds() / 0.1
	e.lastStep = now
	if !busy || now.Before(e.waitUntil) {
		return
	}
	switch {
	case queue > fullQueue, loss > fullLoss && len(e.lost) > 5:
		if span := (end - first).Seconds(); span > 0.05 {
			e.limit = float64(through*8) / span
		} else {
			e.limit = e.rate / 2
		}
		drain := 1 - min(queue, 500*time.Millisecond).Seconds() // the longer the queue, the harder the brake
		e.rate = max(minRate, backOff*drain*min(e.rate, e.limit))
		e.waitUntil = now.Add(e.trip + 200*time.Millisecond)
	case queue < emptyQueue && loss < emptyLoss:
		gain := fastStep
		if e.rate > 0.8*e.limit && e.rate < 1.15*e.limit {
			gain = slowStep
		}
		e.rate = min(maxRate, e.rate*(1+gain*step))
	}
}

// after drops the old entries at the front.
func after[T any](list []T, keep func(T) bool) []T {
	for len(list) > 0 && !keep(list[0]) {
		list = list[1:]
	}
	return list
}
