import Foundation

/// Independent of the renewal gate and tunnel lifecycle. The queue lives in
/// the sealed store outside the records erased at the end of a session.
actor LogoutQueue {
    private struct Entry {
        let token: String
        let grant: SessionGrant.Kind

        static func decode(_ raw: String) -> [Entry]? {
            guard let array = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: String]]
            else { return nil }
            var result: [Entry] = []
            for item in array {
                guard item.count == 2, let token = item["token"], SessionGrant.validToken(token),
                      let kind = item["grant"], let grant = SessionGrant.Kind(rawValue: kind)
                else { return nil }
                result.append(Entry(token: token, grant: grant))
            }
            return result
        }

        static func encode(_ entries: [Entry]) throws -> String {
            let array = entries.map { ["token": $0.token, "grant": $0.grant.rawValue] }
            let data = try JSONSerialization.data(withJSONObject: array, options: [.sortedKeys, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self)
        }
    }

    private let store: SecureStore
    private let history: SessionHistory
    private let deliver: (String) async -> Int?
    private var answered: Set<String> = []
    private var sending = false
    private var due = false
    private var timer: Task<Void, Never>?
    private var failures = 0

    init(store: SecureStore, history: SessionHistory,
         deliver: @escaping (String) async -> Int? = SessionRenewalAPI.logout) {
        self.store = store
        self.history = history
        self.deliver = deliver
    }

    func enqueue(_ named: String?, accessToken: String?, ticket: UInt64,
                 lifecycle: SessionLifecycle, cause: SessionEndCause = .voluntary) throws -> Bool {
        // Resolve the account on this side of the actor hop. A delayed call
        // from the previous session cannot enqueue a subsequent login's grant.
        try lifecycle.mutate(ticket) {
            guard cause == .voluntary ||
                    (named != nil && (cause == .deletedGuest || cause == .deletedAccount)) else {
                throw BridgeError.invalidArguments
            }
            // Read the binding and grants in the same transaction that records
            // the end. A failed commit must retry the cause as well as delivery.
            let record: SessionLifecycle.LogoutRecovery = { [history] tx in
                let account = tx.read(StoreKeys.activeUser)
                if let named, named != account { throw BridgeError.invalidArguments }
                let previous = tx.read(StoreKeys.signOutInProgress)
                if previous != SessionEndCause.deletedGuest.rawValue &&
                    (previous != SessionEndCause.deletedAccount.rawValue || cause == .deletedGuest) {
                    tx.write(StoreKeys.signOutInProgress, cause.rawValue)
                }
                tx.remove(StoreKeys.guestAutoResume)
                // An earlier enqueue may already have been acknowledged.
                guard previous == nil else { return true }
                let entries = Self.tokens(account, accessToken: accessToken, in: tx, history: history)
                guard !entries.isEmpty else { return false }
                let slot = StoreKeys.sessionLogoutPending
                let stored = tx.read(slot).flatMap(Entry.decode) ?? []
                tx.write(slot, try Entry.encode(Self.bounded(stored + entries)))
                return true
            }
            for attempt in 0...1 {
                do {
                    var queued = false
                    try store.commit { queued = try record(&$0) }
                    lifecycle.recoverLogoutOnPurge(nil)
                    resume()
                    return queued
                } catch let error as BridgeError where error.code == "invalid_arguments" {
                    throw error
                } catch {
                    if attempt == 1 { lifecycle.recoverLogoutOnPurge(record) }
                }
            }
            return false
        }
    }

    private static func tokens(_ account: String?, accessToken: String?,
                               in tx: SecureStore.Transaction, history: SessionHistory) -> [Entry] {
        var result: [Entry] = []
        if let account, let refresh = tx.read(StoreKeys.accountSessionRefresh(account)) {
            if let grant = SessionGrant(.refresh, stored: refresh) {
                return [Entry(token: grant.token, grant: .refresh)]
            }
            if let known = history.refreshToken(account) {
                result.append(Entry(token: known, grant: .refresh))
            }
        }
        if let accessToken, SessionGrant.validToken(accessToken) {
            result.append(Entry(token: accessToken, grant: .access))
        }
        if let account, let raw = tx.read(StoreKeys.accountSession(account)),
           let stored = SessionGrant(.access, stored: raw), stored.token != accessToken {
            result.append(Entry(token: stored.token, grant: .access))
        }
        // Before /me binds a registered admission, Dart may not have been
        // able to read even its pending payload at launch. This payload has
        // an extra admission field, unlike the stored two-field grant.
        if account == nil, let raw = tx.read(StoreKeys.pendingSession),
           let fields = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
           let stored = SessionGrant(.access, object: fields, issued: false), stored.token != accessToken {
            result.append(Entry(token: stored.token, grant: .access))
        }
        return result
    }

    private static func bounded(_ entries: [Entry], excluding answered: Set<String> = []) -> [Entry] {
        var seen = answered
        return Array(entries.filter { seen.insert($0.token).inserted }.suffix(8))
    }

    // Merge additions and acknowledgements with a fresh transaction, so an
    // enqueue while the sender awaits a response can never be lost.
    private func synchronize() -> (owed: [Entry], durable: Bool) {
        var owed: [Entry] = []
        do {
            try store.commit { tx in
                let slot = StoreKeys.sessionLogoutPending
                let stored = tx.read(slot).flatMap(Entry.decode) ?? []
                owed = Self.bounded(stored, excluding: answered)
                if owed.isEmpty { tx.remove(slot) }
                else { tx.write(slot, try Entry.encode(owed)) }
            }
            answered.removeAll()
            return (owed, true)
        } catch {
            // A temporarily inaccessible file is never overwritten or deleted.
            return (owed, false)
        }
    }

    func resume() {
        timer?.cancel()
        timer = nil
        if sending {
            due = true
            return
        }
        sending = true
        Task { await send() }
    }

    private func send() async {
        defer { sending = false }
        repeat {
            due = false
            let (owed, durable) = synchronize()
            if owed.isEmpty && durable {
                failures = 0
                return
            }
            var retry = !durable
            for entry in owed {
                if let status = await deliver(entry.token),
                   (200...299).contains(status) || status == 401 {
                    answered.insert(entry.token)
                    if !synchronize().durable { retry = true }
                } else {
                    retry = true
                }
            }
            if due { continue }
            if !retry {
                failures = 0
                return
            }
            let delay = min(300, 5 << failures)
            failures = min(failures + 1, 6)
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
                await self?.resume()
            }
        } while due
    }
}
