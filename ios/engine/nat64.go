// SPDX-License-Identifier: MPL-2.0

package main

import (
	"net/netip"
	"time"
)

// On an IPv6-only network with NAT64 (the App Store review network), an
// IPv4 endpoint is reachable only through the IPv6 address the system
// synthesizes for it. getaddrinfo returns that address for an IPv4 literal
// (AF_UNSPEC, no flags), as WireGuardKit re-resolves its endpoints
// (withReresolvedIP). The engine asks again at every tunnel start, path
// change and Stealth entry dial, so a move between IPv4 and IPv6-only
// networks follows the current path.

// lookupIPv4Literal returns the addresses the system gives for an IPv4
// literal on the current path (nat64_darwin.go), nil when it gives none.
// Tests replace it.
var lookupIPv4Literal = systemIPv4Literal

// nat64Origin returns the IPv4 address an endpoint stands for: a global
// IPv4 address itself, or the one a global IPv6 address carries in its last
// 32 bits (RFC 6052 layout, prefix of /96). Zoned addresses and the ::/80
// forms (IPv4-compatible, IPv4-mapped) carry none, nor does an IPv6
// address whose last 32 bits are not a global IPv4 address.
func nat64Origin(addr netip.Addr) (netip.Addr, bool) {
	if addr.Is4() {
		return addr, usableIPv4(addr)
	}
	if !addr.Is6() || addr.Zone() != "" || addr.Is4In6() || !addr.IsGlobalUnicast() {
		return netip.Addr{}, false
	}
	raw := addr.As16()
	if [10]byte(raw[:10]) == [10]byte{} {
		return netip.Addr{}, false
	}
	origin := netip.AddrFrom4([4]byte(raw[12:16]))
	if !usableIPv4(origin) || raw[12] == 0 || raw[12] >= 240 {
		return netip.Addr{}, false
	}
	return origin, true
}

// A synchronous getaddrinfo cannot be cancelled. Bound the number of late
// calls across restarts. A worker owns only the address and its reply, never
// a device, profile or startup reservation. A missed answer is retried by
// watchPaths, just like an empty response while the network is coming up.
var pendingLiterals = make(chan struct{}, 4)

func resolveTransport(stop <-chan struct{}, budget time.Duration, origin netip.Addr, current netip.AddrPort) (netip.AddrPort, bool) {
	if !usableIPv4(origin) {
		return current, true
	}
	select {
	case <-stop:
		return current, false
	default:
	}
	select {
	case pendingLiterals <- struct{}{}:
	default:
		return current, false
	}
	reply := make(chan []netip.Addr, 1)
	lookup := lookupIPv4Literal
	go func() {
		answers := lookup(origin)
		<-pendingLiterals
		reply <- answers
	}()
	timeout := time.NewTimer(budget)
	defer timeout.Stop()
	select {
	case <-stop:
	case <-timeout.C:
	case answers := <-reply:
		return transportAnswer(origin, current, answers)
	}
	return current, false
}

// Only the original address or its synthesis may replace the endpoint.
func transportAnswer(origin netip.Addr, current netip.AddrPort, answers []netip.Addr) (netip.AddrPort, bool) {
	for _, candidate := range answers {
		if embedded, ok := nat64Origin(candidate); ok && embedded == origin {
			return netip.AddrPortFrom(candidate, current.Port()), true
		}
	}
	return current, false
}
