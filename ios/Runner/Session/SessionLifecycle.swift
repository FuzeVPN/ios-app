import Foundation

enum SessionEndCause: String {
    case voluntary
    case deletedGuest
    case deletedAccount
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
    /// The ended account was deleted: its whole local scope goes with the session.
    var purgeAccountScope = false
    /// The account whose session a purge of this end has already erased.
    var endedAccount: String?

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
            // An account deletion is a voluntary end on its own: it is sent
            // first, before a voluntary cause that may never join its end.
            var guestCleanup = previous?.guestCleanup ?? .preserve
            if cause == .deletedGuest {
                guestCleanup = .deleteCredentials
            } else if (cause == .voluntary || cause == .deletedAccount) && guestCleanup == .preserve {
                guestCleanup = .disableAutoResume
            }
            // Nor an account deletion, which a guest deletion also is.
            let purgeAccountScope = previous?.purgeAccountScope == true
                || cause == .deletedAccount || cause == .deletedGuest
            closed = SessionTermination(
                sessionExpired: cause == .expired || previous?.sessionExpired == true,
                guestCleanup: guestCleanup,
                purgeAccountScope: purgeAccountScope,
                endedAccount: previous?.endedAccount
            )
            return epoch
        }
    }

    /// Kept for a purge that joins or retries this end once the active-user
    /// pointer is gone. A completed end never passes it to the next one.
    func recordEndedAccount(_ account: String?) {
        locked {
            guard let account else { return }
            closed?.endedAccount = account
        }
    }

    /// The session purge of this end, in one transaction. A deleted account's
    /// scope, keys included, goes only once its tunnel is confirmed stopped;
    /// the account this purge ended is kept for a joining or retried purge.
    func purgeSession(_ termination: SessionTermination, in store: SecureStore, stopped: Bool) throws {
        var ended: String?
        try store.commit { tx in
            // After a process restart Dart only knows that a sign-out is
            // pending. The durable cause still owns the original scope.
            let cause = tx.read(StoreKeys.signOutInProgress).flatMap(SessionEndCause.init(rawValue:))
            let guest = termination.guestCleanup == .deleteCredentials || cause == .deletedGuest
            let deleting = termination.purgeAccountScope || guest || cause == .deletedAccount
            ended = tx.clearSessionMaterial(
                guestCleanup: guest ? .deleteCredentials : termination.guestCleanup,
                purgeAccountScope: deleting && stopped,
                endedAccount: termination.endedAccount ?? tx.read(StoreKeys.deletionAwaitingStop)
            )
            if deleting, !stopped, let ended {
                // The session is gone. Keep only the account to erase once
                // a stop is confirmed, even across another process restart.
                tx.write(StoreKeys.deletionAwaitingStop, ended)
                let retry: SessionEndCause = guest ? .deletedGuest : .deletedAccount
                tx.write(StoreKeys.signOutInProgress, retry.rawValue)
            }
        }
        recordEndedAccount(ended)
    }

    /// A request that joined while the first purge was writing, and changed
    /// what the purge erases, needs a second one.
    func joinedPurge(after first: SessionTermination) -> SessionTermination? {
        locked {
            guard let joined = closed,
                  joined.guestCleanup != first.guestCleanup
                    || joined.purgeAccountScope != first.purgeAccountScope else { return nil }
            return joined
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
