// SPDX-License-Identifier: MPL-2.0

import Foundation
import Network
import NetworkExtension

@main
struct PacketTunnelTests {
    static func main() throws {
        standbyAndTunnel()
        validateServer()
        pathAttachment()
        engineRebind()
        wakeCheck()
        try recoveryCandidates()
        try ipc()
    }

    private static func standbyAndTunnel() {
        let standby = RoutePlanner.standbyPlan()
        precondition(standby.ipv4?.included == [.ipv4Default])
        precondition(standby.ipv6?.included == [.ipv6Default])
        precondition(standby.dnsServers == [RoutePlanner.standbyDnsServer])

        var settings = SessionProtection()
        settings.killSwitch = false
        settings.ipv4Only = true
        var addressing = TunnelAddressing(ipv4: .make("10.8.0.2/32"), ipv6: nil,
                                          dns: ["10.8.0.1"], mtu: RoutePlanner.wireGuardMtu)
        let v4 = RoutePlanner.tunnelPlan(settings, addressing: addressing, learned: [])
        precondition(v4.ipv4?.included == [.ipv4Default])
        precondition(v4.ipv6?.address == RoutePlanner.standbyIpv6Address)
        precondition(v4.ipv6?.included == [.ipv6Default])
        precondition(v4.ipv6?.excluded == [])
        let network = RoutePlanner.networkSettings(v4)
        precondition(network.dnsSettings?.matchDomains == [""])
        precondition(network.dnsSettings?.servers == ["10.8.0.1"])
        precondition(network.mtu?.intValue == 1280)

        settings.ipv4Only = false
        addressing.ipv6 = .make("fd00:5678::2/128")
        let dual = RoutePlanner.tunnelPlan(settings, addressing: addressing, learned: [])
        precondition(dual.ipv6?.address == "fd00:5678::2")
        precondition(dual.ipv6?.included == [.ipv6Default])
    }

    private static func validateServer() {
        var request = ServerAuthorization.Request()
        request.addresses = ["10.7.0.2/32"]
        request.allowedIps = ["0.0.0.0/0"]
        request.endpoint = "192.0.2.10:51820"
        request.dns = ["10.7.0.1", "fd00::1"]
        let policy = ServerAuthorization.productionPolicy()
        let result = ServerAuthorization.authorize(request, policy: policy)
        precondition(result.rejection == .none && result.carried == ["10.7.0.1"])
        request.dns = ["127.0.0.1"]
        precondition(ServerAuthorization.authorize(request, policy: policy).rejection == .hostileDns)
        request.dns = ["10.7.0.1"]
        request.allowedIps = ["10.0.0.0/8"]
        precondition(ServerAuthorization.authorize(request, policy: policy).rejection == .partialTunnel)
        request.protocolKind = .openvpn
        request.allowedIps = []
        request.endpoint = "10.7.0.2"
        precondition(ServerAuthorization.authorize(request, policy: policy).rejection == .hostileEndpoint)
    }

    private static func pathAttachment() {
        let wifi = PathObserver.State(satisfied: true, supportsIPv6: false, interfaceIndex: 4, interfaceName: "en0")
        var ipv6 = wifi
        ipv6.supportsIPv6 = true
        // OpenVPN keeps its session when only IPv6 support changes.
        precondition(wifi != ipv6 && wifi.sameAttachment(as: ipv6))
        var cellular = wifi
        cellular.interfaceIndex = 7
        cellular.interfaceName = "pdp_ip0"
        precondition(!wifi.sameAttachment(as: cellular))
        var offline = wifi
        offline.satisfied = false
        precondition(!wifi.sameAttachment(as: offline))
        // On wake, only a socket bound to another interface reconnects.
        precondition(!wifi.requiresRebind(from: 4) && !ipv6.requiresRebind(from: 4))
        precondition(cellular.requiresRebind(from: 4))
        precondition(wifi.requiresRebind(from: 0))
        precondition(!offline.requiresRebind(from: 7))
        precondition(!PathObserver.State().requiresRebind(from: 4))

        // Another network on the same interface is another attachment.
        var home = wifi
        home.supportsIPv4 = true
        home.gateways = ["192.168.1.1"]
        var office = home
        office.gateways = ["10.20.0.1"]
        precondition(!home.sameAttachment(as: office))
        var nat64 = home
        nat64.supportsIPv4 = false
        nat64.supportsIPv6 = true
        nat64.gateways = ["fe800000000000000000000000000001"]
        precondition(!home.sameAttachment(as: nat64))
        var dualStack = home
        dualStack.supportsIPv6 = true
        precondition(home.sameAttachment(as: dualStack))
        // On wake, the same interface reconnects only on another network.
        precondition(!home.requiresWakeReconnect(observed: home, boundIndex: 4))
        precondition(!dualStack.requiresWakeReconnect(observed: home, boundIndex: 4))
        precondition(office.requiresWakeReconnect(observed: home, boundIndex: 4))
        precondition(nat64.requiresWakeReconnect(observed: home, boundIndex: 4))
        precondition(cellular.requiresWakeReconnect(observed: cellular, boundIndex: 4))
        precondition(!home.requiresWakeReconnect(observed: nil, boundIndex: 4))
        var homeOffline = home
        homeOffline.satisfied = false
        precondition(!homeOffline.requiresWakeReconnect(observed: home, boundIndex: 4))

        // Gateways: IPv4 first, an IPv6 router alone does not count beside them.
        let v4 = Network.NWEndpoint.hostPort(host: .ipv4(IPv4Address("192.168.1.1")!), port: 0)
        let v6 = Network.NWEndpoint.hostPort(host: .ipv6(IPv6Address("fe80::1")!), port: 0)
        let other = Network.NWEndpoint.hostPort(host: .ipv4(IPv4Address("10.0.0.1")!), port: 0)
        precondition(PathObserver.gatewaySignature([v4]) == ["192.168.1.1"])
        precondition(PathObserver.gatewaySignature([v6, v4]) == ["192.168.1.1"])
        precondition(PathObserver.gatewaySignature([v4, other]) == ["10.0.0.1", "192.168.1.1"])
        precondition(PathObserver.gatewaySignature([v6]) == ["fe800000000000000000000000000001"])
        precondition(PathObserver.gatewaySignature([]).isEmpty)
    }

    /// WireGuard family: a wake or a minor update on the same network keeps
    /// the engine's sockets (and Stealth's REALITY connections).
    private static func engineRebind() {
        var home = PathObserver.State(satisfied: true, supportsIPv6: false, interfaceIndex: 4, interfaceName: "en0")
        home.supportsIPv4 = true
        home.gateways = ["192.168.1.1"]
        var dualStack = home
        dualStack.supportsIPv6 = true
        var office = home
        office.gateways = ["10.20.0.1"]
        var cellular = home
        cellular.interfaceIndex = 7
        cellular.interfaceName = "pdp_ip0"
        cellular.gateways = []
        var offline = home
        offline.satisfied = false
        var nat64 = home
        nat64.supportsIPv4 = false
        nat64.supportsIPv6 = true
        nat64.gateways = ["fe800000000000000000000000000001"]

        var filter = PathObserver.RebindFilter()
        filter.reset(home)
        // Wake on the same network, also with IPv6 support gained: no rebind.
        precondition(!filter.shouldRebind(home, wake: true))
        precondition(!filter.shouldRebind(dualStack, wake: true))
        precondition(filter.observed == home)
        // A minor update (IPv6 support alone) is no new attachment either.
        precondition(!filter.shouldRebind(dualStack, wake: false))
        precondition(filter.observed == dualStack)
        precondition(!filter.shouldRebind(home, wake: false))
        // Another network on the same interface, or another interface.
        precondition(filter.shouldRebind(office, wake: true))
        precondition(filter.observed == office)
        precondition(!filter.shouldRebind(office, wake: true))
        precondition(filter.shouldRebind(cellular, wake: false))
        precondition(!filter.shouldRebind(cellular, wake: true))
        // The loss or return of IPv4 support moves an IPv4 endpoint through
        // NAT64 synthesis: always a rebind.
        filter.reset(home)
        precondition(filter.shouldRebind(nat64, wake: false))
        precondition(filter.shouldRebind(home, wake: true))
        filter.reset(home)
        precondition(filter.shouldRebind(nat64, wake: true))
        precondition(filter.shouldRebind(home, wake: false))
        // An offline wake waits for the observer: the path coming back is
        // then delivered as a change, and the network loss itself too.
        filter.reset(home)
        precondition(!filter.shouldRebind(offline, wake: true))
        precondition(filter.observed == home)
        precondition(filter.shouldRebind(offline, wake: false))
        precondition(!filter.shouldRebind(offline, wake: true))
        precondition(filter.shouldRebind(home, wake: false))
        filter.reset(home)
        precondition(filter.shouldRebind(offline, wake: false))
        precondition(filter.shouldRebind(home, wake: true))
        // Without a recorded start path, a usable path rebinds as before.
        filter.reset(nil)
        precondition(filter.shouldRebind(home, wake: true) && filter.observed == home)
        filter.reset(nil)
        precondition(!filter.shouldRebind(offline, wake: true) && filter.observed == nil)
        precondition(filter.shouldRebind(home, wake: false))
    }

    /// A wake on the same network solicits the tunnel: counters left still
    /// for the whole window rebind, any reception or handshake cancels.
    private static func wakeCheck() {
        let window = WireGuardWakeCheck.windowMs
        precondition(window >= 5_000 && window <= 10_000)
        let asleep = WireGuardPeerStats(tx: 1_000, rx: 2_000, handshake: 1_800_000_000)
        var sent = asleep
        sent.tx += 148
        var check = WireGuardWakeCheck()
        precondition(check.observe(sent, nowMs: 0) == .idle)

        // Frozen counters: waiting, then a rebind at the deadline, once.
        var token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(token != nil && !check.isArmed)
        precondition(check.arm(token!, stats: asleep, nowMs: 100))
        precondition(!check.arm(token!, stats: sent, nowMs: 200))
        precondition(check.observe(asleep, nowMs: 1_100) == .waiting)
        precondition(check.observe(sent, nowMs: 100 + window - 1) == .waiting)
        precondition(check.observe(sent, nowMs: 100 + window) == .unanswered)
        precondition(!check.isArmed && check.observe(sent, nowMs: 100 + 2 * window) == .idle)

        // A reception, or a new handshake, cancels the rebind.
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        var answered = sent
        answered.rx += 92
        precondition(check.observe(answered, nowMs: 900) == .answered)
        precondition(check.observe(sent, nowMs: window) == .idle)
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        var handshake = sent
        handshake.handshake += 3
        precondition(check.observe(handshake, nowMs: 2_000) == .answered && !check.isArmed)

        // The window counts from the send (`arm` after the solicitation):
        // the answer to an initiation retransmitted after REKEY_TIMEOUT
        // (5 s, plus up to 333 ms of jitter) still cancels the rebind.
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 1_000))
        precondition(check.observe(sent, nowMs: 1_000 + 5_333) == .waiting)
        var retransmitted = sent
        retransmitted.tx += 148
        retransmitted.handshake += 6
        precondition(check.observe(retransmitted, nowMs: 1_000 + 5_333 + 300) == .answered)

        // Nothing sent (failed solicitation): no evidence, no rebind.
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.observe(asleep, nowMs: window) == .idle && !check.isArmed)

        // A newer wake replaces the window and the pending baseline.
        let first = check.pathEvent(wake: true, moved: false, satisfied: true)!
        let second = check.pathEvent(wake: true, moved: false, satisfied: true)!
        precondition(first != second && !check.arm(first, stats: asleep, nowMs: 0))
        precondition(check.arm(second, stats: asleep, nowMs: 3_000))
        precondition(check.observe(sent, nowMs: window) == .waiting)
        let third = check.pathEvent(wake: true, moved: false, satisfied: true)!
        precondition(!check.isArmed && check.arm(third, stats: sent, nowMs: 4_000))
        precondition(check.observe(sent, nowMs: 3_000 + window) == .waiting)
        var later = sent
        later.tx += 148
        precondition(check.observe(later, nowMs: 4_000 + window) == .unanswered)

        // A minor update on the same attachment keeps the window; a real
        // change of network or an offline wake ends it (the rebind and the
        // recovery of the path change take over, as before).
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.pathEvent(wake: false, moved: false, satisfied: true) == nil && check.isArmed)
        precondition(check.pathEvent(wake: false, moved: true, satisfied: true) == nil && !check.isArmed)
        precondition(check.observe(sent, nowMs: window) == .idle)
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.pathEvent(wake: true, moved: true, satisfied: true) == nil && !check.isArmed)
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.pathEvent(wake: true, moved: false, satisfied: false) == nil && !check.isArmed)
        // Path notifications never start a check.
        precondition(check.pathEvent(wake: false, moved: false, satisfied: true) == nil && !check.isArmed)

        // Sleep or a stopped tunnel cancels the window and a baseline still
        // on its way (the sample is read off the wake's thread).
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        check.cancel()
        precondition(!check.isArmed && check.observe(sent, nowMs: window) == .idle)
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        check.cancel()
        precondition(!check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.observe(sent, nowMs: window) == .idle)

        // With the rebind filter: same-network wake (check), then a real
        // change of network (rebind, check over).
        var home = PathObserver.State(satisfied: true, supportsIPv6: false, interfaceIndex: 4, interfaceName: "en0")
        home.supportsIPv4 = true
        home.gateways = ["192.168.1.1"]
        var cellular = home
        cellular.interfaceIndex = 7
        cellular.interfaceName = "pdp_ip0"
        cellular.gateways = []
        var filter = PathObserver.RebindFilter()
        filter.reset(home)
        var moved = filter.shouldRebind(home, wake: true)
        token = check.pathEvent(wake: true, moved: moved, satisfied: home.satisfied)
        precondition(!moved && token != nil && check.arm(token!, stats: asleep, nowMs: 0))
        moved = filter.shouldRebind(cellular, wake: false)
        precondition(moved && check.pathEvent(wake: false, moved: moved, satisfied: true) == nil)
        precondition(check.observe(sent, nowMs: window) == .idle)
        // A wake on another network rebinds at once, without a check.
        moved = filter.shouldRebind(home, wake: true)
        precondition(moved && check.pathEvent(wake: true, moved: moved, satisfied: true) == nil)
        precondition(!check.isArmed)

        // Peer health still waits 240 s of unanswered traffic on its own.
        var health = WireGuardPeerHealth()
        precondition(health.observe(asleep, nowMs: 0))
        precondition(health.observe(sent, nowMs: window))
    }

    private static func recoveryCandidates() throws {
        func candidate(_ address: String) -> JSONValue {
            let publicKey = Data(repeating: 1, count: 32).base64EncodedString().dropLast()
            let map: [String: JSONValue] = [
                "type": .string("vless-reality-raw"), "port": .int(443),
                "address": .string(address), "persistentKeepalive": .int(25),
                "maxParallelConnections": .int(2), "fingerprint": .string("chrome"),
                "uuid": .string(UUID().uuidString.lowercased()), "serverName": .string("example.org"),
                "publicKey": .string(String(publicKey)), "shortId": .string("")
            ]
            precondition(StealthProfile.decode(map) != nil)
            return .object(map)
        }
        let ipv4 = candidate("192.0.2.1")
        let ipv6 = candidate("2001:db8::1")
        let binding: [String: JSONValue] = [
            "accountId": .string("owner"), "deviceId": .string("phone"), "endpoint": .string("192.0.2.3:51820")
        ]
        func plan(_ expiry: Int64, automatic: Bool) -> StealthReplay {
            let request = TunnelRequest(method: "wireguard.connectStealth", args: .object(binding),
                                        secret: .object([
                                            "stealthCandidates": .array([ipv4, ipv6]),
                                            "stealthValidUntil": .int(expiry),
                                            "stealthAutomatic": .bool(automatic)
                                        ]))
            return StealthReplay(request)!
        }
        let current = plan(Int64.max, automatic: false)
        precondition(current.request(index: 1, ipv6: true)?.request.args?["stealth"] == ipv6)
        precondition(current.request(index: 1, ipv6: false)?.request.args?["stealth"] == ipv4)
        precondition(plan(0, automatic: false).request(index: 0, ipv6: true) == nil)
        var clear = TunnelRequest(method: "wireguard.updateStealthEntries",
                                  args: .object(binding), secret: .object([
                                      "stealthCandidates": .array([]), "stealthValidUntil": .int(0)
                                  ]))
        let cleared = try current.replacingEntries(clear)
        precondition(cleared?.changed == true)
        precondition(cleared?.plan.request(index: 0, ipv6: true) == nil)
        let repeated = try cleared?.plan.replacingEntries(clear)
        precondition(repeated?.changed == false)
        clear.secret = .object(["stealthCandidates": .array([ipv4]), "stealthValidUntil": .int(Int64.max)])
        let restored = try cleared?.plan.replacingEntries(clear)
        precondition(restored?.changed == true)
        precondition(restored?.plan.request(index: 0, ipv6: true)?.request.args?["stealth"] == ipv4)
        clear.args = .object(["accountId": .string("other")])
        let unbound = try current.replacingEntries(clear)
        precondition(unbound == nil)
        let fallback = plan(0, automatic: true).request(index: 0, ipv6: true)
        precondition(fallback?.request.method == "wireguard.connect" && fallback?.request.args?["stealth"] == nil)
    }

    private static func ipc() throws {
        let message = TunnelRequest(method: "wireguard.prepareConnection",
                                    args: .object(["killSwitch": .bool(false)]))
        let decoded = try TunnelRequest.decode(message.encoded())
        precondition(decoded.isSafeStart && decoded.args?["killSwitch"] == .bool(false))
        var invalid = message
        invalid.method = "wireguard.connect"
        precondition(!invalid.isSafeStart)
        invalid = message
        invalid.secret = .object([:])
        precondition(!invalid.isSafeStart)
        invalid = message
        invalid.args = .object(["stealth": .object([:])])
        precondition(!invalid.isSafeStart)
        do {
            _ = try TunnelRequest.decode(Data(count: TunnelIPC.maximumMessageBytes + 1))
            preconditionFailure("oversized message accepted")
        } catch TunnelIPCError.messageTooLarge {}
        let sample = TunnelSessionStatus(
            owner: .stealth, phase: .tunnel, killSwitch: false, ipv4Only: true,
            engineRunning: true, peerHealthy: false, connectInFlight: false, relayPort: nil,
            received: 10, sent: 20, latestHandshake: 1_800_000_000_000,
            recovering: true, stealthRecoveryStalled: true
        )
        let data = try JSONEncoder().encode(sample)
        let result = try JSONDecoder().decode(JSONValue.self, from: data)
        precondition(result["latestHandshake"]?.intValue == 1_800_000_000_000)
        precondition(result["stealthRecoveryStalled"] == .bool(true) && result["relayPort"] == nil)
        let failure = TunnelError("network_protection_failed")
        precondition(TunnelError(nsError: failure.nsError)?.code == failure.code)
    }
}
