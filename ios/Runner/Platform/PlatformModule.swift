import Foundation
import Network
import StoreKit
import UIKit

final class PlatformModule: VpnMethodModule {
    private let state: VpnStatePublisher
    private let monitor = NWPathMonitor()
    private var path: NWPath?
    private let export: DiagnosticExporter
    // Main queue only.
    private var appRequest: TunnelBackgroundActivity?

    @MainActor
    init(state: VpnStatePublisher) {
        self.state = state
        export = DiagnosticExporter()
        monitor.pathUpdateHandler = { [weak self] path in self?.path = path }
        monitor.start(queue: .main)
    }

    deinit { monitor.cancel() }

    var methods: [String: VpnMethodHandler] {
        let names = [
            "openVpnSettings", "setAppRequest", "setNotificationLocale", "anotherVpnActive",
            "networkReachability", "requestInAppReview", "storageReadExcludedApps",
            "storageWriteExcludedApps", "listLaunchableApps", "getAppIcon",
            "getDiagnosticMetadata", "getDiagnosticSnapshot", "exportDiagnosticReport",
        ]
        return Dictionary(uniqueKeysWithValues: names.map { ($0, handle) })
    }

    private func handle(_ call: BridgeCall, _ reply: BridgeReply) {
        DispatchQueue.main.async { [self] in
            do {
                switch call.method {
                case "openVpnSettings":
                    guard let url = URL(string: UIApplication.openSettingsURLString) else {
                        throw BridgeError("vpn_settings_unavailable")
                    }
                    UIApplication.shared.open(url) { opened in
                        if opened { reply.success(nil) }
                        else { reply.failure(BridgeError("vpn_settings_unavailable")) }
                    }
                case "setAppRequest":
                    // The exchanges with the API between the stop of a tunnel
                    // and the next connection run in Dart, outside the periods
                    // the tunnel module asks for itself.
                    let pending = try call.bool("pending")
                    appRequest?.end()
                    appRequest = pending ? TunnelBackgroundActivity("FuzeVPN connection request") : nil
                    reply.success(nil)
                case "setNotificationLocale":
                    _ = try call.optionalString("language_code")
                    reply.success(nil)
                case "anotherVpnActive":
                    reply.success(false)
                case "networkReachability":
                    guard let path else { return reply.success("unknown") }
                    reply.success(path.status == .satisfied ? "online" : "offline")
                case "requestInAppReview":
                    guard let scene = Self.activeScene else { return reply.success(false) }
                    SKStoreReviewController.requestReview(in: scene)
                    reply.success(true)
                case "storageReadExcludedApps", "listLaunchableApps":
                    reply.success([String]())
                case "storageWriteExcludedApps":
                    guard try call.stringList("value").isEmpty else { throw BridgeError.invalidArguments }
                    reply.success(nil)
                case "getAppIcon":
                    reply.success(nil)
                case "getDiagnosticMetadata":
                    reply.success(try metadata())
                case "getDiagnosticSnapshot":
                    reply.success(try snapshot())
                case "exportDiagnosticReport":
                    try export.present(call, scene: Self.activeScene, reply: reply)
                default:
                    throw BridgeError.invalidArguments
                }
            } catch { reply.failure(error) }
        }
    }

    @MainActor private static var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
    }

    private var networkType: String {
        guard let path else { return "unknown" }
        guard path.status == .satisfied else { return "none" }
        if path.usesInterfaceType(.wifi) { return "wifi" }
        if path.usesInterfaceType(.cellular) { return "cellular" }
        if path.usesInterfaceType(.wiredEthernet) { return "ethernet" }
        return "unknown"
    }

    private func metadata() throws -> [String: Any] {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let number = Int(build) else { throw BridgeError("diagnostic_metadata_unavailable") }
        #if arch(x86_64)
        let architecture = "x64"
        #else
        let architecture = "arm64"
        #endif
        #if DEBUG
        let mode = "debug"
        #else
        let mode = "release"
        #endif
        let environment: [String: Any] = [
            "os_family": "ios", "architecture": architecture, "build_mode": mode,
            "network_type": networkType, "os_major": ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        ]
        return ["app_version": version, "app_build": number, "environment": environment]
    }

    /// Never ask the provider for a fresh reading or include locations and identities.
    private func snapshot() throws -> [String: Any] {
        let cached = state.currentStateMap()
        guard let status = cached["status"] as? String else {
            throw BridgeError("diagnostic_snapshot_unavailable")
        }
        var result: [String: Any] = [
            "status": status,
            "system_protection": ["always_on": false, "lockdown": false, "resume_state": "unavailable"] as [String: Any],
        ]
        if let name = cached["protocol"] as? String, ["wireguard", "amneziawg", "openvpn"].contains(name) {
            result["protocol"] = name
        }
        if let code = cached["message_code"] as? String,
           code.range(of: #"\A[a-z0-9_]{1,64}\z"#, options: .regularExpression) != nil {
            result["message_code"] = code
        }
        for key in ["observed_at", "connected_at", "received_bytes", "sent_bytes", "latest_handshake"] {
            if let value = cached[key] as? Int, value >= 0 { result[key] = value }
        }
        if status == "connected", let families = cached["ip_families"] as? [String] {
            result["ip_families"] = ["ipv4", "ipv6"].filter(families.contains)
        }
        return result
    }
}
