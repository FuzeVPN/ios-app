// SPDX-License-Identifier: MPL-2.0

import Foundation
import NetworkExtension

/// All access is serialized by TunnelModule. Never wait for NetworkExtension
/// on the UI thread, including while the system shows the authorization sheet.
final class TunnelManager {
    private var manager: NETunnelProviderManager?
    private var unobservedStart: DispatchTime?
    private(set) var loaded = false

    private var identifier: String {
        get throws {
            guard let value = Bundle.main.object(forInfoDictionaryKey: "FuzeTunnelBundleIdentifier") as? String,
                  !value.isEmpty, !value.contains("$(") else { throw BridgeError.operationFailed }
            return value
        }
    }

    var client: ProviderClient? {
        guard let session = manager?.connection as? NETunnelProviderSession else { return nil }
        return ProviderClient(session: session)
    }

    var authorized: Bool { manager?.isEnabled == true }

    var status: NEVPNStatus { manager?.connection.status ?? .invalid }

    private static func running(_ status: NEVPNStatus) -> Bool {
        status != .disconnected && status != .invalid
    }

    var running: Bool { Self.running(status) || unobservedStart != nil }

    func load(cancelled: () -> Bool = { false }) throws {
        let bundleId = try identifier
        let response = TunnelResponse<[NETunnelProviderManager]>()
        NETunnelProviderManager.loadAllFromPreferences { managers, error in
            if let error = error {
                response.resolve(.failure(error))
            } else {
                response.resolve(.success(managers ?? []))
            }
        }
        let configs = try response.wait(seconds: 4, cancelled: cancelled).filter {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bundleId
        }
        let selected = configs.first(where: { Self.running($0.connection.status) }) ??
            configs.first(where: { $0.isEnabled }) ?? configs.first
        manager = selected
        loaded = true
    }

    /// The saved configuration contains only public provider metadata. An
    /// explicit prepare message selects the engine and the IP families.
    private func configure(_ target: NETunnelProviderManager) throws {
        let configuration = NETunnelProviderProtocol()
        configuration.providerBundleIdentifier = try identifier
        configuration.providerConfiguration = [TunnelIPC.configurationVersionKey: TunnelIPC.version]
        configuration.serverAddress = "FuzeVPN"
        configuration.includeAllNetworks = false
        configuration.enforceRoutes = true
        configuration.excludeLocalNetworks = false
        configuration.disconnectOnSleep = false
        target.protocolConfiguration = configuration
        target.localizedDescription = "FuzeVPN"
        target.isOnDemandEnabled = false
        target.onDemandRules = nil
        target.isEnabled = true
    }

    /// Saving a new configuration shows the system's "Add VPN Configurations"
    /// alert. A person's decision has no deadline: only a superseding command
    /// or the end of the session cancels that wait. Re-enabling an existing
    /// configuration, which authorize reaches only once it is disabled, keeps
    /// the previous generous bound.
    static func saveTimeout(existing: Bool) -> TimeInterval? {
        existing ? 120 : nil
    }

    /// Called only after Flutter has obtained disclosure consent. Reload after
    /// every save, including a retry after Settings made the configuration stale.
    func authorize(cancelled: () -> Bool) throws -> Bool {
        for attempt in 0...1 {
            if authorized { return true }
            guard !cancelled() else { throw BridgeError.cancelled }
            let target = manager ?? NETunnelProviderManager()
            let timeout = Self.saveTimeout(existing: manager != nil)
            try configure(target)
            loaded = false
            let saved = TunnelResponse<Bool>()
            target.saveToPreferences { error in
                if let error = error { saved.resolve(.failure(error)) }
                else { saved.resolve(.success(true)) }
            }
            do {
                _ = try saved.wait(seconds: timeout, cancelled: cancelled)
            } catch let error as BridgeError {
                throw error
            } catch {
                let reason = error as NSError
                if reason.domain == "NEVPNErrorDomain" {
                    // NEVPNErrorConfigurationReadWriteFailed / ConfigurationStale
                    if reason.code == 5 { return false }
                    if reason.code == 4 && attempt == 0 {
                        try load(cancelled: cancelled)
                        continue
                    }
                }
                throw BridgeError("vpn_permission_request_failed")
            }
            try load(cancelled: cancelled)
            return authorized
        }
        throw BridgeError("vpn_permission_request_failed")
    }

    func prepare(_ request: TunnelRequest, cancelled: () -> Bool) throws {
        guard request.isSafeStart else { throw BridgeError.invalidArguments }
        guard authorized, let client = client else { throw BridgeError("vpn_permission_denied") }
        if running {
            try client.send(request, timeout: 15, cancelled: cancelled)
            return
        }
        let text = String(decoding: try request.encoded(), as: UTF8.self)
        guard !cancelled() else { throw BridgeError.cancelled }
        try client.session.startVPNTunnel(options: [TunnelIPC.startOptionKey: text as NSString])
        let start = DispatchTime.now()
        unobservedStart = start
        while DispatchTime.now() < start + 20 {
            if cancelled() { throw BridgeError.cancelled }
            switch status {
            case .connected, .reasserting:
                unobservedStart = nil
                return
            case .invalid, .disconnected:
                let begun = unobservedStart == nil
                if begun || DispatchTime.now() >= start + 2 {
                    unobservedStart = nil
                    throw lastDisconnectCause().startError(begun: begun)
                }
            default:
                unobservedStart = nil
            }
            Thread.sleep(forTimeInterval: 0.08)
        }
        throw TunnelError("network_protection_failed")
    }

    /// A stop immediately following start can precede the first NE status
    /// change. Do not mistake this transient .disconnected for a confirmed stop.
    func stop(owner: TunnelOwner, interrupt: Bool) throws {
        if !loaded && !running {
            do { try load() } catch { throw BridgeError("tunnel_stop_failed") }
        }
        guard running else { return }
        guard let connection = manager?.connection else { throw BridgeError("tunnel_stop_failed") }
        // A superseding disconnect may retry an interrupted connect's stop.
        // Keep both waits within the channel's 15-second disconnect budget.
        let deadline = DispatchTime.now() + (interrupt ? 5.0 : 7.0)
        if status == .connected || status == .reasserting {
            client?.requestStop(owner: owner, interrupt: interrupt)
        }
        connection.stopVPNTunnel()
        while DispatchTime.now() < deadline {
            if let start = unobservedStart {
                if Self.running(status) {
                    unobservedStart = nil
                    connection.stopVPNTunnel()
                } else if DispatchTime.now() >= start + 2 {
                    unobservedStart = nil
                }
            }
            if !running { return }
            Thread.sleep(forTimeInterval: 0.08)
        }
        throw BridgeError(owner == .openvpn ? "openvpn_stop_timeout" : "wireguard_stop_timeout")
    }

    /// No error: a stop from Settings or one this process confirmed. An
    /// error outside the extension's domain is still a failure.
    func lastDisconnectCause() -> TunnelDisconnectCause {
        guard let connection = manager?.connection else { return .system }
        let response = TunnelResponse<TunnelDisconnectCause>()
        connection.fetchLastDisconnectError { error in
            guard var reason = error as NSError? else {
                response.resolve(.success(.none))
                return
            }
            if let underlying = reason.userInfo[NSUnderlyingErrorKey] as? NSError,
               reason.domain != TunnelIPC.errorDomain {
                reason = underlying
            }
            if let failure = TunnelError(nsError: reason) {
                response.resolve(.success(.provider(failure)))
            } else {
                response.resolve(.success(.system))
            }
        }
        if let cause = try? response.wait(seconds: 0.5) { return cause }
        // Keep the original callback and record for one extra interval only
        // after a stop. A new provider must never inherit this outcome.
        guard !running else { return .unanswered }
        return (try? response.wait(seconds: 0.5)) ?? .unanswered
    }
}
