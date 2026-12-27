// SPDX-License-Identifier: MPL-2.0
//
// Contract between the provider session (PacketTunnelProvider, which owns the
// tunnel session, its phases and its network settings) and the engine
// controllers (WireGuard family, OpenVPN) that run inside it.

import Foundation
import NetworkExtension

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

/// One engine family inside the provider. The provider routes requests whose
/// method starts with `methodPrefix` to the controller.
protocol EngineController: AnyObject {
    /// "wireguard." or "openvpn."
    var methodPrefix: String { get }

    /// Methods answered on the concurrent status queue (never behind a
    /// connect), for example "wireguard.cancelConnect".
    var concurrentMethods: Set<String> { get }

    /// Handles one request. `reply` must be called exactly once.
    func handle(_ request: TunnelRequest, reply: @escaping (TunnelReply) -> Void)

    /// Stops this controller's engine (no-op when none runs), keeping the
    /// session. Called before another family takes the session and from
    /// `stopTunnel`.
    func stopEngine(completion: @escaping () -> Void)

    /// Whether this controller's engine currently runs.
    var isEngineRunning: Bool { get }

    /// System sleep and wake notifications from the provider.
    func systemWillSleep(completion: @escaping () -> Void)
    func systemDidWake()

    /// The default network path changed (interface switch, wake).
    func defaultPathDidChange()

    /// Diagnostic fragment for `session.snapshot` (no secrets).
    func diagnosticSnapshot() -> [String: JSONValue]
}
