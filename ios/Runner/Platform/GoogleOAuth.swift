import CryptoKit
import Foundation
import Security

enum AuthEntropy {
    static func randomString(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) == errSecSuccess else {
            throw BridgeError("unavailable")
        }
        return base64URL(Data(bytes))
    }

    static func base64URL(_ value: Data) -> String {
        value.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

struct GoogleOAuthConfiguration {
    let clientID: String
    let scheme: String

    static var current: GoogleOAuthConfiguration? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String,
              let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes")
                as? [[String: Any]] else { return nil }
        return GoogleOAuthConfiguration(
            clientID: id,
            schemes: types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        )
    }

    init?(clientID: String, schemes: [String]) {
        guard Self.validClientID(clientID) else { return nil }
        let reversed = clientID.split(separator: ".").reversed().joined(separator: ".")
        guard schemes.contains(reversed),
              URLComponents(string: reversed + ":/oauth2callback")?.scheme == reversed
        else { return nil }
        self.clientID = clientID
        scheme = reversed
    }

    static func validClientID(_ id: String) -> Bool {
        id.utf8.count <= 256 && id.range(
            of: #"\A[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com\z"#,
            options: .regularExpression
        ) != nil
    }
}

/// One in-memory PKCE attempt. Only the server verifies and admits the resulting identity.
struct GoogleOAuth {
    private let config: GoogleOAuthConfiguration
    private let audience: String
    private let nonce: String
    private let verifier: String
    private let state: String
    private static let path = "/oauth2callback"
    private var redirectURI: String { config.scheme + ":" + Self.path }

    init(config: GoogleOAuthConfiguration, audience: String, nonce: String) throws {
        self.config = config
        self.audience = audience
        self.nonce = nonce
        self.verifier = try AuthEntropy.randomString(byteCount: 32)
        self.state = try AuthEntropy.randomString(byteCount: 32)
    }

    private func form(_ fields: [String: String]) -> String {
        var parts = URLComponents()
        parts.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        // A form decoder interprets a literal plus as a space.
        return (parts.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
    }

    func authorizationURL() throws -> URL {
        let challenge = AuthEntropy.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let query = form([
            "client_id": config.clientID, "redirect_uri": redirectURI,
            "response_type": "code", "scope": "openid email profile",
            "audience": audience, "prompt": "select_account",
            "nonce": nonce, "state": state,
            "code_challenge": challenge, "code_challenge_method": "S256",
        ])
        guard let url = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?" + query)
        else { throw BridgeError("unavailable") }
        return url
    }

    func code(from callback: URL) throws -> String {
        let invalid = BridgeError("invalid_response")
        guard callback.absoluteString.utf8.count <= 16_384,
              let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.scheme == config.scheme, parts.host == nil,
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.percentEncodedPath == Self.path, parts.fragment == nil,
              let items = parts.queryItems else { throw invalid }
        var values = [String: String]()
        for item in items where ["state", "code", "error"].contains(item.name) {
            guard let value = item.value, values[item.name] == nil else { throw invalid }
            values[item.name] = value
        }
        guard let returned = values["state"], returned.utf8.count == state.utf8.count
        else { throw invalid }
        var mismatch: UInt8 = 0
        for (lhs, rhs) in zip(returned.utf8, state.utf8) { mismatch |= lhs ^ rhs }
        guard mismatch == 0 else { throw invalid }
        if let error = values["error"] {
            guard values["code"] == nil else { throw invalid }
            throw BridgeError(error == "access_denied" ? "cancelled" : "provider_error")
        }
        guard let code = values["code"], GoogleAuthPolicy.printable(code, max: 8192)
        else { throw invalid }
        return code
    }

    func tokenRequest(code: String) throws -> URLRequest {
        guard let url = URL(string: "https://oauth2.googleapis.com/token")
        else { throw BridgeError("unavailable") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.httpBody = Data(form([
            "grant_type": "authorization_code", "code": code, "client_id": config.clientID,
            "redirect_uri": redirectURI, "code_verifier": verifier, "audience": audience,
        ]).utf8)
        return request
    }

    func exchange(code: String) async throws -> String {
        let request = try tokenRequest(code: code)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw BridgeError("provider_error")
        }
        var body = Data()
        for try await byte in bytes {
            guard body.count < 128 * 1024 else { throw BridgeError("invalid_response") }
            body.append(byte)
        }
        guard let fields = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let token = fields["id_token"] as? String, matchesChallenge(token)
        else { throw BridgeError("invalid_response") }
        return token
    }

    // Reject a token for the wrong OAuth transaction before sending it to the API.
    // These local claim checks do not replace signature validation by the server.
    func matchesChallenge(_ token: String) -> Bool {
        guard GoogleAuthPolicy.printable(token, max: 65_536) else { return false }
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3, segments.allSatisfy({ !$0.isEmpty }) else { return false }
        var encoded = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.utf8.count % 4) % 4)
        guard let payload = Data(base64Encoded: encoded),
              let claims = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              claims["nonce"] as? String == nonce,
              claims["aud"] as? String == audience,
              claims["azp"] as? String == config.clientID else { return false }
        return true
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
