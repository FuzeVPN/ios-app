import Foundation

/// Only native business operations choose record names. The channel never accepts a storage key.
enum StoreKeys {
    typealias Slot = SecureStore.Slot

    static func global(_ key: String) -> Slot {
        Slot(scope: .global, key: key)
    }

    static func account(_ accountId: String, _ key: String) -> Slot {
        Slot(scope: .account(accountId), key: key)
    }

    static let pendingSession = global("fuzevpn.session.pending")
    static let activeUser = global("fuzevpn.session.active_user")
    static let sessionLogoutPending = global("fuzevpn.session.logout_pending")
    static let signOutInProgress = global("fuzevpn.session.sign_out_in_progress")
    static let deletionAwaitingStop = global("fuzevpn.session.deletion_awaiting_stop")
    static let guestCredential = global("fuzevpn.guest.credential")
    static let pendingGuestCredential = global("fuzevpn.guest.pending_credential")
    static let guestAutoResume = global("fuzevpn.guest.auto_resume")
    static let googlePendingAuthentication = global("fuzevpn.google.pending_authentication")
    static let applePendingAuthentication = global("fuzevpn.apple.pending_authentication")
    static let activeTunnel = global("fuzevpn.vpn.active_tunnel")
    static let pendingTunnel = global("fuzevpn.vpn.pending_tunnel")
    static let quickTileProfile = global("fuzevpn.vpn.quick_tile.last_validated_profile")
    static let systemVpnResume = global("fuzevpn.vpn.system_resume")

    static let themeMode = global("fuzevpn.preference.ui.theme_mode")
    static let locale = global("fuzevpn.preference.ui.locale")
    static let selectedProtocol = global("fuzevpn.preference.ui.selected_protocol")
    static let selectedLocation = global("fuzevpn.preference.ui.selected_location")
    static let favoriteLocations = global("fuzevpn.preference.ui.favorite_locations")
    static let automaticDiagnostics = global("fuzevpn.preference.diagnostics.automatic_opt_in")
    static let vpnDisclosureVersion = global("fuzevpn.preference.vpn.disclosure_version")
    static let enrollmentState = global("fuzevpn.preference.enrollment.state")
    static let reviewPrompt = global("fuzevpn.preference.review.prompt")

    private static let accessKey = "fuzevpn.session.current"
    private static let refreshKey = "fuzevpn.session.refresh"
    private static let renewalKey = "fuzevpn.session.renewal_pending"
    private static let wireGuardProfileKey = "fuzevpn.prepared.wireguard"
    private static let amneziaProfileKey = "fuzevpn.prepared.amneziawg"
    static let amneziaKey = "fuzevpn.amneziawg.private"
    private static let stealthKey = "fuzevpn.stealth.current"
    private static let verificationKey = "fuzevpn.preference.account.verification_needed"
    static let legacyVerificationPrefix = verificationKey + "."

    static func accountSession(_ accountId: String) -> Slot { account(accountId, accessKey) }
    static func accountSessionRefresh(_ accountId: String) -> Slot { account(accountId, refreshKey) }
    static func accountSessionRenewalPending(_ accountId: String) -> Slot { account(accountId, renewalKey) }
    static func verificationNeeded(_ accountId: String) -> Slot { account(accountId, verificationKey) }
    static func guestOnboardingCompleted(_ accountId: String) -> Slot {
        account(accountId, "fuzevpn.preference.guest.onboarding_completed")
    }

    static func currentDevice(_ accountId: String) -> Slot { account(accountId, "fuzevpn.device.current") }
    static func wireGuardRegistration(_ accountId: String) -> Slot {
        account(accountId, "fuzevpn.device.pending_wireguard_registration")
    }
    static let locationMigrationPrefix = "fuzevpn.device.location_migration."
    static func locationMigration(_ accountId: String, deviceId: String) -> Slot {
        account(accountId, locationMigrationPrefix + deviceId)
    }

    static func amneziaPrivateKey(_ accountId: String) -> Slot { account(accountId, amneziaKey) }
    static func amneziaRelease(_ accountId: String) -> Slot { account(accountId, "fuzevpn.amneziawg.release_pending") }
    static func wireGuardPrivateKey(_ accountId: String) -> Slot { account(accountId, "fuzevpn.wireguard.private") }
    static func stealthEntries(_ accountId: String) -> Slot { account(accountId, stealthKey) }
    static func preparedProfile(_ accountId: String, amnezia: Bool) -> Slot {
        account(accountId, amnezia ? amneziaProfileKey : wireGuardProfileKey)
    }

    static let sessionKeys = [
        pendingSession.key, activeUser.key, signOutInProgress.key, deletionAwaitingStop.key,
        quickTileProfile.key, systemVpnResume.key, applePendingAuthentication.key,
        automaticDiagnostics.key, activeTunnel.key, pendingTunnel.key, accessKey, refreshKey,
        renewalKey, verificationKey, stealthKey, wireGuardProfileKey, amneziaProfileKey,
    ]
}

enum GuestSessionCleanup {
    case preserve
    case disableAutoResume
    case deleteCredentials
}

extension SecureStore.Transaction {
    /// An acknowledgement can empty the remote queue before the local tunnel
    /// has stopped. Only the session purge completes this local sign-out.
    func checkRestoration() throws {
        guard read(StoreKeys.signOutInProgress) == nil else {
            throw BridgeError("session_logout_pending")
        }
    }

    /// Even a missing active-user pointer must not leave a grant in another account.
    /// The account of a deleted session (`purgeAccountScope`) also loses its whole
    /// scope. Returns the account whose session this purge ended: the active
    /// user, or `endedAccount` once an earlier purge of the same end has erased
    /// that pointer.
    @discardableResult
    mutating func clearSessionMaterial(guestCleanup: GuestSessionCleanup = .preserve,
                                       purgeAccountScope: Bool = false,
                                       endedAccount: String? = nil) -> String? {
        // Read before the active-user pointer is erased with the session keys.
        let account = read(StoreKeys.activeUser) ?? endedAccount
        for key in StoreKeys.sessionKeys {
            removeEverywhere(key: key)
        }
        removeGlobalKeys(prefix: StoreKeys.legacyVerificationPrefix)
        switch guestCleanup {
        case .preserve: break
        case .disableAutoResume: remove(StoreKeys.guestAutoResume)
        case .deleteCredentials: clearGuestCredentials()
        }
        if let account, purgeAccountScope {
            // A deleted account never returns: its keys, device binding, location
            // migrations of every device and guest onboarding marker are orphaned.
            removeAccountKeys(account, prefix: "")
        }
        return account
    }

    mutating func clearGuestCredentials() {
        remove(StoreKeys.guestCredential)
        remove(StoreKeys.pendingGuestCredential)
        remove(StoreKeys.guestAutoResume)
    }

    mutating func clearDeviceProfiles(_ accountId: String) {
        remove(StoreKeys.preparedProfile(accountId, amnezia: false))
        remove(StoreKeys.preparedProfile(accountId, amnezia: true))
        remove(StoreKeys.stealthEntries(accountId))
        remove(StoreKeys.quickTileProfile)
        remove(StoreKeys.systemVpnResume)
    }

    /// The mark of a release asked of the API only ever concerns this key.
    mutating func removeAmneziaKey(_ accountId: String) {
        remove(StoreKeys.amneziaPrivateKey(accountId))
        remove(StoreKeys.amneziaRelease(accountId))
    }

    func requireSession(_ accountId: String) throws {
        guard read(StoreKeys.activeUser) == accountId, read(StoreKeys.accountSession(accountId)) != nil else {
            throw BridgeError.cancelled
        }
    }
}
