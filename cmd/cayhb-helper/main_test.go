package main

import (
	"net"
	"testing"
)

// Browsers try both addresses of localhost. If somebody else had one of them, the owner could be
// shown another page there.
func TestBothAddressesOfThisMac(t *testing.T) {
	first, err := net.Listen("tcp6", "[::1]:0")
	if err != nil {
		t.Skip("no IPv6 here")
	}
	_, port, _ := net.SplitHostPort(first.Addr().String())
	if all, err := listen(port); err == nil {
		t.Fatalf("runs although another program has %v: %v", first.Addr(), all)
	}
	if free, err := net.Listen("tcp4", "127.0.0.1:"+port); err != nil {
		t.Fatalf("still holds the other address: %v", err)
	} else {
		free.Close()
	}
	first.Close()

	all, err := listen(port)
	if err != nil {
		t.Fatal(err)
	}
	for _, address := range []string{"127.0.0.1:" + port, "[::1]:" + port} {
		c, err := net.Dial("tcp", address)
		if err != nil {
			t.Errorf("nobody at %s", address)
			continue
		}
		c.Close()
	}
	for _, l := range all {
		l.Close()
	}
}
