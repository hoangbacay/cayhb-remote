package link

import (
	"strings"
	"testing"
)

func TestParseInputAccepts(t *testing.T) {
	for raw, want := range map[string]Input{
		`{"t":"move","x":0,"y":1,"q":3,"n":7}`:            {T: "move", X: 0, Y: 1, Q: 3, N: 7},
		`{"t":"down","x":0.5,"y":0.25,"b":1,"f":8,"q":4}`: {T: "down", X: 0.5, Y: 0.25, B: 1, F: 8, Q: 4},
		`{"t":"up","x":0.5,"y":0.25,"q":5}`:               {T: "up", X: 0.5, Y: 0.25, Q: 5},
		`{"t":"wheel","x":-1000,"y":1000,"q":6}`:          {T: "wheel", X: -1000, Y: 1000, Q: 6},
		`{"t":"key","k":126,"down":true,"f":15,"q":7}`:    {T: "key", K: 126, Down: true, F: 15, Q: 7},
		`{"t":"text","s":"Nguyễn 👨‍👩‍👧","q":8}`:           {T: "text", S: "Nguyễn 👨‍👩‍👧", Q: 8},
		`{"t":"erase","n":200,"q":9}`:                     {T: "erase", N: 200, Q: 9},
		`{"t":"reset","q":10}`:                            {T: "reset", Q: 10},
	} {
		if got, err := ParseInput([]byte(raw)); err != nil || got != want {
			t.Errorf("%s: got %+v, err %v", raw, got, err)
		}
	}
}

func TestParseInputKeepsOnlyWhatTheTypeUses(t *testing.T) {
	got, err := ParseInput([]byte(`{"t":"reset","s":"thừa","k":5,"q":1}`))
	if want := (Input{T: "reset", Q: 1}); err != nil || got != want {
		t.Fatalf("got %+v, err %v", got, err)
	}
}

func TestParseInputRefuses(t *testing.T) {
	for name, raw := range map[string]string{
		"not json":           `move`,
		"two values":         `{"t":"reset"}{"t":"reset"}`,
		"no type":            `{}`,
		"unknown type":       `{"t":"start"}`,
		"unknown field":      `{"t":"reset","cmd":"rm"}`,
		"x above 1":          `{"t":"move","x":1.01,"y":0}`,
		"negative count":     `{"t":"move","x":0,"y":0,"n":-1}`,
		"y below 0":          `{"t":"down","x":0,"y":-0.01}`,
		"third button":       `{"t":"down","x":0,"y":0,"b":2}`,
		"wheel too far":      `{"t":"wheel","x":0,"y":1001}`,
		"key code too high":  `{"t":"key","k":127,"down":true}`,
		"key code negative":  `{"t":"key","k":-1,"down":true}`,
		"unknown modifier":   `{"t":"key","k":1,"f":16}`,
		"empty text":         `{"t":"text","s":""}`,
		"line break in text": `{"t":"text","s":"a\nb"}`,
		"escape in text":     `{"t":"text","s":"\u001b[A"}`,
		"c1 control in text": `{"t":"text","s":"\u0085"}`,
		"text too long":      `{"t":"text","s":"` + strings.Repeat("a", 2001) + `"}`,
		"erase nothing":      `{"t":"erase","n":0}`,
		"erase too much":     `{"t":"erase","n":201}`,
		"negative sequence":  `{"t":"reset","q":-1}`,
	} {
		if got, err := ParseInput([]byte(raw)); err == nil {
			t.Errorf("%s: accepted as %+v", name, got)
		}
	}
}
