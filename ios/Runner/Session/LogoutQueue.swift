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
    private var unsaved: [Entry] = []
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
            let account = try store.read(StoreKeys.activeUser)
            if let named, named != account { throw BridgeError.invalidArguments }
            guard cause == .voluntary ||
                    (named != nil && (cause == .deletedGuest || cause == .deletedAccount)) else {
                throw BridgeError.invalidArguments
            }
            let entries = tokens(account, accessToken: accessToken)
            let durable = synchronize(adding: entries, signingOut: cause).durable
            resume()
            return durable && !entries.isEmpty
        }
    }

    private func tokens(_ account: String?, accessToken: String?) -> [Entry] {
        var result: [Entry] = []
        if let account {
            let refresh: String?
            do { refresh = try store.read(StoreKeys.accountSessionRefresh(account)) }
            catch { refresh = "" }
            if let refresh {
                if let grant = SessionGrant(.refresh, stored: refresh) {
                    return [Entry(token: grant.token, grant: .refresh)]
                }
                if let known = history.refreshToken(account) {
                    result.append(Entry(token: known, grant: .refresh))
                }
            }
        }
        if let accessToken, SessionGrant.validToken(accessToken) {
            result.append(Entry(token: accessToken, grant: .access))
        }
        if let account, let raw = try? store.read(StoreKeys.accountSession(account)),
           let stored = SessionGrant(.access, stored: raw), stored.token != accessToken {
            result.append(Entry(token: stored.token, grant: .access))
        }
        // Before /me binds a registered admission, Dart may not have been
        // able to read even its pending payload at launch. This payload has
        // an extra admission field, unlike the stored two-field grant.
        if account == nil, let raw = try? store.read(StoreKeys.pendingSession),
           let fields = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
           let stored = SessionGrant(.access, object: fields, issued: false), stored.token != accessToken {
            result.append(Entry(token: stored.token, grant: .access))
        }
        return result
    }

    private func bounded(_ entries: [Entry]) -> [Entry] {
        var seen = answered
        return Array(entries.filter { seen.insert($0.token).inserted }.suffix(8))
    }

    // Merge additions and acknowledgements with a fresh transaction, so an
    // enqueue while the sender awaits a response can never be lost.
    private func synchronize(adding additions: [Entry] = [], signingOut: SessionEndCause? = nil)
        -> (owed: [Entry], durable: Bool) {
        var owed = bounded(unsaved + additions)
        do {
            try store.commit { tx in
                let slot = StoreKeys.sessionLogoutPending
                let stored = tx.read(slot).flatMap(Entry.decode) ?? []
                owed = bounded(stored + unsaved + additions)
                // Only a new sign-out, never a retry of an old delivery, can
                // close the local session. The marker survives a server ack.
                if let signingOut {
                    // A joining sign-out cannot weaken an accepted deletion.
                    let previous = tx.read(StoreKeys.signOutInProgress)
                    if previous != SessionEndCause.deletedGuest.rawValue &&
                        (previous != SessionEndCause.deletedAccount.rawValue || signingOut == .deletedGuest) {
                        tx.write(StoreKeys.signOutInProgress, signingOut.rawValue)
                    }
                    tx.remove(StoreKeys.guestAutoResume)
                }
                if owed.isEmpty { tx.remove(slot) }
                else { tx.write(slot, try Entry.encode(owed)) }
            }
            unsaved.removeAll()
            answered.removeAll()
            return (owed, true)
        } catch {
            // A temporarily inaccessible file is never overwritten or deleted.
            unsaved = owed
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
