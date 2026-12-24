package helper

import (
	"bytes"
	"context"
	"testing"

	"github.com/hoangbacay/cayhb-remote/internal/link"
)

func TestNothingFollowsTheEndOfASession(t *testing.T) {
	o := newOutbox()
	session, end := context.WithCancel(t.Context())
	phone := sink{o, session}
	phone.Input(link.Input{T: "text", S: "a"})
	end()
	o.put(link.Msg{T: "session"}, nil)
	phone.Input(link.Input{T: "text", S: "late"})
	phone.Bitrate(5000)
	phone.KeyFrame()
	o.close()

	var out bytes.Buffer
	if err := o.run(link.NewWriter(&out)); err != nil {
		t.Fatal(err)
	}
	var got []string
	for r := link.NewReader(&out); ; {
		_, body, err := r.Next()
		if err != nil {
			break
		}
		m, _ := link.ParseMsg(body)
		got = append(got, m.T)
	}
	if len(got) != 2 || got[0] != "input" || got[1] != "session" {
		t.Fatalf("the Mac app got %v", got)
	}
}

func TestNoticesAMacAppThatHangs(t *testing.T) {
	o := newOutbox()
	for range maxWaiting {
		o.put(link.Msg{T: "keyframe"}, nil)
	}
	select {
	case <-o.stuck:
		t.Fatal("gave up too early")
	default:
	}
	o.put(link.Msg{T: "keyframe"}, nil)
	o.put(link.Msg{T: "keyframe"}, nil)
	select {
	case <-o.stuck:
	default:
		t.Fatal("did not notice")
	}
}
