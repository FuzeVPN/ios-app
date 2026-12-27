import Foundation

/// The first POST may have succeeded before we learned the device ID.
/// Only this account's enrolment key can recover its intended location.
private struct WireRegistration: Codable {
    let fingerprint: String
    let locationId: String
    let name: String
    let city: String
    let country: String

    var valid: Bool {
        WireValue.identifier(locationId) && WireValue.displayName(name) &&
            WireValue.displayName(city) && WireValue.matches(country, "[A-Z]{2}")
    }
}

/// A cache record never contains an identity's private key. The fingerprint
/// binds an API response to the exact enrolment key, including after rotation.
private struct WireSelection {
    let profile: WireProfile
    let identity: WireIdentity
    var transport: WireTransport = .direct

    func encode(proven: Bool) throws -> String {
        var record: [String: JSONValue] = [
            "version": .int(1),
            "identity_fingerprint": .string(WireValue.digest(identity.publicKey)),
            "profile": .object(profile.fields)
        ]
        if proven { record["transport"] = .string(transport.rawValue) }
        return String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
    }
}

private extension SecureStore.Transaction {
    func requireDevice(_ account: String, _ device: String?) throws {
        try requireSession(account)
        guard read(StoreKeys.currentDevice(account)) == device else { throw BridgeError.cancelled }
    }

    func identity(_ account: String, amnezia: Bool) throws -> WireIdentity {
        try WireIdentity(reading: read(WireIdentity.slot(account, amnezia: amnezia)))
    }

    func newIdentity(_ account: String, amnezia: Bool) throws -> WireIdentity {
        let identity = try WireIdentity()
        let otherSlot = WireIdentity.slot(account, amnezia: !amnezia)
        if let stored = read(otherSlot),
           let other = try? WireIdentity(reading: stored),
           other.publicKey == identity.publicKey {
            throw BridgeError("key_generation_failed")
        }
        return identity
    }

    mutating func entries(_ account: String) -> WireStealthEntries? {
        let slot = StoreKeys.stealthEntries(account)
        guard let sealed = read(slot) else { return nil }
        guard let entries = try? WireStealthEntries(stored: sealed) else {
            remove(slot)
            return nil
        }
        return entries
    }

    mutating func cached(_ account: String, device: String, location: String?,
                         amnezia: Bool, proven: Bool = false) -> WireSelection? {
        let slot = proven ? StoreKeys.quickTileProfile : StoreKeys.preparedProfile(account, amnezia: amnezia)
        guard let sealed = read(slot) else { return nil }
        guard sealed.utf8.count <= 16_384,
              let record = try? JSONDecoder().decode([String: JSONValue].self, from: Data(sealed.utf8)),
              record.count == (proven ? 4 : 3), record["version"] == .int(1),
              let fields = record["profile"]?.objectValue,
              let profile = try? WireProfile(fields, amnezia: proven ? fields["protocol"] != nil : amnezia),
              let fingerprint = record["identity_fingerprint"]?.stringValue,
              !proven || WireTransport(rawValue: record["transport"]?.stringValue ?? "") != nil else {
            remove(slot)
            return nil
        }
        guard profile.accountId == account, profile.deviceId == device, profile.amnezia == amnezia,
              location == nil || location == profile.locationId else { return nil }
        guard let key = try? identity(account, amnezia: amnezia), WireValue.digest(key.publicKey) == fingerprint else {
            remove(slot)
            return nil
        }
        return WireSelection(profile: profile, identity: key)
    }

    mutating func prepared(_ account: String, device: String, location: String?,
                           preference: String) throws -> WireSelection? {
        switch preference {
        case "automatic", "wireguard", "stealth":
            if var result = cached(account, device: device, location: location, amnezia: false) {
                if preference == "automatic" { result.transport = .auto }
                if preference == "stealth" { result.transport = .stealth }
                return result
            }
            guard preference == "automatic" else { return nil }
            return cached(account, device: device, location: location, amnezia: true)
        case "amneziawg":
            return cached(account, device: device, location: location, amnezia: true)
        default:
            throw BridgeError.invalidArguments
        }
    }

    /// Erase only the connection proof bound to the identity being retired.
    mutating func removeProof(_ account: String, amnezia: Bool) {
        guard let sealed = read(StoreKeys.quickTileProfile) else { return }
        guard let record = try? JSONDecoder().decode(JSONValue.self, from: Data(sealed.utf8)),
              let fields = record["profile"]?.objectValue else {
            remove(StoreKeys.quickTileProfile)
            return
        }
        if fields["account_id"]?.stringValue == account && (fields["protocol"] != nil) == amnezia {
            remove(StoreKeys.quickTileProfile)
        }
    }
}

extension SecureStore.Transaction {
    /// A replaced device takes its AmneziaWG key with it. The key the API just
    /// accepted for the new device, `enrolled`, must outlive that change.
    mutating func removeAmneziaKey(_ account: String, unlessEnrolled enrolled: String?) {
        if let enrolled, let stored = read(StoreKeys.amneziaPrivateKey(account)),
           let identity = try? WireIdentity(reading: stored), identity.publicKey == enrolled {
            return
        }
        removeAmneziaKey(account)
    }
}

/// TunnelModule serializes all handlers with connect, confirmed stop and
/// revocation. No Flutter async callback or network call runs inside a commit.
final class WireProfiles: VpnMethodModule {
    private let store: SecureStore
    private let session: SessionAccess

    private let engineVersion: String?

    init(store: SecureStore, session: SessionAccess,
         engineVersion: String? = Bundle.main.object(forInfoDictionaryKey: "FuzeStealthEngineVersion") as? String) {
        self.store = store
        self.session = session
        self.engineVersion = engineVersion.flatMap {
            WireValue.matches($0, #"[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}"#) ? $0 : nil
        }
    }

    var methods: [String: VpnMethodHandler] {
        [
            "getOrCreateWireGuardPublicKey": handle,
            "readWireGuardRegistration": handle,
            "rememberWireGuardRegistration": handle,
            "getOrCreateAmneziaPublicKey": handle,
            "renewRevokedWireGuardKey": handle,
            "clearAmneziaIdentity": handle,
            "clearAccountIdentity": handle,
            "cacheWireGuardProfile": handle,
            "cacheAmneziaProfile": handle,
            "hasCachedProfile": handle,
            "discardPreparedProfile": handle,
            "readPreparedTarget": handle,
            "stealthEngine": handle,
            "storageImportStealthEntries": handle,
            "stealthStatus": handle,
            "storageClearStealthEntries": handle
        ]
    }

    private func handle(_ call: BridgeCall, _ reply: BridgeReply) {
        do {
            if call.method == "stealthEngine" {
                guard let version = engineVersion else { throw BridgeError.operationFailed }
                reply.success(["available": true, "version": version] as [String: Any])
                return
            }
            let ticket = session.lifecycle.ticket()
            if call.method == "storageClearStealthEntries" {
                let account = try call.accountId()
                try session.lifecycle.mutate(ticket) {
                    try self.store.remove(StoreKeys.stealthEntries(account))
                }
                reply.success(nil)
                return
            }
            var answer: Any?
            try session.lifecycle.current(ticket) {
                try self.store.commit { transaction in
                    answer = try self.perform(call, in: &transaction)
                }
                if call.method == "readPreparedTarget", let target = answer as? [String: String],
                   let account = target["account_id"], let device = target["device_id"] {
                    try self.session.requireCurrent(accountId: account, deviceId: device)
                }
            }
            reply.success(answer)
        } catch { reply.failure(error) }
    }

    private func perform(_ call: BridgeCall, in transaction: inout SecureStore.Transaction) throws -> Any? {
        if call.method == "readPreparedTarget" {
            return try target(call, in: &transaction)
        }
        let account = try call.accountId()
        try transaction.requireSession(account)
        switch call.method {
        case "readWireGuardRegistration":
            let slot = StoreKeys.wireGuardRegistration(account)
            guard let raw = transaction.read(slot) else { return nil }
            guard let record = try? JSONDecoder().decode(WireRegistration.self, from: Data(raw.utf8)),
                  record.valid else { throw BridgeError("secure_storage_corrupt") }
            guard transaction.read(StoreKeys.currentDevice(account)) == nil,
                  let stored = transaction.read(StoreKeys.wireGuardPrivateKey(account)),
                  try WireValue.digest(WireIdentity(reading: stored).publicKey) == record.fingerprint else {
                transaction.remove(slot)
                return nil
            }
            return ["location_id": record.locationId, "location_name": record.name,
                    "city": record.city, "country_code": record.country]

        case "rememberWireGuardRegistration":
            try transaction.requireDevice(account, nil)
            let key = try call.string("public_key")
            guard try transaction.identity(account, amnezia: false).publicKey == key else {
                throw BridgeError.cancelled
            }
            let record = try WireRegistration(
                fingerprint: WireValue.digest(key), locationId: locationId(call),
                name: call.string("location_name"), city: call.string("city"), country: call.string("country_code")
            )
            guard record.valid else { throw BridgeError.invalidArguments }
            let encoded = try JSONEncoder().encode(record)
            transaction.write(StoreKeys.wireGuardRegistration(account), String(decoding: encoded, as: UTF8.self))

        case "getOrCreateWireGuardPublicKey", "getOrCreateAmneziaPublicKey":
            let amnezia = call.method == "getOrCreateAmneziaPublicKey"
            let slot = WireIdentity.slot(account, amnezia: amnezia)
            if let value = transaction.read(slot) {
                return try WireIdentity(reading: value).publicKey
            }
            let key = try transaction.newIdentity(account, amnezia: amnezia)
            transaction.write(slot, key.encoded)
            return key.publicKey

        case "renewRevokedWireGuardKey":
            let old = try call.string("public_key")
            guard WireValue.key(old) != nil else { throw BridgeError.invalidArguments }
            try transaction.requireDevice(account, call.deviceId())
            guard try transaction.identity(account, amnezia: false).publicKey == old else {
                throw BridgeError.cancelled
            }
            let replacement = try transaction.newIdentity(account, amnezia: false)
            guard old != replacement.publicKey else { throw BridgeError("key_generation_failed") }
            transaction.removeProof(account, amnezia: false)
            transaction.remove(StoreKeys.wireGuardRegistration(account))
            transaction.remove(StoreKeys.preparedProfile(account, amnezia: false))
            transaction.remove(StoreKeys.stealthEntries(account))
            transaction.write(StoreKeys.wireGuardPrivateKey(account), replacement.encoded)
            return replacement.publicKey

        case "clearAmneziaIdentity", "clearAccountIdentity":
            try transaction.requireDevice(account, expectedDevice(call))
            transaction.removeAmneziaKey(account)
            if call.method == "clearAccountIdentity" {
                transaction.clearDeviceProfiles(account)
                transaction.remove(StoreKeys.wireGuardRegistration(account))
                transaction.remove(StoreKeys.wireGuardPrivateKey(account))
                try OpenVpnProfiles.clearAccountIdentity(accountId: account, transaction: &transaction)
            } else {
                transaction.removeProof(account, amnezia: true)
                transaction.remove(StoreKeys.preparedProfile(account, amnezia: true))
            }

        case "cacheWireGuardProfile", "cacheAmneziaProfile":
            let amnezia = call.method == "cacheAmneziaProfile"
            let profile = try WireProfile(call: call, amnezia: amnezia)
            let publicKey = try call.string("public_key")
            guard WireValue.key(publicKey) != nil else { throw BridgeError.invalidArguments }
            try transaction.requireDevice(account, profile.deviceId)
            let key = try transaction.identity(account, amnezia: amnezia)
            guard publicKey == key.publicKey else { throw BridgeError.cancelled }
            let selection = WireSelection(profile: profile, identity: key)
            transaction.write(StoreKeys.preparedProfile(account, amnezia: amnezia), try selection.encode(proven: false))

        case "hasCachedProfile", "discardPreparedProfile":
            let device = try call.deviceId()
            let location = try locationId(call)
            let amnezia = try call.bool("amnezia")
            if call.method == "hasCachedProfile", transaction.read(StoreKeys.currentDevice(account)) != device {
                return false
            }
            try transaction.requireDevice(account, device)
            let found = transaction.cached(account, device: device, location: location, amnezia: amnezia) != nil
            if call.method == "hasCachedProfile" { return found }
            if found { transaction.remove(StoreKeys.preparedProfile(account, amnezia: amnezia)) }
            if !amnezia, let entries = transaction.entries(account),
               entries.deviceId == device, entries.locationId == location {
                transaction.remove(StoreKeys.stealthEntries(account))
            }

        case "storageImportStealthEntries":
            try transaction.requireDevice(account, call.deviceId())
            let entries = try WireStealthEntries(call: call)
            transaction.write(StoreKeys.stealthEntries(account), try entries.encode())
            return entries.summary

        case "stealthStatus":
            let device = try call.deviceId()
            guard transaction.read(StoreKeys.currentDevice(account)) == device,
                  let entries = transaction.entries(account), entries.deviceId == device else { return nil }
            return entries.status

        default:
            throw BridgeError.invalidArguments
        }
        return nil
    }

    private func locationId(_ call: BridgeCall) throws -> String {
        let location = try call.string("location_id")
        guard WireValue.identifier(location) else { throw BridgeError.invalidArguments }
        return location
    }

    private func expectedDevice(_ call: BridgeCall) throws -> String? {
        let field = call.method == "clearAmneziaIdentity" ? "device_id" : "expected_device_id"
        guard call.has(field) else { throw BridgeError.invalidArguments }
        let expected = try call.optionalString(field)
        if let expected, !SecureStore.validIdentifier(expected) { throw BridgeError.invalidArguments }
        return expected
    }

    /// Checked both before stopping the engine and again when deleting keys.
    func validateClear(_ call: BridgeCall) throws {
        let account = try call.accountId()
        let expected = try expectedDevice(call)
        try store.snapshot { try $0.requireDevice(account, expected) }
    }

    private func target(_ call: BridgeCall, in transaction: inout SecureStore.Transaction) throws -> [String: String]? {
        guard let account = transaction.read(StoreKeys.activeUser),
              let device = transaction.read(StoreKeys.currentDevice(account)) else { return nil }
        try transaction.requireSession(account)
        guard transaction.read(StoreKeys.locationMigration(account, deviceId: device)) == nil else { return nil }
        let location = call.has("location_id") ? try locationId(call) : nil
        guard let selected = try transaction.prepared(
            account, device: device, location: location, preference: call.string("preference")
        ) else { return nil }
        let profile = selected.profile
        if selected.transport == .stealth {
            guard engineVersion != nil, transaction.entries(account)?.usable(for: profile) == true else { return nil }
        }
        return [
            "account_id": account, "device_id": device,
            "location_id": profile.locationId, "location_name": profile.locationName
        ]
    }

    private func primary(_ call: BridgeCall, in transaction: inout SecureStore.Transaction) throws -> WireSelection {
        let account = try call.accountId()
        let device = try call.deviceId()
        let location = try locationId(call)
        try transaction.requireDevice(account, device)
        switch call.method {
        case "connectWireGuard", "connectAmneziaWg":
            let amnezia = call.method == "connectAmneziaWg"
            let profile = try WireProfile(call: call, amnezia: amnezia)
            let key = try transaction.identity(account, amnezia: amnezia)
            return WireSelection(profile: profile, identity: key, transport: try WireTransport(call: call))
        case "connectPreparedProfile":
            guard let selection = try transaction.prepared(
                account, device: device, location: location, preference: call.string("preference")
            ) else { throw BridgeError("cached_profile_unavailable") }
            return selection
        case "connectCachedWireGuard":
            let transport = try WireTransport(call: call)
            guard var selection = transaction.cached(
                account, device: device, location: location, amnezia: false, proven: true
            ) else { throw BridgeError("cached_profile_unavailable") }
            selection.transport = transport
            return selection
        default:
            throw BridgeError.invalidArguments
        }
    }

    /// A start requires unexpired entries. For a tunnel already proven by
    /// the provider, still compare the entire saved stage, including its
    /// original expiry and identity, even after a suspension of Runner.
    private func plan(_ selection: WireSelection, ipv6: Bool, startingAt: Date?,
                      in transaction: inout SecureStore.Transaction) throws -> [TunnelStage] {
        let profile = selection.profile
        var stages: [TunnelStage] = []
        if selection.transport != .stealth {
            stages.append(profile.stage(identity: selection.identity))
        }
        if selection.transport == .auto, let alternate = transaction.cached(
            profile.accountId, device: profile.deviceId, location: profile.locationId, amnezia: true
        ), alternate.profile.endpoint.dropLast(6) == profile.endpoint.dropLast(6) {
            stages.append(alternate.profile.stage(identity: alternate.identity))
        }
        if selection.transport != .direct {
            guard engineVersion != nil else {
                if stages.isEmpty { throw BridgeError("stealth_engine_unavailable") }
                return stages
            }
            if let entries = transaction.entries(profile.accountId), entries.matches(profile),
               startingAt.map({ $0 < entries.validUntil }) ?? true {
                // The provider outlives the app and can recover over a new
                // path. It checks expiry and IPv6 availability on each retry.
                let recovery: [String: JSONValue] = [
                    "stealthCandidates": .array(entries.candidates(ipv6: true)),
                    "stealthValidUntil": .int(Int64(entries.validUntil.timeIntervalSince1970) * 1_000),
                    "stealthAutomatic": .bool(selection.transport == .auto)
                ]
                for candidate in entries.candidates(ipv6: ipv6) {
                    stages.append(profile.stage(identity: selection.identity, stealth: candidate, recovery: recovery))
                }
            }
        }
        guard !stages.isEmpty else { throw BridgeError("stealth_entries_unavailable") }
        return stages
    }

    func stages(for call: BridgeCall, ipv6: Bool = false, at now: Date = Date()) throws -> [TunnelStage] {
        var result: [TunnelStage] = []
        let ticket = session.lifecycle.ticket()
        try session.requireCurrent(accountId: call.accountId(), deviceId: call.deviceId())
        try session.lifecycle.current(ticket) {
            try self.store.commit { transaction in
                let selected = try self.primary(call, in: &transaction)
                result = try self.plan(selected, ipv6: ipv6, startingAt: now, in: &transaction)
            }
        }
        return result
    }

    /// A successful RPC is a connection proof. Save the original selection,
    /// even if a different stage won. Never preserve a stale provider response.
    func didConnect(_ stage: TunnelStage, call: BridgeCall) throws {
        let ticket = session.lifecycle.ticket()
        try session.lifecycle.current(ticket) {
            try self.store.commit { transaction in
                let selected = try self.primary(call, in: &transaction)
                let current = try self.plan(selected, ipv6: true, startingAt: nil, in: &transaction)
                guard current.contains(where: {
                    $0.owner == stage.owner && $0.connect.args == stage.connect.args &&
                        $0.connect.secret == stage.connect.secret
                }) else { throw BridgeError.cancelled }
                transaction.write(StoreKeys.quickTileProfile, try selected.encode(proven: true))
            }
        }
    }
}
