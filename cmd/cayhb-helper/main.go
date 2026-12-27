// The network part of cayhb remote. The Mac app starts it; it is not meant to be run by hand.
package main

import (
	"context"
	"errors"
	"fmt"
	"net"
	"os"
	"syscall"

	"github.com/hoangbacay/cayhb-remote/internal/helper"
)

const port = "8787"

var origin = "http://localhost:8787" // the iPhone test is built for a page behind TLS, as Safari wants

func main() {
	os.Clearenv() // libraries read debug switches from it
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run() error {
	listeners, err := listen(port)
	if err != nil {
		return err
	}
	return helper.Run(context.Background(), helper.Config{Origin: origin, Listeners: listeners, Log: os.Stderr}, os.Stdin, os.Stdout)
}

// listen takes both addresses of localhost. If another program has one of them, it could show the
// owner a page of its own there, so this one does not run then.
func listen(port string) ([]net.Listener, error) {
	first, err := net.Listen("tcp4", "127.0.0.1:"+port)
	if err != nil {
		return nil, err
	}
	second, err := net.Listen("tcp6", "[::1]:"+port)
	switch {
	case errors.Is(err, syscall.EAFNOSUPPORT), errors.Is(err, syscall.EADDRNOTAVAIL): // nobody can have it
		return []net.Listener{first}, nil
	case err != nil:
		first.Close()
		return nil, err
	}
	return []net.Listener{first, second}, nil
}
