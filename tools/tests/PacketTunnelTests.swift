// SPDX-License-Identifier: MPL-2.0

import Foundation
import Network
import NetworkExtension

@main
struct PacketTunnelTests {
    static func main() throws {
        standbyAndTunnel()
        oneShotReply()
        networkBlockages()
        settingsReplyOrder()
        shutdownResult()
        validateServer()
        pathAttachment()
        engineRebind()
        wakeCheck()
        failedWrites()
        localRebindEpisodes()
        reorderedCounters()
        stoppedPeer()
        initialWatch()
        silentHandshakes()
        recoveryWindow()
        try recoveryCandidates()
        try frozenSuccession()
        wakeKeepsBlockedOwner()
        latePeerReply()
        openVpnReconnectStatus()
        try ipc()
    }

    private static func oneShotReply() {
        let success = OneShotReply<Int?>.wait(timeout: 1) { complete in
            complete(nil)
            complete(42)
        }
        guard case .some(.none) = success else { preconditionFailure("Lost nil reply") }
        let failure = OneShotReply<Int?>.wait(timeout: 5) { complete in
            DispatchQueue.global().async { complete(42) }
        }
        guard case .some(.some(42)) = failure else { preconditionFailure("Lost asynchronous reply") }
        var late: ((Int?) -> Void)?
        let timeout = OneShotReply<Int?>.wait(timeout: 0) { late = $0 }
        guard case .none = timeout else { preconditionFailure("Accepted missing reply") }
        late?(1)
        late?(2)
        precondition(OneShotReply<Int>.wait(timeout: 1) { $0(7) } == 7)
    }

    private static func networkBlockages() {
        let first = ContinuousClock().now
        let second = first.advanced(by: .seconds(2))
        let now = second.advanced(by: .seconds(5))
        var status = TunnelSessionStatus(owner: .stealth, phase: .tunnel, killSwitch: false, ipv4Only: true,
                                         engineRunning: true, peerHealthy: true, connectInFlight: false, relayPort: nil)
        var current = NetworkBlockages()
        current.block(.wireguard, at: first)
        current.block(.amneziawg, at: second)
        current.block(.wireguard, at: second)
        let snapshot = current
        current.unblock(.wireguard)
        current.report(to: &status, at: now)
        precondition(status.blockedOwners == [.amneziawg] && status.blockedAgeSeconds == ["amneziawg": 5])
        snapshot.report(to: &status, at: now)
        precondition(status.networkChanges == 0 && status.blockedOwners == [.wireguard, .amneziawg])
        precondition(status.blockedAgeSeconds == ["wireguard": 7, "amneziawg": 5])
        current.networkChanged()
        current.report(to: &status, at: now)
        precondition(status.networkChanges == 1 && status.blockedOwners == nil && status.blockedAgeSeconds == nil)
        current.block(.wireguard, at: second)
        current.clear()
        current.report(to: &status, at: now)
        precondition(status.networkChanges == 1 && status.blockedOwners == nil && status.blockedAgeSeconds == nil)
    }

    private static func shutdownResult() {
        final class Engine: EngineStopping {
            var running = false
            var onRead: (() -> Void)?
            var isEngineRunning: Bool {
                onRead?()
                return running
            }
            let release = DispatchSemaphore(value: 0)
            let returned = DispatchSemaphore(value: 0)
            var delayed = false
            func stopEngine(completion: @escaping () -> Void) {
                if delayed { precondition(release.wait(timeout: .now() + 5) == .success) }
                completion()
                returned.signal()
            }
        }
        let first = Engine(), second = Engine()
        precondition(TunnelShutdown.finalStage([first, second], timeout: 5) {} == "shutdown_complete")
        second.running = true
        precondition(TunnelShutdown.finalStage([first, second], timeout: 5) {} == "shutdown_unconfirmed")

        // A late callback still permits cleanup but cannot amend the result.
        let slow = Engine(), cleaned = DispatchSemaphore(value: 0)
        slow.delayed = true
        let stage = TunnelShutdown.finalStage([slow], timeout: 0.05) { cleaned.signal() }
        slow.release.signal()
        precondition(slow.returned.wait(timeout: .now() + 5) == .success)
        precondition(cleaned.wait(timeout: .now() + 5) == .success)
        precondition(stage == "shutdown_unconfirmed")

        // Even the final engine cleanup has to share that deadline.
        let release = DispatchSemaphore(value: 0)
        let pending = TunnelShutdown.finalStage([first], timeout: 0.05) {
            precondition(release.wait(timeout: .now() + 5) == .success)
            cleaned.signal()
        }
        release.signal()
        precondition(cleaned.wait(timeout: .now() + 5) == .success)
        precondition(pending == "shutdown_unconfirmed")

        let locked = Engine()
        locked.onRead = {
            precondition(release.wait(timeout: .now() + 5) == .success)
        }
        let unknown = TunnelShutdown.finalStage([locked], timeout: 0.1) {}
        release.signal()
        precondition(unknown == "shutdown_unconfirmed")
    }

    private static func openVpnReconnectStatus() {
        let live = TunnelSessionStatus(
            owner: .openvpn, phase: .tunnel, killSwitch: false, ipv4Only: true,
            engineRunning: true, peerHealthy: true, connectInFlight: false, relayPort: nil
        )
        let counters = JSONValue.object(["received": .int(0), "sent": .int(10)])
        var sample = live
        sample.sampleOpenVpnCounters(counters)
        precondition(sample.peerHealthy == true && sample.received == 0 && sample.sent == 10)
        for missing in [nil, JSONValue.null, .object(["received": .int(3)]), .object(["sent": .int(4)])] {
            var stale = live
            stale.sampleOpenVpnCounters(missing)
            precondition(stale.peerHealthy == nil)
            var reconnecting = live
            reconnecting.peerHealthy = false
            reconnecting.sampleOpenVpnCounters(missing)
            precondition(reconnecting.peerHealthy == false)
        }
    }

    private static func standbyAndTunnel() {
        let standby = RoutePlanner.standbyPlan()
        precondition(standby.ipv4?.included == [.ipv4Default])
        precondition(standby.ipv6?.included == [.ipv6Default])
        precondition(standby.dnsServers == [RoutePlanner.standbyDnsServer])

        var settings = SessionProtection()
        settings.killSwitch = false
        settings.ipv4Only = true
        var addressing = TunnelAddressing(ipv4: .make("10.8.0.2/32"), ipv6: nil,
                                          dns: ["10.8.0.1"], mtu: RoutePlanner.wireGuardMtu)
        let v4 = RoutePlanner.tunnelPlan(settings, addressing: addressing, learned: [])
        precondition(v4.ipv4?.included == [.ipv4Default])
        precondition(v4.ipv6?.address == RoutePlanner.standbyIpv6Address)
        precondition(v4.ipv6?.included == [.ipv6Default])
        precondition(v4.ipv6?.excluded == [])
        let network = RoutePlanner.networkSettings(v4)
        precondition(network.dnsSettings?.matchDomains == [""])
        precondition(network.dnsSettings?.servers == ["10.8.0.1"])
        precondition(network.mtu?.intValue == 1280)

        settings.ipv4Only = false
        addressing.ipv6 = .make("fd00:5678::2/128")
        let dual = RoutePlanner.tunnelPlan(settings, addressing: addressing, learned: [])
        precondition(dual.ipv6?.address == "fd00:5678::2")
        precondition(dual.ipv6?.included == [.ipv6Default])
    }

    /// Simulate a delayed system apply. Expiring its caller must not let
    /// another apply overtake it or a late reply publish the standby phase.
    private static func settingsReplyOrder() {
        let queue = TunnelSettingsQueue()
        let started = DispatchSemaphore(value: 0)
        let timedOut = DispatchSemaphore(value: 0)
        let discarded = DispatchSemaphore(value: 0)
        let confirmed = DispatchSemaphore(value: 0)
        var oldReply: ((Error?) -> Void)?
        var system = [String]()
        var reported = [String]()

        queue.submit(timeout: 0.3) { done in
            oldReply = done
            started.signal()
        } completion: { result in
            guard case .unconfirmed = result else { preconditionFailure("Accepted a late standby") }
            reported.append("timeout")
            timedOut.signal()
        }
        precondition(started.wait(timeout: .now() + 5) == .success)
        queue.submit(timeout: 0.05) { _ in
            preconditionFailure("Applied an expired request")
        } completion: { result in
            guard case .expiredBeforeStart = result else { preconditionFailure("Wrong queued timeout") }
            discarded.signal()
        }
        queue.submit(timeout: 5) { done in
            // The first real system callback is the only event that can
            // release this barrier, even after both deadlines have passed.
            precondition(system == ["standby"])
            system.append("tunnel")
            done(nil)
        } completion: { result in
            guard case .completed(nil) = result else { preconditionFailure("The new tunnel was lost") }
            reported.append("tunnel")
            confirmed.signal()
        }

        precondition(discarded.wait(timeout: .now() + 5) == .success)
        precondition(timedOut.wait(timeout: .now() + 5) == .success)
        precondition(system.isEmpty && reported == ["timeout"])
        system.append("standby")
        oldReply?(nil)
        precondition(confirmed.wait(timeout: .now() + 5) == .success)
        oldReply?(nil)

        // A system error must also release the queue. This last round trip
        // waits for any duplicate reply before checking the final history.
        let finished = DispatchSemaphore(value: 0)
        queue.submit(timeout: 5) { done in
            done(NSError(domain: "test", code: 123))
        } completion: { result in
            guard case .completed(let error?) = result, (error as NSError).code == 123 else {
                preconditionFailure("Lost the system refusal")
            }
            finished.signal()
        }
        precondition(finished.wait(timeout: .now() + 5) == .success)
        precondition(system == ["standby", "tunnel"])
        precondition(reported == ["timeout", "tunnel"])
        withExtendedLifetime(queue) {}
    }

    private static func validateServer() {
        var request = ServerAuthorization.Request()
        request.addresses = ["10.7.0.2/32"]
        request.allowedIps = ["0.0.0.0/0"]
        request.endpoint = "192.0.2.10:51820"
        request.dns = ["10.7.0.1", "fd00::1"]
        let policy = ServerAuthorization.productionPolicy()
        let result = ServerAuthorization.authorize(request, policy: policy)
        precondition(result.rejection == .none && result.carried == ["10.7.0.1"])
        request.dns = ["127.0.0.1"]
        precondition(ServerAuthorization.authorize(request, policy: policy).rejection == .hostileDns)
        request.dns = ["10.7.0.1"]
        request.allowedIps = ["10.0.0.0/8"]
        precondition(ServerAuthorization.authorize(request, policy: policy).rejection == .partialTunnel)
        request.protocolKind = .openvpn
        request.allowedIps = []
        request.endpoint = "10.7.0.2"
        precondition(ServerAuthorization.authorize(request, policy: policy).rejection == .hostileEndpoint)
    }

    private static func pathAttachment() {
        let wifi = PathObserver.State(satisfied: true, supportsIPv6: false, interfaceIndex: 4, interfaceName: "en0")
        var ipv6 = wifi
        ipv6.supportsIPv6 = true
        // OpenVPN keeps its session when only IPv6 support changes.
        precondition(wifi != ipv6 && wifi.sameAttachment(as: ipv6))
        var cellular = wifi
        cellular.interfaceIndex = 7
        cellular.interfaceName = "pdp_ip0"
        precondition(!wifi.sameAttachment(as: cellular))
        var offline = wifi
        offline.satisfied = false
        precondition(!wifi.sameAttachment(as: offline))
        // On wake, only a socket bound to another interface reconnects.
        precondition(!wifi.requiresRebind(from: 4) && !ipv6.requiresRebind(from: 4))
        precondition(cellular.requiresRebind(from: 4))
        precondition(wifi.requiresRebind(from: 0))
        precondition(!offline.requiresRebind(from: 7))
        precondition(!PathObserver.State().requiresRebind(from: 4))

        // Another network on the same interface is another attachment.
        var home = wifi
        home.supportsIPv4 = true
        home.gateways = ["192.168.1.1"]
        var office = home
        office.gateways = ["10.20.0.1"]
        precondition(!home.sameAttachment(as: office))
        var nat64 = home
        nat64.supportsIPv4 = false
        nat64.supportsIPv6 = true
        nat64.gateways = ["fe800000000000000000000000000001"]
        precondition(!home.sameAttachment(as: nat64))
        var dualStack = home
        dualStack.supportsIPv6 = true
        precondition(home.sameAttachment(as: dualStack))
        // On wake, the same interface reconnects only on another network.
        precondition(!home.requiresWakeReconnect(observed: home, boundIndex: 4))
        precondition(!dualStack.requiresWakeReconnect(observed: home, boundIndex: 4))
        precondition(office.requiresWakeReconnect(observed: home, boundIndex: 4))
        precondition(nat64.requiresWakeReconnect(observed: home, boundIndex: 4))
        precondition(cellular.requiresWakeReconnect(observed: cellular, boundIndex: 4))
        precondition(!home.requiresWakeReconnect(observed: nil, boundIndex: 4))
        var homeOffline = home
        homeOffline.satisfied = false
        precondition(!homeOffline.requiresWakeReconnect(observed: home, boundIndex: 4))

        // At the commit of an OpenVPN session, the path of its socket is
        // compared with the current one: started on cellular, then Wi-Fi.
        precondition(home.requiresReconnect(socketPath: cellular))
        precondition(cellular.requiresReconnect(socketPath: home))
        precondition(office.requiresReconnect(socketPath: home))
        precondition(!home.requiresReconnect(socketPath: home))
        precondition(!dualStack.requiresReconnect(socketPath: home))
        // Offline: the observer reconnects when the network returns.
        precondition(!homeOffline.requiresReconnect(socketPath: home))
        precondition(!homeOffline.requiresReconnect(socketPath: cellular))
        precondition(!homeOffline.sameAttachment(as: home))
        // A socket opened before the network came back is moved.
        precondition(home.requiresReconnect(socketPath: homeOffline))
        precondition(!home.requiresReconnect(socketPath: nil))

        // Gateways: IPv4 first, an IPv6 router alone does not count beside them.
        let v4 = Network.NWEndpoint.hostPort(host: .ipv4(IPv4Address("192.168.1.1")!), port: 0)
        let v6 = Network.NWEndpoint.hostPort(host: .ipv6(IPv6Address("fe80::1")!), port: 0)
        let other = Network.NWEndpoint.hostPort(host: .ipv4(IPv4Address("10.0.0.1")!), port: 0)
        precondition(PathObserver.gatewaySignature([v4]) == ["192.168.1.1"])
        precondition(PathObserver.gatewaySignature([v6, v4]) == ["192.168.1.1"])
        precondition(PathObserver.gatewaySignature([v4, other]) == ["10.0.0.1", "192.168.1.1"])
        precondition(PathObserver.gatewaySignature([v6]) == ["fe800000000000000000000000000001"])
        precondition(PathObserver.gatewaySignature([]).isEmpty)
    }

    /// WireGuard family: a wake or a minor update on the same network keeps
    /// the engine's sockets (and Stealth's REALITY connections).
    private static func engineRebind() {
        var home = PathObserver.State(satisfied: true, supportsIPv6: false, interfaceIndex: 4, interfaceName: "en0")
        home.supportsIPv4 = true
        home.gateways = ["192.168.1.1"]
        var dualStack = home
        dualStack.supportsIPv6 = true
        var office = home
        office.gateways = ["10.20.0.1"]
        var cellular = home
        cellular.interfaceIndex = 7
        cellular.interfaceName = "pdp_ip0"
        cellular.gateways = []
        var offline = home
        offline.satisfied = false
        var nat64 = home
        nat64.supportsIPv4 = false
        nat64.supportsIPv6 = true
        nat64.gateways = ["fe800000000000000000000000000001"]

        var filter = PathObserver.RebindFilter()
        filter.reset(home)
        // Wake on the same network, also with IPv6 support gained: no rebind.
        precondition(!filter.shouldRebind(home, wake: true))
        precondition(!filter.shouldRebind(dualStack, wake: true))
        precondition(filter.observed == home)
        // A minor update (IPv6 support alone) is no new attachment either.
        precondition(!filter.shouldRebind(dualStack, wake: false))
        precondition(filter.observed == dualStack)
        precondition(!filter.shouldRebind(home, wake: false))
        // Another network on the same interface, or another interface.
        precondition(filter.shouldRebind(office, wake: true))
        precondition(filter.observed == office)
        precondition(!filter.shouldRebind(office, wake: true))
        precondition(filter.shouldRebind(cellular, wake: false))
        precondition(!filter.shouldRebind(cellular, wake: true))
        // The loss or return of IPv4 support moves an IPv4 endpoint through
        // NAT64 synthesis: always a rebind.
        filter.reset(home)
        precondition(filter.shouldRebind(nat64, wake: false))
        precondition(filter.shouldRebind(home, wake: true))
        filter.reset(home)
        precondition(filter.shouldRebind(nat64, wake: true))
        precondition(filter.shouldRebind(home, wake: false))
        // An offline wake waits for the observer: the path coming back is
        // then delivered as a change, and the network loss itself too.
        filter.reset(home)
        precondition(!filter.shouldRebind(offline, wake: true))
        precondition(filter.observed == home)
        precondition(filter.shouldRebind(offline, wake: false))
        precondition(!filter.shouldRebind(offline, wake: true))
        precondition(filter.shouldRebind(home, wake: false))
        filter.reset(home)
        precondition(filter.shouldRebind(offline, wake: false))
        precondition(filter.shouldRebind(home, wake: true))
        // Without a recorded start path, a usable path rebinds as before.
        filter.reset(nil)
        precondition(filter.shouldRebind(home, wake: true) && filter.observed == home)
        filter.reset(nil)
        precondition(!filter.shouldRebind(offline, wake: true) && filter.observed == nil)
        precondition(filter.shouldRebind(home, wake: false))
    }

    /// A wake on the same network solicits the tunnel: counters left still
    /// for the whole window rebind, any reception or handshake cancels.
    private static func wakeCheck() {
        let window = WireGuardWakeCheck.windowMs
        precondition(window >= 5_000 && window <= 10_000)
        let asleep = WireGuardPeerStats(tx: 1_000, rx: 2_000, handshake: 1_800_000_000)
        var sent = asleep
        sent.tx += 148
        var check = WireGuardWakeCheck()
        precondition(check.observe(sent, nowMs: 0) == .idle)

        // Frozen counters: waiting, then a rebind at the deadline, once.
        var token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(token != nil && !check.isArmed)
        precondition(check.arm(token!, stats: asleep, nowMs: 100))
        precondition(!check.arm(token!, stats: sent, nowMs: 200))
        precondition(check.observe(asleep, nowMs: 1_100) == .waiting)
        precondition(check.observe(sent, nowMs: 100 + window - 1) == .waiting)
        precondition(check.observe(sent, nowMs: 100 + window) == .unanswered)
        precondition(!check.isArmed && check.observe(sent, nowMs: 100 + 2 * window) == .idle)

        // A reception, or a new handshake, cancels the rebind.
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        var answered = sent
        answered.rx += 92
        precondition(check.observe(answered, nowMs: 900) == .answered)
        precondition(check.observe(sent, nowMs: window) == .idle)
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        var handshake = sent
        handshake.handshake += 3
        precondition(check.observe(handshake, nowMs: 2_000) == .answered && !check.isArmed)

        // The window counts from the send (`arm` after the solicitation):
        // the answer to an initiation retransmitted after REKEY_TIMEOUT
        // (5 s, plus up to 333 ms of jitter) still cancels the rebind.
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 1_000))
        precondition(check.observe(sent, nowMs: 1_000 + 5_333) == .waiting)
        var retransmitted = sent
        retransmitted.tx += 148
        retransmitted.handshake += 6
        precondition(check.observe(retransmitted, nowMs: 1_000 + 5_333 + 300) == .answered)

        // Nothing sent (failed solicitation): no evidence, no rebind.
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.observe(asleep, nowMs: window) == .idle && !check.isArmed)

        // A newer wake replaces the window and the pending baseline.
        let first = check.pathEvent(wake: true, moved: false, satisfied: true)!
        let second = check.pathEvent(wake: true, moved: false, satisfied: true)!
        precondition(first != second && !check.arm(first, stats: asleep, nowMs: 0))
        precondition(check.arm(second, stats: asleep, nowMs: 3_000))
        precondition(check.observe(sent, nowMs: window) == .waiting)
        let third = check.pathEvent(wake: true, moved: false, satisfied: true)!
        precondition(!check.isArmed && check.arm(third, stats: sent, nowMs: 4_000))
        precondition(check.observe(sent, nowMs: 3_000 + window) == .waiting)
        var later = sent
        later.tx += 148
        precondition(check.observe(later, nowMs: 4_000 + window) == .unanswered)

        // A minor update on the same attachment keeps the window; a real
        // change of network or an offline wake ends it (the rebind and the
        // recovery of the path change take over, as before).
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.pathEvent(wake: false, moved: false, satisfied: true) == nil && check.isArmed)
        precondition(check.pathEvent(wake: false, moved: true, satisfied: true) == nil && !check.isArmed)
        precondition(check.observe(sent, nowMs: window) == .idle)
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.pathEvent(wake: true, moved: true, satisfied: true) == nil && !check.isArmed)
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.pathEvent(wake: true, moved: false, satisfied: false) == nil && !check.isArmed)
        // Path notifications never start a check.
        precondition(check.pathEvent(wake: false, moved: false, satisfied: true) == nil && !check.isArmed)

        // Sleep or a stopped tunnel cancels the window and a baseline still
        // on its way (the sample is read off the wake's thread).
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        precondition(check.arm(token!, stats: asleep, nowMs: 0))
        check.cancel()
        precondition(!check.isArmed && check.observe(sent, nowMs: window) == .idle)
        token = check.pathEvent(wake: true, moved: false, satisfied: true)
        check.cancel()
        precondition(!check.arm(token!, stats: asleep, nowMs: 0))
        precondition(check.observe(sent, nowMs: window) == .idle)

        // With the rebind filter: same-network wake (check), then a real
        // change of network (rebind, check over).
        var home = PathObserver.State(satisfied: true, supportsIPv6: false, interfaceIndex: 4, interfaceName: "en0")
        home.supportsIPv4 = true
        home.gateways = ["192.168.1.1"]
        var cellular = home
        cellular.interfaceIndex = 7
        cellular.interfaceName = "pdp_ip0"
        cellular.gateways = []
        var filter = PathObserver.RebindFilter()
        filter.reset(home)
        var moved = filter.shouldRebind(home, wake: true)
        token = check.pathEvent(wake: true, moved: moved, satisfied: home.satisfied)
        precondition(!moved && token != nil && check.arm(token!, stats: asleep, nowMs: 0))
        moved = filter.shouldRebind(cellular, wake: false)
        precondition(moved && check.pathEvent(wake: false, moved: moved, satisfied: true) == nil)
        precondition(check.observe(sent, nowMs: window) == .idle)
        // A wake on another network rebinds at once, without a check.
        moved = filter.shouldRebind(home, wake: true)
        precondition(moved && check.pathEvent(wake: true, moved: moved, satisfied: true) == nil)
        precondition(!check.isArmed)

        // Peer health still waits 240 s of unanswered traffic on its own.
        var health = WireGuardPeerHealth()
        precondition(health.observe(asleep, nowMs: 0))
        precondition(health.observe(sent, nowMs: window))
    }

    /// UDP can reject every local write while the utun keeps delivering
    /// packets and the physical network remains available.
    private static func failedWrites() {
        let baseline = WireGuardPeerStats(tx: 500, rx: 100, handshake: 42, sentPackets: 10)
        var silent = WireGuardActivePeer()
        silent.activate(publicKey: "test", stats: baseline, nowMs: 0)
        var idle = silent
        var answering = silent
        var remote = silent
        var attempted = baseline
        var delivered = baseline
        var sent = baseline
        for second in UInt64(1)...300 {
            let now = second * 1_000
            attempted.sentPackets += 1
            sent.tx += 80
            delivered.sentPackets += 1
            if second.isMultiple(of: 10) { delivered.rx += 100 }
            let stalled = now >= WireGuardPeerHealth.stallMs + 1_000
            precondition(silent.observe(attempted, nowMs: now) == !stalled)
            // A concurrent status read of the previous counters ends late.
            var late = attempted
            late.sentPackets -= 1
            precondition(silent.observe(late, nowMs: now) == !stalled)
            precondition(silent.needsRebind == stalled)
            precondition(idle.observe(baseline, nowMs: now) && !idle.needsRebind)
            precondition(answering.observe(delivered, nowMs: now) && !answering.needsRebind)
            // A successful write without a response still detects a remote
            // silence, and leaves the working socket alone.
            precondition(remote.observe(sent, nowMs: now) == !stalled && !remote.needsRebind)
        }
        attempted.rx += 100
        precondition(silent.observe(attempted, nowMs: 301_000) && !silent.needsRebind)
        // Isolated attempts separated by long pauses do not add up.
        for second in UInt64(1)...6 {
            attempted.sentPackets += 1
            precondition(silent.observe(attempted, nowMs: 301_000 + second * 61_000))
        }
        // A same-network wake can see the same local failure.
        var check = WireGuardWakeCheck()
        let token = check.pathEvent(wake: true, moved: false, satisfied: true)!
        precondition(check.arm(token, stats: baseline, nowMs: 0))
        var failed = baseline
        failed.sentPackets += 1
        precondition(check.observe(failed, nowMs: WireGuardWakeCheck.windowMs) == .unanswered)
    }

    private static func localRebindEpisodes() {
        let start = WireGuardPeerStats(tx: 500, rx: 100, handshake: 42, sentPackets: 10)
        var peer = WireGuardActivePeer()
        peer.activate(publicKey: "test", stats: start, nowMs: 0)
        var stats = start
        // Even when a status request saw the stall first, a runtime sample
        // with the same counters must still be able to issue the command.
        for second in UInt64(1)...241 {
            stats.sentPackets += 1
            precondition(peer.observe(stats, nowMs: second * 1_000) == (second < 241))
            if second < 241 { precondition(!peer.takeRebind()) }
        }
        var answered = peer
        var stopped = peer
        var replaced = peer
        var onOtherNetwork = peer
        var response = stats
        response.rx += 100
        precondition(answered.observe(response, nowMs: 241_001) && !answered.takeRebind())
        stopped.stopped()
        precondition(!stopped.takeRebind())
        replaced.activate(publicKey: "new", stats: start, nowMs: 241_001)
        precondition(!replaced.takeRebind())
        // A move or an unanswered wake already requests a rebind. Its new
        // sockets can be judged only after their own 60 s without a write.
        onOtherNetwork.socketsReopened(nowMs: 241_000)
        precondition(!onOtherNetwork.takeRebind())
        var onNewPath = stats
        for second in UInt64(242)...301 {
            onNewPath.sentPackets += 1
            precondition(!onOtherNetwork.observe(onNewPath, nowMs: second * 1_000))
            precondition(onOtherNetwork.takeRebind() == (second == 301))
        }
        precondition(!peer.observe(stats, nowMs: 241_002) && peer.takeRebind())
        for second in UInt64(242)...320 {
            stats.sentPackets += 1
            precondition(!peer.observe(stats, nowMs: second * 1_000))
            precondition(!peer.takeRebind())
        }

        // Once the peer answers, a second episode has its own command.
        // Local writes stop 59 s before the stall. Only a new attempt can
        // show that the socket kept failing after the 60 s boundary.
        stats.rx += 120
        precondition(peer.observe(stats, nowMs: 321_000))
        for second in UInt64(322)...562 {
            stats.sentPackets += 1
            if second == 503 { stats.tx += 80 }
            precondition(peer.observe(stats, nowMs: second * 1_000) == (second < 562))
            precondition(!peer.takeRebind())
        }
        precondition(!peer.observe(stats, nowMs: 563_000) && !peer.takeRebind())
        stats.sentPackets += 1
        precondition(!peer.observe(stats, nowMs: 564_000) && peer.takeRebind())
        precondition(!peer.takeRebind())
    }

    private static func reorderedCounters() {
        let start = WireGuardPeerStats(tx: 500, rx: 100, handshake: 42)
        var peer = WireGuardActivePeer()
        peer.activate(publicKey: "test", stats: start, nowMs: 0)
        var current = start
        for second in UInt64(1)...242 {
            current.sentPackets += 1
            let beforeWrite = current
            if second == 101 || second == 241 { current.tx += 80 }
            let healthy = second < 241
            precondition(peer.observe(current, nowMs: second * 1000) == healthy)
            // The same packet, just before the write, reaches the reader last.
            precondition(peer.observe(beforeWrite, nowMs: second * 1000 + 1) == healthy)
        }
        var older = current
        older.rx -= 1
        precondition(!peer.observe(older, nowMs: 243_000))
        current.rx += 1
        precondition(peer.observe(current, nowMs: 244_000))
        peer.activate(publicKey: "new", stats: start, nowMs: 245_000)
        precondition(peer.observe(start, nowMs: 246_000))
    }

    /// The engine keeps its last counters when the utun fails. The cached
    /// byte must never complete a pending connect or prove a healthy peer.
    private static func stoppedPeer() {
        let first = WireGuardPeerStats(tx: 500, rx: 100, handshake: 42)
        var peer = WireGuardActivePeer()
        peer.activate(publicKey: "test", stats: first, nowMs: 0)
        var next = first
        next.rx += 1
        precondition(next.hasHandshake && next.receivedTraffic(since: first))
        next.stoppedCode = -5
        precondition(!next.hasHandshake && !next.receivedTraffic(since: first))
        precondition(!peer.observe(next, nowMs: 100))
        next.stoppedCode = 0
        next.handshake += 1
        precondition(!next.receivedTraffic(since: first))
        next.handshake = 0
        precondition(!next.hasHandshake)
    }

    /// The first seconds after a connection, one sample a second: the cases
    /// of InitialTunnelWatchTest on Android. The counters leave the
    /// handshakes out, so a network that lets only these through is the
    /// first case.
    private static func initialWatch() {
        func watch(_ counters: (UInt64) -> (sent: UInt64, received: UInt64))
            -> (action: WireGuardInitialWatch.Action, second: UInt64, probes: [UInt64], answered: Bool) {
            var watch = WireGuardInitialWatch(nowMs: 50_000)
            var probes: [UInt64] = []
            for second in UInt64(1)...60 {
                let sample = counters(second)
                let action = watch.observe(sent: sample.sent, received: sample.received,
                                           nowMs: 50_000 + second * 1_000)
                if action == .probe { probes.append(second) }
                if action == .stable || action == .frozen { return (action, second, probes, watch.answered) }
            }
            preconditionFailure("The initial watch never ends")
        }

        // Packets leave from the start and nothing comes back.
        var result = watch { (sent: $0, received: 0) }
        precondition(result.action == .frozen && result.second == 16 && result.probes == [1, 5, 10])
        // Three seconds of answers, then silence: noticed within 20 s.
        result = watch { (sent: $0, received: min($0, 3)) }
        precondition(result.action == .frozen && result.second == 18)
        // Traffic that starts late does not inherit the idle time.
        result = watch { (sent: $0 < 12 ? 0 : $0, received: 0) }
        precondition(result.action == .frozen && result.second == 26)

        // Nothing could be sent: an idle tunnel is never judged frozen, but
        // it does not clear a protocol that froze before either.
        result = watch { _ in (sent: 0, received: 0) }
        precondition(result.action == .stable && result.second == 15 && result.probes == [1, 5, 10])
        precondition(!result.answered)
        // The probes are answered: the watch ends early.
        result = watch { (sent: $0 / 5 + 1, received: $0 < 2 ? 0 : $0 < 6 ? 1 : 2) }
        precondition(result.action == .stable && result.second == 6 && result.answered)
        // A healthy server with nothing to send still answers the data it
        // gets with a keepalive, ten seconds later at most.
        result = watch { (sent: $0 < 2 ? 0 : 1, received: $0 < 12 ? 0 : 1) }
        precondition(result.action == .stable && result.second == 15 && result.answered)
        // Counters that restart say nothing about older packets.
        result = watch { $0 < 14 ? (sent: 100 + $0, received: 50) : (sent: 1, received: 0) }
        precondition(result.action == .stable && result.second == 15)

        // The device slept: no verdict on that time, the watch starts over.
        var asleep = WireGuardInitialWatch(nowMs: 0)
        precondition(asleep.observe(sent: 1, received: 0, nowMs: 1_000) == .probe)
        precondition(asleep.observe(sent: 2, received: 0, nowMs: 2_000) == .wait)
        precondition(asleep.observe(sent: 9, received: 0, nowMs: 600_000) == .probe)
        precondition(asleep.observe(sent: 10, received: 0, nowMs: 601_000) == .wait)
        for second in UInt64(602)...614 {
            let action = asleep.observe(sent: 10, received: 0, nowMs: second * 1_000)
            precondition(action == (second == 605 || second == 610 ? .probe : .wait))
        }
        precondition(asleep.observe(sent: 10, received: 0, nowMs: 615_000) == .frozen)
    }

    private static func silentHandshakes() {
        var handshakes = WireGuardSilentHandshakes()
        precondition(!handshakes.observe(handshake: 1_000, received: 5))
        precondition(!handshakes.observe(handshake: 1_000, received: 5))
        // The engine renews its keys because its data stays unanswered.
        precondition(handshakes.observe(handshake: 1_016, received: 5))
        precondition(!handshakes.observe(handshake: 1_016, received: 5))
        // Data came in between, or the keys simply reached their age.
        precondition(!handshakes.observe(handshake: 1_032, received: 6))
        precondition(!handshakes.observe(handshake: 1_152, received: 6))
        precondition(handshakes.observe(handshake: 1_251, received: 6))
        precondition(!handshakes.observe(handshake: 1_351, received: 6))
        // The clock was set back: nothing to compare until the next one.
        precondition(!handshakes.observe(handshake: 1_200, received: 6))
        precondition(handshakes.observe(handshake: 1_216, received: 6))
    }

    private static func recoveryWindow() {
        /// When Automatic leaves the silent protocol, within a minute.
        func leaves(_ sent: (UInt64) -> Int64) -> UInt64? {
            var window = WireGuardRecoveryWindow(nowMs: 50_000)
            for second in UInt64(1)...60 {
                if window.expired(sent: sent(second), nowMs: 50_000 + second * 1_000) { return second }
            }
            return nil
        }
        precondition(leaves { Int64($0) } == 21)
        // One packet is enough; traffic that starts late has its own window.
        precondition(leaves { $0 < 2 ? 0 : 1 } == 21)
        precondition(leaves { $0 < 12 ? 0 : Int64($0) } == 31)
        // Nothing was sent: the silence proves nothing.
        precondition(leaves { _ in 7 } == nil)
        // Counters that restart say nothing about older packets.
        precondition(leaves { $0 < 14 ? 100 + Int64($0) : 1 } == nil)

        // The device slept, or the network was gone: the wait starts over.
        var asleep = WireGuardRecoveryWindow(nowMs: 0)
        precondition(!asleep.expired(sent: 1, nowMs: 1_000))
        precondition(!asleep.expired(sent: 2, nowMs: 2_000))
        for second in UInt64(600)...619 {
            precondition(!asleep.expired(sent: Int64(second), nowMs: second * 1_000))
        }
        precondition(asleep.expired(sent: 620, nowMs: 620_000))
    }

    private static func stealthEntry(_ address: String) -> JSONValue {
        let publicKey = Data(repeating: 1, count: 32).base64EncodedString().dropLast()
        let map: [String: JSONValue] = [
            "type": .string("vless-reality-raw"), "port": .int(443),
            "address": .string(address), "persistentKeepalive": .int(25),
            "maxParallelConnections": .int(2), "fingerprint": .string("chrome"),
            "uuid": .string(UUID().uuidString.lowercased()), "serverName": .string("example.org"),
            "publicKey": .string(String(publicKey)), "shortId": .string("")
        ]
        precondition(StealthProfile.decode(map) != nil)
        return .object(map)
    }

    /// What follows a tunnel frozen right after its proof.
    private static func frozenSuccession() throws {
        let first = stealthEntry("192.0.2.1")
        let second = stealthEntry("2001:db8::1")
        let third = stealthEntry("192.0.2.2")
        let binding: [String: JSONValue] = [
            "accountId": .string("owner"), "deviceId": .string("phone"), "endpoint": .string("192.0.2.3:51820")
        ]
        func stealth(_ entry: JSONValue, expiry: Int64 = Int64.max) -> TunnelRequest {
            var args = binding
            args["stealth"] = entry
            return TunnelRequest(method: "wireguard.connectStealth", args: .object(args), secret: .object([
                "stealthCandidates": .array([first, second, third]), "stealthValidUntil": .int(expiry),
                "stealthAutomatic": .bool(true)
            ]))
        }

        // Stealth: the entry after the one in use, among those usable now.
        var next = StealthReplay(stealth(first))!.following(ipv6: true)
        precondition(next.index == 1 && next.count == 3)
        next = StealthReplay(stealth(first))!.following(ipv6: false)
        precondition(next.index == 1 && next.count == 2)
        next = StealthReplay(stealth(third))!.following(ipv6: true)
        precondition(next.index == 0 && next.count == 3)
        // New entries received right after the connection keep that position.
        let update = TunnelRequest(method: "wireguard.updateStealthEntries", args: .object(binding),
                                   secret: .object([
                                       "stealthCandidates": .array([third, first, second]),
                                       "stealthValidUntil": .int(Int64.max)
                                   ]))
        let updated = try StealthReplay(stealth(first))!.replacingEntries(update)
        precondition(updated?.plan.following(ipv6: true).index == 2)
        precondition(updated?.plan.request(index: 2, ipv6: true)?.request.args?["stealth"] == second)
        precondition(updated?.plan.request(at: .afterCurrent, ipv6: true)?.request.args?["stealth"] == second)
        let failed = StealthReplay.Cursor.following(stealth(third))
        precondition(updated?.plan.request(at: failed, ipv6: true)?.request.args?["stealth"] == first)
        let absent = StealthReplay.Cursor.following(stealth(stealthEntry("192.0.2.4")))
        precondition(updated?.plan.request(at: absent, ipv6: true)?.request.args?["stealth"] == third)
        // Identical entries must not loop on the first one. A different
        // credential for the same address remains a separate attempt.
        let sibling = stealthEntry("192.0.2.1")
        var repeated = update
        repeated.secret = .object(["stealthCandidates": .array([first, first, sibling, third]),
                                   "stealthValidUntil": .int(Int64.max)])
        let unique = try StealthReplay(stealth(first))!.replacingEntries(repeated)!.plan
        let different = unique.request(at: .afterCurrent, ipv6: false)!
        precondition(different.count == 3 && different.request.args?["stealth"] == sibling)
        let afterSibling = unique.request(at: .following(different.request), ipv6: false)
        precondition(afterSibling?.request.args?["stealth"] == third)

        // A change of IPv6 support alone does not restart the rotation.
        // With the third entry active, gaining IPv6 selects the fourth,
        // losing it wraps to the first, regardless of the initial list.
        let fourth = stealthEntry("2001:db8::2")
        for before in [true, false] {
            for after in [true, false] {
                var relay = stealth(third)
                var fields = relay.secret!.objectValue!
                fields["stealthCandidates"] = .array([first, second, third, fourth])
                relay.secret = .object(fields)
                let provider = PacketTunnelProvider(), recovery = WireGuardRecovery()
                provider.currentPhase = .tunnel
                provider.currentOwner = .stealth
                provider.pathObserver.current.supportsIPv6 = before
                recovery.finished(relay, reply: .success(relay.id), provider: provider)
                recovery.frozen(provider, generation: 1, received: 0, path: provider.pathObserver.current)
                // Toggle support at the final status read, after selection.
                provider.wireGuard.onRead = { [weak provider] count in
                    if count == 3 { provider?.pathObserver.current.supportsIPv6 = after }
                }
                provider.workQueue.advance()
                if before != after {
                    precondition(provider.attempts.isEmpty)
                    provider.workQueue.advance()
                }
                precondition(provider.attempts.count == 1)
                precondition(provider.attempts.first?.args?["stealth"] == (after ? fourth : first))
            }
        }

        // Automatic: a direct connect carries the stages that follow it.
        let direct = TunnelRequest(method: "wireguard.connect", args: .object(binding),
                                   secret: .object(["privateKey": .string("first")]))
        let amnezia = TunnelRequest(method: "wireguard.connectAmneziaWg", args: .object(binding),
                                    secret: .object(["privateKey": .string("second")]))
        precondition(direct.automaticStages.isEmpty)
        let message = direct.handingOver([amnezia, stealth(first), stealth(second)])
        let received = try TunnelRequest.decode(message.encoded())
        precondition(received.id == direct.id && received.args == direct.args && !received.isSafeStart)
        precondition(received.automaticStages.map { $0.method } ==
            ["wireguard.connectAmneziaWg", "wireguard.connectStealth"])
        precondition(stealth(first).handingOver([direct]).automaticStages.isEmpty)

        // Each direct attempt keeps the others, without nesting them, and
        // the protocol left comes last.
        let plan = StealthReplay(received)!
        next = plan.following(ipv6: true)
        precondition(next.index == 0 && next.count == 5)
        let methods = (0..<5).map { plan.request(index: $0, ipv6: true)!.request.method }
        precondition(methods == ["wireguard.connectAmneziaWg", "wireguard.connectStealth",
                                 "wireguard.connectStealth", "wireguard.connectStealth", "wireguard.connect"])
        precondition(plan.request(index: 2, ipv6: true)?.request.args?["stealth"] == second)
        let moved = plan.request(index: 0, ipv6: true)!.request
        precondition(moved.secret?["privateKey"] == .string("second"))
        precondition(moved.automaticStages.map { $0.method } == ["wireguard.connectStealth", "wireguard.connect"])
        precondition(moved.automaticStages.allSatisfy { $0.secret?["automaticStages"] == nil })
        precondition(plan.request(index: 4, ipv6: true)?.request.secret == received.secret)
        precondition(StealthReplay(moved)!.request(index: 0, ipv6: true)?.request.args?["stealth"] == first)
        // It is also the last one when IPv6 comes or goes in the meantime.
        for ipv6 in [true, false] {
            let left = plan.request(index: StealthReplay.last, ipv6: ipv6)!
            precondition(left.request.secret == received.secret && left.count == (ipv6 ? 5 : 4))
        }
        precondition(plan.request(index: StealthReplay.last - 1, ipv6: true) == nil)

        // Expired entries leave only the direct protocols; a protocol chosen
        // by the user has nothing after it.
        let expired = StealthReplay(direct.handingOver([amnezia, stealth(first, expiry: 1)]))!
        precondition(expired.following(ipv6: true).count == 2)
        precondition(expired.request(index: StealthReplay.last, ipv6: true)?.request.method == direct.method)
        precondition(StealthReplay(direct)!.following(ipv6: true).count == 0)

        // The app, rather than the extension, fell back to AmneziaWG on
        // network A. The previous direct protocol can return only on B.
        for remaining in [[], [stealth(first, expiry: 1)], [stealth(first)]] {
            let deferred = amnezia.handingOver(remaining, onRoaming: direct)
            var fallback = StealthReplay(try TunnelRequest.decode(deferred.encoded()))!
            precondition(deferred.hasRoamingStage)
            // Runner can see B first while prepare starts the provider.
            // Activate the reserve before sending the direct connect.
            let moved = try TunnelRequest.decode(deferred.afterRoaming()!.encoded())
            var preparedOnB = StealthReplay(moved)!
            preparedOnB.networkChanged() // the provider sees the same move later
            precondition(preparedOnB.request(index: 0, ipv6: true)?.request.method == direct.method)
            if let attempt = fallback.request(index: 0, ipv6: true) {
                precondition(attempt.request.method != direct.method)
                // A failed rotation on A can retry the original protocol.
                let retry = fallback.request(index: StealthReplay.last, ipv6: true)!
                precondition(retry.request.hasRoamingStage)
            }
            fallback.networkChanged()
            fallback.networkChanged() // repeated notifications are idempotent
            var window = WireGuardRecoveryWindow(nowMs: 0)
            for second in 1...21 {
                let past = window.expired(sent: Int64(second), nowMs: UInt64(second) * 1_000)
                precondition(past == (second == 21))
            }
            let nextStage = fallback.following(ipv6: true)
            precondition(nextStage.count > 1)
            let restored = fallback.request(index: nextStage.index, ipv6: true)!.request
            precondition(restored.method == direct.method && !restored.hasRoamingStage)
            precondition(restored.secret?["privateKey"] == direct.secret?["privateKey"])
            precondition(restored.automaticStages.last?.method == amnezia.method)
            precondition(fallback.request(index: StealthReplay.last, ipv6: true)?.request.method == amnezia.method)
        }
        var manual = StealthReplay(amnezia)!
        manual.networkChanged()
        precondition(manual.following(ipv6: true).count == 0)

        // The same change can arrive at either side of the provider's
        // connect. A frozen proof must give way in both orderings.
        let deferred = amnezia.handingOver([], onRoaming: direct)
        for timing in ["before", "after", "reset", "none"] {
            let provider = PacketTunnelProvider()
            let recovery = WireGuardRecovery()
            provider.currentPhase = .standby
            if timing == "before" || timing == "reset" {
                recovery.networkChanged()
                recovery.pathChanged(provider)
            }
            if timing == "reset" { recovery.reset(provider) }
            provider.currentPhase = .tunnel
            recovery.finished(deferred, reply: .success(deferred.id), provider: provider)
            if timing == "after" { recovery.networkChanged() }
            recovery.frozen(provider, generation: 1, received: 0, path: provider.pathObserver.current)
            provider.workQueue.advance()
            let moved = timing == "before" || timing == "after"
            precondition(provider.attempts.map { $0.method } == (moved ? [direct.method] : []))
            precondition(provider.isRecovering == !moved)
        }

        // A message too large for the provider goes out without its stages.
        let large = TunnelRequest(method: "wireguard.connectAmneziaWg",
                                  args: .string(String(repeating: "x", count: TunnelIPC.maximumMessageBytes)),
                                  secret: .object([:]))
        precondition(direct.handingOver([large]).automaticStages.isEmpty)
        let bounded = direct.handingOver([stealth(first)], onRoaming: large)
        precondition(!bounded.hasRoamingStage && bounded.automaticStages.count == 1)

        // A live Automatic relay keeps rotating its entries. If they
        // expire, try both direct protocols, no matter who chose Stealth.
        let fromRunner = stealth(first).reservingAmnezia(amnezia)
        let fromExtension = plan.request(index: 1, ipv6: true)!.request
        let skipped = direct.handingOver([stealth(first)], onRoaming: amnezia)
        let fromFiltered = StealthReplay(skipped)!.request(index: 0, ipv6: true)!.request
        for relay in [fromRunner, fromExtension, fromFiltered] {
            let active = StealthReplay(try TunnelRequest.decode(relay.encoded()))!
            precondition(active.following(ipv6: true).count == 3)
            let rotated = active.request(index: 2, ipv6: true)!.request
            precondition(rotated.method == relay.method && rotated.args?["stealth"] == third)
            var stale = rotated
            var fields = stale.secret!.objectValue!
            fields["stealthValidUntil"] = .int(1)
            stale.secret = .object(fields)
            let entriesExpired = StealthReplay(stale)!
            let primary = entriesExpired.request(index: 0, ipv6: true)!
            let alternate = entriesExpired.request(index: 1, ipv6: true)!
            precondition(entriesExpired.request(at: .afterCurrent, ipv6: true)?.request.method == direct.method)
            precondition(entriesExpired.request(at: failed, ipv6: true)?.request.method == direct.method)
            let failedDirect = StealthReplay.Cursor.following(primary.request)
            precondition(entriesExpired.request(at: failedDirect, ipv6: true)?.request.method == amnezia.method)
            let failedAlternate = StealthReplay.Cursor.following(alternate.request)
            precondition(entriesExpired.request(at: failedAlternate, ipv6: true)?.request.method == direct.method)
            precondition(primary.count == 2 && primary.request.method == direct.method)
            precondition(primary.request.args?["stealth"] == nil && primary.request.secret?["stealthCandidates"] == nil)
            precondition(primary.request.automaticStages.map { $0.method } == [amnezia.method])
            precondition(alternate.request.method == amnezia.method)
            precondition(alternate.request.secret?["privateKey"] == amnezia.secret?["privateKey"])
            precondition(alternate.request.automaticStages.map { $0.method } == [direct.method])
            precondition(alternate.request.automaticStages[0].secret?["automaticStages"] == nil)
        }
        var explicit = stealth(first, expiry: 1)
        var fields = explicit.secret!.objectValue!
        fields["stealthAutomatic"] = .bool(false)
        explicit.secret = .object(fields)
        precondition(explicit.reservingAmnezia(amnezia).secret == explicit.secret)
        precondition(StealthReplay(explicit)!.request(index: 0, ipv6: true) == nil)
    }

    private static func wakeKeepsBlockedOwner() {
        let provider = PacketTunnelProvider(), recovery = WireGuardRecovery()
        let current = TunnelRequest(method: "wireguard.connectAmneziaWg", secret: .object([:]))
        provider.currentPhase = .tunnel
        recovery.finished(current, reply: .success(current.id), provider: provider)
        provider.blockOwner(.wireguard)
        // A failed solicitation calls pathChanged even when the attachment
        // is unchanged. Only the current protocol recovered here.
        provider.wireGuard.samples = [.object(["received": .int(10)]), .object(["received": .int(11)])]
        recovery.pathChanged(provider)
        precondition(provider.isRecovering && provider.blocked == [.wireguard])
        provider.workQueue.advance()
        precondition(!provider.isRecovering && provider.attempts.isEmpty)
        precondition(provider.blocked == [.wireguard] && provider.unblocked.isEmpty)
        recovery.reset(provider)
        precondition(provider.blocked.isEmpty)
    }

    private static func latePeerReply() {
        let next = TunnelRequest(method: "wireguard.connect", secret: .object([:]))
        let current = TunnelRequest(method: "wireguard.connectAmneziaWg",
                                    secret: .object([:])).handingOver([next])
        let frozen = JSONValue.object(["receivedMessages": .int(8)])
        let resumed = JSONValue.object(["receivedMessages": .int(9)])
        let handshake = JSONValue.object(["receivedMessages": .int(8), "latestHandshake": .int(5_000)])
        func run(_ samples: [JSONValue], replaced: Bool = false) -> PacketTunnelProvider {
            let provider = PacketTunnelProvider(), recovery = WireGuardRecovery()
            provider.currentPhase = .tunnel
            provider.wireGuard.samples = samples
            recovery.finished(current, reply: .success(current.id), provider: provider)
            recovery.frozen(provider, generation: 1, received: 8, path: provider.pathObserver.current)
            if replaced { provider.wireGuard.generation += 1 }
            provider.workQueue.advance()
            provider.workQueue.advance()
            precondition(!provider.isRecovering)
            return provider
        }

        // Arrival before the queued callback, at observation, immediately
        // before replacement, or after a transient missing status sample.
        for samples in [[resumed], [frozen, resumed], [frozen, frozen, resumed],
                        [frozen, frozen, .null, resumed]] {
            let provider = run(samples)
            precondition(provider.attempts.isEmpty && provider.blocked.isEmpty)
            precondition(provider.currentOwner == .amneziawg && provider.unblocked == [.amneziawg])
            precondition(provider.wireGuard.watches == 1)
        }
        let replaced = run([frozen], replaced: true)
        precondition(replaced.attempts.isEmpty && replaced.unblocked.isEmpty && replaced.blocked.isEmpty)
        for last in [frozen, handshake] {
            let provider = run([frozen, frozen, last])
            precondition(provider.attempts.map { $0.method } == [next.method])
            precondition(provider.blocked == [.amneziawg] && provider.unblocked.isEmpty)
        }
    }

    private static func recoveryCandidates() throws {
        let ipv4 = stealthEntry("192.0.2.1")
        let ipv6 = stealthEntry("2001:db8::1")
        let binding: [String: JSONValue] = [
            "accountId": .string("owner"), "deviceId": .string("phone"), "endpoint": .string("192.0.2.3:51820")
        ]
        func plan(_ expiry: Int64, automatic: Bool) -> StealthReplay {
            let request = TunnelRequest(method: "wireguard.connectStealth", args: .object(binding),
                                        secret: .object([
                                            "stealthCandidates": .array([ipv4, ipv6]),
                                            "stealthValidUntil": .int(expiry),
                                            "stealthAutomatic": .bool(automatic)
                                        ]))
            return StealthReplay(request)!
        }
        let current = plan(Int64.max, automatic: false)
        precondition(current.request(index: 1, ipv6: true)?.request.args?["stealth"] == ipv6)
        precondition(current.request(index: 1, ipv6: false)?.request.args?["stealth"] == ipv4)
        precondition(plan(0, automatic: false).request(index: 0, ipv6: true) == nil)
        var clear = TunnelRequest(method: "wireguard.updateStealthEntries",
                                  args: .object(binding), secret: .object([
                                      "stealthCandidates": .array([]), "stealthValidUntil": .int(0)
                                  ]))
        let cleared = try current.replacingEntries(clear)
        precondition(cleared?.changed == true)
        precondition(cleared?.plan.request(index: 0, ipv6: true) == nil)
        let repeated = try cleared?.plan.replacingEntries(clear)
        precondition(repeated?.changed == false)
        clear.secret = .object(["stealthCandidates": .array([ipv4]), "stealthValidUntil": .int(Int64.max)])
        let restored = try cleared?.plan.replacingEntries(clear)
        precondition(restored?.changed == true)
        precondition(restored?.plan.request(index: 0, ipv6: true)?.request.args?["stealth"] == ipv4)
        clear.args = .object(["accountId": .string("other")])
        let unbound = try current.replacingEntries(clear)
        precondition(unbound == nil)
        let fallback = plan(0, automatic: true).request(index: 0, ipv6: true)
        precondition(fallback?.request.method == "wireguard.connect" && fallback?.request.args?["stealth"] == nil)
    }

    private static func ipc() throws {
        let message = TunnelRequest(method: "wireguard.prepareConnection",
                                    args: .object(["killSwitch": .bool(false)]))
        let decoded = try TunnelRequest.decode(message.encoded())
        precondition(decoded.isSafeStart && decoded.args?["killSwitch"] == .bool(false))
        var invalid = message
        invalid.method = "wireguard.connect"
        precondition(!invalid.isSafeStart)
        invalid = message
        invalid.secret = .object([:])
        precondition(!invalid.isSafeStart)
        invalid = message
        invalid.args = .object(["stealth": .object([:])])
        precondition(!invalid.isSafeStart)
        do {
            _ = try TunnelRequest.decode(Data(count: TunnelIPC.maximumMessageBytes + 1))
            preconditionFailure("oversized message accepted")
        } catch TunnelIPCError.messageTooLarge {}
        let sample = TunnelSessionStatus(
            owner: .stealth, phase: .tunnel, killSwitch: false, ipv4Only: true,
            engineRunning: true, peerHealthy: false, connectInFlight: false, relayPort: nil,
            received: 10, sent: 20, latestHandshake: 1_800_000_000_000,
            recovering: true, stealthRecoveryStalled: true,
            replacedOwner: .wireguard, blockedOwners: [.wireguard, .amneziawg], networkChanges: 3
        )
        let data = try JSONEncoder().encode(sample)
        let result = try JSONDecoder().decode(JSONValue.self, from: data)
        precondition(result["latestHandshake"]?.intValue == 1_800_000_000_000)
        precondition(result["stealthRecoveryStalled"] == .bool(true) && result["relayPort"] == nil)
        precondition(result["replacedOwner"] == .string("wireguard"))
        precondition(result["blockedOwners"] == .array([.string("wireguard"), .string("amneziawg")]))
        precondition(result["networkChanges"]?.intValue == 3)
        // An extension started before an update of the app sends no count.
        var older = sample
        older.networkChanges = nil
        let received = try JSONDecoder().decode(TunnelSessionStatus.self, from: JSONEncoder().encode(older))
        precondition(received == older)
        let failure = TunnelError("network_protection_failed")
        precondition(TunnelError(nsError: failure.nsError)?.code == failure.code)
    }
}

// Only the provider boundary is simulated. The recovery, its queue
// callbacks and the sealed plan all use production code.
final class WireGuardProbe {
    func stop() {}
    func tick() {}
}

final class PacketTunnelProvider {
    static let cancellableMethods: Set<String> = ["wireguard.connect", "wireguard.connectAmneziaWg",
                                                 "wireguard.connectStealth"]
    struct Path { var current = PathObserver.State(satisfied: true) }
    final class Peer {
        var samples = [JSONValue]()
        var generation: UInt64 = 1
        var watches = 0
        var onRead: ((Int) -> Void)?
        private var reads = 0
        func isRunning(generation id: UInt64) -> Bool { id == generation }
        func trafficStatistics() -> JSONValue {
            reads += 1
            onRead?(reads)
            return samples.isEmpty ? .object(["receivedMessages": .int(0)]) : samples.removeFirst()
        }
        func recoveryProbe() -> WireGuardProbe? { nil }
        func watchTrafficAgain() { watches += 1 }
    }
    final class Queue {
        private var pending = [() -> Void]()
        func asyncAfter(deadline: DispatchTime, execute: @escaping () -> Void) { pending.append(execute) }
        func advance() {
            let batch = pending
            pending.removeAll()
            batch.forEach { $0() }
        }
    }

    var pathObserver = Path()
    let wireGuard = Peer()
    let workQueue = Queue()
    var attempts = [TunnelRequest]()
    var blocked = [TunnelOwner]()
    var unblocked = [TunnelOwner]()
    var currentPhase: TunnelPhase = .standby
    var currentOwner: TunnelOwner = .amneziawg
    var isRecovering = false
    var isStopping = false

    func setRecovery(owner: TunnelOwner?, stalled: Bool = false) { isRecovering = owner != nil }
    func route(_ request: TunnelRequest) -> TunnelReply {
        attempts.append(request)
        switch request.method {
        case "wireguard.connect": currentOwner = .wireguard
        case "wireguard.connectAmneziaWg": currentOwner = .amneziawg
        case "wireguard.connectStealth": currentOwner = .stealth
        default: preconditionFailure("Unexpected recovery method")
        }
        return .success(request.id)
    }
    func forgetAutomaticMoves() { blocked.removeAll() }
    func replaceOwner(_ owner: TunnelOwner) {}
    func unblockOwner(_ owner: TunnelOwner) { unblocked.append(owner) }
    func blockOwner(_ owner: TunnelOwner) { blocked.append(owner) }
    func updatePeerHealth(_ healthy: Bool) {}
}
