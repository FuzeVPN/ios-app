import Foundation

enum SessionEndCause: String {
    case voluntary
    case deletedGuest
    case expired
    case abandoned

    init(_ call: BridgeCall) throws {
        if let reason = try call.optionalString("reason") {
            guard let cause = Self(rawValue: reason) else { throw BridgeError.invalidArguments }
            self = cause
        } else {
            self = try call.optionalBool("session_expired") == true ? .expired : .voluntary
        }
    }
}

struct SessionTermination {
    var stopError: String?
    var storageError: String?
    var inProgress = true
    var sessionExpired = false
    var guestCleanup: GuestSessionCleanup = .preserve

    var revokeGuestRecovery: Bool { guestCleanup != .preserve }
    var complete: Bool { !inProgress && stopError == nil && storageError == nil }

    var map: [String: Any] {
        [
            "tunnel_stopped": !inProgress && stopError == nil,
            "session_cleared": !inProgress && storageError == nil,
            "stop_error": stopError as Any? ?? NSNull(),
            "storage_error": storageError as Any? ?? NSNull(),
            "in_progress": inProgress,
            "session_expired": sessionExpired
        ]
    }
}

/// Session work takes a ticket at channel entry, before dispatch to a worker.
/// Only a durable login can reopen the fence after a successful termination.
final class SessionLifecycle {
    private let lock = NSRecursiveLock()
    private var epoch: UInt64 = 0
    private var closed: SessionTermination?
    private var switching = false

    private func locked<T>(_ action: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try action()
    }

    var termination: SessionTermination? { locked { closed } }
    func ticket() -> UInt64 { locked { epoch } }
    func isCurrent(_ ticket: UInt64) -> Bool {
        locked { epoch == ticket && closed == nil && !switching }
    }

    func check(_ ticket: UInt64) throws {
        guard isCurrent(ticket) else { throw BridgeError.cancelled }
    }

    func current<T>(_ ticket: UInt64, _ action: () throws -> T) throws -> T {
        try locked {
            try check(ticket)
            return try action()
        }
    }

    private func checkMutation(_ ticket: UInt64) throws {
        guard epoch == ticket, closed?.complete != false, !switching else {
            throw BridgeError.cancelled
        }
    }

    func mutate<T>(_ ticket: UInt64, prepare: () throws -> Void = {},
                   _ action: () throws -> T) throws -> T {
        try locked { try checkMutation(ticket) }
        // Tunnel callbacks may take this lock. Never hold it during preparation.
        try prepare()
        return try locked {
            try checkMutation(ticket)
            return try action()
        }
    }

    func activate(_ ticket: UInt64, _ action: () throws -> Void) throws {
        try mutate(ticket) {
            try action()
            closed = nil
        }
    }

    // A cross-account login must stop the previous tunnel before making its
    // replacement visible. Keep old connection commands out during that stop.
    func beginSwitch(_ ticket: UInt64) throws -> UInt64 {
        try locked {
            try checkMutation(ticket)
            epoch &+= 1
            switching = true
            return epoch
        }
    }

    func finishSwitch(_ ticket: UInt64, _ action: () throws -> Void) throws {
        try locked {
            guard switching, epoch == ticket else { throw BridgeError.cancelled }
            switching = false
            try activate(ticket, action)
        }
    }

    @discardableResult
    func beginEnd(_ cause: SessionEndCause) -> UInt64 {
        locked {
            let previous = closed?.complete == true ? nil : closed
            if previous?.inProgress != true { epoch &+= 1 }
            switching = false
            // A retry or a joining sign-out cannot weaken a guest deletion.
            var guestCleanup = previous?.guestCleanup ?? .preserve
            if cause == .deletedGuest {
                guestCleanup = .deleteCredentials
            } else if cause == .voluntary && guestCleanup == .preserve {
                guestCleanup = .disableAutoResume
            }
            closed = SessionTermination(
                sessionExpired: cause == .expired || previous?.sessionExpired == true,
                guestCleanup: guestCleanup
            )
            return epoch
        }
    }

    /// An ordinary retry never authorizes loss of unrelated local data.
    func beginStorageReset(_ call: BridgeCall) throws {
        try call.requireOnly(["confirmed"])
        guard try call.bool("confirmed") else { throw BridgeError.invalidArguments }
        try locked {
            guard let failed = closed, !failed.inProgress, failed.stopError == nil,
                  failed.storageError == "secure_storage_corrupt" else { throw BridgeError.cancelled }
            // Preserve the causes of the failed purge, including guest opt-out.
            beginEnd(.abandoned)
        }
    }

    func finish(stopError: String?, storageError: String?) -> SessionTermination {
        locked {
            var result = closed ?? SessionTermination()
            result.stopError = stopError
            result.storageError = storageError
            result.inProgress = false
            closed = result
            return result
        }
    }
}
