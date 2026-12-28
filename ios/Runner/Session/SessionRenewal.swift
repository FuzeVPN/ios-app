import Foundation

/// This information lives only as long as the process does. Accessing it from
/// logout or a Dart session write must never wait for an HTTP round trip.
final class SessionHistory {
    private struct Pair {
        let access: String
        let refresh: String
        let accessDeadline: ContinuousClock.Instant
        let refreshDeadline: ContinuousClock.Instant
    }

    private let lock = NSLock()
    private var clocks: [String: Pair] = [:]
    private var retired: [String: [String]] = [:]
    private var admission: (account: String, access: SessionGrant, deadline: ContinuousClock.Instant)?

    /// Only the active account can use this in-process clock. Rebinding the
    /// same access during profile restoration must not restart its lifetime.
    func remember(_ incoming: SessionAdmission) {
        lock.lock()
        defer { lock.unlock() }
        if let prior = admission, prior.account == incoming.account, prior.access == incoming.access {
            guard let deadline = incoming.deadline, deadline < prior.deadline else { return }
        }
        admission = incoming.deadline.map { (incoming.account, incoming.access, $0) }
    }

    func remember(_ account: String, previous: String, access: SessionGrant,
                  refresh: SessionGrant, response: RenewalResponse) {
        lock.lock()
        defer { lock.unlock() }
        if admission?.account == account { admission = nil }
        clocks[account] = Pair(
            access: access.token, refresh: refresh.token,
            accessDeadline: response.received.advanced(by: access.expiry.lifetime(since: response.serverTime)),
            refreshDeadline: response.received.advanced(by: refresh.expiry.lifetime(since: response.serverTime))
        )
        retired[account] = Array((retired[account, default: []] + [previous]).suffix(4))
    }

    func refreshToken(_ account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return clocks[account]?.refresh
    }

    func keepPair(_ account: String, incoming: String, stored: String) -> Bool {
        if incoming.utf8.elementsEqual(stored.utf8) { return true }
        lock.lock()
        let stale = retired[account]?.contains(incoming) == true
        lock.unlock()
        if stale { return true }
        guard let new = SessionGrant(.access, stored: incoming),
              let old = SessionGrant(.access, stored: stored) else { return false }
        return new.expiry < old.expiry
    }

    func expired(_ account: String, _ grant: SessionGrant, margin: Duration = .zero) -> Bool {
        lock.lock()
        let pair = clocks[account]
        let current = admission
        lock.unlock()
        let deadline = ContinuousClock().now.advanced(by: margin)
        if let pair {
            switch grant.kind {
            case .access where pair.access == grant.token: return deadline >= pair.accessDeadline
            case .refresh where pair.refresh == grant.token: return deadline >= pair.refreshDeadline
            default: break
            }
        }
        if let current, current.account == account, current.access == grant {
            return deadline >= current.deadline
        }
        return grant.expiry.lifetime(since: Date()) <= margin
    }

    func clear() {
        lock.lock()
        admission = nil
        clocks.removeAll()
        retired.removeAll()
        lock.unlock()
    }
}

/// Actor isolation alone permits another call to start while transport awaits.
/// Admit one exchange at a time, keeping storage and session locks out of HTTP.
actor SessionRenewal {
    typealias Transport = (PendingRenewal, @escaping () -> Bool) async -> RenewalResponse?
    typealias RetryClock = () -> (date: Date, instant: ContinuousClock.Instant)

    private let store: SecureStore
    private let lifecycle: SessionLifecycle
    private let history: SessionHistory
    private let transport: Transport
    private let retryClock: RetryClock
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var gates: [String: (requestID: String, until: ContinuousClock.Instant, failures: Int)] = [:]
    private static let invalid = BridgeError("session_renewal_invalid")

    private struct Send {
        var pending: PendingRenewal
        var raw: String
        let created: Bool
    }

    private enum Plan {
        case done(String, renewable: Bool)
        case send(Send)
    }

    private enum Outcome {
        case renewed(SessionGrant, SessionGrant, RenewalResponse, replayed: Bool)
        case unknown, conflict, unauthorized, invalid
    }

    init(store: SecureStore, lifecycle: SessionLifecycle, history: SessionHistory,
         transport: @escaping Transport = SessionRenewalAPI.rotate) {
        self.init(store: store, lifecycle: lifecycle, history: history,
                  retryClock: { (Date(), ContinuousClock().now) }, transport: transport)
    }

    init(store: SecureStore, lifecycle: SessionLifecycle, history: SessionHistory,
         retryClock: @escaping RetryClock, transport: @escaping Transport) {
        self.store = store
        self.lifecycle = lifecycle
        self.history = history
        self.retryClock = retryClock
        self.transport = transport
    }

    private func acquire() async {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            busy = true
        }
    }

    private func release() {
        if waiting.isEmpty { busy = false }
        else { waiting.removeFirst().resume() }
    }

    func renew(_ account: String, ticket: UInt64, upgrade: Bool, force: Bool,
               refused: String?) async throws -> [String: Any] {
        await acquire()
        defer { release() }
        var restarted = false
        var followedUp = false
        while true {
            let plan = try prepare(account, ticket: ticket, upgrade: upgrade,
                                   refreshNow: force || followedUp, serverDecides: force && !followedUp,
                                   refused: refused)
            var send: Send
            switch plan {
            case let .done(raw, renewable):
                return ["state": renewable ? "renewable" : "classic", "payload": raw]
            case let .send(request):
                send = request
            }
            let outcome = try await exchange(account, send: &send, ticket: ticket)
            let answer = try commit(account, ticket: ticket, send: send, outcome: outcome)
            guard let answer else {
                if restarted {
                    if case .unauthorized = outcome { throw BridgeError("session_unauthorized") }
                    throw BridgeError.cancelled
                }
                restarted = true
                continue
            }
            if case let .renewed(access, _, response, replayed) = outcome,
               replayed && !followedUp && access.expiry.lifetime(since: response.serverTime) <= .zero {
                // A replay can legitimately return the original, already expired pair.
                followedUp = true
                continue
            }
            return answer
        }
    }

    private func prepare(_ account: String, ticket: UInt64, upgrade: Bool, refreshNow: Bool,
                         serverDecides: Bool, refused: String?) throws -> Plan {
        try lifecycle.current(ticket) {
            var plan: Plan?
            try store.commit { tx in
                try tx.requireSession(account)
                guard let raw = tx.read(StoreKeys.accountSession(account)),
                      let access = SessionGrant(.access, stored: raw) else { throw Self.invalid }
                let refreshRaw = tx.read(StoreKeys.accountSessionRefresh(account))
                let refresh = SessionGrant(.refresh, stored: refreshRaw)
                if refreshRaw != nil && refresh == nil { throw Self.invalid }
                let slot = StoreKeys.accountSessionRenewalPending(account)
                if let original = tx.read(slot) {
                    // Making a different request for the same grant invalidates the session.
                    guard let pending = PendingRenewal(stored: original) else { throw Self.invalid }
                    if pending.matches(access: access, refresh: refresh) {
                        // The server may already have renewed this grant. Only
                        // its response to the saved operation can settle that.
                        plan = .send(Send(pending: pending, raw: original, created: false))
                        return
                    }
                    tx.remove(slot)
                }
                if let refresh {
                    let superseded = serverDecides && refused != nil && refused != access.token
                    let rotate = refreshNow && !superseded
                    if upgrade && !rotate {
                        plan = .done(raw, renewable: true)
                        return
                    }
                    if (!serverDecides || superseded) && history.expired(account, refresh) {
                        throw BridgeError("session_refresh_expired")
                    }
                    if !rotate && !history.expired(account, access, margin: .seconds(300)) {
                        plan = .done(raw, renewable: true)
                        return
                    }
                } else if !upgrade {
                    plan = .done(raw, renewable: false)
                    return
                }
                let pending = try PendingRenewal(refresh ?? access)
                let encoded = pending.encoded
                tx.write(slot, encoded)
                plan = .send(Send(pending: pending, raw: encoded, created: true))
            }
            guard let plan else { throw Self.invalid }
            return plan
        }
    }

    /// Nil means another login changed this session while the request was in flight.
    private func commit(_ account: String, ticket: UInt64, send: Send,
                        outcome: Outcome) throws -> [String: Any]? {
        try lifecycle.current(ticket) {
            var answer: [String: Any]?
            var previous: String?
            var failure: BridgeError?
            try store.commit { tx in
                try tx.requireSession(account)
                let currentSlot = StoreKeys.accountSession(account)
                let refreshSlot = StoreKeys.accountSessionRefresh(account)
                let pendingSlot = StoreKeys.accountSessionRenewalPending(account)
                guard let raw = tx.read(currentSlot) else { throw BridgeError.cancelled }
                let refreshRaw = tx.read(refreshSlot)
                let pendingMatches = tx.read(pendingSlot) == send.raw
                switch outcome {
                case .unknown, .conflict:
                    if pendingMatches { tx.remove(pendingSlot) }
                    let renewable: Bool
                    if case .conflict = outcome { renewable = refreshRaw != nil }
                    else { renewable = false }
                    answer = ["state": renewable ? "renewable" : "classic", "payload": raw]
                case .invalid:
                    if pendingMatches { tx.remove(pendingSlot) }
                    failure = Self.invalid
                case .unauthorized, .renewed:
                    let storedRefresh = SessionGrant(.refresh, stored: refreshRaw)
                    guard pendingMatches,
                          let access = SessionGrant(.access, stored: raw),
                          refreshRaw == nil || storedRefresh != nil,
                          send.pending.matches(access: access, refresh: storedRefresh) else { return }
                    tx.remove(pendingSlot)
                    if case let .renewed(updated, grant, _, _) = outcome {
                        previous = raw
                        let encoded = updated.encoded
                        tx.write(currentSlot, encoded)
                        tx.write(refreshSlot, grant.encoded)
                        answer = ["state": "renewable", "payload": encoded]
                    } else {
                        failure = BridgeError("session_unauthorized")
                    }
                }
            }
            // A terminal refusal removes the request atomically before throwing.
            if let failure { throw failure }
            if let previous, case let .renewed(access, refresh, response, _) = outcome {
                history.remember(account, previous: previous, access: access, refresh: refresh, response: response)
            }
            return answer
        }
    }

    private func exchange(_ account: String, send: inout Send, ticket: UInt64) async throws -> Outcome {
        // A new login can use the same account. Only the original operation
        // inherits its deadline. Restore the monotonic timer once per launch.
        let id = send.pending.requestID
        if send.created || gates[account]?.requestID != id {
            gates.removeValue(forKey: account)
            if let date = send.pending.retryNotBefore {
                let now = retryClock()
                let remaining = min(86_400, max(0, date.timeIntervalSince(now.date)))
                gates[account] = (id, now.instant.advanced(by: .seconds(remaining)), 0)
            }
        }
        if let wait = blockedFor(account) { throw unavailable(wait) }
        for attempt in 1...2 {
            try lifecycle.check(ticket)
            let response = await transport(send.pending) { [lifecycle] in
                lifecycle.isCurrent(ticket)
            }
            try lifecycle.check(ticket)
            if let response {
                if let outcome = classify(response, route: send.pending.route,
                                          firstSend: send.created && attempt == 1) {
                    gates.removeValue(forKey: account)
                    return outcome
                }
                let failures = min((gates[account]?.failures ?? 0) + 1, 7)
                let delay = response.retryAfter ?? min(60, 1 << (failures - 1))
                let now = retryClock()
                gates[account] = (id, now.instant.advanced(by: .seconds(delay)), failures)
                if response.retryAfter != nil, delay > 0 {
                    let date = now.date.addingTimeInterval(TimeInterval(delay))
                    try saveDeadline(date, account: account, send: &send, ticket: ticket)
                }
            }
            let wait = blockedFor(account)
            guard attempt < 2, (wait ?? 0) <= 3 else { throw unavailable(wait) }
            try await Task.sleep(for: .seconds(max(wait ?? 0, 1)))
            // A replacement on the same account can retire this request
            // during the wait without a cross-account lifecycle transition.
            try lifecycle.current(ticket) {
                guard try store.read(StoreKeys.accountSessionRenewalPending(account)) == send.raw else {
                    throw BridgeError.cancelled
                }
            }
        }
        throw unavailable(nil)
    }

    private func saveDeadline(_ date: Date, account: String, send: inout Send, ticket: UInt64) throws {
        var pending = send.pending
        pending.retryNotBefore = date
        let updated = pending.encoded
        try lifecycle.current(ticket) {
            try store.commit { tx in
                try tx.requireSession(account)
                let slot = StoreKeys.accountSessionRenewalPending(account)
                guard tx.read(slot) == send.raw else { throw BridgeError.cancelled }
                tx.write(slot, updated)
            }
        }
        // A short delay may be retried within this call. Commit against the
        // updated record so a successful retry settles this very operation.
        send.pending = pending
        send.raw = updated
    }

    private func classify(_ response: RenewalResponse, route: PendingRenewal.Route,
                          firstSend: Bool) -> Outcome? {
        switch response.status {
        case 200:
            guard response.noStore, let object = response.object,
                  let access = SessionGrant(.access, object: object, issued: true),
                  let refresh = SessionGrant(.refresh, object: object, issued: true) else { return nil }
            return .renewed(access, refresh, response, replayed: !firstSend)
        case 400: return .invalid
        case 401: return .unauthorized
        // A server without the upgrade route has nothing to replay: a resent
        // conversion must not stay owed forever.
        case 404 where route == .upgrade: return .unknown
        case 409 where route == .upgrade && response.object?["error"] as? String == "session_upgrade_conflict":
            return .conflict
        default: return nil
        }
    }

    private func blockedFor(_ account: String) -> Int? {
        guard let gate = gates[account] else { return nil }
        let remaining = retryClock().instant.duration(to: gate.until)
        guard remaining > .zero else { return nil }
        let parts = remaining.components
        return Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
    }

    private func unavailable(_ delay: Int?) -> BridgeError {
        BridgeError("session_renewal_unavailable", details: delay.map { ["retry_after_seconds": $0] })
    }
}
