import CryptoKit
import Foundation
import Security

extension PEMText {
    /// Reject text outside the blocks, including extra OpenVPN directives.
    static func decode(_ text: String, label: String, limit: Int = 65_536) throws -> [Data] {
        let invalid = BridgeError("openvpn_activation_invalid")
        guard !text.isEmpty, text.utf8.count <= limit else { throw invalid }
        let begin = "-----BEGIN \(label)-----"
        let end = "-----END \(label)-----"
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var blocks: [Data] = []
        var payload: String?
        for line in normalized.components(separatedBy: "\n") {
            if payload == nil {
                if line.isEmpty { continue }
                guard line == begin else { throw invalid }
                payload = ""
            } else if line == end {
                guard let body = payload, !body.isEmpty, let data = Data(base64Encoded: body),
                      data.base64EncodedString() == body else { throw invalid }
                blocks.append(data)
                payload = nil
            } else {
                guard !line.isEmpty, line.utf8.count <= 64 else { throw invalid }
                payload?.append(line)
            }
        }
        guard !blocks.isEmpty, payload == nil else { throw invalid }
        return blocks
    }
}

struct OpenVpnCertificate {
    let notAfter: Date
    private let publicKey: Data

    init(pem: String) throws {
        let invalid = BridgeError("openvpn_profile_unavailable")
        let blocks = try PEMText.decode(pem, label: "CERTIFICATE")
        guard blocks.count == 1, let der = blocks.first,
              SecCertificateCreateWithData(nil, der as CFData) != nil else { throw invalid }

        // Security accepts the X.509 certificate. Read the exact encoded SPKI
        // and NotAfter from its TBSCertificate without invoking trust evaluation.
        var certificate = CertificateDER(bytes: Array(der)[...])
        var outer = try certificate.take(0x30)
        var tbs = try outer.take(0x30)
        if tbs.bytes.first == 0xa0 { _ = try tbs.take(0xa0) } // explicit version
        _ = try tbs.take(0x02) // serial
        _ = try tbs.take(0x30) // signature algorithm
        _ = try tbs.take(0x30) // issuer
        var validity = try tbs.take(0x30)
        _ = try validity.time() // notBefore is not a renewal signal.
        notAfter = try validity.time()
        guard validity.bytes.isEmpty, certificate.bytes.isEmpty else { throw invalid }
        _ = try tbs.take(0x30) // subject
        let key = try tbs.take(0x30)
        publicKey = Data(DEREncoder.tlv(0x30, Array(key.bytes)))
    }

    func matches(_ key: P256.Signing.PrivateKey) -> Bool {
        publicKey == Data(CSRBuilder.subjectPublicKeyInfo(key.publicKey))
    }

    static func parseInstant(_ value: String) -> Date? {
        guard value.utf8.count <= 64,
              value.range(
                of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,9})?(?:Z|[+-][0-9]{2}:[0-9]{2})\z"#,
                options: .regularExpression
              ) != nil else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }

    var expiration: String { ISO8601DateFormatter().string(from: notAfter) }

    func status(at now: Date) -> String {
        if notAfter <= now { return "expired" }
        return notAfter.timeIntervalSince(now) <= 7 * 86_400 ? "expiring" : "valid"
    }
}

private struct CertificateDER {
    var bytes: ArraySlice<UInt8>
    private static let invalid = BridgeError("openvpn_profile_unavailable")

    mutating func take(_ expected: UInt8) throws -> Self {
        guard bytes.popFirst() == expected, let first = bytes.popFirst() else { throw Self.invalid }
        var length = Int(first)
        if length >= 128 {
            let count = length - 128
            guard (1...3).contains(count), bytes.count >= count, bytes.first != 0 else {
                throw Self.invalid
            }
            length = bytes.prefix(count).reduce(0) { ($0 << 8) | Int($1) }
            guard length >= 128 else { throw Self.invalid }
            bytes = bytes.dropFirst(count)
        }
        guard bytes.count >= length else { throw Self.invalid }
        let body = bytes.prefix(length)
        bytes = bytes.dropFirst(length)
        return Self(bytes: body)
    }

    mutating func time() throws -> Date {
        guard let tag = bytes.first, tag == 0x17 || tag == 0x18 else { throw Self.invalid }
        let value = try take(tag).bytes
        guard value.count == (tag == 0x17 ? 13 : 15), value.last == 90,
              value.dropLast().allSatisfy({ (48...57).contains($0) }) else { throw Self.invalid }
        var stamp = String(decoding: value, as: UTF8.self)
        if tag == 0x17 {
            stamp = (String(stamp.prefix(2)) >= "50" ? "19" : "20") + stamp
        }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyyMMddHHmmss'Z'"
        parser.isLenient = false
        guard let date = parser.date(from: stamp), parser.string(from: date) == stamp else {
            throw Self.invalid
        }
        return date
    }
}
