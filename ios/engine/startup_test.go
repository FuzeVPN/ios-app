// SPDX-License-Identifier: MPL-2.0

package main

import (
	"context"
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// Hold one system response until after cancellation or timeout. Later
// requests see a different path, so adopting the stale answer is observable.
func holdLiteralLookup(t *testing.T, at int32) (<-chan struct{}, func()) {
	t.Helper()
	entered, release := make(chan struct{}), make(chan struct{})
	unblock := sync.OnceFunc(func() { close(release) })
	previous := lookupIPv4Literal
	var calls atomic.Int32
	lookupIPv4Literal = func(origin netip.Addr) []netip.Addr {
		n := calls.Add(1)
		switch {
		case n < at:
			return []netip.Addr{origin}
		case n == at:
			close(entered)
			<-release
			return []netip.Addr{netip.MustParseAddr("64:ff9b::c633:6407")}
		default:
			return []netip.Addr{netip.MustParseAddr("2001:db8:64::c633:6407")}
		}
	}
	t.Cleanup(func() {
		unblock()
		lookupIPv4Literal = previous
	})
	return entered, unblock
}

func TestStopDuringLookup(t *testing.T) {
	for _, step := range []string{"startup", "path change"} {
		t.Run(step, func(t *testing.T) {
			at := int32(1)
			if step == "path change" {
				at = 2
			}
			entered, release := holdLiteralLookup(t, at)
			opened := useTestDevices(t, 0, func(context.Context) bool { return false })
			bind := &busyBind{Bind: newDiscardBind()}
			newTunnelBind = func() conn.Bind { return bind }
			result := make(chan int32, 1)
			go func() { result <- tunnelStart(kindWireGuard, 7, []byte(wgFixture)) }()
			var device *testTUN
			if step == "path change" {
				h := <-result
				if h < 0 || tunnelPathChanged(h) != codeOK {
					t.Fatal("could not start a path change")
				}
				device = <-opened
			}
			select {
			case <-entered:
			case <-time.After(5 * time.Second):
				t.Fatal("the lookup was not started")
			}
			stopAll()
			if step == "startup" {
				if code := <-result; code != codeEngineStopped {
					t.Fatalf("the cancelled lookup resulted in %d", code)
				}
			} else {
				select {
				case <-device.closed:
				default:
					t.Fatal("descriptor still open at stop completion")
				}
			}
			if len(opened) != 0 || bind.opens.Load() != at-1 {
				t.Fatal("the pending lookup acquired an interface or transport")
			}
			h := tunnelStart(kindWireGuard, 7, []byte(wgFixture))
			if h < 0 {
				t.Fatalf("the next tunnel was refused: %d", h)
			}
			release()
			eventually(t, "the old lookup to finish", func() bool { return len(pendingLiterals) == 0 })
			if bind.opens.Load() != at || tunnelEndpoint(t, h) != "[2001:db8:64::c633:6407]:51820" {
				t.Fatal("the late lookup opened a socket or changed the next tunnel")
			}
		})
	}
}

func TestLookupTimeoutKeepsBackgroundRecovery(t *testing.T) {
	_, release := holdLiteralLookup(t, 1)
	useTestDevices(t, 0, func(context.Context) bool { return false })
	result := make(chan int32, 1)
	go func() { result <- tunnelStart(kindWireGuard, 7, []byte(wgFixture)) }()
	var h int32
	select {
	case h = <-result:
		if h < 0 {
			t.Fatalf("startup failed: %d", h)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("startup waited for the blocked system resolver")
	}
	eventually(t, "a fresh answer without a path change", func() bool {
		return tunnelEndpoint(t, h) == "[2001:db8:64::c633:6407]:51820"
	})
	release()
	eventually(t, "all lookup slots to be released", func() bool { return len(pendingLiterals) == 0 })
	if tunnelEndpoint(t, h) != "[2001:db8:64::c633:6407]:51820" {
		t.Fatal("the timed-out reply replaced the fresher answer")
	}
}

func TestLookupLimitAcrossRestarts(t *testing.T) {
	entered := make(chan struct{}, cap(pendingLiterals)+1)
	reply := make(chan struct{})
	release := sync.OnceFunc(func() { close(reply) })
	previous := lookupIPv4Literal
	lookupIPv4Literal = func(origin netip.Addr) []netip.Addr {
		entered <- struct{}{}
		<-reply
		return []netip.Addr{origin}
	}
	defer func() {
		release()
		lookupIPv4Literal = previous
	}()
	current := netip.MustParseAddrPort("198.51.100.7:51820")
	for range cap(pendingLiterals) {
		stop := make(chan struct{})
		done := make(chan struct{})
		go func() {
			resolveTransport(stop, time.Minute, current.Addr(), current)
			close(done)
		}()
		select {
		case <-entered:
		case <-time.After(5 * time.Second):
			t.Fatal("lookup did not start")
		}
		close(stop)
		<-done
	}
	if next, ok := resolveTransport(nil, time.Second, current.Addr(), current); ok || next != current || len(entered) != 0 {
		t.Fatal("a saturated resolver must defer the next lookup")
	}
	release()
	eventually(t, "old lookup slots to be released", func() bool { return len(pendingLiterals) == 0 })
	if next, ok := resolveTransport(nil, time.Second, current.Addr(), current); !ok || next != current {
		t.Fatal("the resolver did not resume after the previous lookups finished")
	}
}

// Model the Darwin route listener, which can still be sending the final
// pair of events to a full buffer when its socket is closed.
type queuedInterface struct {
	tun.Device
	events chan tun.Event
}

func (adapter *queuedInterface) Events() <-chan tun.Event { return adapter.events }

func TestInterfaceStopWithFullEventQueue(t *testing.T) {
	events := make(chan tun.Event, 10)
	for range cap(events) {
		events <- tun.EventMTUUpdate
	}
	adapter := &countingTUN{Device: &queuedInterface{Device: newTestTUN(), events: events}}
	done := make(chan struct{})
	go func() {
		events <- tun.EventDown
		events <- tun.EventMTUUpdate
		close(events)
		close(done)
	}()
	if err := adapter.Close(); err != nil {
		t.Fatal(err)
	}
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("route listener still blocked on its event queue")
	}
}

// Pause a real bind transition at a chosen point. The underlying test bind
// discards traffic, so no remote endpoint is contacted.
type heldBind struct {
	conn.Bind
	onClose bool
	opened  bool
	entered chan struct{}
	release chan struct{}
}

func (b *heldBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	if !b.onClose {
		close(b.entered)
		<-b.release
	}
	b.opened = true
	return b.Bind.Open(port)
}

func (b *heldBind) Close() error {
	if b.onClose && b.opened {
		close(b.entered)
		<-b.release
	}
	b.opened = false
	return b.Bind.Close()
}

func TestStopDuringBindChange(t *testing.T) {
	for _, step := range []string{"opening", "closing"} {
		t.Run(step, func(t *testing.T) {
			opened := useTestDevices(t, 0, func(context.Context) bool { return false })
			b := &heldBind{Bind: newDiscardBind(), onClose: step == "closing",
				entered: make(chan struct{}), release: make(chan struct{})}
			newTunnelBind = func() conn.Bind { return b }
			unblock := sync.OnceFunc(func() { close(b.release) })
			defer unblock()
			result := make(chan int32, 1)
			go func() { result <- tunnelStart(kindWireGuard, 7, []byte(wgFixture)) }()
			if b.onClose {
				h := <-result
				if h < 0 {
					t.Fatal(h)
				}
				go tunnelStop(h)
			}
			select {
			case <-b.entered:
			case <-time.After(5 * time.Second):
				t.Fatal("did not reach the expected bind operation")
			}
			stopped := make(chan struct{})
			go func() { stopAll(); close(stopped) }()
			eventually(t, "shutdown to start", func() bool {
				engine.Lock()
				defer engine.Unlock()
				return engine.draining != nil
			})
			if code := tunnelStart(kindWireGuard, 7, []byte(wgFixture)); code != codeBusy {
				t.Fatalf("another start during cleanup returned %d", code)
			}
			unblock()
			<-stopped
			if b.opened {
				t.Fatal("stop completed while UDP was still open")
			}
			select {
			case <-(<-opened).closed:
			default:
				t.Fatal("stop completed before the utun was released")
			}
			if !b.onClose && <-result != codeEngineStopped {
				t.Fatal("cancelled startup returned a live handle")
			}
			newTunnelBind = newDiscardBind
			if h := tunnelStart(kindWireGuard, 7, []byte(wgFixture)); h < 0 {
				t.Fatalf("cleanup left the engine busy: %d", h)
			}
		})
	}
}
