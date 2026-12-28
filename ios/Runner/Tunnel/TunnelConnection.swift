import Foundation
import NetworkExtension

extension TunnelModule {
    func connect(_ call: BridgeCall, _ reply: BridgeReply) {
        let epoch = commands.supersede()
        let ticket = session.lifecycle.ticket()
        let activity = TunnelBackgroundActivity("FuzeVPN tunnel connection")
        queue.async {
            defer { activity.end() }
            let cancelled = { self.commands.current != epoch || !self.session.lifecycle.isCurrent(ticket) }
            var started = false
            var owner: TunnelOwner = call.method == "connectOpenVpn" ? .openvpn :
                (call.method == "connectAmneziaWg" ? .amneziawg : .wireguard)
            do {
                guard !cancelled() else { throw BridgeError.cancelled }
                let accountId = try call.accountId()
                let deviceId = try call.deviceId()
                try self.session.requireCurrent(accountId: accountId, deviceId: deviceId)
                if let active = self.state.active, active.accountId != accountId {
                    throw BridgeError("tunnel_active_for_another_account")
                }
                guard try self.store.read(StoreKeys.vpnDisclosureVersion) == "1" else {
                    throw BridgeError("vpn_disclosure_required")
                }
                try self.manager.load(cancelled: cancelled)
                guard self.manager.authorized else { throw BridgeError("vpn_permission_denied") }

                // Validate cached profiles and explicit stealth availability
                // before changing a working tunnel. OpenVPN activation rotates
                // keys and must wait for the old engine's confirmed stop.
                let path = self.paths.current
                let automatic = call.arguments?["transport"] as? String == "auto" ||
                    call.arguments?["preference"] as? String == "automatic"
                var stages = [TunnelStage]()
                if owner != .openvpn {
                    stages = try self.wireProfiles.stages(for: call, ipv6: path.ipv6)
                    guard !stages.isEmpty else { throw BridgeError("cached_profile_unavailable") }
                }
                guard !cancelled() else { throw BridgeError.cancelled }
                if self.needsStop { try self.stop() }
                guard !cancelled() else { throw BridgeError.cancelled }
                try self.session.requireCurrent(accountId: accountId, deviceId: deviceId)
                if owner == .openvpn {
                    stages = [try self.openvpn.stage(for: call)]
                }
                guard let first = stages.first else { throw BridgeError("cached_profile_unavailable") }
                owner = first.owner
                started = true
                self.state.active = ActiveTunnel(first)
                self.publish("preparing")
                try self.attempt(stages: stages, automatic: automatic, path: path,
                                 call: call, ticket: ticket, cancelled: cancelled)
                reply.success(nil)
            } catch {
                var stoppedOutside = false
                var reason = error
                if started {
                    owner = self.state.active?.owner ?? owner
                    let system = self.manager.status
                    let lost = TunnelState.lostProvider(
                        error, systemConnected: system == .connected || system == .reasserting)
                    do { try self.stop(interrupt: true) }
                    catch { reply.failure(error); return }
                    if lost {
                        switch self.manager.lastDisconnectCause() {
                        case .none: stoppedOutside = true
                        case .provider(let cause): reason = cause
                        case .system, .unanswered: break
                        }
                    }
                    // Another app's VPN may have disabled this configuration
                    // in the meantime.
                    try? self.manager.load(cancelled: cancelled)
                }
                if cancelled() {
                    reply.failure(BridgeError.cancelled)
                    return
                }
                let failure = TunnelState.startFailure(
                    Self.failure(reason, owner: owner), stoppedOutside: stoppedOutside,
                    authorized: !started || self.manager.authorized)
                if self.state.active == nil, failure.code != "session_operation_cancelled",
                   failure.code != "cached_profile_unavailable" {
                    self.publish("error", failure.code, owner: owner)
                }
                reply.failure(failure)
            }
        }
    }

    private func attempt(stages: [TunnelStage], automatic: Bool, path: TunnelPaths.Snapshot,
                         call: BridgeCall, ticket: UInt64, cancelled: () -> Bool) throws {
        var stages = stages
        var before = path
        routes.beginAttempt()
        var pending = automatic ? routes.plan(stages, path: before) : stages
        var attempts = TunnelAttempts()
        var relayIPv6 = path.ipv6

        // IPv6 availability can change without a new attachment. Preserve
        // the order and exclusions of the direct stages on the same path.
        @discardableResult
        func refreshRelays(on path: TunnelPaths.Snapshot) throws -> Bool {
            guard relayIPv6 != path.ipv6, stages.contains(where: { $0.owner == .stealth }) else { return false }
            relayIPv6 = path.ipv6
            stages = try wireProfiles.stages(for: call, ipv6: relayIPv6)
            pending.removeAll { $0.owner == .stealth }
            if automatic, !stages.contains(where: { $0.owner == .stealth }) {
                pending = attempts.remainingDirect(stages)
            } else {
                pending += attempts.remainingRelays(stages)
            }
            return true
        }

        // Direct stages that failed, and the network each one failed on.
        var failures = [(stage: TunnelStage, path: TunnelPaths.Snapshot)]()
        while !pending.isEmpty {
            guard !cancelled() else { throw BridgeError.cancelled }
            var stage = pending.removeFirst()
            let relayed = pending.first { $0.owner == .stealth }?.connect.args?["endpoint"]?.stringValue
            try session.requireCurrent(accountId: stage.accountId, deviceId: stage.deviceId)
            state.active = ActiveTunnel(stage)
            publish("connecting")
            // If this process is suspended or terminated before the proof, a
            // relaunch may adopt only this attempt, and only once proven.
            var marker = ActiveTunnel(stage)
            marker.automatic = automatic
            marker.stealthEndpoint = marker.stealthEndpoint ?? relayed
            try session.lifecycle.current(ticket) {
                try marker.persistPending(in: store)
            }
            try manager.prepare(stage.prepare, cancelled: cancelled)
            guard let client = manager.client else { throw TunnelError("broker_unavailable") }
            var sampledAt: Int?
            var proofPath = paths.current
            func readProof() throws -> TunnelSessionStatus {
                sampledAt = TunnelState.now
                proofPath = paths.current
                return try client.status(timeout: 1.5)
            }
            var late: TunnelSessionStatus?
            var issued = false
            do {
                // All entries share this preparation and marker. Select the
                // first still usable address just before the actual send.
                if stage.owner == .stealth, try refreshRelays(on: paths.current) {
                    guard pending.first?.owner == .stealth else {
                        let expired = !stages.contains { $0.owner == .stealth }
                        throw TunnelError(expired ? "stealth_entries_unavailable" : "stealth_transport_failed")
                    }
                    stage = pending.removeFirst()
                }
                // The extension can move on by itself from a protocol that
                // freezes right after its proof.
                var request = stage.request(automatic: automatic, pending: pending, plan: stages)
                // A newly started provider may first see the new network.
                // Only Runner then knows the plan was filtered on another one.
                if request.hasRoamingStage, paths.current.generation != before.generation,
                   let moved = request.afterRoaming() {
                    request = moved
                }
                attempts.sent(stage)
                issued = true
                try client.send(request, timeout: 80, cancelled: cancelled)
            } catch let error as TunnelError where error.code == "broker_response_timeout" {
                // A suspended process can miss connect's reply although the
                // extension connected. Ask before stopping anything, and adopt
                // the tunnel only on the extension's own report that this
                // attempt completed its connect, as a relaunch would: observe
                // below then tells a healthy peer from a recovering one.
                guard !cancelled() else { throw BridgeError.cancelled }
                var reply = try? readProof()
                if reply == nil, !cancelled() {
                    // Ask a missed first sample again, as after connect's reply.
                    publish(.checking, sample: nil)
                    reply = try? readProof()
                }
                guard let sample = reply, !cancelled(),
                      marker.completedOwner(sample) != nil else { throw error }
                late = sample
            } catch let error as TunnelError {
                // Transport loss or a timeout on the IPC itself does not
                // establish that an engine stopped. Only advance on an
                // explicit provider failure that has returned to standby.
                let expired = automatic && stage.owner == .stealth && error.code == "stealth_entries_unavailable"
                guard stage.owner.isWireGuardFamily, expired || Self.canAdvance(error) else { throw error }
                guard !cancelled() else { throw BridgeError.cancelled }
                if paths.current.online == false { throw BridgeError("network_unavailable") }
                guard automatic || stage.owner == .stealth else { throw error }
                // Even a final failure can arrive on another network. Do
                // not issue another command without confirmed standby.
                let status: TunnelSessionStatus
                do {
                    status = try client.status(timeout: 1.5)
                } catch {
                    if automatic && pending.isEmpty { routes.forget(stage) }
                    throw error
                }
                guard !status.engineRunning, status.phase == .standby, !status.connectInFlight,
                      status.recovering != true else {
                    if automatic && pending.isEmpty { routes.forget(stage) }
                    throw error
                }
                guard !cancelled() else { throw BridgeError.cancelled }
                let after = paths.current
                if after.online == false { throw BridgeError("network_unavailable") }
                if automatic, stage.owner != .stealth {
                    failures.append((stage, before))
                }
                let providerMoved = routes.countNetworks(status)
                if providerMoved || before.generation != after.generation { failures.removeAll() }
                if automatic, attempts.restartIfMoved(before: before, after: after, providerMoved: providerMoved) {
                    before = after
                    relayIPv6 = after.ipv6
                    stages = try wireProfiles.stages(for: call, ipv6: after.ipv6)
                    pending = routes.plan(stages, path: after)
                } else if expired {
                    // This entire batch shares the expiry refused by the
                    // provider. Keep only direct stages not attempted yet.
                    if issued {
                        stages = try wireProfiles.stages(for: call, ipv6: after.ipv6)
                    }
                    stages.removeAll { $0.owner == .stealth }
                    pending = attempts.remainingDirect(stages)
                } else if issued {
                    // If the last address disappeared during preparation,
                    // refreshing it again after every standby check could
                    // loop without issuing a single command on a flaky path.
                    try refreshRelays(on: after)
                }
                guard !pending.isEmpty else {
                    // Nothing passed: the network or the server was down, not
                    // one protocol. The next connection tries them all.
                    if automatic { routes.forget(stage) }
                    throw error
                }
                continue
            }
            guard !cancelled() else { throw BridgeError.cancelled }
            // NEVPNStatus.connected only attests that prepare completed.
            // connect's successful reply proves the peer. Confirm the same
            // engine still owns the provider before committing local state.
            let proof: TunnelSessionStatus
            if let late {
                proof = late
            } else {
                do {
                    proof = try readProof()
                } catch let error as TunnelError where error.code == "broker_response_timeout" {
                    // Retry a delayed first sample without trusting a late reply
                    // or saving an association before ownership is confirmed.
                    guard !cancelled() else { throw BridgeError.cancelled }
                    publish(.checking, sample: nil)
                    proof = try readProof()
                }
            }
            // After a suspension, Automatic may already have moved to another
            // engine inside the extension: that stage is then proven.
            let proven = marker.provenStage(stage, of: stages, by: proof)
            guard observe(proof, owner: proven.owner) != nil else {
                // A failed OpenVPN engine can disappear before NE changes
                // status. Read its explicit cause before our stop clears it.
                if stage.owner == .openvpn, proof.owner == .openvpn, proof.phase == .tunnel,
                   !proof.engineRunning, !proof.connectInFlight,
                   case .provider(let cause) = manager.lastDisconnectCause(),
                   cause.code.hasPrefix("openvpn_") || cause.code == "connection_cancelled" {
                    throw cause
                }
                throw BridgeError(stage.owner == .openvpn ?
                    "openvpn_connection_proof_missing" : "wireguard_handshake_timeout")
            }
            let observation = try session.lifecycle.current(ticket) { () throws -> TunnelObservation in
                guard !cancelled() else { throw BridgeError.cancelled }
                try session.requireCurrent(accountId: stage.accountId, deviceId: stage.deviceId)
                if stage.owner == .openvpn {
                    try openvpn.didConnect(stage, call: call)
                } else {
                    try wireProfiles.didConnect(proven, call: call)
                }
                var record = ActiveTunnel(proven)
                record.connectedAt = TunnelState.now
                record.automatic = automatic
                record.stealthEndpoint = record.stealthEndpoint ?? relayed
                try record.persist(in: store)
                guard !cancelled() else { throw BridgeError.cancelled }
                // Persistence can outlast the provider or the network that gave
                // us the proof. Only this final observation can confirm success.
                guard manager.running, manager.status != .disconnecting,
                      let observation = observe(proof, owner: proven.owner) else {
                    throw TunnelError("broker_unavailable")
                }
                state.active = record
                lastSample = .now()
                publish(observation, sample: proof, sampledAt: sampledAt)
                return observation
            }
            if routes.countNetworks(proof) { failures.removeAll() }
            routes.begin(proof, manual: automatic ? nil : proven)
            if observation == .connected {
                // This stage passed where the ones before it failed.
                // Only Automatic records failures; a manual success also
                // clears a blockage of the very same direct server.
                let after = paths.current
                for failure in failures {
                    routes.observe(failure.stage, success: false, before: failure.path, after: after)
                }
                routes.observe(proven, success: true, before: before, after: after)
            } else if automatic {
                let after = paths.current
                for failure in failures {
                    routes.awaitFallback(for: failure.stage, before: failure.path, after: after)
                }
            }
            // The extension may have already left a frozen protocol by
            // the first proof. There may be no later sample before stop.
            if automatic, proof.owner == proven.owner, proof.owner.isWireGuardFamily {
                routes.follow(proof, accountId: proven.accountId, deviceId: proven.deviceId,
                              locationId: proven.locationId, before: proofPath, after: paths.current)
            }
            scheduleCheck()
            return
        }
        throw BridgeError("cached_profile_unavailable")
    }

    private static func canAdvance(_ error: TunnelError) -> Bool {
        switch error.code {
        case "tunnel_handshake_timeout", "stealth_transport_failed", "endpoint_resolution_failed":
            return true
        default:
            return false
        }
    }

    /// Keep the Android channel vocabulary. Never relay an NSError description
    /// or a provider failure's raw details to Flutter.
    static func failure(_ error: Error, owner: TunnelOwner) -> BridgeError {
        if let bridge = error as? BridgeError { return bridge }
        let code = (error as? TunnelError)?.code
        if let code, code.hasPrefix("openvpn_"),
           code.range(of: #"\A[a-z0-9_]{1,64}\z"#, options: .regularExpression) != nil {
            return BridgeError(code)
        }
        switch code {
        case "permission_denied": return BridgeError("vpn_permission_denied")
        case "connection_cancelled": return .cancelled
        case "stealth_entries_unavailable": return BridgeError("stealth_entries_unavailable")
        case "runtime_unavailable" where owner == .stealth: return BridgeError("stealth_engine_unavailable")
        case "tunnel_handshake_timeout", "stealth_transport_failed":
            return BridgeError(owner == .stealth ? "stealth_handshake_timeout" : "wireguard_handshake_timeout")
        case "endpoint_resolution_failed": return BridgeError("network_unavailable")
        case "key_unavailable" where owner != .openvpn: return BridgeError("wireguard_identity_unavailable")
        case "broker_response_timeout" where owner == .openvpn: return BridgeError("openvpn_connection_timeout")
        default: return BridgeError(owner == .openvpn ? "openvpn_start_failed" : "wireguard_start_failed")
        }
    }
}
