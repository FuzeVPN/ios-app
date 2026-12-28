// SPDX-License-Identifier: MPL-2.0

package main

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"runtime"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/transport/internet"
)

// Xray's system dialer is process-wide. The extension is long-lived, so
// one dialer is installed once and holds the target of the live relay;
// without a relay every dial is refused. Only the exact numeric TCP entry
// of the relay's profile can be reached, or for an IPv4 entry the address a
// NAT64 network synthesized for it (port of stealth_dialer_windows.go).

var (
	errDialRefused        = errors.New("no stealth entry")
	errInvalidDestination = errors.New("invalid entry destination")
	errConnectionLimit    = errors.New("entry connection limit")
	errEntryClosed        = errors.New("entry closed")
)

type stealthDialer struct {
	target atomic.Pointer[stealthTarget]
}

var (
	globalStealthDialer  stealthDialer
	installStealthDialer sync.Once
	dialRefusedLog       rateLimit
	bindFailedLog        rateLimit
)

// useStealthDialer installs the dialer before the first Xray instance
// exists: Xray reads the global without synchronization.
func useStealthDialer() {
	installStealthDialer.Do(func() { internet.UseAlternativeSystemDialer(&globalStealthDialer) })
}

func (*stealthDialer) DestIpAddress() net.IP { return nil }

func (d *stealthDialer) Dial(ctx context.Context, _ xnet.Address, dest xnet.Destination,
	_ *internet.SocketConfig) (net.Conn, error) {
	target := d.target.Load()
	if target == nil {
		refusedDial()
		return nil, errDialRefused
	}
	return target.dial(ctx, dest)
}

func refusedDial() {
	if dialRefusedLog.allow(time.Second) {
		logCode(logWarn, logXrayDialRefused)
	}
}

// stealthTarget is the entry of one relay: its address, its connection
// slots, its interface pinning and the connections it opened.
type stealthTarget struct {
	remote  netip.AddrPort
	boundIf uint32
	control func(network, address string, c syscall.RawConn) error
	openTCP func(context.Context, string, string) (net.Conn, error)
	slots   chan struct{}

	mu      sync.Mutex
	closed  bool
	nextID  uint64
	opening map[uint64]context.CancelFunc
	conns   map[uint64]func() error
}

func newStealthTarget(remote netip.AddrPort, max int, boundIf uint32) (*stealthTarget, error) {
	if !validStealthIP(remote.Addr()) || remote.Port() == 0 || max < 1 || max > 3 {
		return nil, errInvalidConfig
	}
	return newTarget(remote, max, boundIf), nil
}

func newTarget(remote netip.AddrPort, max int, boundIf uint32) *stealthTarget {
	target := &stealthTarget{remote: remote, boundIf: boundIf, slots: make(chan struct{}, max),
		opening: make(map[uint64]context.CancelFunc), conns: make(map[uint64]func() error)}
	if boundIf != 0 {
		target.control = bindToInterface(boundIf)
	}
	dialer := net.Dialer{Control: target.bind, Timeout: 4 * time.Second,
		KeepAliveConfig: net.KeepAliveConfig{Enable: true, Idle: 45 * time.Second, Interval: 45 * time.Second}}
	target.openTCP = dialer.DialContext
	return target
}

// bind pins the entry socket to the physical interface chosen by the
// extension (IP_BOUND_IF / IPV6_BOUND_IF). Without one (index 0) the
// provider's own sockets already stay outside its tunnel.
func (t *stealthTarget) bind(network, address string, c syscall.RawConn) error {
	if t.control == nil {
		return nil
	}
	if err := t.control(network, address, c); err != nil {
		if bindFailedLog.allow(time.Second) {
			logCode(logWarn, logXrayBindFailed)
		}
		return err
	}
	return nil
}

func (t *stealthTarget) dial(ctx context.Context, dest xnet.Destination) (net.Conn, error) {
	// Ignore proxy-supplied socket options. Only the exact numeric TCP
	// destination of the profile can leave the machine.
	if dest.Network != xnet.Network_TCP || dest.Address == nil || !dest.Address.Family().IsIP() ||
		!dest.Address.IP().Equal(t.remote.Addr().AsSlice()) || uint16(dest.Port) != t.remote.Port() {
		refusedDial()
		return nil, errInvalidDestination
	}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	path, _ := ctx.Value(stealthSourceEpochKey{}).(*stealthSourceEpoch)
	id, err := t.reserve(path, cancel)
	if err != nil {
		return nil, err
	}
	// An IPv4 entry is reached through the NAT64 address of the current path.
	remote, _ := resolveTransport(ctx.Done(), pathLookupBudget, t.remote.Addr(), t.remote)
	if err := ctx.Err(); err != nil {
		t.track(id, nil)
		return nil, err
	}
	network := "tcp4"
	if remote.Addr().Is6() {
		network = "tcp6"
	}
	conn, err := t.openTCP(ctx, network, remote.String())
	closeOnce := t.track(id, conn)
	if err != nil {
		return nil, err
	}
	if closeOnce == nil {
		conn.Close()
		return nil, errEntryClosed
	}
	// Xray can abandon a failed REALITY handshake without closing it.
	// Count pending and open sockets until Close, including a GC close.
	bounded := &stealthConn{conn, closeOnce}
	runtime.AddCleanup(bounded, func(release func() error) { _ = release() }, closeOnce)
	return bounded, nil
}

// Register the reservation and its cancellation together. A path change
// must be able to cancel even an XHTTP request detached from its session.
func (t *stealthTarget) reserve(path *stealthSourceEpoch, cancel context.CancelFunc) (uint64, error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	// The guard retires the path before resetConnections takes this lock.
	// An earlier reservation is reset, a later one cannot take a new slot.
	if t.closed || (path != nil && path.retired.Load()) {
		return 0, errEntryClosed
	}
	select {
	case t.slots <- struct{}{}:
	default:
		return 0, errConnectionLimit
	}
	id := t.nextID
	t.nextID++
	t.opening[id] = cancel
	return id, nil
}

// Transfer a reservation to its socket, or release it if the open failed.
// If a reset already released it, the caller must close any late socket
// without consuming a slot on the new path. Keep the wrapper out of the
// returned function so that a cleanup can still collect it.
func (t *stealthTarget) track(id uint64, conn net.Conn) func() error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if _, current := t.opening[id]; !current {
		return nil
	}
	delete(t.opening, id)
	if conn == nil {
		<-t.slots
		return nil
	}
	closeOnce := sync.OnceValue(func() error {
		err := conn.Close()
		<-t.slots
		t.mu.Lock()
		delete(t.conns, id)
		t.mu.Unlock()
		return err
	})
	t.conns[id] = closeOnce
	return closeOnce
}

// close refuses later connections and closes every open one, pooled XHTTP
// connections included. Call it after the relay's sessions are cancelled.
func (t *stealthTarget) close() {
	t.resetConnections(true)
}

// A rebind releases all slots without retiring the target. Do not wait
// for old-path TCP opens to return before admitting the next path.
func (t *stealthTarget) resetConnections(stop bool) {
	t.mu.Lock()
	t.closed = t.closed || stop
	for id, cancel := range t.opening {
		delete(t.opening, id)
		cancel()
		<-t.slots
	}
	closers := make([]func() error, 0, len(t.conns))
	for _, closer := range t.conns {
		closers = append(closers, closer)
	}
	t.mu.Unlock()
	for _, closer := range closers {
		_ = closer()
	}
}

type stealthConn struct {
	net.Conn
	closeOnce func() error
}

func (c *stealthConn) Close() error { return c.closeOnce() }

// Keep the wrapper (and its cleanup) alive while the underlying socket is
// still serving a blocking operation, even if it is the last one.
func (c *stealthConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	runtime.KeepAlive(c)
	return n, err
}

func (c *stealthConn) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	runtime.KeepAlive(c)
	return n, err
}
