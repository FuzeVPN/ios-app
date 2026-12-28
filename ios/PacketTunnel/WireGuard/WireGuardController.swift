// SPDX-License-Identifier: MPL-2.0
//
// WireGuard-family engine controller: every `wireguard.*` provider method
// of wireguard-channel spec 14.5 that has a provider part. Plain WireGuard,
// Stealth (WireGuard behind the in-process Xray relay) and AmneziaWG all run
// in the Go engine on the provider's utun. The connect state machines live
// in WireGuardConnect.swift.
//
// Threading: requests arrive on the provider's serial work queue (connect,
// reconnect, disconnect, suspend, identity notifications) or on its
// concurrent status queue (trafficStatistics). Engine handles and runtime
// state are guarded by `lock`; a generation counter makes every runtime
// observation that raced with a stop harmless.

import Foundation
import os
import NetworkExtension

/// Provider services the controller relies on.
struct WireGuardServices {
    let trace: LocalTrace
    let resolver: DirectResolver
    let domainRoutes: SplitDomainRoutes
    let options: SessionOptionsStore
    let cancellation: ConnectCancellation
    let sessionOwner: () -> TunnelOwner
    let sessionPhase: () -> TunnelPhase
    /// Whether the OpenVPN engine runs.
    let isOpenVpnRunning: () -> Bool
    /// Stops the OpenVPN engine, keeping the session; returns once stopped.
    let stopOpenVpn: () -> Bool
    /// The provider's physical path (PathObserver.current).
    let currentPath: () -> PathObserver.State
    /// Restarts the provider's recovery observation (non-blocking).
    let recoverPath: () -> Void
    /// Whether a recovery observation is in progress (WireGuardRecovery).
    let isRecovering: () -> Bool
    /// The engine generation, received data count and attachment at the
    /// freeze verdict. Any of them may have changed by the time it runs.
    let recoverFrozen: (UInt64, UInt64, PathObserver.State) -> Void
    /// The data of this protocol passes on the current network.
    let unblockOwner: (TunnelOwner) -> Void
}

extension WireGuardPeerStats {
    init(_ status: EngineStatus) {
        self.init(tx: status.txBytes, rx: status.rxBytes, handshake: status.handshake,
                  sentPackets: status.txDataPackets, stoppedCode: status.stoppedCode)
    }
}

final class WireGuardController: EngineController {
    struct ReconnectCache {
        var configuration: WireGuardConfiguration
        var binding: IdentityBinding
    }

    struct AmneziaWgCache {
        var configuration: AmneziaWgConfiguration
        var binding: IdentityBinding
    }

    static let runtimePeriod: TimeInterval = 1
    static let settingsTimeout: TimeInterval = 20

    let methodPrefix = TunnelMethod.wireguardPrefix
    let concurrentMethods: Set<String> = [TunnelMethod.wireguard("trafficStatistics")]

    unowned let host: TunnelHost
    let services: WireGuardServices

    let lock = NSLock()
    let runtimeQueue = DispatchQueue(label: "com.fuzevpn.ios.tunnel.wireguard.runtime", qos: .utility)

    // Guarded by `lock`.
    var tunnelHandle: Int32 = -1
    var stealthHandle: Int32 = -1
    var activeKind: TunnelOwner = .none
    var activePeer = WireGuardActivePeer()
    var peerHealthy: Bool?
    var lastStatus: EngineStatus?
    var lastStatusAt: UInt64 = 0
    var connectedAt: UInt64 = 0
    var reconnectCount = 0
    var generation: UInt64 = 0
    var diagnosticPhase = "unknown"
    var cleanupState = "not_requested"
    var reconnectCache: ReconnectCache?
    var amneziaWgCache: AmneziaWgCache?
    var runtimeTimer: DispatchSourceTimer?
    var tunnelAddressing: TunnelAddressing?
    /// Path of the engine's last rebind decision (set at its start).
    var pathFilter = PathObserver.RebindFilter()
    /// Answer to the solicitation of a wake on the same attachment.
    var wakeCheck = WireGuardWakeCheck()
    /// First seconds of the engine that just connected, or came back.
    private var initialWatch: WireGuardInitialWatch?
    private var silentHandshakes = WireGuardSilentHandshakes()
    /// Ticked and stopped on `runtimeQueue` only.
    private var initialProbe: WireGuardProbe?

    private lazy var stealthAvailable: Bool = {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "FuzeStealthEngineVersion") as? String,
              !version.isEmpty, let info = FuzeEngine.info() else { return false }
        return info["xray"]?.stringValue == version
    }()

    init(host: TunnelHost, services: WireGuardServices) {
        self.host = host
        self.services = services
    }

    var isStealthAvailable: Bool { stealthAvailable }

    // MARK: EngineController

    var isEngineRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tunnelHandle >= 0 || stealthHandle >= 0
    }

    var isAmneziaWgRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tunnelHandle >= 0 && activeKind == .amneziawg
    }

    func handle(_ request: TunnelRequest, reply: @escaping (TunnelReply) -> Void) {
        let name = String(request.method.dropFirst(methodPrefix.count))
        switch name {
        case "connect", "connectStealth":
            reply(connect(request, stealth: name == "connectStealth"))
        case "connectAmneziaWg":
            reply(connectAmneziaWg(request))
        case "reconnect":
            reply(reconnect(request))
        case "disconnect", "suspendForMigration":
            reply(enterStandby(request, migrating: name == "suspendForMigration"))
        case "trafficStatistics":
            reply(.success(request.id, trafficStatistics()))
        case "resetIdentity", "recreateIdentityForAccount", "prepareIdentityForAccount":
            // The application changed the WireGuard identity: a cached
            // configuration must never reconnect with another key.
            if name != "prepareIdentityForAccount" {
                lock.lock()
                reconnectCache = nil
                lock.unlock()
            }
            reply(.success(request.id))
        case "resetAmneziaWgIdentity":
            if isAmneziaWgRunning {
                reply(.failure(request.id, WireGuardFailure.tunnelActive.error()))
            } else {
                lock.lock()
                amneziaWgCache = nil
                lock.unlock()
                reply(.success(request.id))
            }
        case "prepareConnection", "prepareAmneziaWgConnection":
            // Handled by the provider (protection options and standby).
            reply(.success(request.id))
        default:
            reply(.failure(request.id, TunnelError("invalid_request", details: ["stage": .string("unknown_method")])))
        }
    }

    func stopEngine(completion: @escaping () -> Void) {
        stopEngines()
        services.domainRoutes.clear()
        host.updatePeerHealth(nil)
        completion()
    }

    func systemWillSleep(completion: @escaping () -> Void) {
        // The session survives sleep (disconnectOnSleep is false); the engine
        // rebinds its sockets on wake only when the attachment changed. A
        // window still open would expire with the sleep (continuous clock).
        lock.lock()
        wakeCheck.cancel()
        lock.unlock()
        completion()
    }

    func systemDidWake() {
        pathDidChange(wake: true)
    }

    func defaultPathDidChange() {
        pathDidChange(wake: false)
    }

    /// Rebinds the running engine (FuzeEngine.pathChanged: NAT64 endpoint,
    /// BindUpdate, keepalives) when the physical attachment changed since
    /// its last rebind decision. A rebind closes Stealth's REALITY
    /// connections, so a wake or a minor path update on the same network
    /// keeps them. Such a wake solicits tunnel traffic instead and watches
    /// the counters: a mapping or a connection lost during sleep leaves them
    /// still, and the runtime then rebinds once the window of
    /// WireGuardWakeCheck is over. Returns whether the provider must
    /// (re)start the recovery now: after a rebind, or always when no engine
    /// runs (a pending recovery then restarts its attempts, as before).
    @discardableResult
    func pathDidChange(wake: Bool) -> Bool {
        // The path is read under the lock: a wake and a path notification
        // racing with it decide in the order of the paths they read, so
        // the filter never ends on an older path.
        lock.lock()
        let path = services.currentPath()
        let handle = tunnelHandle
        let expected = generation
        let moved = pathFilter.shouldRebind(path, wake: wake)
        let token = handle >= 0 ? wakeCheck.pathEvent(wake: wake, moved: moved, satisfied: path.satisfied) : nil
        // The silence of a lost or replaced network says nothing about the
        // protocol. The recovery watches the new one.
        if moved || !path.satisfied { endInitialWatchLocked() }
        if moved && path.satisfied { activePeer.socketsReopened(nowMs: MonotonicClock.nowMs()) }
        lock.unlock()
        guard handle >= 0 else { return true }
        if moved {
            FuzeEngine.pathChanged(handle)
        } else if let token = token {
            // No BindUpdate yet: one DNS question through the tunnel
            // (bounded to one second, off the caller's thread).
            runtimeQueue.async { [weak self] in
                self?.solicitAfterWake(handle, generation: expected, token: token)
            }
        }
        return moved
    }

    /// Reads the counters the solicitation must move, solicits, then opens
    /// the window of the wake check for an established peer: the window
    /// counts from the send, which can take up to one second. A recovery in
    /// progress already watches the counters and keeps its own escalation.
    private func solicitAfterWake(_ handle: Int32, generation expected: UInt64, token: UInt64) {
        var baseline: WireGuardPeerStats?
        if !services.isRecovering(), case .success(let sample) = FuzeEngine.status(handle),
           sample.stoppedCode == FuzeCode.ok {
            baseline = WireGuardPeerStats(sample)
        }
        FuzeEngine.solicit(handle)
        guard let stats = baseline else { return }
        lock.lock()
        if generation == expected && tunnelHandle == handle && activePeer.isActive {
            wakeCheck.arm(token, stats: stats, nowMs: MonotonicClock.nowMs())
        }
        lock.unlock()
    }

    func diagnosticSnapshot() -> [String: JSONValue] {
        lock.lock()
        defer { lock.unlock() }
        let now = MonotonicClock.nowMs()
        var result: [String: JSONValue] = [
            "phase": .string(diagnosticPhase),
            "cleanup_state": .string(cleanupState),
            "reconnect_count": .int(Int64(min(reconnectCount, 1_000_000))),
        ]
        let running = tunnelHandle >= 0
        // The version-1 report cannot name AmneziaWG.
        result["protocol"] = .string(running && activeKind != .amneziawg ? "wireguard" : "unknown")
        result["amneziawg"] = .bool(activeKind == .amneziawg)
        var checks: [JSONValue] = []
        if running, let status = lastStatus {
            let limit: UInt64 = 604_800_000
            let freshness = now &- lastStatusAt
            if freshness <= limit { result["freshness_ms"] = .int(Int64(freshness)) }
            let duration = now &- connectedAt
            if connectedAt != 0 && duration <= limit { result["connection_duration_ms"] = .int(Int64(duration)) }
            let maximumBytes: UInt64 = 9_007_199_254_740_991
            if status.txBytes <= maximumBytes { result["bytes_sent"] = .int(Int64(status.txBytes)) }
            if status.rxBytes <= maximumBytes { result["bytes_received"] = .int(Int64(status.rxBytes)) }
            if status.handshake > 0 {
                let nowUnix = UInt64(max(0, Date().timeIntervalSince1970))
                let age = nowUnix >= status.handshake ? (nowUnix - status.handshake) * 1000 : 0
                if age <= limit {
                    result["handshake_age_ms"] = .int(Int64(age))
                    checks.append(.object(["id": .string("handshake"), "result": .string("passed")]))
                }
            }
        }
        if !checks.isEmpty { result["checks"] = .array(checks) }
        return result
    }

    // MARK: Engine state

    /// Stops the WireGuard-family engines (tunnel first, then relay).
    func stopEngines() {
        lock.lock()
        let stopped = takeEnginesLocked()
        lock.unlock()
        finishStop(stopped)
    }

    /// Stops the engines only if no other operation replaced them since
    /// `expected` was observed. Returns false when nothing was done.
    @discardableResult
    func stopEngines(ifGeneration expected: UInt64) -> Bool {
        lock.lock()
        guard generation == expected else {
            lock.unlock()
            return false
        }
        let stopped = takeEnginesLocked()
        lock.unlock()
        finishStop(stopped)
        return true
    }

    private func takeEnginesLocked() -> (tunnel: Int32, relay: Int32, timer: DispatchSourceTimer?) {
        let result = (tunnel: tunnelHandle, relay: stealthHandle, timer: runtimeTimer)
        tunnelHandle = -1
        stealthHandle = -1
        activeKind = .none
        activePeer.stopped()
        peerHealthy = nil
        lastStatus = nil
        runtimeTimer = nil
        tunnelAddressing = nil
        pathFilter.reset(nil)
        wakeCheck.cancel()
        silentHandshakes = WireGuardSilentHandshakes()
        endInitialWatchLocked()
        generation &+= 1
        if result.tunnel >= 0 || result.relay >= 0 {
            cleanupState = "completed"
            diagnosticPhase = "cleanup"
        }
        return result
    }

    private func finishStop(_ stopped: (tunnel: Int32, relay: Int32, timer: DispatchSourceTimer?)) {
        stopped.timer?.cancel()
        if stopped.tunnel >= 0 { FuzeEngine.stopTunnel(stopped.tunnel) }
        if stopped.relay >= 0 { FuzeEngine.stopStealth(stopped.relay) }
    }

    // MARK: Runtime

    /// Watches the first seconds of the engine that just proved itself, with
    /// `lock` held. The probe reaches the resolvers where the engine's own
    /// sockets cannot, as during the connection.
    func watchInitialTrafficLocked(resolvers: [String], nowMs: UInt64) {
        endInitialWatchLocked()
        initialWatch = WireGuardInitialWatch(nowMs: nowMs)
        initialProbe = WireGuardProbe(host: host, resolvers: resolvers)
    }

    /// Watches the first seconds again. A handshake is enough to end a
    /// recovery, and some networks let nothing else through.
    func watchTrafficAgain() {
        lock.lock()
        defer { lock.unlock() }
        guard tunnelHandle >= 0, activePeer.isActive, let addressing = tunnelAddressing,
              services.currentPath().satisfied else { return }
        watchInitialTrafficLocked(resolvers: addressing.dns, nowMs: MonotonicClock.nowMs())
    }

    private func endInitialWatchLocked() {
        initialWatch = nil
        guard let probe = initialProbe else { return }
        initialProbe = nil
        runtimeQueue.async { probe.stop() }
    }

    /// Whether the engine observed as `expected` still runs.
    func isRunning(generation expected: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == expected && tunnelHandle >= 0
    }

    func startRuntime() {
        let timer = DispatchSource.makeTimerSource(queue: runtimeQueue)
        timer.schedule(deadline: .now() + WireGuardController.runtimePeriod,
                       repeating: WireGuardController.runtimePeriod)
        timer.setEventHandler { [weak self] in
            self?.runtimeTick()
        }
        lock.lock()
        let previous = runtimeTimer
        runtimeTimer = timer
        lock.unlock()
        previous?.cancel()
        timer.resume()
    }

    /// One status sample: first seconds, peer health, or the detection of an
    /// engine that stopped by itself.
    private func runtimeTick() {
        lock.lock()
        let handle = tunnelHandle
        let relay = stealthHandle
        let expected = generation
        let kind = activeKind
        lock.unlock()
        guard handle >= 0 else { return }
        let status = FuzeEngine.status(handle)
        let relayAlive = relay < 0 || FuzeEngine.stealthAlive(relay) == 1
        if case .success(let sample) = status, sample.stoppedCode == FuzeCode.ok, relayAlive {
            lock.lock()
            guard generation == expected, activePeer.isActive else {
                lock.unlock()
                return
            }
            let stats = WireGuardPeerStats(sample)
            if let lastStatus, stats.precedes(WireGuardPeerStats(lastStatus)) {
                lock.unlock()
                return
            }
            let now = MonotonicClock.nowMs()
            lastStatus = sample
            lastStatusAt = now
            let healthy = activePeer.observe(stats, nowMs: now)
            peerHealthy = healthy
            // An initial freeze may already have started recovery. A local
            // write failure is a separate decision for this live handle.
            var localRebind = false
            if activePeer.needsRebind {
                // PathObserver publishes its state before calling us. A new
                // attachment already has a rebind pending in pathDidChange.
                let path = services.currentPath()
                localRebind = path.satisfied && pathFilter.observed?.sameAttachment(as: path) == true &&
                    activePeer.takeRebind()
            }
            if localRebind { wakeCheck.cancel() }
            // A wake left the counters still: rebind as after a change of
            // network, on a usable path (else the observer's next change).
            var rebind = false
            if wakeCheck.observe(stats, nowMs: now) == .unanswered {
                let path = services.currentPath()
                if path.satisfied {
                    pathFilter.reset(path)
                    rebind = true
                    endInitialWatchLocked()
                }
            }
            // A watch already running gives its verdict first.
            let silent = silentHandshakes.observe(handshake: stats.handshake, received: sample.rxDataMessages) &&
                initialWatch == nil
            let initial = initialWatch?.observe(sent: sample.txDataPackets, received: sample.rxDataMessages,
                                                nowMs: now) ?? .wait
            let path = pathFilter.observed ?? services.currentPath()
            let wakeEpoch = wakeCheck.epoch
            let answered = initial == .stable && initialWatch?.answered == true
            let probe = initialProbe
            if initial == .stable || initial == .frozen { endInitialWatchLocked() }
            lock.unlock()
            if localRebind { FuzeEngine.pathChanged(handle) }
            host.updatePeerHealth(healthy)
            // A protocol that froze here before works again.
            if answered { services.unblockOwner(kind) }
            if initial == .probe {
                FuzeEngine.solicit(handle)
                probe?.tick()
            } else if initial == .frozen {
                TunnelLog.wireguard.notice("wireguard initial_freeze")
                services.recoverFrozen(expected, sample.rxDataMessages, path)
            }
            // A recovery started meanwhile (stalled peer) keeps its attempts.
            if rebind && !services.isRecovering() {
                // A wake can expire just before the local write threshold.
                // Judge the new sockets from this decision, provided the
                // wake was not superseded and the peer has not answered.
                lock.lock()
                guard generation == expected, activePeer.isActive, wakeCheck.epoch == wakeEpoch,
                      lastStatus?.rxBytes == stats.rx, lastStatus?.handshake == stats.handshake,
                      path.sameAttachment(as: services.currentPath()) else {
                    lock.unlock()
                    return
                }
                activePeer.socketsReopened(nowMs: MonotonicClock.nowMs())
                lock.unlock()
                TunnelLog.wireguard.notice("wireguard wake_unanswered")
                FuzeEngine.pathChanged(handle)
                services.recoverPath()
            } else if silent && !services.isRecovering() {
                watchTrafficAgain()
            }
            return
        }
        // The engine (or the Stealth relay) stopped without being asked to.
        guard stopEngines(ifGeneration: expected) else { return }
        TunnelLog.wireguard.error("wireguard engine_stopped")
        services.domainRoutes.clear()
        host.updatePeerHealth(nil)
        let failure: WireGuardFailure = kind == .stealth && !relayAlive ? .stealthTransportFailure : .serviceFailure
        host.engineDidStopUnexpectedly(owner: kind, error: failure.error())
    }

    /// Use one sample for the health and counters in `session.status`.
    /// A nil observation means the engine is no longer running.
    func observePeerHealth() -> (healthy: Bool?, sample: EngineStatus?)? {
        lock.lock()
        let handle = tunnelHandle
        let expected = generation
        let active = activePeer.isActive
        lock.unlock()
        guard handle >= 0, active else { return nil }
        let reading = FuzeEngine.status(handle)
        lock.lock()
        defer { lock.unlock() }
        // A concurrent replacement invalidates this sample. Its successor
        // needs a fresh proof, but this read cannot declare it stopped.
        guard generation == expected, tunnelHandle == handle else { return (nil, nil) }
        guard activePeer.isActive else { return nil }
        if case .failure(let error) = reading, error.code == FuzeCode.engineStats {
            return (peerHealthy, nil)
        }
        guard case .success(let sample) = reading, sample.stoppedCode == FuzeCode.ok else {
            // An older read can complete after this one. Retire this peer
            // now so it cannot be proved healthy again before runtime teardown.
            activePeer.stopped()
            peerHealthy = nil
            lastStatus = nil
            return nil
        }
        let stats = WireGuardPeerStats(sample)
        if let lastStatus, stats.precedes(WireGuardPeerStats(lastStatus)) {
            return (peerHealthy, lastStatus)
        }
        let now = MonotonicClock.nowMs()
        lastStatus = sample
        lastStatusAt = now
        let healthy = activePeer.observe(stats, nowMs: now)
        peerHealthy = healthy
        return (healthy, sample)
    }

    func recoveryProbe() -> WireGuardProbe? {
        lock.lock()
        defer { lock.unlock() }
        guard let addressing = tunnelAddressing else { return nil }
        return WireGuardProbe(host: host, resolvers: addressing.dns)
    }

    /// Cumulative counters and the latest handshake (Unix milliseconds).
    /// `receivedMessages` and `sentPackets` leave the handshakes out.
    func trafficStatistics() -> JSONValue {
        lock.lock()
        let handle = tunnelHandle
        let active = activePeer.isActive
        lock.unlock()
        guard handle >= 0, active, services.sessionPhase() == .tunnel,
              case .success(let sample) = FuzeEngine.status(handle), sample.stoppedCode == FuzeCode.ok else {
            return .null
        }
        var counters: [String: JSONValue] = [
            "received": .int(Int64(clamping: sample.rxBytes)),
            "sent": .int(Int64(clamping: sample.txBytes)),
            "receivedMessages": .int(Int64(clamping: sample.rxDataMessages)),
            "sentPackets": .int(Int64(clamping: sample.txDataPackets)),
        ]
        if let latest = sample.handshakeMilliseconds {
            counters["latestHandshake"] = .int(latest)
        }
        return .object(counters)
    }

    // MARK: Settings helpers

    /// Applies settings and waits; returns the NSError code on failure.
    func applySettingsAndWait(_ settings: NEPacketTunnelNetworkSettings) -> Int? {
        let result = OneShotReply<Int?>.wait(timeout: Self.settingsTimeout) { complete in
            host.applyNetworkSettings(settings) { complete($0.map { ($0 as NSError).code }) }
        }
        return result ?? Int(ETIMEDOUT)
    }

    /// Re-applies the standby settings of the current options and waits.
    func enterStandbyAndWait() -> TunnelError? {
        guard let result = OneShotReply<TunnelError?>.wait(timeout: Self.settingsTimeout, start: host.enterStandby) else {
            return TunnelError.stage("network_protection_failed", "network_settings", osError: Int(ETIMEDOUT))
        }
        return result
    }

    static func osError(of error: TunnelError) -> Int {
        Int(error.details?["os_error"]?.intValue ?? 0)
    }

    /// Re-applies the tunnel settings after split domains learned addresses.
    func reapplyTunnelSettings(generation expected: UInt64) {
        lock.lock()
        let addressing = tunnelAddressing
        let current = generation == expected && tunnelHandle >= 0
        lock.unlock()
        guard current, let addressing = addressing, services.sessionPhase() == .tunnel else { return }
        let plan = RoutePlanner.tunnelPlan(services.options.current, addressing: addressing,
                                           learned: services.domainRoutes.prefixes)
        host.applyNetworkSettings(RoutePlanner.networkSettings(plan)) { error in
            if error != nil {
                TunnelLog.wireguard.error("wireguard domain_routes_apply_failed")
            }
        }
    }

    // MARK: Disconnect and suspend

    /// Both commands stop the engine and clear cached profiles. Only a
    /// migration keeps ownership while the session is in standby.
    private func enterStandby(_ request: TunnelRequest, migrating: Bool) -> TunnelReply {
        lock.lock()
        reconnectCache = nil
        amneziaWgCache = nil
        lock.unlock()
        stopEngines()
        services.domainRoutes.clear()
        host.updatePeerHealth(nil)
        host.updateSession(owner: migrating ? services.sessionOwner() : .none,
                           phase: .standby, engineRunning: false)
        if let error = enterStandbyAndWait() {
            return .failure(request.id, WireGuardFailure.networkProtectionFailure(
                osError: WireGuardController.osError(of: error)).error())
        }
        return .success(request.id)
    }
}
