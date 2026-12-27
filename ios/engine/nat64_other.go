// SPDX-License-Identifier: MPL-2.0

//go:build !darwin || !cgo

package main

import "net/netip"

// NAT64 synthesis is a darwin service: other hosts keep the IPv4 address.
func systemIPv4Literal(origin netip.Addr) []netip.Addr {
	return []netip.Addr{origin}
}
