import Foundation

enum GoogleAuthPolicy {
    static func printable(_ text: String, max: Int) -> Bool {
        (1...max).contains(text.utf8.count) && text.utf8.allSatisfy { (33...126).contains($0) }
    }

    static func identifier(_ text: String, max: Int = 128) -> Bool {
        printable(text, max: max) &&
            text.range(of: #"\A[A-Za-z0-9._-]+\z"#, options: .regularExpression) != nil
    }

    // Reject extra fields so a credential or provider response cannot become a continuation.
    static func validPending(_ payload: String, apple: Bool = false) -> Bool {
        let optional: Set<String> = ["challenge_id", "user_id"]
        let required: Set<String> = [
            "version", "request_id", "purpose", "stage", "ticket", "context", "expires_at", "generation",
        ]
        guard (1...16_384).contains(payload.utf8.count),
              let fields = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              required.isSubset(of: fields.keys),
              Set(fields.keys).isSubset(of: required.union(optional))
        else { return false }
        let call = BridgeCall(method: "writePendingAuthentication", arguments: fields)
        guard (try? call.int("version")) == 1,
              let generation = try? call.int("generation"), (1...9_007_199_254_740_991).contains(generation),
              let request = fields["request_id"] as? String, identifier(request),
              let purpose = fields["purpose"] as? String, ["authenticate", "claim", "link"].contains(purpose),
              let stage = fields["stage"] as? String, ["challenge", "continuation", "uncertain"].contains(stage),
              let ticket = fields["ticket"] as? String, printable(ticket, max: 8192),
              !ticket.hasPrefix("art_"), apple == ticket.hasPrefix("act_"), ticket != "act_",
              let context = fields["context"] as? String, printable(context, max: 8192),
              let expiry = fields["expires_at"] as? String, validExpiry(expiry)
        else { return false }
        for key in optional where fields[key] != nil {
            guard let value = fields[key] as? String, identifier(value, max: 160) else { return false }
        }
        return true
    }

    private static func validExpiry(_ text: String) -> Bool {
        // Dart emits both millisecond and microsecond timestamps. Expiry itself is checked by Dart.
        let format = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]{1,9})?(?:Z|[+-](?:(?:0[0-9]|1[0-7]):[0-5][0-9]|18:00))\z"#
        guard text.utf8.count <= 64, text.range(of: format, options: .regularExpression) != nil,
              let year = Int(text.prefix(4)), let month = Int(text.dropFirst(5).prefix(2)),
              let day = Int(text.dropFirst(8).prefix(2)) else { return false }
        return DateComponents(year: year, month: month, day: day)
            .isValidDate(in: Calendar(identifier: .gregorian))
    }
}
