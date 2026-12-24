package stream

import (
	"time"

	"github.com/pion/interceptor"
	"github.com/pion/rtcp"
	"github.com/pion/rtp"
	"github.com/pion/sdp/v3"
)

// playoutURI names the header that asks the phone to show a picture as soon as it has it.
const playoutURI = "http://www.webrtc.org/experiments/rtp-hdrext/playout-delay"

// meter sits next to the network. It notes when packets leave and reads the phone's reports.
type meter struct {
	interceptor.NoOp
	rate     *estimator
	reported func() // the phone told how the path is doing
	broken   func() // the phone lost the picture

	last  uint32 // clock of the previous report, 24 bits of 64 ms
	clock int64  // the same without wrapping
}

func (m *meter) NewInterceptor(string) (interceptor.Interceptor, error) { return m, nil }

func (m *meter) BindLocalStream(info *interceptor.StreamInfo, next interceptor.RTPWriter) interceptor.RTPWriter {
	var number, playout uint8
	for _, x := range info.RTPHeaderExtensions {
		switch x.URI {
		case sdp.TransportCCURI:
			number = uint8(x.ID)
		case playoutURI:
			playout = uint8(x.ID)
		}
	}
	return interceptor.RTPWriterFunc(func(h *rtp.Header, body []byte, a interceptor.Attributes) (int, error) {
		if playout != 0 {
			h.SetExtension(playout, []byte{0, 0, 0})
		}
		var x rtp.TransportCCExtension
		if number != 0 && x.Unmarshal(h.GetExtension(number)) == nil {
			m.rate.sent(x.TransportSequence, h.MarshalSize()+len(body), time.Now())
		}
		return next.Write(h, body, a)
	})
}

func (m *meter) BindRTCPReader(next interceptor.RTCPReader) interceptor.RTCPReader {
	return interceptor.RTCPReaderFunc(func(b []byte, a interceptor.Attributes) (int, interceptor.Attributes, error) {
		n, a, err := next.Read(b, a)
		if err != nil {
			return n, a, err
		}
		packets, err := rtcp.Unmarshal(b[:n])
		if err != nil {
			return n, a, nil // one unreadable report changes nothing
		}
		for _, packet := range packets {
			switch r := packet.(type) {
			case *rtcp.TransportLayerCC:
				m.rate.heard(m.read(r), time.Now())
				m.reported()
			case *rtcp.PictureLossIndication, *rtcp.FullIntraRequest:
				m.broken()
			}
		}
		return n, a, nil
	})
}

// read lists which packets arrived and when, by the phone's clock.
func (m *meter) read(r *rtcp.TransportLayerCC) []arrival {
	m.clock += int64(int32(r.ReferenceTime<<8-m.last<<8) >> 8)
	m.last = r.ReferenceTime
	at := time.Duration(m.clock) * 64 * time.Millisecond

	all := make([]arrival, 0, r.PacketStatusCount)
	deltas := r.RecvDeltas
	note := func(symbol uint16) {
		if len(all) == int(r.PacketStatusCount) {
			return // padding at the end
		}
		a := arrival{seq: r.BaseSequenceNumber + uint16(len(all))}
		switch symbol {
		case rtcp.TypeTCCPacketReceivedSmallDelta, rtcp.TypeTCCPacketReceivedLargeDelta:
			if len(deltas) > 0 {
				at += time.Duration(deltas[0].Delta) * time.Microsecond
				deltas = deltas[1:]
				a.at, a.ok = at, true
			}
		}
		all = append(all, a)
	}
	for _, chunk := range r.PacketChunks {
		switch c := chunk.(type) {
		case *rtcp.RunLengthChunk:
			for range c.RunLength {
				note(c.PacketStatusSymbol)
			}
		case *rtcp.StatusVectorChunk:
			for _, symbol := range c.SymbolList {
				note(symbol)
			}
		}
	}
	return all
}
