import Flutter
import Foundation

/// Flutter retains the published object for the lifetime of this engine.
@MainActor
final class BridgeRegistrar: NSObject {
    private let vpn: VpnBridge
    private let device: DeviceBridge
    private let google: GoogleAuthBridge
    private let apple: AppleAuthBridge
    private let challenge: SecurityChallengeBridge
    private let billing: BillingBridge

    static func register(with registry: FlutterPluginRegistry) {
        let key = "FuzeNativeBridges"
        guard !registry.hasPlugin(key), let registrar = registry.registrar(forPlugin: key) else { return }
        registrar.publish(BridgeRegistrar(messenger: registrar.messenger()))
    }

    private init(messenger: FlutterBinaryMessenger) {
        let store = SecureStore()
        let session = SessionModule(store: store)
        let tunnel = TunnelModule(store: store, session: session)
        session.tunnel = tunnel
        let storage = StorageModule(store: store, lifecycle: session.lifecycle, tunnel: tunnel)
        let platform = PlatformModule(state: tunnel, paths: tunnel.paths)
        vpn = VpnBridge(messenger: messenger, modules: [session, storage, tunnel, platform], state: tunnel)
        device = DeviceBridge(messenger: messenger)
        google = GoogleAuthBridge(messenger: messenger, store: store)
        apple = AppleAuthBridge(messenger: messenger, store: store)
        challenge = SecurityChallengeBridge(messenger: messenger)
        billing = BillingBridge(messenger: messenger)
        super.init()
    }
}
