import AuthenticationServices
import Flutter
import UIKit

@MainActor
final class GoogleAuthBridge {
    private let channel: FlutterMethodChannel
    private let messenger: FlutterBinaryMessenger
    private let store: SecureStore
    private static let storageQueue = DispatchQueue(label: "com.fuzevpn.ios.google-storage")
    private var current: Attempt?

    init(messenger: FlutterBinaryMessenger, store: SecureStore) {
        self.messenger = messenger
        self.store = store
        channel = FlutterMethodChannel(name: "com.fuzevpn/google_auth", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            let reply = BridgeReply(result)
            guard let self else { return reply.failure(BridgeError("unavailable")) }
            do {
                try self.handle(call, reply: reply)
            } catch {
                reply.failure(error as? BridgeError ?? BridgeError("provider_error"))
            }
        }
    }

    private func handle(_ call: FlutterMethodCall, reply: BridgeReply) throws {
        let invalid = BridgeError("invalid_request")
        switch call.method {
        case "getCapabilities":
            guard call.arguments == nil else { throw invalid }
            let available = GoogleOAuthConfiguration.current != nil
            let reason: Any = available ? NSNull() as Any : "unavailable"
            reply.success(["supported": available, "reason": reason])
        case "signIn":
            guard let fields = call.arguments as? [String: String], fields.count == 3,
                  let id = fields["requestId"], GoogleAuthPolicy.identifier(id),
                  let audience = fields["serverClientId"], GoogleOAuthConfiguration.validClientID(audience),
                  let nonce = fields["nonce"], GoogleAuthPolicy.printable(nonce, max: 1024)
            else { throw invalid }
            try signIn(id: id, audience: audience, nonce: nonce, reply: reply)
        case "cancelSignIn":
            guard let fields = call.arguments as? [String: String], fields.count == 1,
                  let id = fields["requestId"], GoogleAuthPolicy.identifier(id)
            else { throw invalid }
            if let current, current.id == id { finish(current, .failure(BridgeError("cancelled"))) }
            reply.success(nil)
        case "clearCredentialState":
            guard call.arguments == nil else { throw invalid }
            // Each browser is ephemeral. There is no account cache to purge.
            if let current { finish(current, .failure(BridgeError("cancelled"))) }
            reply.success(nil)
        case "readPendingAuthentication", "clearPendingAuthentication":
            guard call.arguments == nil else { throw invalid }
            accessStorage(call.method, payload: nil, reply: reply)
        case "writePendingAuthentication":
            guard let fields = call.arguments as? [String: String], fields.count == 1,
                  let payload = fields["payload"] else { throw invalid }
            accessStorage(call.method, payload: payload, reply: reply)
        default:
            reply.success(FlutterMethodNotImplemented)
        }
    }

    private func accessStorage(_ method: String, payload: String?, reply: BridgeReply) {
        Self.storageQueue.async { [store] in
            let slot = StoreKeys.googlePendingAuthentication
            do {
                switch method {
                case "readPendingAuthentication":
                    let value = try store.read(slot)
                    if let value, !GoogleAuthPolicy.validPending(value) {
                        return reply.failure(BridgeError("secure_storage_corrupt"))
                    }
                    reply.success(value)
                case "writePendingAuthentication":
                    guard let payload, GoogleAuthPolicy.validPending(payload) else {
                        return reply.failure(BridgeError("invalid_pending_authentication"))
                    }
                    try store.write(slot, payload)
                    reply.success(nil)
                case "clearPendingAuthentication":
                    try store.remove(slot)
                    reply.success(nil)
                default:
                    reply.failure(BridgeError("invalid_request"))
                }
            } catch {
                let corrupt = method == "readPendingAuthentication" &&
                    (error as? BridgeError)?.code == "secure_storage_corrupt"
                reply.failure(BridgeError(corrupt ? "secure_storage_corrupt" : "secure_storage_failed"))
            }
        }
    }

    private final class Attempt: NSObject, ASWebAuthenticationPresentationContextProviding {
        let id: String
        let reply: BridgeReply
        let window: UIWindow
        var browser: ASWebAuthenticationSession?
        var exchange: Task<Void, Never>?

        init(id: String, reply: BridgeReply, window: UIWindow) {
            self.id = id
            self.reply = reply
            self.window = window
            super.init()
        }

        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            window
        }
    }

    private func signIn(id: String, audience: String, nonce: String, reply: BridgeReply) throws {
        guard current == nil else { throw BridgeError("busy") }
        guard let config = GoogleOAuthConfiguration.current,
              let window = AuthPresentation.window(for: messenger)
        else { throw BridgeError("unavailable") }
        let oauth = try GoogleOAuth(config: config, audience: audience, nonce: nonce)
        let attempt = Attempt(id: id, reply: reply, window: window)
        let browser = ASWebAuthenticationSession(
            url: try oauth.authorizationURL(),
            callbackURLScheme: config.scheme
        ) { [weak self, weak attempt] url, error in
            DispatchQueue.main.async {
                guard let self, let attempt, self.current === attempt else { return }
                attempt.browser = nil
                self.completeBrowser(attempt, oauth: oauth, url: url, error: error)
            }
        }
        browser.presentationContextProvider = attempt
        browser.prefersEphemeralWebBrowserSession = true
        attempt.browser = browser
        current = attempt
        if !browser.start() { finish(attempt, .failure(BridgeError("unavailable"))) }
    }

    private func completeBrowser(_ attempt: Attempt, oauth: GoogleOAuth, url: URL?, error: Error?) {
        guard error == nil, let url else {
            let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            finish(attempt, .failure(BridgeError(cancelled ? "cancelled" : "unavailable")))
            return
        }
        attempt.exchange = Task { [weak self, weak attempt] in
            guard let attempt, self?.current === attempt else { return }
            do {
                let code = try oauth.code(from: url)
                let token = try await oauth.exchange(code: code)
                self?.finish(attempt, .success(token))
            } catch {
                self?.finish(attempt, .failure(error as? BridgeError ?? BridgeError("provider_error")))
            }
        }
    }

    // Programmatic cancellation must settle signIn even if the system never calls back.
    private func finish(_ attempt: Attempt, _ outcome: Result<String, BridgeError>) {
        guard current === attempt else { return }
        current = nil
        attempt.browser?.cancel()
        attempt.exchange?.cancel()
        attempt.exchange = nil
        switch outcome {
        case .success(let token):
            attempt.reply.success(["requestId": attempt.id, "idToken": token])
        case .failure(let failure):
            attempt.reply.failure(failure)
        }
    }
}
