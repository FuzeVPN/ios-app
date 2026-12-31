import Foundation
import NetworkExtension
import UIKit

final class TunnelModule: VpnMethodModule, VpnStatePublisher, TunnelSessionHooks {
    let queue = DispatchQueue(label: "com.fuzevpn.ios.tunnel.operations", qos: .userInitiated)
    let store: SecureStore
    let session: SessionAccess
    let wireProfiles: WireProfiles
    let openvpn: OpenVpnProfiles
    let manager = TunnelManager()
    let commands = TunnelCommands()
    let paths = TunnelPaths()
    private let snapshots = TunnelSnapshots()
    private var observers = [NSObjectProtocol]()

    // Queue-confined. Keep the active marker until the system confirms a stop.
    var state = TunnelState()
    var routes = AutomaticRoutes()
    var lastSample: DispatchTime?
    var nextCheckScheduled = false
    var retryUnseenEnd = false
    var deferredEnd: DeferredTunnelEnd?
    var pendingStealthRefresh: DispatchTime?

    init(store: SecureStore, session: SessionAccess) {
        self.store = store
        self.session = session
        self.wireProfiles = WireProfiles(store: store, session: session)
        self.openvpn = OpenVpnProfiles(store: store, session: session)
        // A slow first preferences read cannot establish that the VPN is off.
        publish(.checking, sample: nil)
        queue.async { [weak self] in self?.refresh(reload: true) }
        paths.start { [weak self] in self?.scheduleRefresh() }
        let center = NotificationCenter.default
        for name in [Notification.Name.NEVPNStatusDidChange, .NEVPNConfigurationChange,
                     UIApplication.didBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                self?.scheduleRefresh(reload: note.name != .NEVPNStatusDidChange)
            })
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    var methods: [String: VpnMethodHandler] {
        var result: [String: VpnMethodHandler] = [
            "getState": getState,
            "getSystemVpnProtection": { _, reply in reply.success(TunnelState.protection) },
            "getVpnDisclosureStatus": disclosureStatus,
            "requestVpnPermission": requestPermission,
            "prepareTunnelRequest": prepareRequest,
            "disconnect": disconnect,
            "disconnectByUser": disconnect,
            "connectWireGuard": connect,
            "connectCachedWireGuard": connect,
            "connectPreparedProfile": connect,
            "connectAmneziaWg": connect,
            "connectOpenVpn": connect
        ]
        for module in [wireProfiles as VpnMethodModule, openvpn as VpnMethodModule] {
            for (method, action) in module.methods {
                result[method] = { [weak self] call, reply in
                    guard let self else { reply.failure(BridgeError.cancelled); return }
                    self.performProfileCall(call, reply: reply, action: action)
                }
            }
        }
        return result
    }

    func subscribe(_ notify: (([String: Any]) -> Void)?) -> [String: Any] {
        snapshots.subscribe(notify)
    }

    func currentStateMap() -> [String: Any] { snapshots.value }

    var needsStop: Bool {
        manager.running || state.active != nil || state.pending != nil || state.stopUnconfirmed
    }

    func publish(_ status: String, _ message: String? = nil, owner: TunnelOwner? = nil) {
        state.update(status, message, owner: owner)
        snapshots.publish(state)
    }

    private func getState(_ call: BridgeCall, _ reply: BridgeReply) {
        // The reply object is single-use. A prolonged operation (permission,
        // handshaking, cleanup) cannot delay this read by more than a second.
        let deadline = DispatchTime.now() + .milliseconds(950)
        queue.async {
            guard DispatchTime.now() < deadline else { return }
            self.refresh()
            reply.success(self.currentStateMap())
        }
        DispatchQueue.main.asyncAfter(deadline: deadline) {
            reply.success(self.currentStateMap())
        }
    }

    private func prepareRequest(_ call: BridgeCall, _ reply: BridgeReply) {
        let epoch = commands.supersede()
        let ticket = session.lifecycle.ticket()
        let activity = TunnelBackgroundActivity("FuzeVPN tunnel preparation")
        queue.async {
            defer { activity.end() }
            do {
                guard epoch == self.commands.current else { throw BridgeError.cancelled }
                try self.session.lifecycle.check(ticket)
                try self.session.requireCurrent(accountId: call.accountId(), deviceId: nil)
                reply.success(nil)
            } catch { reply.failure(error) }
        }
    }

    private func disclosureStatus(_ call: BridgeCall, _ reply: BridgeReply) {
        queue.async {
            do {
                let accepted = try self.store.read(StoreKeys.vpnDisclosureVersion) == "1"
                // Dart ignores this permission on iOS, and requestPermission
                // loads the preferences: they are not waited for here.
                reply.success(["accepted": accepted, "android_permission": self.manager.authorized])
            } catch let error as BridgeError {
                reply.failure(error)
            } catch {
                reply.failure(BridgeError("vpn_permission_request_failed"))
            }
        }
    }

    private func requestPermission(_ call: BridgeCall, _ reply: BridgeReply) {
        guard commands.reservePermission() else {
            reply.failure(BridgeError("permission_request_in_progress"))
            return
        }
        let ticket = session.lifecycle.ticket()
        let epoch = commands.current
        queue.async {
            defer { self.commands.finishPermission() }
            let cancelled = { self.commands.current != epoch || !self.session.lifecycle.isCurrent(ticket) }
            do {
                let consent = try call.optionalBool("disclosure_accepted") == true
                guard !cancelled() else { throw BridgeError.cancelled }
                try self.manager.load(cancelled: cancelled)
                let accepted = try self.store.read(StoreKeys.vpnDisclosureVersion) == "1"
                // The accepted disclosure covers enabling the configuration
                // again after another app's VPN disabled it.
                guard consent || accepted else {
                    throw BridgeError("vpn_disclosure_required")
                }
                if !self.manager.authorized { self.publish("authorizing") }
                let allowed = try self.manager.authorize(cancelled: cancelled)
                guard !cancelled() else { throw BridgeError.cancelled }
                if allowed {
                    if !accepted { try self.store.write(StoreKeys.vpnDisclosureVersion, "1") }
                    if !self.needsStop { self.publish("idle") }
                } else {
                    self.publish("error", "vpn_permission_denied")
                }
                reply.success(allowed)
            } catch {
                let failure = error as? BridgeError ?? BridgeError("vpn_permission_request_failed")
                if self.state.status == "authorizing" {
                    if cancelled() { self.publish("idle") }
                    else { self.publish("error", failure.code) }
                }
                reply.failure(failure)
            }
        }
    }

    private func disconnect(_ call: BridgeCall, _ reply: BridgeReply) {
        let epoch = commands.supersede()
        queue.async {
            guard self.commands.current == epoch else { reply.failure(BridgeError.cancelled); return }
            do {
                try self.stop()
                reply.success(nil)
            } catch { reply.failure(error) }
        }
    }

    func stopForSessionEnd(completion: @escaping (String?) -> Void) {
        commands.supersede()
        queue.async {
            self.routes = AutomaticRoutes()
            self.state.revocation = nil
            do {
                try self.stop()
                completion(nil)
            } catch {
                completion((error as? BridgeError)?.code ?? "tunnel_stop_failed")
            }
        }
    }

    func sessionTerminationChanged(_ result: [String: Any]?) {
        queue.async {
            self.state.termination = result
            self.state.revocation = nil
            guard let result else {
                if self.needsStop { self.snapshots.publish(self.state) }
                else { self.publish("idle") }
                return
            }
            if result["in_progress"] as? Bool == true {
                self.publish("disconnecting", "session_ending")
            } else if let code = result["stop_error"] as? String ?? result["storage_error"] as? String {
                self.publish("error", code)
            } else {
                self.publish("idle")
            }
        }
    }

    func stop(interrupt: Bool = false) throws {
        let activity = TunnelBackgroundActivity("FuzeVPN tunnel stop")
        defer { activity.end() }
        // A stop withdraws any unproven connection, even if it times out:
        // a relaunch must never adopt a tunnel the person asked to stop.
        // An attempt still shown keeps its location until the stop is
        // confirmed, as a proven record does.
        state.pendingWithdrawal = !ActiveTunnel.clearPending(in: store)
        if let result = session.lifecycle.termination, result.inProgress {
            state.termination = result.map
            state.revocation = nil
        }
        let ending = state.termination?["in_progress"] as? Bool == true
        let owner = state.stopOwner
        if manager.running || state.active != nil {
            publish("disconnecting", ending ? "session_ending" : nil)
        }
        do {
            try manager.stop(owner: owner, interrupt: interrupt)
        } catch {
            // The serial queue still owns this attempt. Retry a failed
            // withdrawal before a relaunch could adopt the cancelled start.
            if state.pendingWithdrawal {
                state.pendingWithdrawal = !ActiveTunnel.clearPending(in: store)
            }
            state.stopUnconfirmed = true
            scheduleCheck()
            publish("error", (error as? BridgeError)?.code ?? "tunnel_stop_failed", owner: owner)
            throw error
        }
        clearActive()
        if !ending { publish("idle") }
    }

    @discardableResult
    func clearActive() -> Bool {
        routes.endAttempt()
        lastSample = nil
        pendingStealthRefresh = nil
        deferredEnd = nil
        retryUnseenEnd = false
        return state.clearTunnel(in: store)
    }
}

/// Asks iOS for its grace period when the person leaves the app during a
/// connect, preparation or stop, so the tunnel queue is not frozen halfway.
/// Registration and release are confined to the main queue, in order. The
/// expiration handler releases the task before iOS suspends the process; a
/// connection then left unproven is recovered from its marker on relaunch.
final class TunnelBackgroundActivity {
    // Main queue only.
    private var identifier = UIBackgroundTaskIdentifier.invalid
    private var ended = false

    init(_ name: String) {
        DispatchQueue.main.async { [self] in
            guard !ended else { return }
            identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [self] in
                finish()
            }
        }
    }

    /// Safe from any queue and more than once.
    func end() {
        DispatchQueue.main.async { [self] in finish() }
    }

    private func finish() {
        ended = true
        guard identifier != .invalid else { return }
        let task = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }
}
