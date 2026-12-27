import Foundation

/// All entry points run on the tunnel command queue. NetworkExtension is
/// stopped and its status confirmed by the caller before identity deletion.
final class OpenVpnProfiles: VpnMethodModule {
    private let store: SecureStore
    private let session: SessionAccess
    private var deadlines: [OpenVpnIdentity: ContinuousClock.Instant] = [:]
    private var pending: [OpenVpnIdentity: Cleanup] = [:]
    private var cleaning: OpenVpnIdentity?

    init(store: SecureStore, session: SessionAccess) {
        self.store = store
        self.session = session
    }

    var methods: [String: VpnMethodHandler] {
        [
            "getOrCreateOpenVpnCsr": handle,
            "getOpenVpnCertificateStatus": handle,
            "deferOpenVpnProfileRequests": handle,
            "markOpenVpnRelease": handle,
            "clearOpenVpnIdentity": handle,
            "getOpenVpnRevocation": handle,
            "cleanRevokedOpenVpnIdentity": handle,
        ]
    }

    private func handle(_ call: BridgeCall, _ reply: BridgeReply) {
        do {
            let identity = try OpenVpnIdentity(call)
            let ticket = session.lifecycle.ticket()
            switch call.method {
            case "getOrCreateOpenVpnCsr":
                let renewal = try call.optionalBool("renewal") ?? false
                let replace = try call.optionalBool("replace_pending") ?? false
                var csr: String?
                try update(identity, ticket: ticket, checkDevice: false) { transaction in
                    try self.requireUsable(identity, in: transaction)
                    csr = try identity.csr(renewal: renewal, replace: replace, in: &transaction)
                }
                reply.success(csr)
            case "getOpenVpnCertificateStatus":
                var status = try store.snapshot(identity.status)
                if let remaining = remainingSeconds(identity) {
                    status["retry_after_seconds"] = remaining
                }
                reply.success(status)
            case "deferOpenVpnProfileRequests":
                let seconds = try call.int("retry_after_seconds")
                guard seconds >= 1 else { throw BridgeError.invalidArguments }
                let deadline = ContinuousClock().now.advanced(by: .seconds(min(86_400, seconds)))
                deadlines[identity] = max(deadline, deadlines[identity] ?? deadline)
                reply.success(nil)
            case "markOpenVpnRelease":
                var release: String?
                try update(identity, ticket: ticket, checkDevice: true) { transaction in
                    release = try identity.markRelease(in: &transaction)
                }
                reply.success(release)
            case "clearOpenVpnIdentity":
                var cleared = false
                try update(identity, ticket: ticket, checkDevice: true, deleting: true) { transaction in
                    guard try identity.permitsRelease(call, in: transaction) else { return }
                    try Self.clearIdentity(
                        accountId: identity.account, deviceId: identity.device, transaction: &transaction
                    )
                    cleared = true
                }
                if cleared { pending[identity] = nil }
                reply.success(nil)
            case "getOpenVpnRevocation":
                let result = try session.lifecycle.current(ticket) {
                    try self.store.snapshot { transaction in
                        try identity.verifySession(transaction, checkDevice: false)
                        return try self.cleanup(identity, in: transaction)?.map
                    }
                }
                reply.success(result)
            case "cleanRevokedOpenVpnIdentity":
                reply.success(try cleanAdmitted(call))
            default:
                throw BridgeError.invalidArguments
            }
        } catch {
            if let error = error as? BridgeError, error.code.hasPrefix("secure_storage_") {
                reply.failure(BridgeError("openvpn_identity_store_failed"))
            } else {
                reply.failure(error)
            }
        }
    }

    private func remainingSeconds(_ identity: OpenVpnIdentity) -> Int? {
        guard let deadline = deadlines[identity] else { return nil }
        let remaining = ContinuousClock().now.duration(to: deadline)
        guard remaining > .zero else {
            deadlines[identity] = nil
            return nil
        }
        let parts = remaining.components
        return Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
    }

    private func update(
        _ identity: OpenVpnIdentity, ticket: UInt64, checkDevice: Bool, deleting: Bool = false,
        _ action: (inout SecureStore.Transaction) throws -> Void
    ) throws {
        do {
            try session.lifecycle.current(ticket) {
                try self.store.commit { transaction in
                    try identity.verifySession(transaction, checkDevice: checkDevice)
                    try action(&transaction)
                }
            }
        } catch let error as BridgeError where !error.code.hasPrefix("secure_storage_") {
            throw error
        } catch {
            throw BridgeError(deleting ? "openvpn_identity_clear_failed" : "openvpn_identity_store_failed")
        }
    }

    /// Run on the tunnel queue before the caller considers stopping a
    /// provider. The commit checks the same marker again after the stop.
    func permitsRelease(_ call: BridgeCall, ticket: UInt64) throws -> Bool {
        let identity = try OpenVpnIdentity(call)
        return try session.lifecycle.current(ticket) {
            try self.store.snapshot { transaction in
                try identity.verifySession(transaction, checkDevice: true)
                return try identity.permitsRelease(call, in: transaction)
            }
        }
    }

    static func clearIdentity(
        accountId: String, deviceId: String, transaction: inout SecureStore.Transaction
    ) throws {
        let identity = OpenVpnIdentity(account: accountId, device: deviceId)
        transaction.removeAccountKeys(accountId, prefix: identity.prefix)
    }

    static func clearAccountIdentity(accountId: String, transaction: inout SecureStore.Transaction) throws {
        transaction.removeAccountKeys(accountId, prefix: StoreKeys.openVpnPrefix)
    }

    func stage(for call: BridgeCall) throws -> TunnelStage {
        let identity = try OpenVpnIdentity(call)
        let ticket = session.lifecycle.ticket()
        try session.requireCurrent(accountId: identity.account, deviceId: identity.device)
        let activation: OpenVpnActivation
        do {
            activation = try OpenVpnActivation(call)
        } catch let error as BridgeError where error.code == "invalid_arguments" {
            throw BridgeError("openvpn_activation_invalid")
        }
        var result: TunnelStage?
        try update(identity, ticket: ticket, checkDevice: true) { transaction in
            try self.requireUsable(identity, in: transaction)
            result = try identity.activate(activation, in: &transaction)
        }
        guard let result else { throw BridgeError("openvpn_identity_store_failed") }
        return result
    }

    func didConnect(_ stage: TunnelStage, call: BridgeCall) throws {
        let identity = try OpenVpnIdentity(call)
        guard stage.owner == .openvpn, identity.account == stage.accountId, identity.device == stage.deviceId
        else { throw BridgeError.cancelled }
        do {
            try update(identity, ticket: session.lifecycle.ticket(), checkDevice: true) { transaction in
                transaction.remove(StoreKeys.quickTileProfile)
                try identity.retireAfterProof(stage, in: &transaction)
            }
        } catch let error as BridgeError where error.code == "openvpn_identity_store_failed" {
            // The retirement marker stays in the sealed file for the next proof.
        }
    }

    // MARK: Revocation

    private struct Cleanup {
        let identity: OpenVpnIdentity
        let digest: String
        var ticket: UInt64?
        var stopped = false
        var cleared = false
        var stale = false
        var stopError: String?
        var storageError: String?

        var map: [String: Any] {
            var value: [String: Any] = [
                "account_id": identity.account, "device_id": identity.device,
                "csr_sha256": digest, "in_progress": ticket != nil, "stale": stale,
                "tunnel_stopped": stopped, "identity_cleared": cleared,
                "marker_cleared": cleared, "tile_cleared": true,
            ]
            if let stopError { value["stop_error"] = stopError }
            if let storageError { value["storage_error"] = storageError }
            return value
        }
    }

    private func cleanup(_ identity: OpenVpnIdentity, in transaction: SecureStore.Transaction) throws -> Cleanup? {
        if let memory = pending[identity] {
            // An account-wide erase can supersede an earlier cleanup.
            if try identity.matches(memory.digest, in: transaction) { return memory }
            pending[identity] = nil
        }
        guard let digest = transaction.read(identity.revocation) else { return nil }
        guard OpenVpnIdentity.validDigest(digest) else { throw BridgeError("openvpn_identity_clear_failed") }
        return Cleanup(identity: identity, digest: digest)
    }

    private func requireUsable(_ identity: OpenVpnIdentity, in transaction: SecureStore.Transaction) throws {
        guard try cleanup(identity, in: transaction) == nil else {
            throw BridgeError("openvpn_identity_cleanup_pending")
        }
    }

    /// A startup read may time out behind the tunnel's handshake. This path
    /// only reads the durable marker and never touches queue-confined state.
    func peekRevocation(_ call: BridgeCall, ticket: UInt64) throws -> [String: Any]? {
        let identity = try OpenVpnIdentity(call)
        return try session.lifecycle.current(ticket) {
            try self.store.snapshot { transaction -> [String: Any]? in
                try identity.verifySession(transaction, checkDevice: false)
                guard let digest = transaction.read(identity.revocation) else { return nil }
                guard OpenVpnIdentity.validDigest(digest) else { throw BridgeError("openvpn_identity_clear_failed") }
                return Cleanup(identity: identity, digest: digest).map
            }
        }
    }

    /// The caller publishes this alongside the current tunnel at startup and
    /// on revocation transitions. Never expose a previous account's marker.
    func revocation() throws -> [String: Any]? {
        try store.snapshot { transaction -> [String: Any]? in
            guard let account = transaction.read(StoreKeys.activeUser),
                  let device = transaction.read(StoreKeys.currentDevice(account)) else { return nil }
            let identity = OpenVpnIdentity(account: account, device: device)
            return try cleanup(identity, in: transaction)?.map
        }
    }

    /// A delayed 409 for a previous CSR must not interrupt a newer identity.
    /// Return a complete response for stale requests, nil to authorize a stop.
    func admitRevocation(_ call: BridgeCall) throws -> [String: Any]? {
        let identity = try OpenVpnIdentity(call)
        let digest = try call.string("csr_sha256")
        guard OpenVpnIdentity.validDigest(digest) else { throw BridgeError.invalidArguments }
        let ticket = session.lifecycle.ticket()
        var result = Cleanup(identity: identity, digest: digest)
        do {
            try update(identity, ticket: ticket, checkDevice: true, deleting: true) { transaction in
                if let previous = try self.cleanup(identity, in: transaction), previous.digest != digest {
                    result.stale = true
                    return
                }
                guard try identity.matches(digest, in: transaction) else {
                    result.stale = true
                    return
                }
                result.ticket = ticket
                transaction.write(identity.revocation, digest)
            }
        } catch let error as BridgeError where result.ticket != nil && error.code == "openvpn_identity_clear_failed" {
            // Keep a memory fence and still stop the revoked tunnel. No key is
            // deleted until the marker can be durably committed.
            result.storageError = error.code
        }
        if result.stale { return result.map }
        pending[identity] = result
        cleaning = identity
        return nil
    }

    func revocationFailed(stopError: String) throws -> [String: Any] {
        guard let identity = cleaning, var result = pending[identity] else { throw BridgeError.cancelled }
        result.ticket = nil
        result.stopError = stopError
        pending[identity] = result
        cleaning = nil
        return result.map
    }

    func cleanAdmitted(_ call: BridgeCall) throws -> [String: Any] {
        let identity = try OpenVpnIdentity(call)
        guard cleaning == identity, var result = pending[identity],
              result.digest == (try call.string("csr_sha256")), let ticket = result.ticket else {
            throw BridgeError.cancelled
        }
        defer {
            result.ticket = nil
            pending[identity] = result.cleared ? nil : result
            cleaning = nil
        }
        result.stopped = true
        result.ticket = nil
        if result.storageError == nil {
            do {
                try update(identity, ticket: ticket, checkDevice: true, deleting: true) { transaction in
                    guard transaction.read(identity.revocation) == result.digest else {
                        throw BridgeError.cancelled
                    }
                    // Both generations and the marker are removed atomically.
                    try Self.clearIdentity(
                        accountId: identity.account, deviceId: identity.device, transaction: &transaction
                    )
                }
                result.cleared = true
            } catch let error as BridgeError where error.code == "openvpn_identity_clear_failed" {
                result.storageError = error.code
            }
        }
        return result.map
    }
}
