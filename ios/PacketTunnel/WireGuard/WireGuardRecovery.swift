// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Confined to PacketTunnelProvider.workQueue. Roaming leaves a direct
/// engine intact and waits for new inbound traffic or a new handshake.
/// Stealth can also rebuild its relay and peer on the existing utun. A
/// tunnel frozen right after its proof gives way at once: Stealth to its next
/// entry, Automatic to the next stage the application handed over. The
/// provider holds both default routes throughout all recovery attempts.
final class WireGuardRecovery {
    private static let backoff: [UInt64] = [5_000, 10_000, 20_000, 40_000, 60_000]
    private var owner = TunnelOwner.none
    private var replay: StealthReplay?
    private var generation: UInt64 = 0
    private var nextAttempt: UInt64 = 0
    private var candidate = 0
    private var rounds = 0
    /// Tunnels frozen in a row since the last connect or change of network.
    private var freezes = 0
    /// Automatic is leaving a direct protocol.
    private var leaving = false
    /// The handshakes still pass on a frozen path: only data ends its recovery.
    private var needsData = false
    private var probe: WireGuardProbe?
    private var baseline: JSONValue?

    func reset(_ provider: PacketTunnelProvider) {
        finishObservation(provider)
        owner = .none
        replay = nil
        freezes = 0
        provider.forgetAutomaticMoves()
    }

    private func finishObservation(_ provider: PacketTunnelProvider) {
        generation &+= 1
        probe?.stop()
        probe = nil
        baseline = nil
        leaving = false
        needsData = false
        provider.setRecovery(owner: nil)
    }

    /// Only external requests can replace or discard a proven configuration.
    func finished(_ request: TunnelRequest, reply: TunnelReply, provider: PacketTunnelProvider) {
        let method = request.method
        if method.hasSuffix(".disconnect") || method.hasSuffix(".suspendForMigration") ||
            method == TunnelMethod.sessionStandby {
            reset(provider)
            return
        }
        guard PacketTunnelProvider.cancellableMethods.contains(method) else { return }
        if !reply.ok && provider.currentPhase == .tunnel { return }
        reset(provider)
        guard reply.ok, !provider.isStopping, provider.currentPhase == .tunnel,
              provider.currentOwner.isWireGuardFamily else { return }
        keep(request, provider: provider)
    }

    /// The engine in use, and what can follow it.
    private func keep(_ request: TunnelRequest, provider: PacketTunnelProvider) {
        owner = provider.currentOwner
        replay = owner == .stealth || !request.automaticStages.isEmpty ? StealthReplay(request) : nil
    }

    func update(_ request: TunnelRequest, provider: PacketTunnelProvider) -> TunnelReply {
        do {
            guard owner == .stealth, let previous = replay,
                  let result = try previous.replacingEntries(request) else {
                return .success(request.id, .bool(false))
            }
            guard result.changed else { return .success(request.id, .bool(true)) }
            replay = result.plan
            if baseline != nil {
                candidate = 0
                rounds = 0
                nextAttempt = MonotonicClock.nowMs() + 1_000
                provider.setRecovery(owner: owner)
            }
            return .success(request.id, .bool(true))
        } catch {
            return .failure(request.id, (error as? TunnelError) ?? TunnelError("invalid_configuration"))
        }
    }

    func pathChanged(_ provider: PacketTunnelProvider) {
        guard !provider.isStopping, owner.isWireGuardFamily else { return }
        generation &+= 1
        probe?.stop()
        provider.setRecovery(owner: owner)
        candidate = 0
        rounds = 0
        freezes = 0
        // A direct engine still up gets its chance on the new network.
        if provider.currentPhase == .tunnel { leaving = false }
        needsData = false
        provider.forgetBlockedOwners()
        nextAttempt = MonotonicClock.nowMs() + 5_000
        baseline = provider.wireGuard.trafficStatistics()
        probe = provider.wireGuard.recoveryProbe()
        schedule(provider)
    }

    /// The tunnel fell silent right after its proof (WireGuardInitialWatch).
    /// The next attempt starts at once, then waits longer after each full
    /// turn of frozen ones. A direct protocol with nothing to follow it, as
    /// one chosen by the user, is only observed until the server answers.
    func frozen(_ provider: PacketTunnelProvider) {
        guard !provider.isStopping, !provider.isRecovering, owner.isWireGuardFamily else { return }
        let next = replay?.following(ipv6: provider.pathObserver.current.supportsIPv6) ?? (index: 0, count: 0)
        if owner != .stealth { provider.blockOwner(owner) }
        leaving = owner != .stealth && next.count > 1
        needsData = true
        freezes += 1
        let turns = next.count > 0 ? freezes / next.count : 0
        generation &+= 1
        probe?.stop()
        provider.setRecovery(owner: owner, stalled: turns > 0)
        candidate = next.index
        rounds = turns
        nextAttempt = MonotonicClock.nowMs() + Self.pause(turns)
        baseline = provider.wireGuard.trafficStatistics()
        probe = provider.wireGuard.recoveryProbe()
        schedule(provider)
    }

    private static func pause(_ rounds: Int) -> UInt64 {
        rounds == 0 ? 0 : backoff[min(rounds - 1, backoff.count - 1)]
    }

    private func schedule(_ provider: PacketTunnelProvider) {
        let epoch = generation
        provider.workQueue.asyncAfter(deadline: .now() + 1) { [weak self, weak provider] in
            guard let self = self, let provider = provider,
                  self.generation == epoch, !provider.isStopping else { return }
            self.observe(provider)
        }
    }

    private func observe(_ provider: PacketTunnelProvider) {
        let path = provider.pathObserver.current
        // The next satisfied path notification restarts the observation.
        guard path.satisfied else { return }
        let counters = provider.wireGuard.trafficStatistics()
        let received = needsData ? "receivedMessages" : "received"
        if let rx = counters[received]?.intValue {
            if let previous = baseline?[received]?.intValue {
                let latest = counters["latestHandshake"]?.intValue ?? 0
                let before = baseline?["latestHandshake"]?.intValue ?? 0
                let renewed = latest > before && latest <= Int64(Date().timeIntervalSince1970 * 1_000) + 1_000
                if rx > previous || (renewed && !needsData) {
                    if needsData { provider.unblockOwner(owner) }
                    provider.updatePeerHealth(true)
                    finishObservation(provider)
                    return
                }
            } else {
                baseline = counters
            }
        }
        probe?.tick()
        if (owner == .stealth || leaving) && MonotonicClock.nowMs() >= nextAttempt {
            retry(provider, ipv6: path.supportsIPv6)
        } else {
            schedule(provider)
        }
    }

    private func retry(_ provider: PacketTunnelProvider, ipv6: Bool) {
        guard let attempt = replay?.request(index: candidate, ipv6: ipv6) else {
            provider.setRecovery(owner: owner, stalled: true)
            nextAttempt = MonotonicClock.nowMs() + 60_000
            schedule(provider)
            return
        }
        probe?.stop()
        probe = nil
        let started = MonotonicClock.nowMs()
        let reply = provider.route(attempt.request)
        guard !provider.isStopping else { return }
        if reply.ok && provider.currentPhase == .tunnel {
            if provider.currentOwner != owner { provider.replaceOwner(owner) }
            keep(attempt.request, provider: provider)
            finishObservation(provider)
            return
        }
        if reply.error?.code == "connection_cancelled" { return }
        candidate = (candidate + 1) % attempt.count
        if candidate == 0 { rounds += 1 }
        nextAttempt = started + 8_000 + Self.pause(rounds)
        provider.setRecovery(owner: owner, stalled: rounds > 0)
        schedule(provider)
    }
}
