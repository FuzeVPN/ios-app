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
        var supportsIPv4 = false
        /// Gateways of the network (gatewaySignature): another network on
        /// the same interface usually has other ones.
        var gateways: [String] = []

        /// Same physical attachment: availability, interface, IPv4 support
        /// and gateways. A change of IPv6 support alone leaves sockets bound
        /// to the interface valid.
        func sameAttachment(as other: State) -> Bool {
            satisfied == other.satisfied && interfaceIndex == other.interfaceIndex &&
                interfaceName == other.interfaceName && supportsIPv4 == other.supportsIPv4 &&
                gateways == other.gateways
        }

        /// A transport socket bound to `boundIndex` (IP_BOUND_IF, 0 = not
        /// bound) must move: this path is up on another interface.
        func requiresRebind(from boundIndex: UInt32) -> Bool {
            satisfied && interfaceIndex != 0 && interfaceIndex != boundIndex
        }

        /// On wake, a transport socket bound to `boundIndex` must move: this
        /// path is up on another interface, or on another network than
        /// `observed`, the path of the last reconnect decision.
        func requiresWakeReconnect(observed: State?, boundIndex: UInt32) -> Bool {
            guard satisfied else { return false }
            if requiresRebind(from: boundIndex) { return true }
            guard let observed = observed else { return false }
            return !observed.sameAttachment(as: self)
        }

        /// Once a session is committed, the transport socket opened on
        /// `socketPath` must move: the network changed while the session was
        /// negotiated. An offline path waits for the observer's next change.
        func requiresReconnect(socketPath: State?) -> Bool {
            guard let socketPath = socketPath else { return false }
            return requiresWakeReconnect(observed: socketPath, boundIndex: socketPath.interfaceIndex)
        }
    }

    /// Rebind decisions of an engine whose sockets follow the default path
    /// unbound (WireGuard family): `observed`, the path of the last rebind
    /// decision, stands for the attachment they use. Not thread-safe.
    struct RebindFilter {
        private(set) var observed: State?

        init() {}

        /// The engine (re)opened its sockets on `path` (nil: none runs).
        mutating func reset(_ path: State?) {
            observed = path
        }

        /// Whether the engine must rebind for `path`. A wake rebinds only on
        /// another attachment of a usable path, as OpenVPN reconnects, and
        /// then remembers it: an offline wake waits for the observer's next
        /// change. A path notification rebinds after any change of
        /// attachment, including the loss or return of IPv4 support (NAT64
        /// synthesis of an IPv4 endpoint), and always remembers the path. A
        /// change of IPv6 support alone keeps the sockets, as on the same
        /// network an IPv4 endpoint resolves the same way.
        mutating func shouldRebind(_ path: State, wake: Bool) -> Bool {
            let previous = observed
            if wake {
                let moved = path.requiresWakeReconnect(observed: previous,
                                                       boundIndex: previous?.interfaceIndex ?? 0)
                if moved { observed = path }
                return moved
            }
            observed = path
            guard let previous = previous else { return true }
            return !previous.sameAttachment(as: path)
        }
    }

    private var monitor: NWPathMonitor?
    private let queue = DispatchQueue(label: "com.fuzevpn.ios.tunnel.path")
    private let lock = NSLock()
    private var state = State()
    private var interface: NWInterface?
    private var observed = false
    private var onChange: ((State, State) -> Void)?

    /// `onChange` runs on a private queue after every change of the
    /// physical interface, its availability, IP support or gateways (not
    /// for the first path).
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

    /// Sorted IPv4 gateways, or the IPv6 ones on a network without IPv4
    /// gateway: an IPv6 router appearing on an IPv4 network is not a new
    /// attachment.
    static func gatewaySignature(_ gateways: [Network.NWEndpoint]) -> [String] {
        var ipv4: [String] = []
        var ipv6: [String] = []
        for gateway in gateways {
            guard case let .hostPort(host, _) = gateway else { continue }
            if case let .ipv4(address) = host {
                ipv4.append(address.rawValue.map { String($0) }.joined(separator: "."))
            } else if case let .ipv6(address) = host {
                ipv6.append(address.rawValue.map { String(format: "%02x", $0) }.joined())
            }
        }
        return (ipv4.isEmpty ? ipv6 : ipv4).sorted()
    }

    private func update(_ path: Network.NWPath, source: NWPathMonitor) {
        let candidates = path.availableInterfaces.filter { !PathObserver.isTunnel($0) }
        let physical = candidates.first { $0.type != .other && path.usesInterfaceType($0.type) }
            ?? candidates.first { $0.type != .other } ?? candidates.first
        var next = State()
        next.satisfied = path.status == .satisfied && physical != nil
        next.supportsIPv6 = path.supportsIPv6
        next.supportsIPv4 = path.supportsIPv4
        next.gateways = PathObserver.gatewaySignature(path.gateways)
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
