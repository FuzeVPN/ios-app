// SPDX-License-Identifier: MPL-2.0
//
// Observes the physical network with NWPathMonitor. The provider's own
// sockets are not routed into its tunnel, so the monitor of this process
// reports the physical interfaces; tunnel interfaces are skipped anyway.
// The index also scopes physical DNS lookups and OpenVPN transport sockets.

import Foundation
import Network

final class PathObserver {
    struct State: Equatable {
        var satisfied = false
        var supportsIPv6 = false
        var interfaceIndex: UInt32 = 0
        var interfaceName: String?
    }

    private var monitor: NWPathMonitor?
    private let queue = DispatchQueue(label: "com.fuzevpn.ios.tunnel.path")
    private let lock = NSLock()
    private var state = State()
    private var interface: NWInterface?
    private var observed = false
    private var onChange: ((State, State) -> Void)?

    /// `onChange` runs on a private queue after every change of the
    /// physical interface or of its availability (not for the first path).
    func start(onChange: @escaping (State, State) -> Void) {
        lock.lock()
        guard monitor == nil else {
            lock.unlock()
            return
        }
        let created = NWPathMonitor()
        monitor = created
        self.onChange = onChange
        created.pathUpdateHandler = { [weak self, weak created] path in
            guard let created = created else { return }
            self?.update(path, source: created)
        }
        created.start(queue: queue)
        lock.unlock()
    }

    func stop() {
        lock.lock()
        let current = monitor
        monitor = nil
        observed = false
        state = State()
        interface = nil
        onChange = nil
        lock.unlock()
        current?.cancel()
    }

    var current: State {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    /// Physical interface for NWParameters.requiredInterface.
    var physicalInterface: NWInterface? {
        lock.lock()
        defer { lock.unlock() }
        return interface
    }

    private static func isTunnel(_ interface: NWInterface) -> Bool {
        let name = interface.name
        return name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") ||
            name.hasPrefix("lo") || interface.type == .loopback
    }

    private func update(_ path: Network.NWPath, source: NWPathMonitor) {
        let candidates = path.availableInterfaces.filter { !PathObserver.isTunnel($0) }
        let physical = candidates.first { $0.type != .other && path.usesInterfaceType($0.type) }
            ?? candidates.first { $0.type != .other } ?? candidates.first
        var next = State()
        next.satisfied = path.status == .satisfied && physical != nil
        next.supportsIPv6 = path.supportsIPv6
        if let physical = physical {
            next.interfaceIndex = UInt32(clamping: physical.index)
            next.interfaceName = physical.name
        }
        lock.lock()
        guard monitor === source else {
            lock.unlock()
            return
        }
        let previous = state
        let hadPath = observed
        observed = true
        state = next
        interface = physical
        let handler = onChange
        lock.unlock()
        if hadPath && previous != next {
            handler?(previous, next)
        }
    }
}
