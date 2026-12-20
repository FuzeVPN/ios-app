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
        guard manager.running else {
            if let active = state.active {
                let reason = manager.lastDisconnectError()
                clearActive()
                if state.termination == nil {
                    let failure = reason.map { Self.failure($0, owner: active.owner).code }
                    let message = manager.authorized ? failure ?? "tunnel_disconnected" : "tun_permission_revoked"
                    publish("error", message, owner: active.owner)
                }
            } else if (initial || reload), (try? store.read(StoreKeys.activeTunnel)) != nil {
                // App termination can interrupt the last confirmed stop.
                try? store.remove(StoreKeys.activeTunnel)
            }
            return
        }
        scheduleCheck()
        let ticket = session.lifecycle.ticket()
        guard session.lifecycle.isCurrent(ticket) else { return }
        if state.active == nil {
            // Recover only an association saved after proof. If the protected
            // file is temporarily inaccessible, wait for the next observation.
            do {
                guard let record = try ActiveTunnel.read(from: store),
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
        guard let status = try? manager.client?.status(timeout: 0.8) else {
            showRecovery(owner: active.owner, held: nil)
            return
        }
        if status.owner == .stealth, active.owner == .stealth {
            refreshStealthEntries(ticket: ticket)
        }
        if status.recovering == true, status.owner == active.owner {
            // The extension holds standby routes while it restarts a relay
            // or rotates to another candidate on the same connection.
            if status.stealthRecoveryStalled == true, active.owner == .stealth {
                publish("connecting", "stealth_recovery_stalled")
            } else {
                showRecovery(owner: active.owner, held: true)
            }
            return
        }
        if active.automatic == true, active.owner == .stealth, status.owner == .wireguard,
           status.engineRunning, status.phase == .tunnel {
            active.owner = .wireguard
            active.stealthEndpoint = nil
            pendingStealthRefresh = nil
            state.active = active
            try? active.persist(in: store)
        }
        guard status.owner == active.owner, status.phase == .tunnel, status.engineRunning else {
            // Never adopt a stale marker, an unproven engine, or a standby
            // provider as a connected tunnel after an application restart.
            do {
                try stop(interrupt: true)
                if !initial { publish("error", "tunnel_disconnected", owner: active.owner) }
            } catch { /* stop already published the failure */ }
            return
        }
        try? session.lifecycle.current(ticket) {
            state.statistics = status
            if manager.status == .reasserting || status.peerHealthy == false || paths.current.online == false {
                showRecovery(owner: active.owner, held: true)
            } else {
                publish("connected")
            }
        }
    }

    private func accountStillBound(_ record: ActiveTunnel) throws -> Bool {
        try store.snapshot { transaction in
            transaction.read(StoreKeys.activeUser) == record.accountId &&
                transaction.read(StoreKeys.currentDevice(record.accountId)) == record.deviceId
        }
    }

    private func showRecovery(owner: TunnelOwner, held: Bool?) {
        if owner == .openvpn {
            state.interfaceHeld = held
            publish("connecting", "openvpn_reconnecting")
        } else if paths.current.online == false {
            publish("connecting", "wireguard_waiting_network")
        } else {
            publish("connecting", "wireguard_recovering")
        }
    }
}
