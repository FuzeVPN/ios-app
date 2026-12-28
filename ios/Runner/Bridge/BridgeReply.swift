import Flutter
import Foundation

/// A timeout and a late provider callback can race. Only the first answer wins.
final class BridgeReply {
    private let lock = NSLock()
    private var result: FlutterResult?

    init(_ result: @escaping FlutterResult) { self.result = result }

    func success(_ value: Any?) {
        lock.lock()
        let callback = result
        result = nil
        lock.unlock()
        guard let callback else { return }
        if Thread.isMainThread {
            callback(value)
        } else {
            DispatchQueue.main.async { callback(value) }
        }
    }

    func failure(_ error: Error) {
        let failure = error as? BridgeError ?? BridgeError.operationFailed
        success(FlutterError(code: failure.code, message: failure.code, details: failure.details))
    }
}

typealias VpnMethodHandler = (_ call: BridgeCall, _ reply: BridgeReply) -> Void

protocol VpnMethodModule: AnyObject {
    var methods: [String: VpnMethodHandler] { get }
}

protocol VpnStatePublisher: AnyObject {
    func currentStateMap() -> [String: Any]
    func subscribe(_ notify: (([String: Any]) -> Void)?) -> [String: Any]
}

protocol SessionAccess: AnyObject {
    var lifecycle: SessionLifecycle { get }
    func requireCurrent(accountId: String, deviceId: String?) throws
}

protocol TunnelSessionHooks: AnyObject {
    func stopForSessionEnd(completion: @escaping (_ stopError: String?) -> Void)
    func sessionTerminationChanged(_ result: [String: Any]?)
}
