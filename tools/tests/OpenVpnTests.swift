import CryptoKit
import Foundation

/// Run with bash tools/tests/openvpn.sh. All keys and certificates are
/// ephemeral. The only persisted output of the script is the test binary.
@main
struct OpenVpnTests {
    typealias Transaction = SecureStore.Transaction
    static let identity = OpenVpnIdentity(account: "test-account", device: "test-device")

    static func main() throws {
        var transaction = Transaction()
        let csr = try identity.csr(renewal: false, replace: false, in: &transaction)
        let replay = try identity.csr(renewal: false, replace: false, in: &transaction)
        precondition(csr == replay && csr.hasSuffix("-----END CERTIFICATE REQUEST-----\n"))
        precondition(OpenVpnIdentity.validDigest(OpenVpnIdentity.digest(csr)))
        let initial = try identity.status(transaction)
        precondition(initial["status"] as? String == "missing")
        try releases(transaction)
        let key = try privateKey(transaction, .a)
        let fields = try activationFields(key)
        try validate(fields)
        let activation = try decode(fields)
        let stage = try identity.activate(activation, in: &transaction)
        precondition(stage.owner == .openvpn && stage.ipFamilies == ["ipv4", "ipv6"])
        precondition(stage.prepare.secret == nil && stage.prepare.args?["tlsCryptV2ClientKey"] == nil)
        precondition(stage.connect.args?["privateKeyPem"] == nil)
        precondition(stage.connect.secret?["privateKeyPem"]?.stringValue == key.pemRepresentation)
        precondition(stage.connect.secret?["binding"]?["csr"]?.stringValue == csr)
        let status = try identity.status(transaction)
        precondition(status["status"] as? String == "valid")
        precondition(status["not_after"] as? String == "2060-01-02T03:04:05Z")

        var migration = try activationFields(key, serial: 2)
        migration["preserve_existing_certificate"] = true
        try expect("openvpn_migration_certificate_mismatch") {
            _ = try identity.activate(decode(migration), in: &transaction)
        }
        try renewal(activation, previous: csr, in: &transaction)
        print("OpenVPN identity checks passed")
    }

    /// A release survives a lost answer, including before the first
    /// certificate is received. A late reply cannot erase a new key even
    /// when the very same slot was reused.
    private static func releases(_ original: Transaction) throws {
        var tx = original
        let release = try identity.markRelease(in: &tx)
        let same = try identity.markRelease(in: &tx)
        precondition(release == same && OpenVpnIdentity.validDigest(release))
        let key = SymmetricKey(size: .bits256)
        let data = try tx.sealed(using: key)
        tx = try Transaction(opening: data, using: key)
        let status = try identity.status(tx)
        precondition(status["status"] as? String == "missing")
        precondition(status["pending_release"] as? String == release)
        let old = BridgeCall(method: "clearOpenVpnIdentity", arguments: ["release_id": release])
        let allowed = try identity.permitsRelease(old, in: tx)
        precondition(allowed)
        try expect("invalid_arguments") {
            _ = try identity.permitsRelease(BridgeCall(method: old.method, arguments: [:]), in: tx)
        }

        tx.removeAccountKeys(identity.account, prefix: identity.prefix)
        _ = try identity.csr(renewal: false, replace: false, in: &tx)
        let newRelease = try identity.markRelease(in: &tx)
        let stale = try identity.permitsRelease(old, in: tx)
        precondition(!stale && newRelease != release)
        let newer = BridgeCall(method: old.method, arguments: ["release_id": newRelease])
        _ = try identity.csr(renewal: true, replace: false, in: &tx)
        let beforeRenewal = try identity.permitsRelease(newer, in: tx)
        precondition(!beforeRenewal)
        let renewing = try identity.markRelease(in: &tx)
        _ = try identity.csr(renewal: true, replace: true, in: &tx)
        let pending = try identity.pendingRelease(in: tx)
        let replacement = try identity.markRelease(in: &tx)
        precondition(pending == nil && replacement != renewing)
    }

    private static func renewal(_ active: OpenVpnActivation, previous: String,
                                in transaction: inout Transaction) throws {
        // The tunnel still runs on the active generation while a renewal is
        // prepared or replaced.
        let running = activeGeneration(transaction)
        precondition(running.count == 8)
        let abandoned = try identity.csr(renewal: true, replace: false, in: &transaction)
        precondition(activeGeneration(transaction) == running)
        let pending = try identity.csr(renewal: true, replace: true, in: &transaction)
        precondition(activeGeneration(transaction) == running)
        let live = try identity.status(transaction)
        precondition(live["status"] as? String == "valid" && live["renewal_pending"] as? Bool == true)
        precondition(pending != abandoned && previous != pending)
        let key = SymmetricKey(size: .bits256)
        let sealed = try transaction.sealed(using: key)
        transaction = try Transaction(opening: sealed, using: key)
        let replay = try identity.csr(renewal: true, replace: false, in: &transaction)
        precondition(replay == pending)
        let stale = try identity.matches(OpenVpnIdentity.digest(abandoned), in: transaction)
        precondition(!stale)
        try expect("openvpn_renewal_required") {
            _ = try identity.activate(active, in: &transaction)
        }
        var mismatch = try activationFields(privateKey(transaction, .a))
        mismatch["renewal"] = true
        try expect("openvpn_certificate_identity_mismatch") {
            _ = try identity.activate(decode(mismatch), in: &transaction)
        }

        var fields = try activationFields(privateKey(transaction, .b))
        fields["renewal"] = true
        let release = try identity.markRelease(in: &transaction)
        let stage = try identity.activate(decode(fields), in: &transaction)
        let delayed = BridgeCall(method: "clearOpenVpnIdentity", arguments: ["release_id": release])
        let staleRelease = try identity.permitsRelease(delayed, in: transaction)
        precondition(!staleRelease && transaction.read(identity.slot("release_pending")) == nil)
        let generations = try identity.generations(transaction)
        precondition(generations.active == .b && generations.pending == nil)
        precondition(transaction.read(identity.slot("csr", .a)) == previous)
        precondition(transaction.read(identity.slot("csr", .b)) == pending)
        try identity.retireAfterProof(stage, in: &transaction)
        precondition(transaction.read(identity.slot("private", .a)) == nil)
        precondition(transaction.read(identity.slot("retired_generation")) == nil)
        let revoked = OpenVpnIdentity.digest(pending)
        let matches = try identity.matches(revoked, in: transaction)
        precondition(matches)
        transaction.write(identity.revocation, revoked)
        try expect("openvpn_identity_cleanup_pending") {
            _ = try identity.csr(renewal: false, replace: false, in: &transaction)
        }
    }

    /// What the running tunnel was started with, in the generation `a`.
    private static func activeGeneration(_ transaction: Transaction) -> [String] {
        ["private", "csr", "certificate", "ca", "tls_crypt_v2", "profile", "network", "not_after"]
            .compactMap { transaction.read(identity.slot($0, .a)) }
    }

    private static func decode(_ arguments: [String: Any]) throws -> OpenVpnActivation {
        try OpenVpnActivation(BridgeCall(method: "connectOpenVpn", arguments: arguments))
    }

    private static func validate(_ fields: [String: Any]) throws {
        let invalid = "openvpn_activation_invalid"
        let cases: [(String, Any, String)] = [
            ("endpoint", "192.000.2.1", invalid),
            ("addresses", ["10.1.0.2/32", "2001:db8::1/128"], invalid),
            ("dns", ["10.1.0.1\nredirect-gateway"], invalid),
            ("ciphers", ["AES-128-GCM", "AES-128-GCM"], "openvpn_cipher_invalid"),
            ("remote_cert_tls_server", false, "openvpn_tls_verification_required"),
            ("not_after", "2060-01-02T03:04:07Z", "openvpn_certificate_expiry_mismatch"),
        ]
        for (field, value, code) in cases {
            var changed = fields
            changed[field] = value
            try expect(code) { _ = try decode(changed) }
        }
        let cert = try decode(fields).certificate
        precondition(cert.status(at: cert.notAfter) == "expired")
        precondition(cert.status(at: cert.notAfter.addingTimeInterval(-604800)) == "expiring")
        precondition(cert.status(at: cert.notAfter.addingTimeInterval(-604801)) == "valid")
    }

    private static func expect(_ code: String, _ test: () throws -> Void) throws {
        do {
            try test()
            preconditionFailure("Expected error \(code)")
        } catch let error as BridgeError {
            precondition(error.code == code)
        }
    }

    private static func privateKey(_ transaction: Transaction,
                                   _ generation: OpenVpnIdentity.Generation) throws -> P256.Signing.PrivateKey {
        guard let pem = transaction.read(identity.slot("private", generation)) else {
            throw BridgeError("openvpn_identity_unavailable")
        }
        return try P256.Signing.PrivateKey(pemRepresentation: pem)
    }

    private static func activationFields(_ key: P256.Signing.PrivateKey,
                                         serial: Int = 1) throws -> [String: Any] {
        // A self-signed X.509 v1 fixture with UTCTime and GeneralizedTime.
        let algorithm = DEREncoder.sequence([DEREncoder.objectIdentifier([1, 2, 840, 10045, 4, 3, 2])])
        let name = CSRBuilder.subject(commonName: "test")
        let validity = DEREncoder.sequence([
            DEREncoder.tlv(0x17, Array("200102030405Z".utf8)),
            DEREncoder.tlv(0x18, Array("20600102030405Z".utf8)),
        ])
        let tbs = DEREncoder.sequence([
            DEREncoder.integer(serial), algorithm, name, validity, name,
            CSRBuilder.subjectPublicKeyInfo(key.publicKey),
        ])
        let signature = try key.signature(for: Data(tbs))
        let der = DEREncoder.sequence([tbs, algorithm, DEREncoder.bitString(Array(signature.derRepresentation))])
        let cert = PEMText.encode(der, label: "CERTIFICATE")
        return [
            "certificate_pem": cert, "ca_certificate_pem": cert,
            "tls_crypt_v2_client_key": PEMText.encode([1, 2, 3], label: "OpenVPN tls-crypt-v2 client key"),
            "location_id": "test-location", "location_name": "Test",
            "server_name": "vpn.example", "remote_cert_tls_server": true,
            "endpoint": "192.0.2.1", "dns": ["10.1.0.1"], "address": "10.1.0.2/32",
            "addresses": ["10.1.0.2/32", "fd00::2/128"], "ip_families": ["ipv4", "ipv6"],
            "allowed_ips": ["0.0.0.0/0", "::/0"], "ciphers": ["AES-256-GCM"],
            "not_after": "2060-01-02T03:04:05.000Z",
        ]
    }
}
