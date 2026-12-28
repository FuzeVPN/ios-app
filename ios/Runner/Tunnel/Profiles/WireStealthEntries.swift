import Foundation

/// Apply the same parser to API responses and sealed records. In particular
/// 1.0, 1e0, true and a duplicate member are not alternative spellings of 1.
private struct StealthJSON {
    private let bytes: [UInt8]
    private var cursor = 0
    private let invalid = BridgeError("stealth_entries_invalid")

    init(_ input: String) throws {
        guard (2...32_768).contains(input.utf8.count) else { throw BridgeError("stealth_entries_invalid") }
        bytes = Array(input.utf8)
    }

    mutating func parse() throws -> JSONValue {
        let result = try value(depth: 0)
        spaces()
        guard cursor == bytes.count else { throw invalid }
        return result
    }

    private mutating func spaces() {
        while cursor < bytes.count && [9, 10, 13, 32].contains(bytes[cursor]) { cursor += 1 }
    }

    private mutating func consume(_ byte: UInt8) -> Bool {
        guard cursor < bytes.count, bytes[cursor] == byte else { return false }
        cursor += 1
        return true
    }

    private mutating func string() throws -> String {
        let start = cursor
        guard consume(34) else { throw invalid }
        while cursor < bytes.count {
            if consume(34) {
                guard let decoded = try? JSONDecoder().decode(String.self, from: Data(bytes[start..<cursor])) else {
                    throw invalid
                }
                return decoded
            }
            if consume(92), cursor == bytes.count { throw invalid }
            cursor += 1
        }
        throw invalid
    }

    private mutating func value(depth: Int) throws -> JSONValue {
        spaces()
        guard cursor < bytes.count else { throw invalid }
        if consume(123) {
            guard depth < 8 else { throw invalid }
            var fields: [String: JSONValue] = [:]
            spaces()
            if consume(125) { return .object(fields) }
            repeat {
                spaces()
                let key = try string()
                spaces()
                guard fields[key] == nil, consume(58) else { throw invalid }
                fields[key] = try value(depth: depth + 1)
                spaces()
            } while consume(44)
            guard consume(125) else { throw invalid }
            return .object(fields)
        }
        if consume(91) {
            guard depth < 8 else { throw invalid }
            var items: [JSONValue] = []
            spaces()
            if consume(93) { return .array(items) }
            repeat {
                items.append(try value(depth: depth + 1))
                spaces()
            } while consume(44)
            guard consume(93) else { throw invalid }
            return .array(items)
        }
        if bytes[cursor] == 34 { return .string(try string()) }
        let start = cursor
        while cursor < bytes.count, ![9, 10, 13, 32, 44, 93, 125].contains(bytes[cursor]) { cursor += 1 }
        guard (1...32).contains(cursor - start) else { throw invalid }
        let token = String(decoding: bytes[start..<cursor], as: UTF8.self)
        switch token {
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "null": return .null
        default:
            guard WireValue.matches(token, #"-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?"#) else {
                throw invalid
            }
            if let integer = Int64(token) { return .int(integer) }
            guard let double = Double(token), double.isFinite else { throw invalid }
            return .double(double)
        }
    }
}

struct WireStealthEntries {
    private static let raw = "vless-reality-raw"
    private static let xhttp = "vless-reality-xhttp"
    private static let invalid = BridgeError("stealth_entries_invalid")
    private static let idPattern = "[A-Za-z0-9._-]{1,160}"

    let deviceId: String
    let locationId: String
    let destination: String
    let validUntil: Date
    let summary: [String: Any]
    private let record: JSONValue
    private let attempts: [JSONValue]

    var status: [String: Any] {
        var result = summary
        result["location_id"] = locationId
        result["destination"] = destination
        return result
    }

    func matches(_ profile: WireProfile) -> Bool {
        !profile.amnezia && deviceId == profile.deviceId && locationId == profile.locationId &&
            destination == profile.endpoint
    }

    func usable(for profile: WireProfile, at now: Date = Date()) -> Bool {
        matches(profile) && now < validUntil
    }

    func candidates(ipv6: Bool) -> [JSONValue] {
        attempts.filter { ipv6 || $0["address"]?.stringValue?.contains(":") == false }
    }

    func encode() throws -> String {
        let data = try JSONEncoder().encode(record)
        guard data.count <= 32_768 else { throw Self.invalid }
        return String(decoding: data, as: UTF8.self)
    }

    init(call: BridgeCall) throws {
        let device = try call.deviceId()
        let location = try call.string("location_id")
        let destination = try call.string("destination")
        guard WireValue.identifier(location), WireValue.endpoint(destination, amnezia: false) else {
            throw BridgeError.invalidArguments
        }
        var reader = try StealthJSON(call.string("payload"))
        guard var root = try reader.parse().objectValue, root["device_id"]?.stringValue == device else {
            throw Self.invalid
        }
        root["version"] = .int(1)
        root["location_id"] = .string(location)
        root["destination"] = .string(destination)
        root["stored_at"] = .string(ISO8601DateFormatter().string(from: Date()))
        try self.init(root, strict: false)
    }

    init(stored: String) throws {
        var reader = try StealthJSON(stored)
        guard let root = try reader.parse().objectValue else { throw Self.invalid }
        try self.init(root, strict: true)
    }

    private static func instant(_ timestamp: String?) throws -> Date {
        guard let timestamp, timestamp.utf8.count == 20 else { throw invalid }
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: timestamp), formatter.string(from: date) == timestamp else { throw invalid }
        return date
    }

    private init(_ root: [String: JSONValue], strict: Bool) throws {
        guard root["version"] == .int(1),
              let device = root["device_id"]?.stringValue, WireValue.matches(device, Self.idPattern),
              let location = root["location_id"]?.stringValue, WireValue.identifier(location),
              let destination = root["destination"]?.stringValue, WireValue.endpoint(destination, amnezia: false),
              let keepalive = root["wireguard"]?["persistent_keepalive"]?.intValue,
              (1...65_535).contains(keepalive),
              let parallel = root["policy"]?["max_parallel_connections"]?.intValue, (1...3).contains(parallel),
              root["policy"]?["order"] == .string("as_listed"),
              let entries = root["entries"]?.arrayValue, (1...3).contains(entries.count) else { throw Self.invalid }
        _ = try Self.instant(root["stored_at"]?.stringValue)
        let refresh = try Self.instant(root["refresh_after"]?.stringValue)
        let expiry = try Self.instant(root["valid_until"]?.stringValue)
        guard refresh.timeIntervalSince1970 > 0, refresh <= expiry else { throw Self.invalid }

        var ids = Set<String>()
        var normalized: [JSONValue] = []
        var candidates: [JSONValue] = []
        var fingerprint: [String] = []
        for entry in entries {
            guard let id = entry["entry_id"]?.stringValue, WireValue.matches(id, Self.idPattern),
                  let address = entry["address"]?.stringValue, WireValue.unicast(address),
                  !address.hasPrefix("169.254."),
                  let port = entry["port"]?.intValue, (1...65_535).contains(port),
                  let transports = entry["transports"]?.arrayValue, (1...8).contains(transports.count) else {
                throw Self.invalid
            }
            guard ids.insert(id).inserted else { throw Self.invalid }
            var hosts = [address]
            if let ip = entry["address_ipv6"] {
                guard let text = ip.stringValue else { throw Self.invalid }
                hosts.append(try Self.entryIPv6(text))
            }
            var seen = Set<String>()
            var known = [String: JSONValue]()
            var ordered: [JSONValue] = []
            for transport in transports {
                guard let kind = transport["type"]?.stringValue,
                      WireValue.matches(kind, "[a-z0-9][a-z0-9-]{0,39}"),
                      seen.insert(kind).inserted else { throw Self.invalid }
                guard kind == Self.raw || kind == Self.xhttp else { continue }
                let validated = try Self.validateTransport(transport, kind: kind)
                known[kind] = validated
                ordered.append(validated)
            }
            guard !known.isEmpty else { continue }
            var clean: [String: JSONValue] = [
                "entry_id": .string(id), "address": .string(address), "port": .int(port),
                "transports": .array(ordered)
            ]
            if hosts.count == 2 { clean["address_ipv6"] = .string(hosts[1]) }
            normalized.append(.object(clean))

            // Fingerprint in response order. Connection order is independent.
            fingerprint += [id, address, hosts.count == 2 ? hosts[1] : "", String(port), String(ordered.count)]
            for transport in ordered {
                for key in ["type", "uuid", "server_name", "public_key", "short_id", "path", "mode"] {
                    fingerprint.append(transport[key]?.stringValue ?? "")
                }
            }
            for kind in [Self.raw, Self.xhttp] {
                guard let settings = known[kind] else { continue }
                var attempt: [String: JSONValue] = [
                    "type": .string(kind), "port": .int(port), "fingerprint": .string("chrome"),
                    "persistentKeepalive": .int(keepalive), "maxParallelConnections": .int(parallel)
                ]
                attempt["uuid"] = settings["uuid"]
                attempt["serverName"] = settings["server_name"]
                attempt["publicKey"] = settings["public_key"]
                attempt["shortId"] = settings["short_id"]
                attempt["path"] = settings["path"]
                attempt["mode"] = settings["mode"]
                for host in hosts {
                    attempt["address"] = .string(host)
                    candidates.append(.object(attempt))
                }
            }
        }
        guard !candidates.isEmpty else { throw Self.invalid }
        var sealed = root.filter {
            ["version", "device_id", "location_id", "destination", "stored_at", "refresh_after", "valid_until"]
                .contains($0.key)
        }
        sealed["wireguard"] = .object(["persistent_keepalive": .int(keepalive)])
        sealed["policy"] = .object(["order": .string("as_listed"), "max_parallel_connections": .int(parallel)])
        sealed["entries"] = .array(normalized)
        guard !strict || sealed == root else { throw Self.invalid }

        self.deviceId = device
        self.locationId = location
        self.destination = destination
        validUntil = expiry
        record = .object(sealed)
        attempts = candidates
        let canonical = ["fuzevpn.stealth.entries.v1", String(normalized.count)] + fingerprint
        summary = [
            "refresh_after": Int64(refresh.timeIntervalSince1970) * 1_000,
            "valid_until": Int64(expiry.timeIntervalSince1970) * 1_000,
            "fingerprint": String(WireValue.digest(canonical.joined(separator: "\n")).prefix(16))
        ]
    }

    private static func validateTransport(_ value: JSONValue, kind: String) throws -> JSONValue {
        guard let uuid = value["uuid"]?.stringValue, let parsed = UUID(uuidString: uuid),
              uuid == parsed.uuidString.lowercased(), uuid != "00000000-0000-0000-0000-000000000000",
              let domain = value["server_name"]?.stringValue, validDomain(domain),
              let key = value["public_key"]?.stringValue, WireValue.matches(key, "[a-zA-Z0-9_-]{43}"),
              let short = value["short_id"]?.stringValue, short.isEmpty || WireValue.matches(short, "([0-9a-f]{2}){1,8}"),
              value["fingerprint"] == .string("chrome") else { throw invalid }
        let encoded = key.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
        guard let bytes = Data(base64Encoded: encoded), bytes.count == 32, bytes.base64EncodedString() == encoded else {
            throw invalid
        }
        var transport: [String: JSONValue] = [
            "type": .string(kind), "uuid": .string(uuid), "server_name": .string(domain),
            "public_key": .string(key), "short_id": .string(short), "fingerprint": .string("chrome")
        ]
        if kind == xhttp {
            guard let path = value["path"]?.stringValue, WireValue.matches(path, "/[A-Za-z0-9/_-]{1,64}"),
                  value["mode"] == .string("auto") else { throw invalid }
            transport["path"] = .string(path)
            transport["mode"] = .string("auto")
        } else if value["path"] != nil || value["mode"] != nil {
            throw invalid
        }
        return .object(transport)
    }

    private static func validDomain(_ name: String) -> Bool {
        guard (4...253).contains(name.utf8.count), name != "fuzevpn.com", !name.hasSuffix(".fuzevpn.com") else {
            return false
        }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.last?.utf8.contains(where: { (97...122).contains($0) }) == true else {
            return false
        }
        return labels.allSatisfy { WireValue.matches(String($0), "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?") }
    }

    /// Canonical representation used by the relay and the credential fingerprint.
    private static func entryIPv6(_ value: String) throws -> String {
        guard let ip = WireValue.ipv6(value), ip[0] != 0xff, !(ip[0] == 0xfe && ip[1] & 0xc0 == 0x80),
              !(ip.prefix(15).allSatisfy { $0 == 0 } && ip[15] < 2),
              !(ip.prefix(10).allSatisfy { $0 == 0 } && ip[10] == 255 && ip[11] == 255) else { throw invalid }
        var longest = 1, start = -1, run = 0
        var words = [String]()
        for i in 0..<8 {
            let word = Int(ip[2 * i]) * 256 + Int(ip[2 * i + 1])
            words.append(String(word, radix: 16))
            run = word == 0 ? run + 1 : 0
            if run > longest {
                longest = run
                start = i + 1 - run
            }
        }
        if start < 0 { return words.joined(separator: ":") }
        return words.prefix(start).joined(separator: ":") + "::" +
            words.dropFirst(start + longest).joined(separator: ":")
    }
}
