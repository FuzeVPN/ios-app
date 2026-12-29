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

    func clearSessionMaterial(guestCleanup: GuestSessionCleanup, resetCorruptStorage: Bool = false) throws {
        try withLock { directory in
            try update(in: directory, resetCorruptStorage: resetCorruptStorage) {
                $0.clearSessionMaterial(guestCleanup: guestCleanup)
            }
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

    // Consent from before iOS uploads were supported cannot enable sending.
    private static func diagnosticConsent(_ accountId: String) -> String {
        "ios-v1:" + accountScope(accountId)
    }

    /// A refusal must survive an unreadable Keychain. The empty marker carries
    /// neither account information nor the identity of a consenting user.
    func readAutomaticDiagnosticsConsent(_ accountId: String) throws -> Bool {
        try withLock { directory in
            if try readFile(directory.appendingPathComponent("diagnostics.denied")) != nil { return false }
            let snapshot = try load(directory).transaction
            return snapshot.read(StoreKeys.activeUser) == accountId
                && snapshot.read(StoreKeys.automaticDiagnostics) == Self.diagnosticConsent(accountId)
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
                transaction.write(StoreKeys.automaticDiagnostics, Self.diagnosticConsent(accountId))
            }
            do { try FileManager.default.removeItem(at: marker) }
            catch { throw Self.writeFailure }
        }
    }

    private static let mutex = NSLock()
    private static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    private static let readFailure = BridgeError("secure_storage_read_failed")
    private static let writeFailure = BridgeError("secure_storage_write_failed")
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
        #if DEBUG
        guard let origin = APIOrigin.current else { throw Self.readFailure }
        if let scope = origin.stagingScope {
            directory = directory.appendingPathComponent("Staging", isDirectory: true)
                .appendingPathComponent(scope, isDirectory: true)
        }
        #endif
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

    private func load(_ directory: URL, resetCorruptStorage: Bool = false)
        throws -> (transaction: Transaction, key: SymmetricKey?, sealed: Bool) {
        guard let data = try readFile(directory.appendingPathComponent("store.v1")) else {
            return (Transaction(), nil, false)
        }
        let opened = try Transaction.open(data, resetCorruptStorage: resetCorruptStorage, readKey: readKeyData)
        return (opened.transaction, opened.key, true)
    }

    private func update(in directory: URL, resetCorruptStorage: Bool = false,
                        _ body: (inout Transaction) throws -> Void) throws {
        var state = try load(directory, resetCorruptStorage: resetCorruptStorage)
        try body(&state.transaction)
        guard state.transaction.changed else { return }
        let key = try state.key ?? writingKey(repairMalformed: resetCorruptStorage, sealedFileExists: state.sealed)
        do {
            let data = try state.transaction.sealed(using: key)
            try data.write(to: directory.appendingPathComponent("store.v1"), options: Self.writeOptions)
        } catch { throw Self.writeFailure }
    }

    private func keyQuery() throws -> [String: Any] {
        let group = try configured("FuzeKeychainAccessGroup")
        #if DEBUG
        guard let origin = APIOrigin.current else { throw Self.readFailure }
        let service = origin.stagingScope.map { Self.service + ".staging." + $0 } ?? Self.service
        #else
        let service = Self.service
        #endif
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "store.v1",
            kSecAttrSynchronizable as String: false,
        ]
    }

    private func readKeyData() throws -> Data? {
        var lookup = try keyQuery()
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        switch SecItemCopyMatching(lookup as CFDictionary, &result) {
        case errSecSuccess:
            guard let data = result as? Data else { throw Self.readFailure }
            return data
        case errSecItemNotFound: return nil
        default:
            // Protected data can be unavailable until the first unlock. Never
            // discard the original ciphertext or generate a replacement key.
            throw Self.readFailure
        }
    }

    private func writingKey(repairMalformed: Bool, sealedFileExists: Bool) throws -> SymmetricKey {
        let existing = try readKeyData()
        let choice = try Self.chooseWritingKey(existing: existing, sealedFileExists: sealedFileExists,
                                               resetConfirmed: repairMalformed)
        if case let .reuse(key) = choice { return key }
        let key = SymmetricKey(size: .bits256)
        let attributes: [String: Any] = [
            kSecValueData as String: key.withUnsafeBytes { Data($0) },
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var query = try keyQuery()
        let status: OSStatus
        if case .add = choice {
            query.merge(attributes) { _, value in value }
            status = SecItemAdd(query as CFDictionary, nil)
        } else {
            status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        }
        guard status == errSecSuccess else { throw Self.writeFailure }
        return key
    }
}
