package stream

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"maps"
	"math/rand/v2"
	"os"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pion/interceptor"
	"github.com/pion/logging"
	"github.com/pion/rtcp"
	"github.com/pion/rtp/codecs"
	"github.com/pion/transport/v5/vnet"
	"github.com/pion/webrtc/v4"

	"github.com/hoangbacay/cayhb-remote/internal/link"
)

// mac records what reaches the Mac app.
type mac struct {
	sync.Mutex
	inputs []link.Input
	rates  []int
	keys   int
	states []bool
}

func (m *mac) Input(in link.Input) { m.Lock(); m.inputs = append(m.inputs, in); m.Unlock() }
func (m *mac) KeyFrame()           { m.Lock(); m.keys++; m.Unlock() }
func (m *mac) Bitrate(kbps int)    { m.Lock(); m.rates = append(m.rates, kbps); m.Unlock() }
func (m *mac) state(on bool)       { m.Lock(); m.states = append(m.states, on); m.Unlock() }

func (m *mac) rate() int {
	m.Lock()
	defer m.Unlock()
	if len(m.rates) == 0 {
		return 0
	}
	return m.rates[len(m.rates)-1]
}

func (m *mac) seen() string {
	m.Lock()
	defer m.Unlock()
	var all []string
	for _, in := range m.inputs {
		all = append(all, in.T+in.S)
	}
	return strings.Join(all, " ")
}

// wan is a network with two hosts, a delay each way and a limited speed towards the phone.
type wan struct {
	mac, phone *vnet.Net
	cut        atomic.Bool
}

func newWAN(t *testing.T, delay time.Duration, bps int) *wan {
	t.Helper()
	w := &wan{}
	quiet := logging.NewDefaultLoggerFactory()
	r, err := vnet.NewRouter(&vnet.RouterConfig{CIDR: "10.0.0.0/24", MinDelay: delay, LoggerFactory: quiet})
	must(t, err)
	w.mac, err = vnet.NewNet(&vnet.NetConfig{StaticIPs: []string{"10.0.0.1"}})
	must(t, err)
	w.phone, err = vnet.NewNet(&vnet.NetConfig{StaticIPs: []string{"10.0.0.2"}})
	must(t, err)
	must(t, r.AddNet(w.mac))
	slow, err := vnet.NewQueue(w.phone, vnet.NewTBFQueue(bps, 3000, 1<<20))
	must(t, err)
	must(t, r.AddNet(slow))
	r.AddChunkFilter(func(vnet.Chunk) bool { return !w.cut.Load() })
	must(t, r.Start())
	t.Cleanup(func() { r.Stop() })
	return w
}

type frame struct {
	stamp uint32
	at    time.Time
	data  []byte
}

// phone does what the page in the browser does.
type phone struct {
	*testing.T
	pc         *webrtc.PeerConnection
	keys, move *webrtc.DataChannel
	mu         sync.Mutex
	frames     []frame
	acks       []uint64
	closed     atomic.Bool
}

func dial(t *testing.T, w *wan, o *Order, m *mac) (*Peer, *phone) {
	t.Helper()
	var engine webrtc.MediaEngine
	must(t, engine.RegisterDefaultCodecs())
	must(t, engine.RegisterHeaderExtension(webrtc.RTPHeaderExtensionCapability{URI: playoutURI}, webrtc.RTPCodecTypeVideo))
	var chain interceptor.Registry
	must(t, webrtc.RegisterDefaultInterceptors(&engine, &chain))
	var set webrtc.SettingEngine
	set.SetNet(w.phone)
	set.LoggerFactory = silent
	pc, err := webrtc.NewAPI(webrtc.WithMediaEngine(&engine), webrtc.WithInterceptorRegistry(&chain),
		webrtc.WithSettingEngine(set)).NewPeerConnection(webrtc.Configuration{})
	must(t, err)
	t.Cleanup(func() { pc.Close() })
	p := &phone{T: t, pc: pc}

	_, err = pc.AddTransceiverFromKind(webrtc.RTPCodecTypeVideo, webrtc.RTPTransceiverInit{Direction: webrtc.RTPTransceiverDirectionRecvonly})
	must(t, err)
	p.keys, err = pc.CreateDataChannel("keys", nil)
	must(t, err)
	no, zero := false, uint16(0)
	p.move, err = pc.CreateDataChannel("move", &webrtc.DataChannelInit{Ordered: &no, MaxRetransmits: &zero})
	must(t, err)
	open := make(chan struct{}, 2)
	p.keys.OnOpen(func() { open <- struct{}{} })
	p.move.OnOpen(func() { open <- struct{}{} })
	p.keys.OnClose(func() { p.closed.Store(true) })
	p.keys.OnMessage(func(msg webrtc.DataChannelMessage) {
		var ack struct{ A uint64 }
		if json.Unmarshal(msg.Data, &ack) == nil && ack.A > 0 {
			p.mu.Lock()
			p.acks = append(p.acks, ack.A)
			p.mu.Unlock()
		}
	})
	pc.OnTrack(p.watch)

	offer, err := pc.CreateOffer(nil)
	must(t, err)
	gathered := webrtc.GatheringCompletePromise(pc)
	must(t, pc.SetLocalDescription(offer))
	<-gathered
	peer, answer, err := Answer(pc.LocalDescription().SDP, o, m, m.state, func(s *webrtc.SettingEngine) { s.SetNet(w.mac) })
	must(t, err)
	t.Cleanup(peer.Close)
	must(t, pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: answer}))
	for range 2 {
		select {
		case <-open:
		case <-time.After(10 * time.Second):
			t.Fatal("no connection")
		}
	}
	return peer, p
}

func (p *phone) watch(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) {
	var h264 codecs.H264Packet
	var now frame
	for {
		packet, _, err := track.ReadRTP()
		if err != nil {
			return
		}
		if len(packet.Payload) == 0 {
			continue
		}
		part, err := h264.Unmarshal(packet.Payload)
		if err != nil {
			p.Errorf("broken packet: %v", err)
			return
		}
		now.stamp = packet.Timestamp
		now.data = append(now.data, part...)
		if packet.Marker {
			now.at = time.Now()
			p.mu.Lock()
			p.frames = append(p.frames, now)
			p.mu.Unlock()
			now = frame{}
		}
	}
}

func (p *phone) count() int { p.mu.Lock(); defer p.mu.Unlock(); return len(p.frames) }

func (p *phone) sendKeys(from, to int) {
	p.Helper()
	for q := from; q <= to; q++ {
		must(p.T, p.keys.SendText(fmt.Sprintf(`{"t":"text","s":"%d","q":%d}`, q, q)))
	}
}

func (p *phone) say(ch *webrtc.DataChannel, format string, a ...any) {
	p.Helper()
	must(p.T, ch.SendText(fmt.Sprintf(format, a...)))
}

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

func wait(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for end := time.Now().Add(10 * time.Second); time.Now().Before(end); time.Sleep(2 * time.Millisecond) {
		if ok() {
			return
		}
	}
	t.Fatal("never happened: " + what)
}

// picture makes H.264 that is valid enough to be cut into packets and put together again.
func picture(key bool, size int, at time.Duration) link.Video {
	part := func(kind byte, n int) []byte {
		b := []byte{0, 0, 0, 1, kind}
		for range n {
			b = append(b, byte(1+rand.IntN(255)))
		}
		return b
	}
	v := link.Video{Key: key, Time: at}
	if key {
		v.Data = slices.Concat(part(0x67, 20), part(0x68, 6), part(0x65, size))
	} else {
		v.Data = part(0x41, size)
	}
	return v
}

func TestVideoArrives(t *testing.T) {
	t.Parallel()
	m := &mac{}
	peer, phone := dial(t, newWAN(t, 0, 1e9), &Order{}, m)
	wait(t, "asks for the first picture", func() bool { m.Lock(); defer m.Unlock(); return m.keys == 1 })

	peer.Video(picture(false, 900, 0)) // useless without a key frame before it
	const start = 47 * time.Hour       // the Mac's clock, not zero
	var sent []link.Video
	for i := range 100 {
		size := 3000
		if i == 0 {
			size = 60_000
		}
		v := picture(i == 0, size, start+time.Duration(i)*33*time.Millisecond+time.Duration(i%3)*time.Millisecond)
		sent = append(sent, v)
		peer.Video(v)
	}
	wait(t, "100 pictures", func() bool { return phone.count() >= 100 })
	for i, f := range phone.frames {
		if !bytes.Equal(f.data, sent[i].Data) {
			t.Fatalf("picture %d: %d bytes arrived, %d sent, or different ones", i, len(f.data), len(sent[i].Data))
		}
		want := uint32((sent[i].Time - sent[0].Time).Microseconds() * 90 / 1000)
		if got := f.stamp - phone.frames[0].stamp; got > want+1 || got+1 < want {
			t.Fatalf("picture %d has time %d, want %d", i, got, want)
		}
	}
}

func TestInputOnceAndInOrder(t *testing.T) {
	t.Parallel()
	m, o := &mac{}, &Order{}
	_, phone := dial(t, newWAN(t, 0, 1e9), o, m)
	phone.sendKeys(1, 5)
	phone.sendKeys(3, 8)
	wait(t, "acknowledged", func() bool { phone.mu.Lock(); defer phone.mu.Unlock(); return len(phone.acks) == 11 })
	if got := m.seen(); got != "text1 text2 text3 text4 text5 text6 text7 text8" {
		t.Fatalf("the Mac got %q", got)
	}
	if want := []uint64{1, 2, 3, 4, 5, 3, 4, 5, 6, 7, 8}; !slices.Equal(phone.acks, want) {
		t.Fatalf("acknowledged %v", phone.acks)
	}
}

func TestReconnectKeepsOrder(t *testing.T) {
	t.Parallel()
	m, o, w := &mac{}, &Order{}, newWAN(t, 0, 1e9)
	old, phone := dial(t, w, o, m)
	phone.sendKeys(1, 5)
	wait(t, "five", func() bool { return m.seen() == "text1 text2 text3 text4 text5" })
	old.Close()
	_, phone = dial(t, w, o, m)
	phone.sendKeys(4, 9) // the phone never heard that 4 and 5 arrived
	wait(t, "the rest", func() bool {
		return m.seen() == "text1 text2 text3 text4 text5 reset text6 text7 text8 text9"
	})
}

func TestMisuseClosesPeer(t *testing.T) {
	for name, misuse := range map[string]func(p *phone){
		"gap":             func(p *phone) { p.sendKeys(1, 1); p.sendKeys(3, 3) },
		"unknown action":  func(p *phone) { p.say(p.keys, `{"t":"shell","s":"ls","q":1}`) },
		"not JSON":        func(p *phone) { p.say(p.keys, `hello`) },
		"typing as move":  func(p *phone) { p.say(p.move, `{"t":"text","s":"a","q":0}`) },
		"unknown channel": func(p *phone) { _, err := p.pc.CreateDataChannel("files", nil); must(p.T, err) },
		"second keys":     func(p *phone) { _, err := p.pc.CreateDataChannel("keys", nil); must(p.T, err) },
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			m := &mac{}
			_, phone := dial(t, newWAN(t, 0, 1e9), &Order{}, m)
			misuse(phone)
			wait(t, "closed", func() bool {
				m.Lock()
				defer m.Unlock()
				return len(m.states) == 2 && !m.states[1] && phone.closed.Load()
			})
			want := ""
			if name == "gap" {
				want = "text1 reset"
			}
			if got := m.seen(); got != want {
				t.Fatalf("the Mac got %q, want %q", got, want)
			}
		})
	}
}

func TestOldMovesAreDropped(t *testing.T) {
	t.Parallel()
	m := &mac{}
	_, phone := dial(t, newWAN(t, 0, 1e9), &Order{}, m)
	move := func(x float64, q, n int) { phone.say(phone.move, `{"t":"move","x":%v,"y":0,"q":%d,"n":%d}`, x, q, n) }
	move(0.1, 0, 1)
	wait(t, "first move", func() bool { return m.seen() == "move" })
	phone.sendKeys(1, 1)
	wait(t, "click", func() bool { return m.seen() == "move text1" })
	move(0.2, 0, 2) // made before the click
	move(0.4, 1, 4)
	move(0.3, 1, 3) // overtaken on the way
	move(0.5, 1, 5)
	wait(t, "last move", func() bool { m.Lock(); defer m.Unlock(); return m.inputs[len(m.inputs)-1].X == 0.5 })
	if got := m.seen(); got != "move text1 move move" {
		t.Fatalf("the Mac got %q", got)
	}
}

func TestPictureLossAsksForKeyFrame(t *testing.T) {
	t.Parallel()
	m := &mac{}
	peer, phone := dial(t, newWAN(t, 0, 1e9), &Order{}, m)
	keys := func() int { m.Lock(); defer m.Unlock(); return m.keys }
	wait(t, "first picture", func() bool { return keys() == 1 })
	peer.Video(picture(true, 100, 0))
	wait(t, "it arrives", func() bool { return phone.count() == 1 })
	time.Sleep(keyFrameGap)
	screen := uint32(phone.pc.GetReceivers()[0].Track().SSRC())
	for range 10 {
		must(t, phone.pc.WriteRTCP([]rtcp.Packet{&rtcp.PictureLossIndication{MediaSSRC: screen}}))
		time.Sleep(5 * time.Millisecond)
	}
	wait(t, "a new key frame", func() bool { return keys() >= 2 })
	time.Sleep(2 * keyFrameGap)
	if n := keys(); n != 3 { // the first at once, the other nine as one more
		t.Fatalf("asked %d times, want 3", n)
	}
}

func TestDropReleasesKeys(t *testing.T) {
	t.Parallel()
	m, w := &mac{}, newWAN(t, 0, 1e9)
	_, phone := dial(t, w, &Order{}, m)
	phone.say(phone.keys, `{"t":"key","k":56,"down":true,"q":1}`)
	wait(t, "Shift is down", func() bool { return m.seen() == "key" })
	w.cut.Store(true)
	wait(t, "released", func() bool { return m.seen() == "key reset" })
	m.Lock()
	defer m.Unlock()
	if !slices.Equal(m.states, []bool{true, false}) {
		t.Fatalf("states %v", m.states)
	}
}

func TestCloseIsFinal(t *testing.T) {
	t.Parallel()
	m := &mac{}
	peer, phone := dial(t, newWAN(t, 0, 1e9), &Order{}, m)
	phone.sendKeys(1, 1)
	wait(t, "typing", func() bool { return m.seen() == "text1" })
	peer.Close()
	peer.act([]byte(`{"t":"text","s":"late","q":2}`)) // was on its way while the owner stopped it
	peer.point([]byte(`{"t":"move","x":0,"y":0,"q":1,"n":1}`))
	peer.Video(picture(true, 100, 0))
	peer.Close()
	time.Sleep(50 * time.Millisecond)
	if got := m.seen(); got != "text1 reset" {
		t.Fatalf("the Mac got %q", got)
	}
}

func TestLeavingReleasesAtOnce(t *testing.T) {
	for name, leave := range map[string]func(p *phone) error{
		"page closed":    func(p *phone) error { return p.pc.Close() },
		"channel closed": func(p *phone) error { return p.keys.Close() },
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			m := &mac{}
			_, phone := dial(t, newWAN(t, 0, 1e9), &Order{}, m)
			phone.say(phone.keys, `{"t":"down","x":0,"y":0,"q":1}`)
			wait(t, "button is down", func() bool { return m.seen() == "down" })
			left := time.Now()
			must(t, leave(phone))
			wait(t, "released", func() bool { return m.seen() == "down reset" })
			if took := time.Since(left); took > goneAfter/2 {
				t.Fatalf("released after %v", took)
			}
		})
	}
}

func TestBadOffer(t *testing.T) {
	for _, offer := range []string{"", "v=0", "v=0\r\no=- 0 0 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\n"} {
		if p, _, err := Answer(offer, &Order{}, &mac{}, func(bool) {}, nil); err == nil {
			p.Close()
			t.Fatalf("accepted %q", offer)
		}
	}
}

// film plays a Mac that always has something new to show and obeys the bitrate it is told.
func film(m *mac, peer *Peer, d time.Duration, wants int) (frames int, sent map[uint32]time.Time) {
	sent = map[uint32]time.Time{}
	begin := time.Now()
	asked := 0
	for i := range int(d / (time.Second / 30)) {
		time.Sleep(time.Until(begin.Add(time.Duration(i) * time.Second / 30)))
		kbps := m.rate()
		if kbps == 0 {
			continue
		}
		m.Lock()
		key := m.keys > asked
		asked = m.keys
		m.Unlock()
		at := time.Since(begin)
		peer.Video(picture(key, min(kbps, wants)*1000/8/30, at))
		sent[ticks(at)] = time.Now()
		frames++
	}
	return
}

func TestFourGPlusRelayDelay(t *testing.T) {
	t.Parallel()
	m := &mac{}
	peer, phone := dial(t, newWAN(t, 25*time.Millisecond, 20e6), &Order{}, m)
	film(m, peer, 4*time.Second, 5000)
	phone.mu.Lock()
	defer phone.mu.Unlock()
	last := phone.frames[len(phone.frames)-1].at
	n := 0
	for _, f := range phone.frames {
		if last.Sub(f.at) <= 2*time.Second {
			n++
		}
	}
	if fps := float64(n) / 2; fps < 28 {
		t.Fatalf("%.1f pictures a second", fps)
	}
}

// The whole loop with real packets and reports: a slow path must end in a lower rate, not in a delay.
func TestSlowPathLowersBitrate(t *testing.T) {
	t.Parallel()
	m := &mac{}
	peer, phone := dial(t, newWAN(t, 25*time.Millisecond, 2e6), &Order{}, m)
	_, sent := film(m, peer, 7*time.Second, 30_000)
	time.Sleep(100 * time.Millisecond)
	phone.mu.Lock()
	defer phone.mu.Unlock()
	if len(phone.frames) < 60 {
		t.Fatalf("only %d pictures arrived in 7 s", len(phone.frames))
	}
	first := slices.Min(slices.Collect(maps.Keys(sent)))
	var worst time.Duration
	begin := sent[first]
	for _, f := range phone.frames[1:] {
		made, ok := sent[f.stamp-phone.frames[0].stamp+first]
		if ok && made.Sub(begin) > 4*time.Second {
			worst = max(worst, f.at.Sub(made))
		}
	}
	if worst == 0 || worst > 250*time.Millisecond {
		t.Fatalf("pictures came up to %v late", worst)
	}
	m.Lock()
	paused := slices.Contains(m.rates, 0)
	m.Unlock()
	if !paused {
		t.Fatal("never asked for a pause although pictures piled up")
	}
	if kbps := m.rate(); kbps > 2300 {
		t.Fatalf("still at %d kbps on a 2 Mbps path", kbps)
	}
}

// The helper talks to the Mac app through its standard output, and logs must not name addresses.
func TestLibraryPrintsNothing(t *testing.T) {
	r, w, err := os.Pipe()
	must(t, err)
	out, warn := os.Stdout, os.Stderr
	os.Stdout, os.Stderr = w, w
	t.Setenv("PION_LOG_TRACE", "all")
	p, _, err := Answer("v=0\r\no=- 0 0 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\n", &Order{}, &mac{}, func(bool) {}, nil)
	os.Stdout, os.Stderr = out, warn
	w.Close()
	if err == nil {
		p.Close()
	}
	if text, _ := io.ReadAll(r); len(text) > 0 {
		t.Fatalf("printed %q", text)
	}
}
