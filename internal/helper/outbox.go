package helper

import (
	"context"
	"errors"
	"sync"

	"github.com/hoangbacay/cayhb-remote/internal/link"
)

// maxWaiting messages mean that the Mac app no longer reads.
const maxWaiting = 10_000

// outbox keeps messages to the Mac app in order without making anybody wait for the pipe.
type outbox struct {
	mu     sync.Mutex
	list   []link.Msg
	closed bool
	wake   chan struct{}
	stuck  chan error // gets one error when the Mac app no longer reads
}

func newOutbox() *outbox {
	return &outbox{wake: make(chan struct{}, 1), stuck: make(chan error, 1)}
}

// put adds a message. With a session, it is dropped once that session is over, so nothing a phone
// did can reach the Mac app after the message that ended its session.
func (o *outbox) put(m link.Msg, session context.Context) {
	o.mu.Lock()
	defer o.mu.Unlock()
	if o.closed || session != nil && session.Err() != nil {
		return
	}
	if len(o.list) == maxWaiting {
		o.closed = true
		o.stuck <- errors.New("helper: the Mac app does not read its messages")
		return
	}
	o.list = append(o.list, m)
	o.poke()
}

func (o *outbox) poke() {
	select {
	case o.wake <- struct{}{}:
	default:
	}
}

func (o *outbox) close() {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.closed = true
	o.poke()
}

// run writes until close or until the pipe breaks.
func (o *outbox) run(w *link.Writer) error {
	for range o.wake {
		o.mu.Lock()
		list, closed := o.list, o.closed
		o.list = nil
		o.mu.Unlock()
		for _, m := range list {
			if err := w.JSON(m); err != nil {
				return err
			}
		}
		if closed {
			return nil
		}
	}
	return nil
}
