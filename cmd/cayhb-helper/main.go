// The network part of cayhb remote. The Mac app starts it; it is not meant to be run by hand.
package main

import (
	"context"
	"fmt"
	"net"
	"os"

	"github.com/hoangbacay/cayhb-remote/internal/helper"
)

const address = "127.0.0.1:8787"

var origin = "http://localhost:8787" // the iPhone test is built for a page behind TLS, as Safari wants

func main() {
	os.Clearenv() // libraries read debug switches from it
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run() error {
	listener, err := net.Listen("tcp4", address)
	if err != nil {
		return err
	}
	return helper.Run(context.Background(), helper.Config{Origin: origin, Listener: listener, Log: os.Stderr}, os.Stdin, os.Stdout)
}
