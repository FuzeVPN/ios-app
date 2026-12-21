// SPDX-License-Identifier: MPL-2.0

import Foundation
import NetworkExtension

/// Bounded wait on the dedicated tunnel queue. NetworkExtension completes
/// asynchronously, typically on the main queue. A late reply only retains this
/// box, never a request, a bridge result, or the next connection's state.
final class TunnelResponse<Value> {
    private let ready = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: Result<Value, Error>?

    func resolve(_ result: Result<Value, Error>) {
        lock.lock()
        self.result = result
        lock.unlock()
        ready.signal()
    }

    private var resolved: Result<Value, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return result
    }

    /// A nil duration waits for the reply or the cancellation only: a person's
    /// decision in a system alert has no deadline of its own.
    func wait(seconds: TimeInterval?, cancelled: () -> Bool = { false }) throws -> Value {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let deadline = seconds.map { DispatchTime.now() + $0 }
        repeat {
            if cancelled() { throw BridgeError.cancelled }
            let slice = DispatchTime.now() + .milliseconds(80)
            if ready.wait(timeout: deadline.map { min($0, slice) } ?? slice) == .success,
               let result = resolved {
                return try result.get()
            }
        } while deadline.map { DispatchTime.now() < $0 } ?? true
        // A suspended process wakes up past its deadline. The reply may have
        // arrived meanwhile, or just after the last slice: read it once more.
        if cancelled() { throw BridgeError.cancelled }
        if let result = resolved { return try result.get() }
        throw TunnelError("broker_response_timeout")
    }
}

struct ProviderClient {
    let session: NETunnelProviderSession

    @discardableResult
    func send(_ request: TunnelRequest, timeout: TimeInterval,
              cancelled: () -> Bool = { false }) throws -> JSONValue {
        guard !cancelled() else { throw BridgeError.cancelled }
        guard session.status == .connected || session.status == .reasserting else {
            throw TunnelError("broker_unavailable")
        }
        let response = TunnelResponse<Data>()
        var payload = try request.encoded()
        defer {
            if request.secret != nil {
                payload.resetBytes(in: 0..<payload.count)
            }
        }
        do {
            try session.sendProviderMessage(payload) { data in
                guard let data = data else {
                    response.resolve(.failure(TunnelError("broker_unavailable")))
                    return
                }
                response.resolve(.success(data))
            }
        } catch {
            throw TunnelError("broker_unavailable")
        }
        let data = try response.wait(seconds: timeout, cancelled: cancelled)
        guard let reply = try? TunnelReply.decode(data), reply.id == request.id else {
            throw TunnelError("broker_protocol_error")
        }
        guard reply.ok else { throw reply.error ?? TunnelError("broker_protocol_error") }
        return reply.result ?? .null
    }

    func status(timeout: TimeInterval) throws -> TunnelSessionStatus {
        let result = try send(TunnelRequest(method: TunnelMethod.sessionStatus), timeout: timeout)
        let data = try JSONEncoder().encode(result)
        return try JSONDecoder().decode(TunnelSessionStatus.self, from: data)
    }

    func requestStop(owner: TunnelOwner, interrupt: Bool) {
        let prefix = owner == .openvpn ? TunnelMethod.openvpnPrefix : TunnelMethod.wireguardPrefix
        if interrupt {
            _ = try? send(TunnelRequest(method: prefix + "cancelConnect"), timeout: 0.4)
        }
        _ = try? send(TunnelRequest(method: prefix + "disconnect"), timeout: 0.75)
    }
}

/// A command supersedes prior work at channel receipt, including when a
/// provider message is still waiting for a handshake on the serial queue.
final class TunnelCommands {
    private let lock = NSLock()
    private var epoch: UInt64 = 0
    private var requestingPermission = false

    @discardableResult
    func supersede() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        epoch &+= 1
        return epoch
    }

    var current: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return epoch
    }

    func reservePermission() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !requestingPermission else { return false }
        requestingPermission = true
        return true
    }

    func finishPermission() {
        lock.lock()
        requestingPermission = false
        lock.unlock()
    }
}
