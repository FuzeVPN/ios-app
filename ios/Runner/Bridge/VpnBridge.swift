import Flutter
import Foundation

final class VpnBridge: NSObject, FlutterStreamHandler {
    static let methodChannelName = "com.fuzevpn/android_vpn"
    static let eventChannelName = "com.fuzevpn/android_vpn/events"

    private let methodChannel: FlutterMethodChannel
    private let eventChannel: FlutterEventChannel
    private let modules: [VpnMethodModule]
    private let state: VpnStatePublisher
    private let handlers: [String: VpnMethodHandler]
    private var sink: FlutterEventSink?
    private var streamEpoch = UInt64(0)

    init(messenger: FlutterBinaryMessenger, modules: [VpnMethodModule], state: VpnStatePublisher) {
        self.modules = modules
        self.state = state
        handlers = Dictionary(uniqueKeysWithValues: modules.flatMap { $0.methods.map { ($0.key, $0.value) } })
        methodChannel = FlutterMethodChannel(name: Self.methodChannelName, binaryMessenger: messenger)
        eventChannel = FlutterEventChannel(name: Self.eventChannelName, binaryMessenger: messenger)
        super.init()
        methodChannel.setMethodCallHandler { [weak self] call, result in
            guard let handler = self?.handlers[call.method] else {
                result(FlutterMethodNotImplemented)
                return
            }
            let reply = BridgeReply(result)
            let arguments = call.arguments as? [String: Any]
            guard call.arguments == nil || call.arguments is NSNull || arguments != nil else {
                reply.failure(BridgeError.invalidArguments)
                return
            }
            handler(BridgeCall(method: call.method, arguments: arguments), reply)
        }
        eventChannel.setStreamHandler(self)
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        streamEpoch &+= 1
        let epoch = streamEpoch
        sink = events
        state.onChange = { [weak self] snapshot in
            DispatchQueue.main.async {
                guard let self, self.streamEpoch == epoch else { return }
                self.sink?(snapshot)
            }
        }
        events(state.currentStateMap())
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        streamEpoch &+= 1
        state.onChange = nil
        sink = nil
        return nil
    }
}
