import Foundation
import Network

/// Tells another physical network from the other path updates. An utun
/// appearing is no change: with a VPN up, the default path may name no
/// physical interface nor gateway, and the last known ones stay valid.
struct PhysicalNetwork {
    private var online: Bool?
    private var indices = Set<Int>()
    private var preferred = Set<Int>()
    private var gateways = [String]()

    init() {}

    /// Whether this update shows another network. The gateways tell two Wi-Fi
    /// networks apart when the change happened while the app was suspended:
    /// only the last path is then delivered, on the same interface.
    mutating func update(online: Bool, indices: Set<Int>, preferred: Set<Int>, gateways: [String]) -> Bool {
        let changed = online != self.online || indices != self.indices ||
            (!preferred.isEmpty && preferred != self.preferred) ||
            (!gateways.isEmpty && !self.gateways.isEmpty && gateways != self.gateways)
        self.online = online
        self.indices = indices
        if !preferred.isEmpty { self.preferred = preferred }
        if !gateways.isEmpty { self.gateways = gateways }
        return changed
    }
}

/// Path callbacks must not wait behind a running connection. The network is
/// followed only in memory.
final class TunnelPaths {
    struct Snapshot {
        var generation: UInt64 = 0
        var online: Bool?
        var ipv6 = false
        var networkType = "unknown"
    }

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.fuzevpn.ios.tunnel.paths")
    private let lock = NSLock()
    private var snapshot = Snapshot()
    private var network = PhysicalNetwork()

    var current: Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    func start(onChange: @escaping () -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let physical = path.availableInterfaces.filter {
                $0.type == .wifi || $0.type == .cellular || $0.type == .wiredEthernet
            }
            let indices = Set(physical.map { $0.index })
            let preferred = Set(physical.filter { path.usesInterfaceType($0.type) }.map { $0.index })
            let online = path.status == .satisfied
            let type: String
            if !online { type = "none" }
            else if path.usesInterfaceType(.wifi) { type = "wifi" }
            else if path.usesInterfaceType(.cellular) { type = "cellular" }
            else if path.usesInterfaceType(.wiredEthernet) { type = "ethernet" }
            else { type = "unknown" }
            // Through a VPN (.other), these gateways are not the network's.
            let gateways = path.usesInterfaceType(.other) ? [] : NetworkGateways.signature(path.gateways)
            self.lock.lock()
            if self.network.update(online: online, indices: indices, preferred: preferred, gateways: gateways) {
                self.snapshot.generation &+= 1
            }
            self.snapshot.online = online
            self.snapshot.ipv6 = online && path.supportsIPv6
            self.snapshot.networkType = type
            self.lock.unlock()
            onChange()
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}

/// In Automatic mode remember only the direct protocols that failed, or froze
/// right after their proof, on a stable path where another stage then passed,
/// until they work again. Never eliminate the last available connection option.
struct AutomaticRoutes {
    private struct Scope: Hashable {
        let account: String
        let device: String
        let location: String

        init(_ stage: TunnelStage) {
            account = stage.accountId
            device = stage.deviceId
            location = stage.locationId
        }

        init(accountId: String, deviceId: String, locationId: String) {
            account = accountId
            device = deviceId
            location = locationId
        }
    }

    /// A server that moved or changed its key was never proven silent. `any`
    /// when the plan it came from is gone, after a relaunch.
    private enum Server: Equatable {
        case any
        case tried(endpoint: JSONValue?, publicKey: JSONValue?)

        init(_ stage: TunnelStage) {
            self = .tried(endpoint: stage.connect.args?["endpoint"],
                          publicKey: stage.connect.args?["serverPublicKey"])
        }
    }

    private struct Blockage {
        let server: Server
        let started: ContinuousClock.Instant
        let lifetime: Duration
    }

    private var generation: UInt64?
    private var blocked = [Scope: [TunnelOwner: Blockage]]()
    // Older extensions report a list without ages. Only a new entry in
    // that list starts a timer, even if the previous timer expired.
    private var reportedFrozen: (scope: Scope, owners: Set<TunnelOwner>)?
    private let now: () -> ContinuousClock.Instant

    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now }) {
        self.now = now
    }
    /// Servers of the last plan. The extension names only the protocol it left.
    private var planned: (scope: Scope, servers: [TunnelOwner: Server])?
    // Direct failures waiting for a healthy fallback on this plan. Keep no
    // request data after attempt() returns, only the protocols of the plan.
    private var awaitingFallback = Set<TunnelOwner>()
    /// Changes of network the extension had counted at the last sample of the
    /// tunnel in use. It counts on while this process is suspended, also
    /// between two networks whose gateways have the same address.
    private var networkChanges: Int?

    private mutating func refresh(_ path: TunnelPaths.Snapshot) {
        if path.generation != generation || path.online != true {
            blocked.removeAll()
            reportedFrozen = nil
            awaitingFallback.removeAll()
            generation = path.generation
        } else {
            let instant = now()
            blocked = blocked.compactMapValues { entries in
                let live = entries.filter { $0.value.started.duration(to: instant) < $0.value.lifetime }
                return live.isEmpty ? nil : live
            }
        }
    }

    mutating func plan(_ stages: [TunnelStage], path: TunnelPaths.Snapshot) -> [TunnelStage] {
        refresh(path)
        guard let first = stages.first else { return stages }
        let scope = Scope(first)
        var servers = [TunnelOwner: Server]()
        for stage in stages where stage.owner != .stealth { servers[stage.owner] = Server(stage) }
        if planned?.scope != scope || planned?.servers != servers { awaitingFallback.removeAll() }
        planned = (scope, servers)
        guard let record = blocked[scope] else { return stages }
        let remaining = stages.filter { stage in
            guard let server = record[stage.owner]?.server else { return true }
            return server != .any && server != Server(stage)
        }
        return remaining.isEmpty ? stages : remaining
    }

    mutating func observe(_ stage: TunnelStage, success: Bool,
                          before: TunnelPaths.Snapshot, after: TunnelPaths.Snapshot) {
        guard stage.owner == .wireguard || stage.owner == .amneziawg,
              before.online == true, after.online == true, before.generation == after.generation
        else { return }
        refresh(after)
        let key = Scope(stage)
        if success {
            remove(stage.owner, for: key, server: Server(stage))
        } else {
            insert(stage.owner, server: Server(stage), for: key)
        }
    }

    /// The last stage failed too: nothing tells a blocked protocol from a
    /// server or a network that was down.
    mutating func forget(_ stage: TunnelStage) {
        blocked.removeValue(forKey: Scope(stage))
    }

    /// Runner can receive the first proof during a recovery. A healthy
    /// fallback may still confirm this failure, but only on the same path.
    mutating func awaitFallback(for stage: TunnelStage,
                                before: TunnelPaths.Snapshot, after: TunnelPaths.Snapshot) {
        guard stage.owner == .wireguard || stage.owner == .amneziawg,
              before.online == true, after.online == true, before.generation == after.generation,
              planned?.scope == Scope(stage), planned?.servers[stage.owner] == Server(stage) else { return }
        refresh(after)
        awaitingFallback.insert(stage.owner)
    }

    mutating func endAttempt() {
        awaitingFallback.removeAll()
        planned = nil
    }

    /// Runner starts a fresh provider before the first stage. Track its
    /// counter from preparation, including standby between failed stages.
    mutating func beginAttempt() {
        endAttempt()
        networkChanges = 0
        reportedFrozen = nil
    }

    /// The sample that proves a connection. Each extension counts from zero:
    /// the count of the previous tunnel says nothing about this one.
    mutating func begin(_ proof: TunnelSessionStatus, manual: TunnelStage? = nil) {
        awaitingFallback.removeAll()
        networkChanges = proof.networkChanges
        reportedFrozen = nil
        // A manual proof can first arrive during recovery. Retain the
        // server, never the request or identity, until a healthy sample.
        if let stage = manual {
            planned = (Scope(stage), [stage.owner: Server(stage)])
        }
    }

    /// Every sample of the extension, before `follow`. A new count means that
    /// the phone changed network: what is remembered is about the one it left.
    /// The first sample of a tunnel found after a relaunch only sets the count.
    @discardableResult
    mutating func countNetworks(_ sample: TunnelSessionStatus) -> Bool {
        guard let count = sample.networkChanges else { return false }
        let changed = networkChanges.map { $0 != count } ?? false
        if changed {
            blocked.removeAll()
            reportedFrozen = nil
            awaitingFallback.removeAll()
        }
        networkChanges = count
        return changed
    }

    /// Every sample of the extension. The protocols that froze before another
    /// one passed (blockedOwners) are skipped. The one in use is not, once it
    /// works and has left that list.
    mutating func follow(_ sample: TunnelSessionStatus, accountId: String, deviceId: String, locationId: String,
                         before: TunnelPaths.Snapshot, after: TunnelPaths.Snapshot, automatic: Bool = true) {
        guard before.online == true, after.online == true, before.generation == after.generation else { return }
        refresh(after)
        let key = Scope(accountId: accountId, deviceId: deviceId, locationId: locationId)
        let servers = planned?.scope == key ? planned?.servers : nil
        if !automatic || servers == nil { awaitingFallback.removeAll() }
        // A successful manual connection can clear one matching blockage.
        // It never teaches Automatic a failure.
        let frozen = automatic ? (sample.blockedOwners ?? []) : []
        for owner in frozen where owner == .wireguard || owner == .amneziawg {
            let age = sample.blockedAgeSeconds?[owner.rawValue]
            let repeated = reportedFrozen?.scope == key && reportedFrozen?.owners.contains(owner) == true
            if age == nil && repeated { continue }
            if let age, age >= 86_400 {
                // The provider can reach the limit slightly before Runner
                // because its age was rounded down to whole seconds.
                if repeated { remove(owner, for: key, server: servers?[owner]) }
                continue
            }
            insert(owner, server: servers?[owner] ?? .any, for: key, age: age ?? 0)
        }
        reportedFrozen = (key, Set(frozen))
        guard sample.phase == .tunnel, sample.engineRunning, sample.peerHealthy == true, !sample.connectInFlight,
              sample.recovering != true, !frozen.contains(sample.owner) else { return }
        if automatic, let servers, sample.owner.isWireGuardFamily {
            for owner in awaitingFallback where owner != sample.owner && !frozen.contains(owner) {
                if let server = servers[owner] { insert(owner, server: server, for: key) }
            }
            awaitingFallback.removeAll()
        }
        if !automatic && servers?[sample.owner] == nil { return }
        remove(sample.owner, for: key, server: servers?[sample.owner])
    }

    private mutating func insert(_ owner: TunnelOwner, server: Server, for key: Scope, age: Int = 0) {
        guard (0..<86_400).contains(age) else { return }
        if blocked[key] == nil, blocked.count >= 64,
           let oldest = blocked.compactMapValues({ $0.values.map(\.started).min() })
               .min(by: { $0.value < $1.value }) {
            blocked.removeValue(forKey: oldest.key)
        }
        blocked[key, default: [:]][owner] = Blockage(
            server: server, started: now(), lifetime: .seconds(86_400 - age))
    }

    private mutating func remove(_ owner: TunnelOwner, for key: Scope, server: Server?) {
        guard let known = blocked[key]?[owner]?.server,
              known == .any || known == server else { return }
        blocked[key]?.removeValue(forKey: owner)
        if blocked[key]?.isEmpty == true { blocked.removeValue(forKey: key) }
    }
}

/// One connect command. A network change can restart Automatic once. A
/// change of IPv6 capability alone only changes which relays are usable.
struct TunnelAttempts {
    private var restarted = false
    private var direct = Set<TunnelOwner>()
    private var relays = [JSONValue]()

    mutating func restartIfMoved(before: TunnelPaths.Snapshot, after: TunnelPaths.Snapshot,
                                 providerMoved: Bool) -> Bool {
        guard !restarted, after.online == true, providerMoved || before.generation != after.generation else {
            return false
        }
        restarted = true
        direct.removeAll()
        relays.removeAll()
        return true
    }

    mutating func sent(_ stage: TunnelStage) {
        if stage.owner == .stealth {
            if let relay = stage.connect.args?["stealth"] { relays.append(relay) }
        } else {
            direct.insert(stage.owner)
        }
    }

    /// Rebuilding the list generates new request IDs. Match the complete
    /// relay entry instead, including address and transport.
    func remainingRelays(_ stages: [TunnelStage]) -> [TunnelStage] {
        stages.filter { stage in
            guard stage.owner == .stealth, let value = stage.connect.args?["stealth"] else { return false }
            return !relays.contains(value)
        }
    }

    /// When the last relay expired, a direct protocol skipped on historical
    /// evidence may now be the only option. Never repeat an actual failure.
    func remainingDirect(_ stages: [TunnelStage]) -> [TunnelStage] {
        stages.filter { ($0.owner == .wireguard || $0.owner == .amneziawg) && !direct.contains($0.owner) }
    }
}
