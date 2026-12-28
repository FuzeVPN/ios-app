// SPDX-License-Identifier: MPL-2.0
import Foundation

@main
struct APIOriginTests {
    static func main() {
        let production = "https://api.fuzevpn.com/"
        let standard = APIOrigin(debugHost: "")!
        precondition(standard.base == production && standard.stagingScope == nil)
        let host = "staging.example.test"
        let origin = APIOrigin(debugHost: host)!
        let invalid: [Any?] = [
            nil, 1, "api.fuzevpn.com", "Example.test", "foo..test", "example.test:443",
            "https://example.test", "host.test/", "host.test\n", "a@b.test", "-x.test",
            "x-.test", "192.0.2.1", String(repeating: "a", count: 64) + ".test",
            String(repeating: "abc.", count: 64) + "test",
        ]
        #if DEBUG
        let expected = "https://staging.example.test/"
        precondition(origin.stagingScope == host)
        precondition(APIOrigin(debugHost: "other.example.test")!.stagingScope != origin.stagingScope)
        for value in invalid { precondition(APIOrigin(debugHost: value) == nil) }
        #else
        let expected = production
        precondition(origin.stagingScope == nil)
        for value in invalid { precondition(APIOrigin(debugHost: value)?.base == production) }
        #endif
        precondition(origin.base == expected)
        for route in ["session/upgrade", "session/refresh", "logout"] {
            precondition(origin.authURL(route)?.absoluteString == expected + "v1/auth/" + route)
        }
        print("API origin checks passed (\(expected))")
    }
}
