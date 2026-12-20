// SPDX-License-Identifier: MPL-2.0

import CryptoKit
import Foundation

/// A proven Stealth session can outlive Runner. Keep the candidate list and
/// the identity in a sealed, memory-only envelope for that session. There
/// is no on-disk provider restore record or access to the app's keychain.
struct StealthReplay {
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

    /// The app can refresh or remove its entries while the tunnel is up.
    /// Never change the destination, binding or the user's transport choice.
    func replacingEntries(_ update: TunnelRequest) throws -> (plan: StealthReplay, changed: Bool)? {
        guard var original = open(), var fields = original.secret?.objectValue,
              var args = original.args?.objectValue else { throw TunnelError("key_unavailable") }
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
        args.removeValue(forKey: "stealth")
        original.args = .object(args)
        fields["stealthCandidates"] = .array(list)
        fields["stealthValidUntil"] = .int(expiry)
        original.secret = .object(fields)
        guard let replacement = StealthReplay(original) else { throw TunnelError("key_unavailable") }
        return (replacement, true)
    }

    /// The caller rotates through the currently usable candidates. On
    /// expiry only Automatic may fall back to the original direct endpoint.
    func request(index: Int, ipv6: Bool) -> (request: TunnelRequest, count: Int)? {
        guard var request = open(),
              var args = request.args?.objectValue,
              let fields = request.secret?.objectValue,
              let expiry = fields["stealthValidUntil"]?.intValue,
              let candidates = fields["stealthCandidates"]?.arrayValue,
              candidates.count <= 12, index >= 0 else { return nil }
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        let usable = candidates.filter { candidate in
            guard now < expiry, let address = candidate["address"]?.stringValue else { return false }
            return ipv6 || !address.contains(":")
        }
        if usable.isEmpty {
            guard fields["stealthAutomatic"]?.boolValue == true else { return nil }
            request.method = TunnelMethod.wireguard("connect")
            args.removeValue(forKey: "stealth")
        } else {
            args["stealth"] = usable[index % usable.count]
        }
        request.args = .object(args)
        return (request, max(1, usable.count))
    }
}
