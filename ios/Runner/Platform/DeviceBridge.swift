import Flutter
import UIKit

@MainActor
final class DeviceBridge {
    private let channel: FlutterMethodChannel

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "com.fuzevpn/device", binaryMessenger: messenger)
        channel.setMethodCallHandler { call, result in
            #if DEBUG
            if call.method == "debugApiOrigin", call.arguments == nil {
                result(APIOrigin.current?.base)
                return
            }
            #endif
            guard call.method == "getProfile", call.arguments == nil else {
                result(FlutterMethodNotImplemented)
                return
            }
            result([
                "television": false,
                "amazon": false,
                "play_install": false,
                "google_auth": GoogleOAuthConfiguration.current != nil,
                "ipad": UIDevice.current.userInterfaceIdiom == .pad,
            ])
        }
    }
}

/// Keep presentation tied to the scene that owns this Flutter engine.
@MainActor
enum AuthPresentation {
    static func window(for messenger: FlutterBinaryMessenger) -> UIWindow? {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes
            where scene.activationState == .foregroundActive {
            guard let window = scene.keyWindow, let root = window.rootViewController else { continue }
            if let flutter = root as? FlutterViewController, flutter.binaryMessenger === messenger {
                return window
            }
        }
        return nil
    }
}
