import Foundation

/// Exercise the record format without a signed Keychain access group.
enum StoreKeys {
    static let activeTunnel = "active"
    static let pendingTunnel = "pending"
}

final class SecureStore {
    private var slots = [String: String]()

    func read(_ key: String) throws -> String? { slots[key] }
    func write(_ key: String, _ value: String) throws { slots[key] = value }
    func remove(_ key: String) throws { slots[key] = nil }
}

@main
struct TunnelTests {
    static func main() throws {
        try stateProjection()
        connectionEvidence()
        try ipc()
        cancellation()
        unrequestedEnd()
        lateReply()
        permissionWait()
        lateConnectProof()
        try relaunchAdoption()
        try relaunchWait()
    }

    private static func run(_ body: @escaping () -> Void) {
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group, execute: body)
        precondition(group.wait(timeout: .now() + 10) == .success)
    }

    private static func proven(_ owner: TunnelOwner) -> TunnelSessionStatus {
        TunnelSessionStatus(
            owner: owner, phase: .tunnel, killSwitch: false, ipv4Only: false,
            engineRunning: true, peerHealthy: true, connectInFlight: false, relayPort: nil
        )
    }

    /// A suspended process wakes up past its deadline. A reply delivered
    /// meanwhile is read once more instead of reporting a timeout.
    private static func lateReply() {
        run {
            let response = TunnelResponse<Int>()
            var checks = 0
            do {
                let value = try response.wait(seconds: 0) {
                    checks += 1
                    // The loop's single slice has expired: the reply arrives
                    // between the last slice and the final reading.
                    if checks == 2 { response.resolve(.success(7)) }
                    return false
                }
                precondition(value == 7 && checks == 2)
            } catch {
                preconditionFailure("A reply received after the deadline was lost")
            }
            // Cancellation still wins over a late reply: the operation is
            // superseded after the loop, just as its reply arrives.
            let superseded = TunnelResponse<Int>()
            var calls = 0
            do {
                _ = try superseded.wait(seconds: 0) {
                    calls += 1
                    guard calls >= 2 else { return false }
                    superseded.resolve(.success(3))
                    return true
                }
                preconditionFailure("A superseded operation received a reply")
            } catch {
                precondition((error as? BridgeError)?.code == BridgeError.cancelled.code)
                precondition(calls == 2)
            }
        }
    }

    /// The system alert may stay open for any time. Only a superseding
    /// command or the end of the session ends that wait.
    private static func permissionWait() {
        // A new configuration shows the alert; re-enabling an existing one
        // keeps the previous bound.
        precondition(TunnelManager.saveTimeout(existing: false) == nil)
        precondition(TunnelManager.saveTimeout(existing: true) == 120)
        run {
            let decision = TunnelResponse<Bool>()
            let start = DispatchTime.now()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { decision.resolve(.success(true)) }
            do {
                let allowed = try decision.wait(seconds: nil)
                precondition(allowed)
                precondition(DispatchTime.now() >= start + 0.4)
            } catch {
                preconditionFailure("An unbounded wait ended without a decision")
            }
            let commands = TunnelCommands()
            let epoch = commands.current
            let open = TunnelResponse<Bool>()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { _ = commands.supersede() }
            do {
                _ = try open.wait(seconds: nil) { commands.current != epoch }
                preconditionFailure("A superseded permission request kept waiting")
            } catch {
                precondition((error as? BridgeError)?.code == BridgeError.cancelled.code)
            }
        }
    }

    /// Without connect's reply, only the extension's report of the same
    /// engine in the tunnel phase with a healthy peer adopts the tunnel.
    private static func lateConnectProof() {
        for owner in [TunnelOwner.wireguard, .amneziawg, .stealth, .openvpn] {
            precondition(proven(owner).provesConnection(for: owner))
            for other in TunnelOwner.allCases where other != owner {
                precondition(!proven(owner).provesConnection(for: other))
            }
        }
        precondition(!proven(.none).provesConnection(for: .none))
        var sample = proven(.wireguard)
        sample.phase = .connecting
        precondition(!sample.provesConnection(for: .wireguard))
        sample.phase = .standby
        precondition(!sample.provesConnection(for: .wireguard))
        sample = proven(.wireguard)
        sample.engineRunning = false
        precondition(!sample.provesConnection(for: .wireguard))
        sample = proven(.wireguard)
        sample.peerHealthy = nil
        precondition(!sample.provesConnection(for: .wireguard))
        sample.peerHealthy = false
        precondition(!sample.provesConnection(for: .wireguard))
        sample = proven(.wireguard)
        sample.connectInFlight = true
        precondition(!sample.provesConnection(for: .wireguard))
        sample = proven(.wireguard)
        sample.recovering = true
        precondition(!sample.provesConnection(for: .wireguard))
    }

    /// A relaunch adopts a running provider only from its own unproven
    /// marker, for the account and device still bound, once proven.
    private static func relaunchAdoption() throws {
        let stage = TunnelStage(
            accountId: "account", deviceId: "device", locationId: "paris", locationName: "Paris",
            ipFamilies: ["ipv4"], owner: .openvpn,
            prepare: TunnelRequest(method: "openvpn.prepareConnection"),
            connect: TunnelRequest(method: "openvpn.connect", secret: .string("fixture-only"))
        )
        let store = SecureStore()
        var marker = ActiveTunnel(stage)
        marker.automatic = true
        marker.connectedAt = 1
        try marker.persistPending(in: store, at: 1_755_123_400_000)
        let none = try ActiveTunnel.read(from: store)
        precondition(none == nil, "A marker is not a proven record")
        let text = try store.read(StoreKeys.pendingTunnel)
        precondition(text?.contains("fixture-only") == false)
        guard let pending = try ActiveTunnel.readPending(from: store) else {
            preconditionFailure("The marker was not saved")
        }
        precondition(pending.connectedAt == nil && pending.automatic == true)
        precondition(pending.pendingSince == 1_755_123_400_000)
        precondition(pending.owner == .openvpn && pending.locationId == "paris")

        precondition(pending.bound(activeUser: "account", device: "device"))
        precondition(!pending.bound(activeUser: "other", device: "device"))
        precondition(!pending.bound(activeUser: "account", device: "other"))
        precondition(!pending.bound(activeUser: nil, device: nil))

        precondition(pending.adopted(by: nil) == nil)
        precondition(pending.adopted(by: proven(.wireguard)) == nil)
        var standby = proven(.openvpn)
        standby.phase = .standby
        precondition(pending.adopted(by: standby) == nil)
        var unhealthy = proven(.openvpn)
        unhealthy.peerHealthy = false
        precondition(pending.adopted(by: unhealthy) == nil)
        guard let record = pending.adopted(by: proven(.openvpn), at: 1_755_123_456_789) else {
            preconditionFailure("A proven provider was not adopted")
        }
        precondition(record.connectedAt == 1_755_123_456_789 && record.automatic == true)
        precondition(record.pendingSince == nil)
        try record.persist(in: store)
        ActiveTunnel.clearPending(in: store)
        let saved = try ActiveTunnel.read(from: store)
        precondition(saved?.connectedAt == 1_755_123_456_789 && saved?.accountId == "account")
        let cleared = try ActiveTunnel.readPending(from: store)
        precondition(cleared == nil)

        // A malformed or proven record in the marker slot is no marker.
        try store.write(StoreKeys.pendingTunnel, "{")
        let malformed = try ActiveTunnel.readPending(from: store)
        precondition(malformed == nil)
        try store.write(StoreKeys.pendingTunnel, try store.read(StoreKeys.activeTunnel) ?? "")
        let provenRecord = try ActiveTunnel.readPending(from: store)
        precondition(provenRecord == nil)
    }

    /// A relaunch during the connection waits while the attempt may still
    /// complete, within its own deadlines, and stops the provider otherwise.
    private static func relaunchWait() throws {
        let stage = TunnelStage(
            accountId: "account", deviceId: "device", locationId: "paris", locationName: "Paris",
            ipFamilies: ["ipv4"], owner: .openvpn,
            prepare: TunnelRequest(method: "openvpn.prepareConnection"),
            connect: TunnelRequest(method: "openvpn.connect", secret: .string("fixture-only"))
        )
        let store = SecureStore()
        let started = 1_755_123_400_000
        try ActiveTunnel(stage).persistPending(in: store, at: started)
        guard let marker = try ActiveTunnel.readPending(from: store) else {
            preconditionFailure("The marker was not saved")
        }
        let soon = started + 5_000
        let late = started + ActiveTunnel.pendingGrace
        func outcome(_ sample: TunnelSessionStatus?, connected: Bool = true, settling: Bool = false,
                     now: Int? = nil, of pending: ActiveTunnel? = nil) -> String {
            let time = now ?? soon
            let subject = pending ?? marker
            switch subject.adoption(by: sample, systemConnected: connected, systemSettling: settling, now: time) {
            case .adopt(let record):
                precondition(record.connectedAt == time && record.pendingSince == nil)
                return "adopt"
            case .wait:
                return "wait"
            case .reject:
                return "reject"
            }
        }

        // Proof adopts at any time, but only once the system reports connected.
        precondition(outcome(proven(.openvpn)) == "adopt")
        precondition(outcome(proven(.openvpn), now: late + 60_000) == "adopt")
        precondition(outcome(proven(.openvpn), connected: false, settling: true) == "wait")
        precondition(outcome(proven(.openvpn), connected: false, settling: true, now: late) == "reject")
        precondition(outcome(proven(.openvpn), connected: false) == "reject")

        // A missing reply waits like a missed sample, within the deadlines.
        precondition(outcome(nil) == "wait")
        precondition(outcome(nil, connected: false, settling: true) == "wait")
        precondition(outcome(nil, now: late - 1) == "wait")
        precondition(outcome(nil, now: late) == "reject")
        precondition(outcome(nil, now: started - 1) == "reject")
        precondition(outcome(nil, connected: false) == "reject")

        // connect is still under way for this attempt.
        var sample = proven(.openvpn)
        sample.phase = .connecting
        sample.engineRunning = false
        sample.peerHealthy = nil
        sample.connectInFlight = true
        precondition(outcome(sample) == "wait")
        precondition(outcome(sample, now: late) == "reject")
        sample.owner = .none
        precondition(outcome(sample) == "wait")
        sample.owner = .wireguard
        precondition(outcome(sample) == "reject")
        sample = proven(.openvpn)
        sample.connectInFlight = true
        precondition(outcome(sample) == "wait")

        // The engine of this attempt runs but is not proven yet.
        sample = proven(.openvpn)
        sample.peerHealthy = nil
        precondition(outcome(sample) == "wait")
        sample.peerHealthy = false
        precondition(outcome(sample) == "wait")
        precondition(outcome(sample, now: late) == "reject")
        sample = proven(.openvpn)
        sample.recovering = true
        precondition(outcome(sample) == "wait")

        // Nothing left to complete: an abandoned standby, a stopped engine,
        // or another engine.
        sample = proven(.openvpn)
        sample.phase = .standby
        sample.engineRunning = false
        sample.peerHealthy = nil
        precondition(outcome(sample) == "reject")
        sample.owner = .none
        precondition(outcome(sample) == "reject")
        sample = proven(.openvpn)
        sample.engineRunning = false
        precondition(outcome(sample) == "reject")
        precondition(outcome(proven(.wireguard)) == "reject")

        // A marker without its start time is never waited for.
        var undated = marker
        undated.pendingSince = nil
        precondition(outcome(nil, of: undated) == "reject")
        precondition(outcome(proven(.openvpn), of: undated) == "adopt")
    }

    /// A stop from Settings, or the late end of a timed-out stop, is no
    /// failure. Only a provider or system error, or a revoked configuration,
    /// is published as an error.
    private static func unrequestedEnd() {
        func end(authorized: Bool = true, _ cause: TunnelDisconnectCause) -> (status: String, message: String?) {
            TunnelState.unrequestedEnd(authorized: authorized, cause: cause) { "mapped_" + $0.code }
        }
        var result = end(.none)
        precondition(result.status == "idle" && result.message == nil)
        result = end(.provider(TunnelError("tunnel_failure")))
        precondition(result.status == "error" && result.message == "mapped_tunnel_failure")
        result = end(.system)
        precondition(result.status == "error" && result.message == "tunnel_disconnected")
        for cause in [TunnelDisconnectCause.none, .system, .provider(TunnelError("tunnel_failure"))] {
            result = end(authorized: false, cause)
            precondition(result.status == "error" && result.message == "tun_permission_revoked")
        }
        // Without a loaded configuration nothing proves a clean stop.
        let manager = TunnelManager()
        precondition(manager.lastDisconnectCause() == .system)
        precondition(manager.lastDisconnectError() == nil)
        precondition(!manager.authorized)
    }

    private static func connectionEvidence() {
        func observe(_ sample: TunnelSessionStatus?, owner: TunnelOwner = .wireguard,
                     systemConnected: Bool = true, online: Bool = true) -> TunnelObservation? {
            TunnelObservation(sample, owner: owner, systemConnected: systemConnected, online: online)
        }

        // A path change just after the handshake can leave the engine up.
        var sample = TunnelSessionStatus(
            owner: .wireguard, phase: .tunnel, killSwitch: false, ipv4Only: false,
            engineRunning: true, peerHealthy: false, connectInFlight: false,
            relayPort: nil, recovering: true
        )
        precondition(observe(sample) == .wireGuardRecovery)
        precondition(observe(sample, online: false) == .waitingForNetwork)
        precondition(observe(sample, owner: .stealth) == nil)
        sample.peerHealthy = true
        precondition(observe(sample) == .wireGuardRecovery)

        // A lost response must not carry the preceding recovery's claim.
        precondition(observe(nil) == .checking)
        precondition(observe(nil, owner: .openvpn) == .checking)
        precondition(TunnelObservation.checking.rawValue == "tunnel_status_unknown")
        sample.recovering = nil
        precondition(observe(sample) == .connected)
        precondition(observe(sample, systemConnected: false) == .checking)
        sample.connectInFlight = true
        precondition(observe(sample) == .checking)
        sample.connectInFlight = false
        sample.peerHealthy = nil
        precondition(observe(sample) == .checking)
        sample.peerHealthy = false
        precondition(observe(sample) == .checking)
        sample.engineRunning = false
        precondition(observe(sample) == nil)
        sample.phase = .standby
        sample.owner = .stealth
        precondition(observe(sample, owner: .stealth) == nil)
        sample.recovering = true
        sample.stealthRecoveryStalled = true
        precondition(observe(sample, owner: .stealth) == .stealthStalled)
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
        var reconnecting = state
        reconnecting.owner = .openvpn
        reconnecting.active?.owner = .openvpn
        reconnecting.statistics?.owner = .openvpn
        reconnecting.statistics?.peerHealthy = false
        reconnecting.status = "connecting"
        reconnecting.message = TunnelObservation.openVpnRecovery.rawValue
        precondition(reconnecting.map["openvpn_interface_held"] == nil)
        reconnecting.statistics?.recovering = true
        precondition(reconnecting.map["openvpn_interface_held"] as? Bool == true)
        reconnecting.message = TunnelObservation.checking.rawValue
        reconnecting.statistics = nil
        precondition(reconnecting.map["openvpn_interface_held"] == nil)
        precondition(reconnecting.map["ip_families"] == nil)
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
