import Foundation

final class SessionModule: SessionAccess, VpnMethodModule {
    let lifecycle = SessionLifecycle()
    weak var tunnel: TunnelSessionHooks?

    private let store: SecureStore
    private let history = SessionHistory()
    private let renewal: SessionRenewal
    private let logouts: LogoutQueue
    private let worker = DispatchQueue(label: "com.fuzevpn.ios.sessions", qos: .userInitiated)
    private let endLock = NSLock()
    private var ending: [BridgeReply] = []

    init(store: SecureStore) {
        self.store = store
        renewal = SessionRenewal(store: store, lifecycle: lifecycle, history: history)
        logouts = LogoutQueue(store: store, history: history)
        Task { [logouts] in await logouts.resume() }
    }

    var methods: [String: VpnMethodHandler] {
        [
            "storageWriteAccountSession": writeAccount,
            "storageReplaceGuestSession": replaceGuest,
            "storageClearSession": clearSession,
            "storageResetCorruptStore": clearSession,
            "sessionUpgrade": renew,
            "sessionEnsureFresh": renew,
            "sessionLogout": logout
        ]
    }

    func requireCurrent(accountId: String, deviceId: String?) throws {
        try lifecycle.current(lifecycle.ticket()) {
            try store.snapshot { tx in
                try tx.requireSession(accountId)
                guard let deviceId else { return }
                guard tx.read(StoreKeys.currentDevice(accountId)) == deviceId else { throw BridgeError.cancelled }
                guard let access = SessionGrant(.access, stored: tx.read(StoreKeys.accountSession(accountId))) else {
                    throw BridgeError("system_vpn_resume_session_invalid")
                }
                if history.expired(accountId, access) {
                    let raw = tx.read(StoreKeys.accountSessionRefresh(accountId))
                    guard let grant = SessionGrant(.refresh, stored: raw), !history.expired(accountId, grant) else {
                        throw BridgeError("system_vpn_resume_session_invalid")
                    }
                }
            }
        }
    }

    private func writeAccount(_ call: BridgeCall, _ reply: BridgeReply) {
        let received = ContinuousClock().now
        let ticket = lifecycle.ticket()
        worker.async { [self] in
            do {
                let admission = try SessionAdmission(call, received: received)
                let transition: UInt64? = try lifecycle.mutate(ticket) {
                    if let previous = try store.read(StoreKeys.activeUser), previous != admission.account {
                        return try lifecycle.beginSwitch(ticket)
                    }
                    let reopening = lifecycle.termination != nil
                    try lifecycle.activate(ticket) {
                        try save(admission, replacingGuest: false)
                    }
                    if reopening {
                        // Keep this notification ordered with a concurrent end.
                        endLock.lock()
                        if lifecycle.isCurrent(ticket) { tunnel?.sessionTerminationChanged(nil) }
                        endLock.unlock()
                    }
                    return nil
                }
                guard let transition else {
                    reply.success(nil)
                    return
                }
                stop { [self] error in
                    worker.async { [self] in
                        do {
                            try lifecycle.finishSwitch(transition) {
                                if let error { throw BridgeError(error) }
                                try save(admission, replacingGuest: false)
                            }
                            reply.success(nil)
                        } catch { reply.failure(error) }
                    }
                }
            } catch { reply.failure(error) }
        }
    }

    private func replaceGuest(_ call: BridgeCall, _ reply: BridgeReply) {
        let received = ContinuousClock().now
        let ticket = lifecycle.ticket()
        worker.async { [self] in
            do {
                let admission = try SessionAdmission(call, received: received)
                try lifecycle.current(ticket) {
                    try lifecycle.checkRestoration()
                    try save(admission, replacingGuest: true)
                }
                reply.success(nil)
            } catch { reply.failure(error) }
        }
    }

    private func save(_ admission: SessionAdmission, replacingGuest: Bool) throws {
        let account = admission.account
        let payload = admission.payload
        var saved = false
        try store.commit { tx in
            // Do not change the account a durable sign-out must still purge.
            try tx.checkRestoration()
            let active = tx.read(StoreKeys.activeUser)
            let current = StoreKeys.accountSession(account)
            let refresh = StoreKeys.accountSessionRefresh(account)
            let stored = tx.read(current)
            if replacingGuest { try tx.requireSession(account) }
            // A Dart read that predates a native rotation must not restore a
            // retired access token or separate the new pair.
            if active == account, tx.read(refresh) != nil, let stored,
               history.keepPair(account, incoming: payload, stored: stored) {
                return
            }
            // Stopping the previous tunnel may have used up the remaining lifetime.
            if let deadline = admission.deadline, deadline <= ContinuousClock().now {
                throw BridgeError("system_vpn_resume_session_invalid")
            }
            if let active, active != account {
                tx.clearDeviceProfiles(active)
                tx.remove(StoreKeys.activeTunnel)
                tx.remove(StoreKeys.pendingTunnel)
                tx.remove(StoreKeys.automaticDiagnostics)
            }
            if stored != payload || replacingGuest {
                tx.remove(refresh)
                tx.remove(StoreKeys.accountSessionRenewalPending(account))
                tx.remove(StoreKeys.systemVpnResume)
            }
            tx.write(current, payload)
            tx.write(StoreKeys.activeUser, account)
            tx.remove(StoreKeys.pendingSession)
            saved = true
        }
        if saved { history.remember(admission) }
    }

    private func renew(_ call: BridgeCall, _ reply: BridgeReply) {
        let ticket = lifecycle.ticket()
        Task {
            do {
                let upgrade = call.method == "sessionUpgrade"
                let force = try upgrade ? false : call.optionalBool("force") ?? false
                let refused = try upgrade ? nil : call.optionalString("refused_access_token")
                if let refused, !force || !SessionGrant.validToken(refused) { throw BridgeError.invalidArguments }
                let (account, pending) = try lifecycle.mutate(ticket) { try binding(call) }
                guard let account else {
                    reply.success(["state": "classic", "payload": pending as Any? ?? NSNull()] as [String: Any])
                    return
                }
                let result = try await renewal.renew(account, ticket: ticket, upgrade: upgrade,
                                                     force: force, refused: refused)
                try lifecycle.check(ticket)
                reply.success(result)
            } catch { reply.failure(error) }
        }
    }

    private func binding(_ call: BridgeCall) throws -> (String?, String?) {
        let named = try call.optionalString("account_id")
        return try store.snapshot { tx in
            let account = tx.read(StoreKeys.activeUser)
            if let named, named != account { throw BridgeError.invalidArguments }
            return (account, account == nil ? tx.read(StoreKeys.pendingSession) : nil)
        }
    }

    private func logout(_ call: BridgeCall, _ reply: BridgeReply) {
        let ticket = lifecycle.ticket()
        Task {
            do {
                let token = try call.optionalString("access_token")
                let account = try call.optionalString("account_id")
                let queued = try await logouts.enqueue(account, accessToken: token, ticket: ticket,
                                                       lifecycle: lifecycle, cause: SessionEndCause(call))
                reply.success(["logout": queued ? "queued" : "unsent"])
            } catch { reply.failure(error) }
        }
    }

    private func stop(_ completion: @escaping (String?) -> Void) {
        guard let tunnel else {
            completion("tunnel_stop_timeout")
            return
        }
        tunnel.stopForSessionEnd(completion: completion)
    }

    private func clearSession(_ call: BridgeCall, _ reply: BridgeReply) {
        let reset = call.method == "storageResetCorruptStore"
        endLock.lock()
        do {
            if reset {
                try lifecycle.beginStorageReset(call)
            } else {
                lifecycle.beginEnd(try SessionEndCause(call))
            }
        } catch {
            endLock.unlock()
            reply.failure(error)
            return
        }
        let first = ending.isEmpty
        ending.append(reply)
        if first { tunnel?.sessionTerminationChanged(lifecycle.termination?.map) }
        endLock.unlock()
        guard first else { return }
        stop { [self] error in
            worker.async { self.settleEnd(stopError: error, reset: reset) }
        }
    }

    private func settleEnd(stopError: String?, reset: Bool) {
        // A normal session purge still runs after a failed stop. Replacing the
        // entire store requires a fresh stop confirmation after the dialog.
        var target = lifecycle.termination ?? SessionTermination()
        let stopped = stopError == nil
        var storageError = reset && !stopped
            ? "secure_storage_corrupt"
            : purge(target, stopped: stopped, reset: reset)
        endLock.lock()
        // A deletion can join while a voluntary purge is already writing. The
        // account that purge ended is recorded: its pointer is already gone.
        // A stronger guest cleanup may also join during the second commit.
        while storageError == nil, let joined = lifecycle.joinedPurge(after: target) {
            endLock.unlock()
            target = joined
            storageError = purge(target, stopped: stopped)
            endLock.lock()
        }
        history.clear()
        let result = lifecycle.finish(stopError: stopError, storageError: storageError).map
        let replies = ending
        ending.removeAll()
        tunnel?.sessionTerminationChanged(result)
        endLock.unlock()
        for reply in replies { reply.success(result) }
    }

    /// A deleted account's scope, keys included, goes only once its tunnel is
    /// confirmed stopped; a retry of the incomplete end still knows the account.
    private func purge(_ termination: SessionTermination, stopped: Bool, reset: Bool = false) -> String? {
        do {
            do {
                if try lifecycle.purgeSession(termination, in: store, stopped: stopped) {
                    Task { [logouts] in await logouts.resume() }
                }
            } catch let error as BridgeError where reset && error.code == "secure_storage_corrupt" {
                // Only a confirmed reset replaces an unreadable envelope, and
                // every account scope with it. A readable one was purged above.
                try store.clearSessionMaterial(guestCleanup: termination.guestCleanup, resetCorruptStorage: true)
                lifecycle.recoverLogoutOnPurge(nil)
            }
            return nil
        } catch {
            return (error as? BridgeError)?.code ?? "secure_storage_write_failed"
        }
    }
}
