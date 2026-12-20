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
    static let guestCredential = global("fuzevpn.guest.credential")
    static let pendingGuestCredential = global("fuzevpn.guest.pending_credential")
    static let guestAutoResume = global("fuzevpn.guest.auto_resume")
    static let googlePendingAuthentication = global("fuzevpn.google.pending_authentication")
    static let activeTunnel = global("fuzevpn.vpn.active_tunnel")
    static let quickTileProfile = global("fuzevpn.vpn.quick_tile.last_validated_profile")
    static let systemVpnResume = global("fuzevpn.vpn.system_resume")

    static let themeMode = global("fuzevpn.preference.ui.theme_mode")
    static let locale = global("fuzevpn.preference.ui.locale")
    static let selectedProtocol = global("fuzevpn.preference.ui.selected_protocol")
    static let selectedLocation = global("fuzevpn.preference.ui.selected_location")
    static let favoriteLocations = global("fuzevpn.preference.ui.favorite_locations")
    static let automaticDiagnostics = global("fuzevpn.preference.diagnostics.automatic_opt_in")
    static let vpnDisclosureVersion = global("fuzevpn.preference.vpn.disclosure_version")
    static let reviewPrompt = global("fuzevpn.preference.review.prompt")
    static let excludedApps = global("fuzevpn.preference.vpn.excluded_apps")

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
    static func locationMigration(_ accountId: String, deviceId: String) -> Slot {
        account(accountId, "fuzevpn.device.location_migration." + deviceId)
    }

    static func amneziaPrivateKey(_ accountId: String) -> Slot { account(accountId, amneziaKey) }
    static func wireGuardPrivateKey(_ accountId: String) -> Slot { account(accountId, "fuzevpn.wireguard.private") }
    static func stealthEntries(_ accountId: String) -> Slot { account(accountId, stealthKey) }
    static func preparedProfile(_ accountId: String, amnezia: Bool) -> Slot {
        account(accountId, amnezia ? amneziaProfileKey : wireGuardProfileKey)
    }

    static let sessionKeys = [
        pendingSession.key, activeUser.key, quickTileProfile.key, systemVpnResume.key,
        automaticDiagnostics.key, activeTunnel.key, accessKey, refreshKey, renewalKey,
        verificationKey, stealthKey, wireGuardProfileKey, amneziaProfileKey,
    ]
}

enum GuestSessionCleanup {
    case preserve
    case disableAutoResume
    case deleteCredentials
}

extension SecureStore.Transaction {
    /// Even a missing active-user pointer must not leave a grant in another account.
    mutating func clearSessionMaterial(guestCleanup: GuestSessionCleanup = .preserve) {
        for key in StoreKeys.sessionKeys {
            removeEverywhere(key: key)
        }
        removeGlobalKeys(prefix: StoreKeys.legacyVerificationPrefix)
        switch guestCleanup {
        case .preserve: break
        case .disableAutoResume: remove(StoreKeys.guestAutoResume)
        case .deleteCredentials: clearGuestCredentials()
        }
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

    func requireSession(_ accountId: String) throws {
        guard read(StoreKeys.activeUser) == accountId, read(StoreKeys.accountSession(accountId)) != nil else {
            throw BridgeError.cancelled
        }
    }
}
