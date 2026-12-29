import Foundation

/// Preserves channel ordering without running Keychain or file operations on the main queue.
final class StorageModule: VpnMethodModule {
    private let store: SecureStore
    private let lifecycle: SessionLifecycle
    private let tunnel: TunnelSessionHooks
    private let worker = DispatchQueue(label: "com.fuzevpn.ios.storage", qos: .userInitiated)

    init(store: SecureStore, lifecycle: SessionLifecycle, tunnel: TunnelSessionHooks) {
        self.store = store
        self.lifecycle = lifecycle
        self.tunnel = tunnel
    }

    var methods: [String: VpnMethodHandler] {
        let store = self.store
        return [
            "storageReadSession": sessionRead { snapshot in
                if let account = snapshot.read(StoreKeys.activeUser) {
                    return snapshot.read(StoreKeys.accountSession(account))
                }
                return snapshot.read(StoreKeys.pendingSession)
            },
            "storageReadSessionBinding": sessionRead { snapshot in
                if snapshot.read(StoreKeys.activeUser) != nil { return "account" }
                return snapshot.read(StoreKeys.pendingSession) == nil ? nil : "pending"
            },
            "storageWritePendingSession": mutation { [lifecycle] call, transaction in
                try lifecycle.checkRestoration()
                try transaction.checkRestoration()
                transaction.write(StoreKeys.pendingSession, try StoragePolicies.nonblank(call.string("payload")))
            },

            "storageReadGuestCredential": readCredential(pending: false),
            "storageWriteGuestCredential": writeCredential(pending: false),
            "storageReadPendingGuestCredential": readCredential(pending: true),
            "storageWritePendingGuestCredential": writeCredential(pending: true),
            "storageClearGuestCredentials": mutation { _, transaction in
                transaction.clearGuestCredentials()
            },
            "storageReadGuestAutoResume": operation { _, _ in
                try StoragePolicies.boolean(store.read(StoreKeys.guestAutoResume)) ?? false
            },
            "storageWriteGuestAutoResume": mutation { call, transaction in
                if try call.bool("enabled") {
                    transaction.write(StoreKeys.guestAutoResume, "true")
                } else {
                    transaction.remove(StoreKeys.guestAutoResume)
                }
            },
            "storageReadGuestOnboardingCompleted": operation { call, _ in
                try store.read(StoreKeys.guestOnboardingCompleted(StoragePolicies.checkedAccount(call))) == "true"
            },
            "storageWriteGuestOnboardingCompleted": mutation { call, transaction in
                transaction.write(StoreKeys.guestOnboardingCompleted(try StoragePolicies.checkedAccount(call)), "true")
            },

            "storageReadCurrentDevice": operation { call, _ in
                try store.read(StoreKeys.currentDevice(call.accountId()))
            },
            "storageWriteCurrentDevice": changeDevice(clear: false),
            "storageClearCurrentDevice": changeDevice(clear: true),
            "storageReadAmneziaRelease": operation { call, _ in
                try StoragePolicies.boolean(store.read(StoreKeys.amneziaRelease(call.accountId()))) ?? false
            },
            "storageWriteAmneziaRelease": mutation { call, transaction in
                let account = try call.accountId()
                try transaction.requireSession(account)
                if try call.bool("pending") {
                    transaction.write(StoreKeys.amneziaRelease(account), "true")
                } else {
                    transaction.remove(StoreKeys.amneziaRelease(account))
                }
            },
            "storageReadLocationMigration": operation { call, _ in
                try store.read(StoreKeys.locationMigration(call.accountId(), deviceId: call.deviceId()))
            },
            "storageWriteLocationMigration": mutation { call, transaction in
                let slot = try StoreKeys.locationMigration(call.accountId(), deviceId: call.deviceId())
                transaction.write(slot, try StoragePolicies.nonblank(call.string("payload")))
            },
            "storageClearLocationMigration": mutation { call, transaction in
                transaction.remove(try StoreKeys.locationMigration(call.accountId(), deviceId: call.deviceId()))
            },

            "storageReadStartupPreferences": operation { _, _ in
                try store.snapshot(StoragePolicies.startupPreferences)
            },
            "storageReadThemeMode": preference(StoreKeys.themeMode),
            "storageWriteThemeMode": writePreference(StoreKeys.themeMode),
            "storageReadEnrollmentState": preference(StoreKeys.enrollmentState),
            "storageWriteEnrollmentState": writePreference(StoreKeys.enrollmentState),
            "storageReadReviewPrompt": preference(StoreKeys.reviewPrompt),
            "storageWriteReviewPrompt": writePreference(StoreKeys.reviewPrompt),
            "storageReadProtocol": preference(StoreKeys.selectedProtocol),
            "storageWriteProtocol": writePreference(StoreKeys.selectedProtocol),
            "storageReadLocation": preference(StoreKeys.selectedLocation),
            "storageWriteLocation": writePreference(StoreKeys.selectedLocation),
            "storageReadLocale": operation { _, _ in
                try StoragePolicies.canonicalLocale(store.read(StoreKeys.locale))
            },
            "storageWriteLocale": operation { call, _ in
                guard call.arguments != nil else { throw BridgeError.invalidArguments }
                if let raw = try call.optionalString("value") {
                    guard let tag = StoragePolicies.canonicalLocale(raw) else { throw BridgeError.invalidArguments }
                    try store.write(StoreKeys.locale, tag)
                } else {
                    try store.remove(StoreKeys.locale)
                }
                return nil
            },
            "storageReadFavoriteLocations": operation { _, _ in
                try StoragePolicies.readFavorites(store.read(StoreKeys.favoriteLocations))
            },
            "storageWriteFavoriteLocations": operation { call, _ in
                try store.write(StoreKeys.favoriteLocations, StoragePolicies.encodeFavorites(call.stringList("value")))
                return nil
            },
            "storageReadVerificationNeeded": operation { call, ticket in
                try self.readVerification(StoragePolicies.checkedAccount(call), ticket: ticket)
            },
            "storageWriteVerificationNeeded": mutation { call, transaction in
                let slot = StoreKeys.verificationNeeded(try StoragePolicies.checkedAccount(call))
                transaction.write(slot, String(try call.bool("value")))
                transaction.removeGlobalKeys(prefix: StoreKeys.legacyVerificationPrefix)
            },
            "storageReadAutomaticDiagnostics": operation { call, _ in
                try store.readAutomaticDiagnosticsConsent(call.accountId())
            },
            "storageWriteAutomaticDiagnostics": operation { call, ticket in
                if try call.bool("value") {
                    try self.lifecycle.current(ticket) {
                        try store.writeAutomaticDiagnosticsConsent(call.accountId())
                    }
                } else {
                    try store.writeAutomaticDiagnosticsConsent(nil)
                }
                return nil
            },
        ]
    }

    private func operation(_ work: @escaping (BridgeCall, UInt64) throws -> Any?) -> VpnMethodHandler {
        { [lifecycle, worker] call, reply in
            let ticket = lifecycle.ticket()
            worker.async {
                do { reply.success(try work(call, ticket)) }
                catch { reply.failure(error) }
            }
        }
    }

    private func sessionRead(_ body: @escaping (SecureStore.Transaction) -> String?) -> VpnMethodHandler {
        { [store, worker, lifecycle] _, reply in
            let ticket = lifecycle.ticket()
            worker.async {
                do {
                    // Pending admission is readable after a completed logout, but
                    // an account switch or incomplete purge invalidates this read.
                    let value = try lifecycle.mutate(ticket) {
                        try lifecycle.checkRestoration()
                        return try store.snapshot { snapshot in
                            try snapshot.checkRestoration()
                            return body(snapshot)
                        }
                    }
                    DispatchQueue.main.async {
                        guard lifecycle.ticket() == ticket else {
                            reply.failure(BridgeError.cancelled)
                            return
                        }
                        reply.success(value)
                    }
                } catch { reply.failure(error) }
            }
        }
    }

    private func mutation(
        _ work: @escaping (BridgeCall, inout SecureStore.Transaction) throws -> Void
    ) -> VpnMethodHandler {
        operation { [lifecycle, store] call, ticket in
            try lifecycle.mutate(ticket) {
                try store.commit { try work(call, &$0) }
            }
            return nil
        }
    }

    private func preference(_ slot: SecureStore.Slot) -> VpnMethodHandler {
        operation { [store] _, _ in try store.read(slot) }
    }

    private func writePreference(_ slot: SecureStore.Slot) -> VpnMethodHandler {
        operation { [store] call, _ in
            try store.write(slot, StoragePolicies.nonblank(call.string("value")))
            return nil
        }
    }

    private func readCredential(pending: Bool) -> VpnMethodHandler {
        let slot = pending ? StoreKeys.pendingGuestCredential : StoreKeys.guestCredential
        return operation { [store] _, _ in
            guard let value = try store.read(slot) else { return nil }
            guard StoragePolicies.validCredential(value) else { throw StoragePolicies.corrupt }
            return value
        }
    }

    private func writeCredential(pending: Bool) -> VpnMethodHandler {
        mutation { call, transaction in
            let credential = try call.string("credential")
            guard StoragePolicies.validCredential(credential) else { throw BridgeError("invalid_guest_credential") }
            if pending {
                transaction.write(StoreKeys.pendingGuestCredential, credential)
            } else {
                transaction.write(StoreKeys.guestCredential, credential)
                transaction.remove(StoreKeys.pendingGuestCredential)
            }
        }
    }

    private func readVerification(_ accountId: String, ticket: UInt64) throws -> Bool? {
        let current = StoreKeys.verificationNeeded(accountId)
        let legacy = StoreKeys.global(StoreKeys.legacyVerificationPrefix + accountId)
        let (stored, former) = try store.snapshot { ($0.read(current), $0.read(legacy)) }
        guard let former else { return try StoragePolicies.boolean(stored) }
        // A failed migration can be retried. Never recreate the flag after a session purge.
        try? lifecycle.mutate(ticket) {
            try store.commit { transaction in
                guard transaction.read(legacy) == former else { return }
                if transaction.read(current) == nil, former == "true" || former == "false" {
                    transaction.write(current, former)
                }
                transaction.removeGlobalKeys(prefix: StoreKeys.legacyVerificationPrefix)
            }
        }
        return try StoragePolicies.boolean(stored ?? former)
    }

    private func changeDevice(clear: Bool) -> VpnMethodHandler {
        { [self] call, reply in
            let ticket = lifecycle.ticket()
            worker.async { [self] in
                do {
                    let account = try call.accountId()
                    let device = try clear ? nil : call.deviceId()
                    let enrolled: String? = try clear ? nil : call.optionalString("amnezia_public_key")
                    let slot = StoreKeys.currentDevice(account)
                    let (previous, active) = try lifecycle.current(ticket) {
                        try store.snapshot { snapshot -> (String?, Bool) in
                            try snapshot.requireSession(account)
                            return (snapshot.read(slot), snapshot.read(StoreKeys.activeTunnel) != nil)
                        }
                    }
                    if !clear, previous == device {
                        reply.success(nil)
                        return
                    }
                    let complete: (String?) -> Void = { [self] stopError in
                        do {
                            if let stopError { throw BridgeError(stopError) }
                            try commitDevice(
                                device, replacing: previous, enrolled: enrolled, account: account, ticket: ticket)
                            reply.success(nil)
                        } catch { reply.failure(error) }
                    }
                    // Pending handshakes have no active marker yet. Stop them too,
                    // and commit on the tunnel queue before the next connection.
                    if previous != nil || clear || active { tunnel.stopForSessionEnd(completion: complete) }
                    else { complete(nil) }
                } catch { reply.failure(error) }
            }
        }
    }

    private func commitDevice(_ device: String?, replacing previous: String?, enrolled: String?,
                              account: String, ticket: UInt64) throws {
        let slot = StoreKeys.currentDevice(account)
        try lifecycle.current(ticket) {
            try store.commit { transaction in
                try transaction.requireSession(account)
                guard transaction.read(slot) == previous, transaction.read(StoreKeys.activeTunnel) == nil else {
                    throw BridgeError.cancelled
                }
                transaction.clearDeviceProfiles(account)
                // A first enrolment registers a key before receiving a device ID.
                if previous != nil || device == nil {
                    transaction.removeAmneziaKey(account, unlessEnrolled: enrolled)
                }
                transaction.remove(StoreKeys.wireGuardRegistration(account))
                if let device { transaction.write(slot, device) }
                else { transaction.remove(slot) }
            }
        }
    }
}
