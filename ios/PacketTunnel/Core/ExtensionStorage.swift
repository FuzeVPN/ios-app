// SPDX-License-Identifier: MPL-2.0

import Darwin
import Foundation

/// Only fixed-vocabulary diagnostics are written by the extension.
/// Private keys and connect requests never leave memory.
enum ExtensionStorage {
    static func directory() -> URL? {
        let manager = FileManager.default
        guard let group = Bundle.main.object(forInfoDictionaryKey: "FuzeAppGroup") as? String,
              !group.isEmpty, let base = manager.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        var folder = base.appendingPathComponent("Library/Application Support/FuzeTunnel", isDirectory: true)
        let attributes: [FileAttributeKey: Any] = [
            .posixPermissions: NSNumber(value: 0o700),
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attributes)
            var info = stat()
            guard lstat(folder.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return nil }
            try manager.setAttributes(attributes, ofItemAtPath: folder.path)
            var resources = URLResourceValues()
            resources.isExcludedFromBackup = true
            try folder.setResourceValues(resources)
            return folder
        } catch {
            // Diagnostics must not prevent a connection.
            return nil
        }
    }
}
