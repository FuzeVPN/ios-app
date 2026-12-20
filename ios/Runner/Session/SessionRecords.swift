import Foundation
import Security

/// Keep sub-second digits out of Date/Double. Access payloads must compare
/// byte-for-byte with jsonEncode and DateTime.toIso8601String in Dart.
struct SessionTimestamp: Comparable {
    let seconds: Int64
    let micros: Int
    private let utc: String

    private static let format = try? NSRegularExpression(
        pattern: #"^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?:\.([0-9]{1,9}))?(Z|[+-][0-9]{2}:[0-9]{2})\z"#
    )

    init?(_ value: String) {
        let text = value as NSString
        guard text.length <= 35,
              let match = Self.format?.firstMatch(in: value, range: NSRange(location: 0, length: text.length))
        else { return nil }
        let local = text.substring(with: match.range(at: 1))
        let offset = text.substring(with: match.range(at: 3))
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let localDate = formatter.date(from: local + "Z"),
              formatter.string(from: localDate) == local + "Z",
              let date = formatter.date(from: local + offset) else { return nil }
        let fraction = match.range(at: 2)
        let digits = fraction.location == NSNotFound ? "" : text.substring(with: fraction)
        seconds = Int64(date.timeIntervalSince1970)
        micros = Int((digits + "000000").prefix(6)) ?? 0
        let whole = formatter.string(from: date)
        guard whole.count == 20 else { return nil }
        utc = String(whole.dropLast())
    }

    static func < (lhs: SessionTimestamp, rhs: SessionTimestamp) -> Bool {
        (lhs.seconds, lhs.micros) < (rhs.seconds, rhs.micros)
    }

    var dartValue: String {
        let fraction = micros % 1000 == 0
            ? String(format: "%03d", micros / 1000)
            : String(format: "%06d", micros)
        return "\(utc).\(fraction)Z"
    }

    func lifetime(since reference: Date) -> Duration {
        // Bound monotonic deadlines to ten years in either direction.
        let elapsed = reference.timeIntervalSince1970
        let whole = floor(elapsed)
        let delta = max(-315_360_000, min(315_360_000, seconds - Int64(whole)))
        return .seconds(delta) + .microseconds(micros - Int((elapsed - whole) * 1_000_000))
    }
}

private func sessionJSON(_ fields: (String, String)...) -> String {
    // All values here are checked for control characters before encoding.
    let pairs = fields.map { key, value in
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(key)\":\"\(escaped)\""
    }
    return "{" + pairs.joined(separator: ",") + "}"
}

struct SessionGrant {
    enum Kind: String {
        case access
        case refresh

        var tokenKey: String { rawValue + "_token" }
        var expiryKey: String { self == .access ? "expires_at" : "refresh_expires_at" }
    }

    let kind: Kind
    let token: String
    let expiry: SessionTimestamp

    static func validToken(_ token: String) -> Bool {
        token.utf16.count <= 4096 &&
            !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !token.unicodeScalars.contains { $0.value < 32 || (127...159).contains($0.value) }
    }

    init?(_ kind: Kind, object: [String: Any], issued: Bool) {
        guard let token = object[kind.tokenKey] as? String, Self.validToken(token),
              let raw = object[kind.expiryKey] as? String, let expiry = SessionTimestamp(raw)
        else { return nil }
        if issued && !token.utf8.allSatisfy({ (33...126).contains($0) }) { return nil }
        self.kind = kind
        self.token = token
        self.expiry = expiry
    }

    init?(_ kind: Kind, stored: String?) {
        guard let stored, let object = try? JSONSerialization.jsonObject(with: Data(stored.utf8))
            as? [String: Any], object.count == 2 else { return nil }
        self.init(kind, object: object, issued: false)
    }

    var encoded: String {
        sessionJSON((kind.tokenKey, token), (kind.expiryKey, expiry.dartValue))
    }
}

struct PendingRenewal {
    enum Route: String {
        case upgrade
        case refresh
    }

    let route: Route
    let token: String
    let requestID: String

    private static func base64URL(_ bytes: Data) -> String {
        bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init(_ grant: SessionGrant) throws {
        var random = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else {
            throw BridgeError.operationFailed
        }
        requestID = Self.base64URL(Data(random))
        route = grant.kind == .access ? .upgrade : .refresh
        token = grant.token
    }

    init?(stored: String) {
        guard let fields = try? JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [String: String],
              fields.count == 3,
              let label = fields["route"], let route = Route(rawValue: label),
              let token = fields["presented_token"], SessionGrant.validToken(token),
              let id = fields["request_id"], id.utf8.count == 43 else { return nil }
        let padded = id.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/") + "="
        guard let bytes = Data(base64Encoded: padded), bytes.count == 32, Self.base64URL(bytes) == id
        else { return nil }
        self.route = route
        self.token = token
        requestID = id
    }

    func matches(access: SessionGrant, refresh: SessionGrant?) -> Bool {
        switch route {
        case .upgrade: return refresh == nil && access.token == token
        case .refresh: return refresh?.token == token
        }
    }

    var encoded: String {
        sessionJSON(("route", route.rawValue), ("presented_token", token), ("request_id", requestID))
    }

    var requestBody: Data { Data(sessionJSON(("request_id", requestID)).utf8) }
}
