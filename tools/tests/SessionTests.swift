import Foundation

/// Replace StorePersistence.swift with an in-memory backing for this test
/// executable. Slot layout, transaction mutations and purge run unchanged.
extension SecureStore {
    private static let lock = NSLock()
    private static var data = Transaction()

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
        Self.data = staging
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
        try checkRecords()
        try await checkReplayAndLogout()
        try await checkRefusals()
        print("Session checks passed")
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
        let first = SessionRenewal(store: store, lifecycle: lifecycle, history: history) { request, active in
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
        let next = SessionRenewal(store: store, lifecycle: lifecycle, history: history) { request, _ in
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
}
