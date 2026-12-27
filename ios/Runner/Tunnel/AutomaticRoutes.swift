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
            // Through a VPN (.other), these gateways are not the network's.
            let gateways = path.usesInterfaceType(.other) ? [] : NetworkGateways.signature(path.gateways)
            self.lock.lock()
            if self.network.update(online: online, indices: indices, preferred: preferred, gateways: gateways) {
                self.snapshot.generation &+= 1
            }
            self.snapshot.online = online
            self.snapshot.ipv6 = online && path.supportsIPv6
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
        let started: ContinuousClock.Instant
        var servers = [TunnelOwner: Server]()
    }

    private var generation: UInt64?
    private var blocked = [Scope: Blockage]()
    /// Servers of the last plan. The extension names only the protocol it left.
    private var planned: (scope: Scope, servers: [TunnelOwner: Server])?
    /// Changes of network the extension had counted at the last sample of the
    /// tunnel in use. It counts on while this process is suspended, also
    /// between two networks whose gateways have the same address.
    private var networkChanges: Int?

    private mutating func refresh(_ path: TunnelPaths.Snapshot) {
        if path.generation != generation || path.online != true {
            blocked.removeAll()
            generation = path.generation
        } else {
            let now = ContinuousClock().now
            blocked = blocked.filter { $0.value.started.duration(to: now) < .seconds(86_400) }
        }
    }

    mutating func plan(_ stages: [TunnelStage], path: TunnelPaths.Snapshot) -> [TunnelStage] {
        refresh(path)
        guard let first = stages.first else { return stages }
        let scope = Scope(first)
        var servers = [TunnelOwner: Server]()
        for stage in stages where stage.owner != .stealth { servers[stage.owner] = Server(stage) }
        planned = (scope, servers)
        guard let record = blocked[scope] else { return stages }
        let remaining = stages.filter { stage in
            guard let server = record.servers[stage.owner] else { return true }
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

    /// The sample that proves a connection. Each extension counts from zero:
    /// the count of the previous tunnel says nothing about this one.
    mutating func begin(_ proof: TunnelSessionStatus, manual: TunnelStage? = nil) {
        networkChanges = proof.networkChanges
        // A manual proof can first arrive during recovery. Retain the
        // server, never the request or identity, until a healthy sample.
        if let stage = manual {
            planned = (Scope(stage), [stage.owner: Server(stage)])
        }
    }

    /// Every sample of the extension, before `follow`. A new count means that
    /// the phone changed network: what is remembered is about the one it left.
    /// The first sample of a tunnel found after a relaunch only sets the count.
    mutating func countNetworks(_ sample: TunnelSessionStatus) {
        guard let count = sample.networkChanges else { return }
        if let known = networkChanges, known != count { blocked.removeAll() }
        networkChanges = count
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
        // A successful manual connection can clear one matching blockage.
        // It never teaches Automatic a failure.
        let frozen = automatic ? (sample.blockedOwners ?? []) : []
        for owner in frozen where owner == .wireguard || owner == .amneziawg {
            insert(owner, server: servers?[owner] ?? .any, for: key)
        }
        guard sample.phase == .tunnel, sample.engineRunning, sample.peerHealthy == true, !sample.connectInFlight,
              sample.recovering != true, !frozen.contains(sample.owner) else { return }
        if !automatic && servers?[sample.owner] == nil { return }
        remove(sample.owner, for: key, server: servers?[sample.owner])
    }

    private mutating func insert(_ owner: TunnelOwner, server: Server, for key: Scope) {
        if blocked[key] == nil, blocked.count >= 64,
           let oldest = blocked.min(by: { $0.value.started < $1.value.started }) {
            blocked.removeValue(forKey: oldest.key)
        }
        blocked[key, default: Blockage(started: ContinuousClock().now)].servers[owner] = server
    }

    private mutating func remove(_ owner: TunnelOwner, for key: Scope, server: Server?) {
        guard let known = blocked[key]?.servers[owner],
              known == .any || known == server else { return }
        blocked[key]?.servers.removeValue(forKey: owner)
        if blocked[key]?.servers.isEmpty == true { blocked.removeValue(forKey: key) }
    }
}
