// SPDX-License-Identifier: MPL-2.0

//go:build !linux && !android

package conn

import (
	"net"
	"net/netip"
	"testing"
)

// Preserve one pooled address over a rebind. Send with an empty batch
// constructs the destination normally but writes no UDP packet.
func TestPooledDestinationAfterRebind(t *testing.T) {
	bind := NewStdNetBind().(*StdNetBind)
	slot := bind.udpAddrPool.New().(*net.UDPAddr)
	bind.udpAddrPool.New = func() any { return slot }
	for _, address := range []string{
		"198.51.100.7:51820",
		"[64:ff9b::c633:6407]:51820",
		"[64:ff9b::c633:6407]:51820",
		"198.51.100.7:51820",
		"[2001:db8:42:44::c633:6407]:51820",
	} {
		dst := netip.MustParseAddrPort(address)
		if dst.Addr().Is4() {
			bind.ipv4 = &net.UDPConn{}
		} else {
			bind.ipv6 = &net.UDPConn{}
		}
		if err := bind.Send(nil, &StdNetEndpoint{AddrPort: dst}); err != nil {
			t.Fatal(err)
		}
		if got := slot.AddrPort(); got != dst {
			t.Errorf("prepared %s, expected %s", got, dst)
		}
		bind.Close()
	}
}
