import AuthenticationServices
import Flutter
import UIKit

@MainActor
final class AppleAuthBridge: NSObject, ASAuthorizationControllerDelegate {
    private let channel: FlutterMethodChannel
    private let messenger: FlutterBinaryMessenger
    private let pending: PendingAuthenticationStorage
    private var current: Attempt?

    init(messenger: FlutterBinaryMessenger, store: SecureStore) {
        self.messenger = messenger
        pending = PendingAuthenticationStorage(store: store, slot: StoreKeys.applePendingAuthentication)
        channel = FlutterMethodChannel(name: "com.fuzevpn/apple_auth", binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            let reply = BridgeReply(result)
            guard let self else { return reply.failure(BridgeError("unavailable")) }
            self.handle(call, reply: reply)
        }
    }

    private func handle(_ call: FlutterMethodCall, reply: BridgeReply) {
        guard call.method == "signIn" || call.method == "cancelSignIn" else {
            return pending.handle(call, reply: reply)
        }
        guard let fields = call.arguments as? [String: String],
              let id = fields["requestId"], GoogleAuthPolicy.identifier(id)
        else { return reply.failure(BridgeError("invalid_request")) }
        if call.method == "cancelSignIn" {
            guard fields.count == 1 else { return reply.failure(BridgeError("invalid_request")) }
            if let attempt = current, attempt.id == id {
                // cancel() can trigger a delegate callback, including after a new attempt.
                current = nil
                attempt.controller.cancel()
                attempt.reply.failure(BridgeError("cancelled"))
            }
            return reply.success(nil)
        }
        guard fields.count == 2, let nonce = fields["nonce"], GoogleAuthPolicy.printable(nonce, max: 1024)
        else { return reply.failure(BridgeError("invalid_request")) }
        guard current == nil else { return reply.failure(BridgeError("busy")) }
        guard let window = AuthPresentation.window(for: messenger)
        else { return reply.failure(BridgeError("unavailable")) }

        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = nonce
        let attempt = Attempt(id: id, reply: reply, window: window, request: request)
        current = attempt
        attempt.controller.delegate = self
        attempt.controller.presentationContextProvider = attempt
        attempt.controller.performRequests()
    }

    @MainActor
    private final class Attempt: NSObject, ASAuthorizationControllerPresentationContextProviding {
        let id: String
        let reply: BridgeReply
        let window: UIWindow
        let controller: ASAuthorizationController

        init(id: String, reply: BridgeReply, window: UIWindow, request: ASAuthorizationAppleIDRequest) {
            self.id = id
            self.reply = reply
            self.window = window
            controller = ASAuthorizationController(authorizationRequests: [request])
            super.init()
        }

        func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { window }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization result: ASAuthorization) {
        guard let attempt = current, attempt.controller === controller else { return }
        current = nil
        guard let credential = result.credential as? ASAuthorizationAppleIDCredential,
              let identity = credential.identityToken, let token = String(data: identity, encoding: .utf8), !token.isEmpty,
              let authorization = credential.authorizationCode, let code = String(data: authorization, encoding: .utf8), !code.isEmpty
        else { return attempt.reply.failure(BridgeError("invalid_response")) }
        var fields = ["requestId": attempt.id, "identityToken": token, "authorizationCode": code]
        fields["firstName"] = credential.fullName?.givenName
        fields["lastName"] = credential.fullName?.familyName
        attempt.reply.success(fields)
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        guard let attempt = current, attempt.controller === controller else { return }
        current = nil
        let cancelled = (error as? ASAuthorizationError)?.code == .canceled
        attempt.reply.failure(BridgeError(cancelled ? "cancelled" : "provider_error"))
    }
}
