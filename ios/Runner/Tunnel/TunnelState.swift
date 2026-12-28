import Foundation

/// The same evidence is required after the handshake and on every refresh.
/// A nil result rejects a provider which no longer owns this tunnel. A missed
/// reply only suspends the protection claim until the next sample.
enum TunnelObservation: String {
    case connected
    case checking = "tunnel_status_unknown"
    case waitingForNetwork = "wireguard_waiting_network"
    case wireGuardRecovery = "wireguard_recovering"
    case stealthStalled = "stealth_recovery_stalled"
    case openVpnRecovery = "openvpn_reconnecting"

    init?(_ sample: TunnelSessionStatus?, owner: TunnelOwner, systemConnected: Bool, online: Bool?) {
        guard let sample else {
            self = .checking
            return
        }
        guard owner != .none, sample.owner == owner || sample.replacedOwner == owner else { return nil }
        // A proven relay may temporarily return to standby during recovery.
        // Only the extension's explicit recovery flag confirms retained routes.
        let held = sample.recovering == true
        guard held || (sample.phase == .tunnel && sample.engineRunning) else { return nil }
        if held && owner == .stealth && sample.stealthRecoveryStalled == true {
            self = .stealthStalled
        } else if owner.isWireGuardFamily && online == false {
            self = .waitingForNetwork
        } else if held {
            self = owner == .openvpn ? .openVpnRecovery : .wireGuardRecovery
        } else if owner == .openvpn && sample.peerHealthy == false {
            self = .openVpnRecovery
        } else if !systemConnected || online == false || sample.peerHealthy != true || sample.connectInFlight {
            self = .checking
        } else {
            self = .connected
        }
    }
}

/// Only a proven tunnel is written to the encrypted store. The owner
/// distinguishes a direct WireGuard tunnel from a stealth transport.
struct ActiveTunnel: Codable {
    let accountId: String
    let deviceId: String
    let locationId: String
    let locationName: String
    var ipFamilies: [String]
    var owner: TunnelOwner
    var automatic: Bool?
    /// Endpoint the Stealth entries relay to. An Automatic record keeps it
    /// under a direct protocol too: the extension can move to Stealth.
    var stealthEndpoint: String?
    var connectedAt: Int?
    /// Set only in the unproven marker: when its connect attempt began.
    var pendingSince: Int?

    init(_ stage: TunnelStage) {
        accountId = stage.accountId
        deviceId = stage.deviceId
        locationId = stage.locationId
        locationName = stage.locationName
        ipFamilies = stage.ipFamilies
        owner = stage.owner
        if stage.owner == .stealth { stealthEndpoint = stage.connect.args?["endpoint"]?.stringValue }
    }

    /// Automatic can leave a frozen protocol inside the extension, also
    /// while this process is suspended. Its record then names the engine the
    /// extension reports. Returns whether it changed.
    mutating func follow(_ sample: TunnelSessionStatus) -> Bool {
        guard automatic == true, sample.replacedOwner != nil, sample.owner != owner,
              owner.isWireGuardFamily, sample.owner.isWireGuardFamily,
              sample.completesConnect(for: sample.owner) else { return false }
        owner = sample.owner
        ipFamilies = sample.ipv4Only ? ["ipv4"] : ["ipv4", "ipv6"]
        return true
    }

    static func read(from store: SecureStore) throws -> ActiveTunnel? {
        guard let text = try store.read(StoreKeys.activeTunnel) else { return nil }
        guard let record = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)),
              record.owner != .none, (record.connectedAt ?? 0) > 0 else {
            throw BridgeError("secure_storage_corrupt")
        }
        return record
    }

    func persist(in store: SecureStore) throws {
        let data = try JSONEncoder().encode(self)
        try store.commit { transaction in
            transaction.write(StoreKeys.activeTunnel, String(decoding: data, as: UTF8.self))
            transaction.remove(StoreKeys.pendingTunnel)
        }
    }

    // MARK: Unproven connection marker

    /// Written before each connect request and removed on every end: proof,
    /// failure, cancellation, stop or session purge. It proves nothing by
    /// itself. It only lets a relaunch adopt a provider whose connection
    /// completed while this process was suspended or terminated.
    func persistPending(in store: SecureStore, at time: Int = TunnelState.now) throws {
        var marker = self
        marker.connectedAt = nil
        marker.pendingSince = time
        let data = try JSONEncoder().encode(marker)
        // The previous provider has stopped. Its record may have survived a
        // failed cleanup. A relaunch must see this attempt alone or neither
        // change, never the older proof alongside the new attempt.
        try store.commit { transaction in
            transaction.remove(StoreKeys.activeTunnel)
            transaction.write(StoreKeys.pendingTunnel, String(decoding: data, as: UTF8.self))
        }
    }

    /// A malformed marker is treated as absent: the provider is then stopped
    /// as before. A storage failure is thrown so the caller can wait.
    static func readPending(from store: SecureStore) throws -> ActiveTunnel? {
        guard let text = try store.read(StoreKeys.pendingTunnel) else { return nil }
        guard let marker = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)),
              marker.owner != .none, marker.connectedAt == nil else { return nil }
        return marker
    }

    @discardableResult
    static func clearPending(in store: SecureStore) -> Bool {
        do {
            try store.remove(StoreKeys.pendingTunnel)
            return true
        } catch { return false }
    }

    /// The marker belongs to the account and device still bound here.
    func bound(activeUser: String?, device: String?) -> Bool {
        activeUser == accountId && device == deviceId
    }

    /// The engine that completed this attempt's connect, by the extension's
    /// own report: the one connected here, or the one Automatic replaced it
    /// with since. It leaves a frozen protocol, and rebuilds Stealth as direct
    /// WireGuard once its entries expire (StealthReplay).
    func completedOwner(_ sample: TunnelSessionStatus) -> TunnelOwner? {
        var record = self
        if record.follow(sample) { return record.owner }
        return sample.completesConnect(for: owner) ? owner : nil
    }

    /// The stage of the attempt's plan that this sample proves: its own, or
    /// the one the extension moved to.
    func provenStage(_ stage: TunnelStage, of plan: [TunnelStage], by sample: TunnelSessionStatus) -> TunnelStage {
        guard let engine = completedOwner(sample), engine != stage.owner else { return stage }
        return plan.first(where: { $0.owner == engine }) ?? stage
    }

    /// The proven record for a marker, only when the extension itself reports
    /// that this attempt's engine completed its connect. Its peer may be
    /// unhealthy or recovering: refresh then observes it as any proven record.
    func adopted(by sample: TunnelSessionStatus?, at time: Int = TunnelState.now) -> ActiveTunnel? {
        guard let sample, completedOwner(sample) != nil else { return nil }
        var record = self
        _ = record.follow(sample)
        record.connectedAt = time
        record.pendingSince = nil
        return record
    }

    /// prepare (20 s) and connect (80 s) bound the attempt the marker records.
    static let pendingGrace = 120_000

    /// The process which sent connect is gone, so nothing else can still be
    /// under way. A completed connect of this attempt adopts the provider
    /// at any time. A missing reply waits like a missed sample of a proven
    /// record. A connect still in flight waits while the attempt's own
    /// deadlines have not passed: past them, the process which sent it would
    /// have stopped the provider too. A stopped engine, another owner's
    /// engine, or a standby with nothing in flight is stopped.
    func adoption(by sample: TunnelSessionStatus?, systemConnected: Bool, systemSettling: Bool,
                  now: Int = TunnelState.now) -> PendingAdoption {
        guard systemConnected || systemSettling else { return .reject }
        guard let sample else { return .wait }
        if let record = adopted(by: sample, at: now) { return .adopt(record) }
        guard sample.owner == owner || sample.owner == .none,
              sample.connectInFlight || sample.phase == .connecting,
              let since = pendingSince, since <= now, now - since < Self.pendingGrace else { return .reject }
        return .wait
    }

    /// What an identity call does about this tunnel, proven or still waited
    /// for after a relaunch: its engine may use the keys the call replaces
    /// or deletes. A renewal's CSR only writes the generation this engine
    /// does not use: it is prepared while the tunnel runs.
    func identityAction(_ method: String, accountId: String, deviceId: String?,
                        renewal: Bool = false) -> IdentityTunnelAction {
        switch method {
        case "clearAccountIdentity":
            return self.accountId == accountId ? .stopFirst : .proceed
        case "clearAmneziaIdentity":
            return self.accountId == accountId && owner == .amneziawg ? .stopFirst : .proceed
        case "getOrCreateOpenVpnCsr", "clearOpenVpnIdentity", "cleanRevokedOpenVpnIdentity":
            guard owner == .openvpn, self.accountId == accountId, self.deviceId == deviceId else {
                return .proceed
            }
            guard method == "getOrCreateOpenVpnCsr" else { return .stopFirst }
            return renewal ? .proceed : .openVpnIdentityInUse
        default:
            return .proceed
        }
    }
}

/// An identity call never rotates or deletes keys under a running engine.
enum IdentityTunnelAction {
    case proceed
    case stopFirst
    /// The active identity's CSR is refused while that engine may use it.
    case openVpnIdentityInUse
}

/// What a relaunch does with a running provider found with only an
/// unproven marker.
enum PendingAdoption {
    case adopt(ActiveTunnel)
    /// The attempt may still complete: observe again, stop nothing.
    case wait
    /// Stop the provider as for any unrecorded tunnel.
    case reject
}

extension TunnelSessionStatus {
    /// Without connect's own reply, only the extension's report proves that
    /// the requested engine completed its connect: it left that connect in
    /// the tunnel phase, or it repairs the path of a connection, which the
    /// extension arms only after a successful connect. A peer not healthy
    /// yet, or an OpenVPN reconnection, does not undo that proof.
    func completesConnect(for expected: TunnelOwner) -> Bool {
        guard expected != .none, owner == expected else { return false }
        return recovering == true || (phase == .tunnel && engineRunning && !connectInFlight)
    }
}

/// Pure channel projection. Only a connected tunnel has negotiated IP
/// families. Retain the location on a failed stop so Dart cannot infer idle.
struct TunnelState {
    static let protection: [String: Any] = [
        "always_on": false, "lockdown": false, "resume_state": "unavailable"
    ]

    var status = "idle"
    var message: String?
    var owner: TunnelOwner = .none
    var active: ActiveTunnel?
    /// The unproven marker a relaunch is still waiting for. Never saved as
    /// the active record: it only lets Flutter show and stop that attempt.
    var pending: ActiveTunnel?
    // A relaunch can find a running provider after the marker was withdrawn.
    // The failed stop still requires confirmation, even without a location.
    var stopUnconfirmed = false
    var pendingWithdrawal = false
    // The engine can stop just before NetworkExtension delivers the reason.
    // Bound the wait so an orphan provider is still stopped.
    private var waitingForEndUntil: DispatchTime?
    var termination: [String: Any]?
    var revocation: [String: Any]?
    var statistics: TunnelSessionStatus?
    // A cached state can be republished for a storage or session change.
    // Keep the time of the provider query independent of that publication.
    var sampledAt: Int?

    var map: [String: Any] {
        var result: [String: Any] = [
            "status": status, "timestamp": Self.now, "system_protection": Self.protection
        ]
        if owner != .none {
            result["protocol"] = owner == .stealth ? "wireguard" : owner.rawValue
            if owner == .stealth { result["transport"] = "stealth" }
        }
        if let message { result["message_code"] = message }
        if stopUnconfirmed { result["stop_unconfirmed"] = true }
        if let termination { result["session_termination"] = termination }
        if let revocation { result["openvpn_revocation"] = revocation }
        if let active {
            result["location_id"] = active.locationId
            result["location_name"] = active.locationName
            if let time = active.connectedAt { result["connected_at"] = time }
            if status == "connected" {
                if statistics != nil, let sampledAt { result["observed_at"] = sampledAt }
                result["ip_families"] = active.ipFamilies
                result["excluded_apps"] = [String]()
            }
            if let count = statistics?.received, count >= 0 { result["received_bytes"] = count }
            if let count = statistics?.sent, count >= 0 { result["sent_bytes"] = count }
            if let time = statistics?.latestHandshake, time > 0 { result["latest_handshake"] = time }
            if message == TunnelObservation.openVpnRecovery.rawValue, statistics?.recovering == true {
                result["openvpn_interface_held"] = true
            }
        } else if let pending {
            result["location_id"] = pending.locationId
            result["location_name"] = pending.locationName
        }
        return result
    }

    static var now: Int { Int(Date().timeIntervalSince1970 * 1000) }

    /// There is a system provider but its account and device are not yet
    /// known. No location, protocol or successful connection is inferred.
    var awaitingAssociation: Bool {
        active == nil && pending == nil && !stopUnconfirmed &&
            (status == "disconnecting" ||
             (status == "connecting" && message == TunnelObservation.checking.rawValue))
    }

    /// Wait for a terminal status only for an engine that belonged to this
    /// tunnel. Standby, recovery and an unrelated owner are handled normally.
    mutating func waitingForEnd(of record: ActiveTunnel, sample: TunnelSessionStatus?,
                                now: DispatchTime = .now()) -> Bool {
        guard let sample else { return false }
        guard sample.phase == .tunnel, !sample.engineRunning,
              !sample.connectInFlight, sample.recovering != true,
              sample.owner == record.owner ||
                (record.automatic == true && sample.replacedOwner == record.owner &&
                 sample.owner.isWireGuardFamily && record.owner.isWireGuardFamily) else {
            waitingForEndUntil = nil
            return false
        }
        let deadline = waitingForEndUntil ?? now + 2
        waitingForEndUntil = deadline
        return now < deadline
    }

    /// A relaunch found a provider still running an unproven attempt of
    /// this account and device. Until the extension proves or ends it, show
    /// a connection under way with its location and engine, so that Flutter
    /// offers a stop. False when that state is already shown.
    mutating func showPending(_ marker: ActiveTunnel) -> Bool {
        let code = TunnelObservation.checking.rawValue
        if active == nil, status == "connecting", message == code, owner == marker.owner,
           pending?.locationId == marker.locationId, pending?.pendingSince == marker.pendingSince {
            return false
        }
        pending = marker
        statistics = nil
        status = "connecting"
        message = code
        owner = marker.owner
        return true
    }

    /// The engine a stop request addresses: the proven record's, or that of
    /// the attempt still waited for. Like the record, that attempt is kept
    /// until the stop is confirmed.
    var stopOwner: TunnelOwner { active?.owner ?? pending?.owner ?? owner }

    /// Without an explicit owner, a state keeps the engine of the proven
    /// record or of the attempt still waited for.
    mutating func update(_ status: String, _ message: String?, owner: TunnelOwner?) {
        self.status = status
        self.message = message
        self.owner = owner ?? active?.owner ?? pending?.owner ?? .none
    }

    /// A relaunch restored a proven record or adopted the attempt it waited
    /// for: only the record is shown from now on.
    mutating func recover(_ record: ActiveTunnel) {
        active = record
        pending = nil
    }

    /// A failed stop of a proven record, or of the attempt still waited
    /// for, waits for the next stop or for the provider's own end instead of
    /// being repeated on every observation.
    var awaitsNextStop: Bool {
        stopUnconfirmed ||
            ((active != nil || pending != nil) && status == "error" && message?.contains("stop_") == true)
    }

    /// The provider is gone, after a confirmed stop or on its own: neither
    /// the proven record nor the attempt still waited for is kept, here or
    /// in the store.
    @discardableResult
    mutating func clearTunnel(in store: SecureStore) -> Bool {
        active = nil
        pending = nil
        stopUnconfirmed = false
        pendingWithdrawal = false
        waitingForEndUntil = nil
        statistics = nil
        sampledAt = nil
        do {
            try store.commit { transaction in
                transaction.remove(StoreKeys.activeTunnel)
                transaction.remove(StoreKeys.pendingTunnel)
            }
            return true
        } catch { return false }
    }

    /// The provider ended without a stop from this process: from Settings,
    /// after another app's VPN took over, on its own failure, or as the late
    /// end of a timed-out stop. Only a failure or a revoked configuration is
    /// an error; a session abandoned in standby or stopped while it started
    /// is not. Neither is a start from Settings, which the extension refuses:
    /// the tunnel is off, and the code says to start it from the application.
    static func unrequestedEnd(authorized: Bool, cause: TunnelDisconnectCause,
                               failure: (TunnelError) -> String) -> (status: String, message: String?) {
        guard authorized else { return ("error", "tun_permission_revoked") }
        switch cause {
        case .none: return ("idle", nil)
        case .provider(let error) where error.code == "connection_cancelled": return ("idle", nil)
        case .provider(let error) where error.code == "start_requires_app": return ("idle", error.code)
        case .provider(let error): return ("error", failure(error))
        case .system, .unanswered: return ("error", "tunnel_disconnected")
        }
    }

    /// The same end, found by a relaunch. This process saw no tunnel end:
    /// without an answer from the system, nothing tells a failure from a stop.
    static func unseenEnd(authorized: Bool, cause: TunnelDisconnectCause,
                          failure: (TunnelError) -> String) -> (status: String, message: String?) {
        if authorized, cause == .unanswered { return ("idle", nil) }
        return unrequestedEnd(authorized: authorized, cause: cause, failure: failure)
    }

    /// The provider left without answering an attempt: a stop from Settings,
    /// or its own failure. Read before this process stops it in turn, since
    /// its own stop records no cause either.
    static func lostProvider(_ error: Error, systemConnected: Bool) -> Bool {
        guard !systemConnected, let code = (error as? TunnelError)?.code else { return false }
        return code == "broker_unavailable" || code == "broker_response_timeout"
    }

    /// What an attempt that began is told as. Another app's VPN ends it as a
    /// stop from Settings does: only the disabled configuration tells them
    /// apart.
    static func startFailure(_ failure: BridgeError, stoppedOutside: Bool, authorized: Bool) -> BridgeError {
        guard authorized else { return BridgeError("tun_permission_revoked") }
        return stoppedOutside ? .cancelled : failure
    }
}

/// What the system recorded for the provider's last end. A stop from Settings
/// records nothing; an error outside the extension's domain (a crashed or
/// disabled extension) carries no code of its own.
enum TunnelDisconnectCause: Equatable {
    case none
    case provider(TunnelError)
    case system
    /// The system did not answer in time: the cause is unknown.
    case unanswered

    /// Why a provider ended before it was ready. Once the system had begun
    /// the start, an end without any error is a stop from Settings.
    func startError(begun: Bool) -> TunnelError {
        switch self {
        case .provider(let error): return error
        case .none where begun: return TunnelError("connection_cancelled")
        case .none, .system, .unanswered: return TunnelError("network_protection_failed")
        }
    }
}

/// The event stream subscribes and reads on the main thread. The tunnel
/// worker retains no Flutter handle and never waits on the event consumer.
final class TunnelSnapshots {
    private let lock = NSLock()
    private var latest = TunnelState().map
    private var callback: (([String: Any]) -> Void)?

    /// A publication belongs either to the initial snapshot or to the stream.
    func subscribe(_ notify: (([String: Any]) -> Void)?) -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        callback = notify
        return latest
    }

    var value: [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        return latest
    }

    func publish(_ state: TunnelState) {
        let value = state.map
        lock.lock()
        latest = value
        let notify = callback
        lock.unlock()
        notify?(value)
    }
}
