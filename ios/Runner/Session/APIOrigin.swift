// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Runner is the source of truth for both native session calls and Dart in
/// Debug. Release and Profile have no configurable origin.
struct APIOrigin {
    private static let production = "api.fuzevpn.com"
    static let current = APIOrigin(debugHost: Bundle.main.object(forInfoDictionaryKey: "FuzeDebugAPIHost"))
    private let host: String

    init?(debugHost: Any?) {
        #if DEBUG
        guard let value = debugHost as? String else { return nil }
        if !value.isEmpty {
            // A bare, canonical DNS name. Never interpret a URL or a path as a host.
            let label = #"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"#
            guard value != Self.production, value.utf8.count <= 253,
                  value.range(of: #"\A(?:"# + label + #"\.)+[a-z]{2,63}\z"#,
                              options: .regularExpression) != nil else { return nil }
            host = value
            return
        }
        #endif
        host = Self.production
    }

    var base: String { "https://\(host)/" }
    func authURL(_ route: String) -> URL? { URL(string: base + "v1/auth/" + route) }

    /// Session grants, pending logouts and saved profiles stay on their own
    /// service across reinstalls over an existing bundle.
    var stagingScope: String? { host == Self.production ? nil : host }
}
