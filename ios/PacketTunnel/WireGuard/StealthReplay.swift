// SPDX-License-Identifier: MPL-2.0

import CryptoKit
import Foundation

/// A proven Stealth session can outlive Runner. Keep the candidate list and
/// the identity in a sealed, memory-only envelope for that session. So does
/// a direct connect of Automatic, with the stages handed over with it. There
/// is no on-disk provider restore record or access to the app's keychain.
struct StealthReplay {
    /// Index of the last attempt, however many are usable: for a direct
    /// protocol, itself. The attempt after it is the first one.
    static let last = -1

    /// Keep a position relative to an attempt, never an offset into a
    /// filtered list. A failed relay's identity includes its whole entry
    /// (two transports can share an address). Keep it sealed like the plan.
    enum Cursor {
        case first, last, afterCurrent
        case afterFailure(StealthReplay)

        static func following(_ failed: TunnelRequest) -> Cursor {
            let entry = failed.args?["stealth"]
            let marker = TunnelRequest(method: failed.method, args: entry.map { .object(["stealth": $0]) })
            guard let saved = StealthReplay(marker) else { return .first }
            return .afterFailure(saved)
        }
    }

    private let key: SymmetricKey
    private let sealed: AES.GCM.SealedBox

    init?(_ request: TunnelRequest) {
        guard var data = try? request.encoded() else { return nil }
        defer { SecureMemory.wipe(&data) }
        let key = SymmetricKey(size: .bits256)
        guard let sealed = try? AES.GCM.seal(data, using: key) else { return nil }
        self.key = key
        self.sealed = sealed
    }

    private func open() -> TunnelRequest? {
        guard var data = try? AES.GCM.open(sealed, using: key) else { return nil }
        defer { SecureMemory.wipe(&data) }
        return try? TunnelRequest.decode(data)
    }

    /// Promote a direct stage skipped by the app on the previous network.
    /// Keep the original plan intact if sealing the replacement fails.
    mutating func networkChanged() {
        guard let request = open()?.afterRoaming(), let replacement = StealthReplay(request) else { return }
        self = replacement
    }

    /// The app can refresh or remove its entries while the tunnel is up.
    /// Never change the destination, binding or the user's transport choice.
    func replacingEntries(_ update: TunnelRequest) throws -> (plan: StealthReplay, changed: Bool)? {
        guard var original = open(), var fields = original.secret?.objectValue,
              let args = original.args?.objectValue else { throw TunnelError("key_unavailable") }
        for key in ["accountId", "deviceId", "endpoint"] {
            guard let value = update.args?[key]?.stringValue, value == args[key]?.stringValue else { return nil }
        }
        guard let list = update.secret?["stealthCandidates"]?.arrayValue, list.count <= 12,
              let expiry = update.secret?["stealthValidUntil"]?.intValue,
              list.isEmpty ? expiry == 0 : expiry > 0 else { throw TunnelError("invalid_configuration") }
        if fields["stealthValidUntil"] == .int(expiry) && fields["stealthCandidates"] == .array(list) {
            return (self, false)
        }
        for candidate in list {
            guard let map = candidate.objectValue, StealthProfile.decode(map) != nil else {
                throw TunnelError("invalid_configuration")
            }
        }
        fields["stealthCandidates"] = .array(list)
        fields["stealthValidUntil"] = .int(expiry)
        original.secret = .object(fields)
        guard let replacement = StealthReplay(original) else { throw TunnelError("key_unavailable") }
        return (replacement, true)
    }

    /// Resolve the cursor in the same snapshot used for dispatch. Expiry,
    /// an app refresh or IPv6 availability can change the list at any time.
    func request(at cursor: Cursor, ipv6: Bool) -> (request: TunnelRequest, count: Int)? {
        let previous: TunnelRequest?
        switch cursor {
        case .first: return request(index: 0, ipv6: ipv6)
        case .last: return request(index: StealthReplay.last, ipv6: ipv6)
        case .afterCurrent: previous = open()
        case .afterFailure(let saved): previous = saved.open()
        }
        let attempts = self.attempts(ipv6: ipv6)
        guard !attempts.isEmpty else { return nil }
        return (attempts[successor(of: previous, in: attempts)], attempts.count)
    }

    func request(index: Int, ipv6: Bool) -> (request: TunnelRequest, count: Int)? {
        let attempts = self.attempts(ipv6: ipv6)
        guard index >= StealthReplay.last, !attempts.isEmpty else { return nil }
        return (attempts[(index + attempts.count) % attempts.count], attempts.count)
    }

    /// Where the rotation leaves the attempt in use, and its length. The
    /// first attempt follows a direct protocol, or an entry no longer listed.
    func following(ipv6: Bool) -> (index: Int, count: Int) {
        let attempts = self.attempts(ipv6: ipv6)
        return (successor(of: open(), in: attempts), attempts.count)
    }

    private func successor(of previous: TunnelRequest?, in attempts: [TunnelRequest]) -> Int {
        guard let previous, let index = attempts.firstIndex(where: {
            $0.method == previous.method && $0.args?["stealth"] == previous.args?["stealth"]
        }) else { return 0 }
        return (index + 1) % attempts.count
    }

    /// Stealth rotates through its entries. On expiry only Automatic may fall
    /// back to the direct protocols of its original node. A direct protocol gives way to
    /// the stages that follow it, then comes last. Each direct attempt keeps
    /// the others, in case it freezes in turn.
    private func attempts(ipv6: Bool) -> [TunnelRequest] {
        guard let request = open() else { return [] }
        let stages = request.automaticStages
        guard stages.isEmpty else {
            let ring = stages + [request]
            // The extension can reach Stealth before the app sees a proof.
            // Keep the alternate even if it was skipped on this network.
            let amnezia = ring.first { $0.method == TunnelMethod.wireguard("connectAmneziaWg") }
                ?? request.afterRoaming()?.automaticStages.first
            return ring.indices.flatMap { index -> [TunnelRequest] in
                let stage = ring[index]
                if stage.method == TunnelMethod.wireguard("connectStealth") {
                    return StealthReplay.relayed(stage.reservingAmnezia(amnezia), ipv6: ipv6) ?? []
                }
                return [stage.handingOver(Array(ring[(index + 1)...]) + Array(ring[..<index]))]
            }
        }
        guard let relayed = StealthReplay.relayed(request, ipv6: ipv6) else { return [] }
        guard relayed.isEmpty else { return relayed }
        guard var fields = request.secret?.objectValue, fields["stealthAutomatic"]?.boolValue == true,
              var args = request.args?.objectValue else { return [] }
        var direct = request
        direct.method = TunnelMethod.wireguard("connect")
        args.removeValue(forKey: "stealth")
        args.removeValue(forKey: "clientPublicKey")
        direct.args = .object(args)
        fields.removeValue(forKey: "stealthCandidates")
        fields.removeValue(forKey: "stealthValidUntil")
        fields.removeValue(forKey: "stealthAutomatic")
        direct.secret = .object(fields)
        guard let alternate = direct.automaticStages.first,
              alternate.method == TunnelMethod.wireguard("connectAmneziaWg") else { return [direct] }
        return [direct, alternate.handingOver([direct])]
    }

    /// One request per entry usable now; nil when the list is malformed.
    private static func relayed(_ request: TunnelRequest, ipv6: Bool) -> [TunnelRequest]? {
        guard let args = request.args?.objectValue,
              let expiry = request.secret?["stealthValidUntil"]?.intValue,
              let candidates = request.secret?["stealthCandidates"]?.arrayValue,
              candidates.count <= 12 else { return nil }
        guard Int64(Date().timeIntervalSince1970 * 1_000) < expiry else { return [] }
        var seen = [JSONValue]()
        return candidates.compactMap { candidate in
            guard let address = candidate["address"]?.stringValue, ipv6 || !address.contains(":"),
                  !seen.contains(candidate) else { return nil }
            seen.append(candidate)
            var fields = args
            fields["stealth"] = candidate
            var attempt = request
            attempt.args = .object(fields)
            return attempt
        }
    }
}
