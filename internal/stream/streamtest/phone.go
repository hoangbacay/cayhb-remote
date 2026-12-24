// Package streamtest plays the phone's side of the connection, as the page in the browser does.
package streamtest

import (
	"encoding/json"
	"io"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pion/interceptor"
	"github.com/pion/logging"
	"github.com/pion/rtp/codecs"
	"github.com/pion/webrtc/v4"
)

// Frame is one picture as it arrived.
type Frame struct {
	Stamp uint32
	At    time.Time
	Data  []byte
}

type Phone struct {
	PC         *webrtc.PeerConnection
	Keys, Move *webrtc.DataChannel
	Closed     atomic.Bool

	mu     sync.Mutex
	frames []Frame
	acks   []uint64
	told   []string
}

// Dial connects. exchange hands the offer to the Mac and returns its answer.
func Dial(t *testing.T, set func(*webrtc.SettingEngine), exchange func(offer string) (string, error)) *Phone {
	t.Helper()
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	const playout = "http://www.webrtc.org/experiments/rtp-hdrext/playout-delay"
	var engine webrtc.MediaEngine
	must(engine.RegisterDefaultCodecs())
	must(engine.RegisterHeaderExtension(webrtc.RTPHeaderExtensionCapability{URI: playout}, webrtc.RTPCodecTypeVideo))
	var chain interceptor.Registry
	must(webrtc.RegisterDefaultInterceptors(&engine, &chain))
	settings := webrtc.SettingEngine{LoggerFactory: &logging.DefaultLoggerFactory{Writer: io.Discard}}
	if set != nil {
		set(&settings)
	}
	pc, err := webrtc.NewAPI(webrtc.WithMediaEngine(&engine), webrtc.WithInterceptorRegistry(&chain),
		webrtc.WithSettingEngine(settings)).NewPeerConnection(webrtc.Configuration{})
	must(err)
	t.Cleanup(func() { pc.Close() })
	p := &Phone{PC: pc}

	_, err = pc.AddTransceiverFromKind(webrtc.RTPCodecTypeVideo, webrtc.RTPTransceiverInit{Direction: webrtc.RTPTransceiverDirectionRecvonly})
	must(err)
	p.Keys, err = pc.CreateDataChannel("keys", nil)
	must(err)
	no, zero := false, uint16(0)
	p.Move, err = pc.CreateDataChannel("move", &webrtc.DataChannelInit{Ordered: &no, MaxRetransmits: &zero})
	must(err)
	open := make(chan struct{}, 2)
	p.Keys.OnOpen(func() { open <- struct{}{} })
	p.Move.OnOpen(func() { open <- struct{}{} })
	p.Keys.OnClose(func() { p.Closed.Store(true) })
	p.Keys.OnMessage(p.hear)
	pc.OnTrack(func(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) { p.watch(t, track) })

	offer, err := pc.CreateOffer(nil)
	must(err)
	gathered := webrtc.GatheringCompletePromise(pc)
	must(pc.SetLocalDescription(offer))
	<-gathered
	answer, err := exchange(pc.LocalDescription().SDP)
	must(err)
	must(pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: answer}))
	for range 2 {
		select {
		case <-open:
		case <-time.After(10 * time.Second):
			t.Fatal("no connection")
		}
	}
	return p
}

func (p *Phone) hear(msg webrtc.DataChannelMessage) {
	var ack struct{ A uint64 }
	json.Unmarshal(msg.Data, &ack)
	p.mu.Lock()
	defer p.mu.Unlock()
	if ack.A > 0 {
		p.acks = append(p.acks, ack.A)
	} else {
		p.told = append(p.told, string(msg.Data))
	}
}

func (p *Phone) watch(t *testing.T, track *webrtc.TrackRemote) {
	var h264 codecs.H264Packet
	var now Frame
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
			t.Errorf("broken packet: %v", err)
			return
		}
		now.Stamp = packet.Timestamp
		now.Data = append(now.Data, part...)
		if packet.Marker {
			now.At = time.Now()
			p.mu.Lock()
			p.frames = append(p.frames, now)
			p.mu.Unlock()
			now = Frame{}
		}
	}
}

// Frames returns the pictures so far.
func (p *Phone) Frames() []Frame {
	p.mu.Lock()
	defer p.mu.Unlock()
	return append([]Frame(nil), p.frames...)
}

// Acks returns the acknowledged actions so far.
func (p *Phone) Acks() []uint64 {
	p.mu.Lock()
	defer p.mu.Unlock()
	return append([]uint64(nil), p.acks...)
}

// Told returns the other messages from the Mac so far.
func (p *Phone) Told() []string {
	p.mu.Lock()
	defer p.mu.Unlock()
	return append([]string(nil), p.told...)
}
