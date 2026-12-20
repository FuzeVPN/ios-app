import CryptoKit
import Foundation

// Only replace process boundaries. Every call goes through the production
// handlers, transaction codec, profile validators and provider IPC encoder.
private enum MemoryStore {
    static let key = SymmetricKey(size: .bits256)
    static var data: Data?
}

extension SecureStore {
    func snapshot<T>(_ action: (Transaction) throws -> T) throws -> T {
        guard let data = MemoryStore.data else { return try action(Transaction()) }
        return try action(Transaction(opening: data, using: MemoryStore.key))
    }

    func commit(_ action: (inout Transaction) throws -> Void) throws {
        var transaction = try snapshot { $0 }
        try action(&transaction)
        MemoryStore.data = try transaction.sealed(using: MemoryStore.key)
    }

    func remove(_ slot: Slot) throws {
        try commit { $0.remove(slot) }
    }
}

final class SessionAccess {
    let lifecycle = SessionLifecycle()
    func requireCurrent(accountId: String, deviceId: String?) throws {
        guard accountId == "account", deviceId == "device" else { throw BridgeError.cancelled }
    }
}

enum OpenVpnProfiles {
    static func clearAccountIdentity(accountId: String, transaction: inout SecureStore.Transaction) throws {
        transaction.removeAccountKeys(accountId, prefix: "fuzevpn.openvpn.")
    }
}

typealias VpnMethodHandler = (BridgeCall, BridgeReply) -> Void
protocol VpnMethodModule { var methods: [String: VpnMethodHandler] { get } }

final class BridgeReply {
    var count = 0
    var value: Any?
    var error: Error?
    func success(_ value: Any?) { count += 1; self.value = value }
    func failure(_ error: Error) { count += 1; self.error = error }
}

@main
struct WireProfilesTests {
    static let store = SecureStore()
    static let session = SessionAccess()
    static let module = WireProfiles(store: store, session: session, engineVersion: "26.11.9")
    static let endpoint = "192.0.2.1:51820"
    static let target = ["account_id": "account", "device_id": "device", "location_id": "location"]
    static let payload = #"""
    {
      "device_id":"device","wireguard":{"persistent_keepalive":20},
      "entries":[{"entry_id":"entry_01","address":"203.0.113.1","address_ipv6":"2001:0db8:0::1","port":443,
        "transports":[
          {"type":"vless-reality-xhttp","uuid":"12345678-9abc-4def-abcd-0123456789ab","server_name":"origin.example.org",
           "public_key":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","short_id":"aabb","fingerprint":"chrome","mode":"auto","path":"/t"},
          {"type":"unknown-transport"},
          {"type":"vless-reality-raw","uuid":"12345678-9abc-4def-abcd-0123456789ab","server_name":"origin.example.org",
           "public_key":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","short_id":"","fingerprint":"chrome"}]}],
      "policy":{"max_parallel_connections":2,"order":"as_listed"},
      "refresh_after":"2035-02-01T00:00:00Z","valid_until":"2099-12-31T23:59:59Z"
    }
    """#

    @discardableResult
    static func invoke(_ method: String, _ arguments: [String: Any]) throws -> Any? {
        guard let handler = module.methods[method] else { preconditionFailure("Unregistered method") }
        let reply = BridgeReply()
        handler(BridgeCall(method: method, arguments: arguments), reply)
        precondition(reply.count == 1)
        if let error = reply.error { throw error }
        return reply.value
    }

    static func expect(_ code: String, _ action: () throws -> Void) throws {
        do {
            try action()
            preconditionFailure("Expected error \(code)")
        } catch let error as BridgeError {
            precondition(error.code == code)
        }
    }

    static func main() throws {
        let identity = try WireIdentity()
        let restored = try WireIdentity(reading: identity.encoded)
        precondition(restored.publicKey == identity.publicKey, "Export changed the identity")
        precondition(restored.encoded == identity.encoded, "Noncanonical scalar after reload")
        try store.commit {
            $0.write(StoreKeys.activeUser, "account")
            $0.write(StoreKeys.currentDevice("account"), "device")
            $0.write(StoreKeys.accountSession("account"), "test-session")
        }
        let account = ["account_id": "account"]
        guard let wg = try invoke("getOrCreateWireGuardPublicKey", account) as? String,
              let awg = try invoke("getOrCreateAmneziaPublicKey", account) as? String else {
            preconditionFailure("Missing key")
        }
        precondition(WireValue.key(wg) != nil, "Invalid WireGuard public key encoding")
        precondition(WireValue.key(awg) != nil, "Invalid AmneziaWG public key encoding")
        precondition(wg != awg, "WireGuard and AmneziaWG must have separate identities")
        let savedWG = try invoke("getOrCreateWireGuardPublicKey", account) as? String
        let savedAWG = try invoke("getOrCreateAmneziaPublicKey", account) as? String
        precondition(savedWG == wg, "WireGuard identity changed after reload")
        precondition(savedAWG == awg, "AmneziaWG identity changed after reload")
        try profiles(wg: wg, awg: awg)
        try stealth()
        try connections()
        try rotate(wg: wg, awg: awg)
        print("WireGuard, AmneziaWG, automatic routes and stealth checks passed")
    }

    static func profiles(wg: String, awg: String) throws {
        var plain: [String: Any] = target
        plain["public_key"] = wg
        plain["location_name"] = "Example"
        plain["server_public_key"] = try WireIdentity().publicKey
        plain["endpoint"] = endpoint
        plain["address"] = "10.0.0.2/32"
        plain["dns"] = ["10.0.0.1"]
        plain["allowed_ips"] = ["0.0.0.0/0"]
        try invoke("cacheWireGuardProfile", plain)

        var alternate = plain
        alternate.removeValue(forKey: "address")
        alternate["public_key"] = awg
        alternate["endpoint"] = "192.0.2.1:51821"
        alternate["protocol"] = "amneziawg"
        alternate["protocol_version"] = "3.1"
        alternate["state"] = "ready"
        alternate["schema_version"] = 1
        alternate["ip_families"] = ["ipv4", "ipv6"]
        alternate["addresses"] = ["10.0.0.2/32", "fd00::2/128"]
        alternate["allowed_ips"] = ["0.0.0.0/0", "::/0"]
        alternate["persistent_keepalive_seconds"] = 25
        alternate["mtu"] = 1280
        alternate["parameters"] = [
            "S1": 16, "S2": 16, "S3": 16, "S4": 16, "H1": "1", "H2": "2", "H3": "3", "H4": "4",
            "RandomTrailers": true, "DisableCookies": false, "HeaderProtectionKey": try WireIdentity().publicKey
        ] as [String: Any]
        try invoke("cacheAmneziaProfile", alternate)
        alternate["mtu"] = 1280.0
        try expect("invalid_arguments") { try invoke("cacheAmneziaProfile", alternate) }
        plain["endpoint"] = "192.0.2.01:51820"
        try expect("invalid_arguments") { try invoke("cacheWireGuardProfile", plain) }
        plain["endpoint"] = endpoint
        plain["public_key"] = awg
        try expect("session_operation_cancelled") { try invoke("cacheWireGuardProfile", plain) }
        let saved = try invoke("readPreparedTarget", ["preference": "automatic"]) as? [String: String]
        precondition(saved?.count == 4 && saved?["location_name"] == "Example")
        let missing = try invoke("readPreparedTarget", ["preference": "stealth"])
        precondition(missing == nil)
    }

    static func stealth() throws {
        var request: [String: Any] = target
        request["destination"] = endpoint
        request["payload"] = payload
        let info = try invoke("storageImportStealthEntries", request) as? [String: Any]
        precondition(info?.count == 3 && info?["fingerprint"] as? String == "902812043e0071e9")
        let status = try invoke("stealthStatus", target) as? [String: Any]
        precondition(status?.count == 5 && status?["fingerprint"] as? String == "902812043e0071e9")
        for (old, new) in [
            ("443", "443.0"), ("443", "true"), ("443", "443,\"port\":1"),
            ("chrome", "other"), ("2001:0db8:0::1", "::ffff:203.0.113.1")
        ] {
            request["payload"] = payload.replacingOccurrences(of: old, with: new)
            try expect("stealth_entries_invalid") { try invoke("storageImportStealthEntries", request) }
        }
    }

    static func connections() throws {
        var requested = target
        requested["preference"] = "automatic"
        let call = BridgeCall(method: "connectPreparedProfile", arguments: requested)
        let plan = try module.stages(for: call, ipv6: true)
        precondition(plan.map(\.owner) == [.wireguard, .amneziawg, .stealth, .stealth, .stealth, .stealth])
        for stage in plan {
            precondition(stage.prepare.secret == nil && stage.prepare.args?["parameters"] == nil)
            precondition(stage.connect.secret?["privateKey"]?.stringValue != nil)
            let message = try TunnelRequest.decode(stage.connect.encoded())
            precondition(message.args == stage.connect.args && message.secret == stage.connect.secret)
        }
        let ipv4 = try module.stages(for: call, ipv6: false)
        precondition(ipv4.count == 4)
        precondition(ipv4[2].connect.args?["stealth"]?["type"]?.stringValue == "vless-reality-raw")
        precondition(ipv4[3].connect.args?["stealth"]?["type"]?.stringValue == "vless-reality-xhttp")
        precondition(ipv4[3].connect.secret?["stealthCandidates"]?.arrayValue?.count == 4)
        let path = TunnelPaths.Snapshot(generation: 1, online: true)
        var routes = AutomaticRoutes()
        routes.observe(plan[0], success: false, before: path, after: path)
        precondition(routes.plan(plan, path: path).first?.owner == .amneziawg)
        precondition(routes.plan([plan[0]], path: path).count == 1)
        let moved = TunnelPaths.Snapshot(generation: 2, online: true)
        precondition(routes.plan(plan, path: moved).first?.owner == .wireguard)

        var cached = target
        cached["transport"] = "stealth"
        let fallback = BridgeCall(method: "connectCachedWireGuard", arguments: cached)
        try expect("cached_profile_unavailable") { _ = try module.stages(for: fallback) }
        try module.didConnect(plan[1], call: call)
        let proven = try module.stages(for: fallback)
        precondition(proven.map(\.owner) == [.stealth, .stealth])
    }

    static func rotate(wg: String, awg: String) throws {
        var request = target
        request["public_key"] = wg
        let replacement = try invoke("renewRevokedWireGuardKey", request) as? String
        precondition(replacement != nil && replacement != wg)
        try expect("session_operation_cancelled") { try invoke("renewRevokedWireGuardKey", request) }
        let intact = try invoke("getOrCreateAmneziaPublicKey", target) as? String
        precondition(intact == awg)
        let selected = try invoke("readPreparedTarget", ["preference": "automatic"])
        precondition(selected != nil)
        let missing = try invoke("stealthStatus", target)
        precondition(missing == nil)
        try expect("session_operation_cancelled") {
            try invoke("clearAccountIdentity", ["account_id": "account", "expected_device_id": NSNull()])
        }
        try invoke("clearAccountIdentity", ["account_id": "account", "expected_device_id": "device"])
        try store.snapshot {
            precondition($0.read(StoreKeys.amneziaPrivateKey("account")) == nil)
            precondition($0.read(StoreKeys.wireGuardPrivateKey("account")) == nil)
        }
    }
}
