// SPDX-License-Identifier: MPL-2.0 AND MIT
//
// Device setup and the startup gate are adapted from the Windows helper of
// FuzeVPN for Windows (windows/amneziawg/tunnel_windows.go, MIT), itself
// adapted from amneziawg-windows/v3 v3.1.20260814; the statistics filter in
// stats.go comes from the same file. The adapted parts remain available under
// the MIT licence below. FuzeVPN's macOS changes and the rest of this file
// are under MPL-2.0.
//
// Copyright (C) 2019-2021 WireGuard LLC. All Rights Reserved.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy of
// this software and associated documentation files (the "Software"), to deal in
// the Software without restriction, including without limitation the rights to
// use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
// of the Software, and to permit persons to whom the Software is furnished to do
// so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

package main

import (
	"bytes"
	"context"
	"errors"
	"math"
	"net"
	"net/netip"
	"slices"
	"sync"
	"sync/atomic"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// openTunnelDevice wraps the provider's utun descriptor (utun_darwin.go)
// and returns the device with its interface index. Tests replace it.
var openTunnelDevice = openUtun

// runProbe is the AmneziaWG tunnel check. Tests replace it.
var runProbe = probeTunnel

// newTunnelBind opens the device's UDP sockets. Tests replace it so that no
// handshake leaves the machine.
var newTunnelBind = conn.NewStdNetBind

// probeWindow bounds the AmneziaWG tunnel check to the provider's startup
// window (AmneziaWgStartupWindow in WireGuardConnect.swift: 8 s for a fresh
// handshake, then 15 s for traffic), with a margin. Only that window reads
// its result: a check that never passed must not keep probing for the whole
// session. Tests shorten it.
var probeWindow = 25 * time.Second

// Leave time in the one-second startup budget for opening and configuring
// the device. A retry in the background has a wider window.
const initialLookupBudget = 500 * time.Millisecond
const pathLookupBudget = 2 * time.Second

// wallNow reads the wall clock without its monotonic part, which iOS stops
// while the phone sleeps. Tests replace it.
var wallNow = func() time.Time { return time.Now().Round(0) }

// expiryInterval is the least time between two expiries of the keys on the
// same sockets: a second expiry cancels the handshake the first one started.
const expiryInterval = time.Second

// initiationInterval is the least time between an initiation sent, lost with
// the closed sockets or not, and an expiry of the keys, which starts another
// one. The server ignores an initiation it gets within 20 ms of another, and
// the engine then stays silent for 5 s: the margin covers two networks of
// different delays.
const initiationInterval = 200 * time.Millisecond

// tunnelStatus is the Go side of fuze_tunnel_status.
type tunnelStatus struct {
	lastHandshake int64  // Unix seconds, 0 before the first handshake
	received      uint64 // bytes received from the configured peer
	sent          uint64 // bytes sent to the configured peer
	receivedData  uint64 // data messages of the peer, keepalives included
	sentData      uint64 // packets of the utun routed to the peer
	probePassed   int32  // AmneziaWG: 1 once the tunnel check passed (sticky)
	stoppedCode   int32  // 0 while running, else codeEngineStopped
}

type tunnel struct {
	kind      tunnelKind
	dev       *device.Device
	data      *dataCounters
	peerKey   string // hex, to filter the statistics
	ifIndex   uint32
	addresses []netip.Prefix
	resolvers []netip.Addr

	lifetime    context.Context
	cancel      context.CancelFunc
	probeDone   chan struct{}
	probePassed atomic.Bool

	stopping    atomic.Bool // fuze_tunnel_stop or fuze_stop_all took it
	selfStopped atomic.Bool // the device closed without being asked to

	lastMu sync.Mutex
	last   tunnelStatus // last complete statistics

	expiryMu   sync.Mutex
	lastExpiry time.Time // wall clock, guarded by expiryMu

	pathPending atomic.Bool
	pathWake    chan struct{} // one pending change, also interrupts backoff
	pathDone    chan struct{}
	events      <-chan tun.Event
	mtuEvents   chan tun.Event
	pathMu      sync.Mutex
	retryAfter  func(time.Duration) <-chan time.Time // time.After, controlled by tests
	// Guarded by pathMu once the tunnel runs: the profile's IPv4 address
	// (invalid when never re-resolved) and the address the peer uses.
	bind     *endpointBind
	origin   netip.Addr
	endpoint netip.AddrPort
}

// openTunnel runs steps 2 to 7 of the start sequence for a validated
// profile: utun, bind, configured device, Up, AmneziaWG probe, watcher.
func openTunnel(ctx context.Context, config *tunnelConfig, fd int32, relay *stealthInstance) (*tunnel, int32) {
	// No descriptor is held across a slow lookup. A late answer cannot
	// continue the start or change the address of a subsequent tunnel.
	endpoint, resolved := resolveTransport(ctx.Done(), initialLookupBudget, config.origin, config.endpoint)
	if ctx.Err() != nil {
		return nil, codeEngineStopped
	}
	config.endpoint = endpoint
	adapter, ifIndex, err := openTunnelDevice(fd)
	if err != nil {
		logCode(logError, logTunOpenFailed)
		return nil, codeTun
	}
	if ctx.Err() != nil {
		closeTunnelAdapter(adapter)
		return nil, codeEngineStopped
	}
	bind := &endpointBind{Bind: newTunnelBind(), endpoint: config.endpoint, relay: relay}
	uapi := config.uapi()
	data := &dataCounters{}
	mtuEvents := make(chan tun.Event, 1)
	counted := &countingTUN{Device: adapter, routes: config.allowedIPs, data: data, mtuEvents: mtuEvents}
	dev, err := newConfiguredDevice(counted, bind, uapi, data.logger())
	clear(uapi)
	failure := codeEngineConfig
	if err == nil && ctx.Err() == nil {
		failure = codeEngineStart
		err = dev.Up()
	}
	if err != nil || ctx.Err() != nil {
		close(mtuEvents)
		dev.Close()
		if ctx.Err() != nil {
			return nil, codeEngineStopped
		}
		return nil, failure
	}
	lifetime, cancel := context.WithCancel(context.Background())
	t := &tunnel{
		lifetime: lifetime, cancel: cancel,
		kind: config.kind, dev: dev, data: data, peerKey: config.peerHex(), ifIndex: ifIndex,
		addresses: config.addresses, resolvers: config.resolvers,
		bind: bind, origin: config.origin, endpoint: config.endpoint,
		pathWake: make(chan struct{}, 1), retryAfter: time.After,
		pathDone: make(chan struct{}), events: adapter.Events(), mtuEvents: mtuEvents,
	}
	if config.kind == kindAmneziaWG {
		// The tunnel's IPv4 host and resolvers: a profile always carries
		// that family, and the resolvers are IPv4 in both shapes. The check
		// ends at its first success, at stop, or after probeWindow.
		ctx, cancel := context.WithTimeout(lifetime, probeWindow)
		t.probeDone = make(chan struct{})
		addresses, resolvers := config.ipv4Addresses(), config.ipv4Resolvers()
		go func() {
			defer close(t.probeDone)
			defer cancel()
			if runProbe(ctx, ifIndex, addresses, resolvers) {
				t.probePassed.Store(true)
				logCode(logInfo, logProbePassed)
			}
		}()
	}
	go t.watchPaths(resolved)
	go func() {
		<-dev.Wait()
		if !t.stopping.Load() {
			// The device closes itself when its utun fails.
			t.cancel()
			t.selfStopped.Store(true)
		}
	}()
	return t, codeOK
}

func newConfiguredDevice(adapter tun.Device, bind conn.Bind, uapi []byte, logger *device.Logger) (*device.Device, error) {
	configured := make(chan struct{})
	engine := device.NewDevice(&startupTUN{Device: adapter, configured: configured}, bind, logger)
	// The endpoint is fixed by the profile: never adopt the source of an
	// incoming packet (endpointBind would refuse to send there anyway).
	engine.DisableSomeRoamingForBrokenMobileSemantics()
	err := engine.IpcSetOperation(bytes.NewReader(uapi))
	// Always release the reader, also on error, so that Close can return.
	close(configured)
	return engine, err
}

// dataCounters counts the data messages of a tunnel. The byte counters of
// the engine also hold the handshakes, which can still pass on a network that
// blocks the data. A server answers any data message within ten seconds, with
// a keepalive at least: only messages sent and never answered tell a blocked
// tunnel from an idle one.
type dataCounters struct {
	logs           deviceLog
	received, sent atomic.Uint64
	initiation     atomic.Pointer[time.Time] // last one sent, or due after an expiry
}

// The engine's log lines for a keepalive received, which never reaches the
// utun, and for a handshake initiation sent.
const (
	keepaliveFormat  = "%v - Receiving keepalive packet"
	initiationFormat = "%v - Sending handshake initiation"
)

func (c *dataCounters) logger() *device.Logger {
	logger := c.logs.logger()
	logger.Verbosef = func(format string, _ ...any) {
		switch format {
		case keepaliveFormat:
			c.received.Add(1)
		case initiationFormat:
			now := time.Now()
			c.initiation.Store(&now)
		}
	}
	return logger
}

// countingTUN counts the packets that cross the utun. One without a route to
// the peer is dropped by the engine (IPv6 of an IPv4 profile): it gets no
// answer and does not count.
type countingTUN struct {
	tun.Device
	routes    []netip.Prefix
	data      *dataCounters
	mtuEvents <-chan tun.Event
}

// The module's event reader ignores an error from Up. Let watchPaths
// serialize Up and Down with socket retries, and forward MTU changes only.
func (adapter *countingTUN) Events() <-chan tun.Event { return adapter.mtuEvents }

func (adapter *countingTUN) Close() error { return closeTunnelAdapter(adapter.Device) }

// Darwin's route listener closes the event channel itself. When Close
// shuts its socket, it may still be sending the last Up/Down and MTU
// notifications to a full queue. Make room even if watchPaths never ran.
func closeTunnelAdapter(adapter tun.Device) error {
	events := adapter.Events()
	err := adapter.Close()
	for range cap(events) {
		select {
		case _, ok := <-events:
			if !ok {
				return err
			}
		default:
			return err
		}
	}
	return err
}

func (adapter *countingTUN) Read(buffers [][]byte, sizes []int, offset int) (int, error) {
	n, err := adapter.Device.Read(buffers, sizes, offset)
	for i := range n {
		destination, ok := packetDestination(buffers[i][offset : offset+sizes[i]])
		if ok && slices.ContainsFunc(adapter.routes, func(route netip.Prefix) bool { return route.Contains(destination) }) {
			adapter.data.sent.Add(1)
		}
	}
	return n, err
}

func (adapter *countingTUN) Write(buffers [][]byte, offset int) (int, error) {
	adapter.data.received.Add(uint64(len(buffers)))
	return adapter.Device.Write(buffers, offset)
}

func packetDestination(packet []byte) (netip.Addr, bool) {
	switch {
	case len(packet) >= 20 && packet[0]>>4 == 4:
		return netip.AddrFrom4([4]byte(packet[16:20])), true
	case len(packet) >= 40 && packet[0]>>4 == 6:
		return netip.AddrFrom16([16]byte(packet[24:40])), true
	}
	return netip.Addr{}, false
}

// The pinned engine starts RoutineReadFromTUN inside NewDevice and computes
// the read offset (MessageTransportHeaderSize + S4) before its first Read,
// that is before IpcSet sets S4. Block that first Read until the profile is
// applied, then return an empty batch so that the reader computes the
// offset again. On darwin a wrong offset would also misplace the 4-byte
// address family header of the utun.
type startupTUN struct {
	tun.Device
	configured <-chan struct{}
}

func (adapter *startupTUN) Read(buffers [][]byte, sizes []int, offset int) (int, error) {
	if adapter.configured != nil {
		// Only RoutineReadFromTUN reads, from a single goroutine.
		<-adapter.configured
		adapter.configured = nil
		return 0, nil
	}
	return adapter.Device.Read(buffers, sizes, offset)
}

var errEndpointNotAuthorized = errors.New("endpoint not authorized")

// endpointBind sends only to the profile's endpoint. On iOS the
// provider's own sockets do not enter its tunnel, so the Windows outer
// route pinning (outboundBind) is not needed; the bind may be reopened by
// BindUpdate after a path change.
type endpointBind struct {
	conn.Bind
	mu       sync.RWMutex
	endpoint netip.AddrPort
	relay    *stealthInstance
	opened   bool
}

func (bind *endpointBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	bind.mu.Lock()
	defer bind.mu.Unlock()
	// Xray associates a UDP flow with its source port. A fresh port on
	// rebind avoids joining a session still winding down on the old path.
	if bind.relay != nil {
		port = 0
	}
	receive, actual, err := bind.Bind.Open(port)
	if err != nil {
		return nil, 0, err
	}
	if bind.relay != nil && !bind.relay.guard.setSource(actual) {
		bind.Bind.Close()
		return nil, 0, net.ErrClosed
	}
	bind.opened = true
	return receive, actual, nil
}

func (bind *endpointBind) Close() error {
	bind.mu.Lock()
	defer bind.mu.Unlock()
	if bind.opened && bind.relay != nil {
		// Invalidate the sender before releasing its UDP port. The listener
		// stays up, but a path change must retire the old TCP connections.
		bind.relay.guard.setSource(0)
		bind.relay.target.resetConnections(false)
	}
	bind.opened = false
	return bind.Bind.Close()
}

func (bind *endpointBind) isOpen() bool {
	bind.mu.RLock()
	defer bind.mu.RUnlock()
	return bind.opened
}

// setEndpoint authorizes the peer's new address in place of the old one.
func (bind *endpointBind) setEndpoint(endpoint netip.AddrPort) {
	bind.mu.Lock()
	bind.endpoint = endpoint
	bind.mu.Unlock()
}

// StdNetBind exposes the exact address and port. Compare both without
// formatting a string for every outbound batch.
func matchesEndpoint(endpoint conn.Endpoint, want netip.AddrPort) bool {
	if dst, ok := endpoint.(*conn.StdNetEndpoint); ok {
		return dst != nil && dst.AddrPort == want
	}
	return endpoint != nil && endpoint.DstToString() == want.String()
}

func (bind *endpointBind) Send(buffers [][]byte, endpoint conn.Endpoint) error {
	bind.mu.RLock()
	defer bind.mu.RUnlock()
	if !bind.opened {
		return net.ErrClosed
	}
	if !bind.endpoint.IsValid() || !matchesEndpoint(endpoint, bind.endpoint) {
		return errEndpointNotAuthorized
	}
	return bind.Bind.Send(buffers, endpoint)
}

// status reads the configured peer's counters (one UAPI get, filtered).
func (t *tunnel) status() (tunnelStatus, int32) {
	if !t.selfStopped.Load() {
		stats := peerStats{key: t.peerKey}
		if t.dev.IpcGetOperation(&stats) == nil && stats.complete() {
			current := tunnelStatus{
				lastHandshake: int64(min(stats.handshake, math.MaxInt64)),
				received:      stats.received,
				sent:          stats.sent,
				receivedData:  t.data.received.Load(),
				sentData:      t.data.sent.Load(),
			}
			if t.probePassed.Load() {
				current.probePassed = 1
			}
			t.lastMu.Lock()
			t.last = current
			t.lastMu.Unlock()
			return current, codeOK
		}
		if !t.selfStopped.Load() {
			return tunnelStatus{}, codeEngineStats
		}
	}
	// A device that closed itself has no peer left: report its last
	// counters with the stop code, the equivalent of "ERROR engine_stopped".
	t.lastMu.Lock()
	stopped := t.last
	t.lastMu.Unlock()
	if t.probePassed.Load() {
		stopped.probePassed = 1
	}
	stopped.stoppedCode = codeEngineStopped
	return stopped, codeOK
}

func (t *tunnel) solicit() {
	if t.lifetime.Err() == nil {
		t.renewStaleSession(expiryInterval)
		solicit(t.lifetime, t.ifIndex, t.addresses, t.resolvers)
	}
}

// sessionStale tells whether the last handshake is older than RekeyAfterTime
// by the wall clock. The engine ages its keys on a clock that stops during
// sleep: after a wake it would keep sending with a key the server already
// refuses, and only notice 15 s later. A handshake time in the future (clock
// set back) says nothing about the age: renew as well.
func (t *tunnel) sessionStale() bool {
	status, code := t.status()
	if code != codeOK || status.stoppedCode != 0 || status.lastHandshake == 0 {
		return false
	}
	age := wallNow().Sub(time.Unix(status.lastHandshake, 0))
	return age < 0 || age >= device.RekeyAfterTime
}

// expireStaleSession forces a new handshake for a stale session, unless its
// keys already expired less than `interval` ago. While an initiation is less
// than initiationInterval old, it leaves the keys alone and returns the time
// left to wait.
func (t *tunnel) expireStaleSession(interval time.Duration) time.Duration {
	t.expiryMu.Lock()
	defer t.expiryMu.Unlock()
	if !t.sessionStale() || t.lifetime.Err() != nil {
		return 0
	}
	now := wallNow()
	if since := now.Sub(t.lastExpiry); since >= 0 && since < interval {
		return 0
	}
	var key device.NoisePublicKey
	if key.FromHex(t.peerKey) != nil {
		return 0
	}
	peer := t.dev.LookupPeer(key)
	if peer == nil {
		return 0
	}
	// Last check: any packet of the user can start a handshake meanwhile.
	if last := t.data.initiation.Load(); last != nil {
		if wait := initiationInterval - time.Since(*last); wait > 0 {
			return wait
		}
	}
	peer.ExpireCurrentKeypairs()
	t.lastExpiry = now
	// The next packet starts one: a path change right behind a wake must not
	// expire the keys again under it.
	started := time.Now()
	t.data.initiation.Store(&started)
	return 0
}

// renewStaleSession expires a stale session once the server accepts another
// initiation. It waits outside expiryMu: an answer that arrives meanwhile
// completes the first handshake, and the session is no longer stale.
func (t *tunnel) renewStaleSession(interval time.Duration) {
	for {
		wait := t.expireStaleSession(interval)
		if wait <= 0 {
			return
		}
		select {
		case <-t.lifetime.Done():
			return
		case <-time.After(wait):
		}
	}
}

// Coalesce a burst of path changes. Only the worker clears pathPending,
// after consuming the wakeup, so sending to the one-slot channel never blocks.
func (t *tunnel) pathChanged() {
	if !t.pathPending.Swap(true) {
		t.pathWake <- struct{}{}
	}
}

func bindRetryDelay(failures int) time.Duration {
	if failures < 10 {
		return 500 * time.Millisecond
	}
	return min(30*time.Second, time.Second<<min(failures-10, 5))
}

// BindUpdate reports success without opening anything on a down device.
// Up retries the whole activation and starts the peer after a failed Up.
// The path worker calls this only while the interface is supposed to be up.
func (t *tunnel) ensureBound() bool {
	if t.bind.isOpen() {
		return true
	}
	return !t.stopping.Load() && t.dev.Up() == nil && t.bind.isOpen()
}

// BindUpdate closes the old sockets even if opening their replacements
// fails. Keep retrying for this tunnel's lifetime, without holding pathMu
// between attempts. A new path immediately restarts resolution and backoff.
func (t *tunnel) watchPaths(resolved bool) {
	defer close(t.pathDone)
	defer close(t.mtuEvents)
	var retry <-chan time.Time
	failures := 0
	needsBind := false
	down := false
	if !resolved {
		failures = 1
		retry = time.After(bindRetryDelay(failures))
	}
	for {
		wake := false
		select {
		case <-t.dev.Wait():
			return
		case event, ok := <-t.events:
			if !ok {
				t.events = nil
				continue
			}
			if event&tun.EventMTUUpdate != 0 {
				// The module reads the current MTU, one queued signal is enough.
				select {
				case t.mtuEvents <- tun.EventMTUUpdate:
				default:
				}
			}
			if event&tun.EventDown != 0 {
				down = true
				retry = nil
				t.dev.Down()
				continue
			}
			if event&tun.EventUp == 0 || !down {
				continue
			}
			down = false
			needsBind = true
			failures = 0
		case <-t.pathWake:
			wake = true
			needsBind = true
			failures = 0
		case <-retry:
			if t.pathPending.Load() {
				continue
			}
		}
		t.pathMu.Lock()
		if wake {
			t.pathPending.Store(false)
		}
		if down {
			t.pathMu.Unlock()
			continue
		}
		// NAT64 synthesis may be unavailable until the network finishes
		// coming up, without a second change notification from iOS.
		previous := t.endpoint
		resolved = t.refreshEndpoint()
		if t.stopping.Load() || t.selfStopped.Load() {
			t.pathMu.Unlock()
			return
		}
		if t.pathPending.Load() {
			t.pathMu.Unlock()
			continue
		}
		// If only the lookup failed, keep working sockets while the answer
		// is unavailable and when it confirms the current address.
		if !needsBind && previous != t.endpoint {
			needsBind = true
			failures = 0
		}
		if needsBind {
			if t.dev.BindUpdate() == nil && t.ensureBound() {
				// The answer to a handshake started on the closed sockets
				// is lost: renew whatever the last expiry.
				t.renewStaleSession(0)
				if t.lifetime.Err() == nil {
					t.dev.SendKeepalivesToPeersWithCurrentKeypair()
				}
				needsBind = false
				failures = 0
			} else {
				t.data.logs.report(logWarn, logWGBind)
			}
		}
		retry = nil
		if needsBind || !resolved {
			failures++
			retry = t.retryAfter(bindRetryDelay(failures))
		}
		t.pathMu.Unlock()
	}
}

// refreshEndpoint moves the peer to the address the current path gives for
// the profile's IPv4 endpoint (pathMu held). A refused update keeps the
// previous address and leaves resolution pending.
func (t *tunnel) refreshEndpoint() bool {
	if !t.origin.IsValid() || t.stopping.Load() || t.selfStopped.Load() {
		return true
	}
	next, resolved := resolveTransport(t.dev.Wait(), pathLookupBudget, t.origin, t.endpoint)
	// Only this worker clears pathPending. Another wake during resolution
	// supersedes the answer, even when the new path cannot resolve yet.
	if next == t.endpoint || t.pathPending.Load() || t.stopping.Load() || t.selfStopped.Load() {
		return resolved
	}
	t.bind.setEndpoint(next)
	update := "public_key=" + t.peerKey + "\nupdate_only=true\nendpoint=" + next.String() + "\n"
	if t.dev.IpcSet(update) != nil {
		t.bind.setEndpoint(t.endpoint)
		return false
	}
	t.endpoint = next
	return true
}

// stop is idempotent: cancel the probe, close the device (which closes the
// duplicated utun descriptor), then wait briefly for the probe to return.
func (t *tunnel) stop() {
	if !t.stopping.CompareAndSwap(false, true) {
		return
	}
	t.cancel()
	t.dev.Close()
	<-t.pathDone
	if t.probeDone != nil {
		timer := time.NewTimer(2 * time.Second)
		select {
		case <-t.probeDone:
		case <-timer.C:
		}
		timer.Stop()
	}
}
