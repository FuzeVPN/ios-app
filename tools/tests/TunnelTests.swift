import Foundation

/// Exercise the record format without a signed Keychain access group.
enum StoreKeys {
    static let activeTunnel = "active"
    static let pendingTunnel = "pending"
}

final class SecureStore {
    struct Transaction {
        var slots = [String: String]()
        mutating func write(_ key: String, _ value: String) { slots[key] = value }
        mutating func remove(_ key: String) { slots[key] = nil }
    }

    private var saved = Transaction()
    var failNextCommit = false
    private(set) var commits = 0

    func commit(_ body: (inout Transaction) throws -> Void) throws {
        var next = saved
        try body(&next)
        if failNextCommit {
            failNextCommit = false
            throw BridgeError("secure_storage_write_failed")
        }
        saved = next
        commits += 1
    }

    func read(_ key: String) throws -> String? { saved.slots[key] }
    func write(_ key: String, _ value: String) throws { try commit { $0.write(key, value) } }
    func remove(_ key: String) throws { try commit { $0.remove(key) } }
}

@main
struct TunnelTests {
    static func main() throws {
        try stateProjection()
        connectionEvidence()
        try ipc()
        cancellation()
        unrequestedEnd()
        stopDuringConnect()
        lateReply()
        permissionWait()
        connectCompletion()
        try automaticMoves()
        try interruptedRecordChanges()
        try relaunchAdoption()
        try relaunchWait()
        try automaticFallback()
        try relaunchShowsPending()
        uncertainProviderAndDelayedEnd()
        identityActions()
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

    /// Without connect's reply, only the extension's report that the same
    /// engine completed its connect adopts the tunnel: a connect left in the
    /// tunnel phase, or a recovery, which only a successful connect arms.
    private static func connectCompletion() {
        for owner in [TunnelOwner.wireguard, .amneziawg, .stealth, .openvpn] {
            precondition(proven(owner).completesConnect(for: owner))
            for other in TunnelOwner.allCases where other != owner {
                precondition(!proven(owner).completesConnect(for: other))
            }
        }
        precondition(!proven(.none).completesConnect(for: .none))
        var sample = proven(.wireguard)
        sample.phase = .connecting
        precondition(!sample.completesConnect(for: .wireguard))
        sample.phase = .standby
        precondition(!sample.completesConnect(for: .wireguard))
        sample = proven(.wireguard)
        sample.engineRunning = false
        precondition(!sample.completesConnect(for: .wireguard))
        sample = proven(.wireguard)
        sample.connectInFlight = true
        precondition(!sample.completesConnect(for: .wireguard))

        // A peer not healthy yet, or an OpenVPN reconnection, still follows
        // a completed connect.
        sample = proven(.wireguard)
        sample.peerHealthy = nil
        precondition(sample.completesConnect(for: .wireguard))
        sample.peerHealthy = false
        precondition(sample.completesConnect(for: .wireguard))
        sample = proven(.openvpn)
        sample.peerHealthy = nil
        precondition(sample.completesConnect(for: .openvpn))

        // A recovery holds the routes of a proven connection, also while a
        // stealth relay is rebuilt in standby or a candidate is replayed.
        sample = proven(.stealth)
        sample.recovering = true
        sample.peerHealthy = false
        precondition(sample.completesConnect(for: .stealth))
        sample.phase = .standby
        sample.engineRunning = false
        sample.connectInFlight = true
        precondition(sample.completesConnect(for: .stealth))
        precondition(!sample.completesConnect(for: .wireguard))
        sample.recovering = nil
        precondition(!sample.completesConnect(for: .stealth))
    }

    /// Automatic leaves a frozen protocol inside the extension, also while
    /// this process is suspended or gone: the record follows the engine that
    /// replaced the one it connected, and nothing else does.
    private static func automaticMoves() throws {
        let stage = TunnelStage(
            accountId: "account", deviceId: "device", locationId: "paris", locationName: "Paris",
            ipFamilies: ["ipv4", "ipv6"], owner: .wireguard,
            prepare: TunnelRequest(method: "wireguard.prepareConnection"),
            connect: TunnelRequest(method: "wireguard.connect")
        )
        var record = ActiveTunnel(stage)
        record.automatic = true
        record.stealthEndpoint = "192.0.2.3:51820"
        record.connectedAt = 7
        precondition(!record.follow(proven(.wireguard)) && !record.follow(proven(.amneziawg)))

        // The first connect of this process is still proven by the new engine.
        var sample = proven(.amneziawg)
        sample.ipv4Only = true
        sample.replacedOwner = .wireguard
        precondition(sample.completesConnect(for: .amneziawg) && !sample.completesConnect(for: .wireguard))
        precondition(TunnelObservation(sample, owner: .wireguard, systemConnected: true, online: true) == .connected)
        precondition(TunnelObservation(sample, owner: .stealth, systemConnected: true, online: true) == nil)
        var marker = ActiveTunnel(stage)
        marker.automatic = true
        marker.stealthEndpoint = "192.0.2.3:51820"
        guard let adopted = marker.adopted(by: sample, at: 9) else {
            preconditionFailure("A tunnel moved by Automatic was not adopted")
        }
        precondition(adopted.owner == .amneziawg && adopted.connectedAt == 9)
        precondition(adopted.ipFamilies == ["ipv4"] && adopted.stealthEndpoint == marker.stealthEndpoint)
        marker.automatic = false
        precondition(marker.adopted(by: sample, at: 9) == nil)

        precondition(record.follow(sample))
        precondition(record.owner == .amneziawg && record.ipFamilies == ["ipv4"])
        precondition(record.connectedAt == 7 && !record.follow(sample))
        // It freezes in turn: Stealth, whose entries relay to that endpoint.
        sample = proven(.stealth)
        sample.replacedOwner = .wireguard
        precondition(record.follow(sample) && record.owner == .stealth)
        precondition(record.ipFamilies == ["ipv4", "ipv6"] && record.stealthEndpoint == "192.0.2.3:51820")
        // The first protocol works again, or its entries expired.
        sample = proven(.wireguard)
        sample.replacedOwner = .wireguard
        precondition(record.follow(sample) && record.owner == .wireguard)

        // An attempt under way, a protocol chosen by the user, or another
        // family's engine never moves the record.
        sample = proven(.amneziawg)
        sample.replacedOwner = .wireguard
        sample.connectInFlight = true
        precondition(!record.follow(sample))
        sample.connectInFlight = false
        sample.owner = .openvpn
        precondition(!record.follow(sample))
        sample.owner = .amneziawg
        record.automatic = false
        precondition(!record.follow(sample) && record.owner == .wireguard)
    }

    /// Simulate process death at each durable boundary. Even if clearing
    /// the stopped engine failed, the very next attempt stands alone.
    private static func interruptedRecordChanges() throws {
        let store = SecureStore()
        var previous = ActiveTunnel(stage(.wireguard))
        previous.connectedAt = 100
        try previous.persist(in: store)
        var state = TunnelState()
        state.recover(previous)
        store.failNextCommit = true
        precondition(!state.clearTunnel(in: store), "The durable trace still owns the terminal notice")
        let stale = try ActiveTunnel.read(from: store)
        precondition(state.active == nil && stale?.owner == .wireguard && store.commits == 1)

        let attempt = ActiveTunnel(stage(.openvpn))
        store.failNextCommit = true
        do {
            try attempt.persistPending(in: store, at: 200)
            preconditionFailure("An unrecorded attempt was allowed to start")
        } catch let failure as BridgeError {
            precondition(failure.code == "secure_storage_write_failed")
        }
        let retained = try ActiveTunnel.read(from: store)
        let absent = try ActiveTunnel.readPending(from: store)
        precondition(retained?.owner == .wireguard && absent == nil && store.commits == 1)

        try attempt.persistPending(in: store, at: 201)
        let gone = try ActiveTunnel.read(from: store)
        let pending = try ActiveTunnel.readPending(from: store)
        precondition(gone == nil && pending?.owner == .openvpn && store.commits == 2)
        guard let adopted = pending?.adopted(by: proven(.openvpn), at: 300) else {
            preconditionFailure("The new provider was not adopted")
        }
        store.failNextCommit = true
        do {
            try adopted.persist(in: store)
            preconditionFailure("Failed proof was reported as durable")
        } catch let failure as BridgeError {
            precondition(failure.code == "secure_storage_write_failed")
        }
        let notYetProven = try ActiveTunnel.read(from: store)
        let surviving = try ActiveTunnel.readPending(from: store)
        precondition(notYetProven == nil && surviving?.pendingSince == 201 && store.commits == 2)

        try adopted.persist(in: store)
        let active = try ActiveTunnel.read(from: store)
        let cleared = try ActiveTunnel.readPending(from: store)
        precondition(active?.owner == .openvpn && cleared == nil && store.commits == 3)
        precondition(state.clearTunnel(in: store))
        let stopped = try ActiveTunnel.read(from: store)
        precondition(stopped == nil && store.commits == 4)
    }

    /// Before reading a binding, a live provider offers a stop but gives no
    /// account, location, protocol or IP family to the UI. A dying engine
    /// gets a bounded wait for the corresponding system notification.
    private static func uncertainProviderAndDelayedEnd() {
        var state = TunnelState()
        let store = SecureStore()
        state.update("connecting", TunnelObservation.checking.rawValue, owner: nil)
        precondition(state.awaitingAssociation && !state.awaitsNextStop)
        precondition(state.map["location_id"] == nil && state.map["protocol"] == nil)
        precondition(state.map["ip_families"] == nil && state.map["observed_at"] == nil)
        state.update("disconnecting", nil, owner: nil)
        precondition(state.awaitingAssociation)
        state.stopUnconfirmed = true
        precondition(!state.awaitingAssociation && state.awaitsNextStop)
        precondition(state.clearTunnel(in: store))
        state.update("idle", nil, owner: nil)
        precondition(!state.awaitingAssociation)

        let record = ActiveTunnel(stage(.openvpn))
        precondition(state.showPending(record) && !state.awaitingAssociation)
        let t = DispatchTime.now()
        var stopped = proven(.openvpn)
        stopped.engineRunning = false
        stopped.peerHealthy = nil
        precondition(state.waitingForEnd(of: record, sample: stopped, now: t))
        precondition(state.waitingForEnd(of: record, sample: stopped, now: t + 1))
        precondition(!state.waitingForEnd(of: record, sample: stopped, now: t + 2))
        precondition(!state.waitingForEnd(of: record, sample: stopped, now: t + 3))
        precondition(!state.waitingForEnd(of: record, sample: proven(.openvpn), now: t + 4))
        precondition(state.waitingForEnd(of: record, sample: stopped, now: t + 5))
        precondition(!state.waitingForEnd(of: ActiveTunnel(stage(.wireguard)), sample: stopped))
        stopped.connectInFlight = true
        precondition(!state.waitingForEnd(of: record, sample: stopped))
        stopped.connectInFlight = false
        stopped.recovering = true
        precondition(!state.waitingForEnd(of: record, sample: stopped))
        stopped.recovering = nil
        stopped.phase = .standby
        precondition(!state.waitingForEnd(of: record, sample: stopped))

        var moved = ActiveTunnel(stage(.wireguard))
        stopped.phase = .tunnel
        stopped.owner = .amneziawg
        stopped.replacedOwner = .wireguard
        precondition(!state.waitingForEnd(of: moved, sample: stopped))
        moved.automatic = true
        precondition(state.waitingForEnd(of: moved, sample: stopped, now: t + 6))
        precondition(state.clearTunnel(in: store))
        precondition(state.waitingForEnd(of: moved, sample: stopped, now: t + 10))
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
        var inFlight = proven(.openvpn)
        inFlight.connectInFlight = true
        precondition(pending.adopted(by: inFlight) == nil)
        // An OpenVPN reconnection after the connect: refresh observes it.
        var unhealthy = proven(.openvpn)
        unhealthy.peerHealthy = false
        precondition(pending.adopted(by: unhealthy, at: 7)?.connectedAt == 7)
        guard let record = pending.adopted(by: proven(.openvpn), at: 1_755_123_456_789) else {
            preconditionFailure("A proven provider was not adopted")
        }
        precondition(record.connectedAt == 1_755_123_456_789 && record.automatic == true)
        precondition(record.pendingSince == nil)
        try record.persist(in: store)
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

    private static func stage(_ owner: TunnelOwner) -> TunnelStage {
        let family = owner == .openvpn ? "openvpn" : "wireguard"
        return TunnelStage(
            accountId: "account", deviceId: "device", locationId: "paris", locationName: "Paris",
            ipFamilies: ["ipv4"], owner: owner,
            prepare: TunnelRequest(method: family + ".prepareConnection"),
            connect: TunnelRequest(method: family + ".connect", secret: .string("fixture-only"))
        )
    }

    /// A relaunch adopts an attempt whose connect completed, even while its
    /// peer recovers, waits on a missing reply or a connect still in flight
    /// within its deadlines, and stops the provider otherwise.
    private static func relaunchWait() throws {
        let store = SecureStore()
        let started = 1_755_123_400_000
        try ActiveTunnel(stage(.openvpn)).persistPending(in: store, at: started)
        guard let marker = try ActiveTunnel.readPending(from: store) else {
            preconditionFailure("The marker was not saved")
        }
        let soon = started + 5_000
        let late = started + ActiveTunnel.pendingGrace
        // The swipe-then-reopen case: three minutes later.
        let reopened = started + 180_000
        func outcome(_ sample: TunnelSessionStatus?, connected: Bool = true, settling: Bool = false,
                     now: Int? = nil, of pending: ActiveTunnel? = nil) -> String {
            let time = now ?? soon
            let subject = pending ?? marker
            switch subject.adoption(by: sample, systemConnected: connected, systemSettling: settling, now: time) {
            case .adopt(let record):
                precondition(record.connectedAt == time && record.pendingSince == nil)
                precondition(record.owner == subject.owner && record.locationId == subject.locationId)
                return "adopt"
            case .wait:
                return "wait"
            case .reject:
                return "reject"
            }
        }

        // A completed connect adopts at any time while the provider runs;
        // observe then publishes checking until the system reports connected.
        precondition(outcome(proven(.openvpn)) == "adopt")
        precondition(outcome(proven(.openvpn), now: late + 60_000) == "adopt")
        precondition(outcome(proven(.openvpn), connected: false, settling: true) == "adopt")
        precondition(outcome(proven(.openvpn), connected: false, settling: true, now: late) == "adopt")
        precondition(outcome(proven(.openvpn), connected: false) == "reject")

        // The engine of this attempt runs, its peer not healthy yet or
        // reconnecting: a proven record would only be observed.
        var sample = proven(.openvpn)
        sample.peerHealthy = nil
        precondition(outcome(sample) == "adopt")
        precondition(outcome(sample, now: reopened) == "adopt")
        sample.peerHealthy = false
        precondition(outcome(sample, now: reopened) == "adopt")
        guard case .adopt(let reconnecting) = marker.adoption(
            by: sample, systemConnected: true, systemSettling: false, now: reopened
        ) else { preconditionFailure("An OpenVPN reconnection was not adopted") }
        precondition(TunnelObservation(sample, owner: reconnecting.owner, systemConnected: true,
                                       online: true) == .openVpnRecovery)

        // A recovery of a stealth tunnel after the deadlines, also while its
        // relay is rebuilt in standby or the network is gone.
        try ActiveTunnel(stage(.stealth)).persistPending(in: store, at: started)
        guard let stealth = try ActiveTunnel.readPending(from: store) else {
            preconditionFailure("The marker was not saved")
        }
        sample = proven(.stealth)
        sample.recovering = true
        sample.peerHealthy = false
        precondition(outcome(sample, now: reopened, of: stealth) == "adopt")
        sample.phase = .standby
        sample.engineRunning = false
        sample.connectInFlight = true
        precondition(outcome(sample, now: reopened, of: stealth) == "adopt")
        precondition(TunnelObservation(sample, owner: .stealth, systemConnected: true,
                                       online: false) == .waitingForNetwork)
        precondition(TunnelObservation(sample, owner: .stealth, systemConnected: true,
                                       online: true) == .wireGuardRecovery)
        // Another engine's recovery is never this attempt's.
        precondition(outcome(sample, now: reopened) == "reject")

        // A missing reply waits like a missed sample of a proven record,
        // also past the deadlines, while the provider runs.
        precondition(outcome(nil) == "wait")
        precondition(outcome(nil, connected: false, settling: true) == "wait")
        precondition(outcome(nil, now: late) == "wait")
        precondition(outcome(nil, now: reopened) == "wait")
        precondition(outcome(nil, now: started - 1) == "wait")
        precondition(outcome(nil, connected: false) == "reject")
        precondition(outcome(nil, connected: false, now: reopened) == "reject")

        // connect is still under way for this attempt, within its deadlines.
        sample = proven(.openvpn)
        sample.phase = .connecting
        sample.engineRunning = false
        sample.peerHealthy = nil
        sample.connectInFlight = true
        precondition(outcome(sample) == "wait")
        precondition(outcome(sample, now: late - 1) == "wait")
        precondition(outcome(sample, now: late) == "reject")
        precondition(outcome(sample, now: started - 1) == "reject")
        sample.owner = .none
        precondition(outcome(sample) == "wait")
        sample.owner = .wireguard
        precondition(outcome(sample) == "reject")
        // Its engine is up, connect's reply not sent yet.
        sample = proven(.openvpn)
        sample.connectInFlight = true
        precondition(outcome(sample) == "wait")
        precondition(outcome(sample, now: late) == "reject")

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
        precondition(outcome(proven(.wireguard), now: reopened) == "reject")

        // A marker without its start time never waits for a connect in
        // flight, but its completed connect is still adopted.
        var undated = marker
        undated.pendingSince = nil
        sample = proven(.openvpn)
        sample.connectInFlight = true
        precondition(outcome(sample, of: undated) == "reject")
        precondition(outcome(nil, of: undated) == "wait")
        precondition(outcome(proven(.openvpn), of: undated) == "adopt")
    }

    /// Once its entries expire, the extension rebuilds an Automatic Stealth
    /// tunnel as direct WireGuard: that engine proves the same attempt, for a
    /// relaunch and for a reply read after a suspension. Nothing else does.
    private static func automaticFallback() throws {
        let store = SecureStore()
        let started = 1_755_123_400_000
        // Fifteen days later: the entries of the attempt have expired.
        let reopened = started + 15 * 86_400_000
        func marker(_ owner: TunnelOwner, automatic: Bool) throws -> ActiveTunnel {
            var attempt = ActiveTunnel(stage(owner))
            attempt.automatic = automatic
            attempt.stealthEndpoint = owner == .stealth ? "192.0.2.1:51820" : nil
            try attempt.persistPending(in: store, at: started)
            guard let pending = try ActiveTunnel.readPending(from: store) else {
                preconditionFailure("The marker was not saved")
            }
            return pending
        }
        func outcome(_ pending: ActiveTunnel, _ sample: TunnelSessionStatus) -> String {
            switch pending.adoption(by: sample, systemConnected: true, systemSettling: false, now: reopened) {
            case .adopt(let record):
                precondition(record.connectedAt == reopened && record.pendingSince == nil)
                precondition(record.automatic == pending.automatic)
                precondition(record.stealthEndpoint == pending.stealthEndpoint)
                return "adopt " + record.owner.rawValue
            case .wait:
                return "wait"
            case .reject:
                return "reject"
            }
        }
        let automatic = try marker(.stealth, automatic: true)
        let manual = try marker(.stealth, automatic: false)
        let direct = try marker(.wireguard, automatic: true)
        let openvpn = try marker(.openvpn, automatic: false)
        // WireGuardRecovery names the engine it replaced on its own.
        func moved(_ engine: TunnelOwner, from previous: TunnelOwner) -> TunnelSessionStatus {
            var sample = proven(engine)
            sample.replacedOwner = previous
            return sample
        }
        let rebuilt = moved(.wireguard, from: .stealth)

        precondition(outcome(automatic, rebuilt) == "adopt wireguard")
        precondition(outcome(automatic, proven(.stealth)) == "adopt stealth")
        precondition(outcome(direct, moved(.stealth, from: .wireguard)) == "adopt stealth")
        var recovering = rebuilt
        recovering.recovering = true
        recovering.peerHealthy = false
        precondition(outcome(automatic, recovering) == "adopt wireguard")
        // Stealth chosen by hand never falls back; no other engine qualifies.
        precondition(outcome(manual, rebuilt) == "reject")
        precondition(outcome(automatic, proven(.wireguard)) == "reject")
        precondition(outcome(automatic, moved(.openvpn, from: .stealth)) == "reject")
        precondition(outcome(automatic, proven(.amneziawg)) == "reject")
        precondition(outcome(direct, proven(.stealth)) == "reject")
        precondition(outcome(openvpn, proven(.wireguard)) == "reject")
        // Neither a standby nor a connect still in flight proves WireGuard.
        var standby = rebuilt
        standby.phase = .standby
        standby.engineRunning = false
        standby.peerHealthy = nil
        precondition(outcome(automatic, standby) == "reject")
        var inFlight = rebuilt
        inFlight.connectInFlight = true
        precondition(outcome(automatic, inFlight) == "reject")

        // connect's reply: the stage in use, of the same plan, is then proven.
        let plan = [stage(.wireguard), stage(.amneziawg), stage(.stealth)]
        precondition(automatic.provenStage(plan[2], of: plan, by: rebuilt).owner == .wireguard)
        precondition(direct.provenStage(plan[0], of: plan, by: moved(.stealth, from: .wireguard)).owner == .stealth)
        precondition(automatic.provenStage(plan[2], of: plan, by: proven(.stealth)).owner == .stealth)
        precondition(automatic.provenStage(plan[2], of: plan, by: standby).owner == .stealth)
        precondition(manual.provenStage(plan[2], of: plan, by: rebuilt).owner == .stealth)
        precondition(automatic.provenStage(plan[2], of: [plan[2]], by: rebuilt).owner == .stealth)
        precondition(openvpn.provenStage(stage(.openvpn), of: [], by: proven(.openvpn)).owner == .openvpn)
        ActiveTunnel.clearPending(in: store)
    }

    /// While a relaunch waits, the attempt is shown as a connection under
    /// way with its location and engine, never saved as the active record.
    /// A stop withdraws the marker and addresses that attempt's engine; a
    /// failed stop keeps the location so Flutter cannot infer that no
    /// tunnel is left, and is not repeated on every observation.
    private static func relaunchShowsPending() throws {
        let store = SecureStore()
        let started = 1_755_123_400_000
        try ActiveTunnel(stage(.openvpn)).persistPending(in: store, at: started)
        guard let marker = try ActiveTunnel.readPending(from: store) else {
            preconditionFailure("The marker was not saved")
        }
        precondition(marker.bound(activeUser: "account", device: "device"))
        var sample = proven(.openvpn)
        sample.phase = .standby
        sample.engineRunning = false
        sample.peerHealthy = nil
        sample.connectInFlight = true
        guard case .wait = marker.adoption(by: sample, systemConnected: true, systemSettling: false,
                                           now: started + 10_000) else {
            preconditionFailure("A connect in flight did not wait")
        }

        var state = TunnelState()
        precondition(state.map["status"] as? String == "idle")
        precondition(state.showPending(marker))
        precondition(!state.showPending(marker), "The same wait is published once")
        var map = state.map
        precondition(map["status"] as? String == "connecting")
        precondition(map["message_code"] as? String == TunnelObservation.checking.rawValue)
        precondition(map["protocol"] as? String == "openvpn")
        precondition(map["location_id"] as? String == "paris")
        precondition(map["location_name"] as? String == "Paris")
        precondition(map["connected_at"] == nil && map["ip_families"] == nil)
        precondition(map["account_id"] == nil && map["device_id"] == nil)
        precondition(state.active == nil)
        let saved = try ActiveTunnel.read(from: store)
        precondition(saved == nil, "A wait saved an active record")
        precondition(state.stopOwner == .openvpn)

        // stop withdraws the marker first, then addresses the attempt's
        // engine; a timed-out stop keeps the attempt shown.
        store.failNextCommit = true
        precondition(!ActiveTunnel.clearPending(in: store))
        let keptAfterFailure = try ActiveTunnel.readPending(from: store)
        precondition(keptAfterFailure?.pendingSince == marker.pendingSince)
        precondition(ActiveTunnel.clearPending(in: store))
        let withdrawn = try ActiveTunnel.readPending(from: store)
        precondition(withdrawn == nil)
        let owner = state.stopOwner
        state.update("disconnecting", nil, owner: nil)
        precondition(state.owner == .openvpn && state.map["location_id"] as? String == "paris")
        precondition(!state.awaitsNextStop)
        state.update("error", "openvpn_stop_timeout", owner: owner)
        map = state.map
        precondition(map["location_id"] as? String == "paris" && map["protocol"] as? String == "openvpn")
        // Refresh then waits for the next stop instead of repeating it.
        precondition(state.awaitsNextStop)

        // The confirmed stop, or the provider's own end, clears the attempt
        // and any marker left (clearActive).
        try ActiveTunnel(stage(.openvpn)).persistPending(in: store, at: started)
        state.clearTunnel(in: store)
        let cleared = try ActiveTunnel.readPending(from: store)
        precondition(cleared == nil)
        precondition(state.pending == nil && state.active == nil && !state.awaitsNextStop)
        state.update("idle", nil, owner: nil)
        precondition(state.owner == .none)
        map = state.map
        precondition(map["location_id"] == nil && map["location_name"] == nil && map["protocol"] == nil)
        // A provider this process knows nothing of is stopped again.
        state.update("error", "tunnel_stop_failed", owner: .wireguard)
        precondition(!state.awaitsNextStop)
        // A stop issued by a new process after withdrawal has no location.
        // Keep the retry visible until the system confirms disconnection.
        state.stopUnconfirmed = true
        state.pendingWithdrawal = true
        precondition(state.awaitsNextStop && state.map["location_id"] == nil)
        precondition(state.map["stop_unconfirmed"] as? Bool == true)
        state.clearTunnel(in: store)
        precondition(!state.awaitsNextStop && !state.pendingWithdrawal)
        precondition(state.map["stop_unconfirmed"] == nil)

        // A stealth attempt keeps its transport; a later attempt is shown anew.
        try ActiveTunnel(stage(.stealth)).persistPending(in: store, at: started + 1)
        guard let stealth = try ActiveTunnel.readPending(from: store) else {
            preconditionFailure("The marker was not saved")
        }
        precondition(state.showPending(stealth))
        precondition(state.map["protocol"] as? String == "wireguard")
        precondition(state.map["transport"] as? String == "stealth")
        precondition(state.stopOwner == .stealth)
        precondition(state.showPending(marker), "Another attempt was not shown")
        precondition(state.stopOwner == .openvpn)

        // Adoption replaces the attempt with the proven record.
        guard let record = marker.adopted(by: proven(.openvpn), at: started + 20_000) else {
            preconditionFailure("A completed connect was not adopted")
        }
        state.recover(record)
        precondition(state.pending == nil && state.stopOwner == .openvpn)
        state.update("connected", nil, owner: nil)
        precondition(state.owner == .openvpn)
        map = state.map
        precondition(map["connected_at"] as? Int == started + 20_000)
        precondition(map["ip_families"] as? [String] == ["ipv4"])

        // A timed-out stop of the record waits likewise; its confirmed stop
        // removes the saved record.
        try record.persist(in: store)
        state.statistics = proven(.openvpn)
        state.update("error", "openvpn_stop_timeout", owner: state.stopOwner)
        precondition(state.awaitsNextStop)
        state.clearTunnel(in: store)
        let gone = try ActiveTunnel.read(from: store)
        precondition(gone == nil && state.statistics == nil && !state.awaitsNextStop)
    }

    /// An identity call treats the attempt still waited for as the proven
    /// record: stop first before deleting what its engine may use, and a
    /// dedicated code instead of tunnel_stop_failed for a new CSR. Only the
    /// CSR of a renewal is prepared beside a running engine.
    private static func identityActions() {
        let openvpn = ActiveTunnel(stage(.openvpn))
        let amnezia = ActiveTunnel(stage(.amneziawg))
        let wireguard = ActiveTunnel(stage(.wireguard))
        func action(_ tunnel: ActiveTunnel, _ method: String, account: String = "account",
                    device: String? = "device", renewal: Bool = false) -> IdentityTunnelAction {
            tunnel.identityAction(method, accountId: account, deviceId: device, renewal: renewal)
        }
        for tunnel in [openvpn, amnezia, wireguard] {
            precondition(action(tunnel, "clearAccountIdentity", device: nil) == .stopFirst)
            precondition(action(tunnel, "clearAccountIdentity", account: "other", device: nil) == .proceed)
            precondition(action(tunnel, "renewRevokedWireGuardKey") == .proceed)
        }
        precondition(action(amnezia, "clearAmneziaIdentity", device: nil) == .stopFirst)
        precondition(action(amnezia, "clearAmneziaIdentity", account: "other", device: nil) == .proceed)
        precondition(action(wireguard, "clearAmneziaIdentity", device: nil) == .proceed)
        precondition(action(openvpn, "clearAmneziaIdentity", device: nil) == .proceed)

        precondition(action(openvpn, "getOrCreateOpenVpnCsr") == .openVpnIdentityInUse)
        precondition(action(openvpn, "clearOpenVpnIdentity") == .stopFirst)
        precondition(action(openvpn, "cleanRevokedOpenVpnIdentity") == .stopFirst)
        precondition(action(openvpn, "getOrCreateOpenVpnCsr", renewal: true) == .proceed)
        precondition(action(openvpn, "clearOpenVpnIdentity", renewal: true) == .stopFirst)
        precondition(action(openvpn, "cleanRevokedOpenVpnIdentity", renewal: true) == .stopFirst)
        for method in ["getOrCreateOpenVpnCsr", "clearOpenVpnIdentity", "cleanRevokedOpenVpnIdentity"] {
            precondition(action(openvpn, method, account: "other") == .proceed)
            precondition(action(openvpn, method, device: "other") == .proceed)
            precondition(action(openvpn, method, device: nil) == .proceed)
            precondition(action(wireguard, method) == .proceed)
            precondition(action(amnezia, method) == .proceed)
        }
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
        // This process saw the tunnel end: no answer is still a failure.
        result = end(.unanswered)
        precondition(result.status == "error" && result.message == "tunnel_disconnected")
        // A standby abandoned by the extension is no failure to show.
        result = end(.provider(TunnelError("connection_cancelled")))
        precondition(result.status == "idle" && result.message == nil)
        // Off, then on again from Settings: the refused start ends the tunnel
        // as the stop did, and says where to start it.
        let refused = TunnelError(nsError: TunnelError("start_requires_app").nsError)!
        precondition(refused == TunnelError("start_requires_app"))
        result = end(.provider(refused))
        precondition(result.status == "idle" && result.message == "start_requires_app")
        for cause in [TunnelDisconnectCause.none, .system, .unanswered, .provider(TunnelError("tunnel_failure"))] {
            result = end(authorized: false, cause)
            precondition(result.status == "error" && result.message == "tun_permission_revoked")
        }
        // Without a loaded configuration nothing proves a clean stop.
        let manager = TunnelManager()
        precondition(manager.lastDisconnectCause() == .system)
        precondition(!manager.authorized)

        // A relaunch which finds the provider gone tells the same causes, but
        // stays idle when the system does not answer.
        func unseen(authorized: Bool = true, _ cause: TunnelDisconnectCause) -> (status: String, message: String?) {
            TunnelState.unseenEnd(authorized: authorized, cause: cause) { "mapped_" + $0.code }
        }
        for cause in [TunnelDisconnectCause.none, .unanswered, .provider(TunnelError("connection_cancelled"))] {
            result = unseen(cause)
            precondition(result.status == "idle" && result.message == nil)
        }
        result = unseen(.provider(refused))
        precondition(result.status == "idle" && result.message == "start_requires_app")
        result = unseen(.system)
        precondition(result.status == "error" && result.message == "tunnel_disconnected")
        result = unseen(.provider(TunnelError("openvpn_certificate_expired")))
        precondition(result.status == "error" && result.message == "mapped_openvpn_certificate_expired")
        for cause in [TunnelDisconnectCause.none, .system, .unanswered] {
            result = unseen(authorized: false, cause)
            precondition(result.status == "error" && result.message == "tun_permission_revoked")
        }
    }

    /// A stop from Settings while a connection starts is a cancellation, not
    /// a failure of the engine; every other end stays an error.
    private static func stopDuringConnect() {
        // The provider ended before it was ready.
        let failure = TunnelError("openvpn_profile_rejected")
        precondition(TunnelDisconnectCause.provider(failure).startError(begun: true) == failure)
        precondition(TunnelDisconnectCause.none.startError(begun: true).code == "connection_cancelled")
        precondition(TunnelDisconnectCause.none.startError(begun: false).code == "network_protection_failed")
        for cause in [TunnelDisconnectCause.system, .unanswered] {
            precondition(cause.startError(begun: true).code == "network_protection_failed")
        }
        // Or it left without answering connect.
        for code in ["broker_unavailable", "broker_response_timeout"] {
            precondition(TunnelState.lostProvider(TunnelError(code), systemConnected: false))
            precondition(!TunnelState.lostProvider(TunnelError(code), systemConnected: true))
        }
        precondition(!TunnelState.lostProvider(TunnelError("tunnel_handshake_timeout"), systemConnected: false))
        precondition(!TunnelState.lostProvider(BridgeError.cancelled, systemConnected: false))

        // Another app's VPN ends the attempt the same way, but disables the
        // configuration: that is told, whatever the attempt ended on.
        func told(_ failure: BridgeError, stoppedOutside: Bool = false, authorized: Bool = true) -> String {
            TunnelState.startFailure(failure, stoppedOutside: stoppedOutside, authorized: authorized).code
        }
        let timeout = BridgeError("wireguard_handshake_timeout")
        precondition(told(timeout) == "wireguard_handshake_timeout")
        precondition(told(timeout, stoppedOutside: true) == "session_operation_cancelled")
        precondition(told(.cancelled) == "session_operation_cancelled")
        precondition(told(timeout, authorized: false) == "tun_permission_revoked")
        precondition(told(timeout, stoppedOutside: true, authorized: false) == "tun_permission_revoked")
        precondition(told(.cancelled, authorized: false) == "tun_permission_revoked")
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
        state.sampledAt = 1_755_123_456_800
        let map = state.map
        precondition(map["observed_at"] as? Int == 1_755_123_456_800)
        let snapshots = TunnelSnapshots()
        snapshots.publish(state)
        var notices = 0
        let initial = snapshots.subscribe { _ in notices += 1 }
        precondition(initial["observed_at"] as? Int == 1_755_123_456_800 && notices == 0)
        state.revocation = ["stale": true]
        snapshots.publish(state)
        precondition(notices == 1 && initial["openvpn_revocation"] == nil)
        _ = snapshots.subscribe(nil)
        snapshots.publish(state)
        precondition(notices == 1)
        precondition(snapshots.value["observed_at"] as? Int == 1_755_123_456_800)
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
        precondition(reconnecting.map["observed_at"] == nil)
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
        var aged = proven(.amneziawg)
        aged.blockedOwners = [.wireguard]
        for ages in [nil, ["wireguard": 86_399]] as [[String: Int]?] {
            aged.blockedAgeSeconds = ages
            let data = try JSONEncoder().encode(aged)
            let copied = try JSONDecoder().decode(TunnelSessionStatus.self, from: data)
            precondition(copied == aged)
        }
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
        // The numeric code alone still names the end of a session.
        precondition(Set(TunnelError.numericCodes.values).count == TunnelError.numericCodes.count)
        let bare = NSError(domain: TunnelIPC.errorDomain,
                           code: TunnelError.numericCode(for: "openvpn_certificate_expired"))
        precondition(TunnelError(nsError: bare)?.code == "openvpn_certificate_expired")
        // A stop overtakes the failure of the request it interrupted.
        let interrupted = TunnelReply.failure(call.id, TunnelError("network_protection_failed"))
        let stopped = interrupted.answered(stopping: true)
        precondition(!stopped.ok && stopped.id == call.id && stopped.error?.code == "connection_cancelled")
        precondition(interrupted.answered(stopping: false).error?.code == "network_protection_failed")
        precondition(TunnelReply.success(call.id).answered(stopping: true).ok)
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
