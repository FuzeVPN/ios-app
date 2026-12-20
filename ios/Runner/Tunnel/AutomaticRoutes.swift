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

/// In Automatic mode remember only failed direct handshakes observed on a
/// stable path. Never eliminate the last available connection option.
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
    }

    private struct Blockage {
        let started: ContinuousClock.Instant
        var owners = Set<TunnelOwner>()
    }

    private var generation: UInt64?
    private var blocked = [Scope: Blockage]()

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
        guard let first = stages.first, let record = blocked[Scope(first)] else { return stages }
        let remaining = stages.filter { !record.owners.contains($0.owner) }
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
            blocked[key]?.owners.remove(stage.owner)
            if blocked[key]?.owners.isEmpty == true { blocked.removeValue(forKey: key) }
        } else {
            if blocked[key] == nil, blocked.count >= 64,
               let oldest = blocked.min(by: { $0.value.started < $1.value.started }) {
                blocked.removeValue(forKey: oldest.key)
            }
            blocked[key, default: Blockage(started: ContinuousClock().now)].owners.insert(stage.owner)
        }
    }
}
