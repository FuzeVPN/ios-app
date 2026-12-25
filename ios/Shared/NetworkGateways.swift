// SPDX-License-Identifier: MPL-2.0

import Foundation
import Network

/// Another network on the same interface usually has other gateways. The
/// extension and the app compare them the same way.
enum NetworkGateways {
    /// Sorted IPv4 gateways, or the IPv6 ones on a network without IPv4
    /// gateway: an IPv6 router appearing on an IPv4 network is not a new
    /// attachment.
    static func signature(_ gateways: [Network.NWEndpoint]) -> [String] {
        var ipv4: [String] = []
        var ipv6: [String] = []
        for gateway in gateways {
            guard case let .hostPort(host, _) = gateway else { continue }
            if case let .ipv4(address) = host {
                ipv4.append(address.rawValue.map { String($0) }.joined(separator: "."))
            } else if case let .ipv6(address) = host {
                ipv6.append(address.rawValue.map { String(format: "%02x", $0) }.joined())
            }
        }
        return (ipv4.isEmpty ? ipv6 : ipv4).sorted()
    }
}
