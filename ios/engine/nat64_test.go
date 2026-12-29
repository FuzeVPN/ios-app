// SPDX-License-Identifier: MPL-2.0

package main

import (
	"context"
	"errors"
	"net/netip"
	"strings"
	"sync"
	"syscall"
	"testing"

	xnet "github.com/xtls/xray-core/common/net"
)

// useLiteralAnswers replaces the system lookup for one test. The answers
// can be changed while the test runs, as after a network change.
func useLiteralAnswers(t *testing.T, answers ...string) func(...string) {
	t.Helper()
	var mu sync.Mutex
	current := answers
	previous := lookupIPv4Literal
	lookupIPv4Literal = func(netip.Addr) []netip.Addr {
		mu.Lock()
		defer mu.Unlock()
		addresses := make([]netip.Addr, 0, len(current))
		for _, text := range current {
			addresses = append(addresses, netip.MustParseAddr(text))
		}
		return addresses
	}
	t.Cleanup(func() { lookupIPv4Literal = previous })
	return func(next ...string) {
		mu.Lock()
		current = next
		mu.Unlock()
	}
}

func TestNAT64OriginIsTheEmbeddedIPv4Address(t *testing.T) {
	for text, want := range map[string]string{
		"192.0.2.10":                "192.0.2.10",
		"64:ff9b::c000:20a":         "192.0.2.10",
		"64:ff9b:1:2::c000:20a":     "192.0.2.10",
		"2001:db8:64::198.51.100.7": "198.51.100.7",
	} {
		origin, ok := nat64Origin(netip.MustParseAddr(text))
		if !ok || origin != netip.MustParseAddr(want) {
			t.Errorf("%s: origin %v %v, want %s", text, origin, ok, want)
		}
	}
	for _, text := range []string{
		"127.0.0.1", "0.0.0.0", "::ffff:192.0.2.10", "::c000:20a", "::1", "::",
		"fe80::c000:20a", "ff02::c000:20a", "64:ff9b::7f00:1", "64:ff9b::10", "64:ff9b::f000:1",
		"fe80::c000:20a%1",
	} {
		if _, ok := nat64Origin(netip.MustParseAddr(text)); ok {
			t.Errorf("%s carries no usable IPv4 address", text)
		}
	}
}

func TestNAT64TransportKeepsOnlyTheOriginOrItsSynthesis(t *testing.T) {
	nat64Transport := func(origin netip.Addr, current netip.AddrPort) netip.AddrPort {
		address, _ := resolveTransport(t.Context().Done(), pathLookupBudget, origin, current)
		return address
	}
	origin := netip.MustParseAddr("192.0.2.10")
	current := netip.MustParseAddrPort("192.0.2.10:51821")
	set := useLiteralAnswers(t, "64:ff9b::c000:20a", "192.0.2.10")
	if got := nat64Transport(origin, current); got != netip.MustParseAddrPort("[64:ff9b::c000:20a]:51821") {
		t.Fatalf("synthesized address not used: %v", got)
	}
	set("192.0.2.10")
	if got := nat64Transport(origin, netip.MustParseAddrPort("[64:ff9b::c000:20a]:51821")); got != current {
		t.Fatalf("the IPv4 path was not restored: %v", got)
	}
	// Answers that do not carry the origin are never dialled.
	set("2001:db8::1", "198.51.100.7", "::ffff:192.0.2.10", "64:ff9b::c633:6407")
	if got := nat64Transport(origin, current); got != current {
		t.Fatalf("unrelated answer accepted: %v", got)
	}
	set()
	if got := nat64Transport(origin, current); got != current {
		t.Fatalf("a failed lookup changed the endpoint: %v", got)
	}
	// Loopback relays and native IPv6 endpoints are never re-resolved.
	set("64:ff9b::7f00:1")
	relay := netip.MustParseAddrPort("127.0.0.1:40000")
	if got := nat64Transport(relay.Addr(), relay); got != relay {
		t.Fatalf("relay endpoint changed: %v", got)
	}
	if got := nat64Transport(netip.Addr{}, current); got != current {
		t.Fatalf("an endpoint without origin changed: %v", got)
	}
}

func TestAmneziaWGAcceptsTheSynthesizedEndpointOnly(t *testing.T) {
	for _, endpoint := range []string{"[64:ff9b::c000:20a]:51821", "[2001:db8:64::c000:20a]:51821"} {
		config, err := decodeAmneziaWG([]byte(strings.Replace(awgFixture, "192.0.2.10:51821", endpoint, 1)))
		if err != nil {
			t.Fatalf("%s rejected", endpoint)
		}
		if config.origin != netip.MustParseAddr("192.0.2.10") || config.endpoint.String() != endpoint {
			t.Fatalf("%s: origin %v endpoint %v", endpoint, config.origin, config.endpoint)
		}
	}
	for _, endpoint := range []string{
		"[64:ff9b::c000:20a]:51820", "[::ffff:192.0.2.10]:51821", "[fe80::c000:20a]:51821",
		"[64:ff9b::10]:51821", "[::c000:20a]:51821", "[ff02::c000:20a]:51821", "127.0.0.1:51821",
	} {
		if _, err := decodeAmneziaWG([]byte(strings.Replace(awgFixture, "192.0.2.10:51821", endpoint, 1))); err == nil {
			t.Errorf("accepted %s", endpoint)
		}
	}
	config, err := decodeAmneziaWG([]byte(awgFixture))
	if err != nil || config.origin != netip.MustParseAddr("192.0.2.10") {
		t.Fatal("the IPv4 endpoint lost its origin")
	}
	wireGuard, err := decodeWireGuard([]byte(strings.Replace(wgFixture, "198.51.100.7:51820", "[2001:db8::7]:51820", 1)))
	if err != nil || wireGuard.origin.IsValid() {
		t.Fatal("a native IPv6 WireGuard endpoint must never be re-resolved")
	}
}

func tunnelEndpoint(t *testing.T, handle int32) string {
	t.Helper()
	live := lookupTunnel(handle)
	if live == nil {
		t.Fatal("unknown handle")
	}
	state, err := live.dev.IpcGet()
	if err != nil {
		t.Fatal(err)
	}
	for line := range strings.SplitSeq(state, "\n") {
		if value, ok := strings.CutPrefix(line, "endpoint="); ok {
			return value
		}
	}
	return ""
}

func TestTunnelFollowsTheNAT64AddressOfThePath(t *testing.T) {
	useTestDevices(t, loopbackIndex(t), func(context.Context) bool { return true })
	set := useLiteralAnswers(t, "64:ff9b::c633:6407")
	handle := tunnelStart(kindWireGuard, 7, []byte(wgFixture))
	if handle < 0 {
		t.Fatalf("start failed: %d", handle)
	}
	synthesized := "[64:ff9b::c633:6407]:51820"
	if got := tunnelEndpoint(t, handle); got != synthesized {
		t.Fatalf("started with %q, want %q", got, synthesized)
	}
	live := lookupTunnel(handle)
	live.bind.mu.RLock()
	authorized := live.bind.endpoint
	live.bind.mu.RUnlock()
	if authorized.String() != synthesized {
		t.Fatalf("bind authorizes %q", authorized)
	}

	// Back on an IPv4 network: the next path change restores the literal.
	set("198.51.100.7")
	if tunnelPathChanged(handle) != codeOK {
		t.Fatal("live handle refused")
	}
	eventually(t, "the IPv4 endpoint", func() bool { return tunnelEndpoint(t, handle) == "198.51.100.7:51820" })
	live.bind.mu.RLock()
	authorized = live.bind.endpoint
	live.bind.mu.RUnlock()
	if authorized.String() != "198.51.100.7:51820" {
		t.Fatalf("bind still authorizes %q", authorized)
	}

	// An answer that does not carry the profile address is ignored.
	set("2001:db8::1")
	if tunnelPathChanged(handle) != codeOK {
		t.Fatal("live handle refused")
	}
	eventually(t, "the path update", func() bool { return !live.pathPending.Load() })
	live.pathMu.Lock()
	endpoint := live.endpoint
	live.pathMu.Unlock()
	if endpoint.String() != "198.51.100.7:51820" || tunnelEndpoint(t, handle) != "198.51.100.7:51820" {
		t.Fatalf("moved to an unrelated address: %v", endpoint)
	}
}

func TestStealthDialsTheNAT64AddressOfAnIPv4Entry(t *testing.T) {
	useLiteralAnswers(t, "64:ff9b::c000:201")
	remote := netip.MustParseAddrPort("192.0.2.1:443")
	target, err := newStealthTarget(remote, 1, 0)
	if err != nil {
		t.Fatal(err)
	}
	errStopped := errors.New("stopped before connect")
	var network, address string
	target.control = func(n, a string, _ syscall.RawConn) error {
		network, address = n, a
		return errStopped
	}
	if _, err := target.dial(t.Context(), entryDestination(remote)); !errors.Is(err, errStopped) {
		t.Fatalf("unexpected dial result %v", err)
	}
	if network != "tcp6" || address != "[64:ff9b::c000:201]:443" {
		t.Fatalf("dialled %s %s", network, address)
	}
	// Xray still names the profile's IPv4 entry; nothing else is reachable.
	other := xnet.TCPDestination(xnet.IPAddress(netip.MustParseAddr("64:ff9b::c000:201").AsSlice()), 443)
	if _, err := target.dial(t.Context(), other); !errors.Is(err, errInvalidDestination) {
		t.Fatal("the synthesized address became a destination of its own")
	}
}
