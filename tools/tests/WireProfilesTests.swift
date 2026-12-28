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
        physicalNetwork()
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
        try firstRegistration(wg: wg, awg: awg)
        try profiles(wg: wg, awg: awg)
        try expiryDuringProof()
        try stealth()
        try connections()
        try replacedDevice(awg: awg)
        try rotate(wg: wg, awg: awg)
        print("WireGuard, AmneziaWG, automatic routes and stealth checks passed")
    }

    static func firstRegistration(wg: String, awg: String) throws {
        let account = ["account_id": "account"]
        var request = ["account_id": "account", "public_key": wg, "location_id": "node-a",
                       "location_name": "Paris A", "city": "Paris", "country_code": "FR"]
        try expect("session_operation_cancelled") { try invoke("rememberWireGuardRegistration", request) }
        try store.commit { $0.remove(StoreKeys.currentDevice("account")) }
        request["public_key"] = awg
        try expect("session_operation_cancelled") { try invoke("rememberWireGuardRegistration", request) }
        request["public_key"] = wg
        try invoke("rememberWireGuardRegistration", request)
        let raw = try store.snapshot { $0.read(StoreKeys.wireGuardRegistration("account")) }
        precondition(raw?.contains(wg) == false)
        try store.commit {
            $0.clearSessionMaterial()
            $0.write(StoreKeys.activeUser, "other")
            $0.write(StoreKeys.accountSession("other"), "other-session")
        }
        let other = try invoke("readWireGuardRegistration", ["account_id": "other"])
        precondition(other == nil)
        try expect("session_operation_cancelled") { try invoke("readWireGuardRegistration", account) }
        try store.commit {
            $0.clearSessionMaterial()
            $0.write(StoreKeys.activeUser, "account")
            $0.write(StoreKeys.accountSession("account"), "test-session")
        }
        let restored = try invoke("readWireGuardRegistration", account) as? [String: String]
        precondition(restored?["location_id"] == "node-a" && restored?.count == 4)
        let slot = StoreKeys.wireGuardPrivateKey("account")
        let previous = try store.snapshot { $0.read(slot) }
        let replacement = try WireIdentity()
        try store.commit { $0.write(slot, replacement.encoded) }
        let stale = try invoke("readWireGuardRegistration", account)
        precondition(stale == nil)
        guard let previous else { preconditionFailure("Missing previous key") }
        try store.commit {
            $0.write(slot, previous)
            $0.write(StoreKeys.currentDevice("account"), "device")
        }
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

    static func expiryDuringProof() throws {
        let saved = MemoryStore.data
        defer { MemoryStore.data = saved }
        var request: [String: Any] = target
        request["destination"] = endpoint
        request["payload"] = payload.replacingOccurrences(of: "2035-", with: "2019-")
                                    .replacingOccurrences(of: "2099-", with: "2020-")
        try invoke("storageImportStealthEntries", request)
        let expiry = ISO8601DateFormatter().date(from: "2020-12-31T23:59:59Z")!
        for preference in ["stealth", "automatic"] {
            var args = target
            args["preference"] = preference
            let call = BridgeCall(method: "connectPreparedProfile", arguments: args)
            let start = try module.stages(for: call, at: expiry.addingTimeInterval(-1))
            let relay = start.first { $0.owner == .stealth }!
            // The very same entries have already expired at proof time.
            try module.didConnect(relay, call: call)
            let later = expiry.addingTimeInterval(1)
            if preference == "stealth" {
                try expect("stealth_entries_unavailable") { _ = try module.stages(for: call, at: later) }
            } else {
                let retry = try module.stages(for: call, at: later)
                precondition(retry.map(\.owner) == [.wireguard, .amneziawg])
            }
            // A stale admission must not prove a different server or key.
            let other = changed(relay, field: "endpoint", to: "192.0.2.9:51820")
            try expect("session_operation_cancelled") { try module.didConnect(other, call: call) }
            let unchanged = MemoryStore.data
            let replacement = try WireIdentity()
            try store.commit { $0.write(StoreKeys.wireGuardPrivateKey("account"), replacement.encoded) }
            try expect(preference == "stealth" ? "cached_profile_unavailable" : "session_operation_cancelled") {
                try module.didConnect(relay, call: call)
            }
            MemoryStore.data = unchanged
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
        try changesDuringConnect(call: call, dual: plan, ipv4: ipv4)
        recoveredFallback(plan)
        let path = TunnelPaths.Snapshot(generation: 1, online: true)
        var routes = AutomaticRoutes()
        routes.observe(plan[0], success: false, before: path, after: path)
        precondition(routes.plan(plan, path: path).first?.owner == .amneziawg)
        precondition(routes.plan([plan[0]], path: path).count == 1)
        let moved = TunnelPaths.Snapshot(generation: 2, online: true)
        precondition(routes.plan(plan, path: moved).first?.owner == .wireguard)

        // The extension gets what follows a direct stage of Automatic. The
        // stage itself, compared again after the proof, stays the same.
        let request = plan[0].request(automatic: true, pending: Array(plan.dropFirst()), plan: plan)
        let handed = try TunnelRequest.decode(request.encoded()).automaticStages
        precondition(handed.map { $0.method } == ["wireguard.connectAmneziaWg", "wireguard.connectStealth"])
        precondition(handed[0].args == plan[1].connect.args && handed[0].secret == plan[1].connect.secret)
        precondition(handed[1].secret?["stealthCandidates"]?.arrayValue?.count == 4)
        precondition(plan[0].connect.secret?["automaticStages"] == nil)
        precondition(!request.hasRoamingStage)
        // The app tried WireGuard first, or had already marked it blocked
        // on this network. In both cases the filtered queue is now the same.
        var filtered = AutomaticRoutes()
        filtered.observe(plan[0], success: false, before: path, after: path)
        for queue in [Array(plan.dropFirst()), filtered.plan(plan, path: path)] {
            let stage = queue[0]
            precondition(stage.owner == .amneziawg)
            let attempt = stage.request(automatic: true, pending: Array(queue.dropFirst()), plan: plan)
            let sent = try TunnelRequest.decode(attempt.encoded())
            precondition(sent.hasRoamingStage && sent.args == stage.connect.args)
            precondition(sent.automaticStages.map { $0.method } == ["wireguard.connectStealth"])
            let roamed = sent.afterRoaming()!
            precondition(!roamed.hasRoamingStage && roamed.afterRoaming() == nil)
            precondition(roamed.automaticStages.map { $0.method } == ["wireguard.connect", "wireguard.connectStealth"])
            precondition(roamed.automaticStages[0].secret == plan[0].connect.secret)
        }
        let pair = Array(plan.prefix(2))
        let directOnly = pair[1].request(automatic: true, pending: [], plan: pair)
        precondition(directOnly.automaticStages.isEmpty && directOnly.hasRoamingStage)
        precondition(directOnly.afterRoaming()?.automaticStages.first?.args == plan[0].connect.args)
        precondition(!pair[1].request(automatic: false, pending: [], plan: pair).hasRoamingStage)
        let elsewhere = changed(pair[0], field: "endpoint", to: "192.0.2.9:51820")
        precondition(!pair[1].request(automatic: true, pending: [], plan: [elsewhere]).hasRoamingStage)
        // Even when both direct stages have failed on A, an Automatic
        // Stealth connect keeps the pair for recovery after entry expiry.
        let relay = plan[2].request(automatic: true, pending: Array(plan.dropFirst(3)), plan: plan)
        var stored = try TunnelRequest.decode(relay.encoded())
        precondition(stored.automaticStages.isEmpty && !stored.hasRoamingStage)
        stored.method = "wireguard.connect"
        precondition(stored.automaticStages.map { $0.method } == [pair[1].connect.method])
        precondition(stored.automaticStages[0].secret == pair[1].connect.secret)
        let otherNode = changed(pair[1], field: "endpoint", to: "192.0.2.9:51821")
        precondition(plan[2].request(automatic: true, pending: [], plan: [otherNode]).secret == plan[2].connect.secret)
        precondition(plan[2].request(automatic: false, pending: [], plan: plan).secret == plan[2].connect.secret)

        // Protocols it reports as frozen are skipped by the next connection
        // of this location on this network only.
        func sample(_ owner: TunnelOwner, frozen: [TunnelOwner]?) -> TunnelSessionStatus {
            var status = TunnelSessionStatus(
                owner: owner, phase: .tunnel, killSwitch: false, ipv4Only: false,
                engineRunning: true, peerHealthy: true, connectInFlight: false, relayPort: nil)
            status.blockedOwners = frozen
            return status
        }
        func block(_ owners: [TunnelOwner], location: String, before: TunnelPaths.Snapshot) {
            routes.follow(sample(.stealth, frozen: owners), accountId: plan[0].accountId,
                          deviceId: plan[0].deviceId, locationId: location, before: before, after: moved)
        }
        block([.wireguard], location: "elsewhere", before: moved)
        block([.wireguard], location: plan[0].locationId, before: path)
        precondition(routes.plan(plan, path: moved).first?.owner == .wireguard)
        block([.wireguard, .amneziawg, .stealth], location: plan[0].locationId, before: moved)
        block([.wireguard], location: plan[0].locationId, before: moved)
        precondition(routes.plan(plan, path: moved).map(\.owner) == [.stealth, .stealth, .stealth, .stealth])
        precondition(routes.plan([plan[0]], path: moved).count == 1)
        let relocated = changed(plan[0], field: "endpoint", to: "192.0.2.2:51820")
        // A successful manual run unblocks only its own server. A later
        // sample can prove it when the initial reply arrived in recovery.
        var manual = AutomaticRoutes()
        manual.observe(plan[0], success: false, before: moved, after: moved)
        manual.observe(plan[1], success: true, before: moved, after: moved)
        manual.observe(relocated, success: true, before: moved, after: moved)
        precondition(manual.plan(plan, path: moved).first?.owner == .amneziawg)
        manual.observe(plan[0], success: true, before: moved, after: moved)
        precondition(manual.plan(plan, path: moved).first?.owner == .wireguard)
        manual.observe(plan[0], success: false, before: moved, after: moved)
        var recovering = sample(.wireguard, frozen: nil)
        recovering.recovering = true
        manual.begin(recovering, manual: plan[0])
        func manualSample(_ status: TunnelSessionStatus, location: String) {
            manual.follow(status, accountId: plan[0].accountId, deviceId: plan[0].deviceId,
                          locationId: location, before: moved, after: moved, automatic: false)
        }
        manualSample(recovering, location: plan[0].locationId)
        manualSample(sample(.wireguard, frozen: nil), location: "elsewhere")
        precondition(manual.plan(plan, path: moved).first?.owner == .amneziawg)
        manual.begin(recovering, manual: plan[0])
        manualSample(sample(.wireguard, frozen: [.amneziawg]), location: plan[0].locationId)
        precondition(manual.plan(plan, path: moved).map(\.owner) == plan.map(\.owner))
        precondition(routes.plan([relocated] + Array(plan.dropFirst()), path: moved).first?.owner == .wireguard)
        // A relaunch lost the plan of the tunnel: any server then counts.
        var relaunched = AutomaticRoutes()
        relaunched.follow(sample(.stealth, frozen: [.wireguard]), accountId: plan[0].accountId,
                          deviceId: plan[0].deviceId, locationId: plan[0].locationId, before: moved, after: moved)
        precondition(relaunched.plan([relocated] + Array(plan.dropFirst()), path: moved).first?.owner == .amneziawg)
        let away = TunnelPaths.Snapshot(generation: 3, online: true)
        precondition(routes.plan(plan, path: away).first?.owner == .wireguard)

        // Automatic came back to a protocol that froze. The next connection
        // tries it again once it works and the extension reports it no more.
        var back = AutomaticRoutes()
        func next(after status: TunnelSessionStatus) -> TunnelOwner? {
            back.follow(status, accountId: plan[0].accountId, deviceId: plan[0].deviceId,
                        locationId: plan[0].locationId, before: moved, after: moved)
            return back.plan(plan, path: moved).first?.owner
        }
        precondition(next(after: sample(.amneziawg, frozen: [.wireguard])) == .amneziawg)
        precondition(next(after: sample(.wireguard, frozen: [.wireguard])) == .amneziawg)
        precondition(next(after: sample(.stealth, frozen: nil)) == .amneziawg)
        var status = sample(.wireguard, frozen: nil)
        status.peerHealthy = false
        precondition(next(after: status) == .amneziawg)
        status = sample(.wireguard, frozen: nil)
        status.recovering = true
        precondition(next(after: status) == .amneziawg)
        status = sample(.wireguard, frozen: nil)
        status.phase = .standby
        status.engineRunning = false
        precondition(next(after: status) == .amneziawg)
        precondition(next(after: sample(.wireguard, frozen: nil)) == .wireguard)

        // The phone reached a network whose gateway has the same address while
        // the app was suspended: only the extension counted the change.
        var roamed = AutomaticRoutes()
        func reopened(changes: Int?, frozen: [TunnelOwner]? = nil) -> TunnelOwner? {
            var status = sample(.stealth, frozen: frozen)
            status.networkChanges = changes
            roamed.countNetworks(status)
            roamed.follow(status, accountId: plan[0].accountId, deviceId: plan[0].deviceId,
                          locationId: plan[0].locationId, before: moved, after: moved)
            return roamed.plan(plan, path: moved).first?.owner
        }
        precondition(reopened(changes: 7) == .wireguard)
        roamed.observe(plan[0], success: false, before: moved, after: moved)
        // The next tunnel has its own extension, which counts from zero.
        var proof = sample(.stealth, frozen: nil)
        proof.networkChanges = 0
        roamed.begin(proof)
        precondition(reopened(changes: 0) == .amneziawg)
        precondition(reopened(changes: nil) == .amneziawg)
        precondition(reopened(changes: 2) == .wireguard)
        // What froze on the new network is known from the same sample.
        precondition(reopened(changes: 2, frozen: [.wireguard]) == .amneziawg)
        precondition(reopened(changes: 4, frozen: [.wireguard]) == .amneziawg)
        precondition(reopened(changes: 5) == .wireguard)
        // A tunnel found again after a relaunch: its first sample is trusted.
        roamed = AutomaticRoutes()
        precondition(reopened(changes: 5, frozen: [.wireguard]) == .amneziawg)
        precondition(reopened(changes: 5) == .amneziawg)

        // The extension can change networks between standby and proof.
        roamed.beginAttempt()
        precondition(!roamed.countNetworks(proof))
        proof.networkChanges = 2
        precondition(roamed.countNetworks(proof))
        precondition(roamed.plan(plan, path: moved).first?.owner == .wireguard)
        precondition(!roamed.countNetworks(proof))

        // One clock per protocol. A report of the same freeze, even when
        // repeated by an old extension, cannot extend the day.
        let start = ContinuousClock().now
        var instant = start
        var aged = AutomaticRoutes(now: { instant })
        let direct = Array(plan.prefix(2))
        let fallbackStages = Array(plan.prefix(3))
        aged.observe(plan[0], success: false, before: path, after: path)
        instant = start.advanced(by: .seconds(86_399))
        aged.observe(plan[1], success: false, before: path, after: path)
        precondition(aged.plan(fallbackStages, path: path).first?.owner == .stealth)
        instant = start.advanced(by: .seconds(86_400))
        precondition(aged.plan(fallbackStages, path: path).map(\.owner) == [.wireguard, .stealth])
        for age in [nil, 86_399, 86_400] as [Int?] {
            instant = start
            var timed = AutomaticRoutes(now: { instant })
            _ = timed.plan(direct, path: path)
            var report = sample(.amneziawg, frozen: [.wireguard])
            if let age { report.blockedAgeSeconds = ["wireguard": age] }
            func follow() {
                timed.follow(report, accountId: plan[0].accountId, deviceId: plan[0].deviceId,
                             locationId: plan[0].locationId, before: path, after: path)
            }
            follow()
            let first: TunnelOwner = age == 86_400 ? .wireguard : .amneziawg
            precondition(timed.plan(direct, path: path).first?.owner == first)
            instant = start.advanced(by: age == nil ? .seconds(86_400) : .milliseconds(500))
            if age != nil { report.blockedAgeSeconds = ["wireguard": 86_400] }
            follow()
            precondition(timed.plan(direct, path: path).first?.owner == .wireguard)
        }

        // On the same path, a server that changed its address or its key was
        // never tried. The other protocol keeps its own result.
        precondition(plan[0].connect.args?["endpoint"]?.stringValue == endpoint)
        precondition(plan[0].connect.args?["serverPublicKey"]?.stringValue != nil)
        let replacement = try WireIdentity().publicKey
        for (field, value) in [("endpoint", "192.0.2.2:51820"), ("serverPublicKey", replacement)] {
            var again = AutomaticRoutes()
            again.observe(plan[0], success: false, before: path, after: path)
            again.observe(plan[1], success: false, before: path, after: path)
            precondition(again.plan(plan, path: path).first?.owner == .stealth)
            var renewed = plan
            renewed[0] = changed(plan[0], field: field, to: value)
            precondition(again.plan(renewed, path: path).prefix(2).map(\.owner) == [.wireguard, .stealth])
            again.observe(renewed[0], success: false, before: path, after: path)
            precondition(again.plan(renewed, path: path).first?.owner == .stealth)
            again.observe(renewed[0], success: true, before: path, after: path)
            precondition(again.plan(renewed, path: path).prefix(2).map(\.owner) == [.wireguard, .stealth])
        }

        // Every stage failed, as with a server that restarts: the next
        // connection starts again from the first protocol. One that failed
        // where another passed stays skipped.
        var down = AutomaticRoutes()
        down.observe(plan[0], success: false, before: path, after: path)
        down.observe(plan[1], success: false, before: path, after: path)
        down.observe(plan[2], success: true, before: path, after: path)
        precondition(down.plan(plan, path: path).first?.owner == .stealth)
        down.forget(plan[2])
        precondition(down.plan(plan, path: path).map(\.owner) == plan.map(\.owner))

        var cached = target
        cached["transport"] = "stealth"
        let fallback = BridgeCall(method: "connectCachedWireGuard", arguments: cached)
        try expect("cached_profile_unavailable") { _ = try module.stages(for: fallback) }
        try module.didConnect(plan[1], call: call)
        let proven = try module.stages(for: fallback)
        precondition(proven.map(\.owner) == [.stealth, .stealth])

        // Without usable entries, an Automatic tunnel the extension rebuilt
        // as direct WireGuard is proven by the direct stage of its plan.
        try invoke("storageClearStealthEntries", ["account_id": "account"])
        try expect("session_operation_cancelled") { try module.didConnect(plan[2], call: call) }
        try module.didConnect(plan[0], call: call)
        // rotate checks that a new key forgets the entries: bring them back.
        try stealth()
    }

    static func changesDuringConnect(call: BridgeCall, dual: [TunnelStage], ipv4: [TunnelStage]) throws {
        let path = TunnelPaths.Snapshot(generation: 1, online: true)
        let moved = TunnelPaths.Snapshot(generation: 2, online: true)
        let offline = TunnelPaths.Snapshot(generation: 2, online: false)
        var attempts = TunnelAttempts()
        attempts.sent(ipv4[0])
        attempts.sent(ipv4[2])
        // A new plan with new request IDs keeps the exact relay order.
        // One IPv4 address can still serve two different transports.
        let rebuilt = try module.stages(for: call, ipv6: true)
        precondition(rebuilt[2].connect.id != ipv4[2].connect.id)
        precondition(attempts.remainingRelays(rebuilt).map { $0.connect.args } ==
            dual.dropFirst(3).map { $0.connect.args })
        attempts.sent(rebuilt[3])
        precondition(attempts.remainingRelays(ipv4).map { $0.connect.args } == [ipv4[3].connect.args])
        attempts.sent(ipv4[3])
        precondition(attempts.remainingRelays(ipv4).isEmpty)
        precondition(attempts.remainingRelays(dual).map { $0.connect.args } == [dual[5].connect.args])
        // The relay expired. Only the previously skipped direct option remains.
        precondition(attempts.remainingDirect(dual).map(\.owner) == [.amneziawg])
        attempts.sent(dual[1])
        precondition(attempts.remainingDirect(dual).isEmpty)
        precondition(!attempts.restartIfMoved(before: path, after: path, providerMoved: false))
        precondition(!attempts.restartIfMoved(before: path, after: offline, providerMoved: true))
        // Either observer can establish the move, but never start two new rounds.
        var runnerFirst = attempts
        precondition(attempts.restartIfMoved(before: path, after: path, providerMoved: true))
        precondition(!attempts.restartIfMoved(before: path, after: moved, providerMoved: false))
        precondition(runnerFirst.restartIfMoved(before: path, after: moved, providerMoved: false))
        precondition(!runnerFirst.restartIfMoved(before: moved, after: moved, providerMoved: true))
        for reset in [attempts, runnerFirst] {
            precondition(reset.remainingDirect(dual).map(\.owner) == [.wireguard, .amneziawg])
            precondition(reset.remainingRelays(dual).count == 4)
        }
    }

    static func recoveredFallback(_ plan: [TunnelStage]) {
        let path = TunnelPaths.Snapshot(generation: 1, online: true)
        let moved = TunnelPaths.Snapshot(generation: 2, online: true)
        var proof = TunnelSessionStatus(owner: .amneziawg, phase: .tunnel, killSwitch: false, ipv4Only: false,
                                        engineRunning: true, peerHealthy: false, connectInFlight: false,
                                        relayPort: nil, recovering: true, networkChanges: 0)
        var instant = ContinuousClock().now
        var routes = AutomaticRoutes(now: { instant })
        routes.beginAttempt()
        _ = routes.plan(plan, path: path)
        routes.begin(proof)
        routes.awaitFallback(for: plan[0], before: path, after: path)
        func next(_ routes: AutomaticRoutes, _ sample: TunnelSessionStatus,
                  on network: TunnelPaths.Snapshot, location: String? = nil) -> [TunnelOwner] {
            var tested = routes
            tested.countNetworks(sample)
            tested.follow(sample, accountId: plan[0].accountId, deviceId: plan[0].deviceId,
                          locationId: location ?? plan[0].locationId, before: network, after: network)
            return tested.plan(plan, path: network).map(\.owner)
        }
        let all = plan.map(\.owner)
        let withoutFirst = Array(all.dropFirst())
        precondition(next(routes, proof, on: path) == all)
        proof.recovering = false
        precondition(next(routes, proof, on: path) == all)
        proof.peerHealthy = true
        proof.connectInFlight = true
        precondition(next(routes, proof, on: path) == all)
        proof.connectInFlight = false
        precondition(next(routes, proof, on: path) == withoutFirst)
        precondition(next(routes, proof, on: path, location: "elsewhere") == all)
        precondition(next(routes, proof, on: moved) == all)
        proof.networkChanges = 2
        precondition(next(routes, proof, on: path) == all)
        proof.networkChanges = 0
        proof.owner = .wireguard
        precondition(next(routes, proof, on: path) == all)
        proof.owner = .stealth
        precondition(next(routes, proof, on: path) == withoutFirst)
        // The first healthy fallback starts the clock. Reading its status
        // again must not buy another day for the initial direct failure.
        var confirmed = routes
        instant = instant.advanced(by: .seconds(90))
        func healthySample() {
            confirmed.follow(proof, accountId: plan[0].accountId, deviceId: plan[0].deviceId,
                             locationId: plan[0].locationId, before: path, after: path)
        }
        healthySample()
        instant = instant.advanced(by: .seconds(86_399))
        healthySample()
        precondition(confirmed.plan(plan, path: path).map(\.owner) == withoutFirst)
        instant = instant.advanced(by: .seconds(1))
        healthySample()
        precondition(confirmed.plan(plan, path: path).map(\.owner) == all)
        var rebound = routes
        rebound.follow(proof, accountId: plan[0].accountId, deviceId: "another-device",
                       locationId: plan[0].locationId, before: path, after: path)
        precondition(next(rebound, proof, on: path) == all)
        var stopped = routes
        stopped.endAttempt()
        precondition(next(stopped, proof, on: path) == all)
        routes.beginAttempt()
        _ = routes.plan(plan, path: path)
        precondition(next(routes, proof, on: path) == all)
    }

    /// The memory of Automatic lives as long as the network it was made on.
    static func physicalNetwork() {
        var network = PhysicalNetwork()
        let office = ["192.168.1.1"]
        let home = ["192.168.0.254"]
        precondition(network.update(online: true, indices: [4], preferred: [4], gateways: office))
        precondition(!network.update(online: true, indices: [4], preferred: [4], gateways: office))
        // A VPN comes up, then goes: its path names no gateway of the network.
        precondition(!network.update(online: true, indices: [4], preferred: [], gateways: []))
        precondition(!network.update(online: true, indices: [4], preferred: [4], gateways: office))
        // Another Wi-Fi joined while the app was suspended, VPN down or up.
        precondition(network.update(online: true, indices: [4], preferred: [4], gateways: home))
        precondition(!network.update(online: true, indices: [4], preferred: [], gateways: []))
        precondition(network.update(online: true, indices: [4], preferred: [4], gateways: office))
        // Cellular alone, no network, and back.
        precondition(network.update(online: true, indices: [7], preferred: [7], gateways: []))
        precondition(network.update(online: false, indices: [], preferred: [], gateways: []))
        precondition(network.update(online: true, indices: [4], preferred: [4], gateways: office))
    }

    static func changed(_ stage: TunnelStage, field: String, to value: String) -> TunnelStage {
        var arguments = stage.connect.args?.objectValue ?? [:]
        arguments[field] = .string(value)
        let connect = TunnelRequest(
            method: stage.connect.method, args: .object(arguments), secret: stage.connect.secret)
        return TunnelStage(
            accountId: stage.accountId, deviceId: stage.deviceId, locationId: stage.locationId,
            locationName: stage.locationName, ipFamilies: stage.ipFamilies, owner: stage.owner,
            prepare: stage.prepare, connect: connect)
    }

    /// The key the API accepted for a new device outlives the change of device
    /// that follows. Any other one goes, with the mark of its release.
    static func replacedDevice(awg: String) throws {
        let key = StoreKeys.amneziaPrivateKey("account")
        let mark = StoreKeys.amneziaRelease("account")
        let other = try WireIdentity().publicKey
        let cases: [(String?, Bool)] = [(awg, true), (other, false), (nil, false)]
        let saved = try store.snapshot { $0 }
        for (enrolled, kept) in cases {
            var transaction = saved
            transaction.write(mark, "true")
            transaction.removeAmneziaKey("account", unlessEnrolled: enrolled)
            precondition((transaction.read(key) != nil) == kept)
            precondition((transaction.read(mark) != nil) == kept)
        }
        // The store never replaces a registered key: only an empty slot takes
        // an unreadable one.
        var damaged = saved
        damaged.remove(key)
        damaged.write(key, "damaged")
        precondition(damaged.read(key) == "damaged")
        damaged.removeAmneziaKey("account", unlessEnrolled: awg)
        precondition(damaged.read(key) == nil)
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
        try store.commit { $0.write(StoreKeys.amneziaRelease("account"), "true") }
        try invoke("clearAccountIdentity", ["account_id": "account", "expected_device_id": "device"])
        try store.snapshot {
            precondition($0.read(StoreKeys.amneziaRelease("account")) == nil)
            precondition($0.read(StoreKeys.amneziaPrivateKey("account")) == nil)
            precondition($0.read(StoreKeys.wireGuardPrivateKey("account")) == nil)
        }
    }
}
