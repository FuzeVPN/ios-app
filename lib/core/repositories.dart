import 'excluded_apps.dart';
import 'models.dart';
import 'openvpn_revocation.dart';
import 'platform_features.dart';
import 'session_lifecycle.dart';

export 'openvpn_revocation.dart';
export 'session_lifecycle.dart';

/// An interactive e-mail challenge supplies a fresh proof for one request.
abstract interface class EmailChallengeRepository {
  Future<AuthSession> login({
    required String email,
    required String password,
    String? turnstileToken,
  });

  Future<void> requestPasswordReset(String email, {String? turnstileToken});
}

/// Requests permanent deletion of the account identified by this session.
abstract interface class AccountDeletionRepository {
  /// A guest: it has no password, its session alone carries the request.
  Future<void> requestAccountDeletion(String token);

  /// A registered account, confirmed by its password.
  Future<void> deleteAccount(String token, {required String currentPassword});
}

/// Optional: an API client that keeps its connections open between requests.
abstract interface class ApiConnectionReuse {
  /// Once a tunnel has stopped, a connection opened through it has no address
  /// left. iOS may report nothing: a request sent on it then waits for its
  /// whole timeout. The same holds for a connection kept while iOS suspended
  /// the app. The next request opens a connection of its own; requests in
  /// flight are left alone.
  void dropIdleConnections();
}

/// Optional: the WireGuard enrolments that name IPv4 as the only family. The
/// API then takes the device's IPv6 away, for all its profiles: they are sent
/// only once it refused to serve IPv6 at that location.
abstract interface class Ipv4EnrollmentRepository {
  Future<DeviceConfiguration> registerIpv4Device({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
  });

  Future<DeviceConfiguration> attachIpv4WireGuardProfile({
    required String token,
    required String deviceId,
    required String publicKey,
  });
}

/// Dependency boundary for controllers. `ApiClient` implements this interface;
/// tests and UI code can supply a deterministic repository without HTTP.
abstract interface class VpnApiRepository {
  Future<AuthSession> login({required String email, required String password});

  Future<RegistrationResult> register(RegisterAccountRequest request);

  Future<void> logout(String token);

  Future<void> resendVerification(String token);

  Future<void> requestPasswordReset(String email);

  Future<void> confirmPasswordReset({
    required String token,
    required String password,
  });

  Future<bool> verifyEmail(String token);

  Future<UserProfile> me(String token);

  Future<UserProfile> updateMe({
    required String token,
    required UpdateProfileRequest request,
  });

  Future<List<Location>> locations();

  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  });

  Future<DeviceList> listDevices(String token);

  /// Starts (or idempotently returns) the asynchronous move of one existing
  /// logical device. No device, WireGuard key, CSR or certificate is replaced.
  Future<DeviceLocationMigration> startLocationMigration({
    required String token,
    required String deviceId,
    required String locationId,
  });

  Future<DeviceLocationMigration> getLocationMigration({
    required String token,
    required String deviceId,
    required String migrationId,
  });

  Future<void> revokeDevice({required String token, required String deviceId});

  Future<DeviceProfiles> deviceProfiles({
    required String token,
    required String deviceId,
  });

  Future<OpenVpnActivation> createOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  });

  Future<OpenVpnActivation> renewOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  });

  /// Revokes only the OpenVPN profile. The logical device and its WireGuard
  /// identity remain valid so WireGuard can move directly afterwards.
  Future<void> revokeOpenVpnProfile({
    required String token,
    required String deviceId,
  });
}

/// Persists only session/UI metadata. Implementations must keep the token in a
/// Keystore-backed encrypted store, never Flutter shared preferences.
abstract interface class SecureSessionStore {
  Future<AuthSession?> readSession();

  /// A session starts temporarily unscoped immediately after login, before
  /// `/v1/me` has disclosed its account id. Callers provide [userId] as soon
  /// as it is known so the native store can move the token into that account's
  /// encrypted scope.
  Future<void> writeSession(AuthSession session, {String? userId});

  /// Invalidates pending native commands, stops the tunnel and clears tokens.
  Future<SessionTerminationResult> clearSession({bool expired = false});

  Future<String?> readCurrentDeviceId({required String userId});

  Future<void> writeCurrentDeviceId({
    required String userId,
    required String deviceId,
  });

  Future<void> clearCurrentDeviceId({required String userId});

  /// Persists only opaque migration state, encrypted and scoped to its account
  /// and logical device. No profile or credential crosses this boundary.
  /// Reads never delete data; malformed records throw [CorruptLocationMigration].
  Future<DeviceLocationMigration?> readLocationMigration({
    required String userId,
    required String deviceId,
  });

  Future<void> writeLocationMigration({
    required String userId,
    required DeviceLocationMigration migration,
  });

  Future<void> clearLocationMigration({
    required String userId,
    required String deviceId,
  });
}

/// Optional: what binds the native AmneziaWG key to its device. Without it,
/// native code decides alone when a device change erases that key.
abstract interface class AmneziaIdentityStore {
  /// Whether the API was asked to revoke the AmneziaWG profile, or refused its
  /// key, while that key is still stored. Native code erases this mark together
  /// with the key.
  Future<bool> readAmneziaRelease({required String userId});

  Future<void> writeAmneziaRelease({
    required String userId,
    required bool pending,
  });

  /// [SecureSessionStore.writeCurrentDeviceId] for a device enrolled with the
  /// AmneziaWG key [publicKey], which is then kept.
  Future<void> writeAmneziaDeviceId({
    required String userId,
    required String deviceId,
    required String publicKey,
  });
}

/// Tells an explicit registered admission still waiting for its first account
/// restoration (stored unscoped) from an account-bound session. Such a stored
/// session, even expired, is an explicit intent to leave any guest.
abstract interface class PendingAdmissionStore {
  Future<bool> readStoredSessionIsPendingAdmission();
}

/// Native storage that is told why a session ends. Each request joins the end
/// in progress; stores without it receive the legacy expired flag once.
abstract interface class SessionEndCauseStore {
  Future<SessionTerminationResult> clearSessionFor(SessionEndCause cause);
}

/// Last resort after a failed session purge. Requires explicit consent to
/// discard an unreadable local store and a confirmed tunnel stop.
abstract interface class CorruptStorageRecoveryStore {
  bool get supportsCorruptStorageReset;
  Future<SessionTerminationResult> resetCorruptStorage();
}

/// Native storage that owns renewable app sessions (session-renewal
/// contract). Only native code holds and presents the refresh token; Dart
/// only receives the stored access session. [userId] is the account the
/// stored session is bound to, or null while Dart does not know it yet (a
/// session read back before /v1/me): native code then uses the active
/// account's session.
abstract interface class SessionRenewalStore {
  /// Converts a personal session confirmed by /v1/me, or resumes a pending
  /// conversion. A server without the contract keeps it classic.
  Future<SessionRenewal> upgradeSession({required String userId});

  /// The current access, renewed first when it expires within five minutes,
  /// or whatever the device clock says when [force]d (after a 401: the
  /// server's dates prevail). A forced renewal names the access the server
  /// refused ([refusedAccessToken]): when native code already holds another
  /// one, it returns that one without a rotation. A classic session is
  /// returned as it is.
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  });

  /// Called before the session is cleared, with the access Dart holds. True:
  /// native code wrote the logout durably (the refresh token of a renewable
  /// session, otherwise that access) and sends it until the server answers,
  /// also after a restart. A false result means no remote logout was confirmed
  /// as queued. The caller still tries its own access-token logout.
  /// [deletion] preserves the scope to erase if a restart interrupts the stop.
  Future<bool> logoutSession({
    String? userId,
    String? accessToken,
    SessionEndCause? deletion,
  });
}

/// The stored access session, as native code returns it.
class SessionRenewal {
  const SessionRenewal({required this.renewable, required this.session});

  final bool renewable;
  final AuthSession session;

  @override
  String toString() => 'SessionRenewal(renewable: $renewable, redacted: true)';
}

enum SessionRenewalError {
  /// The server refused the session: it ends as an expiry.
  unauthorized,

  /// Temporary (network, 429, 5xx, a renewal in progress): the local session
  /// is kept and the same request is retried later.
  unavailable,

  /// A malformed renewal request: a client defect.
  invalid,

  /// The right to renew has lapsed: a new sign-in is required.
  refreshExpired,
}

class SessionRenewalFailure implements Exception {
  const SessionRenewalFailure(this.error, {this.retryAfterSeconds});

  final SessionRenewalError error;
  final int? retryAfterSeconds;

  @override
  String toString() => 'SessionRenewalFailure(${error.name})';
}

/// The caller owns cleanup after checking the account/device operation again.
class CorruptLocationMigration implements Exception {
  const CorruptLocationMigration();
}

/// The one Dart-facing tunnel boundary. Private keys, certificates and the
/// encrypted account binding are kept by the Android implementation.
abstract interface class VpnTunnelGateway {
  Stream<VpnRuntimeState> get states;

  Future<VpnRuntimeState> getState();

  /// Must only be called after a user initiated connection action.
  Future<bool> requestVpnPermission();

  /// Returns only the WireGuard public key. The private key never enters Dart.
  Future<String> getOrCreateWireGuardPublicKey({required String accountId});

  /// Returns a public P-256 CSR. The private key stays in Android Keystore.
  /// [replacePending] discards the renewal key already prepared for a new
  /// one: the API answered that the certificate its CSR obtained has expired
  /// (`openvpn_renewal_expired`), so that CSR can never renew.
  Future<String> getOrCreateOpenVpnCsr({
    required String accountId,
    required String deviceId,
    bool renewal = false,
    bool replacePending = false,
  });

  /// Stores the API's `Retry-After` for OpenVPN profile creation or renewal
  /// on this device, including a pending operation or a quota refusal.
  /// The deadline survives a cancelled command. Read back through
  /// [OpenVpnCertificateStatus.retryAfterSeconds].
  Future<void> deferOpenVpnProfileRequests({
    required String accountId,
    required String deviceId,
    required int retryAfterSeconds,
  });

  /// Reads only the locally authenticated certificate lifetime and renewal
  /// transaction state. No certificate, CSR, profile or private key is
  /// returned to Flutter.
  Future<OpenVpnCertificateStatus> getOpenVpnCertificateStatus({
    required String accountId,
    required String deviceId,
  });

  Future<void> connectWireGuard({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
  });

  /// The activation is imported once into native encrypted storage.
  Future<void> connectOpenVpn({
    required String accountId,
    required OpenVpnActivation activation,
    required Location location,
    bool preserveExistingCertificate = false,
    bool renewal = false,
  });

  Future<void> disconnect();

  /// Persist the identity targeted by a profile DELETE before sending it.
  /// The marker also covers a CSR whose first certificate never arrived.
  Future<String> markOpenVpnRelease({
    required String accountId,
    required String deviceId,
  });

  /// Never stop a tunnel or remove keys belonging to a later generation.
  Future<void> clearReleasedOpenVpnIdentity({
    required String accountId,
    required String deviceId,
    required String releaseId,
  });

  Future<OpenVpnRevocationResult?> getOpenVpnRevocation({
    required String accountId,
    required String deviceId,
  });

  Future<OpenVpnRevocationResult> cleanRevokedOpenVpnIdentity({
    required String accountId,
    required String deviceId,
    required String csrSha256,
  });

  /// Stops any tunnel and removes every account-scoped native identity only
  /// while the native current device still matches the captured target.
  /// Null explicitly means that no device has been enrolled yet.
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  });
}

/// Optional Android-only controls for the operating system's VPN lockdown
/// setting. Keeping this separate from [VpnTunnelGateway] lets tests and
/// non-Android implementations remain a normal tunnel boundary.
abstract interface class VpnSystemProtectionGateway {
  Future<SystemVpnProtection> getSystemVpnProtection();

  /// Fails when Android's VPN settings cannot open (a device without them).
  Future<void> openVpnSettings();

  /// A user-requested stop. Android rechecks its system-owned flags before it
  /// tears down the shared VPN host; internal handoffs must not call this.
  /// A stop those flags send to Android's VPN settings is made in the app
  /// when these cannot open.
  Future<void> disconnectByUser();

  /// Cancels a pending system resume before an explicit connection request.
  /// It never requests a normal tunnel stop.
  Future<void> prepareTunnelRequest({required String accountId});
}

enum SystemProtectionResumeState {
  unavailable,
  ready,
  waitingNetwork,
  restoring,
  blocked;

  static SystemProtectionResumeState fromWireValue(Object? value) =>
      switch (value) {
        'ready' => SystemProtectionResumeState.ready,
        'waiting_network' => SystemProtectionResumeState.waitingNetwork,
        'restoring' => SystemProtectionResumeState.restoring,
        'blocked' => SystemProtectionResumeState.blocked,
        _ => SystemProtectionResumeState.unavailable,
      };
}

/// State read from Android Settings. Null flags are deliberately *unknown*;
/// they must never be presented as a disabled system safeguard.
class SystemVpnProtection {
  const SystemVpnProtection({
    this.alwaysOn,
    this.lockdown,
    this.resumeState = SystemProtectionResumeState.unavailable,
    this.resumeError,
  });

  final bool? alwaysOn;
  final bool? lockdown;
  final SystemProtectionResumeState resumeState;
  final String? resumeError;

  bool get isActive => alwaysOn == true && lockdown == true;

  factory SystemVpnProtection.fromWire(Map<Object?, Object?> value) {
    final Object? rawError = value['resume_error'];
    return SystemVpnProtection(
      alwaysOn: value['always_on'] is bool ? value['always_on'] as bool : null,
      lockdown: value['lockdown'] is bool ? value['lockdown'] as bool : null,
      resumeState: SystemProtectionResumeState.fromWireValue(
        value['resume_state'],
      ),
      resumeError:
          rawError is String &&
              rawError.isNotEmpty &&
              rawError.length <= 96 &&
              RegExp(r'^[a-z0-9_]+$').hasMatch(rawError)
          ? rawError
          : null,
    );
  }
}

enum OpenVpnCertificatePhase { missing, valid, expiring, expired }

class OpenVpnCertificateStatus {
  const OpenVpnCertificateStatus({
    required this.phase,
    required this.renewalPending,
    this.notAfter,
    this.retryAfterSeconds,
    this.pendingRelease,
  });

  final OpenVpnCertificatePhase phase;
  final DateTime? notAfter;
  final bool renewalPending;

  /// A DELETE may have succeeded. Confirm absence in the device list before
  /// using this identifier to retire the local identity.
  final String? pendingRelease;

  /// Seconds before the API accepts a creation or renewal for this device
  /// again, after a quota refusal or pending operation.
  final int? retryAfterSeconds;

  bool get requiresRenewal =>
      renewalPending ||
      phase == OpenVpnCertificatePhase.expiring ||
      phase == OpenVpnCertificatePhase.expired;
}

/// Optional native capability: the application says when it is carrying a
/// connection request of its own (its exchanges with the API before the
/// command that connects), so the quick tile shows an operation under way in
/// place of offering the saved profile that request is replacing. iOS keeps
/// the application running for a while if it is hidden meanwhile.
abstract interface class VpnAppRequestGateway {
  Future<void> setAppRequest({required bool pending});
}

/// Optional native capability used only for non-sensitive notification copy.
/// A locale tag is never an account identifier, credential or VPN profile.
abstract interface class VpnNotificationLocaleGateway {
  Future<void> setNotificationLocale(String? languageCode);
}

enum VpnRuntimePhase {
  idle,
  authorizing,
  preparing,
  connecting,
  connected,
  disconnecting,
  error;

  static VpnRuntimePhase fromWireValue(String value) => switch (value) {
    'idle' => VpnRuntimePhase.idle,
    'authorizing' => VpnRuntimePhase.authorizing,
    'preparing' => VpnRuntimePhase.preparing,
    'connecting' => VpnRuntimePhase.connecting,
    'connected' => VpnRuntimePhase.connected,
    'disconnecting' => VpnRuntimePhase.disconnecting,
    _ => VpnRuntimePhase.error,
  };
}

/// Sanitized native state. `messageCode` is stable and never contains an
/// OpenVPN activation, public key, token, host, certificate or stack trace.
class VpnRuntimeState {
  const VpnRuntimeState({
    required this.phase,
    this.protocol,
    this.transport = VpnTransport.direct,
    this.messageCode,
    this.connectedAt,
    this.observedAt,
    this.locationId,
    this.locationName,
    this.receivedBytes,
    this.sentBytes,
    this.latestHandshake,
    this.sessionTermination,
    this.openVpnRevocation,
    this.ipFamilies = const <String>[],
    this.systemProtection = const SystemVpnProtection(),
    this.retryAt,
    this.excludedApps,
    this.skippedExclusions = const <String>[],
    this.noTunnelLeft = false,
    this.hostWithoutTunnel = false,
    this.openVpnInterfaceHeld,
  });

  final VpnRuntimePhase phase;
  final VpnProtocol? protocol;

  /// [VpnTransport.stealth] while the current WireGuard tunnel goes through
  /// the Xray envelope (`"transport": "stealth"`). Older bridges, OpenVPN
  /// and AmneziaWG report a direct connection.
  final VpnTransport transport;
  final String? messageCode;
  final DateTime? connectedAt;

  /// iOS: when the provider was queried, independent of cache republication.
  final DateTime? observedAt;
  final String? locationId;
  final String? locationName;
  final int? receivedBytes;
  final int? sentBytes;
  final DateTime? latestHandshake;
  final SessionTerminationResult? sessionTermination;
  final OpenVpnRevocationResult? openVpnRevocation;
  final List<String> ipFamilies;
  final SystemVpnProtection systemProtection;

  /// With `openvpn_renewal_rate_limited`: when the API accepts the renewal
  /// again (`retry_at`, device clock).
  final DateTime? retryAt;

  /// While connected: the exclusions passed to the engine at tunnel start.
  /// Null when native code did not say.
  final List<String>? excludedApps;

  /// Saved exclusions Android could not find when the tunnel started.
  final List<String> skippedExclusions;

  /// An error known to have left no tunnel of this app: native code had
  /// released it when it published the error, or the app had none when its
  /// own step failed. False while one may still run (a failure before the
  /// previous tunnel's stop, an unconfirmed stop, a retained interface) or
  /// when nothing says: only then may the app say the traffic is not
  /// protected.
  final bool noTunnelLeft;

  /// An error native code published while one of its VPN hosts still runs
  /// without a tunnel of this app (`host_without_tunnel`): the host Android
  /// started for its permanent VPN, kept after a restore without a ready
  /// state, or, on Android 10+, the one an engine started (below Android 10
  /// native code says only the restore's: nothing there could end the other).
  /// « Se déconnecter » then has that host to end, as native code decides
  /// (requestUserDisconnect). False when no host of this app runs, or when
  /// nothing says.
  final bool hostWithoutTunnel;

  /// During OpenVPN recovery only. An older bridge may not report the TUN.
  final bool? openVpnInterfaceHeld;
  List<String> get connectedIpFamilies =>
      isConnected ? ipFamilies : const <String>[];

  bool get isConnected => phase == VpnRuntimePhase.connected;

  /// iOS is checking an existing tunnel. Until the extension answers, keep
  /// the stop action available without assuming that traffic is held.
  bool get isTunnelStatusUnknown =>
      phase == VpnRuntimePhase.connecting &&
      messageCode == 'tunnel_status_unknown';

  bool get isReconnecting =>
      phase == VpnRuntimePhase.connecting &&
      (isTunnelStatusUnknown ||
          messageCode == 'openvpn_reconnecting' ||
          messageCode == 'system_vpn_restoring' ||
          isWireGuardRecovery);

  /// A WireGuard or AmneziaWG recovery, or a start without a tunnel of this app
  /// whose record says no usable network at its last look, waiting for a
  /// network before its next attempt (VpnState.isWaitingForNetwork).
  bool get isWaitingForNetwork =>
      isWireGuardRecovery && messageCode == 'wireguard_waiting_network' ||
      isSystemRestore &&
          systemProtection.resumeState ==
              SystemProtectionResumeState.waitingNetwork;

  /// What a system start without a tunnel of this app shows between its
  /// attempts: its wait for a network, its pause (VpnState.isSystemRestore).
  bool get isSystemRestore =>
      phase == VpnRuntimePhase.connecting &&
      messageCode == 'system_vpn_restoring';

  /// The native WireGuard controller also holds and resumes AmneziaWG.
  /// Only a WireGuard tunnel can switch to Stealth.
  bool get isWireGuardRecovery =>
      phase == VpnRuntimePhase.connecting &&
      (protocol == VpnProtocol.wireGuard ||
          protocol == VpnProtocol.amneziaWg) &&
      (messageCode == 'wireguard_waiting_network' ||
          messageCode == 'wireguard_recovering' ||
          (protocol == VpnProtocol.wireGuard &&
              messageCode == stealthRecoveryStalledCode));

  /// A recovery of a tunnel of the Stealth choice that has no usable stealth
  /// entry left: native code keeps the tunnel, which blocks the traffic, and
  /// says why it does not come back. A recovery like the others (« Annuler »
  /// stops it), never an error.
  bool get isStealthRecoveryStalled =>
      isWireGuardRecovery && messageCode == stealthRecoveryStalledCode;

  /// What native code publishes for [isStealthRecoveryStalled].
  static const String stealthRecoveryStalledCode = 'stealth_recovery_stalled';

  /// iOS: the VPN was turned on from the system settings, without the request
  /// only the app can make. Nothing started: the tunnel is off, no error.
  bool get isStartLeftToApp =>
      phase == VpnRuntimePhase.idle && messageCode == 'start_requires_app';

  factory VpnRuntimeState.fromWire(Map<Object?, Object?> value) {
    final Object? rawPhase = value['phase'] ?? value['status'];
    final Object? rawProtocol = value['protocol'];
    final Object? rawMessageCode =
        value['messageCode'] ?? value['message_code'];
    final VpnProtocol? protocol = rawProtocol is String
        ? VpnProtocol.fromApi(rawProtocol)
        : null;
    final String? messageCode =
        rawMessageCode is String &&
            RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(rawMessageCode)
        ? rawMessageCode
        : null;
    DateTime? timestamp(String key) {
      final Object? raw = value[key];
      if (raw is! int || raw <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(raw);
    }

    int? bytes(String key) {
      final Object? raw = value[key];
      return raw is int && raw >= 0 ? raw : null;
    }

    List<String>? packages(String key) => switch (value[key]) {
      final List<Object?> apps
          when apps.length <= ExcludedApps.maxApps &&
              apps.every(ExcludedApps.isPackageName) =>
        List<String>.unmodifiable(apps.cast<String>().toSet().toList()..sort()),
      _ => null,
    };

    String? safeText(String key, {bool identifier = false}) {
      final Object? raw = value[key];
      if (raw is! String || raw.isEmpty || raw.length > 160) return null;
      if (identifier && !RegExp(r'^[A-Za-z0-9._-]{1,160}$').hasMatch(raw)) {
        return null;
      }
      if (!identifier && raw.runes.any((int rune) => rune < 0x20)) return null;
      return raw;
    }

    return VpnRuntimeState(
      phase: rawPhase is String
          ? VpnRuntimePhase.fromWireValue(rawPhase)
          : VpnRuntimePhase.error,
      protocol: protocol,
      transport:
          protocol == VpnProtocol.wireGuard &&
              value['transport'] == VpnTransport.stealth.wireValue
          ? VpnTransport.stealth
          : VpnTransport.direct,
      // iOS may have withdrawn the pending marker before the app was
      // interrupted. A failed stop then has neither a place nor a start.
      noTunnelLeft:
          rawPhase == 'error' &&
          value['stop_unconfirmed'] != true &&
          !(PlatformFeatures.isIos &&
              const {
                'wireguard_stop_timeout',
                'openvpn_stop_timeout',
                'tunnel_stop_timeout',
                'tunnel_stop_failed',
              }.contains(messageCode)) &&
          value['location_id'] == null &&
          value['location_name'] == null &&
          value['connected_at'] == null,
      hostWithoutTunnel:
          rawPhase == 'error' && value['host_without_tunnel'] == true,
      openVpnInterfaceHeld:
          rawPhase == 'connecting' &&
              protocol == VpnProtocol.openVpn &&
              messageCode == 'openvpn_reconnecting' &&
              value['openvpn_interface_held'] is bool
          ? value['openvpn_interface_held'] as bool
          : null,
      ipFamilies: switch (value['ip_families']) {
        ['ipv4', 'ipv6'] => const ['ipv4', 'ipv6'],
        ['ipv4'] => const ['ipv4'],
        _ => const [],
      },
      openVpnRevocation: value['openvpn_revocation'] == null
          ? null
          : OpenVpnRevocationResult.fromWire(value['openvpn_revocation']),
      messageCode: messageCode,
      connectedAt: timestamp('connected_at'),
      observedAt: timestamp('observed_at'),
      locationId: safeText('location_id', identifier: true),
      locationName: safeText('location_name'),
      receivedBytes: bytes('received_bytes'),
      sentBytes: bytes('sent_bytes'),
      latestHandshake: timestamp('latest_handshake'),
      sessionTermination: value['session_termination'] == null
          ? null
          : SessionTerminationResult.fromWire(value['session_termination']),
      systemProtection: value['system_protection'] is Map
          ? SystemVpnProtection.fromWire(
              (value['system_protection'] as Map).cast<Object?, Object?>(),
            )
          : const SystemVpnProtection(),
      retryAt: messageCode == 'openvpn_renewal_rate_limited'
          ? timestamp('retry_at')
          : null,
      excludedApps: packages('excluded_apps'),
      skippedExclusions: packages('skipped_exclusions') ?? const <String>[],
    );
  }

  VpnRuntimeState copyWith({SystemVpnProtection? systemProtection}) =>
      VpnRuntimeState(
        phase: phase,
        protocol: protocol,
        transport: transport,
        messageCode: messageCode,
        connectedAt: connectedAt,
        observedAt: observedAt,
        locationId: locationId,
        locationName: locationName,
        receivedBytes: receivedBytes,
        sentBytes: sentBytes,
        latestHandshake: latestHandshake,
        sessionTermination: sessionTermination,
        openVpnRevocation: openVpnRevocation,
        ipFamilies: ipFamilies,
        systemProtection: systemProtection ?? this.systemProtection,
        retryAt: retryAt,
        excludedApps: excludedApps,
        skippedExclusions: skippedExclusions,
        noTunnelLeft: noTunnelLeft,
        hostWithoutTunnel: hostWithoutTunnel,
        openVpnInterfaceHeld: openVpnInterfaceHeld,
      );

  @override
  String toString() =>
      'VpnRuntimeState(phase: ${phase.name}, protocol: ${protocol?.apiValue}, '
      'transport: ${transport.wireValue}, messageCode: $messageCode, '
      'metrics: redacted)';
}
