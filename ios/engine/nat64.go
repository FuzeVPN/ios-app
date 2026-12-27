// SPDX-License-Identifier: MPL-2.0

package main

import "net/netip"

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

// nat64Transport returns the address that reaches origin on the current
// path: the first system address that is origin itself or an IPv6 address
// carrying it, on the port of current. Any other answer is ignored and
// current is kept, as it is for an origin that is not a global IPv4 address.
func nat64Transport(origin netip.Addr, current netip.AddrPort) netip.AddrPort {
	address, _ := resolveTransport(origin, current)
	return address
}

// A usable response may be temporarily unavailable while the interface
// comes up. Distinguish that case from a confirmed, unchanged endpoint.
func resolveTransport(origin netip.Addr, current netip.AddrPort) (netip.AddrPort, bool) {
	if !usableIPv4(origin) {
		return current, true
	}
	for _, candidate := range lookupIPv4Literal(origin) {
		if embedded, ok := nat64Origin(candidate); ok && embedded == origin {
			return netip.AddrPortFrom(candidate, current.Port()), true
		}
	}
	return current, false
}
