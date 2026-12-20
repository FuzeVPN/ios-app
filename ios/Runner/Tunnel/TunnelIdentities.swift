import Foundation

extension TunnelModule {
    /// Profile and identity calls share the connect queue. A profile cannot
    /// be replaced between its fingerprint check and the provider's proof.
    func performProfileCall(_ call: BridgeCall, reply: BridgeReply,
                            action: @escaping VpnMethodHandler) {
        let ticket = session.lifecycle.ticket()
        if call.method == "clearOpenVpnIdentity" { commands.supersede() }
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
                if ["renewRevokedWireGuardKey", "clearAmneziaIdentity", "clearAccountIdentity",
                    "getOrCreateOpenVpnCsr", "clearOpenVpnIdentity", "cleanRevokedOpenVpnIdentity"]
                    .contains(call.method) {
                    if !self.manager.loaded { try self.manager.load() }
                    guard !self.manager.running || self.state.active != nil else {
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
                    let account = try call.accountId()
                    if let active = self.state.active, active.accountId == account,
                       call.method == "clearAccountIdentity" || active.owner == .amneziawg {
                        try self.stop()
                    }
                case "getOrCreateOpenVpnCsr", "clearOpenVpnIdentity":
                    let account = try call.accountId()
                    let device = try call.deviceId()
                    try self.session.requireCurrent(accountId: account, deviceId: nil)
                    if let active = self.state.active, active.owner == .openvpn,
                       active.accountId == account, active.deviceId == device {
                        if call.method == "clearOpenVpnIdentity" { try self.stop() }
                        else { throw BridgeError("openvpn_identity_in_use") }
                    }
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
        let identityActive = state.active?.owner == .openvpn &&
            state.active?.accountId == (call.arguments?["account_id"] as? String) &&
            state.active?.deviceId == (call.arguments?["device_id"] as? String)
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
        if state.active == nil {
            let code = result["storage_error"] as? String ?? "openvpn_profile_revoked_cleaned"
            publish("error", code, owner: .openvpn)
        } else {
            publish(state.status, state.message, owner: state.owner)
        }
        return result
    }
}
