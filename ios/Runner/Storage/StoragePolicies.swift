import Foundation

enum StoragePolicies {
    static let corrupt = BridgeError("secure_storage_corrupt")

    /// Only device preferences. An explicit null distinguishes an unset
    /// preference from an incomplete bridge response.
    static func startupPreferences(_ snapshot: SecureStore.Transaction) -> [String: Any] {
        func field(_ value: String?) -> Any { value as Any? ?? NSNull() }
        return [
            "theme": field(snapshot.read(StoreKeys.themeMode)),
            "locale": field(canonicalLocale(snapshot.read(StoreKeys.locale))),
            "protocol": field(snapshot.read(StoreKeys.selectedProtocol)),
            "location": field(snapshot.read(StoreKeys.selectedLocation)),
        ]
    }

    static func nonblank(_ value: String) throws -> String {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BridgeError.invalidArguments
        }
        return value
    }

    static func boolean(_ stored: String?) throws -> Bool? {
        switch stored {
        case "true": return true
        case "false": return false
        case nil: return nil
        default: throw corrupt
        }
    }

    static func checkedAccount(_ call: BridgeCall) throws -> String {
        let accountId = try call.accountId()
        guard SecureStore.validIdentifier(accountId, limit: 128) else {
            throw BridgeError("invalid_account_id")
        }
        return accountId
    }

    // Decoders can accept multiple spellings of the final byte. Always round-trip.
    static func validCredential(_ value: String) -> Bool {
        guard value.utf8.count == 43, !value.contains("+"), !value.contains("/") else { return false }
        let encoded = value.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/") + "="
        guard let data = Data(base64Encoded: encoded), data.count == 32 else { return false }
        return data.base64EncodedString() == encoded
    }

    static func readFavorites(_ payload: String?) throws -> [String] {
        guard let payload else { return [] }
        guard payload.utf8.count <= 100_000,
              let list = try? JSONDecoder().decode([String].self, from: Data(payload.utf8)),
              let checked = try? favorites(list) else { throw corrupt }
        return checked
    }

    static func encodeFavorites(_ list: [String]) throws -> String {
        String(decoding: try JSONEncoder().encode(favorites(list)), as: UTF8.self)
    }

    private static func favorites(_ list: [String]) throws -> [String] {
        guard list.count <= 500, list.allSatisfy({ SecureStore.validIdentifier($0) }) else {
            throw BridgeError.invalidArguments
        }
        return Set(list).sorted()
    }

    private static let languages: Set<String> = [
        "en", "es", "pt", "de", "fr", "ar", "tr", "ja", "id", "ru",
        "it", "ko", "pl", "nl", "hi", "vi", "uk", "th", "zh-Hans", "zh-Hant",
        "fa", "ur", "fil", "ms", "ro", "cs", "sv", "da", "nb", "el",
        "bn", "sw", "my", "km", "uz", "ne", "si", "ta", "te", "mr",
        "gu", "ha", "am", "hu", "bg", "fi", "sk", "hr", "sr", "he",
        "pa", "kn", "ml", "or", "ps", "lt", "lv", "et", "sl", "sq",
        "kk", "az", "hy", "ka", "lo", "mg", "so", "yo", "ig", "rw",
    ]

    static func canonicalLocale(_ value: String?) -> String? {
        guard let value, value.utf16.count <= 63 else { return nil }
        let tag = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-").lowercased()
        let format = #"\A[a-z]{2,3}(?:-[a-z]{4})?(?:-(?:[a-z]{2}|[0-9]{3}))?"#
            + #"(?:-(?:[a-z0-9]{5,8}|[0-9][a-z0-9]{3}))*(?:-[0-9a-wy-z](?:-[a-z0-9]{2,8})+)*"#
            + #"(?:-x(?:-[a-z0-9]{1,8})+)?\z"#
        guard tag.range(of: format, options: .regularExpression) != nil else { return nil }
        var subtags = tag.components(separatedBy: "-")
        let primary = subtags.removeFirst()
        let language = ["in": "id", "iw": "he", "tl": "fil", "no": "nb"][primary] ?? primary
        let script = subtags.first?.count == 4 ? subtags.removeFirst() : nil
        if script == "arab", ["pa", "uz", "az"].contains(language) { return nil }
        if language == "zh" {
            if script == "hant" { return "zh-Hant" }
            if script == "hans" { return "zh-Hans" }
            return ["tw", "hk", "mo"].contains(subtags.first ?? "") ? "zh-Hant" : "zh-Hans"
        }
        return languages.contains(language) ? language : nil
    }
}
