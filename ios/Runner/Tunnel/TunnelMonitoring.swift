import Foundation
import NetworkExtension

/// Keep the reason observed at the end until the durable trace is consumed.
/// A delayed retry must never report it for a new session or connection.
struct DeferredTunnelEnd {
    let ticket: UInt64
    let record: ActiveTunnel
    let outcome: (status: String, message: String?)

    func matches(_ other: ActiveTunnel, ticket: UInt64) -> Bool {
        self.ticket == ticket && record.accountId == other.accountId &&
            record.deviceId == other.deviceId && record.locationId == other.locationId &&
            (record.owner == other.owner || (record.automatic == true && other.automatic == true)) &&
            record.connectedAt == other.connectedAt && record.pendingSince == other.pendingSince
    }
}

extension TunnelModule {
    func scheduleRefresh(reload: Bool = false) {
        queue.async { [weak self] in self?.refresh(reload: reload) }
    }

    /// The Android controller polls while connected but not in every recovery
    /// phase. Keep observing the provider until there is a confirmed stop.
    func scheduleCheck() {
        guard !nextCheckScheduled else { return }
        nextCheckScheduled = true
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.nextCheckScheduled = false
            self.refresh()
        }
    }

    func refresh(reload: Bool = false) {
        // Never let getState's fallback reuse a positive sample while we wait
        // for preferences or a disconnect cause after the system changed.
        if state.status == "connected", manager.status != .connected || paths.current.online == false {
            lastSample = nil
            if !manager.running || manager.status == .disconnecting { publish("disconnecting") }
            else { publish(.checking, sample: nil) }
        }
        let initial = !manager.loaded
        if initial || reload {
            do {
                try manager.load()
            } catch {
                if !manager.loaded { scheduleCheck() }
                return
            }
        }
        // An IPC read may outlast getState's deadline. Publish a stoppable
        // state before any storage or IPC work, even when no binding can yet
        // be read. An already verified marker keeps its place and protocol.
        if manager.running, !state.awaitsNextStop, state.termination == nil,
           manager.status != .disconnecting,
           state.status == "disconnecting" ||
            (state.active == nil && state.pending == nil && !state.awaitingAssociation) {
            try? session.lifecycle.current(session.lifecycle.ticket()) {
                publish(.checking, sample: nil)
            }
        }
        if initial || reload, state.termination == nil, session.lifecycle.isCurrent(session.lifecycle.ticket()) {
            let marker = try? openvpn.revocation()
            if marker != nil || state.revocation != nil {
                state.revocation = marker
                publish(state.status, state.message, owner: state.owner)
            }
        }
        if !(initial || reload), !manager.running, state.active != nil || state.pending != nil {
            // A status change alone does not reload: another app's VPN may
            // have disabled this configuration in the meantime.
            try? manager.load()
        }
        guard manager.running else {
            // A pending marker and a proven record are both durable. Keep
            // their reason until the same transaction would clear either.
            if let ended = state.active ?? state.pending {
                let ticket = session.lifecycle.ticket()
                let cause = manager.lastDisconnectCause()
                guard !manager.running else { scheduleCheck(); return }
                let end = TunnelState.unrequestedEnd(authorized: manager.authorized, cause: cause) {
                    Self.failure($0, owner: ended.owner).code
                }
                consumeEnd(DeferredTunnelEnd(ticket: ticket, record: ended, outcome: end), visible: true)
            } else if state.stopUnconfirmed {
                clearActive()
                if state.termination == nil { publish("idle") }
            } else if state.awaitingAssociation, state.termination == nil {
                // The system ended the provider before its binding could be
                // read. It is now safe to return to idle, even without a record.
                publish("idle")
                reportUnseenEnd()
            } else if initial || reload || retryUnseenEnd {
                reportUnseenEnd()
            }
            return
        }
        scheduleCheck()
        let ticket = session.lifecycle.ticket()
        guard session.lifecycle.isCurrent(ticket) else { return }
        if state.awaitsNextStop {
            // A stop timeout leaves the record, or the attempt still shown,
            // in place for the next stop.
            if state.pendingWithdrawal {
                state.pendingWithdrawal = !ActiveTunnel.clearPending(in: store)
            }
            return
        }
        // A provider already leaving is not an unowned attempt to reject.
        // Let NetworkExtension finish and supply its reason before cleanup.
        if manager.status == .disconnecting {
            if state.status != "disconnecting" { publish("disconnecting") }
            return
        }
        var recovered = false
        if state.active == nil {
            // Recover only an association saved after proof. If the protected
            // file is temporarily inaccessible, or an interrupted connection
            // is still settling, wait for the next observation.
            do {
                guard let record = try ActiveTunnel.read(from: store) ?? adoptPending(ticket: ticket),
                      try accountStillBound(record) else {
                    guard manager.running, manager.status != .disconnecting else { return }
                    try stop(interrupt: true)
                    return
                }
                state.recover(record)
                recovered = true
                if record.owner == .stealth { pendingStealthRefresh = .now() }
            } catch let unsettled as PendingTunnelUnsettled {
                // Never idle while that provider runs: Flutter could neither
                // stop it nor tell why identity calls wait for it.
                try? session.lifecycle.current(ticket) {
                    guard state.showPending(unsettled.marker) else { return }
                    publish(state.status, state.message, owner: state.owner)
                }
                return
            } catch let error as BridgeError {
                if error.code == "secure_storage_corrupt" { try? stop(interrupt: true) }
                return
            } catch { return }
        }
        guard var active = state.active else { return }
        if manager.status == .disconnecting {
            if state.status != "disconnecting" { publish("disconnecting") }
            return
        }
        guard manager.status == .connected || manager.status == .reasserting else {
            // A tunnel recovered while the system still connects is checked
            // until the system reports it connected, never left idle.
            if recovered {
                try? session.lifecycle.current(ticket) {
                    publish(.checking, sample: nil)
                }
            }
            return
        }
        if reload, active.owner == .stealth { pendingStealthRefresh = .now() }
        if let lastSample, DispatchTime.now() < lastSample + 1 { return }
        lastSample = .now()
        let before = paths.current
        let sampledAt = TunnelState.now
        let status = try? manager.client?.status(timeout: 0.8)
        if !manager.running || manager.status == .disconnecting ||
            state.waitingForEnd(of: active, sample: status) {
            try? session.lifecycle.current(ticket) { publish(.checking, sample: nil) }
            return
        }
        if status?.owner == .stealth, active.owner == .stealth {
            refreshStealthEntries(ticket: ticket)
        }
        if let status, active.follow(status) {
            pendingStealthRefresh = active.owner == .stealth ? DispatchTime.now() : nil
            state.active = active
            try? active.persist(in: store)
        }
        // Whatever the protocol: the memory of Automatic is also about the
        // network a tunnel chosen by the user has left.
        if let status { routes.countNetworks(status) }
        if let status, active.owner == status.owner, active.owner.isWireGuardFamily {
            // A manual session may clear a blockage, but never add one.
            routes.follow(status, accountId: active.accountId, deviceId: active.deviceId,
                          locationId: active.locationId, before: before, after: paths.current,
                          automatic: active.automatic == true)
        }
        guard let observation = observe(status, owner: active.owner) else {
            // Never adopt a stale marker, an unproven engine, or a standby
            // provider as a connected tunnel after an application restart.
            do {
                try stop(interrupt: true)
                if !initial { publish("error", "tunnel_disconnected", owner: active.owner) }
            } catch { /* stop already published the failure */ }
            return
        }
        try? session.lifecycle.current(ticket) {
            publish(observation, sample: status, sampledAt: sampledAt)
        }
    }

    /// The provider has stopped irrespective of storage availability. The
    /// notice, however, must wait for durable consumption, also across launches.
    private func consumeEnd(_ ended: DeferredTunnelEnd, visible: Bool) {
        let consumed = clearActive()
        guard state.termination == nil else { return }
        try? session.lifecycle.current(ended.ticket) {
            guard consumed else {
                deferredEnd = ended
                retryUnseenEnd = true
                if visible { publish("idle") }
                scheduleCheck()
                return
            }
            let end = ended.outcome
            if visible || end.message != nil {
                publish(end.status, end.message, owner: end.status == "error" ? ended.record.owner : nil)
            }
        }
    }

    /// The provider of a saved record, or of an interrupted connection, ended
    /// while this process was not running. Tell its failure once; a stop from
    /// Settings, or a confirmed stop the app's termination interrupted, stays
    /// idle.
    private func reportUnseenEnd() {
        retryUnseenEnd = false
        let ticket = session.lifecycle.ticket()
        guard state.termination == nil, session.lifecycle.isCurrent(ticket) else {
            deferredEnd = nil
            return
        }
        do {
            guard let record = try ActiveTunnel.read(from: store) ?? ActiveTunnel.readPending(from: store)
            else { deferredEnd = nil; return }
            let bound = try accountStillBound(record)
            let ended: DeferredTunnelEnd
            if let deferredEnd, deferredEnd.matches(record, ticket: ticket) {
                ended = deferredEnd
            } else {
                let cause = manager.lastDisconnectCause()
                let end = TunnelState.unseenEnd(authorized: manager.authorized, cause: cause) {
                    Self.failure($0, owner: record.owner).code
                }
                ended = DeferredTunnelEnd(ticket: ticket, record: record, outcome: end)
            }
            try session.lifecycle.current(ticket) {
                guard !manager.running else {
                    retryUnseenEnd = true
                    scheduleCheck()
                    return
                }
                guard bound else { clearActive(); return }
                consumeEnd(ended, visible: false)
            }
        } catch let error as BridgeError where error.code == "secure_storage_corrupt" {
            clearActive()
        } catch {
            retryUnseenEnd = true
            scheduleCheck()
        }
    }

    /// The app was suspended or terminated between connect and its proof,
    /// while the extension carried on with the connection. Adopt that
    /// provider only from this installation's own marker, for the account and
    /// device still bound here, on the extension's report that this attempt
    /// completed its connect, even while its peer recovers. While the
    /// attempt may still complete, or the extension has not answered, wait
    /// and show that attempt; anything else is stopped as before. An adopted
    /// OpenVPN tunnel retires the last WireGuard profile as its proof would;
    /// the old identity generation waits for the next proof.
    private func adoptPending(ticket: UInt64) throws -> ActiveTunnel? {
        guard let marker = try ActiveTunnel.readPending(from: store) else { return nil }
        guard try accountStillBound(marker) else { return nil }
        let system = manager.status
        let sample = try? manager.client?.status(timeout: 1.5)
        if !manager.running || manager.status == .disconnecting ||
            state.waitingForEnd(of: marker, sample: sample) {
            throw PendingTunnelUnsettled(marker: marker)
        }
        switch marker.adoption(by: sample, systemConnected: system == .connected,
                               systemSettling: system == .connecting || system == .reasserting) {
        case .adopt(let record):
            return try session.lifecycle.current(ticket) {
                do {
                    try record.persist(in: store)
                } catch let error as BridgeError where error.code == "secure_storage_write_failed"
                    || error.code == "secure_storage_read_failed" {
                    // This attempt is still bound and its marker survived
                    // the failed transaction. Keep Cancel available.
                    throw PendingTunnelUnsettled(marker: marker)
                }
                if record.owner == .openvpn { try? store.remove(StoreKeys.quickTileProfile) }
                return record
            }
        case .wait:
            throw PendingTunnelUnsettled(marker: marker)
        case .reject:
            return nil
        }
    }

    private func accountStillBound(_ record: ActiveTunnel) throws -> Bool {
        try store.snapshot { transaction in
            try transaction.checkRestoration()
            return record.bound(activeUser: transaction.read(StoreKeys.activeUser),
                                device: transaction.read(StoreKeys.currentDevice(record.accountId)))
        }
    }

    func observe(_ sample: TunnelSessionStatus?, owner: TunnelOwner) -> TunnelObservation? {
        TunnelObservation(sample, owner: owner, systemConnected: manager.status == .connected,
                          online: paths.current.online)
    }

    func publish(_ observation: TunnelObservation, sample: TunnelSessionStatus?, sampledAt: Int? = nil) {
        state.sampledAt = sampledAt
        state.statistics = sample
        if observation == .connected { publish("connected") }
        else { publish("connecting", observation.rawValue) }
    }
}

/// Not a BridgeError: refresh shows the marker's attempt and waits for the
/// next observation without stopping.
private struct PendingTunnelUnsettled: Error {
    let marker: ActiveTunnel
}
