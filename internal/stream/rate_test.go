package stream

import (
	"math/rand/v2"
	"testing"
	"time"
)

// path plays the network between Mac and phone: a queue in front of the slowest hop, then a delay.
type path struct {
	capacity func(at time.Duration) float64 // bits per second
	delay    time.Duration
	jitter   time.Duration
	loss     float64
	buffer   time.Duration // packets that would wait longer are dropped
	free     time.Duration // when the queue is empty again
	last     time.Duration // packets do not overtake each other
	rnd      *rand.Rand
}

func (p *path) send(now time.Duration, size int) (arrival, queued time.Duration, ok bool) {
	start := max(now, p.free)
	if p.buffer > 0 && start-now > p.buffer || p.rnd.Float64() < p.loss {
		return 0, start - now, false
	}
	p.free = start + time.Duration(float64(size*8)/p.capacity(now)*float64(time.Second))
	arrival = p.free + p.delay
	if p.jitter > 0 {
		arrival += time.Duration(p.rnd.Int64N(int64(p.jitter)))
	}
	p.last = max(p.last, arrival)
	return p.last, start - now, true
}

type sample struct{ at, rate, queue float64 } // seconds, Mbps, milliseconds

// drive sends 30 frames a second. wants says how many bits per second the picture would need;
// the encoder gives the smaller of that and the estimated rate.
func drive(p *path, total time.Duration, wants func(at time.Duration) float64) []sample {
	if p.rnd == nil {
		p.rnd = rand.New(rand.NewPCG(1, 2))
	}
	type packet struct {
		seq     uint16
		arrival time.Duration
		ok      bool
	}
	var (
		e       = newEstimator()
		epoch   = time.Unix(1_800_000_000, 0)
		flight  []packet
		seq     uint16
		out     []sample
		queue   time.Duration
		nextOut = time.Duration(0)
	)
	const frame, feedback, offset = time.Second / 30, 100 * time.Millisecond, 777 * time.Hour
	for now := time.Duration(0); now < total; now += time.Millisecond {
		if now >= nextOut {
			nextOut += frame
			left := int(min(wants(now), float64(e.bps())) / 8 / 30)
			if e.hold(epoch.Add(now)) {
				left = 0 // the Mac skips this frame instead of queueing it
			}
			for left > 0 {
				size := min(left, 1180)
				left -= size
				seq++
				arrival, waited, ok := p.send(now, size)
				queue = max(queue, waited)
				e.sent(seq, size, epoch.Add(now))
				flight = append(flight, packet{seq, arrival, ok})
			}
		}
		if now%feedback == 0 && len(flight) > 0 {
			// The phone reports what has arrived; the report itself needs the same delay back.
			n, reached := 0, now-p.delay
			for i, f := range flight {
				if f.ok && f.arrival <= reached {
					n = i + 1
				}
			}
			var report []arrival
			for _, f := range flight[:n] {
				report = append(report, arrival{f.seq, f.arrival + offset, f.ok}) // the phone's clock differs
			}
			flight = flight[n:]
			if len(report) > 0 {
				e.heard(report, epoch.Add(now))
			}
			out = append(out, sample{now.Seconds(), float64(e.bps()) / 1e6, float64(queue.Milliseconds())})
			queue = 0
		}
	}
	return out
}

func between(all []sample, from, to float64) (minRate, maxRate, maxQueue float64) {
	minRate = 1e9
	for _, s := range all {
		if s.at >= from && s.at < to {
			minRate, maxRate, maxQueue = min(minRate, s.rate), max(maxRate, s.rate), max(maxQueue, s.queue)
		}
	}
	return
}

func steady(mbps float64) func(time.Duration) float64 {
	return func(time.Duration) float64 { return mbps * 1e6 }
}

func step(at time.Duration, before, after float64) func(time.Duration) float64 {
	return func(now time.Duration) float64 {
		if now < at {
			return before * 1e6
		}
		return after * 1e6
	}
}

func TestSettlesOnASlowPath(t *testing.T) {
	got := drive(&path{capacity: steady(3), delay: 40 * time.Millisecond}, 12*time.Second, steady(30))
	if low, high, queue := between(got, 3, 12); low < 1.8 || high > 3.8 || queue > 150 {
		t.Fatalf("3 Mbps path: rate %.1f to %.1f Mbps, queue up to %.0f ms", low, high, queue)
	}
}

func TestUsesAFastPath(t *testing.T) {
	got := drive(&path{capacity: steady(50), delay: 5 * time.Millisecond}, 6*time.Second, steady(30))
	if low, _, _ := between(got, 4, 6); low < 11 {
		t.Fatalf("50 Mbps path: only %.1f Mbps after 4 s", low)
	}
}

// Reading a page and then scrolling: the first scroll must be sharp, even when mobile data jitters.
func TestIdleScreenKeepsTheRate(t *testing.T) {
	wants := func(now time.Duration) float64 {
		if now > 4*time.Second && now < 40*time.Second {
			return 40e3
		}
		return 30e6
	}
	got := drive(&path{capacity: steady(20), delay: 40 * time.Millisecond, jitter: 45 * time.Millisecond}, 42*time.Second, wants)
	before, _, _ := between(got, 3.5, 4)
	if low, _, _ := between(got, 4, 42); low < 0.8*before {
		t.Fatalf("fell from %.1f to %.1f Mbps while nothing moved", before, low)
	}
}

func TestPathGetsSlower(t *testing.T) {
	got := drive(&path{capacity: step(5*time.Second, 14, 2), delay: 40 * time.Millisecond}, 12*time.Second, steady(30))
	if _, _, queue := between(got, 5, 12); queue > 1200 {
		t.Fatalf("waited %.0f ms behind old packets", queue)
	}
	if low, high, queue := between(got, 7.5, 12); high > 2.6 || low < 1 || queue > 150 {
		t.Fatalf("after 2.5 s: rate %.1f to %.1f Mbps, queue up to %.0f ms", low, high, queue)
	}
}

func TestPathGetsFaster(t *testing.T) {
	got := drive(&path{capacity: step(5*time.Second, 2, 20), delay: 40 * time.Millisecond}, 14*time.Second, steady(30))
	if low, _, _ := between(got, 11, 14); low < 6 {
		t.Fatalf("only %.1f Mbps six seconds after the path got faster", low)
	}
}

func TestLittleLossIsNotCongestion(t *testing.T) {
	got := drive(&path{capacity: steady(20), delay: 30 * time.Millisecond, loss: 0.02}, 10*time.Second, steady(30))
	if low, _, _ := between(got, 5, 10); low < 6 {
		t.Fatalf("2%% stray loss pushed the rate to %.1f Mbps", low)
	}
}

func TestShortBuffer(t *testing.T) {
	got := drive(&path{capacity: steady(3), delay: 30 * time.Millisecond, buffer: 30 * time.Millisecond}, 10*time.Second, steady(30))
	if low, high, _ := between(got, 4, 10); high > 4 || low < 1 {
		t.Fatalf("3 Mbps path that drops instead of queueing: %.1f to %.1f Mbps", low, high)
	}
}

func TestStaysWithinLimits(t *testing.T) {
	got := drive(&path{capacity: steady(0.1), delay: 40 * time.Millisecond, buffer: 2 * time.Second}, 20*time.Second, steady(30))
	if low, _, _ := between(got, 0, 20); low < 0.3 {
		t.Fatalf("%.2f Mbps is below the floor", low)
	}
	got = drive(&path{capacity: steady(1000), delay: time.Millisecond}, 10*time.Second, steady(100))
	if _, high, _ := between(got, 0, 10); high > 12 {
		t.Fatalf("%.1f Mbps is above the ceiling", high)
	}
}

// A report that only names lost packets says nothing about waiting, whatever the phone's clock shows.
func TestLostPacketsAreNotLatePackets(t *testing.T) {
	e, now := newEstimator(), time.Unix(1_800_000_000, 0)
	const clock = -time.Hour
	e.sent(1, 1000, now)
	e.heard([]arrival{{1, clock + 40*time.Millisecond, true}}, now.Add(80*time.Millisecond))
	e.sent(2, 1000, now.Add(100*time.Millisecond))
	e.sent(3, 1000, now.Add(100*time.Millisecond))
	e.heard([]arrival{{2, 0, false}}, now.Add(180*time.Millisecond))
	if e.hold(now.Add(181 * time.Millisecond)) {
		t.Fatal("paused although nothing waited")
	}
}
