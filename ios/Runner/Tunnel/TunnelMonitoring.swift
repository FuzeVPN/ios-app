import Foundation
import NetworkExtension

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
        let initial = !manager.loaded
        if initial || reload {
            do {
                try manager.load()
            } catch {
                if !manager.loaded { scheduleCheck() }
                return
            }
            if state.termination == nil, session.lifecycle.isCurrent(session.lifecycle.ticket()) {
                let marker = try? openvpn.revocation()
                if marker != nil || state.revocation != nil {
                    state.revocation = marker
                    publish(state.status, state.message, owner: state.owner)
                }
            }
        }
        if !(initial || reload), !manager.running, state.active != nil {
            // A status change alone does not reload: another app's VPN may
            // have disabled this configuration in the meantime.
            try? manager.load()
        }
        guard manager.running else {
            if let active = state.active {
                let cause = manager.lastDisconnectCause()
                clearActive()
                if state.termination == nil {
                    // A stop from Settings, or the late end of a timed-out
                    // stop, leaves no provider error and ends idle.
                    let end = TunnelState.unrequestedEnd(authorized: manager.authorized, cause: cause) {
                        Self.failure($0, owner: active.owner).code
                    }
                    publish(end.status, end.message, owner: end.message == nil ? nil : active.owner)
                }
            } else if (initial || reload), (try? store.read(StoreKeys.activeTunnel)) != nil {
                // App termination can interrupt the last confirmed stop.
                try? store.remove(StoreKeys.activeTunnel)
                ActiveTunnel.clearPending(in: store)
            } else if (initial || reload), (try? store.read(StoreKeys.pendingTunnel)) != nil {
                // The interrupted connection ended without this process.
                ActiveTunnel.clearPending(in: store)
            }
            return
        }
        scheduleCheck()
        let ticket = session.lifecycle.ticket()
        guard session.lifecycle.isCurrent(ticket) else { return }
        if state.active == nil {
            // Recover only an association saved after proof. If the protected
            // file is temporarily inaccessible, or an interrupted connection
            // is still settling, wait for the next observation.
            do {
                guard let record = try ActiveTunnel.read(from: store) ?? adoptPending(ticket: ticket),
                      try accountStillBound(record) else {
                    try stop(interrupt: true)
                    return
                }
                state.active = record
                if record.owner == .stealth { pendingStealthRefresh = .now() }
            } catch let error as BridgeError {
                if error.code == "secure_storage_corrupt" { try? stop(interrupt: true) }
                return
            } catch { return }
        }
        guard var active = state.active else { return }
        if state.status == "error", state.message?.contains("stop_") == true {
            // A stop timeout leaves the marker in place for the next stop.
            return
        }
        if manager.status == .disconnecting {
            if state.status != "disconnecting" { publish("disconnecting") }
            return
        }
        guard manager.status == .connected || manager.status == .reasserting else { return }
        if reload, active.owner == .stealth { pendingStealthRefresh = .now() }
        if let lastSample, DispatchTime.now() < lastSample + 1 { return }
        lastSample = .now()
        let status = try? manager.client?.status(timeout: 0.8)
        if status?.owner == .stealth, active.owner == .stealth {
            refreshStealthEntries(ticket: ticket)
        }
        if let status, active.automatic == true, active.owner == .stealth, status.owner == .wireguard,
           status.engineRunning, status.phase == .tunnel {
            active.owner = .wireguard
            active.stealthEndpoint = nil
            pendingStealthRefresh = nil
            state.active = active
            try? active.persist(in: store)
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
            publish(observation, sample: status)
        }
    }

    /// The app was suspended or terminated between connect and its proof,
    /// while the extension carried on with the connection. Adopt that
    /// provider only from this installation's own marker, for the account and
    /// device still bound here, on the extension's proof of a working tunnel.
    /// While the attempt may still complete, wait; anything else is stopped
    /// as before. An adopted OpenVPN tunnel retires the last WireGuard
    /// profile as its proof would; the old identity generation waits for the
    /// next proof.
    private func adoptPending(ticket: UInt64) throws -> ActiveTunnel? {
        guard let marker = try ActiveTunnel.readPending(from: store) else { return nil }
        let bound = try store.snapshot { transaction in
            marker.bound(activeUser: transaction.read(StoreKeys.activeUser),
                         device: transaction.read(StoreKeys.currentDevice(marker.accountId)))
        }
        guard bound else { return nil }
        let system = manager.status
        let sample = try? manager.client?.status(timeout: 1.5)
        switch marker.adoption(by: sample, systemConnected: system == .connected,
                               systemSettling: system == .connecting || system == .reasserting) {
        case .adopt(let record):
            return try session.lifecycle.current(ticket) {
                try record.persist(in: store)
                ActiveTunnel.clearPending(in: store)
                if record.owner == .openvpn { try? store.remove(StoreKeys.quickTileProfile) }
                return record
            }
        case .wait:
            throw PendingTunnelUnsettled()
        case .reject:
            return nil
        }
    }

    private func accountStillBound(_ record: ActiveTunnel) throws -> Bool {
        try store.snapshot { transaction in
            transaction.read(StoreKeys.activeUser) == record.accountId &&
                transaction.read(StoreKeys.currentDevice(record.accountId)) == record.deviceId
        }
    }

    func observe(_ sample: TunnelSessionStatus?, owner: TunnelOwner) -> TunnelObservation? {
        TunnelObservation(sample, owner: owner, systemConnected: manager.status == .connected,
                          online: paths.current.online)
    }

    func publish(_ observation: TunnelObservation, sample: TunnelSessionStatus?) {
        state.statistics = sample
        if observation == .connected { publish("connected") }
        else { publish("connecting", observation.rawValue) }
    }
}

/// Not a BridgeError: refresh waits for the next observation without stopping.
private struct PendingTunnelUnsettled: Error {}
