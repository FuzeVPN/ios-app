// SPDX-License-Identifier: MPL-2.0

package main

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/tuntest"
)

var (
	sessionClientIP = netip.MustParseAddr("10.240.0.2")
	sessionServerIP = netip.MustParseAddr("10.240.0.1")
)

// Message types of plain WireGuard, readable without header protection.
const (
	initiationType = 1
	responseType   = 2
	dataType       = 4
)

// sessionLink relays the datagrams of one client and one server on the
// loopback, with a transit time and optional losses.
type sessionLink struct {
	transit      atomic.Int64 // nanoseconds
	dead         atomic.Bool  // drops everything
	dropData     atomic.Bool
	dropResponse atomic.Bool // drops the next handshake response
	initiations  atomic.Int32
}

func (l *sessionLink) run(t *testing.T, server netip.AddrPort) netip.AddrPort {
	t.Helper()
	front, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	rear, err := net.DialUDP("udp4", nil, net.UDPAddrFromAddrPort(server))
	if err != nil {
		front.Close()
		t.Fatal(err)
	}
	stopped := make(chan struct{})
	t.Cleanup(func() { close(stopped); front.Close(); rear.Close() })
	var client atomic.Pointer[net.UDPAddr]
	forward := func(from *net.UDPConn, observe func([]byte, *net.UDPAddr), send func([]byte)) {
		buffer := make([]byte, 2048)
		for {
			n, sender, err := from.ReadFromUDP(buffer)
			if err != nil {
				select {
				case <-stopped:
					return
				default:
					continue // a port unreachable report of a closed socket
				}
			}
			if l.dead.Load() {
				continue
			}
			packet := bytes.Clone(buffer[:n])
			observe(packet, sender)
			if n > 0 && packet[0] == dataType && l.dropData.Load() {
				continue
			}
			if n > 0 && packet[0] == responseType && l.dropResponse.Swap(false) {
				continue
			}
			time.AfterFunc(time.Duration(l.transit.Load()), func() { send(packet) })
		}
	}
	go forward(front, func(packet []byte, sender *net.UDPAddr) {
		client.Store(sender)
		if len(packet) > 0 && packet[0] == initiationType {
			l.initiations.Add(1)
		}
	}, func(packet []byte) { _, _ = rear.Write(packet) })
	go forward(rear, func([]byte, *net.UDPAddr) {}, func(packet []byte) {
		if to := client.Load(); to != nil {
			_, _ = front.WriteToUDP(packet, to)
		}
	})
	return front.LocalAddr().(*net.UDPAddr).AddrPort()
}

// testSession is a tunnel of this engine connected to a second engine that
// plays the server, through a sessionLink.
type testSession struct {
	*testing.T
	tunnel    *tunnel
	link      *sessionLink
	client    *testTUN
	server    *device.Device
	serverTUN *tuntest.ChannelTUN
	profile   tunnelConfig // the server's
}

func generateKey(t *testing.T) (private, public wireKey) {
	t.Helper()
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return wireKey(key.Bytes()), wireKey(key.PublicKey().Bytes())
}

func openTestSession(t *testing.T, kind tunnelKind) *testSession {
	t.Helper()
	return openTestSessionWithBind(t, kind, conn.NewStdNetBind())
}

func openTestSessionWithBind(t *testing.T, kind tunnelKind, bind conn.Bind) *testSession {
	t.Helper()
	clientKey, clientPublic := generateKey(t)
	serverKey, serverPublic := generateKey(t)
	headerKey, _ := generateKey(t)
	config := tunnelConfig{
		kind: kind, privateKey: clientKey, headerKey: headerKey, peerKey: serverPublic,
		headers:    [4]string{"11111", "22222", "33333", "44444"},
		addresses:  []netip.Prefix{netip.PrefixFrom(sessionClientIP, 32)},
		resolvers:  []netip.Addr{sessionServerIP},
		allowedIPs: []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0")},
	}
	s := &testSession{T: t, link: &sessionLink{}, profile: config}
	s.link.transit.Store(int64(20 * time.Millisecond))
	s.profile.privateKey, s.profile.peerKey = serverKey, clientPublic
	s.profile.allowedIPs = []netip.Prefix{netip.PrefixFrom(sessionClientIP, 32)}
	s.serverTUN = tuntest.NewChannelTUN()
	<-s.serverTUN.TUN().Events()
	server, err := newConfiguredDevice(s.serverTUN.TUN(), conn.NewStdNetBind(), s.profile.uapi(), newDeviceLogger())
	t.Cleanup(server.Close)
	if err != nil || server.Up() != nil {
		t.Fatal("could not start the test server")
	}
	s.server = server
	state, err := server.IpcGet()
	if err != nil {
		t.Fatal(err)
	}
	var port uint64
	for line := range strings.SplitSeq(state, "\n") {
		if value, ok := strings.CutPrefix(line, "listen_port="); ok {
			port, _ = strconv.ParseUint(value, 10, 16)
			break
		}
	}
	if port == 0 {
		t.Fatal("the test server did not open a UDP port")
	}
	config.endpoint = s.link.run(t, netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), uint16(port)))

	previousOpen, previousBind, previousProbe := openTunnelDevice, newTunnelBind, runProbe
	t.Cleanup(func() { openTunnelDevice, newTunnelBind, runProbe = previousOpen, previousBind, previousProbe })
	s.client = newTestTUN()
	// No interface index: solicit() sends no DNS question of its own.
	openTunnelDevice = func(int32) (tun.Device, uint32, error) { return s.client, 0, nil }
	newTunnelBind = func() conn.Bind { return bind }
	runProbe = func(context.Context, uint32, []netip.Addr, []netip.Addr) bool { return true }
	opened, code := openTunnel(t.Context(), &config, 3, nil)
	if code != codeOK {
		t.Fatalf("could not open the tunnel: %d", code)
	}
	t.Cleanup(opened.stop)
	s.tunnel = opened
	s.exchange(10 * time.Second)
	return s
}

// send writes one packet of the user to the tunnel.
func (s *testSession) send() {
	s.Helper()
	s.write(tuntest.Ping(sessionServerIP, sessionClientIP))
}

func (s *testSession) write(packet []byte) {
	s.Helper()
	select {
	case s.client.channel.Outbound <- packet:
	case <-time.After(5 * time.Second):
		s.Fatal("the tunnel does not read its utun")
	}
}

// delivered tells whether the server's utun gets a packet within `limit`.
func (s *testSession) delivered(limit time.Duration) bool {
	select {
	case <-s.serverTUN.Inbound:
		return true
	case <-time.After(limit):
		return false
	}
}

// exchange sends one packet and waits for the server's answer.
func (s *testSession) exchange(limit time.Duration) {
	s.Helper()
	s.send()
	if !s.delivered(limit) {
		s.Fatal("the server got no packet")
	}
	s.reply()
	select {
	case <-s.client.channel.Inbound:
	case <-time.After(limit):
		s.Fatal("the client got no answer")
	}
}

func (s *testSession) reply() {
	s.Helper()
	select {
	case s.serverTUN.Outbound <- tuntest.Ping(sessionClientIP, sessionServerIP):
	case <-time.After(5 * time.Second):
		s.Fatal("the server does not read its utun")
	}
}

// flowing sends packets until the server gets one: a packet sent while the
// sockets or the keys change can be lost, as on a phone, where the app sends
// it again.
func (s *testSession) flowing(limit time.Duration) {
	s.Helper()
	start := time.Now()
	for s.send(); !s.delivered(200 * time.Millisecond); s.send() {
		if time.Since(start) > limit {
			s.Fatalf("the tunnel is still silent after %v", limit)
		}
	}
}

// settled waits for the end of a path change.
func (s *testSession) settled() {
	s.Helper()
	eventually(s.T, "the path change", func() bool { return !s.tunnel.pathPending.Load() })
	s.tunnel.pathMu.Lock()
	defer s.tunnel.pathMu.Unlock()
}

// handshakeTime is the exact time of the client's last handshake.
func (s *testSession) handshakeTime() string {
	state, _ := s.tunnel.dev.IpcGet()
	var stamp string
	for line := range strings.SplitSeq(state, "\n") {
		if value, ok := strings.CutPrefix(line, "last_handshake_time_"); ok {
			stamp += value + " "
		}
	}
	return stamp
}

// sleep makes the server forget every session key and moves the wall clock,
// while the client's engine, like after a suspension, saw no time pass. The
// engine dates a handshake completed after the wake by the real clock: that
// one is young.
func (s *testSession) sleep(duration time.Duration) {
	s.Helper()
	if s.server.IpcSetOperation(bytes.NewReader(s.profile.uapi())) != nil {
		s.Fatal("could not reset the test server")
	}
	previous, before := wallNow, s.handshakeTime()
	s.Cleanup(func() { s.settled(); wallNow = previous })
	wallNow = func() time.Time {
		if s.handshakeTime() != before {
			return previous()
		}
		return previous().Add(duration)
	}
	s.link.initiations.Store(0)
}

// Behind the first packet lost with the old key, the engine alone needs
// KeepaliveTimeout + RekeyTimeout (15 s) to renew the session.
func TestWakeRenewsTheKeysTheServerDropped(t *testing.T) {
	for _, test := range []struct {
		name string
		kind tunnelKind
		wake func(*tunnel)
	}{
		{"wireguard same path", kindWireGuard, (*tunnel).solicit},
		{"wireguard new path", kindWireGuard, (*tunnel).pathChanged},
		{"amneziawg same path", kindAmneziaWG, (*tunnel).solicit},
		{"amneziawg new path", kindAmneziaWG, (*tunnel).pathChanged},
	} {
		t.Run(test.name, func(t *testing.T) {
			session := openTestSession(t, test.kind)
			session.sleep(10 * time.Minute)
			test.wake(session.tunnel)
			session.flowing(3 * time.Second)
		})
	}
}

func TestWakesInABurstRenewTheKeysOnce(t *testing.T) {
	session := openTestSession(t, kindWireGuard)
	session.sleep(10 * time.Minute)
	// A slow network: the answer takes longer than initiationInterval.
	session.link.transit.Store(int64(150 * time.Millisecond))
	session.tunnel.solicit()
	session.send()
	eventually(t, "the handshake to start", func() bool { return session.link.initiations.Load() == 1 })
	session.tunnel.solicit()
	session.flowing(3 * time.Second)
	if count := session.link.initiations.Load(); count != 1 {
		t.Fatalf("one wake started %d handshakes", count)
	}
}

// The phone wakes on the network it is leaving, or changes network twice: the
// first handshake is lost with the closed sockets, and the engine alone tries
// again after RekeyTimeout (5 s).
func TestNewPathReplacesTheHandshakeOfTheOldOne(t *testing.T) {
	for _, test := range []struct {
		name  string
		kind  tunnelKind
		first func(*tunnel)
	}{
		{"wireguard wake", kindWireGuard, (*tunnel).solicit},
		{"wireguard path", kindWireGuard, (*tunnel).pathChanged},
		{"amneziawg wake", kindAmneziaWG, (*tunnel).solicit},
		{"amneziawg path", kindAmneziaWG, (*tunnel).pathChanged},
	} {
		t.Run(test.name, func(t *testing.T) {
			session := openTestSession(t, test.kind)
			session.sleep(10 * time.Minute)
			session.link.dead.Store(true)
			test.first(session.tunnel)
			session.send()
			time.Sleep(300 * time.Millisecond)
			session.link.dead.Store(false)
			session.tunnel.pathChanged()
			session.flowing(3 * time.Second)
		})
	}
}

// The server got the first handshake and answered the address the phone just
// left: it ignores a second initiation that follows too closely.
func TestNewPathSpacesItsHandshakeFromTheOldOne(t *testing.T) {
	session := openTestSession(t, kindWireGuard)
	session.sleep(10 * time.Minute)
	session.link.dropResponse.Store(true)
	session.tunnel.solicit()
	session.send()
	eventually(t, "the handshake to start", func() bool { return session.link.initiations.Load() == 1 })
	session.tunnel.pathChanged()
	session.flowing(3 * time.Second)
}

// The phone wakes and changes network at the same time: the packet that
// starts the handshake of the wake can leave at any moment, even once the path
// change has found the session stale.
func TestNewPathSeesAHandshakeThatJustStarted(t *testing.T) {
	session := openTestSession(t, kindWireGuard)
	session.sleep(10 * time.Minute)
	session.tunnel.solicit()
	if session.tunnel.expireStaleSession(0) <= 0 {
		t.Error("the keys expire twice before the handshake of the wake")
	}
	clock := wallNow
	var reads atomic.Int32
	wallNow = func() time.Time {
		if reads.Add(1) == 2 {
			session.send()
			for start := time.Now(); session.link.initiations.Load() == 0 && time.Since(start) < time.Second; {
				time.Sleep(time.Millisecond)
			}
		}
		return clock()
	}
	session.tunnel.pathChanged()
	session.settled()
	session.flowing(3 * time.Second)
}

// Keys already old before the sleep are renewed by the first packet of the
// user: the solicitation that follows it keeps that handshake.
func TestAWakeKeepsTheHandshakeThatJustStarted(t *testing.T) {
	session := openTestSession(t, kindWireGuard)
	session.sleep(10 * time.Minute)
	var key device.NoisePublicKey
	if key.FromHex(session.tunnel.peerKey) != nil {
		t.Fatal("invalid peer key")
	}
	session.tunnel.dev.LookupPeer(key).ExpireCurrentKeypairs()
	session.send()
	eventually(t, "the handshake to start", func() bool { return session.link.initiations.Load() == 1 })
	session.tunnel.solicit()
	session.flowing(3 * time.Second)
	if count := session.link.initiations.Load(); count != 1 {
		t.Fatalf("one wake started %d handshakes", count)
	}
}

func TestAWakeKeepsYoungKeys(t *testing.T) {
	session := openTestSession(t, kindWireGuard)
	previous := wallNow
	t.Cleanup(func() { wallNow = previous })
	for _, test := range []struct {
		age     time.Duration
		expired bool
	}{{0, false}, {100 * time.Second, false}, {device.RekeyAfterTime, true}, {-time.Hour, true}} {
		session.tunnel.lastExpiry = time.Time{}
		wallNow = func() time.Time { return previous().Add(test.age) }
		session.tunnel.renewStaleSession(expiryInterval)
		if expired := !session.tunnel.lastExpiry.IsZero(); expired != test.expired {
			t.Errorf("handshake aged %v: expired %v", test.age, expired)
		}
	}
}

// The counters behind the watch of a new tunnel (WireGuardInitialWatch): a
// packet of the user counts as sent, and everything the server sends once the
// keys are agreed as received, its keepalives included.
func TestDataCountersSeeTheAnswersOfAHealthyServer(t *testing.T) {
	session := openTestSession(t, kindWireGuard)
	before, _ := session.tunnel.status()
	if before.sentData != 1 || before.receivedData != 1 {
		t.Fatalf("one packet each way counted as %d sent, %d received", before.sentData, before.receivedData)
	}
	// A packet the server's own network never answers: its engine sends a
	// keepalive in the end.
	session.send()
	if !session.delivered(2 * time.Second) {
		t.Fatal("the server got no packet")
	}
	deadline := time.Now().Add(device.KeepaliveTimeout + 3*time.Second)
	for {
		now, _ := session.tunnel.status()
		if now.sentData != 2 {
			t.Fatalf("the packet counted as %d sent", now.sentData-before.sentData)
		}
		if now.receivedData > before.receivedData {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("the keepalive of the server does not count as received")
		}
		time.Sleep(100 * time.Millisecond)
	}
}

func TestDataCountersIgnoreHandshakesAndUnroutedPackets(t *testing.T) {
	session := openTestSession(t, kindWireGuard)
	before, _ := session.tunnel.status()
	session.write(ipv6TestPacket(netip.MustParseAddr("2001:db8::1"), netip.MustParseAddr("fd0d::2")))
	session.send()
	if !session.delivered(2 * time.Second) {
		t.Fatal("the server got no packet")
	}
	if now, _ := session.tunnel.status(); now.sentData != before.sentData+1 {
		t.Fatalf("%d packets counted, only the routed one goes to the peer", now.sentData-before.sentData)
	}
	// A network that lets the handshakes through and drops the data.
	session.link.dropData.Store(true)
	session.sleep(10 * time.Minute)
	session.tunnel.solicit()
	session.send()
	eventually(t, "a new handshake", func() bool {
		now, _ := session.tunnel.status()
		return now.received > before.received
	})
	if now, _ := session.tunnel.status(); now.receivedData != before.receivedData {
		t.Fatal("a handshake counts as received data")
	}
}
