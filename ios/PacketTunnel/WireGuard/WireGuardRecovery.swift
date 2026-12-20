// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Confined to PacketTunnelProvider.workQueue. Roaming leaves a direct
/// engine intact and waits for new inbound traffic or a new handshake.
/// Stealth can also rebuild its relay and peer on the existing utun. The
/// provider holds both default routes throughout all recovery attempts.
final class WireGuardRecovery {
    private static let backoff: [UInt64] = [5_000, 10_000, 20_000, 40_000, 60_000]
    private var owner = TunnelOwner.none
    private var replay: StealthReplay?
    private var generation: UInt64 = 0
    private var nextAttempt: UInt64 = 0
    private var candidate = 0
    private var rounds = 0
    private var probe: WireGuardProbe?
    private var baseline: JSONValue?

    func reset(_ provider: PacketTunnelProvider) {
        finishObservation(provider)
        owner = .none
        replay = nil
    }

    private func finishObservation(_ provider: PacketTunnelProvider) {
        generation &+= 1
        probe?.stop()
        probe = nil
        baseline = nil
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
        owner = provider.currentOwner
        if owner == .stealth { replay = StealthReplay(request) }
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
        nextAttempt = MonotonicClock.nowMs() + 5_000
        baseline = provider.wireGuard.trafficStatistics()
        probe = provider.wireGuard.recoveryProbe()
        schedule(provider)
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
        if let rx = counters["received"]?.intValue {
            if let previous = baseline?["received"]?.intValue {
                let latest = counters["latestHandshake"]?.intValue ?? 0
                let before = baseline?["latestHandshake"]?.intValue ?? 0
                if rx > previous || (latest > before && latest <= Int64(Date().timeIntervalSince1970 * 1_000) + 1_000) {
                    provider.updatePeerHealth(true)
                    finishObservation(provider)
                    return
                }
            } else {
                baseline = counters
            }
        }
        probe?.tick()
        if owner == .stealth && MonotonicClock.nowMs() >= nextAttempt {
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
            owner = provider.currentOwner
            if owner != .stealth { replay = nil }
            finishObservation(provider)
            return
        }
        if reply.error?.code == "connection_cancelled" { return }
        candidate = (candidate + 1) % attempt.count
        if candidate == 0 { rounds += 1 }
        let pause = rounds == 0 ? 0 : Self.backoff[min(rounds - 1, Self.backoff.count - 1)]
        nextAttempt = started + 8_000 + pause
        provider.setRecovery(owner: owner, stalled: rounds > 0)
        schedule(provider)
    }
}
