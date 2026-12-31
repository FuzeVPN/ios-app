// SPDX-License-Identifier: MPL-2.0

package main

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"net"
	"net/netip"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

// The AmneziaWG tunnel check, adapted from the Windows helper
// (probe_windows.go): one DNS question to a tunnel resolver, through the
// tunnel interface only (IP_BOUND_IF, see bindif_darwin.go). An HTTPS
// request would prove nothing more and cost every connection three more round
// trips.

// probePort is the resolvers' port. Tests replace it.
var probePort uint16 = 53

var probeDNSLog rateLimit

func probeTunnel(ctx context.Context, index uint32, addresses, servers []netip.Addr) bool {
	if index == 0 || len(addresses) == 0 || len(servers) == 0 {
		return false
	}
	for attempt := 0; ctx.Err() == nil; attempt++ {
		address := addresses[(attempt/len(servers))%len(addresses)]
		server := servers[attempt%len(servers)]
		if probeDNS(ctx, index, address, netip.AddrPortFrom(server, probePort)) {
			return true
		}
		if ctx.Err() == nil && probeDNSLog.allow(time.Second) {
			logCode(logDebug, logProbeDNSFailed)
		}
		timer := time.NewTimer(time.Second)
		select {
		case <-timer.C:
		case <-ctx.Done():
			timer.Stop()
			return false
		}
	}
	return false
}

// The single question of the check.
var probeQuestion = dnsmessage.Question{
	Name: dnsmessage.MustNewName("fuzevpn.com."), Class: dnsmessage.ClassINET, Type: dnsmessage.TypeA,
}

// A connected UDP socket pins the source address and accepts packets from
// the configured tunnel resolver only. This check bypasses the system DNS
// cache. No returned address is used. A matching negative answer also
// proves that the authenticated tunnel carried data in both directions.
func probeDNS(ctx context.Context, index uint32, localIP netip.Addr, resolver netip.AddrPort) bool {
	if ctx.Err() != nil || index == 0 || !localIP.Is4() || localIP.IsUnspecified() ||
		!resolver.Addr().Is4() || resolver.Addr().IsUnspecified() || resolver.Port() == 0 {
		return false
	}
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	dialer := net.Dialer{LocalAddr: net.UDPAddrFromAddrPort(netip.AddrPortFrom(localIP, 0)),
		Control: bindToInterface(index)}
	conn, err := dialer.DialContext(ctx, "udp4", resolver.String())
	if err != nil {
		return false
	}
	defer conn.Close()
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer stop()

	var id [2]byte
	rand.Read(id[:])
	query := dnsmessage.Message{
		Header:    dnsmessage.Header{ID: binary.BigEndian.Uint16(id[:]), RecursionDesired: true},
		Questions: []dnsmessage.Question{probeQuestion},
	}
	request, err := query.Pack()
	if err != nil {
		return false
	}
	if _, err := conn.Write(request); err != nil {
		return false
	}
	var packet [513]byte // No EDNS: reject truncated or oversized responses.
	n, err := conn.Read(packet[:])
	return err == nil && ctx.Err() == nil && acceptProbeReply(query.ID, packet[:n])
}

// acceptProbeReply accepts only a reply of at most 512 bytes with the
// query's ID, QR set, not truncated, opcode 0, exactly the same single
// question, and either NXDOMAIN without answers or NOERROR with an A/IN
// answer for the asked name.
func acceptProbeReply(id uint16, packet []byte) bool {
	var reply dnsmessage.Message
	if len(packet) > 512 || reply.Unpack(packet) != nil ||
		reply.ID != id || !reply.Response || reply.Truncated || reply.OpCode != 0 ||
		len(reply.Questions) != 1 || reply.Questions[0] != probeQuestion {
		return false
	}
	if reply.RCode == dnsmessage.RCodeNameError {
		return len(reply.Answers) == 0
	}
	if reply.RCode == dnsmessage.RCodeSuccess {
		for _, answer := range reply.Answers {
			if answer.Header.Type == probeQuestion.Type && answer.Header.Class == probeQuestion.Class &&
				answer.Header.Name == probeQuestion.Name {
				return true
			}
		}
	}
	return false
}
