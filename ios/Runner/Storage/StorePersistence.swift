import CryptoKit
import Darwin
import Foundation
import Security

extension SecureStore {
    func read(_ slot: Slot) throws -> String? {
        try snapshot { $0.read(slot) }
    }

    func write(_ slot: Slot, _ value: String) throws {
        try commit { $0.write(slot, value) }
    }

    func remove(_ slot: Slot) throws {
        try commit { $0.remove(slot) }
    }

    func clearSessionMaterial(disableGuestAutoResume: Bool) throws {
        try commit {
            $0.clearSessionMaterial()
            if disableGuestAutoResume { $0.remove(StoreKeys.guestAutoResume) }
        }
    }

    /// Callers must use the transaction for all reads and writes inside these closures.
    func snapshot<T>(_ body: (Transaction) throws -> T) throws -> T {
        try withLock { directory in
            try body(load(directory).transaction)
        }
    }

    func commit(_ body: (inout Transaction) throws -> Void) throws {
        try withLock { try update(in: $0, body) }
    }

    /// A refusal must survive an unreadable Keychain. The empty marker carries
    /// neither account information nor the identity of a consenting user.
    func readAutomaticDiagnosticsConsent(_ accountId: String) throws -> Bool {
        try withLock { directory in
            if try readFile(directory.appendingPathComponent("diagnostics.denied")) != nil { return false }
            let snapshot = try load(directory).transaction
            return snapshot.read(StoreKeys.activeUser) == accountId
                && snapshot.read(StoreKeys.automaticDiagnostics) == Self.accountScope(accountId)
        }
    }

    func writeAutomaticDiagnosticsConsent(_ accountId: String?) throws {
        try withLock { directory in
            let marker = directory.appendingPathComponent("diagnostics.denied")
            do {
                try Data().write(to: marker, options: Self.writeOptions)
            } catch {
                if accountId == nil {
                    // Still try to revoke the grant in the encrypted store.
                    try update(in: directory) { $0.remove(StoreKeys.automaticDiagnostics) }
                    return
                }
                throw Self.writeFailure
            }
            guard let accountId else {
                try? update(in: directory) { $0.remove(StoreKeys.automaticDiagnostics) }
                return
            }
            try update(in: directory) { transaction in
                try transaction.requireSession(accountId)
                transaction.write(StoreKeys.automaticDiagnostics, Self.accountScope(accountId))
            }
            do { try FileManager.default.removeItem(at: marker) }
            catch { throw Self.writeFailure }
        }
    }

    private static let mutex = NSLock()
    private static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    private static let readFailure = BridgeError("secure_storage_read_failed")
    private static let writeFailure = BridgeError("secure_storage_write_failed")
    private static let corrupt = BridgeError("secure_storage_corrupt")
    private static let service = "com.fuzevpn.ios.store"

    private func configured(_ name: String) throws -> String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: name) as? String,
              !value.isEmpty, !value.contains("$(") else { throw BridgeError.operationFailed }
        return value
    }

    private func withLock<T>(_ body: (URL) throws -> T) throws -> T {
        Self.mutex.lock()
        defer { Self.mutex.unlock() }
        let group = try configured("FuzeAppGroup")
        let files = FileManager.default
        guard let root = files.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw Self.readFailure
        }
        var directory = root.appendingPathComponent("Library/Application Support/FuzeVPN", isDirectory: true)
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [
                .posixPermissions: 0o700, .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
            ])
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try directory.setResourceValues(attributes)
        } catch { throw Self.readFailure }

        // Lock a stable inode across replacement of the sealed file.
        let path = directory.appendingPathComponent("store.lock").path
        var fd: Int32
        repeat {
            fd = Darwin.open(path, O_CREAT | O_RDWR | O_EXLOCK | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        } while fd < 0 && errno == EINTR
        guard fd >= 0 else { throw Self.readFailure }
        defer { Darwin.close(fd) }
        return try body(directory)
    }

    private func readFile(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        catch { throw Self.readFailure }
    }

    private func load(_ directory: URL) throws -> (transaction: Transaction, key: SymmetricKey?) {
        guard let data = try readFile(directory.appendingPathComponent("store.v1")) else {
            return (Transaction(), nil)
        }
        let key = try encryptionKey(create: false)
        return (try Transaction(opening: data, using: key), key)
    }

    private func update(in directory: URL, _ body: (inout Transaction) throws -> Void) throws {
        var state = try load(directory)
        try body(&state.transaction)
        guard state.transaction.changed else { return }
        let key = try state.key ?? encryptionKey(create: true)
        do {
            let data = try state.transaction.sealed(using: key)
            try data.write(to: directory.appendingPathComponent("store.v1"), options: Self.writeOptions)
        } catch { throw Self.writeFailure }
    }

    private func encryptionKey(create: Bool) throws -> SymmetricKey {
        let group = try configured("FuzeKeychainAccessGroup")
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: "store.v1",
            kSecAttrSynchronizable as String: false,
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        switch SecItemCopyMatching(lookup as CFDictionary, &result) {
        case errSecSuccess:
            guard let data = result as? Data, data.count == 32 else { throw Self.corrupt }
            return SymmetricKey(data: data)
        case errSecItemNotFound:
            guard create else { throw Self.corrupt }
            let key = SymmetricKey(size: .bits256)
            var item = query
            item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Self.writeFailure }
            return key
        default:
            // Protected data can be unavailable until the first unlock. Never
            // discard the original ciphertext or generate a replacement key.
            throw Self.readFailure
        }
    }
}
