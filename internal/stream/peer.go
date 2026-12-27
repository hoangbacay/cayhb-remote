package stream

import (
	"encoding/json"
	"errors"
	"io"
	"math/rand/v2"
	"sync"
	"time"

	"github.com/pion/ice/v4"
	"github.com/pion/interceptor"
	"github.com/pion/interceptor/pkg/nack"
	"github.com/pion/logging"
	"github.com/pion/rtp"
	"github.com/pion/rtp/codecs"
	"github.com/pion/webrtc/v4"

	"github.com/hoangbacay/cayhb-remote/internal/link"
)

const (
	maxPayload = 1160 // bytes, fits the 1280 of a VPN with all headers
	maxQueue   = 4096 // packets waiting to leave
	maxEarly   = 16   // messages waiting for the page

	keyFrameGap = 250 * time.Millisecond // between two requests for a key frame
	fasterGap   = 500 * time.Millisecond // between two increases of the bitrate
	paceFactor  = 2.5                    // packets leave this much faster than the average
	paceStep    = 2 * time.Millisecond

	aliveEvery = time.Second
	goneAfter  = 3 * time.Second // nothing heard: let go of keys and mouse buttons
	deadAfter  = 10 * time.Second

	gatherTime = 3 * time.Second // for this Mac to find its own addresses
)

// silent replaces the library's own log, which names network addresses.
var silent = &logging.DefaultLoggerFactory{Writer: io.Discard, DefaultLogLevel: logging.LogLevelDisabled}

// Sink is the Mac app.
type Sink interface {
	Input(link.Input)
	KeyFrame()
	Bitrate(kbps int) // 0: encode nothing until another rate comes
}

// Peer is one connection to the phone.
type Peer struct {
	pc    *webrtc.PeerConnection
	track *webrtc.TrackLocalStaticRTP
	order *Order
	sink  Sink
	state func(bool)
	rate  *estimator
	queue chan *rtp.Packet
	quit  chan struct{}

	// Everything the Mac is told goes out under this lock, so nothing follows a Close.
	mu         sync.Mutex
	keys, move *webrtc.DataChannel
	early      []string // messages for a page that is not there yet
	greeted    bool
	connected  bool
	closed     bool
	touched    bool // the Mac got an action since the last reset
	lastMove   int
	cutter     codecs.H264Payloader
	seq        uint16
	base       uint32
	needKey    bool
	keyAt      time.Time
	keyTimer   *time.Timer
	told       int // last bitrate, kbps
	toldAt     time.Time
}

// Answer connects to the phone that made the offer. state hears when the connection starts and
// ends; it must not call back into the Peer. set may adjust the network, for tests.
func Answer(offer string, o *Order, s Sink, state func(connected bool), set func(*webrtc.SettingEngine)) (*Peer, string, error) {
	p := &Peer{
		order: o, sink: s, state: state,
		rate: newEstimator(), queue: make(chan *rtp.Packet, maxQueue), quit: make(chan struct{}),
		seq: uint16(rand.Uint32()), base: rand.Uint32(), needKey: true,
	}
	if err := p.open(set); err != nil {
		return nil, "", err
	}
	answer, err := p.negotiate(offer)
	if err != nil {
		p.Close()
		return nil, "", err
	}
	go p.send()
	return p, answer, nil
}

func (p *Peer) open(set func(*webrtc.SettingEngine)) error {
	var engine webrtc.MediaEngine
	h264 := webrtc.RTPCodecCapability{
		MimeType: webrtc.MimeTypeH264, ClockRate: 90000,
		SDPFmtpLine: "level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
		RTCPFeedback: []webrtc.RTCPFeedback{
			{Type: "transport-cc"}, {Type: "nack"}, {Type: "nack", Parameter: "pli"}, {Type: "ccm", Parameter: "fir"},
		},
	}
	resend := webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeRTX, ClockRate: 90000, SDPFmtpLine: "apt=102"}
	responder, err := nack.NewResponderInterceptor()
	if err = errors.Join(err,
		engine.RegisterCodec(webrtc.RTPCodecParameters{RTPCodecCapability: h264, PayloadType: 102}, webrtc.RTPCodecTypeVideo),
		engine.RegisterCodec(webrtc.RTPCodecParameters{RTPCodecCapability: resend, PayloadType: 103}, webrtc.RTPCodecTypeVideo),
		engine.RegisterHeaderExtension(webrtc.RTPHeaderExtensionCapability{URI: playoutURI}, webrtc.RTPCodecTypeVideo),
	); err != nil {
		return err
	}

	// The first one is closest to the network: it must see resent packets and their numbers too.
	var chain interceptor.Registry
	chain.Add(&meter{rate: p.rate, reported: func() { p.steer(time.Now()) }, broken: p.broken})
	if err := errors.Join(
		webrtc.ConfigureTWCCHeaderExtensionSender(&engine, &chain),
		webrtc.ConfigureRTCPReports(&chain),
	); err != nil {
		return err
	}
	chain.Add(responder)

	var settings webrtc.SettingEngine
	settings.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4, webrtc.NetworkTypeUDP6})
	settings.SetICETimeouts(goneAfter, deadAfter, aliveEvery)
	settings.SetICEMulticastDNSMode(ice.MulticastDNSModeDisabled) // it would read packets from anybody nearby
	settings.LoggerFactory = silent
	if set != nil {
		set(&settings)
	}
	api := webrtc.NewAPI(webrtc.WithMediaEngine(&engine), webrtc.WithInterceptorRegistry(&chain), webrtc.WithSettingEngine(settings))
	if p.pc, err = api.NewPeerConnection(webrtc.Configuration{}); err != nil {
		return err
	}
	if p.track, err = webrtc.NewTrackLocalStaticRTP(h264, "screen", "screen"); err != nil {
		return err
	}
	sender, err := p.pc.AddTrack(p.track)
	if err != nil {
		return err
	}
	go func() { // reports are only read while somebody asks for them
		buf := make([]byte, 1500)
		for {
			if _, _, err := sender.Read(buf); err != nil {
				return
			}
		}
	}()
	p.pc.OnDataChannel(p.channel)
	p.pc.OnConnectionStateChange(func(webrtc.PeerConnectionState) {
		// Calls may overtake each other, so look at what is true now.
		switch p.pc.ConnectionState() {
		case webrtc.PeerConnectionStateConnected:
			p.change(true)
		case webrtc.PeerConnectionStateFailed, webrtc.PeerConnectionStateClosed:
			p.Close()
		case webrtc.PeerConnectionStateDisconnected:
			p.change(false)
		}
	})
	return nil
}

func (p *Peer) negotiate(offer string) (string, error) {
	if err := p.pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: offer}); err != nil {
		return "", err
	}
	answer, err := p.pc.CreateAnswer(nil)
	if err != nil {
		return "", err
	}
	gathered := webrtc.GatheringCompletePromise(p.pc)
	if err := p.pc.SetLocalDescription(answer); err != nil {
		return "", err
	}
	select {
	case <-gathered:
	case <-time.After(gatherTime): // the phone tries those that are there
	}
	return p.pc.LocalDescription().SDP, nil
}

// Close ends the connection. Nothing reaches the Mac afterwards.
func (p *Peer) Close() {
	p.mu.Lock()
	if p.closed {
		p.mu.Unlock()
		return
	}
	p.set(false)
	p.closed = true
	p.mu.Unlock()
	close(p.quit)
	if p.pc != nil {
		p.pc.Close()
	}
}

func (p *Peer) change(connected bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if !p.closed {
		p.set(connected)
	}
}

func (p *Peer) set(connected bool) {
	if !connected && p.touched {
		p.touched = false
		p.sink.Input(link.Input{T: "reset"})
	}
	if p.connected == connected {
		return
	}
	p.connected = connected
	p.state(connected)
	p.told, p.toldAt = 0, time.Now()
	if connected {
		p.told = p.rate.bps() / 1000
	}
	p.sink.Bitrate(p.told)
	p.needKey = true
	p.askKeyFrame()
}

func (p *Peer) channel(ch *webrtc.DataChannel) {
	p.mu.Lock()
	defer p.mu.Unlock()
	switch {
	case ch.Label() == "keys" && p.keys == nil:
		p.keys = ch
		ch.OnOpen(p.greet)
		ch.OnMessage(func(m webrtc.DataChannelMessage) { p.act(m.Data) })
		ch.OnClose(p.Close) // the page was closed
	case ch.Label() == "move" && p.move == nil:
		p.move = ch
		ch.OnMessage(func(m webrtc.DataChannelMessage) { p.point(m.Data) })
	default:
		go p.Close()
	}
}

func (p *Peer) act(body []byte) {
	in, err := link.ParseInput(body)
	if err == nil {
		err = p.deliver(in)
	}
	if err != nil {
		p.Close()
		return
	}
	p.Tell(map[string]uint64{"a": in.Q})
}

func (p *Peer) deliver(in link.Input) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed {
		return nil
	}
	return p.order.Next(in.Q, func() { p.touched = true; p.sink.Input(in) })
}

func (p *Peer) point(body []byte) {
	in, err := link.ParseInput(body)
	if err != nil || in.T != "move" {
		p.Close()
		return
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed || in.N <= p.lastMove {
		return
	}
	p.lastMove = in.N
	p.order.Move(in.Q, func() { p.touched = true; p.sink.Input(in) })
}

// Tell sends a message to the page, as soon as the page is there.
func (p *Peer) Tell(message any) {
	body, err := json.Marshal(message)
	if err != nil {
		return
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	switch {
	case p.greeted:
		p.keys.SendText(string(body))
	case len(p.early) < maxEarly:
		p.early = append(p.early, string(body))
	}
}

func (p *Peer) greet() {
	p.mu.Lock()
	defer p.mu.Unlock()
	for _, body := range p.early {
		p.keys.SendText(body)
	}
	p.early, p.greeted = nil, true
}

// Video sends one picture. What cannot be sent is dropped and replaced by a key frame.
func (p *Peer) Video(v link.Video) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed || !p.connected || p.needKey && !v.Key {
		return
	}
	parts := p.cutter.Payload(maxPayload, v.Data)
	if len(parts) == 0 {
		return
	}
	if len(parts) > cap(p.queue)-len(p.queue) {
		p.needKey = true
		p.askKeyFrame()
		return
	}
	if v.Key {
		p.needKey = false
		if p.keyTimer != nil { // this one is what the phone was waiting for
			p.keyTimer.Stop()
			p.keyTimer = nil
		}
	}
	stamp := p.base + ticks(v.Time)
	for i, part := range parts {
		p.seq++
		p.queue <- &rtp.Packet{
			Header:  rtp.Header{Version: 2, Marker: i == len(parts)-1, SequenceNumber: p.seq, Timestamp: stamp},
			Payload: part,
		}
	}
}

// ticks is the capture time on the 90 kHz clock of video packets.
func ticks(at time.Duration) uint32 { return uint32(uint64(at.Microseconds()) * 90 / 1000) }

func (p *Peer) broken() {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.askKeyFrame()
}

func (p *Peer) askKeyFrame() {
	if p.closed || !p.connected || p.keyTimer != nil {
		return
	}
	if wait := keyFrameGap - time.Since(p.keyAt); wait > 0 {
		p.keyTimer = time.AfterFunc(wait, func() {
			p.mu.Lock()
			defer p.mu.Unlock()
			if p.keyTimer != nil {
				p.keyTimer = nil
				p.askKeyFrame()
			}
		})
		return
	}
	p.keyAt = time.Now()
	p.sink.KeyFrame()
}

// send lets packets leave evenly, because a burst would overflow small buffers on the way.
func (p *Peer) send() {
	tick := time.NewTicker(keyFrameGap)
	defer tick.Stop()
	var free time.Time
	for {
		select {
		case <-p.quit:
			return
		case <-tick.C:
			p.steer(time.Now())
		case packet := <-p.queue:
			now := time.Now()
			if early := free.Sub(now); early > paceStep {
				time.Sleep(early)
			} else if early < 0 {
				free = now
			}
			p.track.WriteRTP(packet)
			bits := float64(len(packet.Payload) * 8)
			free = free.Add(time.Duration(bits / (paceFactor * float64(p.rate.bps())) * float64(time.Second)))
			if packet.Marker {
				p.steer(time.Now())
			}
		}
	}
}

// steer tells the Mac how much to encode. Slowing down and pausing cannot wait, speeding up can.
func (p *Peer) steer(now time.Time) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed || !p.connected {
		return
	}
	kbps := p.rate.bps() / 1000
	if p.rate.hold(now) {
		kbps = 0
	}
	slower := kbps*10 < p.told*9
	faster := kbps*10 > p.told*11 && (p.told == 0 || now.Sub(p.toldAt) >= fasterGap)
	if slower || faster {
		p.told, p.toldAt = kbps, now
		p.sink.Bitrate(kbps)
	}
}
