import CryptoKit
import Foundation

/// Run with bash tools/tests/storage.sh. Exercises production transaction code
/// entirely in memory, without a provisioning profile or Keychain entitlement.
@main
struct StorageTests {
    typealias Transaction = SecureStore.Transaction

    static func main() throws {
        try roundTrip()
        try purge()
        try corruptStoreRecovery()
        try writingKeyChoice()
        startupPreferences()
        try policies()
        print("Storage checks passed")
    }

    private static func expect(_ code: String, _ body: () throws -> Void) throws {
        do {
            try body()
            preconditionFailure("Expected error \(code)")
        } catch let error as BridgeError {
            precondition(error.code == code)
        }
    }

    private static func roundTrip() throws {
        let key = SymmetricKey(size: .bits256)
        let account = "abc"
        let scope = "account_ba7816bf8f01cfea414140de5dae2223b00361a396177a9c"
        let slot = StoreKeys.accountSession(account)
        let payload = #"{"access_token":"sample/only","expires_at":"2030-01-01T00:00:00.123456Z"}"#
        var transaction = Transaction()
        transaction.write(slot, payload)
        transaction.write(StoreKeys.activeUser, account)
        precondition(transaction.accountScopes() == [scope])
        let sealed = try transaction.sealed(using: key)
        let second = try transaction.sealed(using: key)
        precondition(sealed != second)
        precondition(sealed.range(of: Data(payload.utf8)) == nil)
        let loaded = try Transaction(opening: sealed, using: key)
        precondition(!loaded.changed)
        precondition(loaded.read(slot) == payload)
        precondition(loaded.read(StoreKeys.accountSession("other")) == nil)
        try loaded.requireSession(account)
        try expect("session_operation_cancelled") { try loaded.requireSession("other") }

        var damaged = sealed
        damaged[damaged.count - 1] ^= 1
        try expect("secure_storage_corrupt") { _ = try Transaction(opening: damaged, using: key) }
        try expect("secure_storage_corrupt") { _ = try Transaction(opening: Data(), using: key) }
        try expect("secure_storage_corrupt") {
            _ = try Transaction(opening: sealed, using: SymmetricKey(size: .bits256))
        }

        var oversized = loaded
        oversized.write(slot, String(repeating: "a", count: 256 * 1024 + 1))
        try expect("secure_storage_write_failed") { _ = try oversized.sealed(using: key) }
        var duplicate = loaded
        duplicate.write(StoreKeys.amneziaPrivateKey(account), "first")
        duplicate.write(StoreKeys.amneziaPrivateKey(account), "second")
        try expect("secure_storage_write_failed") { _ = try duplicate.sealed(using: key) }
    }

    private static func purge() throws {
        var transaction = Transaction()
        let retained = [
            StoreKeys.currentDevice("one"), StoreKeys.amneziaPrivateKey("two"), StoreKeys.wireGuardPrivateKey("one"),
            StoreKeys.guestCredential, StoreKeys.pendingGuestCredential, StoreKeys.guestAutoResume,
            StoreKeys.guestOnboardingCompleted("one"), StoreKeys.sessionLogoutPending, StoreKeys.themeMode,
            StoreKeys.googlePendingAuthentication, StoreKeys.locationMigration("one", deviceId: "phone"),
            StoreKeys.amneziaRelease("two"),
        ]
        let erased = [
            StoreKeys.applePendingAuthentication,
            StoreKeys.activeUser, StoreKeys.pendingSession, StoreKeys.accountSession("one"),
            StoreKeys.accountSessionRefresh("two"), StoreKeys.accountSessionRenewalPending("two"),
            StoreKeys.verificationNeeded("two"), StoreKeys.global(StoreKeys.legacyVerificationPrefix + "one"),
            StoreKeys.preparedProfile("one", amnezia: false), StoreKeys.preparedProfile("two", amnezia: true),
            StoreKeys.stealthEntries("two"), StoreKeys.automaticDiagnostics, StoreKeys.activeTunnel,
            StoreKeys.systemVpnResume, StoreKeys.quickTileProfile, StoreKeys.pendingTunnel,
        ]
        for slot in retained + erased { transaction.write(slot, "fixture") }
        var changed = transaction
        changed.clearDeviceProfiles("one")
        precondition(changed.read(StoreKeys.preparedProfile("one", amnezia: false)) == nil)
        precondition(changed.read(StoreKeys.preparedProfile("two", amnezia: true)) != nil)
        // The mark of a release lives and goes with the key it is about.
        changed.removeAmneziaKey("one")
        precondition(changed.read(StoreKeys.amneziaPrivateKey("two")) != nil)
        precondition(changed.read(StoreKeys.amneziaRelease("two")) != nil)
        changed.removeAmneziaKey("two")
        precondition(changed.read(StoreKeys.amneziaPrivateKey("two")) == nil)
        precondition(changed.read(StoreKeys.amneziaRelease("two")) == nil)

        var voluntary = transaction
        voluntary.clearSessionMaterial(guestCleanup: .disableAutoResume)
        precondition(voluntary.read(StoreKeys.guestCredential) == "fixture")
        precondition(voluntary.read(StoreKeys.pendingGuestCredential) == "fixture")
        precondition(voluntary.read(StoreKeys.guestAutoResume) == nil)
        for slot in erased { precondition(voluntary.read(slot) == nil) }

        var deleted = transaction
        deleted.clearSessionMaterial(guestCleanup: .deleteCredentials)
        let guest = [StoreKeys.guestCredential, StoreKeys.pendingGuestCredential, StoreKeys.guestAutoResume]
        for slot in erased + guest { precondition(deleted.read(slot) == nil) }
        for slot in retained where !guest.contains(slot) { precondition(deleted.read(slot) == "fixture") }

        // A deleted account, registered or guest, loses its
        // whole scope in the session purge; another account keeps its own.
        var scopes = Transaction()
        let deletedResidue = [
            StoreKeys.currentDevice("gone"), StoreKeys.wireGuardPrivateKey("gone"),
            StoreKeys.amneziaPrivateKey("gone"), StoreKeys.guestOnboardingCompleted("gone"),
            StoreKeys.amneziaRelease("gone"),
            StoreKeys.locationMigration("gone", deviceId: "phone"),
            StoreKeys.locationMigration("gone", deviceId: "older"),
        ]
        let otherAccount = [
            StoreKeys.currentDevice("other"), StoreKeys.guestOnboardingCompleted("other"),
            StoreKeys.locationMigration("other", deviceId: "phone"),
        ]
        for slot in deletedResidue + otherAccount { scopes.write(slot, "fixture") }
        scopes.write(StoreKeys.accountSession("gone"), "fixture")
        scopes.write(StoreKeys.activeUser, "gone")
        let gone = SecureStore.accountScope("gone")
        let other = SecureStore.accountScope("other")
        precondition(scopes.accountScopes() == [gone, other].sorted())

        // A sign-out or an expiry keeps the scope of the account it ends.
        for cleanup in [GuestSessionCleanup.preserve, .disableAutoResume] {
            var ordinary = scopes
            precondition(ordinary.clearSessionMaterial(guestCleanup: cleanup) == "gone")
            precondition(ordinary.read(StoreKeys.activeUser) == nil)
            precondition(ordinary.read(StoreKeys.accountSession("gone")) == nil)
            precondition(ordinary.accountScopes() == [gone, other].sorted())
            for slot in deletedResidue + otherAccount { precondition(ordinary.read(slot) == "fixture") }
        }

        // A registered account ends with a voluntary cause and its deletion,
        // a guest with its own deletion: both purge the scope.
        for cleanup in [GuestSessionCleanup.disableAutoResume, .deleteCredentials] {
            var deletedAccount = scopes
            deletedAccount.write(StoreKeys.guestCredential, "fixture")
            let endedHere = deletedAccount.clearSessionMaterial(guestCleanup: cleanup, purgeAccountScope: true)
            precondition(endedHere == "gone")
            precondition(deletedAccount.accountScopes() == [other])
            for slot in deletedResidue { precondition(deletedAccount.read(slot) == nil) }
            for slot in otherAccount { precondition(deletedAccount.read(slot) == "fixture") }
            precondition(deletedAccount.read(StoreKeys.activeUser) == nil)
            // Only a guest deletion also removes the global guest credentials.
            let guestKept = deletedAccount.read(StoreKeys.guestCredential) == "fixture"
            precondition(guestKept == (cleanup != .deleteCredentials))
        }
        // Before its tunnel is confirmed stopped, a deleted guest loses only
        // its credentials: the scope waits for the retry of that end.
        var unstopped = scopes
        unstopped.clearSessionMaterial(guestCleanup: .deleteCredentials)
        precondition(unstopped.accountScopes() == [gone, other].sorted())

        // A deletion joining an end whose purge already erased the pointer
        // still reaches the account that purge recorded, and only that one.
        var joined = scopes
        let ended = joined.clearSessionMaterial(guestCleanup: .disableAutoResume)
        var unnamed = joined
        unnamed.clearSessionMaterial(guestCleanup: .disableAutoResume, purgeAccountScope: true)
        precondition(unnamed.accountScopes() == [gone, other].sorted())
        joined.clearSessionMaterial(guestCleanup: .disableAutoResume, purgeAccountScope: true, endedAccount: ended)
        precondition(joined.accountScopes() == [other])
        // The pointer, when present, names the account: never a stale record.
        var current = scopes
        current.clearSessionMaterial(purgeAccountScope: true, endedAccount: "other")
        precondition(current.accountScopes() == [other])

        transaction.clearSessionMaterial()
        for slot in retained { precondition(transaction.read(slot) == "fixture") }
        for slot in erased { precondition(transaction.read(slot) == nil) }
    }

    private static func corruptStoreRecovery() throws {
        let key = SymmetricKey(size: .bits256)
        let bytes = key.withUnsafeBytes { Data($0) }
        var stored = Transaction()
        stored.write(StoreKeys.activeUser, "one")
        stored.write(StoreKeys.guestCredential, "keep")
        let sealed = try stored.sealed(using: key)
        let truncated = Data(sealed.prefix(8))

        let failures: [(Data, Data?)] = [(truncated, bytes), (sealed, nil), (sealed, Data([1]))]
        for (envelope, keyData) in failures {
            try expect("secure_storage_corrupt") {
                _ = try Transaction.open(envelope, resetCorruptStorage: false) { keyData }
            }
            let reset = try Transaction.open(envelope, resetCorruptStorage: true) { keyData }
            precondition(reset.transaction.changed)
            let writingKey = reset.key ?? SymmetricKey(size: .bits256)
            let replacement = try reset.transaction.sealed(using: writingKey)
            let reopened = try Transaction(opening: replacement, using: writingKey)
            precondition(reopened.read(StoreKeys.activeUser) == nil)
            precondition(reopened.read(StoreKeys.guestCredential) == nil)
        }

        // Even after consent, a temporarily unavailable key forbids replacement.
        try expect("secure_storage_read_failed") {
            _ = try Transaction.open(sealed, resetCorruptStorage: true) {
                throw BridgeError("secure_storage_read_failed")
            }
        }
        // If the original is readable again, only the session is purged.
        var recovered = try Transaction.open(sealed, resetCorruptStorage: true) { bytes }
        precondition(!recovered.transaction.changed)
        recovered.transaction.clearSessionMaterial()
        precondition(recovered.transaction.read(StoreKeys.activeUser) == nil)
        precondition(recovered.transaction.read(StoreKeys.guestCredential) == "keep")
    }

    private static func writingKeyChoice() throws {
        let bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        func choose(_ existing: Data?, sealed: Bool, reset: Bool) throws -> SecureStore.WritingKey {
            try SecureStore.chooseWritingKey(existing: existing, sealedFileExists: sealed, resetConfirmed: reset)
        }
        for sealed in [false, true] {
            let missing = try choose(nil, sealed: sealed, reset: false)
            guard case .add = missing else { preconditionFailure("A missing key was not added") }
        }
        // A reinstall removes the file but keeps the Keychain item: a malformed
        // key then protects nothing and is replaced without a reset.
        let orphan = try choose(Data([1]), sealed: false, reset: false)
        guard case .replace = orphan else { preconditionFailure("Kept a malformed key without a file") }
        // Beside a sealed file, only a confirmed reset replaces it.
        try expect("secure_storage_corrupt") { _ = try choose(Data([1]), sealed: true, reset: false) }
        let confirmed = try choose(Data([1]), sealed: true, reset: true)
        guard case .replace = confirmed else { preconditionFailure("A confirmed reset kept a malformed key") }
        let reused = try choose(bytes, sealed: false, reset: false)
        guard case let .reuse(key) = reused, key.withUnsafeBytes({ Data($0) }) == bytes else {
            preconditionFailure("A valid key was not reused")
        }
        try expect("secure_storage_read_failed") { _ = try choose(bytes, sealed: true, reset: true) }
    }

    private static func startupPreferences() {
        var snapshot = Transaction()
        let empty = StoragePolicies.startupPreferences(snapshot)
        precondition(empty.count == 4 && empty.values.allSatisfy { $0 is NSNull })
        snapshot.write(StoreKeys.activeUser, "unrelated")
        snapshot.write(StoreKeys.guestCredential, "unrelated")
        snapshot.write(StoreKeys.automaticDiagnostics, "unrelated")
        snapshot.write(StoreKeys.themeMode, "dark")
        snapshot.write(StoreKeys.locale, "zh_HK")
        snapshot.write(StoreKeys.selectedProtocol, "openvpn")
        snapshot.write(StoreKeys.selectedLocation, "paris-01")
        let values = StoragePolicies.startupPreferences(snapshot)
        precondition(values.count == 4)
        precondition(values["theme"] as? String == "dark")
        precondition(values["locale"] as? String == "zh-Hant")
        precondition(values["protocol"] as? String == "openvpn")
        precondition(values["location"] as? String == "paris-01")
        snapshot.write(StoreKeys.locale, "pa-Arab")
        precondition(StoragePolicies.startupPreferences(snapshot)["locale"] is NSNull)
    }

    private static func policies() throws {
        let credential = String(repeating: "A", count: 43)
        precondition(StoragePolicies.validCredential(credential))
        precondition(!StoragePolicies.validCredential(String(credential.dropLast()) + "B"))
        precondition(!StoragePolicies.validCredential(credential + "="))
        precondition(StoragePolicies.canonicalLocale("zh_HK") == "zh-Hant")
        precondition(StoragePolicies.canonicalLocale("zh-Hans-TW") == "zh-Hans")
        precondition(StoragePolicies.canonicalLocale("pa-Arab") == nil)
        precondition(StoragePolicies.canonicalLocale("no-NO") == "nb")
        let favorites = try StoragePolicies.encodeFavorites(["FR", "DE", "FR"])
        let restored = try StoragePolicies.readFavorites(favorites)
        precondition(restored == ["DE", "FR"])
        try expect("secure_storage_corrupt") { _ = try StoragePolicies.boolean("yes") }
        try expect("secure_storage_corrupt") { _ = try StoragePolicies.readFavorites("[1]") }
        try expect("invalid_arguments") {
            _ = try StoragePolicies.encodeFavorites(Array(repeating: "FR", count: 501))
        }
        let invalid = BridgeCall(method: "test", arguments: ["account_id": "account/id"])
        try expect("invalid_account_id") { _ = try StoragePolicies.checkedAccount(invalid) }
    }
}
