// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Confined to PacketTunnelProvider.workQueue. Roaming leaves a direct
/// engine intact and waits for new inbound traffic or a new handshake; when
/// none comes (WireGuardRecoveryWindow), Automatic moves on to the next stage
/// the application handed over. Stealth can also rebuild its relay and peer
/// on the existing utun. A tunnel frozen right after its proof gives way at
/// once: Stealth to its next entry, Automatic to the next stage. The provider
/// holds both default routes throughout all recovery attempts.
final class WireGuardRecovery {
    private static let backoff: [UInt64] = [5_000, 10_000, 20_000, 40_000, 60_000]
    /// Longest pause once Automatic left a direct protocol: its engine would
    /// have come back by itself with the network.
    private static let leavingPause: UInt64 = 20_000
    private var owner = TunnelOwner.none
    private var replay: StealthReplay?
    // A physical move can reach the work queue between prepare and connect,
    // when the app has chosen the next direct stage but no plan is sealed yet.
    private var movedInStandby = false
    private var generation: UInt64 = 0
    private var nextAttempt: UInt64 = 0
    private var candidate = StealthReplay.Cursor.first
    private var rounds = 0
    /// Attempts failed since the rotation started or its last full turn.
    private var failures = 0
    /// Tunnels frozen in a row since the last connect or change of network.
    private var freezes = 0
    /// Automatic is leaving a direct protocol.
    private var leaving = false
    /// The protocol left froze although its handshake had passed, right after
    /// the connection or a recovery: it is blocked here if another one
    /// connects. One left without any answer, not even a handshake, may have
    /// met a short outage and blocks nothing. A full turn of failures clears
    /// it: the network or the server was down.
    private var suspect = false
    /// Network of the rotation in progress.
    private var network: PathObserver.State?
    /// Wait of a direct protocol before Automatic leaves it.
    private var window: WireGuardRecoveryWindow?
    /// The handshakes still pass on a frozen path: only data ends its recovery.
    private var frozenGeneration: UInt64?
    private var needsData: Bool { frozenGeneration != nil }
    private var probe: WireGuardProbe?
    private var baseline: JSONValue?

    func reset(_ provider: PacketTunnelProvider) {
        finishObservation(provider)
        owner = .none
        replay = nil
        movedInStandby = false
        freezes = 0
        provider.forgetAutomaticMoves()
    }

    private func finishObservation(_ provider: PacketTunnelProvider) {
        generation &+= 1
        probe?.stop()
        probe = nil
        baseline = nil
        candidate = .first
        window = nil
        leaving = false
        suspect = false
        frozenGeneration = nil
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
        let moved = movedInStandby
        reset(provider)
        guard reply.ok, !provider.isStopping, provider.currentPhase == .tunnel,
              provider.currentOwner.isWireGuardFamily else { return }
        let plan = moved ? request.afterRoaming() ?? request : request
        keep(plan, provider: provider)
    }

    /// The engine in use, and what can follow it.
    private func keep(_ request: TunnelRequest, provider: PacketTunnelProvider) {
        owner = provider.currentOwner
        let reusable = owner == .stealth || !request.automaticStages.isEmpty || request.hasRoamingStage
        replay = reusable ? StealthReplay(request) : nil
    }

    /// Only a physical move invalidates the exclusions of the first plan.
    /// A failed wake check also calls pathChanged, even on the same network.
    func networkChanged() {
        if owner == .none { movedInStandby = true }
        replay?.networkChanged()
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
                // Continue after the same entry if the new list kept it.
                rounds = 0
                failures = 0
                nextAttempt = MonotonicClock.nowMs() + 1_000
                provider.setRecovery(owner: owner)
            }
            return .success(request.id, .bool(true))
        } catch {
            return .failure(request.id, (error as? TunnelError) ?? TunnelError("invalid_configuration"))
        }
    }

    /// Another network, or one that has to be proven again: Stealth starts
    /// from its first entry, Automatic from the direct protocol it had left.
    func pathChanged(_ provider: PacketTunnelProvider) {
        restart(provider, silent: false)
    }

    /// The server stopped answering on the same network (WireGuardPeerHealth):
    /// Stealth goes on to the entry after the one in use.
    func silent(_ provider: PacketTunnelProvider) {
        guard !provider.isRecovering else { return }
        restart(provider, silent: true)
    }

    private func restart(_ provider: PacketTunnelProvider, silent: Bool) {
        guard !provider.isStopping, owner.isWireGuardFamily else { return }
        generation &+= 1
        probe?.stop()
        provider.setRecovery(owner: owner)
        let now = MonotonicClock.nowMs()
        let path = provider.pathObserver.current
        let running = provider.currentPhase == .tunnel
        if running || network?.sameAttachment(as: path) != true {
            candidate = silent ? .afterCurrent : .first
            rounds = 0
            failures = 0
            freezes = 0
            suspect = false
            // A direct engine still up gets its chance first.
            if running { leaving = false }
            frozenGeneration = nil
            nextAttempt = now + 5_000
            // One already left has no engine to come back by itself: it is
            // tried first, at once, before the stages that follow it.
            if leaving {
                candidate = .last
                nextAttempt = now
            }
        } else {
            // A wake between two attempts: the rotation goes on, sooner.
            nextAttempt = min(nextAttempt, now + 5_000)
        }
        network = path
        window = WireGuardRecoveryWindow(nowMs: now)
        baseline = provider.wireGuard.trafficStatistics()
        probe = provider.wireGuard.recoveryProbe()
        schedule(provider)
    }

    /// The tunnel fell silent right after its proof (WireGuardInitialWatch).
    /// The next attempt starts at once, then waits longer after each full
    /// turn of frozen ones. A direct protocol with nothing to follow it, as
    /// one chosen by the user, is only observed until the server answers.
    func frozen(_ provider: PacketTunnelProvider, generation engine: UInt64, received: UInt64,
                path: PathObserver.State) {
        guard !provider.isStopping, !provider.isRecovering, owner.isWireGuardFamily else { return }
        // The verdict was queued. A single data message since that sample
        // suffices, even if a concurrent status read already saw it.
        frozenGeneration = engine
        network = path
        baseline = .object(["receivedMessages": .int(Int64(clamping: received))])
        if resumed(provider, counters: provider.wireGuard.trafficStatistics()) { return }
        let next = replay?.following(ipv6: path.supportsIPv6) ?? (index: 0, count: 0)
        leaving = owner != .stealth && next.count > 1
        suspect = leaving
        freezes += 1
        let turns = next.count > 0 ? freezes / next.count : 0
        generation &+= 1
        probe?.stop()
        provider.setRecovery(owner: owner)
        candidate = .afterCurrent
        rounds = turns
        failures = 0
        nextAttempt = MonotonicClock.nowMs() + pause(turns)
        window = nil
        probe = provider.wireGuard.recoveryProbe()
        schedule(provider)
    }

    /// The server left the packets of a direct protocol unanswered: Automatic
    /// goes on to the next stage. Nothing follows a protocol the user chose.
    private func leaveIfUnanswered(_ counters: JSONValue, ipv6: Bool) {
        guard owner != .stealth, !leaving, let sent = counters["sentPackets"]?.intValue,
              window?.expired(sent: sent, nowMs: MonotonicClock.nowMs()) == true,
              let next = replay?.following(ipv6: ipv6), next.count > 1 else { return }
        leaving = true
        candidate = .afterCurrent
        nextAttempt = 0
    }

    private func pause(_ rounds: Int) -> UInt64 {
        guard rounds > 0 else { return 0 }
        let delay = Self.backoff[min(rounds - 1, Self.backoff.count - 1)]
        return leaving ? min(delay, Self.leavingPause) : delay
    }

    private func schedule(_ provider: PacketTunnelProvider) {
        let epoch = generation
        provider.workQueue.asyncAfter(deadline: .now() + 1) { [weak self, weak provider] in
            guard let self = self, let provider = provider,
                  self.generation == epoch, !provider.isStopping else { return }
            self.observe(provider)
        }
    }

    private func resumed(_ provider: PacketTunnelProvider, counters: JSONValue) -> Bool {
        let received = needsData ? "receivedMessages" : "received"
        if let rx = counters[received]?.intValue {
            if let previous = baseline?[received]?.intValue {
                let latest = counters["latestHandshake"]?.intValue ?? 0
                let before = baseline?["latestHandshake"]?.intValue ?? 0
                let renewed = latest > before && latest <= Int64(Date().timeIntervalSince1970 * 1_000) + 1_000
                if rx > previous || (renewed && !needsData) {
                    if needsData {
                        freezes = 0
                        provider.unblockOwner(owner)
                    }
                    provider.updatePeerHealth(true)
                    finishObservation(provider)
                    // A handshake proves no data: watch for a freeze again.
                    provider.wireGuard.watchTrafficAgain()
                    return true
                }
            } else {
                baseline = counters
            }
        }
        return false
    }

    private func observationIsCurrent(_ provider: PacketTunnelProvider, path: PathObserver.State) -> Bool {
        // A physical move queues its own restart, including between two
        // failed attempts when the original engine is no longer running.
        guard network?.sameAttachment(as: path) == true else { return false }
        guard let engine = frozenGeneration else { return true }
        guard provider.wireGuard.isRunning(generation: engine) else {
            finishObservation(provider)
            return false
        }
        return true
    }

    private func observe(_ provider: PacketTunnelProvider) {
        let path = provider.pathObserver.current
        // The next satisfied path notification restarts the observation.
        guard path.satisfied, observationIsCurrent(provider, path: path) else { return }
        let counters = provider.wireGuard.trafficStatistics()
        if resumed(provider, counters: counters) { return }
        leaveIfUnanswered(counters, ipv6: path.supportsIPv6)
        probe?.tick()
        if (owner == .stealth || leaving) && MonotonicClock.nowMs() >= nextAttempt {
            retry(provider)
        } else {
            schedule(provider)
        }
    }

    private func retry(_ provider: PacketTunnelProvider) {
        let path = provider.pathObserver.current
        guard path.satisfied else { return }
        guard let attempt = replay?.request(at: candidate, ipv6: path.supportsIPv6) else {
            // Only a missing access is worth a notice: the user has to act.
            provider.setRecovery(owner: owner, stalled: true)
            nextAttempt = MonotonicClock.nowMs() + 60_000
            schedule(provider)
            return
        }
        probe?.stop()
        probe = nil
        let started = MonotonicClock.nowMs()
        // Selection and the probe take time. Recheck before replacing the
        // live engine. An unavailable sample is not evidence of silence.
        let latest = needsData ? provider.wireGuard.trafficStatistics() : nil
        guard !provider.isStopping, observationIsCurrent(provider, path: path) else { return }
        guard provider.pathObserver.current == path else {
            // A change of IPv6 support alone does not queue a restart.
            schedule(provider)
            return
        }
        if let latest {
            if resumed(provider, counters: latest) { return }
            guard latest["receivedMessages"]?.intValue != nil else {
                schedule(provider)
                return
            }
        }
        let reply = provider.route(attempt.request)
        guard !provider.isStopping else { return }
        if reply.ok && provider.currentPhase == .tunnel {
            if provider.currentOwner != owner {
                provider.replaceOwner(owner)
                // The same network lets another protocol through.
                if suspect && provider.pathObserver.current.sameAttachment(as: path) { provider.blockOwner(owner) }
            }
            keep(attempt.request, provider: provider)
            finishObservation(provider)
            return
        }
        if reply.error?.code == "connection_cancelled" { return }
        // A failed attempt can leave no engine. Keep rotating from standby.
        if provider.currentPhase != .tunnel { frozenGeneration = nil }
        candidate = .following(attempt.request)
        failures += 1
        if failures >= attempt.count {
            failures = 0
            rounds += 1
            suspect = false
        }
        nextAttempt = started + 8_000 + pause(rounds)
        provider.setRecovery(owner: owner)
        schedule(provider)
    }
}
