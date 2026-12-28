// SPDX-License-Identifier: MPL-2.0
//
// Contract between the provider session (PacketTunnelProvider, which owns the
// tunnel session, its phases and its network settings) and the engine
// controllers (WireGuard family, OpenVPN) that run inside it.

import Foundation
import NetworkExtension

/// Only the first completion counts. The outer optional is nil on timeout,
/// even when a successful callback can itself return nil.
final class OneShotReply<Value> {
    private let ready = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: Value?

    private func fill(_ value: Value) {
        lock.lock()
        guard case .none = result else { lock.unlock(); return }
        result = .some(value)
        lock.unlock()
        ready.signal()
    }

    static func wait(timeout: TimeInterval, start: (@escaping (Value) -> Void) -> Void) -> Value? {
        let reply = OneShotReply()
        start(reply.fill)
        guard reply.ready.wait(timeout: .now() + timeout) == .success else { return nil }
        // The first writer signalled. No later callback can change the result.
        return reply.result
    }
}

/// Copy the attachment count and its ordered blockages together under the
/// provider's state lock. Derive both IPC fields from that same snapshot.
struct NetworkBlockages {
    private var changes = 0
    private var entries: [(owner: TunnelOwner, since: ContinuousClock.Instant)] = []

    mutating func block(_ owner: TunnelOwner, at now: ContinuousClock.Instant = ContinuousClock().now) {
        guard !entries.contains(where: { $0.owner == owner }) else { return }
        entries.append((owner, now))
    }

    mutating func unblock(_ owner: TunnelOwner) { entries.removeAll { $0.owner == owner } }
    mutating func clear() { entries.removeAll() }

    mutating func networkChanged() {
        changes &+= 1
        clear()
    }

    func report(to status: inout TunnelSessionStatus, at now: ContinuousClock.Instant = ContinuousClock().now) {
        status.networkChanges = changes
        status.blockedOwners = entries.isEmpty ? nil : entries.map { $0.owner }
        status.blockedAgeSeconds = entries.isEmpty ? nil : Dictionary(uniqueKeysWithValues: entries.map {
            ($0.owner.rawValue, Int(clamping: $0.since.duration(to: now).components.seconds))
        })
    }
}

/// A timeout ends the caller's wait, not the system's application of the
/// settings. Keep the outstanding request as a barrier until its real reply.
/// Only this queue delivers results, including the cached standby path.
final class TunnelSettingsQueue {
    typealias Apply = (@escaping (Error?) -> Void) -> Void

    enum Outcome {
        case completed(Error?)
        case expiredBeforeStart
        case unconfirmed
    }

    private final class Request {
        let deadline: DispatchTime
        var apply: Apply?
        var completion: ((Outcome) -> Void)?

        init(deadline: DispatchTime, apply: @escaping Apply, completion: @escaping (Outcome) -> Void) {
            self.deadline = deadline
            self.apply = apply
            self.completion = completion
        }

        func finish(_ outcome: Outcome) {
            let reply = completion
            completion = nil
            apply = nil
            reply?(outcome)
        }
    }

    private let queue = DispatchQueue(label: "com.fuzevpn.ios.tunnel.settings", qos: .userInitiated)
    private var active: Request?
    private var waiting: [Request] = []

    func submit(timeout: TimeInterval, apply: @escaping Apply, completion: @escaping (Outcome) -> Void) {
        let request = Request(deadline: .now() + timeout, apply: apply, completion: completion)
        queue.async {
            self.waiting.append(request)
            self.queue.asyncAfter(deadline: request.deadline) { [weak self, weak request] in
                guard let self, let request, request.completion != nil else { return }
                if self.active === request {
                    // Shed all caller state even if the system never replies.
                    request.finish(.unconfirmed)
                } else {
                    self.waiting.removeAll { $0 === request }
                    request.finish(.expiredBeforeStart)
                }
            }
            self.advance()
        }
    }

    private func advance() {
        while active == nil, !waiting.isEmpty {
            let request = waiting.removeFirst()
            guard DispatchTime.now() < request.deadline, let apply = request.apply else {
                request.finish(.expiredBeforeStart)
                continue
            }
            active = request
            request.apply = nil
            apply { [weak self, weak request] error in
                guard let self, let request else { return }
                self.queue.async {
                    guard self.active === request else { return }
                    self.active = nil
                    request.finish(DispatchTime.now() < request.deadline ? .completed(error) : .unconfirmed)
                    self.advance()
                }
            }
        }
    }
}

/// Services the provider session offers to the engine controllers.
/// Implemented by `PacketTunnelProvider`. Every method is thread-safe.
protocol TunnelHost: AnyObject {
    /// Packet flow of the session. Only the OpenVPN controller reads it, and
    /// only while it owns the session in the `connecting` or `tunnel` phase;
    /// the provider drains it in `standby`. The Go engine never uses it: it
    /// reads the utun descriptor directly.
    var packetFlow: NEPacketTunnelFlow { get }

    /// Descriptor of the session's utun interface (WireGuardKit-style scan),
    /// or nil when none is found. The descriptor stays owned by the system.
    func utunFileDescriptor() -> Int32?

    /// Name of the utun interface ("utunN") once settings are applied.
    func utunInterfaceName() -> String?

    /// Applies tunnel network settings; nil removes them. The completion runs
    /// on an arbitrary queue.
    func applyNetworkSettings(
        _ settings: NEPacketTunnelNetworkSettings?,
        completion: @escaping (Error?) -> Void
    )

    /// Returns the session to standby: stops draining nothing, re-applies the
    /// standby settings for the current protection options and sets the
    /// owner phase to `standby`. Used after a failed or cancelled connect, a
    /// migration suspend or an engine stop that keeps the protection.
    func enterStandby(completion: @escaping (TunnelError?) -> Void)

    /// Protection options currently applied to the session.
    var protection: TunnelProtectionSettings { get }

    /// Records the owner and phase reported by `session.status`. The provider
    /// drains the packet flow only while the phase is `standby`.
    func updateSession(owner: TunnelOwner, phase: TunnelPhase, engineRunning: Bool)

    /// Peer health of the running engine (nil = unknown), for `session.status`.
    func updatePeerHealth(_ healthy: Bool?)

    /// Appends a fixed-vocabulary event to the native local trace. Never pass
    /// addresses, keys, profile text or system error strings.
    func trace(area: String, event: String, code: String?)

    /// An engine stopped without being asked to (peer loss is not a stop).
    /// The provider ends the session and reports the error to the app.
    func engineDidStopUnexpectedly(owner: TunnelOwner, error: TunnelError)

    /// Physical interface to bind outer sockets to (IP_BOUND_IF), 0 = none.
    func physicalInterfaceIndex() -> UInt32
}

/// A stop callback reports the end of the attempt. A controller can still
/// retain a running client when its own stop timed out.
protocol EngineStopping: AnyObject {
    func stopEngine(completion: @escaping () -> Void)
    var isEngineRunning: Bool { get }
}

enum TunnelShutdown {
    /// Written once by the cleanup task, read only after it has left the group.
    private final class Outcome {
        var confirmed = false
    }

    /// One deadline for the controllers and the final engine cleanup. The
    /// cleanup is requested even if a controller never calls back.
    static func finalStage(_ controllers: [EngineStopping], timeout: TimeInterval,
                           cleanup: @escaping () -> Void) -> String {
        let deadline = DispatchTime.now() + timeout
        let queue = DispatchQueue.global(qos: .userInitiated)
        let group = DispatchGroup()
        for controller in controllers {
            group.enter()
            queue.async {
                controller.stopEngine { group.leave() }
            }
        }
        let replied = group.wait(timeout: deadline) == .success
        let outcome = Outcome()
        queue.async(group: group) {
            cleanup()
            // Checking the native client's state also takes a lock.
            outcome.confirmed = replied && controllers.allSatisfy { !$0.isEngineRunning }
        }
        guard replied, group.wait(timeout: deadline) == .success, outcome.confirmed else {
            return "shutdown_unconfirmed"
        }
        return "shutdown_complete"
    }
}

/// One engine family inside the provider. The provider routes requests whose
/// method starts with `methodPrefix` to the controller.
protocol EngineController: EngineStopping {
    /// "wireguard." or "openvpn."
    var methodPrefix: String { get }

    /// Methods answered on the concurrent status queue (never behind a
    /// connect), for example "wireguard.cancelConnect".
    var concurrentMethods: Set<String> { get }

    /// Handles one request. `reply` must be called exactly once.
    func handle(_ request: TunnelRequest, reply: @escaping (TunnelReply) -> Void)

    /// System sleep and wake notifications from the provider.
    func systemWillSleep(completion: @escaping () -> Void)
    func systemDidWake()

    /// The default network path changed (interface switch, wake).
    func defaultPathDidChange()

    /// Diagnostic fragment for `session.snapshot` (no secrets).
    func diagnosticSnapshot() -> [String: JSONValue]
}
