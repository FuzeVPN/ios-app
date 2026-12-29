import Flutter
import Foundation

/// One encrypted slot per provider. Neither the slot nor its validation
/// policy can be selected by a method channel argument.
struct PendingAuthenticationStorage {
    private static let queue = DispatchQueue(label: "com.fuzevpn.app.pending-auth")
    let store: SecureStore
    let slot: SecureStore.Slot

    func handle(_ call: FlutterMethodCall, reply: BridgeReply) {
        let payload: String?
        let method = call.method
        switch method {
        case "readPendingAuthentication", "clearPendingAuthentication":
            guard call.arguments == nil else { return reply.failure(BridgeError("invalid_request")) }
            payload = nil
        case "writePendingAuthentication":
            guard let fields = call.arguments as? [String: String], fields.count == 1,
                  let value = fields["payload"] else { return reply.failure(BridgeError("invalid_request")) }
            payload = value
        default:
            return reply.success(FlutterMethodNotImplemented)
        }
        Self.queue.async {
            let apple = slot == StoreKeys.applePendingAuthentication
            do {
                if let payload {
                    guard GoogleAuthPolicy.validPending(payload, apple: apple) else {
                        return reply.failure(BridgeError("invalid_pending_authentication"))
                    }
                    try store.write(slot, payload)
                } else if method == "readPendingAuthentication" {
                    let value = try store.read(slot)
                    if let value, !GoogleAuthPolicy.validPending(value, apple: apple) {
                        return reply.failure(BridgeError("secure_storage_corrupt"))
                    }
                    return reply.success(value)
                } else {
                    try store.remove(slot)
                }
                reply.success(nil)
            } catch {
                let corrupt = method == "readPendingAuthentication" &&
                    (error as? BridgeError)?.code == "secure_storage_corrupt"
                reply.failure(BridgeError(corrupt ? "secure_storage_corrupt" : "secure_storage_failed"))
            }
        }
    }
}
