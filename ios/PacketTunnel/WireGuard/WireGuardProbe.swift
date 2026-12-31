// SPDX-License-Identifier: MPL-2.0

import Foundation
import Network
import NetworkExtension

/// Some paths prevent the engine's BSD sockets from reaching the same
/// provider's utun. Retry through NetworkExtension after one second. A
/// response never replaces the engine's handshake and counter checks.
final class WireGuardProbe {
    private static let name = "fuzevpn.com"
    private weak var provider: NEPacketTunnelProvider?
    private let resolvers: [String]
    private var next = 0
    private var deadline = MonotonicClock.nowMs() + 1_000
    private var cancel: (() -> Void)?
    private let lock = NSLock()
    private var valid = false

    init(host: TunnelHost, resolvers: [String]) {
        provider = host as? NEPacketTunnelProvider
        self.resolvers = resolvers.filter { IPAddressParser.address($0) != nil }
    }

    var passed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return valid
    }

    /// The connection work queue owns the socket and the retry clock.
    func tick() {
        let now = MonotonicClock.nowMs()
        guard now >= deadline, !resolvers.isEmpty, let provider = provider else { return }
        stop()
        deadline = now + 1_000
        let server = resolvers[next]
        next = (next + 1) % resolvers.count
        let id = UInt16.random(in: UInt16.min...UInt16.max)
        let query = Data(BootstrapDNS.query(id: id, ipv6: false, host: Self.name))
        if #available(iOS 18.0, *) {
            guard let interface = provider.virtualInterface,
                  let address = IPAddressParser.address(server) else { return }
            let parameters = NWParameters.udp
            parameters.requiredInterface = interface
            let connection = NWConnection(host: address, port: 53, using: parameters)
            cancel = { connection.cancel() }
            connection.start(queue: .global(qos: .userInitiated))
            connection.receiveMessage { [weak self] data, _, _, error in
                if error == nil, let data = data { self?.inspect(data, id: id) }
            }
            connection.send(content: query, completion: .contentProcessed { _ in })
        } else {
            let endpoint = NWHostEndpoint(hostname: server, port: "53")
            let session = provider.createUDPSessionThroughTunnel(to: endpoint, from: nil)
            cancel = { session.cancel() }
            session.setReadHandler({ [weak self] packets, error in
                if error == nil, let packet = packets?.first { self?.inspect(packet, id: id) }
            }, maxDatagrams: 1)
            session.writeDatagram(query) { _ in }
        }
    }

    func stop() {
        cancel?()
        cancel = nil
    }

    /// Trust only a matching, non-truncated A response from a tunnel
    /// resolver. The result is discarded and never used for resolution.
    private func inspect(_ reply: Data, id: UInt16) {
        guard reply.count <= 512 else { return }
        var records: [BootstrapDNS.Address] = []
        var alias = ""
        guard BootstrapDNS.parse(Array(reply), id: id, ipv6: false, host: Self.name,
                                 publicOnly: true, addresses: &records, alias: &alias) == .valid,
              !records.isEmpty else { return }
        lock.lock()
        valid = true
        lock.unlock()
    }
}

/// Numeric address text to a Network.framework host.
enum IPAddressParser {
    static func address(_ text: String) -> Network.NWEndpoint.Host? {
        if let v4 = IPv4Address(text) { return .ipv4(v4) }
        if let v6 = IPv6Address(text) { return .ipv6(v6) }
        return nil
    }
}
