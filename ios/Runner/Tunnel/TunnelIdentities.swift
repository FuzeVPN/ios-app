import Foundation

extension TunnelModule {
    /// Profile and identity calls share the connect queue. A profile cannot
    /// be replaced between its fingerprint check and the provider's proof.
    /// None of them interrupts a connection: a late clearOpenVpnIdentity can
    /// follow one the user cancelled, and waits for the one started since.
    func performProfileCall(_ call: BridgeCall, reply: BridgeReply,
                            action: @escaping VpnMethodHandler) {
        let ticket = session.lifecycle.ticket()
        let fallback = DispatchTime.now() + .milliseconds(950)
        if call.method == "getOpenVpnRevocation" {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: fallback) {
                do { reply.success(try self.openvpn.peekRevocation(call, ticket: ticket)) }
                catch { reply.failure(error) }
            }
        }
        queue.async {
            do {
                if call.method == "getOpenVpnRevocation", DispatchTime.now() >= fallback { return }
                guard ticket == self.session.lifecycle.ticket() else { throw BridgeError.cancelled }
                // Even settling an unknown provider may stop it. A stale
                // DELETE must leave a newer connection entirely alone.
                if call.method == "clearOpenVpnIdentity",
                   try !self.openvpn.permitsRelease(call, ticket: ticket) {
                    reply.success(nil)
                    return
                }
                if ["renewRevokedWireGuardKey", "clearAmneziaIdentity", "clearAccountIdentity",
                    "getOrCreateOpenVpnCsr", "clearOpenVpnIdentity", "cleanRevokedOpenVpnIdentity"]
                    .contains(call.method) {
                    if !self.manager.loaded { try self.manager.load() }
                    // A provider without a record may be an attempt that a
                    // relaunch still waits for: settle it first, as the next
                    // observation would. Only one this process failed to stop
                    // is left unknown.
                    if self.manager.running, self.state.active == nil, self.state.pending == nil {
                        self.refresh()
                    }
                    guard !self.manager.running || self.state.active != nil || self.state.pending != nil else {
                        throw BridgeError("tunnel_stop_failed")
                    }
                }
                switch call.method {
                case "renewRevokedWireGuardKey":
                    guard self.state.active == nil, !self.manager.running,
                          ["idle", "error"].contains(self.state.status) else {
                        throw BridgeError("wireguard_identity_in_use")
                    }
                case "clearAmneziaIdentity", "clearAccountIdentity":
                    try self.wireProfiles.validateClear(call)
                    try self.releaseIdentity(call.method, accountId: call.accountId(), deviceId: nil)
                case "getOrCreateOpenVpnCsr", "clearOpenVpnIdentity":
                    let account = try call.accountId()
                    let device = try call.deviceId()
                    try self.session.requireCurrent(accountId: account, deviceId: nil)
                    let renewal = try call.optionalBool("renewal") ?? false
                    try self.releaseIdentity(call.method, accountId: account, deviceId: device,
                                             renewal: renewal)
                case "cleanRevokedOpenVpnIdentity":
                    reply.success(try self.cleanRevokedIdentity(call))
                    return
                default:
                    break
                }
                guard ticket == self.session.lifecycle.ticket() else { throw BridgeError.cancelled }
                action(call, reply)
                if call.method == "storageImportStealthEntries" || call.method == "storageClearStealthEntries",
                   self.state.active?.owner == .stealth,
                   self.state.active?.accountId == (call.arguments?["account_id"] as? String) {
                    self.pendingStealthRefresh = .now()
                    self.refreshStealthEntries(ticket: ticket)
                }
                if call.method == "clearAccountIdentity" || call.method == "clearOpenVpnIdentity" {
                    self.state.revocation = try? self.openvpn.revocation()
                    self.publish(self.state.status, self.state.message, owner: self.state.owner)
                }
            } catch { reply.failure(error) }
        }
    }

    /// The tunnel this process knows of, proven or still waited for after a
    /// relaunch, is stopped before an identity it may use is deleted. A CSR
    /// is refused while it may use that identity, except a renewal's, which
    /// leaves that identity and its keys as they are.
    private func releaseIdentity(_ method: String, accountId: String, deviceId: String?,
                                 renewal: Bool = false) throws {
        guard let tunnel = state.active ?? state.pending else { return }
        switch tunnel.identityAction(method, accountId: accountId, deviceId: deviceId, renewal: renewal) {
        case .proceed:
            return
        case .stopFirst:
            try stop()
        case .openVpnIdentityInUse:
            throw BridgeError("openvpn_identity_in_use")
        }
    }

    /// Forward the last committed entries only to the engine owning that
    /// account, device and endpoint. The app can be suspended during IPC, so
    /// repeat on foreground entry and after a missed provider reply.
    func refreshStealthEntries(ticket: UInt64) {
        guard let due = pendingStealthRefresh, DispatchTime.now() >= due,
              let record = state.active, record.owner == .stealth, record.connectedAt != nil,
              let endpoint = record.stealthEndpoint, let client = manager.client else { return }
        do {
            let raw = try store.read(StoreKeys.stealthEntries(record.accountId))
            var candidates: [JSONValue] = []
            var expiry: Int64 = 0
            if let raw, let entries = try? WireStealthEntries(stored: raw),
               entries.deviceId == record.deviceId, entries.locationId == record.locationId,
               entries.destination == endpoint, entries.validUntil > Date() {
                candidates = entries.candidates(ipv6: true)
                expiry = Int64(entries.validUntil.timeIntervalSince1970) * 1_000
            }
            let request = TunnelRequest(
                method: TunnelMethod.wireguard("updateStealthEntries"),
                args: .object([
                    "accountId": .string(record.accountId), "deviceId": .string(record.deviceId),
                    "endpoint": .string(endpoint)
                ]),
                secret: .object([
                    "stealthCandidates": .array(candidates), "stealthValidUntil": .int(expiry)
                ])
            )
            let result = try client.send(request, timeout: 1) { !self.session.lifecycle.isCurrent(ticket) }
            pendingStealthRefresh = result.boolValue == true ? nil : DispatchTime.now() + 5
        } catch {
            pendingStealthRefresh = DispatchTime.now() + 5
        }
    }

    private func cleanRevokedIdentity(_ call: BridgeCall) throws -> [String: Any] {
        if let stale = try openvpn.admitRevocation(call) { return stale }
        state.revocation = try? openvpn.revocation()
        // An attempt still waited for after a relaunch may use it as well.
        let identityActive = (state.active ?? state.pending)?.identityAction(
            call.method, accountId: call.arguments?["account_id"] as? String ?? "",
            deviceId: call.arguments?["device_id"] as? String
        ) == .stopFirst
        if identityActive {
            publish("disconnecting")
            do { try stop() }
            catch {
                let code = (error as? BridgeError)?.code ?? "openvpn_stop_timeout"
                let failed = try openvpn.revocationFailed(stopError: code)
                state.revocation = failed
                publish("error", code, owner: .openvpn)
                return failed
            }
        }
        let result = try openvpn.cleanAdmitted(call)
        state.revocation = result
        // Another engine's attempt still waited for stays shown as it was.
        if state.active == nil, state.pending == nil {
            let code = result["storage_error"] as? String ?? "openvpn_profile_revoked_cleaned"
            publish("error", code, owner: .openvpn)
        } else {
            publish(state.status, state.message, owner: state.owner)
        }
        return result
    }
}
