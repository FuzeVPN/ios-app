// SPDX-License-Identifier: MPL-2.0
//
// Shared app extension for WireGuard, AmneziaWG, Stealth and OpenVPN.
// Each session starts with a non-secret preparation request. Only the
// in-memory provider message following it can start an engine. Between
// attempts the provider claims both IP families and drains the interface.

import Darwin
import Foundation
import Network
import NetworkExtension
import os

final class PacketTunnelProvider: NEPacketTunnelProvider, TunnelHost {
    static let settingsTimeout: TimeInterval = 20
    static let stopTimeout: TimeInterval = 10

    let localTrace: LocalTrace
    let options = SessionOptionsStore(SessionProtection.failClosed)
    let cancellation = ConnectCancellation()
    let recovery = WireGuardRecovery()
    let drain = StandbyDrain()
    let pathObserver = PathObserver()
    let workQueue = DispatchQueue(label: "com.fuzevpn.ios.tunnel.work", qos: .userInitiated)
    let statusQueue = DispatchQueue(label: "com.fuzevpn.ios.tunnel.status", qos: .userInitiated,
                                    attributes: .concurrent)
    private let settingsQueue = DispatchQueue(label: "com.fuzevpn.ios.tunnel.settings", qos: .userInitiated)

    // Created once in init, after super.init (they refer to the provider).
    private(set) var resolver: DirectResolver!
    private(set) var relay: ApiRelay!
    private(set) var domainRoutes: SplitDomainRoutes!
    private(set) var wireGuard: WireGuardController!
    private(set) var openVpn: OpenVpnController!

    // Session state, guarded by `stateLock`.
    let stateLock = NSLock()
    private(set) var owner: TunnelOwner = .none
    private(set) var phase: TunnelPhase = .standby
    private(set) var engineRunning = false
    private(set) var peerHealthy: Bool?
    var connectInFlight = false
    var pendingSerial = 0
    var stopping = false
    private var standbyEpoch: UInt64 = 0
    private(set) var recoveringOwner: TunnelOwner?
    private(set) var stealthRecoveryStalled = false
    /// The engine the application connected, once Automatic has left it.
    private(set) var replacedOwner: TunnelOwner?
    /// Direct protocols that froze after a handshake on the current network,
    /// where another one then connected, until their data passes again.
    private(set) var blockedOwners: [TunnelOwner] = []
    /// Changes of physical attachment since this process started.
    private(set) var networkChanges = 0
    private var lastStandbyPlan: RoutePlan?
    private(set) var appliedDns: [String] = []
    /// Interface addresses of the last settings applied without error.
    private(set) var appliedIpv4: [String] = []
    private(set) var appliedIpv6: [String] = []
    private var cachedUtun: Int32 = -1
    var apiAddresses: (addresses: [String], at: UInt64)?
    /// "wireguard" or "openvpn" while a cancellable request is served.
    var cancellableFamily: String?

    override init() {
        // Some engine sockets are written from native threads.
        _ = signal(SIGPIPE, SIG_IGN)
        let directory = ExtensionStorage.directory()
        localTrace = LocalTrace(directory: directory)
        super.init()
        let resolver = DirectResolver(interfaceIndex: { [unowned self] in self.physicalInterfaceIndex() })
        self.resolver = resolver
        relay = ApiRelay(physicalInterface: { [unowned self] in self.pathObserver.physicalInterface })
        domainRoutes = SplitDomainRoutes(resolver: resolver)
        openVpn = OpenVpnController(host: self)
        wireGuard = WireGuardController(host: self, services: WireGuardServices(
            trace: localTrace,
            resolver: resolver,
            domainRoutes: domainRoutes,
            options: options,
            cancellation: cancellation,
            sessionOwner: { [unowned self] in self.currentOwner },
            sessionPhase: { [unowned self] in self.currentPhase },
            isOpenVpnRunning: { [unowned self] in self.openVpn.isEngineRunning },
            stopOpenVpn: { [unowned self] in self.stopController(self.openVpn) },
            currentPath: { [unowned self] in self.pathObserver.current },
            recoverPath: { [unowned self] in self.recoverPath() },
            isRecovering: { [unowned self] in self.isRecovering },
            recoverFrozen: { [unowned self] in self.recoverFrozen($0) },
            unblockOwner: { [unowned self] in self.unblockOwner($0) }
        ))
    }

    var controllers: [EngineController] { [wireGuard, openVpn] }

    var currentOwner: TunnelOwner {
        stateLock.lock()
        defer { stateLock.unlock() }
        return owner
    }

    var currentPhase: TunnelPhase {
        stateLock.lock()
        defer { stateLock.unlock() }
        return phase
    }

    var isRecovering: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return recoveringOwner != nil
    }

    func setOwner(_ newOwner: TunnelOwner) {
        stateLock.lock()
        owner = newOwner
        stateLock.unlock()
    }

    /// Stops one controller's engine and waits (bounded).
    @discardableResult
    func stopController(_ controller: EngineController) -> Bool {
        let done = DispatchSemaphore(value: 0)
        controller.stopEngine { done.signal() }
        guard done.wait(timeout: .now() + PacketTunnelProvider.stopTimeout) == .success,
              !controller.isEngineRunning else {
            TunnelLog.provider.error("provider engine_stop_timeout")
            return false
        }
        return true
    }

    // MARK: TunnelHost

    func utunFileDescriptor() -> Int32? {
        stateLock.lock()
        let cached = cachedUtun
        stateLock.unlock()
        if cached >= 0 && PacketTunnelProvider.interfaceName(of: cached) != nil { return cached }
        let found = fz_find_utun_fd()
        guard found >= 0 else { return nil }
        stateLock.lock()
        cachedUtun = found
        stateLock.unlock()
        return found
    }

    private static func interfaceName(of fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 64)
        let result = buffer.withUnsafeMutableBufferPointer { pointer -> Int32 in
            guard let base = pointer.baseAddress else { return -1 }
            return fz_utun_name(fd, base, UInt32(pointer.count))
        }
        guard result == 0 else { return nil }
        return buffer.withUnsafeBufferPointer { pointer -> String? in
            guard let base = pointer.baseAddress else { return nil }
            let name = String(cString: base)
            return name.isEmpty ? nil : name
        }
    }

    func utunInterfaceName() -> String? {
        guard let fd = utunFileDescriptor() else { return nil }
        return PacketTunnelProvider.interfaceName(of: fd)
    }

    func applyNetworkSettings(_ settings: NEPacketTunnelNetworkSettings?, completion: @escaping (Error?) -> Void) {
        stateLock.lock()
        lastStandbyPlan = nil
        stateLock.unlock()
        applySerialized(settings, completion: completion)
    }

    /// Applies settings one at a time; completions run on NE's queue.
    private func applySerialized(_ settings: NEPacketTunnelNetworkSettings?,
                                 completion: @escaping (Error?) -> Void) {
        settingsQueue.async { [weak self] in
            guard let self = self, !self.isStopping else {
                completion(NSError(domain: TunnelIPC.errorDomain, code: Int(ECANCELED)))
                return
            }
            let done = DispatchSemaphore(value: 0)
            let servers = settings?.dnsSettings?.servers ?? []
            let ipv4 = settings?.ipv4Settings?.addresses ?? []
            let ipv6 = settings?.ipv6Settings?.addresses ?? []
            self.setTunnelNetworkSettings(settings) { [weak self] error in
                if error == nil, let self = self {
                    self.stateLock.lock()
                    self.appliedDns = servers
                    self.appliedIpv4 = ipv4
                    self.appliedIpv6 = ipv6
                    self.stateLock.unlock()
                }
                completion(error)
                done.signal()
            }
            if done.wait(timeout: .now() + PacketTunnelProvider.settingsTimeout) == .timedOut {
                TunnelLog.provider.error("provider settings_timeout")
            }
        }
    }

    func enterStandby(completion: @escaping (TunnelError?) -> Void) {
        let plan = RoutePlanner.standbyPlan()
        stateLock.lock()
        let unchanged = lastStandbyPlan == plan
        stateLock.unlock()
        if unchanged {
            markStandby()
            completion(nil)
            return
        }
        applySerialized(RoutePlanner.networkSettings(plan)) { [weak self] error in
            guard let self = self else {
                completion(TunnelError("tunnel_failure"))
                return
            }
            if let error = error {
                TunnelLog.provider.error("provider standby_settings_failed")
                completion(PacketTunnelProvider.settingsFailure(error))
                return
            }
            self.stateLock.lock()
            self.lastStandbyPlan = plan
            self.stateLock.unlock()
            self.markStandby()
            completion(nil)
        }
    }

    /// network_protection_failed with the `setTunnelNetworkSettings` error.
    static func settingsFailure(_ error: Error) -> TunnelError {
        WireGuardFailure.networkProtectionFailure(osError: (error as NSError).code).error()
    }

    private func markStandby() {
        stateLock.lock()
        let currentOwner = owner
        stateLock.unlock()
        updateSession(owner: currentOwner, phase: .standby, engineRunning: false)
        updatePeerHealth(nil)
    }

    /// Standby re-application from the provider's own handlers; waits.
    func enterStandbyAndWait() -> TunnelError? {
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result: TunnelError?
        enterStandby { error in
            lock.lock()
            result = error
            lock.unlock()
            done.signal()
        }
        guard done.wait(timeout: .now() + PacketTunnelProvider.settingsTimeout + 1) == .success else {
            return WireGuardFailure.networkProtectionFailure(osError: Int(ETIMEDOUT)).error()
        }
        lock.lock()
        defer { lock.unlock() }
        return result
    }

    var protection: TunnelProtectionSettings {
        options.current.settings
    }

    func updateSession(owner newOwner: TunnelOwner, phase newPhase: TunnelPhase, engineRunning running: Bool) {
        stateLock.lock()
        if stopping {
            stateLock.unlock()
            return
        }
        owner = newOwner
        phase = newPhase
        engineRunning = running
        if !running { peerHealthy = nil }
        stateLock.unlock()
        if newPhase == .standby {
            // Drain only in standby: no engine reads the utun.
            if let fd = utunFileDescriptor() { drain.start(fileDescriptor: fd) }
        } else {
            drain.stop()
        }
        if newPhase == .tunnel {
            // The control plane is reachable through the tunnel again.
            relay.deactivate()
            clearApiAddresses()
        }
    }

    func setRecovery(owner: TunnelOwner?, stalled: Bool = false) {
        stateLock.lock()
        recoveringOwner = owner
        stealthRecoveryStalled = stalled
        stateLock.unlock()
    }

    private func recoverPath() {
        // Not behind a connect on the work queue: the application must not
        // read the blockages of the previous network meanwhile.
        forgetBlockedOwners()
        workQueue.async { [weak self] in
            guard let self = self else { return }
            self.recovery.pathChanged(self)
        }
    }

    private func recoverSilence() {
        workQueue.async { [weak self] in
            // A connect queued before may have replaced the silent engine.
            guard let self = self, self.isPeerSilent else { return }
            self.recovery.silent(self)
        }
    }

    private func recoverFrozen(_ generation: UInt64) {
        workQueue.async { [weak self] in
            guard let self = self, self.wireGuard.isRunning(generation: generation) else { return }
            self.recovery.frozen(self)
        }
    }

    // MARK: Automatic moves, reported by session.status

    /// Only the first engine is one the application knows it connected.
    func replaceOwner(_ previous: TunnelOwner) {
        stateLock.lock()
        if replacedOwner == nil { replacedOwner = previous }
        stateLock.unlock()
    }

    func blockOwner(_ left: TunnelOwner) {
        stateLock.lock()
        if !blockedOwners.contains(left) { blockedOwners.append(left) }
        stateLock.unlock()
    }

    /// Only data ends a blockage: a frozen path still lets the handshakes
    /// through.
    func unblockOwner(_ working: TunnelOwner) {
        stateLock.lock()
        blockedOwners.removeAll { $0 == working }
        stateLock.unlock()
    }

    func forgetBlockedOwners() {
        stateLock.lock()
        blockedOwners = []
        stateLock.unlock()
    }

    /// Another physical attachment. A status must never carry the blockages
    /// of the previous one with the new count.
    private func countNetworkChange() {
        stateLock.lock()
        networkChanges &+= 1
        blockedOwners = []
        stateLock.unlock()
    }

    func forgetAutomaticMoves() {
        stateLock.lock()
        replacedOwner = nil
        blockedOwners = []
        stateLock.unlock()
    }

    func updatePeerHealth(_ healthy: Bool?) {
        stateLock.lock()
        let stalled = healthy == false && peerHealthy != false &&
            owner.isWireGuardFamily && phase == .tunnel && recoveringOwner == nil
        peerHealthy = healthy
        stateLock.unlock()
        if stalled { recoverSilence() }
    }

    func trace(area: String, event: String, code: String?) {
        localTrace.record(area: area, event: event, code: code)
    }

    func engineDidStopUnexpectedly(owner stoppedOwner: TunnelOwner, error: TunnelError) {
        stateLock.lock()
        guard !stopping, owner == stoppedOwner, engineRunning else {
            stateLock.unlock()
            return
        }
        engineRunning = false
        peerHealthy = nil
        stopping = true
        stateLock.unlock()
        TunnelLog.provider.error("provider engine_stopped \(error.code, privacy: .public)")
        cancelTunnelWithError(error.nsError)
    }

    private var isPeerSilent: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return peerHealthy == false
    }

    var isStopping: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopping
    }

    /// The app can be suspended or terminated between prepare and connect.
    /// Run on the serial queue so a live attempt cannot expire underneath us.
    func expireAbandonedStandby() {
        standbyEpoch &+= 1
        guard currentPhase == .standby else { return }
        let epoch = standbyEpoch
        workQueue.asyncAfter(deadline: .now() + 45) { [weak self] in
            guard let self = self, self.standbyEpoch == epoch else { return }
            self.stateLock.lock()
            let abandoned = !self.stopping && self.phase == .standby &&
                self.recoveringOwner == nil && !self.engineRunning && !self.connectInFlight && self.pendingSerial == 0
            if abandoned { self.stopping = true }
            self.stateLock.unlock()
            if abandoned {
                self.cancelTunnelWithError(TunnelError("connection_cancelled").nsError)
            }
        }
    }

    func physicalInterfaceIndex() -> UInt32 {
        pathObserver.current.interfaceIndex
    }

    // MARK: Lifecycle

    override func startTunnel(options startOptions: [String: NSObject]?,
                              completionHandler: @escaping (Error?) -> Void) {
        // The iOS switch starts the extension without the request only the
        // application can make: it alone holds the keys.
        guard let text = startOptions?[TunnelIPC.startOptionKey] as? String else {
            completionHandler(TunnelError("start_requires_app").nsError)
            return
        }
        guard text.utf8.count <= TunnelIPC.maximumMessageBytes,
              let request = try? TunnelRequest.decode(Data(text.utf8)),
              request.isSafeStart else {
            completionHandler(TunnelError.stage("invalid_request", "start_options").nsError)
            return
        }
        FuzeEngine.installLogger()
        localTrace.stage("broker_ready")
        stateLock.lock()
        stopping = false
        cachedUtun = -1
        lastStandbyPlan = nil
        owner = .none
        phase = .standby
        engineRunning = false
        peerHealthy = nil
        stateLock.unlock()
        pathObserver.start { [weak self] previous, path in
            guard let self = self, !self.isStopping else { return }
            if !previous.sameAttachment(as: path) { self.countNetworkChange() }
            self.openVpn.defaultPathDidChange()
            // A change of IPv6 support alone keeps the WireGuard family's
            // sockets and Stealth's connections: no rebind, no recovery.
            if self.wireGuard.pathDidChange(wake: false) { self.recoverPath() }
            self.clearApiAddresses()
        }
        workQueue.async { [weak self] in
            guard let self = self else {
                completionHandler(TunnelError("tunnel_failure").nsError)
                return
            }
            self.startWithRequest(request, completion: completionHandler)
        }
    }

    /// First request of the session (a prepare-class request).
    private func startWithRequest(_ request: TunnelRequest, completion: @escaping (Error?) -> Void) {
        processSerial(request) { reply in
            if reply.ok && !self.isStopping {
                completion(nil)
            } else {
                self.stateLock.lock()
                self.stopping = true
                self.stateLock.unlock()
                self.pathObserver.stop()
                self.drain.stop()
                // Without an error, only a stop refuses a prepared session.
                completion((reply.error ?? TunnelError("connection_cancelled")).nsError)
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        localTrace.stage("shutdown_pending")
        stateLock.lock()
        stopping = true
        stateLock.unlock()
        cancellation.request()
        pathObserver.stop()
        workQueue.async { [weak self] in
            guard let self = self else { return }
            self.recovery.reset(self)
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let group = DispatchGroup()
            for controller in controllers {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    controller.stopEngine { group.leave() }
                }
            }
            if group.wait(timeout: .now() + PacketTunnelProvider.stopTimeout) == .timedOut {
                localTrace.stage("shutdown_unconfirmed")
            }
            FuzeEngine.stopAll()
            drain.stop()
            relay.deactivate(release: true)
            domainRoutes.clear()
            localTrace.stage("shutdown_complete")
            completionHandler()
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        let group = DispatchGroup()
        for controller in controllers {
            group.enter()
            controller.systemWillSleep { group.leave() }
        }
        group.notify(queue: .global(qos: .userInitiated)) {
            completionHandler()
        }
    }

    override func wake() {
        clearApiAddresses()
        openVpn.systemDidWake()
        // A wake on the same network keeps the WireGuard family's sockets
        // and Stealth's REALITY connections: no rebind, no recovery, unless
        // the solicitation it sends stays unanswered (WireGuardWakeCheck).
        if wireGuard.pathDidChange(wake: true) { recoverPath() }
    }

    // MARK: App messages

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
        receiveAppMessage(messageData) { reply in
            completionHandler?(reply.encoded())
        }
    }

    // MARK: API addresses

    func clearApiAddresses() {
        stateLock.lock()
        apiAddresses = nil
        stateLock.unlock()
    }
}
