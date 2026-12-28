// SPDX-License-Identifier: MPL-2.0
//
// Messages exchanged between the FuzeVPN application and its packet tunnel
// app extension. Compiled into both targets: this file is the single
// definition of the wire format.
//
// Transport:
//   * the first request of a session travels in the options of
//     `NETunnelProviderSession.startVPNTunnel(options:)` under
//     `TunnelIPC.startOptionKey` (an NSString holding the JSON request);
//   * every later request uses `sendProviderMessage(_:)` with the UTF-8 JSON
//     request as the message and the UTF-8 JSON reply as the response.
//
// A request names a channel method with its area prefix ("wireguard.connect",
// "openvpn.importAndConnect", "session.status"...). Runner translates
// channel arguments into provider arguments and attaches private keys only
// to the in-memory connect messages, never to the start options.

import Foundation

enum TunnelIPC {
    static let version = 1
    /// Key of the JSON request in the start options of the tunnel session.
    static let startOptionKey = "fuzevpn.request"
    /// Upper bound of a request or reply, in bytes, in both directions.
    static let maximumMessageBytes = 64 * 1024
    /// Error domain of the NSError the provider passes to `startTunnel`'s
    /// completion handler; read back by the app with `fetchLastDisconnectError`.
    static let errorDomain = "com.fuzevpn.tunnel"
    /// Key of the string error code in that NSError's userInfo.
    static let errorCodeKey = "FuzeErrorCode"
    /// Version in `NETunnelProviderProtocol.providerConfiguration`.
    static let configurationVersionKey = "version"
}

/// Protocol families that can own the tunnel session.
enum TunnelOwner: String, Codable, CaseIterable {
    case none
    case wireguard
    case amneziawg
    case stealth
    case openvpn

    var isWireGuardFamily: Bool {
        self == .wireguard || self == .amneziawg || self == .stealth
    }
}

/// Phases of the provider session. `standby` is the Windows "prepared"
/// network protection: the session runs without an engine.
enum TunnelPhase: String, Codable {
    case standby
    case connecting
    case tunnel
}

/// Method names. The area prefix routes the request inside the extension.
enum TunnelMethod {
    // Session-wide, answered on the concurrent status queue.
    static let sessionStatus = "session.status"
    static let sessionSnapshot = "session.snapshot"   // diagnostics snapshot
    static let sessionTrace = "session.trace"         // native local trace
    // Standby without a running engine.
    static let sessionStandby = "session.standby"

    static let wireguardPrefix = "wireguard."
    static let openvpnPrefix = "openvpn."

    static func wireguard(_ name: String) -> String { wireguardPrefix + name }
    static func openvpn(_ name: String) -> String { openvpnPrefix + name }
}

/// A JSON value restricted to what Flutter's standard method codec carries:
/// null, Bool, Int (64-bit), Double, String, arrays and string-keyed maps.
/// Integers and floating-point numbers stay distinct so that validation can
/// reject a float where the Windows broker requires an integer.
enum JSONValue: Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    // MARK: Conversions with Flutter codec values (Any?)

    /// Converts a value received from a FlutterMethodCall. Returns nil for a
    /// type the codec cannot carry (typed data, non-string keys).
    init?(any value: Any?) {
        guard let value = value, !(value is NSNull) else {
            self = .null
            return
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if CFNumberIsFloatType(number as CFNumber) {
                self = .double(number.doubleValue)
            } else {
                self = .int(number.int64Value)
            }
            return
        }
        if let string = value as? String {
            self = .string(string)
            return
        }
        if let array = value as? [Any] {
            var items: [JSONValue] = []
            items.reserveCapacity(array.count)
            for item in array {
                guard let converted = JSONValue(any: item) else { return nil }
                items.append(converted)
            }
            self = .array(items)
            return
        }
        if let dictionary = value as? [AnyHashable: Any] {
            var items: [String: JSONValue] = [:]
            for (key, item) in dictionary {
                guard let key = key.base as? String,
                      let converted = JSONValue(any: item) else { return nil }
                items[key] = converted
            }
            self = .object(items)
            return
        }
        return nil
    }

    /// Value for `FlutterResult` (NSNull for null).
    var anyValue: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return value
        case .int(let value): return NSNumber(value: value)
        case .double(let value): return value
        case .string(let value): return value
        case .array(let values): return values.map { $0.anyValue }
        case .object(let values): return values.mapValues { $0.anyValue }
        }
    }

    // MARK: Accessors

    subscript(key: String) -> JSONValue? {
        if case .object(let values) = self { return values[key] }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let values) = self { return values }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let values) = self { return values }
        return nil
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// Integer value; a floating-point number is not an integer here.
    var intValue: Int64? {
        if case .int(let value) = self { return value }
        return nil
    }

    var isNull: Bool {
        if case .null = self { return true }
        return false
    }
}

extension JSONValue: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let values): try container.encode(values)
        case .object(let values): try container.encode(values)
        }
    }
}

/// Request envelope: `{"v":1,"id":"…","method":"…","args":{…},"secret":{…}}`.
struct TunnelRequest: Codable {
    var v: Int = TunnelIPC.version
    var id: String
    var method: String
    var args: JSONValue?
    var secret: JSONValue?

    init(method: String, args: JSONValue? = nil, secret: JSONValue? = nil) {
        self.id = UUID().uuidString
        self.method = method
        self.args = args
        self.secret = secret
    }

    /// Start options can outlive a provider. No key, activation, account,
    /// endpoint or free-form value may travel through that transport.
    var isSafeStart: Bool {
        guard secret == nil, UUID(uuidString: id) != nil else { return false }
        switch method {
        case "wireguard.prepareConnection", "wireguard.prepareAmneziaWgConnection",
             "openvpn.prepareConnection", TunnelMethod.sessionStandby:
            break
        default:
            return false
        }
        guard let fields = args?.objectValue else {
            return method == TunnelMethod.sessionStandby && (args == nil || args == .null)
        }
        for (key, value) in fields {
            switch key {
            case "killSwitch", "dnsProtection", "webRtcProtection", "ipv4Only", "stealth":
                guard value.boolValue != nil else { return false }
            case "owner" where method == TunnelMethod.sessionStandby:
                guard let owner = value.stringValue, TunnelOwner(rawValue: owner) != nil else { return false }
            default:
                return false
            }
        }
        return true
    }

    func encoded() throws -> Data {
        let data = try JSONEncoder().encode(self)
        guard data.count <= TunnelIPC.maximumMessageBytes else {
            throw TunnelIPCError.messageTooLarge
        }
        return data
    }

    static func decode(_ data: Data) throws -> TunnelRequest {
        guard data.count <= TunnelIPC.maximumMessageBytes else {
            throw TunnelIPCError.messageTooLarge
        }
        let request = try JSONDecoder().decode(TunnelRequest.self, from: data)
        guard request.v == TunnelIPC.version else { throw TunnelIPCError.unsupportedVersion }
        return request
    }
}

/// Automatic hands a direct connect the stages that follow it: the extension
/// can then leave a protocol frozen right after its proof while the
/// application is suspended. They hold keys and travel in `secret` only.
extension TunnelRequest {
    private static let automaticStagesKey = "automaticStages"
    private static let roamingStageKey = "automaticRoamingStage"

    private var isDirectConnect: Bool {
        method == TunnelMethod.wireguard("connect") || method == TunnelMethod.wireguard("connectAmneziaWg")
    }

    private var stageValue: JSONValue {
        var fields = secret?.objectValue ?? [:]
        fields.removeValue(forKey: TunnelRequest.automaticStagesKey)
        fields.removeValue(forKey: TunnelRequest.roamingStageKey)
        return .object(["method": .string(method), "args": args ?? .null, "secret": .object(fields)])
    }

    /// One Stealth stage lists every entry. A direct stage already tried or
    /// skipped on this network stays separate until the attachment changes.
    func handingOver(_ next: [TunnelRequest], onRoaming: TunnelRequest? = nil) -> TunnelRequest {
        guard isDirectConnect, var fields = secret?.objectValue else { return self }
        var stages: [JSONValue] = []
        var relayed = false
        for stage in next {
            if !stage.isDirectConnect {
                if relayed { continue }
                relayed = true
            }
            stages.append(stage.stageValue)
        }
        if stages.isEmpty {
            fields.removeValue(forKey: TunnelRequest.automaticStagesKey)
        } else {
            fields[TunnelRequest.automaticStagesKey] = .array(stages)
        }
        if let other = onRoaming, other.isDirectConnect, other.method != method,
           !next.contains(where: { $0.method == other.method }) {
            fields[TunnelRequest.roamingStageKey] = other.stageValue
        }
        var request = self
        request.secret = .object(fields)
        if (try? request.encoded()) != nil { return request }
        // A reserve must never displace a stage usable on this network.
        return onRoaming == nil ? self : handingOver(next)
    }

    var hasRoamingStage: Bool {
        isDirectConnect && secret?[TunnelRequest.roamingStageKey] != nil
    }

    /// Stealth already carries the WireGuard identity. While its entries
    /// are valid it uses only those entries. The direct plan becomes
    /// available when the provider rebuilds the request as wireguard.connect.
    func reservingAmnezia(_ alternate: TunnelRequest?) -> TunnelRequest {
        guard method == TunnelMethod.wireguard("connectStealth"),
              var fields = secret?.objectValue, fields["stealthAutomatic"]?.boolValue == true,
              let alternate, alternate.method == TunnelMethod.wireguard("connectAmneziaWg") else { return self }
        fields[TunnelRequest.automaticStagesKey] = .array([alternate.stageValue])
        var request = self
        request.secret = .object(fields)
        return (try? request.encoded()) == nil ? self : request
    }

    /// On another network both direct protocols precede Stealth again.
    func afterRoaming() -> TunnelRequest? {
        guard isDirectConnect, var fields = secret?.objectValue,
              let stage = fields.removeValue(forKey: TunnelRequest.roamingStageKey) else { return nil }
        let next = fields[TunnelRequest.automaticStagesKey]?.arrayValue ?? []
        fields[TunnelRequest.automaticStagesKey] = .array([stage] + next)
        var request = self
        request.secret = .object(fields)
        return request
    }

    /// The stages handed over with this connect, in order.
    var automaticStages: [TunnelRequest] {
        guard isDirectConnect, let list = secret?[TunnelRequest.automaticStagesKey]?.arrayValue else { return [] }
        return list.compactMap { item in
            guard let method = item["method"]?.stringValue else { return nil }
            let stage = TunnelRequest(method: method, args: item["args"], secret: item["secret"])
            return stage.isDirectConnect || method == TunnelMethod.wireguard("connectStealth") ? stage : nil
        }
    }
}

/// Error carried back to Dart as a PlatformException(code, message, details).
/// `code` uses the existing vocabulary of test/fixtures/native_channel_contract.json.
struct TunnelError: Codable, Error, Equatable {
    var code: String
    var message: String?
    var details: JSONValue?

    init(_ code: String, message: String? = nil, details: [String: JSONValue]? = nil) {
        self.code = code
        self.message = message
        self.details = details.map { .object($0) }
    }

    /// Error with a `stage` detail, the most common shape.
    static func stage(_ code: String, _ stage: String, osError: Int? = nil) -> TunnelError {
        var details: [String: JSONValue] = ["stage": .string(stage)]
        if let osError = osError { details["os_error"] = .int(Int64(osError)) }
        return TunnelError(code, details: details)
    }

    /// NSError for `startTunnel`'s completion handler. The numeric code is
    /// stable per string code; the string code travels in userInfo.
    var nsError: NSError {
        NSError(
            domain: TunnelIPC.errorDomain,
            code: TunnelError.numericCode(for: code),
            userInfo: [
                TunnelIPC.errorCodeKey: code,
                NSLocalizedDescriptionKey: code,
            ]
        )
    }

    /// Reads an error produced by `nsError` (as returned by
    /// `NEVPNConnection.fetchLastDisconnectError`).
    init?(nsError: NSError) {
        guard nsError.domain == TunnelIPC.errorDomain else { return nil }
        if let code = nsError.userInfo[TunnelIPC.errorCodeKey] as? String {
            self.init(code)
        } else if let code = TunnelError.stringCode(for: nsError.code) {
            self.init(code)
        } else {
            return nil
        }
    }

    /// Stable numeric codes for codes that can end a session, or its start.
    /// Unknown codes map to 1 ("tunnel_failure").
    static let numericCodes: [String: Int] = [
        "tunnel_failure": 1,
        "network_protection_failed": 2,
        "invalid_configuration": 3,
        "connection_cancelled": 4,
        "tunnel_handshake_timeout": 5,
        "endpoint_resolution_failed": 6,
        "stealth_transport_failed": 7,
        "key_unavailable": 8,
        "storage_failure": 9,
        "wireguard_ipv4_unavailable": 10,
        "tunnel_active": 11,
        "invalid_request": 12,
        "runtime_unavailable": 13,
        "start_requires_app": 14,
        "openvpn_connection_failed": 20,
        "openvpn_network_configuration_failed": 21,
        "openvpn_dns_configuration_failed": 22,
        "openvpn_tls_handshake_failed": 23,
        "openvpn_no_server_response": 24,
        "openvpn_profile_rejected": 25,
        "openvpn_client_config_failed": 26,
        "openvpn_transport_failed": 27,
        // An established OpenVPN session can also end with these.
        "openvpn_certificate_expired": 28,
        "openvpn_client_certificate_rejected": 29,
        "openvpn_certificate_validation_failed": 30,
        "openvpn_auth_failed": 31,
        "openvpn_session_expired": 32,
        "openvpn_inactive_timeout": 33,
        "openvpn_connection_timeout": 34,
        "openvpn_client_restart": 35,
        "openvpn_client_halted": 36,
        "openvpn_adapter_failed": 37,
        "openvpn_core_stalled": 38,
    ]

    static func numericCode(for code: String) -> Int {
        numericCodes[code] ?? 1
    }

    static func stringCode(for numeric: Int) -> String? {
        numericCodes.first { $0.value == numeric }?.key
    }
}

/// Reply envelope: `{"v":1,"id":"…","ok":true,"result":…}` or
/// `{"v":1,"id":"…","ok":false,"error":{"code":"…","message":…,"details":…}}`.
struct TunnelReply: Codable {
    var v: Int = TunnelIPC.version
    var id: String
    var ok: Bool
    var result: JSONValue?
    var error: TunnelError?

    static func success(_ id: String, _ result: JSONValue = .null) -> TunnelReply {
        TunnelReply(id: id, ok: true, result: result, error: nil)
    }

    static func failure(_ id: String, _ error: TunnelError) -> TunnelReply {
        TunnelReply(id: id, ok: false, result: nil, error: error)
    }

    /// Reply of a request served while the session may be stopping. A stop
    /// (from Settings, for instance) interrupts the request and then refuses
    /// the settings of its cleanup: that refusal is not why it failed.
    func answered(stopping: Bool) -> TunnelReply {
        guard stopping, !ok else { return self }
        return .failure(id, TunnelError("connection_cancelled"))
    }

    func encoded() -> Data {
        // Encoding a reply cannot fail for JSONValue payloads; fall back to a
        // protocol error if it ever does so the app never waits forever.
        if let data = try? JSONEncoder().encode(self), data.count <= TunnelIPC.maximumMessageBytes {
            return data
        }
        let fallback = TunnelReply.failure(id, TunnelError("broker_protocol_error"))
        return (try? JSONEncoder().encode(fallback)) ?? Data()
    }

    static func decode(_ data: Data) throws -> TunnelReply {
        guard data.count <= TunnelIPC.maximumMessageBytes else {
            throw TunnelIPCError.messageTooLarge
        }
        let reply = try JSONDecoder().decode(TunnelReply.self, from: data)
        guard reply.v == TunnelIPC.version else { throw TunnelIPCError.unsupportedVersion }
        return reply
    }
}

enum TunnelIPCError: Error {
    case messageTooLarge
    case unsupportedVersion
}

/// Reply of `session.status`.
struct TunnelSessionStatus: Codable, Equatable {
    var owner: TunnelOwner
    var phase: TunnelPhase
    var killSwitch: Bool
    var ipv4Only: Bool
    var engineRunning: Bool
    /// nil while no engine runs or before the first observation.
    var peerHealthy: Bool?
    var connectInFlight: Bool
    /// Loopback port of the API relay while it runs (see resolveApiAddresses).
    var relayPort: Int?
    /// Optional samples allow one status round trip per refresh.
    var received: Int? = nil
    var sent: Int? = nil
    var latestHandshake: Int? = nil
    /// The interface is still held while a previously proven path is repaired.
    var recovering: Bool? = nil
    var stealthRecoveryStalled: Bool? = nil
    /// The engine the application connected, once the extension has moved
    /// this Automatic tunnel to another one.
    var replacedOwner: TunnelOwner? = nil
    /// Direct protocols that froze after a handshake on this network, where
    /// Automatic then connected another one, until their data passes again.
    var blockedOwners: [TunnelOwner]? = nil
    /// Changes of network the extension counted since it started, also while
    /// the application was suspended. An older extension does not send it.
    var networkChanges: Int? = nil
    /// Seconds since each direct protocol froze, measured by the extension.
    /// A late first sample must not buy an extra day of exclusion.
    var blockedAgeSeconds: [String: Int]? = nil

    /// Core only returns counters for a connected client. A missed read
    /// must not turn a previous healthy event into a new connection proof.
    mutating func sampleOpenVpnCounters(_ counters: JSONValue?) {
        received = counters?["received"]?.intValue.map { Int(clamping: $0) }
        sent = counters?["sent"]?.intValue.map { Int(clamping: $0) }
        if peerHealthy == true && (received == nil || sent == nil) { peerHealthy = nil }
    }
}

/// Non-secret settings of a provider session.
struct TunnelProtectionSettings: Codable, Equatable {
    var killSwitch: Bool
    var dnsProtection: Bool
    var webRtcProtection: Bool
    var ipv4Only: Bool
    /// Allow the local network outside the tunnel (split tunnel LAN option).
    var allowLocalNetwork: Bool

    static let failClosed = TunnelProtectionSettings(
        killSwitch: true,
        dnsProtection: true,
        webRtcProtection: true,
        ipv4Only: false,
        allowLocalNetwork: false
    )
}
