import CryptoKit
import Darwin
import Foundation
import Security

/// Only numeric hosts cross the engine boundary. Never ask a resolver to
/// interpret an invalid literal or route part of a full-tunnel profile.
enum WireValue {
    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
    }

    static func identifier(_ text: String) -> Bool {
        matches(text, "[A-Za-z0-9_-]{3,128}")
    }

    static func displayName(_ name: String) -> Bool {
        name.utf16.count <= 96 && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !name.utf16.contains(where: { $0 < 32 || (127...159).contains($0) })
    }

    static func ipv4(_ value: String) -> [UInt8]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard value.utf8.count <= 15, parts.count == 4 else { return nil }
        var result: [UInt8] = []
        for part in parts {
            guard let byte = UInt8(part), String(byte) == part else { return nil }
            result.append(byte)
        }
        return result
    }

    static func unicast(_ value: String) -> Bool {
        guard let ip = ipv4(value) else { return false }
        return (1...223).contains(ip[0]) && ip[0] != 127
    }

    static func endpoint(_ value: String, amnezia: Bool) -> Bool {
        guard value.hasSuffix(amnezia ? ":51821" : ":51820") else { return false }
        let host = String(value.dropLast(6))
        return amnezia ? unicast(host) : ipv4(host) != nil
    }

    static func ipv6(_ value: String) -> [UInt8]? {
        guard (2...45).contains(value.utf8.count), !value.contains("\0") else { return nil }
        var ip = in6_addr()
        guard inet_pton(AF_INET6, value, &ip) == 1 else { return nil }
        return withUnsafeBytes(of: &ip) { Array($0) }
    }

    static func key(_ value: String) -> Data? {
        guard value.utf8.count == 44, let bytes = Data(base64Encoded: value),
              bytes.count == 32, bytes.contains(where: { $0 != 0 }),
              bytes.base64EncodedString() == value else { return nil }
        return bytes
    }

    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// The WireGuard and AmneziaWG slots never share a key. X25519 public keys
/// and the provider's binding are always derived from the same private key.
struct WireIdentity {
    let publicKey: String
    let encoded: String

    init() throws {
        var scalar = Data(count: 32)
        defer { scalar.resetBytes(in: 0..<scalar.count) }
        let status = scalar.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            guard let base = bytes.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, bytes.count, base)
        }
        guard status == errSecSuccess else { throw BridgeError("key_generation_failed") }
        try self.init(scalar: &scalar)
    }

    init(reading value: String?) throws {
        guard let value else { throw BridgeError("wireguard_identity_unavailable") }
        guard var bytes = WireValue.key(value) else { throw BridgeError("wireguard_identity_invalid") }
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        try self.init(scalar: &bytes)
    }

    // Derive both representations from one canonical WireGuard scalar before
    // clearing the caller-owned buffer. Never mutate CryptoKit's key storage.
    private init(scalar: inout Data) throws {
        scalar[0] &= 248
        scalar[31] = (scalar[31] & 127) | 64
        guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: scalar) else {
            throw BridgeError("wireguard_identity_invalid")
        }
        publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        encoded = scalar.base64EncodedString()
    }

    static func slot(_ account: String, amnezia: Bool) -> SecureStore.Slot {
        amnezia ? StoreKeys.amneziaPrivateKey(account) : StoreKeys.wireGuardPrivateKey(account)
    }

    func secret(account: String, device: String, recovery: [String: JSONValue]) -> JSONValue {
        var fields = recovery
        fields["privateKey"] = .string(encoded)
        fields["binding"] = .object([
            "user": .string(device), "account": .string(account), "publicKey": .string(publicKey)
        ])
        return .object(fields)
    }
}

enum WireTransport: String {
    case direct, auto, stealth

    init(call: BridgeCall) throws {
        if let name = try call.optionalString("transport") {
            guard let value = Self(rawValue: name) else { throw BridgeError.invalidArguments }
            self = value
        } else {
            guard call.method != "connectCachedWireGuard" else { throw BridgeError.invalidArguments }
            self = .direct
        }
    }
}

/// Holds the validated public fields and (only for AmneziaWG) node header
/// parameters. This object may only be persisted in the sealed store.
struct WireProfile {
    let accountId: String
    let deviceId: String
    let locationId: String
    let locationName: String
    let endpoint: String
    let ipFamilies: [String]
    let amnezia: Bool
    let fields: [String: JSONValue]

    init(call: BridgeCall, amnezia: Bool) throws {
        guard var values = JSONValue(any: call.arguments)?.objectValue else { throw BridgeError.invalidArguments }
        values.removeValue(forKey: "diagnostic_trace_id")
        values.removeValue(forKey: "diagnostic_span_id")
        if call.method == "cacheWireGuardProfile" || call.method == "cacheAmneziaProfile" {
            values.removeValue(forKey: "public_key")
        }
        if !amnezia {
            let mode = try WireTransport(call: call)
            guard call.method != "cacheWireGuardProfile" || mode == .direct else {
                throw BridgeError.invalidArguments
            }
            values.removeValue(forKey: "transport")
        }
        try self.init(values, amnezia: amnezia)
    }

    init(_ input: [String: JSONValue], amnezia: Bool) throws {
        var values = input
        let common: Set<String> = [
            "account_id", "device_id", "location_id", "location_name", "endpoint", "server_public_key",
            "addresses", "ip_families", "allowed_ips", "dns"
        ]
        let special: Set<String> = amnezia ? [
            "schema_version", "protocol", "protocol_version", "state", "mtu",
            "persistent_keepalive_seconds", "parameters"
        ] : ["address"]
        if !amnezia, values["addresses"] == nil, values["ip_families"] == nil, let primary = values["address"] {
            values["addresses"] = .array([primary])
            values["ip_families"] = .array([.string("ipv4")])
        }
        guard Set(values.keys) == common.union(special),
              let account = values["account_id"]?.stringValue, WireValue.identifier(account),
              let device = values["device_id"]?.stringValue, WireValue.identifier(device),
              let location = values["location_id"]?.stringValue, WireValue.identifier(location),
              let name = values["location_name"]?.stringValue, WireValue.displayName(name),
              let server = values["server_public_key"]?.stringValue, WireValue.key(server) != nil,
              let endpoint = values["endpoint"]?.stringValue, WireValue.endpoint(endpoint, amnezia: amnezia),
              let addresses = values["addresses"]?.arrayValue, (1...2).contains(addresses.count),
              let primary = addresses[0].stringValue, primary.hasSuffix("/32"),
              let ip = WireValue.ipv4(String(primary.dropLast(3))),
              let resolvers = values["dns"]?.arrayValue, (1...8).contains(resolvers.count) else {
            throw BridgeError.invalidArguments
        }
        for item in resolvers {
            guard let dns = item.stringValue, WireValue.ipv4(dns) != nil,
                  !amnezia || WireValue.unicast(dns) else { throw BridgeError.invalidArguments }
        }
        let dual = addresses.count == 2
        let families = dual ? ["ipv4", "ipv6"] : ["ipv4"]
        let routes = dual ? ["0.0.0.0/0", "::/0"] : ["0.0.0.0/0"]
        guard values["ip_families"] == .array(families.map(JSONValue.string)),
              values["allowed_ips"] == .array(routes.map(JSONValue.string)) else {
            throw BridgeError.invalidArguments
        }
        if dual {
            guard let address = addresses[1].stringValue, address.hasSuffix("/128"),
                  let host = WireValue.ipv6(String(address.dropLast(4))), host[0] & 0xfe == 0xfc else {
                throw BridgeError.invalidArguments
            }
        }
        if amnezia {
            let siteLocal = ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1])) ||
                (ip[0] == 192 && ip[1] == 168)
            guard siteLocal, values["schema_version"] == .int(1),
                  values["protocol"] == .string("amneziawg"), values["protocol_version"] == .string("3.1"),
                  values["state"] == .string("ready"), values["mtu"] == .int(1280),
                  values["persistent_keepalive_seconds"] == .int(25),
                  let parameters = values["parameters"]?.objectValue, parameters.count == 11,
                  parameters["RandomTrailers"] == .bool(true), parameters["DisableCookies"] == .bool(false),
                  let key = parameters["HeaderProtectionKey"]?.stringValue, WireValue.key(key) != nil else {
                throw BridgeError.invalidArguments
            }
            for i in 1...4 {
                guard parameters["S\(i)"] == .int(16), parameters["H\(i)"] == .string(String(i)) else {
                    throw BridgeError.invalidArguments
                }
            }
        } else if values["address"] != addresses[0] {
            throw BridgeError.invalidArguments
        }
        accountId = account
        deviceId = device
        locationId = location
        locationName = name
        self.endpoint = endpoint
        ipFamilies = families
        self.amnezia = amnezia
        fields = values
    }

    /// The prepare request may be passed in start options. Keep it free of
    /// profile data. The connect request only travels over provider messages.
    func stage(identity: WireIdentity, stealth: JSONValue? = nil,
               recovery: [String: JSONValue] = [:]) -> TunnelStage {
        let owner: TunnelOwner = amnezia ? .amneziawg : stealth == nil ? .wireguard : .stealth
        var arguments: [String: JSONValue] = [
            "killSwitch": .bool(false), "dnsProtection": .bool(true), "webRtcProtection": .bool(false),
            "ipv4Only": .bool(ipFamilies.count == 1)
        ]
        if stealth != nil { arguments["stealth"] = .bool(true) }
        let prepare = TunnelRequest(
            method: TunnelMethod.wireguard(amnezia ? "prepareAmneziaWgConnection" : "prepareConnection"),
            args: .object(arguments)
        )
        arguments["accountId"] = .string(accountId)
        arguments["deviceId"] = .string(deviceId)
        arguments["serverPublicKey"] = fields["server_public_key"]
        arguments["endpoint"] = .string(endpoint)
        arguments["addresses"] = fields["addresses"]
        arguments["dns"] = fields["dns"]
        arguments["allowedIps"] = fields["allowed_ips"]
        if amnezia {
            arguments["mtu"] = fields["mtu"]
            arguments["persistentKeepaliveSeconds"] = fields["persistent_keepalive_seconds"]
            arguments["parameters"] = fields["parameters"]
        } else {
            arguments["address"] = fields["address"]
            if let stealth {
                arguments["clientPublicKey"] = .string(identity.publicKey)
                arguments["stealth"] = stealth
            }
        }
        let method = amnezia ? "connectAmneziaWg" : stealth == nil ? "connect" : "connectStealth"
        let connect = TunnelRequest(
            method: TunnelMethod.wireguard(method), args: .object(arguments),
            secret: identity.secret(account: accountId, device: deviceId, recovery: recovery)
        )
        return TunnelStage(
            accountId: accountId, deviceId: deviceId, locationId: locationId, locationName: locationName,
            ipFamilies: ipFamilies, owner: owner, prepare: prepare, connect: connect
        )
    }
}
