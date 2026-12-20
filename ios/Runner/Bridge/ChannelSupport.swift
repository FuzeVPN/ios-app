import CoreFoundation
import Foundation

struct BridgeError: Error {
    let code: String
    let details: [String: Any]?

    init(_ code: String, details: [String: Any]? = nil) {
        self.code = code
        self.details = details
    }

    static let invalidArguments = BridgeError("invalid_arguments")
    static let operationFailed = BridgeError("native_operation_failed")
    static let cancelled = BridgeError("session_operation_cancelled")
}

/// Keep the distinctions made by StandardMessageCodec, especially null vs absent
/// and CFBoolean vs NSNumber. Swift casts alone allow true, 1 and 1.0 to overlap.
struct BridgeCall {
    let method: String
    let arguments: [String: Any]?

    init(method: String, arguments: [String: Any]?) {
        self.method = method
        self.arguments = arguments
    }

    func has(_ key: String) -> Bool { arguments?[key] != nil }

    private func value(_ key: String) -> Any? {
        guard let value = arguments?[key], !(value is NSNull) else { return nil }
        return value
    }

    func string(_ key: String) throws -> String {
        guard let result = value(key) as? String else { throw BridgeError.invalidArguments }
        return result
    }

    func optionalString(_ key: String) throws -> String? {
        try value(key) == nil ? nil : string(key)
    }

    func bool(_ key: String) throws -> Bool {
        guard let n = value(key) as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
            throw BridgeError.invalidArguments
        }
        return n.boolValue
    }

    func optionalBool(_ key: String) throws -> Bool? {
        try value(key) == nil ? nil : bool(key)
    }

    func int(_ key: String) throws -> Int {
        guard let n = value(key) as? NSNumber,
              CFGetTypeID(n) != CFBooleanGetTypeID(),
              ["s", "i", "l", "q", "c", "C", "S", "I", "L", "Q"].contains(String(cString: n.objCType)),
              let result = Int(exactly: n) else {
            throw BridgeError.invalidArguments
        }
        return result
    }

    func optionalInt(_ key: String) throws -> Int? {
        try value(key) == nil ? nil : int(key)
    }

    func stringList(_ key: String) throws -> [String] {
        guard let list = value(key) as? [String] else { throw BridgeError.invalidArguments }
        return list
    }

    func map(_ key: String) throws -> [String: Any] {
        guard let map = value(key) as? [String: Any] else { throw BridgeError.invalidArguments }
        return map
    }

    func accountId() throws -> String {
        let id = try string("account_id")
        guard id.utf16.count <= 128,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !id.unicodeScalars.contains(where: { $0.value < 32 || (127...159).contains($0.value) })
        else { throw BridgeError("invalid_account_id") }
        return id
    }

    func deviceId() throws -> String {
        let id = try string("device_id")
        guard id.range(of: #"\A[A-Za-z0-9._-]{1,160}\z"#, options: .regularExpression) != nil
        else { throw BridgeError("invalid_device_id") }
        return id
    }

    func requireOnly(_ allowed: Set<String>) throws {
        guard let arguments else { return }
        for key in arguments.keys
            where key != "diagnostic_trace_id" && key != "diagnostic_span_id" && !allowed.contains(key) {
            throw BridgeError.invalidArguments
        }
    }
}
