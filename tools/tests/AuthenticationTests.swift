import CryptoKit
import Foundation
import JavaScriptCore

@main
enum AuthenticationTests {
    static func main() throws {
        try oauth()
        pendingAuthentication()
        try turnstile()
        print("Google OAuth, continuation storage policy and Turnstile tests passed")
    }

    private static func oauth() throws {
        let client = "123-ios.apps.googleusercontent.com"
        let scheme = "com.googleusercontent.apps.123-ios"
        let audience = "123-web.apps.googleusercontent.com"
        let nonce = "n+#&=q%/"
        precondition(GoogleOAuthConfiguration(clientID: "", schemes: [scheme]) == nil)
        precondition(GoogleOAuthConfiguration(clientID: client, schemes: ["other"]) == nil)
        guard let config = GoogleOAuthConfiguration(clientID: client, schemes: [scheme])
        else { preconditionFailure("iOS client and reverse scheme") }
        let attempt = try GoogleOAuth(config: config, audience: audience, nonce: nonce)
        let url = try attempt.authorizationURL()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func field(_ name: String) -> String? { query.first { $0.name == name }?.value }
        precondition(url.host == "accounts.google.com" && url.scheme == "https")
        precondition(field("nonce") == nonce && field("audience") == audience && field("client_id") == client)
        precondition(field("code_challenge_method") == "S256" && field("code_verifier") == nil)
        precondition(!url.absoluteString.contains("+"))
        guard let redirect = field("redirect_uri"), let state = field("state"),
              redirect == scheme + ":/oauth2callback", state.utf8.count == 43
        else { preconditionFailure("Redirect and state") }
        let valid = redirect + "?state=" + state + "&code=test%2Bfixture%2Fcode"
        let code = try attempt.code(from: URL(string: valid)!)
        precondition(code == "test+fixture/code")
        let retry = try GoogleOAuth(config: config, audience: audience, nonce: nonce)
        precondition((try? retry.code(from: URL(string: valid)!)) == nil)
        for invalid in [
            valid + "&state=" + state, valid + "&code=second", valid + "#other",
            valid + "&error=access_denied", redirect + "?code=test", redirect + "?state=" + state,
            valid.replacingOccurrences(of: scheme, with: "wrong"),
            valid.replacingOccurrences(of: "/oauth2callback", with: "//host/oauth2callback"),
        ] {
            precondition((try? attempt.code(from: URL(string: invalid)!)) == nil)
        }
        let denial = URL(string: redirect + "?state=" + state + "&error=access_denied")!
        do {
            _ = try attempt.code(from: denial)
            preconditionFailure("Access denied accepted")
        } catch let failure as BridgeError {
            precondition(failure.code == "cancelled")
        }

        let request = try attempt.tokenRequest(code: code)
        precondition(request.url?.absoluteString == "https://oauth2.googleapis.com/token")
        precondition(request.httpMethod == "POST")
        var form = URLComponents()
        form.percentEncodedQuery = String(data: request.httpBody!, encoding: .utf8)
        let body = form.queryItems ?? []
        guard let verifier = body.first(where: { $0.name == "code_verifier" })?.value
        else { preconditionFailure("Missing verifier") }
        let digest = SHA256.hash(data: Data(verifier.utf8))
        precondition(field("code_challenge") == AuthEntropy.base64URL(Data(digest)))
        precondition(!body.contains { $0.name == "client_secret" })
        precondition(body.first { $0.name == "code" }?.value == code)
        precondition(body.first { $0.name == "audience" }?.value == audience)
        precondition(form.percentEncodedQuery?.contains("+") == false)

        let validClaims = ["aud": audience, "azp": client, "nonce": nonce]
        for field in ["", "aud", "azp", "nonce"] {
            var claims = validClaims
            if !field.isEmpty { claims[field] = "wrong" }
            let payload = try JSONSerialization.data(withJSONObject: claims)
            let token = "header." + AuthEntropy.base64URL(payload) + ".signature"
            precondition(attempt.matchesChallenge(token) == field.isEmpty)
        }
    }

    private static func pendingAuthentication() {
        let json = """
        {"version":1,"request_id":"auth-42","purpose":"authenticate","stage":"challenge",
         "ticket":"test","context":"test","expires_at":"2030-01-02T03:04:05.001234Z","generation":2}
        """
        precondition(GoogleAuthPolicy.validPending(json))
        let apple = json.replacingOccurrences(of: "\"ticket\":\"test\"", with: "\"ticket\":\"act_ticket\"")
        precondition(GoogleAuthPolicy.validPending(apple, apple: true))
        precondition(!GoogleAuthPolicy.validPending(apple))
        precondition(!GoogleAuthPolicy.validPending(json, apple: true))
        precondition(!GoogleAuthPolicy.validPending(apple.replacingOccurrences(of: "act_", with: "art_"), apple: true))
        precondition(!GoogleAuthPolicy.validPending(apple.replacingOccurrences(of: "authenticate", with: "delete"), apple: true))
        for (old, new) in [
            ("\":1", "\":true"), ("\":2", "\":2.0"), ("\":2", "\":9007199254740992"),
            ("2030-01-02", "2030-02-29"), ("001234Z", "001234+18:01"),
            ("test", "two words"), ("challenge", "success"), ("auth-42", "bad/id"),
            ("}", ",\"credential\":\"never\"}"),
        ] {
            precondition(!GoogleAuthPolicy.validPending(json.replacingOccurrences(of: old, with: new)))
        }
    }

    private static func turnstile() throws {
        precondition(TurnstilePolicy.validID("auth_request_12345"))
        precondition(!TurnstilePolicy.validID("auth.request.12345"))
        precondition(!TurnstilePolicy.validLabel("Cancel\u{85}", max: 64))
        precondition(TurnstilePolicy.allowsFrame(URL(string: "about:blank")!))
        precondition(TurnstilePolicy.allowsFrame(URL(string: "https://challenges.cloudflare.com/a")!))
        for origin in [
            "http://challenges.cloudflare.com/", "https://challenges.cloudflare.com:8080/a",
            "https://user@challenges.cloudflare.com/", "https://challenges.cloudflare.com.example/a",
        ] {
            precondition(!TurnstilePolicy.allowsFrame(URL(string: origin)!))
        }
        for raw in [
            #"{"kind":"token","token":"two words"}"#, #"{"kind":"ready","unexpected":true}"#,
            #"{"kind":"token"}"#, #"{"kind":"token","token":"test","detail":true}"#,
            "{}", "[]", "false", "null trailing",
        ] {
            precondition((try? TurnstilePolicy.parse(raw)) == nil)
        }
        _ = try JSONSerialization.jsonObject(with: Data(TurnstilePolicy.rules.utf8))
        var fields = ["requestId": "auth_request_12345", "title": "Check", "cancelLabel": "Cancel"]
        precondition(TurnstilePolicy.SolveRequest(fields)?.action == .signup)
        fields["unknown"] = "login"
        precondition(TurnstilePolicy.SolveRequest(fields) == nil)
        fields["unknown"] = nil
        for invalid in ["", "LOGIN", "passwordReset", "login ", "guest_checkout", "signup\n"] {
            fields["action"] = invalid
            precondition(TurnstilePolicy.SolveRequest(fields) == nil)
        }
        for action in ["signup", "login", "password_reset"] {
            fields["action"] = action
            guard let request = TurnstilePolicy.SolveRequest(fields)
            else { preconditionFailure("Missing challenge action") }
            let html = try TurnstileDocument.html(action: request.action)
            try checkWidget(html: html, action: action)
            for event in ["expired", "timeout", "error"] {
                try checkWidget(html: html, action: action, event: event)
            }
        }
        fields["unknown"] = "extra"
        precondition(TurnstilePolicy.SolveRequest(fields) == nil)
    }

    private static func checkWidget(html: String, action: String, event: String? = nil) throws {
        guard let begin = html.range(of: "<script nonce=\""),
              let open = html[begin.upperBound...].firstIndex(of: ">"),
              let end = html.range(of: "</script>") else { preconditionFailure("Widget script") }
        let inline = String(html[html.index(after: open)..<end.lowerBound])
        let context: JSContext? = JSContext()
        guard let js = context else { preconditionFailure("JavaScript context") }
        js.evaluateScript("""
            var window = { location: {href: 'https://app.fuzevpn.com/'}, addEventListener: function() {} };
            window.top = window;
            var options;
            var turnstile = {render: function(_, value) { options = value; }};
            """)
        js.evaluateScript(inline)
        func poll() throws -> TurnstilePolicy.Poll {
            let raw = js.evaluateScript(TurnstileDocument.takeResultScript)?.toString()
            precondition(js.exception == nil)
            return try TurnstilePolicy.parse(raw)
        }
        guard case .pending = try poll() else { preconditionFailure("Initial state") }
        js.evaluateScript("window.__fuzeTurnstileReady()")
        guard case .ready = try poll() else { preconditionFailure("Provider startup") }
        precondition(js.evaluateScript("options.action")?.toString() == action)
        if let event {
            js.evaluateScript("options['\(event)-callback'](); options.callback('ignored')")
            switch (event, try poll()) {
            case ("expired", .expired), ("timeout", .expired), ("error", .failed):
                break
            default:
                preconditionFailure("Wrong terminal outcome for \(event)")
            }
            guard case .pending = try poll() else { preconditionFailure("Repeated outcome") }
            return
        }
        js.evaluateScript("options.callback('first'); options.callback('ignored')")
        guard case .token("first") = try poll(), case .pending = try poll()
        else { preconditionFailure("The proof must be consumed exactly once") }
        js.evaluateScript("window.location.href += '?other'")
        guard case .failed = try poll() else { preconditionFailure("Wrong document accepted") }
    }
}
