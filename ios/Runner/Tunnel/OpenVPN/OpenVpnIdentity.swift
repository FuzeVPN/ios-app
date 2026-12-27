import CryptoKit
import Foundation

extension StoreKeys {
    static let openVpnPrefix = "fuzevpn.openvpn."
}

struct OpenVpnIdentity: Hashable {
    enum Generation: String {
        case a, b
        var other: Generation { self == .a ? .b : .a }
    }

    let account: String
    let device: String
    let prefix: String

    init(account: String, device: String) {
        self.account = account
        self.device = device
        prefix = StoreKeys.openVpnPrefix + String(Self.digest(device).prefix(40)) + "."
    }

    init(_ call: BridgeCall) throws {
        self.init(account: try call.accountId(), device: try call.deviceId())
        guard SecureStore.validIdentifier(account), device.utf8.count <= 128 else {
            throw BridgeError.invalidArguments
        }
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func slot(_ field: String, _ generation: Generation = .a) -> SecureStore.Slot {
        StoreKeys.account(account, prefix + (generation == .a ? "" : "b.") + field)
    }

    var revocation: SecureStore.Slot { slot("revocation_pending") }

    /// A DELETE may finish after a replacement CSR was submitted or even
    /// activated. The two reusable slot names alone cannot identify its keys.
    private func releaseId(in transaction: SecureStore.Transaction) throws -> String {
        let (active, pending) = try generations(transaction)
        func reference(_ generation: Generation) -> String {
            let csr = transaction.read(slot("csr", generation))
            return generation.rawValue + ":" + (csr.map(Self.digest) ?? "-")
        }
        let keys = reference(active) + "|" + (pending.map(reference) ?? "-")
        return Self.digest(account + "|" + device + "|" + keys)
    }

    func markRelease(in transaction: inout SecureStore.Transaction) throws -> String {
        let id = try releaseId(in: transaction)
        transaction.write(slot("release_pending"), id)
        return id
    }

    func pendingRelease(in transaction: SecureStore.Transaction) throws -> String? {
        guard let id = transaction.read(slot("release_pending")),
              id == (try releaseId(in: transaction)) else { return nil }
        return id
    }

    func permitsRelease(_ call: BridgeCall, in transaction: SecureStore.Transaction) throws -> Bool {
        let id = try call.string("release_id")
        guard Self.validDigest(id) else { throw BridgeError.invalidArguments }
        return try pendingRelease(in: transaction) == id
    }

    func generations(_ transaction: SecureStore.Transaction) throws -> (active: Generation, pending: Generation?) {
        guard let active = Generation(rawValue: transaction.read(slot("active_generation")) ?? "a") else {
            throw BridgeError("openvpn_renewal_state_invalid")
        }
        guard let pending = transaction.read(slot("renewal_pending")) else { return (active, nil) }
        guard pending == active.other.rawValue else { throw BridgeError("openvpn_renewal_state_invalid") }
        return (active, active.other)
    }

    func verifySession(_ transaction: SecureStore.Transaction, checkDevice: Bool) throws {
        try transaction.requireSession(account)
        if checkDevice && transaction.read(StoreKeys.currentDevice(account)) != device {
            throw BridgeError.cancelled
        }
    }

    private func erase(_ generation: Generation, in transaction: inout SecureStore.Transaction) {
        for name in ["private", "csr", "certificate", "ca", "tls_crypt_v2", "profile", "network", "not_after"] {
            transaction.remove(slot(name, generation))
        }
    }

    /// The private key and CSR are committed together, including the pending
    /// marker. Replays always get the identical PEM until the signer explicitly
    /// asks us to replace an expired pending request.
    func csr(renewal: Bool, replace: Bool, in transaction: inout SecureStore.Transaction) throws -> String {
        guard !replace || renewal else { throw BridgeError.invalidArguments }
        guard transaction.read(revocation) == nil else { throw BridgeError("openvpn_identity_cleanup_pending") }
        let (active, pending) = try generations(transaction)
        let generation = renewal ? active.other : active
        let csrSlot = slot("csr", generation)
        let keySlot = slot("private", generation)
        if renewal && (pending == nil || replace) {
            erase(generation, in: &transaction)
        }
        if let existing = transaction.read(csrSlot) {
            if let pem = transaction.read(keySlot),
               (try? P256.Signing.PrivateKey(pemRepresentation: pem)) != nil,
               (try? PEMText.decode(existing, label: "CERTIFICATE REQUEST"))?.count == 1 {
                return existing
            }
            guard renewal else { throw BridgeError("openvpn_identity_unavailable") }
            erase(generation, in: &transaction)
        }
        if transaction.read(slot("certificate", generation)) != nil || transaction.read(keySlot) != nil {
            throw BridgeError("openvpn_identity_unavailable")
        }
        let created: (privateKeyPem: String, csrPem: String)
        do {
            created = try CSRBuilder.makeIdentity()
        } catch CSRBuilderError.signatureCheckFailed {
            throw BridgeError("openvpn_csr_generation_failed")
        } catch {
            throw BridgeError("openvpn_key_generation_failed")
        }
        transaction.write(keySlot, created.privateKeyPem)
        transaction.write(csrSlot, created.csrPem)
        transaction.remove(slot("release_pending"))
        if renewal {
            transaction.write(slot("renewal_pending"), generation.rawValue)
            transaction.remove(slot("retired_generation"))
        }
        return created.csrPem
    }

    func status(_ transaction: SecureStore.Transaction) throws -> [String: Any] {
        let (active, pending) = try generations(transaction)
        var result: [String: Any] = ["status": "missing", "renewal_pending": pending != nil]
        if let id = try pendingRelease(in: transaction) { result["pending_release"] = id }
        guard let pem = transaction.read(slot("certificate", active)) else {
            return result
        }
        guard let certificate = try? OpenVpnCertificate(pem: pem) else {
            throw BridgeError("openvpn_profile_unavailable")
        }
        guard let date = transaction.read(slot("not_after", active)).flatMap(OpenVpnCertificate.parseInstant),
              abs(certificate.notAfter.timeIntervalSince(date)) <= 1 else {
            throw BridgeError("openvpn_certificate_expiry_mismatch")
        }
        result["status"] = certificate.status(at: Date())
        result["not_after"] = certificate.expiration
        return result
    }

    /// The signer revokes the previous certificate when it issues a renewal.
    /// Activate the new generation before starting Core. Defer destruction of
    /// the previous key until the provider has confirmed the new connection.
    func activate(_ activation: OpenVpnActivation, in transaction: inout SecureStore.Transaction) throws -> TunnelStage {
        guard transaction.read(revocation) == nil else { throw BridgeError("openvpn_identity_cleanup_pending") }
        let (active, pending) = try generations(transaction)
        let target: Generation
        if activation.renewal {
            guard let pending else { throw BridgeError("openvpn_renewal_not_prepared") }
            target = pending
        } else {
            guard pending == nil else { throw BridgeError("openvpn_renewal_required") }
            target = active
        }
        guard let csr = transaction.read(slot("csr", target)),
              (try? PEMText.decode(csr, label: "CERTIFICATE REQUEST"))?.count == 1 else {
            throw BridgeError("openvpn_csr_required")
        }
        guard let pem = transaction.read(slot("private", target)),
              let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) else {
            throw BridgeError("openvpn_identity_unavailable")
        }
        guard activation.certificate.matches(key) else {
            throw BridgeError("openvpn_certificate_identity_mismatch")
        }
        if activation.preserve && !activation.renewal,
           let previous = transaction.read(slot("certificate", target)),
           !previous.utf8.elementsEqual(activation.certificatePEM.utf8) {
            throw BridgeError("openvpn_migration_certificate_mismatch")
        }
        let stage = activation.stage(account: account, device: device, csr: csr, key: pem)
        guard var encoded = try? stage.connect.encoded() else { throw BridgeError("profile_too_large") }
        encoded.resetBytes(in: 0..<encoded.count)

        // Store structured provider input. Only Core serializes the final profile.
        let encoder = JSONEncoder()
        let settings = activation.arguments.filter {
            $0.key != "certificatePem" && $0.key != "caCertificatePem" && $0.key != "tlsCryptV2ClientKey"
        }
        let profile = try encoder.encode(settings)
        let network = try encoder.encode(activation.network)
        transaction.write(slot("certificate", target), activation.certificatePEM)
        transaction.write(slot("ca", target), activation.caPEM)
        transaction.write(slot("tls_crypt_v2", target), activation.tlsCryptKey)
        transaction.write(slot("profile", target), String(decoding: profile, as: UTF8.self))
        transaction.write(slot("network", target), String(decoding: network, as: UTF8.self))
        transaction.write(slot("not_after", target), activation.certificate.expiration)
        if activation.renewal {
            transaction.write(slot("active_generation"), target.rawValue)
            transaction.write(slot("retired_generation"), active.rawValue)
            transaction.remove(slot("renewal_pending"))
            transaction.remove(slot("release_pending"))
        }
        return stage
    }

    func retireAfterProof(_ stage: TunnelStage, in transaction: inout SecureStore.Transaction) throws {
        let (active, pending) = try generations(transaction)
        guard pending == nil, transaction.read(slot("retired_generation")) == active.other.rawValue,
              let proven = stage.connect.secret?["binding"]?["csr"]?.stringValue,
              transaction.read(slot("csr", active)) == proven,
              transaction.read(revocation) == nil else { return }
        erase(active.other, in: &transaction)
        transaction.remove(slot("retired_generation"))
    }

    func matches(_ digest: String, in transaction: SecureStore.Transaction) throws -> Bool {
        if let current = transaction.read(revocation) {
            guard Self.validDigest(current) else { throw BridgeError("openvpn_identity_clear_failed") }
            return current == digest
        }
        let (active, pending) = try generations(transaction)
        var candidates = [active]
        if let pending { candidates.append(pending) }
        return candidates.contains {
            transaction.read(slot("csr", $0)).map(Self.digest) == digest
        }
    }

    static func validDigest(_ digest: String) -> Bool {
        digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
