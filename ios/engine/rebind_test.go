// SPDX-License-Identifier: MPL-2.0

package main

import (
	"context"
	"errors"
	"fmt"
	"sync/atomic"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// Keep the initial loopback connection and reject only the next N opens.
type busyBind struct {
	conn.Bind
	failures int32
	opens    atomic.Int32
}

func (b *busyBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	n := b.opens.Add(1)
	if n > 1 && n <= b.failures+1 {
		return nil, 0, errors.New("temporary bind failure")
	}
	return b.Bind.Open(port)
}

func TestBindRetryDelay(t *testing.T) {
	for failures, want := range map[int]time.Duration{
		1: 500 * time.Millisecond, 9: 500 * time.Millisecond,
		10: time.Second, 11: 2 * time.Second, 12: 4 * time.Second,
		13: 8 * time.Second, 14: 16 * time.Second, 15: 30 * time.Second,
		1000: 30 * time.Second,
	} {
		if got := bindRetryDelay(failures); got != want {
			t.Errorf("%d failures: got %v, want %v", failures, got, want)
		}
	}
}

// Never race the host scheduler against a real 500 ms timer. A notification
// means the worker is about to wait and no longer owns an open socket.
func holdRetries(t *testing.T, live *tunnel) func() chan<- time.Time {
	pending := make(chan chan time.Time, 1)
	live.pathMu.Lock()
	live.retryAfter = func(time.Duration) <-chan time.Time {
		tick := make(chan time.Time, 1)
		pending <- tick
		return tick
	}
	live.pathMu.Unlock()
	return func() chan<- time.Time {
		t.Helper()
		select {
		case tick := <-pending:
			return tick
		case <-time.After(5 * time.Second):
			t.Fatal("no retry scheduled")
			return nil
		}
	}
}

func TestRebindRefreshesNAT64WithoutAnotherPathChange(t *testing.T) {
	for _, scenario := range []struct {
		name     string
		failures int32
	}{
		{"socket unavailable", 1},
		{"socket available", 0},
	} {
		t.Run(scenario.name, func(t *testing.T) {
			checkDelayedNAT64(t, scenario.failures)
		})
	}
}

func TestFirstLookupCanRecoverWithoutAPathChange(t *testing.T) {
	set := useLiteralAnswers(t)
	useTestDevices(t, 0, func(context.Context) bool { return true })
	handle := tunnelStart(kindWireGuard, 7, []byte(wgFixture))
	if handle < 0 {
		t.Fatalf("start failed: %d", handle)
	}
	set("64:ff9b::c633:6407")
	eventually(t, "delayed NAT64 answer", func() bool {
		return tunnelEndpoint(t, handle) == "[64:ff9b::c633:6407]:51820"
	})
}

func checkDelayedNAT64(t *testing.T, failures int32) {
	t.Helper()
	set := useLiteralAnswers(t, "198.51.100.7")
	useTestDevices(t, 0, func(context.Context) bool { return true })
	bind := &busyBind{Bind: newDiscardBind(), failures: failures}
	newTunnelBind = func() conn.Bind { return bind }
	handle := tunnelStart(kindWireGuard, 7, []byte(wgFixture))
	if handle < 0 {
		t.Fatalf("start failed: %d", handle)
	}
	live := lookupTunnel(handle)
	next := holdRetries(t, live)
	set()
	live.pathChanged()
	retry := next()
	if failures == 0 {
		// An unrelated answer cannot move the peer or close a usable socket.
		set("2001:db8::1")
		retry <- time.Now()
		retry = next()
		if got := bind.opens.Load(); got != 2 {
			t.Fatalf("lookup alone caused %d opens, expected 2", got)
		}
	}
	set("64:ff9b::c633:6407")
	retry <- time.Now()
	eventually(t, "successful rebind", func() bool { return bind.opens.Load() == 3 })
	live.pathMu.Lock()
	defer live.pathMu.Unlock()
	const want = "[64:ff9b::c633:6407]:51820"
	if got := tunnelEndpoint(t, handle); got != want {
		t.Fatalf("reopened with %s, expected %s", got, want)
	}
	live.bind.mu.RLock()
	defer live.bind.mu.RUnlock()
	if !live.bind.opened || live.bind.endpoint.String() != want {
		t.Fatalf("bind opened=%v for %s", live.bind.opened, live.bind.endpoint)
	}
}

func TestTunnelRecoversAfterTenFailedRebinds(t *testing.T) {
	bind := &busyBind{Bind: conn.NewStdNetBind(), failures: 10}
	session := openTestSessionWithBind(t, kindWireGuard, bind)
	next := holdRetries(t, session.tunnel)
	session.tunnel.pathChanged()
	// No second path notification, no client packet to trigger recovery.
	for range 10 {
		next() <- time.Now()
	}
	eventually(t, "the eleventh rebind", func() bool { return bind.opens.Load() >= 12 })
	session.settled()
	if got := bind.opens.Load(); got != 12 {
		t.Fatalf("got %d opens, want initial open, 10 failures and one success", got)
	}
	session.exchange(5 * time.Second)
}

func TestPendingRebindIsCancelled(t *testing.T) {
	for _, action := range []string{"stop", "new path"} {
		t.Run(action, func(t *testing.T) {
			bind := &busyBind{Bind: conn.NewStdNetBind(), failures: 1}
			session := openTestSessionWithBind(t, kindAmneziaWG, bind)
			next := holdRetries(t, session.tunnel)
			session.tunnel.pathChanged()
			stale := next()
			session.settled()
			if got := bind.opens.Load(); got != 2 {
				t.Fatalf("expected one failed rebind, got %d opens", got)
			}
			var want int32
			switch action {
			case "stop":
				session.tunnel.stop()
				stale <- time.Now()
				want = 2
			case "new path":
				session.tunnel.pathChanged()
				session.settled()
				stale <- time.Now()
				session.exchange(5 * time.Second)
				want = 3
			}
			if got := bind.opens.Load(); got != want {
				t.Fatalf("superseded retry ran: got %d opens, want %d", got, want)
			}
		})
	}
}

// Events are unbuffered. Acceptance of the next event proves the path
// worker has finished handling this one.
func (s *testSession) signalInterface(event tun.Event) {
	s.Helper()
	for _, signal := range []tun.Event{event, tun.EventMTUUpdate} {
		select {
		case s.client.events <- signal:
		case <-time.After(5 * time.Second):
			s.Fatal("the path worker did not consume an interface event")
		}
	}
}

func TestInterfaceRecovery(t *testing.T) {
	for _, kind := range []tunnelKind{kindWireGuard, kindAmneziaWG} {
		for _, failures := range []int32{0, 1, 10} {
			t.Run(fmt.Sprintf("protocol-%d/errors-%d", kind, failures), func(t *testing.T) {
				bind := &busyBind{Bind: conn.NewStdNetBind(), failures: failures}
				session := openTestSessionWithBind(t, kind, bind)
				live := session.tunnel
				next := holdRetries(t, live)
				session.signalInterface(tun.EventUp)
				session.signalInterface(tun.EventDown)
				live.pathChanged()
				session.settled()
				if live.bind.isOpen() || bind.opens.Load() != 1 {
					t.Fatal("a path change reopened an interface that was still down")
				}
				session.signalInterface(tun.EventUp)
				// No network notification and no outbound traffic to wake it.
				for range failures {
					next() <- time.Now()
				}
				eventually(t, "a working socket after reactivation", live.bind.isOpen)
				session.settled()
				if got := bind.opens.Load(); got != failures+2 {
					t.Fatalf("got %d opens after %d temporary failures", got, failures)
				}
				session.exchange(5 * time.Second)
			})
		}
	}
}

// Exercise the path signal on its own when a failed activation has
// already left the module down. No interface event is pending.
func TestInterfaceRecoveryFromPathAlone(t *testing.T) {
	for _, kind := range []tunnelKind{kindWireGuard, kindAmneziaWG} {
		t.Run(fmt.Sprintf("protocol-%d", kind), func(t *testing.T) {
			bind := &busyBind{Bind: conn.NewStdNetBind(), failures: 1}
			session := openTestSessionWithBind(t, kind, bind)
			live := session.tunnel
			if err := live.dev.Down(); err != nil {
				t.Fatal(err)
			}
			if live.dev.Up() == nil || live.bind.isOpen() {
				t.Fatal("expected one failed reactivation")
			}
			live.pathChanged()
			session.settled()
			if !live.bind.isOpen() || bind.opens.Load() != 3 {
				t.Fatal("the path change did not reactivate the device")
			}
			session.exchange(5 * time.Second)
		})
	}
}

func TestInterfaceRetryIsSuperseded(t *testing.T) {
	for _, action := range []string{"stop", "down", "new path"} {
		t.Run(action, func(t *testing.T) {
			bind := &busyBind{Bind: conn.NewStdNetBind(), failures: 1}
			session := openTestSessionWithBind(t, kindWireGuard, bind)
			live := session.tunnel
			next := holdRetries(t, live)
			session.signalInterface(tun.EventDown)
			session.signalInterface(tun.EventUp)
			stale := next()
			switch action {
			case "stop":
				live.stop()
				stale <- time.Now()
				if live.bind.isOpen() || bind.opens.Load() != 2 {
					t.Fatal("a stopped tunnel reopened its socket")
				}
				return
			case "down":
				session.signalInterface(tun.EventDown)
				stale <- time.Now()
				session.signalInterface(tun.EventMTUUpdate)
				if live.bind.isOpen() || bind.opens.Load() != 2 {
					t.Fatal("a cancelled retry reactivated a disabled interface")
				}
				session.signalInterface(tun.EventUp)
			case "new path":
				live.pathChanged()
				session.settled()
				stale <- time.Now()
			}
			session.exchange(5 * time.Second)
			if got := bind.opens.Load(); got != 3 {
				t.Fatalf("expected one successful reactivation, got %d opens", got)
			}
		})
	}
}
