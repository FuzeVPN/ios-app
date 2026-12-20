import Foundation

/// Exercise the record format without a signed Keychain access group.
enum StoreKeys {
    static let activeTunnel = "active"
}

final class SecureStore {
    private var slots = [String: String]()

    func read(_ key: String) throws -> String? { slots[key] }
    func write(_ key: String, _ value: String) throws { slots[key] = value }
}

@main
struct TunnelTests {
    static func main() throws {
        try stateProjection()
        try ipc()
        cancellation()
    }

    private static func stateProjection() throws {
        let stage = TunnelStage(
            accountId: "account", deviceId: "device", locationId: "paris", locationName: "Paris",
            ipFamilies: ["ipv4", "ipv6"], owner: .stealth,
            prepare: TunnelRequest(method: "wireguard.prepareConnection"),
            connect: TunnelRequest(method: "wireguard.connectStealth", secret: .string("fixture-only"))
        )
        let store = SecureStore()
        var record = ActiveTunnel(stage)
        try record.persist(in: store)
        do {
            _ = try ActiveTunnel.read(from: store)
            preconditionFailure("Accepted an unproven session")
        } catch let error as BridgeError {
            precondition(error.code == "secure_storage_corrupt")
        }
        record.connectedAt = 1_755_123_456_789
        record.automatic = true
        try record.persist(in: store)
        let stored = try store.read(StoreKeys.activeTunnel)
        precondition(stored?.contains("fixture-only") == false)
        var state = TunnelState()
        precondition(state.map["status"] as? String == "idle")
        precondition(TunnelState.protection["always_on"] as? Bool == false)
        state.active = try ActiveTunnel.read(from: store)
        precondition(state.active?.automatic == true)
        state.owner = .stealth
        state.status = "connected"
        state.statistics = TunnelSessionStatus(
            owner: .stealth, phase: .tunnel, killSwitch: false, ipv4Only: false,
            engineRunning: true, peerHealthy: true, connectInFlight: false,
            relayPort: nil, received: 5_000_000_000, sent: 9, latestHandshake: 1_755_123_456_799
        )
        let map = state.map
        precondition(map["protocol"] as? String == "wireguard")
        precondition(map["transport"] as? String == "stealth")
        precondition(map["ip_families"] as? [String] == ["ipv4", "ipv6"])
        precondition(map["location_id"] as? String == "paris")
        precondition(map["account_id"] == nil && map["device_id"] == nil)
        precondition(map["received_bytes"] as? Int == 5_000_000_000)
        precondition(map["latest_handshake"] as? Int == 1_755_123_456_799)
        state.status = "error"
        state.message = "wireguard_stop_timeout"
        precondition(state.map["connected_at"] as? Int == record.connectedAt)
        precondition(state.map["ip_families"] == nil)
        state.active = nil
        precondition(state.map["location_id"] == nil && state.map["connected_at"] == nil)
        precondition(state.map["received_bytes"] == nil)
    }

    private static func ipc() throws {
        var prepare = TunnelRequest(method: "wireguard.prepareConnection", args: .object([
            "killSwitch": .bool(false), "dnsProtection": .bool(true),
            "webRtcProtection": .bool(false), "ipv4Only": .bool(true)
        ]))
        precondition(prepare.isSafeStart)
        prepare.secret = .object(["privateKey": .string("fixture-only")])
        precondition(!prepare.isSafeStart)
        prepare.secret = nil
        prepare.args = .object(["endpoint": .string("192.0.2.1:51820")])
        precondition(!prepare.isSafeStart)
        let call = TunnelRequest(method: TunnelMethod.sessionStatus)
        let decoded = try TunnelRequest.decode(call.encoded())
        precondition(decoded.id == call.id && decoded.secret == nil)
        let failure = TunnelError("tunnel_handshake_timeout")
        let answer = TunnelReply.failure(call.id, failure)
        let result = try TunnelReply.decode(answer.encoded())
        precondition(!result.ok && result.error?.code == failure.code && result.id == call.id)
        let remoteError = TunnelError(nsError: failure.nsError)
        precondition(remoteError?.code == failure.code)
        let oversized = String(repeating: "x", count: TunnelIPC.maximumMessageBytes)
        do {
            _ = try TunnelRequest(method: "test", args: .string(oversized)).encoded()
            preconditionFailure("Accepted an oversized request")
        } catch TunnelIPCError.messageTooLarge {}
    }

    private static func cancellation() {
        let commands = TunnelCommands()
        precondition(commands.reservePermission())
        precondition(!commands.reservePermission())
        commands.finishPermission()
        precondition(commands.reservePermission())
        let old = commands.current
        let latest = commands.supersede()
        precondition(latest != old && latest == commands.current)
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            let response = TunnelResponse<Int>()
            do {
                _ = try response.wait(seconds: 1) { commands.current != old }
                preconditionFailure("A superseded operation received a reply")
            } catch {
                precondition((error as? BridgeError)?.code == BridgeError.cancelled.code)
            }
            response.resolve(.success(12))
            let next = TunnelResponse<Int>()
            do {
                _ = try next.wait(seconds: 0.02)
                preconditionFailure("A late reply affected another command")
            } catch {
                precondition((error as? TunnelError)?.code == "broker_response_timeout")
            }
        }
        precondition(group.wait(timeout: .now() + 5) == .success)
    }
}
