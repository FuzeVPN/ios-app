// SPDX-License-Identifier: MPL-2.0
//
// Engine commands run serially. Cancellation and status reads run on a
// separate queue so they can be handled during a connection attempt.

import Foundation
import NetworkExtension
import os

extension PacketTunnelProvider {
    /// Requests waiting on the work queue before `broker_busy` (as PB).
    static let maximumQueuedRequests = 64
    /// Upper bound of one engine call; the application gives up after 80 s.
    static let engineCallTimeout: TimeInterval = 150
    /// Provider-resolved API addresses are reused for this long.
    static let apiAddressLifetimeMs: UInt64 = 300_000
    /// The encoded `session.trace` reply must fit in one message.
    static let maximumTraceLogBytes = 60 * 1024

    /// IsCancellableConnectMethod.
    static let cancellableMethods: Set<String> = [
        "wireguard.connect", "wireguard.reconnect", "wireguard.connectAmneziaWg",
        "wireguard.connectStealth", "openvpn.importAndConnect", "openvpn.reconnect",
    ]

    /// Refused while AmneziaWG runs (PB Dispatch).
    static let amneziaWgExclusiveMethods: Set<String> = [
        "openvpn.importAndConnect", "openvpn.reconnect", "openvpn.prepareConnection",
    ]

    /// Requests that write no broker stage (status reads and counters are
    /// polled; Windows answers them outside Dispatch or quietly).
    static func isQuiet(_ method: String) -> Bool {
        (method.hasPrefix("session.") && method != TunnelMethod.sessionStandby) ||
            method.hasSuffix(".trafficStatistics") || method.hasSuffix(".cancelConnect")
    }

    static func unknownMethod(_ id: String) -> TunnelReply {
        .failure(id, TunnelError("invalid_request", details: ["stage": .string("unknown_method")]))
    }

    /// Converts an Encodable value to the JSON value of a reply.
    static func jsonValue<T: Encodable>(_ value: T) -> JSONValue? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    // MARK: Routing

    func controller(for method: String) -> EngineController? {
        if method.hasPrefix(TunnelMethod.wireguardPrefix) { return wireGuard }
        if method.hasPrefix(TunnelMethod.openvpnPrefix) { return openVpn }
        return nil
    }

    /// Methods answered on the concurrent status queue: never behind a
    /// connect (WT:2933-2936).
    func isConcurrent(_ method: String) -> Bool {
        switch method {
        case TunnelMethod.sessionStatus, TunnelMethod.sessionSnapshot, TunnelMethod.sessionTrace,
             TunnelMethod.wireguard("resolveApiAddresses"):
            return true
        default:
            if method.hasSuffix(".cancelConnect") || method.hasSuffix(".trafficStatistics") { return true }
            return controller(for: method)?.concurrentMethods.contains(method) ?? false
        }
    }

    /// Entry point of `handleAppMessage`. `completion` runs exactly once,
    /// asynchronously.
    func receiveAppMessage(_ data: Data, completion: @escaping (TunnelReply) -> Void) {
        let request: TunnelRequest
        do {
            request = try TunnelRequest.decode(data)
        } catch {
            let stage = (error as? TunnelIPCError) == .messageTooLarge ? "message_size" : "decode"
            DispatchQueue.global(qos: .userInitiated).async {
                completion(.failure("", TunnelError("invalid_request", details: ["stage": .string(stage)])))
            }
            return
        }
        if isConcurrent(request.method) {
            statusQueue.async { [weak self] in
                guard let self = self else {
                    completion(.failure(request.id, TunnelError("broker_unavailable")))
                    return
                }
                completion(self.answerConcurrent(request))
            }
            return
        }
        stateLock.lock()
        let ending = stopping
        let accepted = !ending && pendingSerial < PacketTunnelProvider.maximumQueuedRequests
        if accepted { pendingSerial += 1 }
        stateLock.unlock()
        guard accepted else {
            let refusal = TunnelReply.failure(request.id, TunnelError("broker_busy")).answered(stopping: ending)
            DispatchQueue.global(qos: .userInitiated).async {
                completion(refusal)
            }
            return
        }
        workQueue.async { [weak self] in
            guard let self = self else {
                completion(.failure(request.id, TunnelError("broker_unavailable")))
                return
            }
            self.processSerial(request) { reply in
                self.stateLock.lock()
                self.pendingSerial -= 1
                self.stateLock.unlock()
                completion(reply)
            }
        }
    }

    /// Called only on workQueue.
    func processSerial(_ request: TunnelRequest, completion: (TunnelReply) -> Void) {
        guard !isStopping else {
            completion(.failure(request.id, TunnelError("connection_cancelled")))
            return
        }
        let method = request.method
        let quiet = PacketTunnelProvider.isQuiet(method)
        if !quiet { localTrace.stage("request_decoded") }
        localTrace.operation(method, state: "started")
        let reply = route(request).answered(stopping: isStopping)
        recovery.finished(request, reply: reply, provider: self)
        if !reply.ok, let error = reply.error { localTrace.diagnostic(method, code: error.code) }
        localTrace.operation(method, state: reply.ok ? "succeeded" : "failed")
        expireAbandonedStandby()
        completion(reply)
    }

    /// Calls one controller and waits for its reply (bounded).
    func call(_ controller: EngineController, _ request: TunnelRequest,
              timeout: TimeInterval = PacketTunnelProvider.engineCallTimeout) -> TunnelReply {
        let slot = WireGuardWaitSlot<TunnelReply>()
        controller.handle(request) { reply in
            slot.fill(reply)
        }
        if let answered = slot.wait(timeout: timeout), let reply = answered {
            return reply
        }
        TunnelLog.provider.error("provider engine_call_timeout")
        return .failure(request.id, TunnelError("tunnel_failure", details: ["stage": .string("provider_timeout")]))
    }

    // MARK: Serial requests (PB Dispatch)

    func route(_ original: TunnelRequest) -> TunnelReply {
        var request = original
        let method = request.method
        if method == TunnelMethod.sessionStandby { return standby(request) }
        if method == TunnelMethod.wireguard("updateStealthEntries") {
            return recovery.update(request, provider: self)
        }
        if method.hasPrefix("session.") { return answerConcurrent(request) }
        guard let controller = controller(for: method) else { return PacketTunnelProvider.unknownMethod(request.id) }

        // Audit M4: the provider, not only the application, decides whether
        // a connect request names an acceptable server configuration.
        switch ServerAuthorization.gate(method: method, arguments: request.args) {
        case .rejected(let error):
            return .failure(request.id, error)
        case .sanitized(let arguments):
            // An engine never receives a resolver its tunnel cannot carry.
            request.args = arguments
        case .unchanged:
            break
        }
        if PacketTunnelProvider.amneziaWgExclusiveMethods.contains(method) && wireGuard.isAmneziaWgRunning {
            return .failure(request.id, TunnelError(
                "tunnel_active", message: "Stop the AmneziaWG tunnel before connecting OpenVPN."))
        }

        if let reply = prepareSession(for: request) { return reply }

        let family = method.hasPrefix(TunnelMethod.wireguardPrefix) ? "wireguard" : "openvpn"
        let cancellable = PacketTunnelProvider.cancellableMethods.contains(method)
        if cancellable {
            stateLock.lock()
            guard !stopping else {
                stateLock.unlock()
                return .failure(request.id, TunnelError("connection_cancelled"))
            }
            cancellation.begin()
            cancellableFamily = family
            connectInFlight = true
            stateLock.unlock()
        }
        localTrace.stage("\(family)_dispatch")
        let reply = call(controller, request)
        localTrace.stage("\(family)_complete")
        if cancellable {
            stateLock.lock()
            cancellableFamily = nil
            connectInFlight = false
            stateLock.unlock()
            cancellation.end()
        }
        return reply
    }

    /// Session-level part of a request before its controller sees it. A
    /// reply ends the request there.
    private func prepareSession(for request: TunnelRequest) -> TunnelReply? {
        switch request.method {
        case "wireguard.prepareConnection", "wireguard.prepareAmneziaWgConnection", "openvpn.prepareConnection":
            return prepareProtection(request)
        case "openvpn.importAndConnect":
            return prepareOpenVpnConnect(request)
        case "openvpn.reconnect":
            if let ipv4Only = ArgumentMap(request.args)?.values["ipv4Only"]?.boolValue {
                options.setIpv4Only(ipv4Only)
            }
            return nil
        default:
            return nil
        }
    }

    /// prepareConnection / prepareAmneziaWgConnection (spec 14.5 #13/#14,
    /// WT:2553-2586, OT:131-146): store the options and arm the standby
    /// settings. Windows prepare never stops a tunnel: with an engine up, the
    /// options apply to the next connect, which carries its own.
    private func prepareProtection(_ request: TunnelRequest) -> TunnelReply? {
        let amneziaWg = request.method == "wireguard.prepareAmneziaWgConnection"
        let openVpnOwner = request.method.hasPrefix(TunnelMethod.openvpnPrefix)
        guard let map = ArgumentMap(request.args), let protection = SessionProtection.decode(map),
              !(amneziaWg && protection.split.isActive) else {
            if openVpnOwner {
                return .failure(request.id, TunnelError("invalid_configuration", message: "OpenVPN operation failed."))
            }
            return .failure(request.id, WireGuardFailure.invalidConfiguration.error())
        }
        let stealth = !amneziaWg && !openVpnOwner && map.bool("stealth", default: false)
        // A missing engine is an incomplete installation, not a filter
        // failure: report it before arming anything.
        if stealth && !wireGuard.isStealthAvailable {
            return .failure(request.id, WireGuardFailure.runtimeUnavailable.error())
        }
        let newOwner: TunnelOwner = openVpnOwner ? .openvpn : amneziaWg ? .amneziawg : stealth ? .stealth : .wireguard
        stateLock.lock()
        let inStandby = phase == .standby && !engineRunning
        let previousOwner = owner
        stateLock.unlock()
        guard inStandby else { return nil }
        options.current = protection
        if newOwner != previousOwner {
            setOwner(newOwner)
        }
        if let error = enterStandbyAndWait() {
            if openVpnOwner {
                return .failure(request.id, TunnelError(
                    "network_protection_failed", message: "OpenVPN operation failed.",
                    details: error.details?.objectValue))
            }
            return .failure(request.id, error)
        }
        return nil
    }

    /// importAndConnect: one utun carries one engine. A WireGuard or Stealth
    /// tunnel is stopped first and the session returns to the fail-closed
    /// standby of the new options before OpenVPN takes it.
    private func prepareOpenVpnConnect(_ request: TunnelRequest) -> TunnelReply? {
        let protection = ArgumentMap(request.args).flatMap { SessionProtection.decode($0) }
        if wireGuard.isEngineRunning {
            guard stopController(wireGuard) else {
                return .failure(request.id, TunnelError("tunnel_active"))
            }
            if let protection = protection { options.current = protection }
            if let error = enterStandbyAndWait() {
                return .failure(request.id, TunnelError(
                    "network_protection_failed", message: "OpenVPN operation failed.",
                    details: error.details?.objectValue))
            }
        } else if let protection = protection {
            options.current = protection
        }
        return nil
    }

    /// session.standby: enters standby without a connection. Arguments are
    /// the protection options (plus an optional owner). With no arguments
    /// the current options are kept. Running engines are stopped.
    private func standby(_ request: TunnelRequest) -> TunnelReply {
        let newOwner: TunnelOwner
        let protection: SessionProtection
        if let map = ArgumentMap(request.args) {
            guard let decoded = SessionProtection.decode(map) else {
                return .failure(request.id, WireGuardFailure.invalidConfiguration.error())
            }
            protection = decoded
            if map.has("owner") {
                guard let text = map.string("owner"), let parsed = TunnelOwner(rawValue: text) else {
                    return .failure(request.id, WireGuardFailure.invalidConfiguration.error())
                }
                newOwner = parsed
            } else {
                newOwner = currentOwner
            }
        } else if request.args == nil || request.args?.isNull == true {
            newOwner = currentOwner
            protection = options.current
        } else {
            return .failure(request.id, WireGuardFailure.invalidConfiguration.error())
        }
        for controller in controllers where controller.isEngineRunning {
            guard stopController(controller) else {
                return .failure(request.id, TunnelError("tunnel_active"))
            }
        }
        options.current = protection
        if newOwner != currentOwner {
            setOwner(newOwner)
        }
        if let error = enterStandbyAndWait() { return .failure(request.id, error) }
        return .success(request.id)
    }

    // MARK: Concurrent requests

    /// Answers a status-queue request (also used when one reaches the
    /// serial path).
    func answerConcurrent(_ request: TunnelRequest) -> TunnelReply {
        let method = request.method
        switch method {
        case TunnelMethod.sessionStatus:
            return .success(request.id, sessionStatusValue())
        case TunnelMethod.sessionSnapshot:
            return .success(request.id, sessionSnapshot())
        case TunnelMethod.sessionTrace:
            return .success(request.id, traceReply(request.args))
        case TunnelMethod.wireguard("resolveApiAddresses"):
            return resolveApiAddresses(request)
        default:
            if method.hasSuffix(".cancelConnect") { return cancelConnect(request) }
            guard let controller = controller(for: method) else { return PacketTunnelProvider.unknownMethod(request.id) }
            return call(controller, request, timeout: 10)
        }
    }

    /// session.status (spec 14.3). Each call runs one peer health
    /// observation when a WireGuard-family engine is connected.
    func sessionStatusValue() -> JSONValue {
        stateLock.lock()
        let currentOwner = owner
        let currentPhase = phase
        var running = engineRunning
        var healthy = peerHealthy
        let inFlight = connectInFlight
        let recovering = recoveringOwner
        let stalled = stealthRecoveryStalled
        let replaced = replacedOwner
        let blocked = blockedOwners
        let changes = networkChanges
        stateLock.unlock()
        var wireSample: EngineStatus?
        if currentOwner.isWireGuardFamily && currentPhase == .tunnel && running {
            if let observed = wireGuard.observePeerHealth() {
                healthy = observed.healthy
                wireSample = observed.sample
                if let healthy = healthy { updatePeerHealth(healthy) }
            } else {
                // The runtime handles teardown. Reject stale proof immediately.
                running = false
            }
        }
        let protection = options.current
        var status = TunnelSessionStatus(
            owner: currentOwner,
            phase: currentPhase,
            killSwitch: protection.killSwitch,
            ipv4Only: protection.ipv4Only,
            engineRunning: running,
            peerHealthy: running ? healthy : nil,
            connectInFlight: inFlight || cancellation.isInFlight,
            relayPort: relay.activePort
        )
        status.replacedOwner = replaced
        if !blocked.isEmpty { status.blockedOwners = blocked }
        status.networkChanges = changes
        if let sample = wireSample {
            status.received = Int(clamping: sample.rxBytes)
            status.sent = Int(clamping: sample.txBytes)
            status.latestHandshake = sample.handshakeMilliseconds.map { Int(clamping: $0) }
        } else if running && currentPhase == .tunnel && currentOwner == .openvpn {
            let query = TunnelRequest(method: TunnelMethod.openvpn("trafficStatistics"))
            let counters = call(openVpn, query, timeout: 1).result
            status.received = counters?["received"]?.intValue.map { Int(clamping: $0) }
            status.sent = counters?["sent"]?.intValue.map { Int(clamping: $0) }
            status.latestHandshake = counters?["latestHandshake"]?.intValue.map { Int(clamping: $0) }
        }
        if let recovering = recovering {
            status.owner = recovering
            status.recovering = true
            status.peerHealthy = false
            if stalled { status.stealthRecoveryStalled = true }
        }
        return PacketTunnelProvider.jsonValue(status) ?? .null
    }

    /// `<family>.cancelConnect` (L-Cancel): sets the token of the request in
    /// flight when it belongs to this family. A controller that serves its
    /// own cancellation (listed as concurrent) is asked as well.
    private func cancelConnect(_ request: TunnelRequest) -> TunnelReply {
        let family = request.method.hasPrefix(TunnelMethod.openvpnPrefix) ? "openvpn" : "wireguard"
        stateLock.lock()
        let matches = cancellableFamily == family
        stateLock.unlock()
        var cancelled = matches && cancellation.request()
        if let controller = controller(for: request.method), controller.concurrentMethods.contains(request.method) {
            let reply = call(controller, request, timeout: 2)
            if reply.ok, reply.result?["cancelled"]?.boolValue == true { cancelled = true }
        }
        return .success(request.id, .object(["cancelled": .bool(cancelled)]))
    }

    /// session.trace: the local trace, bounded so that the encoded reply
    /// fits in one message (`max_bytes` may lower the bound).
    private func traceReply(_ arguments: JSONValue?) -> JSONValue {
        var limit = PacketTunnelProvider.maximumTraceLogBytes
        if let requested = ArgumentMap(arguments)?.integer("max_bytes"), requested > 0 {
            limit = min(limit, Int(clamping: requested))
        }
        guard var fields = localTrace.reply().objectValue else { return .null }
        let log = fields["log"]?.stringValue ?? ""
        // Each line ends with CR LF, which JSON escapes to four bytes.
        var lines = log.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        var size = lines.reduce(0) { $0 + $1.utf8.count + 4 }
        var dropped = false
        while size > limit, !lines.isEmpty {
            size -= lines.removeFirst().utf8.count + 4
            dropped = true
        }
        fields["log"] = .string(lines.map { $0 + "\r\n" }.joined())
        if dropped { fields["truncated"] = .bool(true) }
        return .object(fields)
    }

    /// wireguard.resolveApiAddresses (spec 14.5 #21, 14.11): while the kill
    /// switch blocks the session, the provider resolves the API host through
    /// the physical network and offers the loopback relay.
    private func resolveApiAddresses(_ request: TunnelRequest) -> TunnelReply {
        if currentPhase == .tunnel { return .success(request.id, .array([])) }
        let now = MonotonicClock.nowMs()
        stateLock.lock()
        var addresses: [String]?
        if let cached = apiAddresses, now &- cached.at < PacketTunnelProvider.apiAddressLifetimeMs {
            addresses = cached.addresses
        }
        stateLock.unlock()
        if addresses == nil {
            guard let resolved = resolver.resolveApiAddresses(ipv4Only: options.current.ipv4Only),
                  !resolved.isEmpty else {
                return .failure(request.id, TunnelError.stage("api_bootstrap_unavailable", "resolution"))
            }
            stateLock.lock()
            apiAddresses = (addresses: resolved, at: MonotonicClock.nowMs())
            stateLock.unlock()
            addresses = resolved
        }
        guard let port = relay.activate(addresses: addresses ?? []) else {
            return .failure(request.id, TunnelError.stage("api_bootstrap_unavailable", "relay"))
        }
        // A tunnel that came up meanwhile carries the API itself.
        if currentPhase == .tunnel {
            relay.deactivate()
            return .success(request.id, .array([]))
        }
        return .success(request.id, .array([.string("127.0.0.1:\(port)")]))
    }
}
