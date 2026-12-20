import Darwin
import Foundation
import Security

/// Validate the activation before committing a renewal. The provider repeats
/// validation against OpenVPN Core's parser and the server's PUSH_REPLY.
struct OpenVpnActivation {
    let certificate: OpenVpnCertificate
    let certificatePEM: String
    let caPEM: String
    let tlsCryptKey: String
    let ipFamilies: [String]
    let locationId: String
    let locationName: String
    let protection: [String: JSONValue]
    let arguments: [String: JSONValue]
    let network: [String: JSONValue]
    let renewal: Bool
    let preserve: Bool

    init(_ call: BridgeCall) throws {
        let invalid = BridgeError("openvpn_activation_invalid")
        let name = try call.string("location_name")
        let location = try call.string("location_id")
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.utf16.count <= 96, name.rangeOfCharacter(from: .controlCharacters) == nil,
              location.range(of: #"\A[A-Za-z0-9._-]{1,160}\z"#, options: .regularExpression) != nil
        else { throw BridgeError.invalidArguments }
        locationId = location
        locationName = name
        renewal = try call.optionalBool("renewal") ?? false
        preserve = try call.optionalBool("preserve_existing_certificate") ?? false
        guard try call.bool("remote_cert_tls_server") else {
            throw BridgeError("openvpn_tls_verification_required")
        }
        let endpoint = try call.string("endpoint")
        let server = try call.string("server_name")
        let dns = try call.stringList("dns")
        let address = try call.string("address")
        guard Self.ipv4(endpoint), address.hasSuffix("/32"), Self.ipv4(String(address.dropLast(3))),
              (1...8).contains(dns.count), dns.allSatisfy(Self.ipv4),
              server.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._-]{0,252}\z"#, options: .regularExpression) != nil
        else { throw invalid }

        let ciphers = try call.stringList("ciphers")
        let allowed: Set<String> = ["AES-256-GCM", "AES-128-GCM", "CHACHA20-POLY1305"]
        guard (1...3).contains(ciphers.count), Set(ciphers).count == ciphers.count,
              Set(ciphers).isSubset(of: allowed) else { throw BridgeError("openvpn_cipher_invalid") }

        let legacy = !call.has("ip_families") && !call.has("addresses")
        let families = try legacy ? ["ipv4"] : call.stringList("ip_families")
        let addresses = try legacy ? [address] : call.stringList("addresses")
        let routes = try legacy && !call.has("allowed_ips") ? ["0.0.0.0/0"] : call.stringList("allowed_ips")
        let dualStack = families == ["ipv4", "ipv6"]
        guard (families == ["ipv4"] || dualStack), addresses.count == families.count,
              addresses.first == address, !dualStack || Self.ulaAddress(addresses[1]),
              routes == (dualStack ? ["0.0.0.0/0", "::/0"] : ["0.0.0.0/0"]) else { throw invalid }
        ipFamilies = families

        let pem = try call.string("certificate_pem")
        let ca = try call.string("ca_certificate_pem")
        let tls = try call.string("tls_crypt_v2_client_key")
        let chain = try PEMText.decode(ca, label: "CERTIFICATE")
        let keys = try PEMText.decode(tls, label: "OpenVPN tls-crypt-v2 client key", limit: 8192)
        guard chain.allSatisfy({ SecCertificateCreateWithData(nil, $0 as CFData) != nil }),
              keys.count == 1, let expiry = OpenVpnCertificate.parseInstant(try call.string("not_after"))
        else { throw invalid }
        let leaf = try OpenVpnCertificate(pem: pem)
        guard expiry > Date(), leaf.notAfter > Date() else {
            throw BridgeError("openvpn_certificate_expired")
        }
        guard abs(leaf.notAfter.timeIntervalSince(expiry)) <= 1 else {
            throw BridgeError("openvpn_certificate_expiry_mismatch")
        }
        certificate = leaf
        certificatePEM = pem
        caPEM = ca
        tlsCryptKey = tls

        let flags: [String: JSONValue] = [
            "killSwitch": .bool(false), "dnsProtection": .bool(true),
            "webRtcProtection": .bool(false), "ipv4Only": .bool(!dualStack),
        ]
        protection = flags
        network = [
            "version": .int(1), "ip_families": .array(families.map(JSONValue.string)),
            "addresses": .array(addresses.map(JSONValue.string)),
            "allowed_ips": .array(routes.map(JSONValue.string)),
        ]
        var args: [String: JSONValue] = [
            "certificatePem": .string(pem), "caCertificatePem": .string(ca),
            "tlsCryptV2ClientKey": .string(tls), "serverName": .string(server),
            "endpoint": .string(endpoint), "address": .string(address),
            "addresses": .array(addresses.map(JSONValue.string)),
            "allowedIps": .array(routes.map(JSONValue.string)),
            "ipv6Enabled": .bool(dualStack), "remoteCertTlsServer": .bool(true),
            "dns": .array(dns.map(JSONValue.string)), "ciphers": .array(ciphers.map(JSONValue.string)),
        ]
        args.merge(flags) { _, flag in flag }
        arguments = args
    }

    private static func ipv4(_ value: String) -> Bool {
        guard value.utf8.count <= 15 else { return false }
        let segments = value.split(separator: ".", omittingEmptySubsequences: false)
        return segments.count == 4 && segments.allSatisfy {
            guard let octet = UInt8($0) else { return false }
            return String(octet) == String($0)
        }
    }

    private static func ulaAddress(_ value: String) -> Bool {
        guard value.utf8.count <= 43, value.hasSuffix("/128"),
              !value.utf8.contains(0) else { return false }
        var parsed = in6_addr()
        guard String(value.dropLast(4)).withCString({ inet_pton(AF_INET6, $0, &parsed) }) == 1 else {
            return false
        }
        return withUnsafeBytes(of: parsed) { ($0[0] & 0xfe) == 0xfc }
    }

    func stage(account: String, device: String, csr: String, key: String) -> TunnelStage {
        let secret: JSONValue = .object([
            "privateKeyPem": .string(key),
            "binding": .object([
                "user": .string("ios"), "account": .string(account),
                "device": .string(device), "csr": .string(csr),
            ]),
        ])
        // The start options only contain the protection flags. The activation
        // and private key travel in one live sendProviderMessage call.
        return TunnelStage(
            accountId: account, deviceId: device, locationId: locationId, locationName: locationName,
            ipFamilies: ipFamilies, owner: .openvpn,
            prepare: TunnelRequest(method: TunnelMethod.openvpn("prepareConnection"), args: .object(protection)),
            connect: TunnelRequest(
                method: TunnelMethod.openvpn("importAndConnect"), args: .object(arguments), secret: secret
            )
        )
    }
}
