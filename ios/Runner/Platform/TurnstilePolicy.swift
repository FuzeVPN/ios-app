import Foundation

enum TurnstilePolicy {
    static let origin = "https://app.fuzevpn.com/"
    static let timeoutMilliseconds = 240_000
    static let startupMilliseconds = 30_000
    static let pollMilliseconds = 250

    enum Action: String {
        case signup, login
        case passwordReset = "password_reset"
    }

    struct SolveRequest {
        let id: String
        let title: String
        let cancelLabel: String
        let action: Action

        init?(_ fields: [String: String]) {
            // The original Google registration flow sends exactly three fields.
            guard fields.count == (fields["action"] == nil ? 3 : 4),
                  let id = fields["requestId"], TurnstilePolicy.validID(id),
                  let title = fields["title"], TurnstilePolicy.validLabel(title, max: 120),
                  let cancel = fields["cancelLabel"], TurnstilePolicy.validLabel(cancel, max: 64),
                  let action = Action(rawValue: fields["action"] ?? Action.signup.rawValue)
            else { return nil }
            self.id = id
            self.title = title
            self.cancelLabel = cancel
            self.action = action
        }
    }

    static func validID(_ value: String) -> Bool {
        (16...128).contains(value.utf8.count) &&
            value.range(of: #"\A[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil
    }

    static func validLabel(_ value: String, max: Int) -> Bool {
        value.utf16.count <= max &&
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !value.unicodeScalars.contains { $0.value < 32 || (127...159).contains($0.value) }
    }

    // Embedded content may talk only to the provider. The main frame is loaded locally.
    static func allowsFrame(_ url: URL) -> Bool {
        if url.absoluteString == "about:blank" || url.absoluteString == "about:srcdoc" { return true }
        return url.absoluteString.utf8.count <= 4096 &&
            url.scheme?.lowercased() == "https" && url.host?.lowercased() == "challenges.cloudflare.com" &&
            url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
    }

    // Restrict subresources even when WebKit does not consult the navigation delegate.
    static let rules = """
    [
      {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https://challenges[.]cloudflare[.]com/"},"action":{"type":"ignore-previous-rules"}},
      {"trigger":{"url-filter":"^https://challenges[.]cloudflare[.]com:443/"},"action":{"type":"ignore-previous-rules"}},
      {"trigger":{"url-filter":"^about:blank$"},"action":{"type":"ignore-previous-rules"}},
      {"trigger":{"url-filter":"^about:srcdoc$"},"action":{"type":"ignore-previous-rules"}},
      {"trigger":{"url-filter":"^https://app[.]fuzevpn[.]com/$","resource-type":["document"]},"action":{"type":"ignore-previous-rules"}}
    ]
    """

    enum Poll {
        case pending, ready, expired, failed, token(String)
    }

    // WKWebView returns the JavaScript string directly. Decode JSON exactly once.
    static func parse(_ raw: Any?) throws -> Poll {
        if raw == nil || raw is NSNull { return .pending }
        let invalid = BridgeError("invalid_response")
        guard let text = raw as? String, text.utf16.count <= 16_384,
              let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
        else { throw invalid }
        if value is NSNull { return .pending }
        guard let fields = value as? [String: String], let kind = fields["kind"] else { throw invalid }
        switch (kind, fields.count) {
        case ("ready", 1): return .ready
        case ("expired", 1): return .expired
        case ("error", 1): return .failed
        case ("token", 2):
            guard let token = fields["token"], (1...2048).contains(token.utf8.count),
                  token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw invalid }
            return .token(token)
        default:
            throw invalid
        }
    }
}
