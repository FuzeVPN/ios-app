import Foundation

/// Replace StorePersistence.swift with an in-memory backing for this test
/// executable. Slot layout, transaction mutations and purge run unchanged.
extension SecureStore {
    private static let lock = NSLock()
    private static var data = Transaction()
    private static var failures = 0

    func failCommits(_ count: Int) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        Self.failures = count
    }

    func value(_ slot: Slot) -> String? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return Self.data.read(slot)
    }

    func read(_ slot: Slot) throws -> String? { value(slot) }

    func commit(_ action: (inout Transaction) throws -> Void) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var staging = Self.data
        try action(&staging)
        if Self.failures > 0 {
            Self.failures -= 1
            throw BridgeError("secure_storage_write_failed")
        }
        Self.data = staging
    }

    func accountScopes() -> [String] {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return Self.data.accountScopes()
    }
}

@main
struct SessionTests {
    static let account = "test-account"
    static let current = StoreKeys.accountSession(account)
    static let refresh = StoreKeys.accountSessionRefresh(account)
    static let pending = StoreKeys.accountSessionRenewalPending(account)
    static let original = #"{"access_token":"original","expires_at":"2035-09-10T12:00:00.001Z"}"#
    static let issued = #"{"access_token":"next","expires_at":"2023-01-01T01:00:00.001234Z","refresh_token":"grant","refresh_expires_at":"2023-01-05T00:00:00Z"}"#

    static func main() async throws {
        try checkFence()
        try await checkBusyStore()
        try checkGuestDeletion()
        try checkAccountDeletion()
        try checkStorageReset()
        try checkRecords()
        try checkGuestAdmissionClock()
        try await checkReplayAndLogout()
        try await checkInterruptedLogout()
        try await checkLogoutWriteRecovery()
        try await checkRenewalAcrossExpiry()
        try await checkRetryDeadline()
        try await checkRetryOwnership()
        try await checkRefusals()
        try await checkUpgradeWithoutRoute()
        print("Session checks passed")
    }

    static func checkBusyStore() async throws {
        for switching in [false, true] {
            let store = try setup()
            let lifecycle = SessionLifecycle()
            let first = lifecycle.ticket()
            let ticket = try switching ? lifecycle.beginSwitch(first) : first
            let entered = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            let finished = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                defer { finished.signal() }
                do {
                    let bind = {
                        try store.commit {
                            entered.signal()
                            precondition(release.wait(timeout: .now() + 5) == .success)
                            $0.write(StoreKeys.activeUser, "replacement")
                        }
                    }
                    if switching { try lifecycle.finishSwitch(ticket, bind) }
                    else { try lifecycle.activate(ticket, bind) }
                    preconditionFailure("An old commit reopened a closed session")
                } catch {
                    precondition((error as? BridgeError)?.code == "session_operation_cancelled")
                }
            }
            precondition(entered.wait(timeout: .now() + 5) == .success)
            // Both the channel handler and the following main-queue marker
            // have to run before the in-flight write is allowed to complete.
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async {
                    precondition(lifecycle.ticket() == ticket)
                    precondition(lifecycle.beginEnd(.voluntary) != ticket)
                    precondition(!lifecycle.isCurrent(ticket))
                    DispatchQueue.main.async {
                        release.signal()
                        done.resume()
                    }
                }
            }
            try lifecycle.purgeSession(lifecycle.termination!, in: store, stopped: true)
            precondition(finished.wait(timeout: .now() + 5) == .success)
            precondition(lifecycle.finish(stopError: nil, storageError: nil).complete)
            precondition(store.value(StoreKeys.activeUser) == nil)
            do {
                try lifecycle.mutate(first) { preconditionFailure("Replayed an old mutation") }
            } catch let error as BridgeError {
                precondition(error.code == "session_operation_cancelled")
            }
            let fresh = lifecycle.ticket()
            try lifecycle.activate(fresh) {}
            precondition(lifecycle.isCurrent(fresh))
        }
    }

    static func checkFence() throws {
        let lifecycle = SessionLifecycle()
        let first = lifecycle.ticket()
        precondition(lifecycle.isCurrent(first))
        let end = lifecycle.beginEnd(.expired)
        precondition(!lifecycle.isCurrent(first))
        precondition(lifecycle.beginEnd(.voluntary) == end)
        let incomplete = lifecycle.finish(stopError: "tunnel_stop_timeout", storageError: nil)
        precondition(!incomplete.complete && incomplete.sessionExpired && incomplete.revokeGuestRecovery)
        precondition(incomplete.map["storage_error"] is NSNull)
        do {
            try lifecycle.activate(end) {}
            preconditionFailure("An incomplete end admitted a login")
        } catch let error as BridgeError {
            precondition(error.code == "session_operation_cancelled")
        }
        let retry = lifecycle.beginEnd(.abandoned)
        let done = lifecycle.finish(stopError: nil, storageError: nil)
        precondition(done.complete && done.revokeGuestRecovery && done.sessionExpired)
        try lifecycle.activate(retry) {}
        let transition = try lifecycle.beginSwitch(retry)
        precondition(!lifecycle.isCurrent(retry) && !lifecycle.isCurrent(transition))
        try lifecycle.finishSwitch(transition) {}
        precondition(lifecycle.isCurrent(transition))
        lifecycle.beginEnd(.abandoned)
        let next = lifecycle.finish(stopError: nil, storageError: nil)
        precondition(!next.revokeGuestRecovery && !next.sessionExpired)
    }

    static func checkGuestDeletion() throws {
        let lifecycle = SessionLifecycle()
        let call = BridgeCall(method: "storageClearSession", arguments: ["reason": "deletedGuest"])
        let deletion = try SessionEndCause(call)
        precondition(deletion == .deletedGuest)
        let end = lifecycle.beginEnd(.voluntary)
        precondition(lifecycle.termination?.guestCleanup == .disableAutoResume)
        precondition(lifecycle.beginEnd(deletion) == end)
        precondition(lifecycle.beginEnd(.expired) == end)
        let failed = lifecycle.finish(stopError: nil, storageError: "secure_storage_write_failed")
        precondition(!failed.complete && failed.guestCleanup == .deleteCredentials)
        precondition(failed.revokeGuestRecovery && failed.sessionExpired)
        lifecycle.beginEnd(.voluntary)
        let stoppedLate = lifecycle.finish(stopError: "tunnel_stop_timeout", storageError: nil)
        precondition(!stoppedLate.complete && stoppedLate.guestCleanup == .deleteCredentials)
        lifecycle.beginEnd(.abandoned)
        let done = lifecycle.finish(stopError: nil, storageError: nil)
        precondition(done.complete && done.guestCleanup == .deleteCredentials)
        lifecycle.beginEnd(.voluntary)
        precondition(lifecycle.termination?.guestCleanup == .disableAutoResume)
    }

    /// An accepted deletion purges the account's whole scope.
    static func checkAccountDeletion() throws {
        let call = BridgeCall(method: "storageClearSession", arguments: ["reason": "deletedAccount"])
        let deletion = try SessionEndCause(call)
        precondition(deletion == .deletedAccount)
        do {
            _ = try SessionEndCause(BridgeCall(method: "storageClearSession", arguments: ["reason": "deleted"]))
            preconditionFailure("Accepted an unknown end cause")
        } catch let error as BridgeError {
            precondition(error.code == "invalid_arguments")
        }

        let lifecycle = SessionLifecycle()
        // A sign-out or an expiry keeps the scope.
        lifecycle.beginEnd(.voluntary)
        lifecycle.beginEnd(.expired)
        precondition(lifecycle.termination?.purgeAccountScope == false)
        _ = lifecycle.finish(stopError: nil, storageError: nil)
        // A registered deletion: the voluntary end, joined by its deletion.
        let end = lifecycle.beginEnd(.voluntary)
        precondition(lifecycle.beginEnd(deletion) == end)
        precondition(lifecycle.termination?.purgeAccountScope == true)
        precondition(lifecycle.termination?.guestCleanup == .disableAutoResume)
        lifecycle.recordEndedAccount(account)
        lifecycle.recordEndedAccount(nil)
        // Neither a retry nor a joining end weakens it before it completes.
        let failed = lifecycle.finish(stopError: nil, storageError: "secure_storage_write_failed")
        precondition(!failed.complete && failed.purgeAccountScope && failed.endedAccount == account)
        lifecycle.beginEnd(.abandoned)
        lifecycle.beginEnd(.voluntary)
        precondition(lifecycle.termination?.purgeAccountScope == true)
        precondition(lifecycle.termination?.endedAccount == account)
        let done = lifecycle.finish(stopError: nil, storageError: nil)
        precondition(done.complete && done.purgeAccountScope)
        lifecycle.beginEnd(.voluntary)
        precondition(lifecycle.termination?.purgeAccountScope == false)
        precondition(lifecycle.termination?.endedAccount == nil)
        _ = lifecycle.finish(stopError: nil, storageError: nil)
        // A guest deletion is an account deletion too.
        lifecycle.beginEnd(.deletedGuest)
        precondition(lifecycle.termination?.purgeAccountScope == true)
        precondition(lifecycle.termination?.guestCleanup == .deleteCredentials)
        _ = lifecycle.finish(stopError: nil, storageError: nil)
        // Sent first, the account deletion alone is a voluntary end.
        lifecycle.beginEnd(deletion)
        precondition(lifecycle.termination?.purgeAccountScope == true)
        precondition(lifecycle.termination?.guestCleanup == .disableAutoResume)
        _ = lifecycle.finish(stopError: nil, storageError: nil)

        // The purges of SessionModule.settleEnd, through the same lifecycle
        // functions: the scope goes only after a confirmed stop.
        let store = try setup()
        func settle(_ ending: SessionLifecycle, stopped: Bool) throws {
            let first = ending.termination!
            try ending.purgeSession(first, in: store, stopped: stopped)
            if let joined = ending.joinedPurge(after: first) {
                try ending.purgeSession(joined, in: store, stopped: stopped)
            }
        }
        func bind() throws {
            try store.commit { tx in
                tx.write(StoreKeys.activeUser, account)
                tx.write(StoreKeys.currentDevice(account), "phone")
            }
        }
        let scope = [SecureStore.accountScope(account)]

        // As Dart sends it: the deletion opens the end, its voluntary cause
        // joins it, or starts a later end once this one has completed.
        try bind()
        let sent = SessionLifecycle()
        sent.beginEnd(.deletedAccount)
        sent.beginEnd(.voluntary)
        try settle(sent, stopped: true)
        precondition(store.accountScopes().isEmpty && store.value(StoreKeys.activeUser) == nil)
        precondition(sent.finish(stopError: nil, storageError: nil).complete)
        try bind()
        let late = SessionLifecycle()
        late.beginEnd(.deletedAccount)
        try settle(late, stopped: true)
        _ = late.finish(stopError: nil, storageError: nil)
        late.beginEnd(.voluntary)
        try settle(late, stopped: true)
        precondition(store.accountScopes().isEmpty)

        // A deletion joining once a voluntary purge has erased the pointer
        // uses the recorded account; an unconfirmed stop keeps the scope
        // until the retry of the end.
        try bind()
        let ending = SessionLifecycle()
        ending.beginEnd(.voluntary)
        try ending.purgeSession(ending.termination!, in: store, stopped: true)
        precondition(store.accountScopes() == scope && store.value(StoreKeys.activeUser) == nil)
        let first = ending.termination!
        ending.beginEnd(.deletedAccount)
        let joined = ending.joinedPurge(after: first)
        precondition(joined?.purgeAccountScope == true && joined?.endedAccount == account)
        try ending.purgeSession(joined!, in: store, stopped: false)
        precondition(store.accountScopes() == scope)
        _ = ending.finish(stopError: "tunnel_stop_timeout", storageError: nil)
        ending.beginEnd(.voluntary)
        try settle(ending, stopped: true)
        precondition(store.accountScopes().isEmpty && store.value(StoreKeys.currentDevice(account)) == nil)
        // A sign-out keeps the scope.
        try bind()
        let signOut = SessionLifecycle()
        signOut.beginEnd(.voluntary)
        try settle(signOut, stopped: true)
        precondition(store.accountScopes() == scope)
        try store.commit { $0.removeAccountKeys(account, prefix: "") }
    }

    static func checkStorageReset() throws {
        let lifecycle = SessionLifecycle()
        let method = "storageResetCorruptStore"
        let confirmed = BridgeCall(method: method, arguments: ["confirmed": true])
        func refused(_ call: BridgeCall, _ expected: String = "session_operation_cancelled") throws {
            do {
                try lifecycle.beginStorageReset(call)
                preconditionFailure("Accepted an unsafe storage reset")
            } catch let error as BridgeError {
                precondition(error.code == expected)
            }
        }

        try refused(confirmed)
        lifecycle.beginEnd(.voluntary)
        try refused(confirmed)
        _ = lifecycle.finish(stopError: "tunnel_stop_timeout", storageError: "secure_storage_corrupt")
        try refused(confirmed)
        lifecycle.beginEnd(.abandoned)
        _ = lifecycle.finish(stopError: nil, storageError: "secure_storage_read_failed")
        try refused(confirmed)
        lifecycle.beginEnd(.expired)
        _ = lifecycle.finish(stopError: nil, storageError: "secure_storage_corrupt")
        try refused(BridgeCall(method: method, arguments: nil), "invalid_arguments")
        try refused(BridgeCall(method: method, arguments: ["confirmed": false]), "invalid_arguments")
        try refused(BridgeCall(method: method, arguments: ["confirmed": 1]), "invalid_arguments")
        try lifecycle.beginStorageReset(confirmed)
        try refused(confirmed)
        let done = lifecycle.finish(stopError: nil, storageError: nil)
        precondition(done.complete && done.revokeGuestRecovery && done.sessionExpired)
        try refused(confirmed)
    }

    static func checkRecords() throws {
        precondition(SessionTimestamp("2024-03-01T00:59:59.999999999+01:00")?.dartValue ==
            "2024-02-29T23:59:59.999999Z")
        precondition(SessionTimestamp("2024-01-01T00:00:00Z")?.dartValue == "2024-01-01T00:00:00.000Z")
        precondition(SessionTimestamp("2024-02-31T23:59:59Z") == nil)
        precondition(SessionTimestamp("2024-01-01T00:00:00") == nil)
        let raw = #"{"access_token":"a/\"b\\c","expires_at":"2035-01-01T01:00:00.000001Z"}"#
        let grant = SessionGrant(.access, stored: raw)!
        precondition(grant.encoded == raw)
        let request = try PendingRenewal(grant)
        let replay = PendingRenewal(stored: request.encoded)
        precondition(request.requestID.count == 43 && replay?.requestBody == request.requestBody)
        precondition(replay?.retryNotBefore == nil)
        for field in [#""retry_not_before":"nan""#, #""retry_not_before":"-1""#, #""unknown":"0""#] {
            precondition(PendingRenewal(stored: String(request.encoded.dropLast()) + "," + field + "}") == nil)
        }
        precondition(replay?.matches(access: grant, refresh: nil) == true)
        precondition(!SessionGrant.validToken("a\r\nb"))
        precondition(SessionGrant(.refresh, stored: raw) == nil)
        precondition(reply(503, retry: "Sun, 01 Jan 2023 00:00:09 GMT").retryAfter == 9)
    }

    static func reply(_ status: Int, json: String = "", cache: String = "private, No-Store",
                      retry: String = "45") -> RenewalResponse {
        let headers = ["Date": "Sun, 01 Jan 2023 00:00:00 GMT", "Cache-Control": cache, "Retry-After": retry]
        let response = HTTPURLResponse(url: URL(string: "https://example.invalid/")!,
                                       statusCode: status, httpVersion: nil, headerFields: headers)!
        return RenewalResponse(response, body: Data(json.utf8))
    }

    static func checkGuestAdmissionClock() throws {
        let history = SessionHistory()
        let received = ContinuousClock().now
        let payload = #"{"access_token":"guest","expires_at":"2023-01-01T00:01:00.001234Z"}"#
        func admission(_ time: String?, user: String = account, replacement: Bool = false,
                       at: ContinuousClock.Instant? = nil) throws -> SessionAdmission {
            var args = ["account_id": user, "payload": payload]
            args["server_time"] = time
            let method = replacement ? "storageReplaceGuestSession" : "storageWriteAccountSession"
            return try SessionAdmission(BridgeCall(method: method, arguments: args), received: at ?? received)
        }

        let reference = "2023-01-01T00:00:00.001233Z"
        let fresh = try admission(reference)
        let access = fresh.access
        precondition(fresh.deadline == received.advanced(by: .seconds(60) + .microseconds(1)))
        precondition(history.expired(account, access))
        history.remember(fresh)
        precondition(!history.expired(account, access))
        precondition(history.expired(account, access, margin: .seconds(61)))
        precondition(history.expired("other", access))
        for changed in [payload.replacingOccurrences(of: "guest", with: "another"),
                        payload.replacingOccurrences(of: "001234", with: "001235")] {
            precondition(history.expired(account, SessionGrant(.access, stored: changed)!))
        }

        // A second binding without a date preserves the deadline. A stale
        // reference for the same grant cannot extend it, even on replacement.
        history.remember(try admission(nil))
        precondition(!history.expired(account, access))
        history.remember(try admission("2022-12-31T23:00:00Z", replacement: true))
        precondition(history.expired(account, access, margin: .seconds(61)))
        history.remember(try admission("2023-01-01T00:00:30Z", replacement: true))
        precondition(history.expired(account, access, margin: .seconds(31)))
        precondition((try? admission("malformed")) == nil)
        precondition((try? admission(access.expiry.dartValue)) == nil)
        precondition((try? admission("2023-01-01T00:02:00Z", replacement: true)) == nil)
        precondition((try? admission(reference, at: received.advanced(by: .seconds(-61)))) == nil)

        history.remember(try admission(reference, user: "other"))
        precondition(history.expired(account, access))
        precondition(!history.expired("other", access))
        history.clear()
        precondition(history.expired("other", access))
        history.remember(try admission(nil))
        precondition(history.expired(account, access))

        // The native pair takes precedence over a stale Dart binding.
        let response = reply(200, json: issued)
        let refreshGrant = SessionGrant(.refresh, object: response.object!, issued: true)!
        history.remember(account, previous: original, access: access, refresh: refreshGrant, response: response)
        history.remember(try admission("2023-01-01T00:00:30Z"))
        precondition(!history.expired(account, access, margin: .seconds(40)))
    }

    static func setup() throws -> SecureStore {
        let store = SecureStore()
        try store.commit {
            $0 = .init()
            $0.write(StoreKeys.activeUser, account)
            $0.write(current, original)
        }
        return store
    }

    static func checkReplayAndLogout() async throws {
        let store = try setup()
        let lifecycle = SessionLifecycle()
        let history = SessionHistory()
        let date = Date()
        let first = SessionRenewal(store: store, lifecycle: lifecycle, history: history,
                                   retryClock: { (date, ContinuousClock().now) }) { request, active in
            precondition(active() && request.route == .upgrade && store.value(pending) == request.encoded)
            return reply(200, json: issued, cache: "private")
        }
        do {
            _ = try await first.renew(account, ticket: 0, upgrade: true, force: false, refused: nil)
            preconditionFailure("Accepted a cacheable rotation")
        } catch let error as BridgeError {
            precondition(error.code == "session_renewal_unavailable")
            precondition((error.details?["retry_after_seconds"] as? Int ?? 0) > 3)
        }
        let saved = store.value(pending)
        precondition(saved != nil && store.value(current) == original)
        let next = SessionRenewal(store: store, lifecycle: lifecycle, history: history,
                                  retryClock: { (date.addingTimeInterval(46), ContinuousClock().now) }) { request, _ in
            precondition(request.encoded == saved)
            return reply(200, json: issued)
        }
        let renewed = try await next.renew(account, ticket: 0, upgrade: false, force: false, refused: nil)
        precondition(renewed["state"] as? String == "renewable" && store.value(pending) == nil)
        let stored = store.value(current)!
        precondition(renewed["payload"] as? String == stored && renewed.count == 2)
        precondition(SessionGrant(.refresh, stored: store.value(refresh))?.token == "grant")
        precondition(history.keepPair(account, incoming: original, stored: stored))
        // The server's clock is deliberately behind the host's. The just-issued
        // access is valid, and a 401 for its predecessor must not rotate it.
        _ = try await next.renew(account, ticket: 0, upgrade: false, force: true, refused: "original")

        let logouts = LogoutQueue(store: store, history: history) { token in
            precondition(token == "grant" && store.value(StoreKeys.sessionLogoutPending) != nil)
            return 401
        }
        let queued = try await logouts.enqueue(account, accessToken: "original", ticket: 0, lifecycle: lifecycle)
        precondition(queued)
        try store.commit { $0.clearSessionMaterial() }
        for _ in 0..<100 {
            if store.value(StoreKeys.sessionLogoutPending) == nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(store.value(StoreKeys.sessionLogoutPending) == nil && store.value(current) == nil)
        lifecycle.beginEnd(.expired)
        do {
            _ = try await logouts.enqueue(nil, accessToken: "original", ticket: 0, lifecycle: lifecycle)
            preconditionFailure("An outdated logout was enqueued")
        } catch let error as BridgeError {
            precondition(error.code == "session_operation_cancelled")
        }
    }

    private actor LogoutServer {
        private var reply: CheckedContinuation<Int?, Never>?
        private var acknowledged = false

        func receive() async -> Int? {
            if acknowledged { return 204 }
            return await withCheckedContinuation { reply = $0 }
        }

        func acknowledge() {
            acknowledged = true
            reply?.resume(returning: 204)
            reply = nil
        }
    }

    /// Simulate a process restart after queuing the remote logout but before
    /// the local stop completed. The server may already have answered.
    static func checkInterruptedLogout() async throws {
        func waitForAck(_ store: SecureStore) async throws {
            for _ in 0..<100 {
                if store.value(StoreKeys.sessionLogoutPending) == nil { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Remote logout not acknowledged")
        }

        let variants: [(String, SessionEndCause)] = [
            ("original", .voluntary), ("grant", .voluntary), ("pending", .voluntary),
            ("original", .deletedGuest), ("grant", .deletedAccount),
        ]
        for (token, cause) in variants {
            for acknowledged in [true, false] {
                let store = try setup()
                let migration = StoreKeys.locationMigration(account, deviceId: "older")
                let other = StoreKeys.currentDevice("other")
                let deleting = cause != .voluntary
                try store.commit { tx in
                    tx.write(StoreKeys.guestCredential, "credential")
                    tx.write(StoreKeys.pendingGuestCredential, "pending-credential")
                    tx.write(StoreKeys.guestAutoResume, "true")
                    tx.write(migration, "migration")
                    tx.write(other, "another-device")
                    if token == "grant" {
                        tx.write(refresh, #"{"refresh_token":"grant","refresh_expires_at":"2036-09-10T12:00:00Z"}"#)
                    } else if token == "pending" {
                        tx.remove(StoreKeys.activeUser)
                        tx.remove(current)
                        tx.write(StoreKeys.pendingSession,
                                 #"{"access_token":"pending","expires_at":"2035-09-10T12:00:00Z","admission":"registered"}"#)
                    }
                }
                let server = LogoutServer()
                let logouts = LogoutQueue(store: store, history: SessionHistory()) { sent in
                    precondition(sent == token)
                    return await server.receive()
                }
                // A deletion binds the account. A voluntary end can follow
                // a failed read of both the token and the account.
                let queued = try await logouts.enqueue(deleting ? account : nil, accessToken: nil,
                                                       ticket: 0, lifecycle: SessionLifecycle(), cause: cause)
                precondition(queued)
                if acknowledged {
                    await server.acknowledge()
                    try await waitForAck(store)
                }
                precondition(store.value(StoreKeys.guestAutoResume) == nil)
                precondition(store.value(StoreKeys.signOutInProgress) == cause.rawValue)
                precondition(store.value(token == "pending" ? StoreKeys.pendingSession : current) != nil)
                do {
                    try store.commit { try $0.checkRestoration() }
                    preconditionFailure("Restored an interrupted logout")
                } catch let error as BridgeError {
                    precondition(error.code == "session_logout_pending")
                }
                if deleting && !acknowledged {
                    // A first recovery purges the session but cannot confirm
                    // the stop. Restart again with no active-user pointer.
                    let interrupted = SessionLifecycle()
                    interrupted.beginEnd(.voluntary)
                    try interrupted.purgeSession(interrupted.termination!, in: store, stopped: false)
                    precondition(store.value(StoreKeys.activeUser) == nil)
                    precondition(store.value(StoreKeys.deletionAwaitingStop) == account)
                    precondition(store.value(StoreKeys.signOutInProgress) == cause.rawValue)
                    precondition(store.value(migration) != nil)
                }
                let next = SessionLifecycle()
                next.beginEnd(.voluntary)
                try next.purgeSession(next.termination!, in: store, stopped: true)
                precondition(next.finish(stopError: nil, storageError: nil).complete)
                try store.commit { tx in
                    try tx.checkRestoration()
                    precondition(tx.read(current) == nil && tx.read(refresh) == nil)
                    precondition(tx.read(StoreKeys.pendingSession) == nil)
                    precondition(tx.read(StoreKeys.deletionAwaitingStop) == nil)
                    precondition((tx.read(migration) == nil) == deleting)
                    precondition(tx.read(other) == "another-device")
                    precondition((tx.read(StoreKeys.guestCredential) == nil) == (cause == .deletedGuest))
                    precondition((tx.read(StoreKeys.pendingGuestCredential) == nil) == (cause == .deletedGuest))
                    precondition(tx.read(StoreKeys.guestAutoResume) == nil)
                    precondition((tx.read(StoreKeys.sessionLogoutPending) == nil) == acknowledged)
                }
                await server.acknowledge()
                try await waitForAck(store)
            }
        }
    }

    static func checkLogoutWriteRecovery() async throws {
        for failures in [1, 2] {
            for cause: SessionEndCause in [.voluntary, .deletedGuest] {
                let store = try setup()
                try store.commit { $0.write(StoreKeys.guestAutoResume, "true") }
                let lifecycle = SessionLifecycle()
                let server = LogoutServer()
                let queue = LogoutQueue(store: store, history: SessionHistory()) { token in
                    precondition(token == "original")
                    return await server.receive()
                }
                store.failCommits(failures)
                let queued = try await queue.enqueue(cause == .voluntary ? nil : account,
                                                     accessToken: nil, ticket: 0,
                                                     lifecycle: lifecycle, cause: cause)
                precondition(queued == (failures == 1))
                if queued {
                    precondition(store.value(StoreKeys.sessionLogoutPending) != nil)
                    precondition(store.value(StoreKeys.signOutInProgress) == cause.rawValue)
                    precondition(store.value(StoreKeys.guestAutoResume) == nil)
                } else {
                    // A queued restoration, even a no-op, cannot erase the
                    // only remaining record of the user's logout.
                    do {
                        try lifecycle.activate(0) {}
                        preconditionFailure("Rebound the admission awaiting purge")
                    } catch let error as BridgeError {
                        precondition(error.code == "session_logout_pending")
                    }
                    do {
                        _ = try lifecycle.beginSwitch(0)
                        preconditionFailure("Switched accounts while awaiting purge")
                    } catch let error as BridgeError {
                        precondition(error.code == "session_logout_pending")
                    }
                }
                lifecycle.beginEnd(cause)
                let recovered = try lifecycle.purgeSession(lifecycle.termination!, in: store, stopped: true)
                precondition(recovered == !queued)
                precondition(store.value(StoreKeys.sessionLogoutPending) != nil)
                precondition(store.value(current) == nil && store.value(StoreKeys.guestAutoResume) == nil)
                precondition(lifecycle.finish(stopError: nil, storageError: nil).complete)
                // Reopen the same account with a different grant before the
                // server acknowledges the original logout.
                let replacement = original.replacingOccurrences(of: "original", with: "replacement")
                try lifecycle.activate(lifecycle.ticket()) {
                    try store.commit {
                        $0.write(StoreKeys.activeUser, account)
                        $0.write(current, replacement)
                    }
                }
                if recovered { await queue.resume() }
                await server.acknowledge()
                for _ in 0..<100 {
                    if store.value(StoreKeys.sessionLogoutPending) == nil { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                precondition(store.value(StoreKeys.sessionLogoutPending) == nil)
                precondition(store.value(StoreKeys.signOutInProgress) == nil)
                precondition(store.value(current) == replacement)
                lifecycle.beginEnd(.expired)
                let repeated = try lifecycle.purgeSession(lifecycle.termination!, in: store, stopped: true)
                precondition(!repeated && store.value(StoreKeys.sessionLogoutPending) == nil)
            }
        }
    }

    static func checkRenewalAcrossExpiry() async throws {
        let grant = SessionGrant(.refresh, stored: #"{"refresh_token":"old","refresh_expires_at":"2020-01-01T12:00:00Z"}"#)!
        for status in [0, 200, 401, 503] {
            let store = try setup()
            let request = try PendingRenewal(grant)
            try store.commit {
                $0.write(refresh, grant.encoded)
                if status != 0 { $0.write(pending, request.encoded) }
            }
            var calls = 0
            let renewal = SessionRenewal(store: store, lifecycle: SessionLifecycle(),
                                         history: SessionHistory()) { saved, _ in
                calls += 1
                precondition(status != 0 && saved.encoded == request.encoded)
                return reply(status, json: issued)
            }
            do {
                let answer = try await renewal.renew(account, ticket: 0, upgrade: false, force: false, refused: nil)
                precondition(status == 200 && answer["state"] as? String == "renewable")
                precondition(SessionGrant(.refresh, stored: store.value(refresh))?.token == "grant")
            } catch let error as BridgeError {
                let expected = [0: "session_refresh_expired", 401: "session_unauthorized", 503: "session_renewal_unavailable"]
                precondition(error.code == expected[status])
            }
            precondition(calls == (status == 0 ? 0 : 1))
            if status == 503 { checkDelayed(request, in: store) }
            else { precondition(store.value(pending) == nil) }
        }
    }

    static func checkRetryDeadline() async throws {
        let old = #"{"refresh_token":"old","refresh_expires_at":"2035-09-10T12:00:00Z"}"#
        for header in ["60", "Sun, 01 Jan 2023 00:01:00 GMT"] {
            for restart in [false, true] {
                let store = try setup()
                let request = try PendingRenewal(SessionGrant(.refresh, stored: old)!)
                // Pre-update records have exactly the three request fields.
                try store.commit {
                    $0.write(refresh, old)
                    $0.write(pending, request.encoded)
                }
                let date = Date(timeIntervalSince1970: 1_800_000_000.25)
                let start = ContinuousClock().now
                var elapsed = 0
                var sends = 0
                func makeClient() -> SessionRenewal {
                    SessionRenewal(store: store, lifecycle: SessionLifecycle(), history: SessionHistory(),
                                   retryClock: {
                        (date.addingTimeInterval(TimeInterval(elapsed)), start.advanced(by: .seconds(elapsed)))
                    }) { replay, active in
                        precondition(active() && replay.requestBody == request.requestBody)
                        precondition(replay.route == request.route && replay.token == request.token)
                        sends += 1
                        return sends == 1 ? reply(429, retry: header) : reply(200, json: issued)
                    }
                }
                var client = makeClient()
                for second in [0, 59, 60] {
                    elapsed = second
                    if restart && second > 0 { client = makeClient() }
                    do {
                        let result = try await client.renew(account, ticket: 0, upgrade: false,
                                                            force: true, refused: nil)
                        precondition(second == 60 && result["state"] as? String == "renewable")
                        precondition(sends == 2 && store.value(pending) == nil)
                    } catch let error as BridgeError {
                        precondition(second < 60 && sends == 1)
                        precondition(error.code == "session_renewal_unavailable")
                        precondition(error.details?["retry_after_seconds"] as? Int == 60 - second)
                        let owed = PendingRenewal(stored: store.value(pending)!)!
                        precondition(owed.retryNotBefore == date.addingTimeInterval(60))
                        checkDelayed(request, in: store)
                    }
                }
            }
        }
    }

    static func checkRetryOwnership() async throws {
        let store = try setup()
        let lifecycle = SessionLifecycle()
        var sends = 0
        let replacement = original.replacingOccurrences(of: "original", with: "replacement")
        let client = SessionRenewal(store: store, lifecycle: lifecycle, history: SessionHistory()) { request, _ in
            sends += 1
            precondition(store.value(pending) == request.encoded)
            if sends == 1 { return reply(503, retry: "60") }
            precondition(request.token == "replacement")
            return sends == 2 ? reply(429, retry: "1") : reply(200, json: issued)
        }
        do {
            _ = try await client.renew(account, ticket: 0, upgrade: true, force: false, refused: nil)
            preconditionFailure("Ignored a 503 delay")
        } catch let error as BridgeError {
            precondition(error.code == "session_renewal_unavailable" && sends == 1)
        }
        try store.commit {
            $0.remove(pending)
            $0.write(current, replacement)
        }
        // A new login on the same account has its own gate. A short wait
        // followed by an automatic retry still commits against the saved request.
        let result = try await client.renew(account, ticket: 0, upgrade: true, force: false, refused: nil)
        precondition(result["state"] as? String == "renewable" && sends == 3 && store.value(pending) == nil)

        let stale = SessionRenewal(store: store, lifecycle: lifecycle, history: SessionHistory()) { _, _ in
            try! store.commit {
                $0.remove(pending)
                $0.remove(refresh)
                $0.write(current, original)
            }
            return reply(429, retry: "60")
        }
        do {
            _ = try await stale.renew(account, ticket: 0, upgrade: false, force: true, refused: nil)
            preconditionFailure("Restored another login's delayed request")
        } catch let error as BridgeError {
            precondition(error.code == "session_operation_cancelled")
            precondition(store.value(pending) == nil && store.value(current) == original)
        }

        var retries = 0
        let interrupted = SessionRenewal(store: store, lifecycle: lifecycle, history: SessionHistory()) { _, _ in
            retries += 1
            try! store.commit {
                $0.remove(pending)
                $0.write(current, replacement)
            }
            return nil
        }
        do {
            _ = try await interrupted.renew(account, ticket: 0, upgrade: true, force: false, refused: nil)
            preconditionFailure("Resent a request retired by a new login")
        } catch let error as BridgeError {
            precondition(retries == 1 && error.code == "session_operation_cancelled")
            precondition(store.value(pending) == nil && store.value(current) == replacement)
        }
    }

    static func checkRefusals() async throws {
        let store = try setup()
        let lifecycle = SessionLifecycle()
        let history = SessionHistory()
        let classic = SessionRenewal(store: store, lifecycle: lifecycle, history: history) { _, _ in reply(404) }
        let answer = try await classic.renew(account, ticket: 0, upgrade: true, force: false, refused: nil)
        precondition(answer["state"] as? String == "classic" && store.value(pending) == nil)
        let refused = SessionRenewal(store: store, lifecycle: lifecycle, history: history) { _, _ in reply(401) }
        do {
            _ = try await refused.renew(account, ticket: 0, upgrade: true, force: false, refused: nil)
            preconditionFailure("Adopted a refused access")
        } catch let error as BridgeError {
            precondition(error.code == "session_unauthorized" && store.value(pending) == nil)
        }
        let stale = SessionRenewal(store: store, lifecycle: lifecycle, history: history) { _, _ in
            lifecycle.beginEnd(.voluntary)
            return reply(200, json: issued)
        }
        do {
            _ = try await stale.renew(account, ticket: 0, upgrade: true, force: false, refused: nil)
            preconditionFailure("Adopted an answer after logout")
        } catch let error as BridgeError {
            precondition(error.code == "session_operation_cancelled" && store.value(current) == original)
        }
    }

    static func checkUpgradeWithoutRoute() async throws {
        let store = try setup()
        let lifecycle = SessionLifecycle()
        let history = SessionHistory()
        // The first send gets no answer; its resend meets a server without the route.
        var sends = 0
        let unanswered = SessionRenewal(store: store, lifecycle: lifecycle, history: history) { request, _ in
            sends += 1
            precondition(request.route == .upgrade && store.value(pending) == request.encoded)
            return sends == 1 ? nil : reply(404)
        }
        let answer = try await unanswered.renew(account, ticket: 0, upgrade: true, force: false, refused: nil)
        precondition(sends == 2 && answer["state"] as? String == "classic")
        precondition(answer["payload"] as? String == original && store.value(pending) == nil)

        // A conversion left owed by an earlier process is resumed, not created.
        let owed = try PendingRenewal(SessionGrant(.access, stored: original)!)
        try store.commit { $0.write(pending, owed.encoded) }
        let resumed = SessionRenewal(store: store, lifecycle: lifecycle, history: history) { request, _ in
            precondition(request.encoded == owed.encoded)
            return reply(404)
        }
        let later = try await resumed.renew(account, ticket: 0, upgrade: false, force: false, refused: nil)
        precondition(later["state"] as? String == "classic" && store.value(pending) == nil)
        precondition(store.value(current) == original)

        // A 404 for a renewal stays transient and keeps the request.
        let grant = SessionGrant(.refresh, stored: #"{"refresh_token":"grant","refresh_expires_at":"2035-09-10T12:00:00Z"}"#)!
        let renewal = try PendingRenewal(grant)
        try store.commit {
            $0.write(refresh, grant.encoded)
            $0.write(pending, renewal.encoded)
        }
        let missing = SessionRenewal(store: store, lifecycle: lifecycle, history: history) { request, _ in
            precondition(request.route == .refresh && request.encoded == renewal.encoded)
            return reply(404)
        }
        do {
            _ = try await missing.renew(account, ticket: 0, upgrade: false, force: false, refused: nil)
            preconditionFailure("Dropped a renewal on 404")
        } catch let error as BridgeError {
            precondition(error.code == "session_renewal_unavailable")
            checkDelayed(renewal, in: store)
        }
    }

    static func checkDelayed(_ request: PendingRenewal, in store: SecureStore) {
        var saved = PendingRenewal(stored: store.value(pending)!)!
        precondition(saved.retryNotBefore != nil)
        saved.retryNotBefore = nil
        precondition(saved.encoded == request.encoded)
    }
}
