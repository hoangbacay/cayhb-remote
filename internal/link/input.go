package link

import (
	"errors"
	"strings"
	"unicode"
)

const (
	maxText  = 2000 // bytes in one text message
	maxErase = 200  // presses of Delete in one message
	maxWheel = 1000 // pixels in one message
)

// Input is one action on the phone. Positions are fractions of the Mac screen.
type Input struct {
	T    string  `json:"t"`
	X    float64 `json:"x,omitempty"`
	Y    float64 `json:"y,omitempty"`
	B    int     `json:"b,omitempty"` // 0 left, 1 right
	K    int     `json:"k,omitempty"` // Mac virtual key code
	F    int     `json:"f,omitempty"` // Shift 1, Control 2, Option 4, Command 8
	N    int     `json:"n,omitempty"` // characters to erase, or number of the move
	Down bool    `json:"down,omitempty"`
	S    string  `json:"s,omitempty"`
	Q    uint64  `json:"q,omitempty"` // order of the message, see package stream
}

var errInput = errors.New("link: input out of range")

// ParseInput accepts only actions the phone page can produce, and keeps only the fields that action uses.
func ParseInput(body []byte) (Input, error) {
	var in Input
	if err := strict(body, &in); err != nil {
		return Input{}, err
	}
	out, ok := Input{T: in.T, Q: in.Q}, false
	switch in.T {
	case "move":
		out.X, out.Y, out.N = in.X, in.Y, in.N
		ok = unit(in.X) && unit(in.Y) && in.N >= 0
	case "down", "up":
		out.X, out.Y, out.B, out.F = in.X, in.Y, in.B, in.F
		ok = unit(in.X) && unit(in.Y) && within(in.B, 0, 1) && within(in.F, 0, 15)
	case "wheel":
		out.X, out.Y = in.X, in.Y
		ok = in.X >= -maxWheel && in.X <= maxWheel && in.Y >= -maxWheel && in.Y <= maxWheel
	case "key":
		out.K, out.F, out.Down = in.K, in.F, in.Down
		ok = within(in.K, 0, 126) && within(in.F, 0, 15)
	case "text":
		out.S = in.S
		ok = within(len(in.S), 1, maxText) && !strings.ContainsFunc(in.S, unicode.IsControl)
	case "erase":
		out.N = in.N
		ok = within(in.N, 1, maxErase)
	case "reset":
		ok = true
	}
	if !ok {
		return Input{}, errInput
	}
	return out, nil
}

func unit(v float64) bool          { return v >= 0 && v <= 1 }
func within(v, low, high int) bool { return v >= low && v <= high }
