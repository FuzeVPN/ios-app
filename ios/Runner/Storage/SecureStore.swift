import CryptoKit
import Foundation

/// One authenticated envelope for all slots. A grant rotation or device change is
/// visible in its entirety, including after process death or a cross-process read.
final class SecureStore {
    enum Scope: Hashable {
        case global
        case account(String)

        var name: String {
            switch self {
            case .global: return "global"
            case .account(let id): return SecureStore.accountScope(id)
            }
        }
    }

    struct Slot: Hashable {
        let scope: Scope
        let key: String

        fileprivate var name: String { "v1:\(scope.name):\(key)" }
    }

    struct Transaction {
        private var values: [String: String]
        private var invalid = false
        private(set) var changed = false
        private static let context = Data("com.fuzevpn.ios.store.v1".utf8)

        init() { values = [:] }

        init(opening data: Data, using key: SymmetricKey) throws {
            do {
                let sealed = try AES.GCM.SealedBox(combined: data)
                let raw = try AES.GCM.open(sealed, using: key, authenticating: Self.context)
                values = try JSONDecoder().decode([String: String].self, from: raw)
            } catch { throw BridgeError("secure_storage_corrupt") }
        }

        /// Recheck both the key and the envelope under the store lock. A
        /// readable store still gets only the usual, selective session purge.
        static func open(_ data: Data, resetCorruptStorage: Bool, readKey: () throws -> Data?)
            throws -> (transaction: Transaction, key: SymmetricKey?) {
            // A failed Keychain query (e.g. before first unlock) must never be
            // treated as a successful query for a missing or malformed key.
            let bytes = try readKey()
            let key: SymmetricKey? = bytes.flatMap { $0.count == 32 ? SymmetricKey(data: $0) : nil }
            do {
                guard let key else { throw BridgeError("secure_storage_corrupt") }
                return (try Transaction(opening: data, using: key), key)
            } catch let error as BridgeError where resetCorruptStorage && error.code == "secure_storage_corrupt" {
                var fresh = Transaction()
                fresh.changed = true // Commit an empty envelope even if no slots are removed.
                return (fresh, key)
            }
        }

        func sealed(using key: SymmetricKey) throws -> Data {
            let failure = BridgeError("secure_storage_write_failed")
            guard !invalid else { throw failure }
            do {
                let raw = try JSONEncoder().encode(values)
                let sealed = try AES.GCM.seal(raw, using: key, authenticating: Self.context)
                guard let data = sealed.combined else { throw failure }
                return data
            } catch { throw failure }
        }

        func read(_ slot: Slot) -> String? { values[slot.name] }

        mutating func write(_ slot: Slot, _ value: String) {
            let record = slot.name
            if let stored = values[record] {
                if stored.utf8.elementsEqual(value.utf8) { return }
                // A concurrent enrolment must never silently replace a registered key.
                if slot.key == StoreKeys.amneziaKey {
                    invalid = true
                    changed = true
                    return
                }
            }
            guard value.utf16.count <= 256 * 1024, SecureStore.validIdentifier(slot.key, limit: 256) else {
                invalid = true
                changed = true
                return
            }
            values[record] = value
            changed = true
        }

        mutating func remove(_ slot: Slot) {
            if values.removeValue(forKey: slot.name) != nil { changed = true }
        }

        func accountScopes() -> [String] {
            let scopes = values.keys.compactMap { record -> String? in
                let parts = record.split(separator: ":", maxSplits: 2)
                guard parts.count == 3, parts[1].hasPrefix("account_") else { return nil }
                return String(parts[1])
            }
            return Set(scopes).sorted()
        }

        mutating func removeEverywhere(key: String) {
            removeMatching { $0.hasSuffix(":" + key) }
        }

        mutating func removeAccountKeys(_ accountId: String, prefix: String) {
            let qualified = "v1:\(SecureStore.accountScope(accountId)):\(prefix)"
            removeMatching { $0.hasPrefix(qualified) }
        }

        mutating func removeGlobalKeys(prefix: String) {
            removeMatching { $0.hasPrefix("v1:global:" + prefix) }
        }

        private mutating func removeMatching(_ matches: (String) -> Bool) {
            for record in values.keys.filter(matches) {
                values.removeValue(forKey: record)
                changed = true
            }
        }
    }

    enum WritingKey {
        case reuse(SymmetricKey)
        case add
        case replace
    }

    /// Decide how a commit without an opened key obtains one. Beside a sealed
    /// file, only a confirmed reset replaces a malformed key. Without a file
    /// that key protects no data, and keeping it would refuse every write.
    static func chooseWritingKey(existing: Data?, sealedFileExists: Bool, resetConfirmed: Bool) throws -> WritingKey {
        guard let existing else { return .add }
        if existing.count == 32 {
            // A previously missing key reappeared. Let a retry open the old
            // file with it before considering any replacement.
            guard !resetConfirmed else { throw BridgeError("secure_storage_read_failed") }
            return .reuse(SymmetricKey(data: existing))
        }
        guard resetConfirmed || !sealedFileExists else { throw BridgeError("secure_storage_corrupt") }
        return .replace
    }

    static func accountScope(_ accountId: String) -> String {
        let digest = SHA256.hash(data: Data(accountId.utf8))
        return "account_" + digest.prefix(24).map { String(format: "%02x", $0) }.joined()
    }

    static func validIdentifier(_ value: String, limit: Int = 160) -> Bool {
        guard !value.isEmpty, value.utf8.count <= limit else { return false }
        return value.utf8.allSatisfy {
            switch $0 {
            case 45, 46, 48...57, 65...90, 95, 97...122: return true
            default: return false
            }
        }
    }
}
