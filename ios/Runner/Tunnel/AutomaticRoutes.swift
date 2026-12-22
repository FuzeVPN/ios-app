import Foundation
import Network

/// Path callbacks must not wait behind a running connection. Track interface
/// indices only in memory. An utun appearing is not a physical network change.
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
    private var indices = Set<Int>()
    private var preferred = Set<Int>()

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
            self.lock.lock()
            if online != self.snapshot.online || self.indices != indices ||
                (!preferred.isEmpty && self.preferred != preferred) {
                self.snapshot.generation &+= 1
            }
            self.snapshot.online = online
            self.snapshot.ipv6 = online && path.supportsIPv6
            self.indices = indices
            if !preferred.isEmpty { self.preferred = preferred }
            self.lock.unlock()
            onChange()
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}

/// In Automatic mode remember only failed direct handshakes, and direct
/// tunnels frozen right after theirs, observed on a stable path, until that
/// protocol works again. Never eliminate the last available connection
/// option.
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
            remove(stage.owner, for: key)
        } else {
            insert(stage.owner, server: Server(stage), for: key)
        }
    }

    /// Every sample of the extension. The protocols it reports as frozen
    /// right after their proof (blockedOwners) are skipped. The one in use is
    /// not, once it works and has left that list.
    mutating func follow(_ sample: TunnelSessionStatus, accountId: String, deviceId: String, locationId: String,
                         before: TunnelPaths.Snapshot, after: TunnelPaths.Snapshot) {
        guard before.online == true, after.online == true, before.generation == after.generation else { return }
        refresh(after)
        let key = Scope(accountId: accountId, deviceId: deviceId, locationId: locationId)
        let servers = planned?.scope == key ? planned?.servers : nil
        let frozen = sample.blockedOwners ?? []
        for owner in frozen where owner == .wireguard || owner == .amneziawg {
            insert(owner, server: servers?[owner] ?? .any, for: key)
        }
        guard sample.phase == .tunnel, sample.engineRunning, sample.peerHealthy == true,
              sample.recovering != true, !frozen.contains(sample.owner) else { return }
        remove(sample.owner, for: key)
    }

    private mutating func insert(_ owner: TunnelOwner, server: Server, for key: Scope) {
        if blocked[key] == nil, blocked.count >= 64,
           let oldest = blocked.min(by: { $0.value.started < $1.value.started }) {
            blocked.removeValue(forKey: oldest.key)
        }
        blocked[key, default: Blockage(started: ContinuousClock().now)].servers[owner] = server
    }

    private mutating func remove(_ owner: TunnelOwner, for key: Scope) {
        blocked[key]?.servers.removeValue(forKey: owner)
        if blocked[key]?.servers.isEmpty == true { blocked.removeValue(forKey: key) }
    }
}
