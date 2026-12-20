// SPDX-License-Identifier: MPL-2.0

import Foundation
import NetworkExtension

@main
struct PacketTunnelTests {
    static func main() throws {
        standbyAndTunnel()
        validateServer()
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
