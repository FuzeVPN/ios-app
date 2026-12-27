import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, mapEquals, setEquals;
import 'package:flutter/material.dart';

import 'billing_controller.dart';
import 'core/amneziawg.dart';
import 'core/api_client.dart' show ApiRequestDeadline;
import 'core/api_exception.dart';
import 'core/connection_timing.dart';
import 'core/diagnostic_schema.dart' show DiagnosticMetadata;
import 'core/diagnostics.dart';
import 'core/dns_filter.dart';
import 'core/excluded_apps.dart';
import 'core/favorite_locations.dart';
import 'core/google_auth.dart';
import 'core/google_credentials.dart';
import 'core/guest_accounts.dart';
import 'core/ip_activation_attempt.dart';
import 'core/models.dart';
import 'core/platform_features.dart';
import 'core/play_billing.dart';
import 'core/repositories.dart';
import 'core/review_prompt.dart';
import 'core/security_challenge.dart';
import 'core/smart_dns.dart';
import 'core/stealth.dart';
import 'google_auth_controller.dart';
import 'l10n/app_languages.dart';
import 'native_vpn_bridge.dart';

part 'app_controller_account_deletion.dart';
part 'app_controller_ad_blocker.dart';
part 'app_controller_amneziawg.dart';
part 'app_controller_capacity.dart';
part 'app_controller_diagnostics.dart';
part 'app_controller_email.dart';
part 'app_controller_favorites.dart';
part 'app_controller_google.dart';
part 'app_controller_guest.dart';
part 'app_controller_location_change.dart';
part 'app_controller_offline.dart';
part 'app_controller_preferences.dart';
part 'app_controller_preparation.dart';
part 'app_controller_review.dart';
part 'app_controller_smart_dns.dart';
part 'app_controller_split_tunnel.dart';
part 'app_controller_stealth.dart';

class AppNotice {
  const AppNotice({
    required this.titleKey,
    required this.messageKey,
    this.arguments = const <String, Object?>{},
    this.diagnosticCode,
    this.requestId,
  });

  /// Server support reference retained only while this notice is displayed.
  /// Never include it in diagnostics or persisted state.
  final String? requestId;
  final String titleKey;
  final String messageKey;
  final Map<String, Object?> arguments;

  /// Safe, non-secret reference identifying the exact failing branch.
  final String? diagnosticCode;

  /// What the user reads or copies for support: [diagnosticCode], then the
  /// server's own reference when it gave one.
  String? get supportReference => diagnosticCode == null || requestId == null
      ? diagnosticCode
      : '$diagnosticCode · $requestId';
}

class VpnAppController extends ChangeNotifier {
  factory VpnAppController({
    required VpnApiRepository api,
    required SecureSessionStore sessionStore,
    required AppPreferenceStore preferences,
    required VpnTunnelGateway tunnel,
    Future<void> Function(Duration)? migrationDelay,
    Future<void> Function(Duration)? stealthDelay,
    int migrationMaxPollAttempts = 45,
    DiagnosticService? diagnostics,
    PlayBillingGateway? billingGateway,
    BillingApiRepository? billingApi,
    GoogleCredentialGateway? googleGateway,
    GooglePendingAuthStore? googlePendingStore,
    GoogleAuthController? googleAuthOverride,
  }) => VpnAppController._(
    api,
    sessionStore,
    preferences,
    tunnel,
    migrationDelay ?? ((Duration duration) => Future<void>.delayed(duration)),
    stealthDelay ?? ((Duration duration) => Future<void>.delayed(duration)),
    migrationMaxPollAttempts,
    diagnostics,
    billingGateway,
    billingApi,
    googleGateway,
    googlePendingStore,
    googleAuthOverride,
  );

  VpnAppController._(
    this._api,
    this._sessionStore,
    this._preferences,
    this._tunnel,
    this._migrationDelay,
    this._stealthDelay,
    this._migrationMaxPollAttempts,
    this._diagnostics,
    PlayBillingGateway? billingGateway,
    BillingApiRepository? billingApi,
    GoogleCredentialGateway? googleGateway,
    GooglePendingAuthStore? googlePendingStore,
    GoogleAuthController? googleAuthOverride,
  ) {
    if (_migrationMaxPollAttempts < 1) {
      throw ArgumentError.value(
        _migrationMaxPollAttempts,
        'migrationMaxPollAttempts',
        'must_be_positive',
      );
    }
    final BillingApiRepository billingRequests =
        billingApi ??
        (_api is BillingApiRepository
            ? _api as BillingApiRepository
            : const UnavailableBillingApi());
    _billing = BillingController(
      autoRestore: billingGateway is BillingSessionGateway,
      gateway: billingGateway ?? const UnavailablePlayBillingGateway(),
      api: _sessionStore is SessionRenewalStore
          ? _RenewingBillingApi(billingRequests, _billingRequest)
          : billingRequests,
      currentAccount: () => !isSignedIn || token == null
          ? null
          : BillingAccount(
              userId: profile!.userId,
              accessToken: token!,
              scope: _sessionOperation,
              allowAutoRestore: _guestActionOwner == null,
              lineage: _sessionOperation.lineage,
              deleting: deletingAccount,
            ),
      networkMessage: _accountNetworkMessage,
    );
    _googleAuth =
        googleAuthOverride ??
        GoogleAuthController(
          api: _api is GoogleAuthApiRepository
              ? _api as GoogleAuthApiRepository
              : null,
          gateway: googleGateway,
          pendingStore: googlePendingStore,
          identity: _googleIdentity,
          identityMatches: _googleIdentityMatches,
          canBegin: _canBeginGoogle,
          admitSession: _admitGoogleSession,
          admitClaim: _admitGoogleClaim,
          networkMessage: _accountNetworkMessage,
        );
    _googleAuth.addListener(_googleChanged);
    _tunnelSubscription = _tunnel.states.listen(_onTunnelState);
    _billing.addListener(_guestBillingChanged);
    _diagnostics?.addListener(_diagnosticsChanged);
    if (_sessionStore is SessionRenewalStore) {
      _diagnostics?.sessionRefresher = _freshAccessForDiagnostics;
    }
    if (_diagnostics != null) {
      _timingObserver = () {
        final operation = _sessionOperation;
        final account = profile?.userId;
        return (stage, event, duration, status) {
          if (!_disposed &&
              operation.isCurrent &&
              identical(operation, _sessionOperation) &&
              account == profile?.userId) {
            _recordDiagnosticTiming(stage, event, duration, status);
          }
        };
      };
      ConnectionTiming.observerFactories.add(_timingObserver!);
    }
  }

  final VpnApiRepository _api;
  final _challengeRetry = <EmailChallengeAction, DateTime>{};
  late final BillingController _billing;
  BillingController get billing => _billing;
  late final GoogleAuthController _googleAuth;
  GoogleAuthController get googleAuth => _googleAuth;
  Object? _googleGuestOwner;
  final SecureSessionStore _sessionStore;
  final AppPreferenceStore _preferences;
  final VpnTunnelGateway _tunnel;
  final Future<void> Function(Duration) _migrationDelay;
  bool _appRequestAnnounced = false;
  // Runs from the last stop of a tunnel this controller asked for.
  Stopwatch? _tunnelStopped;

  /// Bounds what a connection waits for the stealth mode (tests replace it).
  final Future<void> Function(Duration) _stealthDelay;
  final int _migrationMaxPollAttempts;
  final DiagnosticService? _diagnostics;
  ConnectionTimingObserver Function()? _timingObserver;
  bool _diagnosticsCollecting = false;
  bool _diagnosticsPreferenceSaving = false;
  bool diagnosticsPreferenceFailed = false;
  bool diagnosticsPreparationFailed = false;
  bool diagnosticExportFailed = false;
  int _diagnosticCollectionEpoch = 0;
  DateTime? _diagnosticResumeAt;
  int? _diagnosticReconciliation;
  int _diagnosticPreferenceEpoch = 0;
  int _diagnosticManualConsentEpoch = 0;
  Future<void> _diagnosticPreferenceWrites = Future<void>.value();
  Set<String> _favoriteLocationIds = const <String>{};
  Set<String> _savedFavoriteLocationIds = const <String>{};
  Future<void> _favoriteWrites = Future<void>.value();
  Future<void> _uiPreferenceWrites = Future<void>.value();
  final Map<String, int> _uiPreferenceEpochs = {};
  int _favoriteEpoch = 0;
  int _favoriteWritesPending = 0;
  bool favoritesSaveFailed = false;
  bool favoritesLoadFailed = false;
  bool _favoritesLoaded = false;
  Future<void>? _favoriteRead;
  // Split tunneling (app_controller_split_tunnel.dart), as the favorites.
  Set<String> _excludedApps = const <String>{};
  Set<String> _savedExcludedApps = const <String>{};
  Future<void> _excludedAppWrites = Future<void>.value();
  Future<void>? _excludedAppsRead;
  int _excludedAppsEpoch = 0;
  int _excludedAppWritesPending = 0;
  // The packages of the launcher's last answer; null until read.
  Set<String>? _launcherApps;
  bool _excludedAppsLoaded = false;
  bool excludedAppsLoadFailed = false;
  bool excludedAppsSaveFailed = false;
  // Ad blocker (app_controller_ad_blocker.dart), for one account session.
  _AdBlockerState? _adBlockerState;

  /// The account screen offers the ad blocker (app_controller_ad_blocker.dart).
  bool get supportsAdBlocker => _adBlockerSupported;
  // SmartDNS (app_controller_smart_dns.dart), for one account session.
  _SmartDnsState? _smartDnsState;

  /// The account screen offers SmartDNS (app_controller_smart_dns.dart).
  bool get supportsSmartDns => _smartDnsSupported;
  // Stealth mode (app_controller_stealth.dart), for one account session, and
  // the engine linked in this build, read once.
  _StealthState? _stealthState;
  _ProfilePreparation? _profilePreparation;
  Timer? _preparationRetry;
  bool _preparationRetryRequired = false;
  bool _deviceListKnown = false;
  // What this session knows of the current device may be out of date, and the
  // prepared profile that found no peer (app_controller_preparation.dart).
  bool _devicesDoubtful = false;
  (String, String)? _silentProfile;
  Object? _deviceRemovedIn;
  // The device epoch told as removed elsewhere ([_tellDeviceRemoved]).
  int? _removedDeviceTold;
  // The last refusal to register this guest's device, kept through its token
  // renewals (app_controller_guest.dart).
  ({Object lineage, ApiFailure? failure, String messageKey})? _guestRefusal;

  /// The device list shown may not say what the account holds: its last read
  /// failed.
  bool deviceListMayBeOutdated = false;
  (Object, String)? _removedAmneziaAt;
  StealthEngineStatus? _stealthEngineStatus;
  // An API notice told again once native code described the networks: the
  // notice it replaces, which a later step may still be waiting to clear.
  final Expando<AppNotice> _refinedNotices = Expando<AppNotice>(
    'refinedNotice',
  );
  // The notice each list's last failed read left: its next successful read
  // removes it.
  AppNotice? _locationsFailure;
  AppNotice? _devicesFailure;
  late final StreamSubscription<VpnRuntimeState> _tunnelSubscription;
  Timer? _tunnelMetricsTimer;
  bool _tunnelMetricsRefreshInFlight = false;
  bool _appInBackground = false;
  int _lifecycleRevision = 0;
  // Counts what [_appInBackground] forgets once the app is back.
  int _timesHidden = 0;
  // Google Play review (app_controller_review.dart): its record's read-change-
  // write steps, one at a time, and a stop sent to Android's VPN settings.
  Future<void> _reviewPromptWrites = Future<void>.value();
  bool _reviewAfterStopInSettings = false;
  // Android's VPN settings could not open during this controller's life
  // (vpnSettingsUnavailable).
  bool _vpnSettingsUnavailable = false;
  // Each tunnel sample, counters included. The metrics card listens to it, so
  // a sample that only moves counters (the 1 s poll while connected) no longer
  // rebuilds the whole app.
  final ValueNotifier<VpnRuntimeState?> _tunnelSamples = ValueNotifier(null);
  int _tunnelStateRevision = 0;
  // Unlike metrics updates, a native connection that replaces the tunnel
  // cancels any automatic renewal started for the previous one.
  int _tunnelRun = 0;
  // The tunnel state when the current connection work began, and whether
  // native code has reported another step since (a resume snapshot or a
  // protection refresh repeating that state is not one).
  VpnRuntimeState? _attemptBaseState;
  bool _attemptStateMoved = false;
  // Whether native code has begun the start this work asked for.
  bool _attemptStarted = false;
  // The owner of connection work that starts a tunnel (a connect, a location
  // change, a profile renewal); following a server migration alone is not.
  Object? _tunnelAttemptOwner;
  // The attempt that waits for a catalogue: it has no location to keep yet,
  // and any catalogue read meanwhile may give it one.
  Object? _catalogueAttemptOwner;
  int _tunnelSnapshotGeneration = 0;
  SessionOperation _sessionOperation = SessionOperation();
  Future<void> _sessionWrites = Future<void>.value();
  Future<void>? _terminationTask;
  Object? _accountRestorationOwner;
  _OfflineStart? _offlineStart;
  bool? _pendingVerificationNeeded;
  bool _disposed = false;
  Object? _guestActionOwner;
  _GuestRetryDelay? _guestRetryDelay;

  /// End of the guest Retry-After delay in force, if any.
  DateTime? get guestRetryAfter => _guestRetryDelay?.deadline;
  bool _guestRefreshQueued = false;
  Future<bool>? _guestRefreshTask;
  // The guest token renewal in flight: a session end drops it, and an
  // abandoned renewal that returns late cannot release a newer one.
  _GuestRenewal? _guestRenewal;
  bool get _guestRenewing => _guestRenewal?.renewing ?? false;
  Future<_GuestRecovery>? _guestResumeTask;
  bool get _guestResuming => _guestResumeTask != null;
  // A temporary failure defers automatic guest recovery for the exact session
  // (or the absence of one) it was attempted for, never for a later account.
  _GuestRecoveryDeferral? _guestRecoveryDeferral;
  bool get _guestRecoveryDeferredHere {
    final _GuestRecoveryDeferral? deferral = _guestRecoveryDeferral;
    return deferral != null && identical(deferral.session, _session);
  }

  // A registered admission (this process's, or one stored unscoped), even
  // expired or never restored, is an explicit intent to leave the guest.
  AuthSession? _registeredSession;
  // Set while that intent cannot durably revoke guest recovery: no automatic
  // guest admission may run behind it in this process.
  bool _guestRecoveryBlocked = false;
  bool? _guestObservedAccess;
  // The subscription after which the profile was last asked for.
  BillingSubscription? _guestProfileReadFor;
  String? _guestMessageKey;
  _GuestMessageSource? _guestMessageSource;
  String? get _guestMessage => _guestMessageKey;
  // How many answers billing had read when that message was published.
  int _guestMessageAnswers = 0;
  // A new message replaces the previous one, whatever published it.
  set _guestMessage(String? value) {
    _guestMessageKey = value;
    _guestMessageSource = null;
    if (value != null) _guestMessageAnswers = _billing.answersRead;
  }

  // The notice of an automatic guest recovery or renewal that failed.
  AppNotice? _guestRecoveryNotice;
  // The notice of the last expired session.
  AppNotice? _expiryNotice;
  // The session whose account the server created before its profile was read.
  _SessionIdentity? _claimedIdentity;
  bool get awaitingClaimedProfile =>
      _claimedIdentity != null &&
      identical(_claimedIdentity, _identityOf(_session));
  // Presentation only: a checkout's technical guest session is not yet a home.
  String? _guestHomeUserId;
  bool get isGuestActionBusy =>
      _guestActionOwner != null ||
      _guestRetryDelay != null ||
      _guestRenewing ||
      _guestResuming;
  String? get guestMessageKey => _guestMessage;
  Future<bool> beginGuestPurchase(PlaySubscriptionPlan plan) =>
      _beginGuestPurchase(plan);
  Future<bool> restoreGuestPurchases() => _restoreGuestPurchases();
  void dismissGuestOutcome() => _dismissGuestOutcome();

  /// Without an account, or with a guest never activated, the only receipt
  /// found carries no account token (an offer code redeemed in the App Store):
  /// no guest is recovered from it, and only the store's management shows or
  /// ends that subscription.
  bool get canManageUnlinkedGuestReceipt =>
      !_disposed &&
      !canShowHome &&
      !isGuestActionBusy &&
      _guestMessage == BillingController.playExistingReceiptMessageKey &&
      _billing.supportsPlay;

  Future<void> openUnlinkedGuestReceiptManagement() async {
    if (!canManageUnlinkedGuestReceipt) return;
    if (await _billing.openStoreManagement() || _disposed) return;
    _guestMessage = 'billing.managementError';
    notifyListeners();
  }

  /// [onCredentialsAccepted]: as for [signIn], once the account holds these
  /// credentials, before the profile that removes the form is published.
  Future<bool> claimGuestAccount({
    required String email,
    required String password,
    VoidCallback? onCredentialsAccepted,
  }) => _claimGuestAccount(
    email: email,
    password: password,
    onCredentialsAccepted: onCredentialsAccepted,
  );

  /// The page of that creation was left: its refusal means nothing elsewhere.
  void leaveGuestClaim() => _leaveGuestClaim();
  Future<bool> refreshGuestAccount() => _refreshGuestAccount();
  int _locationsRefreshGeneration = 0;
  // A non-empty catalogue is published. One that failed or came back empty is
  // loaded again once an account is restored, the app resumes or the tunnel
  // stops (OFFLINE-RESTORE-CATALOGUE-01).
  bool _catalogueLoaded = false;
  // The saved destination outlives a startup catalogue that failed.
  String? _preferredLocationId;
  // An enrolment may have succeeded before we learned the device ID.
  // Only a choice made since then can authorize moving that identity.
  ({Location at, int generation})? _firstRegistration;
  // The location of this device, selected though the catalogue left it out,
  // and whether its row was never read: only its profiles are known then.
  Location? _keptLocation;
  // The last row read of each location, which the catalogue may leave out.
  final Map<String, Location> _catalogueRows = <String, Location>{};
  int _capacityRejectionGeneration = 0;
  final Map<String, int> _capacityRejectedLocations = {};
  int _devicesRefreshGeneration = 0;
  int _locationSelectionGeneration = 0;
  bool _sessionExpired = false;
  // An abandoned automatic admission ends like an expiry in native storage
  // (automatic guest recovery is kept) but without the expiry notice. Only a
  // voluntary end revokes recovery.
  bool _sessionAbandoned = false;
  // Whether one request of the end in progress is voluntary (it revokes guest
  // recovery), and the causes already sent: a later cause joins the same end.
  bool _terminationVoluntary = false;
  bool _terminationDeletedGuest = false;
  bool _terminationDeletedAccount = false;
  final Set<SessionEndCause> _sentEndCauses = <SessionEndCause>{};
  // The server owns the expiry of a session it delivered in this process; the
  // device clock is trusted only for a session read back from storage.
  AuthSession? _issuedSession;
  // A delivered session the device clock already placed in the past.
  // Only the issuing server's clock or a 401 can trigger its renewal.
  AuthSession? _clockAheadSession;
  // The native error already shown (and maybe dismissed since): each error
  // is shown once.
  String? _shownNativeError;
  // A transient Keystore read keeps the stored session in place: restoration
  // stays pending until a retry can read it.
  bool _storedSessionUnreadable = false;
  bool _storedSessionReading = false;
  SessionTerminationResult? sessionTermination;
  int _terminationGeneration = 0;
  static const Duration _sessionWriteDrainLimit = Duration(seconds: 10);
  static const Duration _sessionClearLimit = Duration(seconds: 30);

  bool _sessionLive(AuthSession session) {
    // Native code renews its access: that access no longer dates its end.
    if (_identityOf(session)!.renewal == _AccessRenewal.renewable) return true;
    final serverNow = session.serverNow;
    if (serverNow != null) return session.expiresAt.isAfter(serverNow);
    return identical(session, _issuedSession) ||
        session.expiresAt.isAfter(DateTime.now());
  }

  // The identity of each session, shared by the renewals of its access token
  // (see _SessionIdentity).
  final Expando<_SessionIdentity> _sessionIdentities =
      Expando<_SessionIdentity>('sessionIdentity');
  // Requests to native code about the access, answered and adopted in order.
  Future<void> _renewals = Future<void>.value();
  // The renewal asked after a 401, which other 401s to that access join.
  _UnauthorizedRenewal? _unauthorizedRenewal;
  // A native logout not yet written down (_clearNativeSession waits for it).
  Future<void>? _pendingNativeLogout;
  static const Duration _accessRenewalMargin = Duration(minutes: 5);
  static const Duration _renewalWaitLimit = Duration(seconds: 25);

  _SessionIdentity? _identityOf(AuthSession? session) => session == null
      ? null
      : _sessionIdentities[session] ??= _SessionIdentity();

  SessionRenewalStore? get _renewalStore => _sessionStore is SessionRenewalStore
      ? _sessionStore as SessionRenewalStore
      : null;

  /// Neither a guest nor a restricted Play session: those keep their own
  /// resume path and are never converted.
  bool get _personalSession {
    final UserProfile? value = profile;
    return value != null && !value.isGuest && !value.profileRedacted;
  }

  static bool _accessExpiring(AuthSession session) =>
      !session.expiresAt.isAfter(DateTime.now().add(_accessRenewalMargin));

  // Opens the scope of a new admission, without the expiry of a previous end
  // (a guest token renewal continues its lineage instead). The caller first
  // retires the scope it replaces, if that one is still live.
  void _openSessionScope() {
    _sessionOperation = SessionOperation();
    _sessionExpired = false;
  }

  // The server's session is kept although the device clock already places its
  // end in the past (C4-04). A later launch would judge the stored copy
  // expired, so the user is told how to keep it.
  void _noticeClockAhead(AuthSession session) {
    if (identical(session, _issuedSession) &&
        !session.expiresAt.isAfter(DateTime.now())) {
      _clockAheadSession = session;
      notice = _controllerNotice('device_clock_ahead');
    }
  }

  Future<T> _sessionWrite<T>(
    SessionOperation operation,
    Future<T> Function() write, {
    _MigrationContext? migrationContext,
    _IdentityOperation? identityContext,
    IpActivationAttempt? networkAttempt,
  }) {
    final Future<T> result = ConnectionTiming.measure(
      'storage.session_queue_write',
      () => _sessionWrites.then((_) {
        ConnectionTiming.event('storage.session_queue_acquired');
        operation.check();
        migrationContext?.check();
        identityContext?.check();
        networkAttempt?.check();
        return ConnectionTiming.measure('storage.session_write', write);
      }),
    );
    _sessionWrites = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  ThemeMode themeMode = ThemeMode.system;
  Locale? locale;

  /// The saved protocol choice. Only this choice is persisted; a location
  /// change never rewrites it from the engine of the running tunnel.
  ProtocolPreference protocolPreference = ProtocolPreference.automatic;

  // Dismissing a storage notice does not mean the active choice was saved.
  bool _protocolSaveFailed = false;
  bool get protocolSaveFailed => _protocolSaveFailed;

  /// The first engine to try. The runtime reports which engine succeeded.
  VpnProtocol get selectedProtocol => protocolPreference.engine;
  VpnRuntimeState tunnelState = const VpnRuntimeState(
    phase: VpnRuntimePhase.idle,
  );
  List<Location> locations = const <Location>[];
  Location? selectedLocation;
  DeviceList deviceList = const DeviceList(limit: 2, devices: <VpnDevice>[]);
  UserProfile? profile;
  AuthSession? _session;
  Object? _amneziaRenewalLineage;
  ({Object lineage, DateTime deadline, ApiFailure error})? _amneziaRetry;
  SessionOperation? _amneziaActivation;
  String? _currentDeviceId;
  int _deviceEpoch = 0;
  String? get currentDeviceId => _currentDeviceId;
  set currentDeviceId(String? value) {
    _firstRegistration = null;
    if (value != _currentDeviceId) {
      _deviceEpoch++;
      _resetMigration();
      _forgetRevocation();
      _devicesDoubtful = false;
      _silentProfile = null;
      // The certificate shown belongs to the previous device.
      openVpnCertificate = null;
      _certificateReads++;
    }
    _currentDeviceId = value;
  }

  /// Lifetime of this device's stored OpenVPN certificate, for display only:
  /// whether a connection renews it is decided again at that connection, by
  /// the native reconnections, and for a running tunnel by
  /// [_renewDueOpenVpnCertificate]. Null without a stored certificate.
  OpenVpnCertificateStatus? openVpnCertificate;
  int _certificateReads = 0;

  /// Reads the certificate again after anything that can replace it. A failed
  /// read shows nothing; an answer for a previous account or device is dropped.
  Future<void> _refreshOpenVpnCertificate() async {
    final int read = ++_certificateReads;
    final String? account = profile?.userId;
    final String? device = currentDeviceId;
    OpenVpnCertificateStatus? status;
    if (account != null && device != null) {
      try {
        status = await _tunnel.getOpenVpnCertificateStatus(
          accountId: account,
          deviceId: device,
        );
      } catch (_) {
        status = null;
      }
    }
    if (_disposed || read != _certificateReads) return;
    if (status?.notAfter == null) status = null;
    final OpenVpnCertificateStatus? shown = openVpnCertificate;
    if (shown?.phase == status?.phase &&
        shown?.notAfter == status?.notAfter &&
        shown?.renewalPending == status?.renewalPending) {
      return;
    }
    openVpnCertificate = status;
    notifyListeners();
  }

  /// Renewing replaces the certificate, then stops the tunnel and reconnects
  /// with OpenVPN: it is offered from a settled state only, like a protocol
  /// change.
  bool get canRenewOpenVpnCertificate =>
      !_disposed &&
      !isInitializing &&
      !isAuthenticating &&
      !isRestoringAccount &&
      !isConnecting &&
      !isChangingLocation &&
      !isIdentityBusy &&
      !isRevoking &&
      !isDisconnecting &&
      !isLocationMigrationLocked &&
      openVpnRevocation == null &&
      openVpnCertificate != null &&
      (tunnelState.phase == VpnRuntimePhase.idle ||
          tunnelState.phase == VpnRuntimePhase.error ||
          tunnelState.phase == VpnRuntimePhase.connected) &&
      _renewalLocationOffersOpenVpn;

  /// The device list names a device's location without its protocols: only
  /// the catalogue row tells whether OpenVPN is offered there. A location the
  /// loaded catalogue does not list is left to the server, which refuses the
  /// renewal with its own notice.
  bool get _renewalLocationOffersOpenVpn {
    final Location? device = activeDeviceLocation;
    final Location? location = device ?? selectedLocation;
    if (location == null) return false;
    for (final Location offered in locations) {
      if (offered.id == location.id) {
        return offered.supports(VpnProtocol.openVpn);
      }
    }
    return device != null || location.supports(VpnProtocol.openVpn);
  }

  // The last automatic renewal: its account and device, the certificate it
  // started from, and when.
  ({String scope, DateTime notAfter, DateTime started})? _automaticRenewal;
  // [_timesHidden] when the app last looked for a certificate due.
  int _renewalChecked = 0;

  /// An OpenVPN session lives in the extension, which has neither the
  /// session nor the API: nothing there renews its certificate, and Core
  /// keeps the profile it started with. The server refuses that certificate
  /// once expired, at the next TLS negotiation (an hour at most), and the
  /// tunnel ends. At startup and at each return to the foreground, a
  /// connected OpenVPN tunnel whose certificate expires within seven days,
  /// or has expired, is therefore renewed and reconnected at the device's
  /// location by [_renewOpenVpnProfile]: from a settled state only, with its
  /// owner and its cancellation by a stop. The new certificate is asked for
  /// through the running tunnel: a refusal leaves it running, with a notice,
  /// and so does an app hidden before that request. The node ends the session
  /// of the certificate it replaces before the API answers, though: that
  /// answer is lost as a rule, and the same request is then sent again with
  /// the tunnel stopped. An identity the API revoked is cleaned, which stops
  /// the tunnel. A tunnel left running without the app until its certificate
  /// expires still ends.
  ///
  /// A renewal which stopped the tunnel and got no answer left the person
  /// without VPN: the next return takes it up again, unless a connection, a
  /// stop or another choice of location or protocol came since. It is not
  /// kept once the app is closed: the next connection then renews.
  ///
  /// Attempts beside a running tunnel are spaced. The same certificate is
  /// tried once an hour at most, so that a refusal's notice is not repeated
  /// at each return. The next return tries again only when nothing was sent
  /// before the app was hidden, or when the API may have replaced the
  /// certificate: the answer was lost, or native code refused to reconnect
  /// before the stop. A return that finds an attempt under way has its own
  /// once that one ends. A certificate obtained since the last attempt is
  /// renewed again only once expired or past half its lifetime, counted from
  /// that attempt: short certificates, due as soon as issued, do not stop the
  /// tunnel at each return. A Retry-After of the API is waited for silently.
  Future<void> _renewDueOpenVpnCertificate() async {
    bool connected() =>
        tunnelState.phase == VpnRuntimePhase.connected &&
        tunnelState.protocol == VpnProtocol.openVpn;
    if (_disposed || _appInBackground) return;
    _renewalChecked = _timesHidden;
    final _InterruptedRenewal? interrupted = _interruptedRenewal;
    bool resumes() =>
        interrupted != null &&
        identical(interrupted, _interruptedRenewal) &&
        interrupted.locationId == selectedLocation?.id &&
        interrupted.preference == protocolPreference &&
        (tunnelState.phase == VpnRuntimePhase.idle ||
            tunnelState.phase == VpnRuntimePhase.error);
    if (!connected() && !resumes()) return;
    final SessionOperation operation = _sessionOperation;
    final String? account = profile?.userId;
    final String? device = currentDeviceId;
    if (account == null || device == null) return;
    // Read again: the phase shown may date from before the app was hidden,
    // and only this answer carries a deadline of the API.
    await _refreshOpenVpnCertificate();
    final OpenVpnCertificateStatus certificate;
    try {
      certificate = await _tunnel.getOpenVpnCertificateStatus(
        accountId: account,
        deviceId: device,
      );
    } catch (_) {
      return;
    }
    final DateTime? notAfter = certificate.notAfter;
    if (_disposed ||
        _appInBackground ||
        !operation.isCurrent ||
        notAfter == null ||
        certificate.retryAfterSeconds != null ||
        (certificate.phase != OpenVpnCertificatePhase.expiring &&
            certificate.phase != OpenVpnCertificatePhase.expired) ||
        profile?.userId != account ||
        currentDeviceId != device ||
        !(connected() || resumes()) ||
        !isSignedIn ||
        sessionTermination != null ||
        _disconnectsInFlight > 0 ||
        !canRenewOpenVpnCertificate) {
      return;
    }
    final String scope = '$account/$device';
    final DateTime now = DateTime.now();
    final ({String scope, DateTime notAfter, DateTime started})? last =
        _automaticRenewal;
    if (connected() && last != null && last.scope == scope) {
      if (notAfter == last.notAfter) {
        if (now.difference(last.started) < const Duration(hours: 1)) return;
      } else if (certificate.phase != OpenVpnCertificatePhase.expired &&
          notAfter.difference(now) * 2 > notAfter.difference(last.started)) {
        return;
      }
    }
    _automaticRenewal = (scope: scope, notAfter: notAfter, started: now);
    final int hidden = _timesHidden;
    await _renewOpenVpnProfile(
      automatic: true,
      resumed: connected() ? null : interrupted,
    );
    // The app was hidden, then came back while this work kept it from
    // starting any: that return is served now.
    if (_renewalChecked > hidden) await _renewDueOpenVpnCertificate();
  }

  /// The API may have acted on a request whose answer never came: the
  /// transport failed, a success could not be read, or a gateway answered in
  /// its place, without any code of the API.
  static bool _answerLost(ApiFailure error) =>
      error is ApiNetworkException ||
      error is ApiProtocolException ||
      (error.code == 'api_error' &&
          const <int>{502, 503, 504}.contains(error.statusCode));

  /// The certificate of a renewal answered by [error] may well be issued: the
  /// answer was lost, or the node had not confirmed it yet when the API
  /// stopped waiting. The same CSR then obtains it.
  static bool _renewalUnderWay(ApiFailure error) =>
      _answerLost(error) ||
      (error.statusCode == 409 && error.code == 'openvpn_operation_pending');

  /// No request reached the API, or it was refused before a failed
  /// access rotation. Neither case could have replaced the certificate.
  static bool _neverSent(ApiFailure error) =>
      error is ApiNetworkException &&
      (error.definitelyNotSent ||
          const <String>{
            'dns',
            'connect',
            'tls',
            'client',
          }.contains(error.stage));

  /// What a renewal waits for an answer through the tunnel whose certificate
  /// it replaces: the API waits up to 8 s for the node before it answers.
  static const Duration _renewalAnswerWait = Duration(seconds: 10);

  /// How often a renewal is sent again without its tunnel, and the spacing.
  static const int _renewalResends = 3;
  static const Duration _renewalResendPause = Duration(seconds: 2);

  // An automatic renewal that stopped the tunnel and got no answer, until
  // connection work or a tunnel follows it.
  _InterruptedRenewal? _interruptedRenewal;

  _MigrationContext? _migrationContext;
  _MigrationContext? _migrationStartRequest;
  // The follow of a pending migration that a running tunnel held at the
  // account's restoration or a guest renewal, and that migration's id
  // ([_followMigrationHeldByTunnel]).
  ({_MigrationContext context, String migrationId})? _heldMigrationFollow;
  OpenVpnRevocationResult? _revocationResult;
  _IdentityOperation? _revocationOperation;
  Future<void>? _revocationTask;
  final Set<String> _completedRevocations = {};
  OpenVpnRevocationResult? get openVpnRevocation =>
      _revocationOperation?.isCurrent == true ? _revocationResult : null;

  // One revoked identity, as remembered once its cleanup is complete.
  static String _revocationKey(OpenVpnRevocationResult revocation) =>
      '${revocation.accountId}/${revocation.deviceId}/${revocation.csrSha256}';

  // The device or the session it was known for is gone.
  void _forgetRevocation() {
    _revocationResult = null;
    _revocationOperation = null;
    _revocationTask = null;
  }

  /// The account, its session (whatever renewal of its access token is
  /// current) and its device binding are still the given ones.
  bool _identityIs(
    String? account,
    _SessionIdentity? session,
    String? deviceId,
    int deviceEpoch,
  ) =>
      profile?.userId == account &&
      identical(_identityOf(_session), session) &&
      currentDeviceId == deviceId &&
      _deviceEpoch == deviceEpoch;

  _IdentityOperation _identityScope(
    String? deviceId, {
    _MigrationContext? migrationContext,
  }) {
    final operation = _sessionOperation;
    final account = profile?.userId;
    final session = _identityOf(_session);
    final epoch = _deviceEpoch;
    return _IdentityOperation(
      operation,
      () =>
          account != null &&
          _identityIs(account, session, deviceId, epoch) &&
          (migrationContext?.isCurrent ?? true),
    );
  }

  Future<void> retryOpenVpnRevocation() async {
    if (isIdentityBusy) return;
    final result = openVpnRevocation;
    final context = _revocationOperation;
    if (result == null || context == null || result.inProgress) return;
    final owner = _IdentityMutation();
    _identityMutation = owner;
    try {
      await _cleanOpenVpnRevocation(context, result);
    } on SessionOperationCancelled {
      // The replacing session or device owns subsequent UI and cleanup.
    } finally {
      if (identical(_identityMutation, owner)) {
        _identityMutation = null;
        if (context.isCurrent) notifyListeners();
      }
    }
  }

  Future<void> _cleanOpenVpnRevocation(
    _IdentityOperation context,
    OpenVpnRevocationResult target,
  ) {
    context.check();
    if (_revocationTask != null) return _revocationTask!;
    _revocationOperation = context;
    _revocationResult = target.waiting();
    notice = null;
    notifyListeners();
    final done = Completer<void>();
    _revocationTask = done.future;
    unawaited(() async {
      try {
        context.check();
        final result = await _tunnel.cleanRevokedOpenVpnIdentity(
          accountId: target.accountId,
          deviceId: target.deviceId,
          csrSha256: target.csrSha256,
        );
        context.check();
        if (result.accountId != target.accountId ||
            result.deviceId != target.deviceId ||
            result.csrSha256 != target.csrSha256) {
          throw const NativeVpnException('invalid_arguments');
        }
        if (result.stale || result.isComplete) {
          _completedRevocations.add(_revocationKey(target));
          _revocationResult = null;
          if (result.isComplete) {
            notice = const AppNotice(
              titleKey: 'openvpnCleanup.title',
              messageKey: 'openvpnCleanup.complete',
            );
          }
        } else {
          _revocationResult = result;
        }
        done.complete();
      } catch (error, stack) {
        if (!context.isCurrent) {
          done.completeError(const SessionOperationCancelled(), stack);
        } else {
          _revocationResult = OpenVpnRevocationResult(
            accountId: target.accountId,
            deviceId: target.deviceId,
            csrSha256: target.csrSha256,
            tunnelStopped: _revocationResult?.tunnelStopped ?? false,
            storageError: 'openvpn_identity_clear_failed',
          );
          done.complete();
        }
      } finally {
        // Released even when its scope ended without a device or session
        // change (a cancelled migration): a later cleanup must not join it.
        if (identical(_revocationTask, done.future)) {
          _revocationTask = null;
          if (context.isCurrent) notifyListeners();
        }
      }
    }());
    return done.future;
  }

  int _networkAttemptEpoch = 0;

  IpActivationAttempt _networkAttempt() {
    final epoch = ++_networkAttemptEpoch;
    final operation = _sessionOperation;
    final account = profile?.userId;
    final session = _identityOf(_session);
    final location = selectedLocation?.id;
    final preference = protocolPreference;
    final locationChange = _locationChangeOperation;
    return IpActivationAttempt(
      deviceId: currentDeviceId,
      deviceEpoch: _deviceEpoch,
      matches: (attempt) =>
          (locationChange?.isCurrent ?? true) &&
          !_disposed &&
          operation.isCurrent &&
          epoch == _networkAttemptEpoch &&
          location == selectedLocation?.id &&
          preference == protocolPreference &&
          _identityIs(account, session, attempt.deviceId, attempt.deviceEpoch),
    );
  }

  Future<void> _refreshIpCapability(
    IpActivationAttempt attempt,
    String locationId, {
    bool amnezia = false,
  }) => ConnectionTiming.measure('prepare.capabilities', () async {
    attempt.check();
    final SessionOperation operation = _sessionOperation;
    final int generation = ++_locationsRefreshGeneration;
    final int capacityGeneration = _capacityRejectionGeneration;
    isLoadingLocations = true;
    notifyListeners();
    try {
      // The first request of a change of location, just after its tunnel
      // stopped. Lost, it ended an AmneziaWG change for good and cost the
      // other protocols their IPv6 (VM campaign of 14/12, D3).
      final received = await _resendAfterTunnelStop(
        _api.locations,
        check: attempt.check,
      );
      attempt.check();
      if (generation == _locationsRefreshGeneration) {
        _setCatalogue(_filterCapacityRejections(received, capacityGeneration));
      }
      final matching = received.where((item) => item.id == locationId);
      if (amnezia) {
        final offered = matching.firstOrNull;
        if (generation == _locationsRefreshGeneration && offered != null) {
          selectedLocation = offered;
        }
        // The profile this device has there does not need the catalogue.
        final Location? served = offered ?? _amneziaLocation;
        if (served == null || !served.supports(VpnProtocol.amneziaWg)) {
          throw const _ControllerFailure('protocol_unavailable_at_location');
        }
        attempt.requestIpv6 = served.supportsAmneziaIpv6;
      } else {
        attempt.requestIpv6 =
            matching.isNotEmpty && matching.first.supportsIpv6;
      }
    } on ApiFailure {
      attempt.check();
      if (amnezia) rethrow;
      // Omission preserves an existing device's family choice on the server.
      attempt.requestIpv6 = false;
    } finally {
      if (!_disposed &&
          operation.isCurrent &&
          generation == _locationsRefreshGeneration) {
        isLoadingLocations = false;
        notifyListeners();
      }
    }
  });

  /// As a tunnel stops, Android destroys the sockets of the VPN's network,
  /// and for a moment a new connection still leaves by it: a request sent
  /// then dies before it reaches the API. For a few seconds after a stop,
  /// an idempotent request the network dropped is sent again once the
  /// network has settled. A timeout is never waited for twice.
  Future<T> _resendAfterTunnelStop<T>(
    Future<T> Function() send, {
    required void Function() check,
  }) async {
    for (var sent = 0; ; sent++) {
      try {
        return await send();
      } on ApiNetworkException catch (error) {
        check();
        final Stopwatch? stopped = _tunnelStopped;
        if (sent == _resendPauses.length ||
            stopped == null ||
            stopped.elapsed > const Duration(seconds: 5) ||
            error.code == 'network_timeout' ||
            error.stage == 'client') {
          rethrow;
        }
        await _migrationDelay(_resendPauses[sent]);
        check();
      }
    }
  }

  static const List<Duration> _resendPauses = <Duration>[
    Duration(milliseconds: 400),
    Duration(milliseconds: 1200),
  ];

  /// Sends an idempotent request again when its answer is lost, a gateway's
  /// 502, 503 or 504 included: the API may have carried it out. A refusal of
  /// the API itself is final, and a timeout is never waited for twice.
  Future<T> _resendLostAnswer<T>(
    Future<T> Function() send, {
    required Future<void> Function(Future<void> pending) wait,
    required void Function() check,
  }) async {
    for (var sent = 0; ; sent++) {
      try {
        return await send();
      } on ApiFailure catch (error) {
        check();
        if (sent == _resendPauses.length ||
            !_answerLost(error) ||
            error.code == 'network_timeout') {
          rethrow;
        }
        await wait(_migrationDelay(_resendPauses[sent]));
        check();
      }
    }
  }

  void _showIpv4Fallback(
    IpActivationAttempt attempt, {
    required bool dualStack,
  }) {
    attempt.check();
    if (attempt.fellBack && !dualStack) {
      notice = const AppNotice(
        titleKey: 'network.title',
        messageKey: 'network.ipv4Fallback',
      );
    }
  }

  /// Sends the creation or renewal of this device's OpenVPN profile. Its
  /// CSR may have obtained a certificate that has expired since: the API
  /// answers 409 openvpn_renewal_expired and that CSR can never renew, so a
  /// new key is renewed once more at once. The result says whether the
  /// activation renews, which a creation answered that way then does.
  Future<({OpenVpnActivation activation, bool renewal})>
  _requestOpenVpnActivation({
    required _IdentityOperation context,
    required String accountId,
    required String deviceId,
    required String csr,
    required bool renewal,
    required IpActivationAttempt networkAttempt,
    Duration? answerWait,
    void Function()? beforeRenewal,
    void Function()? checkRenewal,
  }) async {
    try {
      return (
        activation: await _sendOpenVpnActivation(
          context: context,
          accountId: accountId,
          deviceId: deviceId,
          csr: csr,
          renewal: renewal,
          networkAttempt: networkAttempt,
          answerWait: answerWait,
          beforeRenewal: beforeRenewal,
          checkRenewal: checkRenewal,
        ),
        renewal: renewal,
      );
    } on ApiFailure catch (error) {
      context.check();
      if (error.statusCode != 409 || error.code != 'openvpn_renewal_expired') {
        rethrow;
      }
    }
    final String newKey = await _tunnel.getOrCreateOpenVpnCsr(
      accountId: accountId,
      deviceId: deviceId,
      renewal: true,
      replacePending: true,
    );
    context.check();
    return (
      activation: await _sendOpenVpnActivation(
        context: context,
        accountId: accountId,
        deviceId: deviceId,
        csr: newKey,
        renewal: true,
        networkAttempt: networkAttempt,
        answerWait: answerWait,
        beforeRenewal: beforeRenewal,
        checkRenewal: checkRenewal,
      ),
      renewal: true,
    );
  }

  /// The API's 429 on an OpenVPN profile request names the seconds left in
  /// its hour (six creations or renewals per device): native code keeps that
  /// deadline for Flutter and for its own renewals, and nothing is sent
  /// before it. [answerWait] bounds only the POST, never a session rotation
  /// after a refusal. The transport knows whether it could have been sent
  /// and keeps an HTTP refusal even if its body timed out.
  Future<OpenVpnActivation> _sendOpenVpnActivation({
    required _IdentityOperation context,
    required String accountId,
    required String deviceId,
    required String csr,
    required bool renewal,
    required IpActivationAttempt networkAttempt,
    Duration? answerWait,
    void Function()? beforeRenewal,
    void Function()? checkRenewal,
  }) async {
    context.check();
    void check() {
      context.check();
      networkAttempt.check();
      _checkP2pChoice();
    }

    void beforeWrite() {
      check();
      checkRenewal?.call();
    }

    Future<OpenVpnActivation> send(bool ipv6) {
      var afterUnauthorized = false;
      return _authorized((access) {
        if (!renewal) {
          return ApiRequestDeadline.guarded(
            () => _api.createOpenVpnProfile(
              token: access,
              deviceId: deviceId,
              csrPem: csr,
              requestIpv6: ipv6,
            ),
            beforeWrite: check,
          );
        }
        Future<OpenVpnActivation> renew() => _api.renewOpenVpnProfile(
          token: access,
          deviceId: deviceId,
          csrPem: csr,
          requestIpv6: ipv6,
        );
        // Only a 401 followed by a successful access rotation invokes
        // this callback twice. No certificate was issued by the refusal.
        if (afterUnauthorized) beforeWrite();
        beforeRenewal?.call();
        afterUnauthorized = true;
        return answerWait == null
            ? ApiRequestDeadline.guarded(renew, beforeWrite: beforeWrite)
            : ApiRequestDeadline.run(answerWait, renew, beforeWrite: beforeWrite);
      }, check: check);
    }

    try {
      final activation = await networkAttempt.request(
        send,
        checkIdentity: context.check,
      );
      context.check();
      return activation;
    } on ApiFailure catch (error) {
      context.check();
      if (error.statusCode == 429) {
        if (error.retryAfterSeconds case final int seconds when seconds > 0) {
          await _deferOpenVpnRequests(accountId, deviceId, seconds);
        }
        rethrow;
      }
      if (error.statusCode != 409 || error.code != 'openvpn_profile_revoked') {
        rethrow;
      }
      await _cleanOpenVpnRevocation(
        context,
        OpenVpnRevocationResult(
          accountId: accountId,
          deviceId: deviceId,
          csrSha256: sha256.convert(utf8.encode(csr)).toString(),
        ),
      );
      context.check();
      throw const _OpenVpnRevocationHandled();
    }
  }

  /// A failed native write only loses the deadline: the API's next refusal
  /// names the time left again.
  Future<void> _deferOpenVpnRequests(
    String accountId,
    String deviceId,
    int seconds,
  ) async {
    try {
      await _tunnel.deferOpenVpnProfileRequests(
        accountId: accountId,
        deviceId: deviceId,
        retryAfterSeconds: seconds,
      );
    } catch (_) {}
  }

  /// The API's 429 still holds this device: shown as that refusal, with the
  /// time left, and nothing is sent.
  static ApiException _openVpnRequestsHeld(int seconds) => ApiException(
    statusCode: 429,
    errorCode: 'rate_limited',
    retryAfterSeconds: seconds,
  );

  Object? _connectionOwner;
  _LocationChangeOperation? _locationChangeOperation;
  int _disconnectsInFlight = 0;
  // The identity work in flight (a device revocation, an identity reset or a
  // revoked OpenVPN identity cleanup): the object itself is its ownership.
  _IdentityMutation? _identityMutation;
  bool get isIdentityBusy =>
      _identityMutation != null || _connectionOwner != null;
  DeviceLocationMigration? get locationMigration {
    final _MigrationContext? context = _migrationContext;
    return context != null && context.isCurrent ? context.value : null;
  }

  Object _beginConnectionWork() {
    final Object owner = Object();
    _connectionOwner = owner;
    isConnecting = true;
    _announceAppRequest(true);
    _attemptBaseState = tunnelState;
    _attemptStateMoved = false;
    _attemptStarted = false;
    return owner;
  }

  /// Tells native code that connection work of the application begins or
  /// ends. Between the stop of a tunnel and the command that starts the next
  /// one (a change of location or of protocol), Android's quick tile would
  /// offer the profile being replaced, and iOS could freeze the application
  /// the person has just left, with no tunnel. Calls leave in order and their
  /// answers are not awaited: native code that could not be told changes
  /// nothing here.
  void _announceAppRequest(bool pending) {
    if (_appRequestAnnounced == pending) return;
    _appRequestAnnounced = pending;
    final VpnTunnelGateway tunnel = _tunnel;
    if (tunnel is! VpnAppRequestGateway) return;
    unawaited(
      (tunnel as VpnAppRequestGateway)
          .setAppRequest(pending: pending)
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  // The only place connection work ends: its owner and the public flag are
  // released together.
  void _releaseConnectionWork() {
    _amneziaActivation?.invalidate();
    _amneziaActivation = null;
    _connectionOwner = null;
    isConnecting = false;
    _interruptedRenewal = null;
    _announceAppRequest(false);
    // Native code says `connected` before it answers the start: a tunnel
    // proven during this work had its stealth entries left to now, when
    // they are past their refresh date (never during a disconnection).
    if (tunnelState.phase == VpnRuntimePhase.connected && !isDisconnecting) {
      _refreshStealthAfterConnection();
    }
  }

  void _resetMigration() {
    final _MigrationContext? previous = _migrationContext;
    previous?.invalidate();
    _migrationContext = null;
    _heldMigrationFollow = null;
    if (previous?.connectionOwner != null &&
        identical(previous!.connectionOwner, _connectionOwner)) {
      _releaseConnectionWork();
    }
  }

  _MigrationContext _migrationScope() {
    _sessionOperation.check();
    final String? userId = profile?.userId;
    final _SessionIdentity? identity = _identityOf(_session);
    if (userId == null || identity == null) {
      throw const SessionOperationCancelled();
    }
    final _MigrationContext? existing = _migrationContext;
    if (existing != null && existing.isCurrent) return existing;
    _resetMigration();
    final String? deviceId = currentDeviceId;
    final int deviceEpoch = _deviceEpoch;
    final SessionOperation session = _sessionOperation;
    final locationChange = _locationChangeOperation?.isCurrent == true
        ? _locationChangeOperation
        : null;
    return _migrationContext = _MigrationContext(
      session: _sessionOperation,
      userId: userId,
      identity: identity,
      deviceId: deviceId,
      matchesAccount: () =>
          !_disposed &&
          identical(session, _sessionOperation) &&
          _identityIs(userId, identity, deviceId, deviceEpoch),
      matches: () =>
          (locationChange?.isCurrent ?? true) &&
          profile?.userId == userId &&
          identical(_identityOf(_session), identity) &&
          currentDeviceId == deviceId,
    );
  }

  AppNotice? notice;
  bool isInitializing = true;
  bool isLoadingLocations = false;
  bool isLoadingDevices = false;
  // The authentication attempt in flight, if any: its owner is the attempt.
  Object? _authenticationOwner;
  Object? _deletionOwner;
  _RegisteredDeletion? _registeredDeletion;
  int _authenticationGeneration = 0;
  bool get _isAuthenticating => _authenticationOwner != null;
  bool get isAuthenticating =>
      _isAuthenticating || _googleAuth.hasPendingIntent;
  // For tests: true marks an attempt no request of this controller owns
  // (a real attempt in flight keeps its ownership); false ends any attempt.
  set isAuthenticating(bool value) =>
      _authenticationOwner = value ? _authenticationOwner ?? Object() : null;

  Object _beginAuthentication() {
    final owner = Object();
    _authenticationGeneration++;
    _authenticationOwner = owner;
    return owner;
  }

  bool _ownsAuthentication(Object owner) =>
      !_disposed && identical(_authenticationOwner, owner);

  void _finishAuthentication(Object owner) {
    if (!_ownsAuthentication(owner)) return;
    _authenticationOwner = null;
  }

  bool isConnecting = false;
  bool get isRevoking => _identityMutation?.revokesDevice ?? false;
  bool mayNeedEmailVerification = false;

  bool get isRestoringAccount =>
      _accountRestorationOwner != null || _storedSessionReading;
  bool get hasPendingAccountRestoration =>
      (_session != null || _storedSessionUnreadable) && !isSignedIn;
  bool get isSignedIn =>
      _session != null && profile != null && !isRestoringAccount;
  bool get canShowHome =>
      isSignedIn &&
      (profile?.isGuest == false || _guestHomeUserId == profile?.userId);
  String? get token => _session?.accessToken;

  /// Opaque identity of the current session. A renewal of its access token
  /// keeps it; any other session, even with an equal token, has another one.
  Object? get sessionIdentity => _identityOf(_session);

  /// NetworkExtension can retain a tunnel after a failed stop, for any
  /// protocol. Keep the stop available until iOS reports its release.
  bool get needsStopConfirmation =>
      PlatformFeatures.isIos &&
      tunnelState.phase == VpnRuntimePhase.error &&
      !tunnelState.noTunnelLeft;
  bool get isTunnelActive =>
      tunnelState.phase != VpnRuntimePhase.idle &&
      (tunnelState.phase != VpnRuntimePhase.error || needsStopConfirmation);
  bool get isConnected => tunnelState.phase == VpnRuntimePhase.connected;
  bool get isDisconnecting => _disconnectsInFlight > 0;
  bool get isStartingLocationMigration =>
      _migrationStartRequest?.isAccountCurrent ?? false;
  bool get canSelectProtocol =>
      !_disposed &&
      !isInitializing &&
      !isAuthenticating &&
      !isRestoringAccount &&
      !isConnecting &&
      !isChangingLocation &&
      !isIdentityBusy &&
      !isRevoking &&
      !isDisconnecting &&
      !isTunnelActive &&
      !isLocationMigrationLocked;
  bool get canCancelConnectionAttempt =>
      !_disposed &&
      _sessionOperation.isCurrent &&
      !isDisconnecting &&
      (isConnecting ||
          isChangingLocation ||
          tunnelState.phase == VpnRuntimePhase.authorizing ||
          tunnelState.phase == VpnRuntimePhase.preparing ||
          tunnelState.phase == VpnRuntimePhase.connecting);

  /// The phase the connection card shows. Native code reports its first phase
  /// only once the API and identity steps are done (up to seconds with
  /// OpenVPN), while the button already offers Cancel. Until then an attempt
  /// this controller started shows « Préparation » instead of a stale
  /// « Déconnecté » or the previous attempt's error. Any phase native code
  /// reports wins, so the card never claims a tunnel it has not reported.
  VpnRuntimePhase get presentedTunnelPhase {
    final VpnRuntimePhase phase = tunnelState.phase;
    if (!canCancelConnectionAttempt) return phase;
    final bool startsTunnel =
        isChangingLocation ||
        (_connectionOwner != null &&
            identical(_connectionOwner, _tunnelAttemptOwner));
    if (!startsTunnel) return phase;
    final VpnRuntimeState? base = _attemptBaseState;
    if (phase == VpnRuntimePhase.idle ||
        (phase == VpnRuntimePhase.error &&
            isConnecting &&
            !_attemptStateMoved &&
            base != null &&
            _sameRuntimeStep(tunnelState, base))) {
      return VpnRuntimePhase.preparing;
    }
    return phase;
  }

  // The controller records its own start failures without a protocol, while
  // native code keeps the same error with one: a missing protocol matches.
  static bool _sameRuntimeStep(VpnRuntimeState a, VpnRuntimeState b) =>
      a.phase == b.phase &&
      a.messageCode == b.messageCode &&
      (a.protocol == null || b.protocol == null || a.protocol == b.protocol);

  // An error the controller records for its own failed step leaves no tunnel
  // only when the state it replaces had none: nothing ran, or an error had
  // left none. A tunnel connected, starting or stopping (a failure before
  // its stop, a stop refused or unconfirmed) may still run.
  static bool _leavesNoTunnel(VpnRuntimeState replaced) =>
      replaced.phase == VpnRuntimePhase.idle ||
      (replaced.phase == VpnRuntimePhase.error && replaced.noTunnelLeft);

  // An error the controller records for its own failed step keeps the VPN
  // host native code said it kept without a tunnel: the step stopped nothing
  // (its own error, or native code's, published just before with that host).
  static bool _keepsHostWithoutTunnel(VpnRuntimeState replaced) =>
      replaced.phase == VpnRuntimePhase.error && replaced.hostWithoutTunnel;

  bool get isLocationMigrationPending =>
      locationMigration?.status.isPending ?? false;
  bool get isLocationMigrationLocked =>
      locationMigration != null || isStartingLocationMigration;
  bool get hasBlockedLocationMigration =>
      locationMigration?.status == LocationMigrationStatus.blocked;
  bool get supportsSystemProtectionSettings =>
      PlatformFeatures.supportsSystemProtection &&
      _tunnel is VpnSystemProtectionGateway;

  /// Android's VPN settings could not open during this controller's life (a
  /// device without them, as some Android TV builds are): « Se déconnecter »
  /// then stops the tunnel in the app (requestUserDisconnect), and the hint
  /// that sends that stop to those settings is no longer shown.
  bool get vpnSettingsUnavailable => _vpnSettingsUnavailable;

  /// An error native code published while one of its VPN hosts runs without
  /// a tunnel of this app ([VpnRuntimeState.hostWithoutTunnel]): « Se
  /// déconnecter » is offered beside « Se connecter » (home), on the account
  /// restoration page and on the welcome page without an account, and native
  /// code decides that stop (requestUserDisconnect): in the app on Android
  /// 10+, in Android's VPN settings on Android 8 and 9 (in the app where they
  /// cannot open). Never for an error that left no host of this app.
  bool get canStopHostWithoutTunnel =>
      supportsSystemProtectionSettings &&
      tunnelState.phase == VpnRuntimePhase.error &&
      tunnelState.hostWithoutTunnel;
  SystemVpnProtection get systemProtection => tunnelState.systemProtection;

  Location? get activeDeviceLocation => currentDevice?.location;

  /// Where this device is registered, with the protocols of its active
  /// profiles: the device list names a location without any. The API lets
  /// those profiles reconnect there even while the catalogue leaves the
  /// location out, full or without a recent report of its server. Before
  /// its ID is known, only the first enrolment tells us where to retry.
  Location? get _registeredLocation =>
      _registrationOf(currentDevice) ?? _firstRegistrationLocation;

  /// A pending request proves the intended location of this key, never the
  /// account device it belongs to. A fresh POST with the same key determines
  /// the actual device ID, even at quota and with several devices here.
  Location? get _firstRegistrationLocation {
    final pending = _firstRegistration;
    if (pending == null ||
        currentDeviceId != null ||
        (pending.generation != _locationSelectionGeneration &&
            _isLastChoice(selectedLocation))) {
      return null;
    }
    return _catalogueRows[pending.at.id] ?? pending.at;
  }

  Location? _registrationOf(VpnDevice? device) {
    final Location? at = device?.location;
    if (device == null || at == null) return null;
    final Set<VpnProtocol> protocols = <VpnProtocol>{
      for (final VpnProfile item in device.profiles)
        if (item.status == 'active') item.protocol,
    };
    if (protocols.isEmpty) return null;
    return Location(
      id: at.id,
      city: at.city,
      countryCode: at.countryCode,
      displayName: at.displayName,
      supportedProtocols: Set<VpnProtocol>.unmodifiable(protocols),
    );
  }

  /// The catalogue does not list the selected location, kept as the one of
  /// this device or of a refused attempt: shown as unavailable.
  bool get selectedLocationUnlisted {
    final Location? selected = selectedLocation;
    return selected != null &&
        (_keepsLocation ||
            (_catalogueLoaded &&
                !locations.any((Location item) => item.id == selected.id)));
  }

  VpnDevice? get currentDevice => currentDeviceId == null
      ? null
      : deviceList.devices.cast<VpnDevice?>().firstWhere(
          (VpnDevice? device) => device?.deviceId == currentDeviceId,
          orElse: () => null,
        );

  /// The notice of the last device list read, while it is shown and that read
  /// failed.
  AppNotice? get deviceListFailure => _isShown(_devicesFailure) ? notice : null;

  Future<void> initialize() async {
    final SessionOperation operation = _sessionOperation;
    isInitializing = true;
    notifyListeners();
    try {
      unawaited(_initializeDiagnostics());
      unawaited(_initializeExcludedApps());
      await _initializeFavorites();
      operation.check();
      final String? savedTheme = await _safe<String?>(
        _preferences.readThemeMode(),
      );
      operation.check();
      themeMode = switch (savedTheme) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      final String? savedLocale = await _safe<String?>(
        _preferences.readLocale(),
      );
      operation.check();
      locale = _supportedLocale(savedLocale);
      await _syncNotificationLocale();
      operation.check();
      final String? savedProtocol = await _safe<String?>(
        _preferences.readSelectedProtocol(),
      );
      operation.check();
      protocolPreference = ProtocolPreference.fromStorage(savedProtocol);
      final String? savedLocation = await _safe<String?>(
        _preferences.readSelectedLocation(),
      );
      operation.check();
      _preferredLocationId = savedLocation;
      final VpnRuntimeState? restoredState = await _safe<VpnRuntimeState?>(
        _tunnel.getState(),
      );
      operation.check();
      if (restoredState != null) {
        // An iOS attempt may first be proven in the snapshot, before its
        // event. The persisted start also deduplicates the reverse order.
        if (restoredState.connectedAt != null) {
          _noteTunnelForReview(tunnelState, restoredState);
        }
        _dropConnectionsOnTunnelEntry(restoredState);
        tunnelState = restoredState;
      }
      await refreshSystemProtection(notify: false);
      operation.check();
      final SessionTerminationResult? pending = tunnelState.sessionTermination;
      _sessionExpired = _sessionExpired || (pending?.sessionExpired ?? false);
      if (pending != null && !pending.isComplete) {
        sessionTermination = pending;
        // Joining a native end adds no intent of its own: an expiry stays an
        // expiry, and only a voluntary request already made revokes recovery.
        if (pending.inProgress) {
          await _terminateSession(
            expired: pending.sessionExpired,
            abandoned: !pending.sessionExpired,
          );
        }
        return;
      }
      _syncTunnelMetricsTimer();
      // The startup page shows a tunnel already running, and stops it, during
      // the requests below.
      notifyListeners();
      // The public catalogue is requested before the stored account and
      // published after it: the startup page lasts the longer of the two
      // requests, not their sum.
      final Future<void> Function() publishCatalogue = _startStartupCatalogue(
        savedLocation,
      );
      try {
        if (!await _restoreStoredSession(operation)) return;
      } finally {
        await publishCatalogue();
      }
      if (_session == null && pending?.isComplete == true && _sessionExpired) {
        _showSessionExpiredNotice();
      }
      // A native error raised while the app was closed is shown once, after
      // the startup notices: none of them can hide it for good.
      _noticeNativeError(tunnelState);
      // The stealth mode was read once the restored account was admitted.
    } on SessionOperationCancelled {
      // The shared session termination already owns the UI.
    } finally {
      if (operation.isCurrent) {
        isInitializing = false;
        notifyListeners();
        // A tunnel the app finds running may hold a certificate due.
        unawaited(_renewDueOpenVpnCertificate());
      }
    }
  }

  /// Reads and restores the stored session, at startup or when a retry follows
  /// a transient Keystore read. Returns false while it stays unreadable.
  Future<bool> _restoreStoredSession(SessionOperation operation) async {
    AuthSession? savedSession;
    try {
      savedSession = await _sessionStore.readSession();
    } catch (error) {
      operation.check();
      // The app was closed between queuing a logout and finishing the local
      // stop. Native storage also remembers any deletion that this end
      // must finish before considering guest recovery.
      if (error is NativeVpnException && error.code == 'session_logout_pending') {
        await _terminateSession();
        return true;
      }
      if (error is NativeVpnException && _isTransientNativeFailure(error)) {
        // Temporary unavailability: erase and revoke nothing; retry later.
        _storedSessionUnreadable = true;
        notice = _nativeNotice(error.code);
        return false;
      }
      // A proven corruption is erased, without revoking guest recovery.
      _storedSessionUnreadable = false;
      await _terminateSession(abandoned: true);
      return true;
    }
    operation.check();
    _storedSessionUnreadable = false;
    if (savedSession != null) {
      final bool? registered = await _storedSessionIsRegistered();
      operation.check();
      if (registered == null) {
        // A transient read decides nothing: neither "not registered" (it
        // could resume the guest) nor an end. The retry reads both again.
        _storedSessionUnreadable = true;
        notice = _nativeNotice('secure_storage_read_failed');
        return false;
      }
      if (registered) _registeredSession = savedSession;
    }
    // An account session read back is renewed by native code before its
    // expiry is judged: a renewable session outlives its one-hour access.
    var renewalRefused = false;
    if (savedSession != null &&
        !identical(savedSession, _registeredSession) &&
        _renewalStore != null &&
        _accessExpiring(savedSession) &&
        (!savedSession.expiresAt.isAfter(DateTime.now()) ||
            !_googleAuth.hasPendingIntent)) {
      final _SessionIdentity identity = _identityOf(savedSession)!;
      final (outcome, renewal) = await _askRenewal(
        identity,
        upgrade: false,
        wanted: () => !_disposed,
      );
      operation.check();
      if (renewal != null) {
        _sessionIdentities[renewal.session] = identity;
        savedSession = renewal.session;
      }
      if (outcome == _Freshness.unavailable &&
          !savedSession.expiresAt.isAfter(DateTime.now())) {
        // A temporary failure keeps the session pending, with a retry.
        _session = savedSession;
        _beginOfflineStart(savedSession);
        await _findTunnelWithoutRenewal();
        operation.check();
        _noticeRenewalUnavailable();
        return true;
      }
      renewalRefused = outcome == _Freshness.refused;
    }
    // Once native code reported it renewable, the device clock never ends it:
    // the server's dates prevail (_sessionLive).
    if (savedSession != null && !renewalRefused && _sessionLive(savedSession)) {
      _session = savedSession;
      _beginOfflineStart(savedSession);
      await _restoreAccount(notify: false);
    } else if (savedSession != null &&
        identical(savedSession, _registeredSession)) {
      // An expired registered admission never resumes the guest behind it.
      // If recovery cannot be revoked now, the session stays stored and the
      // next launch retries; nothing is purged meanwhile.
      if (await _confirmGuestOptOut(operation)) {
        await _terminateSession(expired: true);
      }
    } else if (savedSession != null) {
      final _GuestRecovery recovery = await _resumeGuestSession(
        operation,
        previous: savedSession,
      );
      if (_guestRecoveryRefused(recovery, operation, savedSession)) {
        await _terminateSession(expired: true);
      }
    } else {
      await _resumeGuestSession(operation);
      operation.check();
      // Without any session only a live orphan tunnel needs a confirmed stop.
      // It is abandoned work, not a logout: guest recovery stays available.
      if (_session == null && isTunnelActive) {
        await _terminateSession(abandoned: true);
      }
    }
    return true;
  }

  /// Settles a guest recovery attempted behind [previous], the stored or
  /// refused session it would replace. An admitted or committed recovery owns
  /// its own session, pending restoration and retry. A temporary failure
  /// keeps [previous] pending, with a notice. Returns true when the recovery
  /// was refused or could not run: the caller ends [previous] as an expiry.
  bool _guestRecoveryRefused(
    _GuestRecovery recovery,
    SessionOperation operation,
    AuthSession previous,
  ) {
    switch (recovery) {
      case _GuestRecovery.admitted || _GuestRecovery.pending:
        return false;
      case _GuestRecovery.deferred:
        operation.check();
        _session = previous;
        _noticeGuestUnavailable();
        return false;
      case _GuestRecovery.busy || _GuestRecovery.refused:
        operation.check();
        return true;
    }
  }

  /// Null while a transient read leaves it unknown. A binding that can never
  /// be read again (secure_storage_corrupt) counts as registered: it never
  /// lets the guest resume behind a possible explicit sign-in.
  Future<bool?> _storedSessionIsRegistered() async {
    final store = _sessionStore;
    if (store is! PendingAdmissionStore) return false;
    try {
      return await (store as PendingAdmissionStore)
          .readStoredSessionIsPendingAdmission();
    } on NativeVpnException catch (error) {
      return _isTransientNativeFailure(error) ? null : true;
    } catch (_) {
      return null;
    }
  }

  /// Null while a transient read leaves the guest recovery marker unknown.
  Future<bool?> _readGuestAutoResume() async {
    final GuestCredentialStore? store = _guestStore;
    if (store == null) return false;
    try {
      return await store.readGuestAutoResume();
    } on NativeVpnException catch (error) {
      return _isTransientNativeFailure(error) ? null : false;
    } catch (_) {
      return false;
    }
  }

  /// Ending a registered session never resumes the guest behind it: a recovery
  /// still enabled is revoked again first. While that write fails, automatic
  /// guest admission stays blocked, with a notice, and nothing is purged.
  Future<bool> _confirmGuestOptOut(SessionOperation operation) async {
    final guestStore = _guestStore;
    if (guestStore == null) return true;
    try {
      if (await guestStore.readGuestAutoResume()) {
        operation.check();
        await _sessionWrite(
          operation,
          () => guestStore.writeGuestAutoResume(false),
        );
      }
      operation.check();
      _guestRecoveryBlocked = false;
      return true;
    } on NativeVpnException catch (error) {
      operation.check();
      _guestRecoveryBlocked = true;
      notice = _nativeNotice(error.code);
      return false;
    }
  }

  Future<void> setLocale(Locale? value) async {
    final Locale? normalized = _supportedLocale(value?.toLanguageTag());
    locale = normalized;
    await _persistUiPreference(
      'locale',
      () => _preferences.writeLocale(normalized?.toLanguageTag()),
    );
    await _syncNotificationLocale();
    notifyListeners();
  }

  Locale? _supportedLocale(String? value) => AppLanguages.parse(value);

  Future<void> _syncNotificationLocale() async {
    if (!PlatformFeatures.supportsVpnNotifications) return;
    final VpnNotificationLocaleGateway? localized =
        _tunnel is VpnNotificationLocaleGateway
        ? _tunnel as VpnNotificationLocaleGateway
        : null;
    if (localized != null) {
      await _safe<void>(
        localized.setNotificationLocale(locale?.toLanguageTag()),
      );
    }
  }

  /// A [quiet] reload leaves the shared notice slot alone: a native error or a
  /// restoration notice shown there is never replaced by a background failure.
  Future<void> refreshLocations({
    String? savedLocation,
    bool notify = true,
    bool quiet = false,
  }) async {
    final SessionOperation operation = _sessionOperation;
    if (_disposed || !operation.isCurrent) return;
    final int generation = ++_locationsRefreshGeneration;
    final int capacityGeneration = _capacityRejectionGeneration;
    final int selectionGeneration = _locationSelectionGeneration;
    bool isCurrent() =>
        !_disposed &&
        operation.isCurrent &&
        generation == _locationsRefreshGeneration;
    isLoadingLocations = true;
    if (notify) notifyListeners();
    try {
      final List<Location> received = await _api.locations();
      if (!isCurrent()) return;
      _publishLocations(
        received,
        capacityGeneration: capacityGeneration,
        selectionGeneration: selectionGeneration,
        savedLocation: savedLocation,
        keepSelection:
            (isConnecting &&
                !identical(_connectionOwner, _catalogueAttemptOwner)) ||
            isLocationMigrationLocked,
      );
      if (_catalogueLoaded && _isShown(_locationsFailure)) notice = null;
    } on ApiFailure catch (error) {
      if (!isCurrent()) return;
      if (!quiet) {
        _setApiFailureNotice(error);
        _locationsFailure = notice;
      }
    } finally {
      if (isCurrent()) {
        isLoadingLocations = false;
        if (notify) notifyListeners();
      }
    }
  }

  // Every catalogue this controller publishes: an empty one, whatever emptied
  // it, is not a loaded catalogue.
  void _setCatalogue(List<Location> value) {
    locations = value;
    _catalogueLoaded = value.isNotEmpty;
    for (final Location row in value) {
      _catalogueRows[row.id] = row;
    }
    // Listed again, a location kept for this device offers its whole row.
    if (_keepsLocation) {
      final Location? listed = _listed(selectedLocation?.id);
      if (listed != null) {
        selectedLocation = listed;
        _keptLocation = null;
      }
    }
  }

  Location? _listed(String? id) =>
      locations.where((Location item) => item.id == id).firstOrNull;

  void _publishLocations(
    List<Location> received, {
    required int capacityGeneration,
    required int selectionGeneration,
    required String? savedLocation,
    required bool keepSelection,
  }) {
    _setCatalogue(_filterCapacityRejections(received, capacityGeneration));
    final bool selectionChanged =
        selectionGeneration != _locationSelectionGeneration;
    final Location? registered = _registeredLocation;
    final String? preferredId = selectionChanged
        ? selectedLocation?.id
        : _firstRegistrationLocation?.id ??
              savedLocation ??
              selectedLocation?.id ??
              _preferredLocationId ??
              registered?.id;
    selectedLocation = locations.cast<Location?>().firstWhere(
      (Location? location) => location?.id == preferredId,
      // A catalogue cannot replace an explicit newer choice or the target of
      // ongoing connection/migration work. An omitted target is no longer a
      // selectable row, but that omission does not cancel or restart work.
      // Nor does it take this device from the location it is registered at:
      // the next connection would move it, unasked, to another country.
      orElse: () => selectionChanged || keepSelection
          ? selectedLocation
          : registered != null
          ? _listed(registered.id) ?? _keep(registered)
          : locations.firstOrNull,
    );
    _prepareProfilesInBackground();
  }

  /// Settles with the device list a selection the catalogue could not: a
  /// device known only since keeps the location wanted for it, as does one
  /// whose location left the catalogue during a connection, and one that is
  /// gone no longer holds a location the catalogue leaves out.
  void _followRegisteredLocation() {
    if (isConnecting || isChangingLocation || isLocationMigrationLocked) {
      return;
    }
    final Location? registered = _registeredLocation;
    if (_keepsLocation) {
      if (registered == null) {
        selectedLocation = locations.firstOrNull;
        return;
      }
    } else if (!_catalogueLoaded ||
        registered == null ||
        (registered.id == selectedLocation?.id
            ? _listed(registered.id) != null
            : _firstRegistration == null && _isLastChoice(selectedLocation))) {
      return;
    }
    selectedLocation = _listed(registered.id) ?? _keep(registered);
  }

  /// [location] is the one last chosen here. Another one was only selected in
  /// its place.
  bool _isLastChoice(Location? location) =>
      location != null && location.id == _preferredLocationId;

  /// [registered] as selected while the catalogue leaves it out: with the last
  /// row read of it, so that the server answers for each protocol as it does
  /// elsewhere, or else with the protocols of this device's profiles.
  Location _keep(Location registered) =>
      _keptLocation = _catalogueRows[registered.id] ?? registered;

  /// Settles the selection after an attempt, which reads the catalogue and
  /// the device list without following them.
  void _followLocationAfterAttempt() {
    final bool kept = _keepsLocation;
    // A list in doubt still says where this device was, not that it is gone.
    if (_devicesDoubtful &&
        (kept || _registeredLocation?.id != selectedLocation?.id)) {
      return;
    }
    _followRegisteredLocation();
    if (kept && !_keepsLocation) _tellDeviceRemoved();
  }

  bool get _keepsLocation =>
      _keptLocation != null && identical(selectedLocation, _keptLocation);

  /// Where [device] is registered, when connecting at [location] would move
  /// it although nobody asked: that selection was made while the device list
  /// was unknown, and nobody chose it.
  Location? _registeredElsewhere(VpnDevice? device, Location location) {
    final Location? registered = _registrationOf(device);
    return registered == null ||
            registered.id == location.id ||
            _isLastChoice(location)
        ? null
        : registered;
  }

  /// Starts the startup catalogue request. The returned call publishes it
  /// once the stored account is restored, on every path, with the startup
  /// rule (the saved location, else the first) and the state seen before
  /// that restoration, which may publish a migration or end the session.
  Future<void> Function() _startStartupCatalogue(String? savedLocation) {
    final int capacityGeneration = _capacityRejectionGeneration;
    final int selectionGeneration = _locationSelectionGeneration;
    final bool keepSelection = isConnecting || isLocationMigrationLocked;
    final int terminationGeneration = _terminationGeneration;
    final Future<List<Location>> request = Future<List<Location>>.sync(
      _api.locations,
    );
    // Observed at once: an early return never leaves an uncaught failure.
    unawaited(request.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    // The restoration does not start a second request meanwhile.
    isLoadingLocations = true;
    return () async {
      if (_disposed) return;
      // Taken after the restoration: a session end or a new guest scope
      // meanwhile does not drop this public catalogue.
      final int generation = ++_locationsRefreshGeneration;
      bool isCurrent() =>
          !_disposed && generation == _locationsRefreshGeneration;
      isLoadingLocations = true;
      try {
        final List<Location> received = await request;
        if (!isCurrent()) return;
        _publishLocations(
          received,
          capacityGeneration: capacityGeneration,
          selectionGeneration: selectionGeneration,
          savedLocation: savedLocation,
          keepSelection: keepSelection,
        );
      } on ApiFailure catch (error) {
        // The restoration's notice, or the end that cleared it, wins as it
        // did when this failure was reported first.
        if (isCurrent() &&
            notice == null &&
            terminationGeneration == _terminationGeneration) {
          _setApiFailureNotice(error);
          _locationsFailure = notice;
        }
      } catch (_) {
        // Like a failure: a later restoration, resume or refresh loads it.
      } finally {
        if (isCurrent()) {
          isLoadingLocations = false;
          // A session ended or replaced meanwhile leaves no later notify: a
          // home admitted while this request was pending repaints here.
          notifyListeners();
        }
      }
      if (!isSignedIn) return;
      _reloadCatalogueIfMissing();
      // Without the device list, nothing told whether the location wanted,
      // left out of the catalogue, is the one of this device, and another one
      // may be selected: the list is read once more. A migration holds the
      // selection, and its follow reads the list itself.
      if (!_deviceListKnown &&
          (currentDeviceId != null || _firstRegistration != null) &&
          !isLocationMigrationLocked) {
        unawaited(_refreshDevices(quiet: true));
      }
    };
  }

  /// Loads again, in the background, a catalogue that failed or came back
  /// empty. A failure of any kind is never shown: the next restoration,
  /// resume or stopped tunnel tries again (OFFLINE-RESTORE-CATALOGUE-01).
  /// It never counts as a stage of the connection or disconnection traced
  /// around its caller. [orKept]: also one that left out the location kept
  /// for this device, which may be back since.
  void _reloadCatalogueIfMissing({bool orKept = false}) {
    if (_disposed ||
        (_catalogueLoaded && !(orKept && _keepsLocation)) ||
        isLoadingLocations ||
        !_sessionOperation.isCurrent) {
      return;
    }
    final Future<void> reload = ConnectionTiming.unobserved(
      () => refreshLocations(quiet: true),
    );
    unawaited(reload.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
  }

  /// [onCredentialsAccepted] runs once the server has accepted these
  /// credentials, before the session they open may replace the screen (a
  /// guest's separate login ends the guest session first, which removes the
  /// form before this returns): the form offers them to the password manager
  /// there, and never when it goes away otherwise.
  Future<bool> signIn({
    required String email,
    required String password,
    VoidCallback? onCredentialsAccepted,
    Future<String> Function()? confirmChallenge,
  }) async {
    if (_disposed) return false;
    if (_session != null &&
        (profile?.isGuest == true || profile?.profileRedacted == true)) {
      return _signInSeparately(
        email: email,
        password: password,
        onCredentialsAccepted: onCredentialsAccepted,
        confirmChallenge: confirmChallenge,
      );
    }
    if (sessionTermination != null ||
        _session != null ||
        isAuthenticating ||
        isGuestActionBusy) {
      return false;
    }
    _sessionOperation.invalidate();
    _invalidateListRefreshes();
    _openSessionScope();
    _resetMigration();
    final SessionOperation operation = _sessionOperation;
    if (!operation.isCurrent) return false;
    final authenticationOwner = _beginAuthentication();
    try {
      notice = null;
      notifyListeners();
      try {
        final AuthSession? session = await _emailLogin(
          email: email,
          password: password,
          confirm: confirmChallenge,
          owner: authenticationOwner,
          operation: operation,
        );
        operation.check();
        if (session == null) return false;
        onCredentialsAccepted?.call();
        final bool restored = await _setSession(
          session,
          verificationNeeded: false,
        );
        operation.check();
        return restored;
      } on ApiFailure catch (error) {
        operation.check();
        _setApiFailureNotice(error);
        return false;
      } on NativeVpnException catch (error) {
        operation.check();
        await _handleInitialSessionWriteFailure(error);
        return false;
      } finally {
        if (_ownsAuthentication(authenticationOwner)) {
          _finishAuthentication(authenticationOwner);
          notifyListeners();
        }
      }
    } on SessionOperationCancelled {
      return false;
    }
  }

  /// [onCredentialsAccepted]: as for [signIn], once the account is created.
  Future<bool> register(
    RegisterAccountRequest request, {
    VoidCallback? onCredentialsAccepted,
  }) async {
    if (_disposed ||
        sessionTermination != null ||
        _session != null ||
        isAuthenticating ||
        isGuestActionBusy) {
      return false;
    }
    _sessionOperation.invalidate();
    _invalidateListRefreshes();
    _openSessionScope();
    _resetMigration();
    final SessionOperation operation = _sessionOperation;
    if (!operation.isCurrent) return false;
    final authenticationOwner = _beginAuthentication();
    try {
      notice = null;
      notifyListeners();
      try {
        final RegistrationResult registration = await _api.register(request);
        operation.check();
        onCredentialsAccepted?.call();
        final bool restored = await _setSession(
          registration,
          verificationNeeded: true,
        );
        operation.check();
        if (restored && !registration.verificationEmailSent) {
          notice = _controllerNotice('account_created_email_unavailable');
        }
        return restored;
      } on ApiFailure catch (error) {
        operation.check();
        _setApiFailureNotice(error);
        return false;
      } on NativeVpnException catch (error) {
        operation.check();
        await _handleInitialSessionWriteFailure(error);
        return false;
      } finally {
        if (_ownsAuthentication(authenticationOwner)) {
          _finishAuthentication(authenticationOwner);
          notifyListeners();
        }
      }
    } on SessionOperationCancelled {
      return false;
    }
  }

  Future<bool> requestPasswordReset(
    String email, {
    Future<String> Function()? confirmChallenge,
    void Function(AppNotice original, AppNotice refined)? onFailureRefined,
  }) async {
    if (_disposed ||
        sessionTermination != null ||
        isAuthenticating ||
        isGuestActionBusy) {
      return false;
    }
    final operation = _sessionOperation;
    final owner = _beginAuthentication();
    bool isCurrent() =>
        _ownsAuthentication(owner) && identical(operation, _sessionOperation);
    notice = null;
    notifyListeners();
    try {
      if (confirmChallenge != null && PlatformFeatures.isIos) {
        final sent = await _emailRequest(
          action: EmailChallengeAction.passwordReset,
          confirm: confirmChallenge,
          isCurrent: isCurrent,
          send: (proof) async {
            if (proof == null) {
              await _api.requestPasswordReset(email);
            } else {
              await (_api as EmailChallengeRepository).requestPasswordReset(
                email,
                turnstileToken: proof,
              );
            }
            return true;
          },
        );
        if (sent != true) return false;
      } else {
        await _api.requestPasswordReset(email);
      }
      if (!isCurrent()) return false;
      notice = _controllerNotice('password_reset_sent');
      return true;
    } on ApiFailure catch (error) {
      if (!isCurrent()) return false;
      // A reset sheet can take the notice from the page before the native
      // probe answers. Keep the retry available while that answer is pending.
      final generation = _authenticationGeneration;
      _setApiFailureNotice(
        error,
        onTransferred: onFailureRefined == null
            ? null
            : (original, refined) {
                if (generation == _authenticationGeneration &&
                    identical(operation, _sessionOperation)) {
                  onFailureRefined(original, refined);
                }
              },
      );
      return false;
    } finally {
      if (_ownsAuthentication(owner)) {
        _finishAuthentication(owner);
        notifyListeners();
      }
    }
  }

  ({SessionOperation operation, Future<void> request})? _verificationResend;

  bool get isResendingVerification =>
      _sessionOperation.isCurrent &&
      identical(_verificationResend?.operation, _sessionOperation);

  Future<void> resendVerification() {
    final SessionOperation operation = _sessionOperation;
    if (_disposed || !operation.isCurrent || token == null) {
      return Future<void>.value();
    }
    if (isResendingVerification) return _verificationResend!.request;
    // Reserve the request before notifying listeners or renewing access.
    final done = Completer<void>();
    _verificationResend = (operation: operation, request: done.future);
    done.complete(_resendVerification(operation));
    return done.future;
  }

  Future<void> _resendVerification(SessionOperation operation) async {
    try {
      notice = null;
      notifyListeners();
      operation.check();
      if (_accessDueForRenewal && !await _renewAccessForOperation()) return;
      operation.check();
      try {
        await _authorized(_api.resendVerification, check: operation.check);
        operation.check();
        // Accepted for a confirmed address too, without sending anything:
        // the profile tells, when it can be read in time.
        final refreshed = await refreshGuestAccount().timeout(
          const Duration(seconds: 5),
          onTimeout: () => false,
        );
        operation.check();
        final account = profile;
        if (account?.hasVerifiedEmail != true) {
          notice = refreshed && account != null && _unconfirmedAddress(account)
              ? _controllerNotice('verification_email_sent')
              : const AppNotice(
                  titleKey: 'verification.title',
                  messageKey: 'verification.requestReceived',
                );
        }
      } on ApiFailure catch (error) {
        operation.check();
        await _handleSessionFailure(error, operation);
        operation.check();
        _setApiFailureNotice(error);
      }
    } on SessionOperationCancelled {
      return;
    } finally {
      if (identical(_verificationResend?.operation, operation)) {
        _verificationResend = null;
        if (!_disposed && operation.isCurrent) notifyListeners();
      }
    }
  }

  Future<void> refreshDevices() => _refreshDevices();

  /// [quiet]: a read nobody asked for, whose failure is not shown.
  Future<void> _refreshDevices({bool quiet = false}) async {
    if (_accessDueForRenewal && !await _renewAccessForOperation()) return;
    final SessionOperation operation = _sessionOperation;
    if (_disposed || !operation.isCurrent) return;
    try {
      if (token == null) return;
      final int generation = ++_devicesRefreshGeneration;
      bool isCurrent() =>
          !_disposed &&
          operation.isCurrent &&
          generation == _devicesRefreshGeneration;
      isLoadingDevices = true;
      notifyListeners();
      try {
        final DeviceList received = await _authorized(_api.listDevices);
        operation.check();
        if (!isCurrent()) return;
        final previous = currentDevice;
        deviceList = received;
        _deviceListKnown = true;
        _devicesDoubtful = false;
        deviceListMayBeOutdated = false;
        if (_isShown(_devicesFailure)) notice = null;
        _tellDeviceRemoved();
        if (previous != null &&
            (previous.location?.id != currentDevice?.location?.id ||
                (_activeWireGuard(previous) &&
                    !_activeWireGuard(currentDevice)) ||
                (_hasAmnezia(previous) && !hasAmneziaProfile))) {
          _cancelProfilePreparation();
        }
        _followRegisteredLocation();
        _prepareProfilesInBackground();
      } on ApiFailure catch (error) {
        operation.check();
        // A 401 still invalidates this exact active session even when another
        // list request superseded its UI result. A replaced session is guarded
        // by operation.check() before interpreting the response.
        await _handleSessionFailure(error, operation);
        operation.check();
        if (!isCurrent()) return;
        deviceListMayBeOutdated = true;
        if (quiet) return;
        _setApiFailureNotice(error);
        _devicesFailure = notice;
      } finally {
        if (isCurrent()) {
          isLoadingDevices = false;
          notifyListeners();
        }
      }
    } on SessionOperationCancelled {
      return;
    }
  }

  Future<void> selectLocation(Location location) async {
    if (needsStopConfirmation) return;
    _cancelLocationChange();
    await _selectLocation(location);
  }

  Future<void> _selectLocation(Location location) async {
    if (isLocationMigrationLocked) {
      notice = _controllerNotice(
        'location_migration_pending',
        arguments: <String, Object?>{'target': _migrationTargetLabel()},
      );
      notifyListeners();
      return;
    }
    if (location.id != selectedLocation?.id) _cancelProfilePreparation();
    selectedLocation = location;
    _preferredLocationId = location.id;
    _locationSelectionGeneration++;
    // Another location is another occasion to ask for stealth entries.
    _stealth?.unavailableDevices.clear();
    _prepareProfilesInBackground();
    await _persistUiPreference(
      'location',
      () => _preferences.writeSelectedLocation(location.id),
    );
  }

  Future<void> resumeLocationMigration() async {
    if (_accessDueForRenewal && !await _renewAccessForOperation()) return;
    if (!_sessionOperation.isCurrent ||
        needsStopConfirmation ||
        isDisconnecting ||
        isStartingLocationMigration ||
        isConnecting ||
        isChangingLocation ||
        isIdentityBusy ||
        locationMigration == null) {
      return;
    }
    final _MigrationContext context = _migrationScope();
    await _followLocationMigration(context, refreshFirst: true);
  }

  /// Shortcut for the choice that names [protocol] itself.
  Future<void> selectProtocol(VpnProtocol protocol) =>
      selectProtocolPreference(ProtocolPreference.ofEngine(protocol));

  Future<void> selectProtocolPreference(ProtocolPreference preference) async {
    if (!canSelectProtocol) return;
    await _selectProtocolPreference(preference);
  }

  Future<void> _selectProtocolPreference(ProtocolPreference preference) async {
    if (preference != protocolPreference) _interruptedRenewal = null;
    protocolPreference = preference;
    await _persistUiPreference(
      'protocol',
      () => _preferences.writeSelectedProtocol(preference.storageValue),
    );
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    await _persistUiPreference(
      'theme',
      () => _preferences.writeThemeMode(mode.name),
    );
  }

  Future<void> connect() async {
    if (await _connect()) {
      await _connect(afterGuestRenewal: true);
    }
  }

  bool get _guestSessionNearExpiry =>
      profile?.isGuest == true &&
      _guestExpiresWithin(const Duration(minutes: 2));

  bool _guestExpiresWithin(Duration margin) {
    final session = _session;
    if (session == null) return false;
    final now = session.serverNow;
    if (now == null && identical(session, _clockAheadSession)) return false;
    return !session.expiresAt.isAfter((now ?? DateTime.now()).add(margin));
  }

  /// Returns true when the caller may retry once: a guest token rejected
  /// during this attempt was renewed by the attempt itself, or the attempt
  /// aimed at another location than the one wanted for this device.
  Future<bool> _connect({
    _LocationChangeOperation? locationChange,
    bool afterGuestRenewal = false,
  }) => ConnectionTiming.run('connection', () async {
    if (_guestSessionNearExpiry &&
        !await _renewGuestForConnection(allowCache: true)) {
      return false;
    }
    if (_disconnectsInFlight > 0 ||
        needsStopConfirmation ||
        isStartingLocationMigration ||
        (isChangingLocation &&
            !identical(locationChange, _locationChangeOperation))) {
      return false;
    }
    if (locationChange != null && !locationChange.isCurrent) return false;
    final SessionOperation operation = _sessionOperation;
    if (!operation.isCurrent) return false;
    if (openVpnRevocation != null) return false;
    var guestRenewed = false;
    var attemptEpoch = -1;
    try {
      final VpnProtocol connectionProtocol = selectedProtocol;
      final amnezia = connectionProtocol == VpnProtocol.amneziaWg;
      if (amnezia && _amneziaKeyRevoked) return false;
      final UserProfile? activeProfile = profile;
      final _SessionIdentity? activeSession = _identityOf(_session);
      if (!isSignedIn || activeProfile == null || activeSession == null) {
        notice = _controllerNotice('vpn_sign_in_required');
        notifyListeners();
        return false;
      }
      if (!activeProfile.canUseVpn) {
        if (_unconfirmedAddress(activeProfile) && !_billing.purchaseAllowed) {
          // The server keeps the VPN and the purchase closed until then.
          _setNotice(
            ApiErrorMessages.fromFailure(
              const ApiException(
                statusCode: 403,
                errorCode: 'email_verification_required',
              ),
            ),
          );
        } else {
          _noticeSubscriptionRequired();
        }
        notifyListeners();
        return false;
      }
      if (isConnecting ||
          isIdentityBusy ||
          tunnelState.phase == VpnRuntimePhase.disconnecting) {
        return false;
      }
      if (selectedLocation == null) await _readCatalogueForAttempt(operation);
      final Location? location = selectedLocation;
      if (location == null) return false;
      _checkP2pChoice();
      if (!location.supports(connectionProtocol) ||
          (amnezia && !amneziaProposable)) {
        notice = _controllerNotice('protocol_unavailable_at_location');
        notifyListeners();
        return false;
      }
      final DeviceLocationMigration? pendingMigration = locationMigration;
      if (pendingMigration != null &&
          pendingMigration.status.isPending &&
          pendingMigration.targetLocationId != location.id) {
        notice = _controllerNotice(
          'location_migration_pending',
          arguments: <String, Object?>{'target': _migrationTargetLabel()},
        );
        notifyListeners();
        return false;
      }

      final Object owner = _beginConnectionWork();
      _tunnelAttemptOwner = owner;
      final networkAttempt = _networkAttempt();
      attemptEpoch = _networkAttemptEpoch;
      _MigrationContext? migrationContext;
      _clearNoticeForAttempt();
      notifyListeners();
      try {
        // The attempt already owns the button, session and command epoch.
        // Cancel or sign-out during a slow renewal must retire this tap too.
        networkAttempt.check();
        if (_profilePreparation != null) {
          await _joinProfilePreparation(networkAttempt, location);
          networkAttempt.check();
        }
        if (_accessDueForRenewal) {
          if (!await _renewAccessForOperation()) return false;
          networkAttempt.check();
        }
        if (amnezia && _preparedGateway == null) _checkAmneziaRetry();
        await _prepareTunnelRequest(activeProfile.userId);
        operation.check();
        networkAttempt.check();
        if (_preparedGateway != null &&
            await _connectPrepared(activeProfile, location, networkAttempt)) {
          return false;
        }
        networkAttempt.check();
        if (amnezia && _preparedGateway != null) _checkAmneziaRetry();
        await _refreshIpCapability(
          networkAttempt,
          location.id,
          amnezia: amnezia,
        );
        networkAttempt.check();
        _checkP2pChoice();
        final _LocationPreparation locationPreparation =
            await _prepareLocationForConnection(
              activeProfile: activeProfile,
              session: activeSession,
              location: location,
              protocol: connectionProtocol,
              networkAttempt: networkAttempt,
            );
        operation.check();
        networkAttempt.check();
        if (!locationPreparation.ready) return false;
        migrationContext = locationPreparation.context;
        migrationContext?.check();
        migrationContext?.connectionOwner = owner;

        await _stopActiveTunnelBeforeChange();
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        final bool permissionGranted = await ConnectionTiming.measure(
          'permission.android',
          _tunnel.requestVpnPermission,
        );
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        if (!permissionGranted) {
          throw _ControllerFailure(await _vpnPermissionRefusal());
        }
        _checkP2pChoice();
        var replacedRevokedIdentity = false;
        final bool migratedCurrentDevice = locationPreparation.migrated;
        var releasedBlockingOpenVpnProfile = false;
        while (true) {
          try {
            if (amnezia) {
              await _activateAmnezia(
                activeProfile,
                networkAttempt,
                migrationContext,
                missingDevice: locationPreparation.missingDevice,
                registersFirst: locationPreparation.registersFirst,
              );
              operation.check();
              networkAttempt.check();
              migrationContext?.check();
            } else if (connectionProtocol == VpnProtocol.wireGuard) {
              await _connectWireGuard(
                activeProfile,
                location,
                networkAttempt: networkAttempt,
                migrationContext: migrationContext,
                amneziaDevice: locationPreparation.amneziaDevice,
                expectedDeviceId: migratedCurrentDevice
                    ? migrationContext?.deviceId
                    : null,
              );
              operation.check();
              networkAttempt.check();
              migrationContext?.check();
            } else {
              await _connectOpenVpn(
                activeProfile,
                location,
                networkAttempt: networkAttempt,
                migrationContext: migrationContext,
                amneziaDevice: locationPreparation.amneziaDevice,
                expectedDeviceId: migratedCurrentDevice
                    ? migrationContext?.deviceId
                    : null,
                preserveExistingCertificate: migratedCurrentDevice,
                deviceWithoutOpenVpn: locationPreparation.deviceWithoutOpenVpn,
              );
              operation.check();
              networkAttempt.check();
              migrationContext?.check();
            }
            break;
          } on SessionOperationCancelled {
            rethrow;
          } on ApiFailure catch (error) {
            operation.check();
            networkAttempt.check();
            migrationContext?.check();
            // A device removed once more has no profile left to protect: its
            // identity is replaced, and the AmneziaWG key keeps its question.
            final bool removed =
                error.code == 'device_identity_revoked' &&
                currentDevice == null;
            if (amnezia ||
                (_amneziaKeyRevoked && !removed) ||
                locationPreparation.amneziaDevice != null ||
                hasAmneziaProfile) {
              // A profile lock is not permission to delete a sibling profile.
              if (amnezia && error.code == 'device_identity_revoked') {
                await _noteAmneziaKeyRevoked(
                  operation,
                  activeProfile.userId,
                  migrationContext: migrationContext,
                  networkAttempt: networkAttempt,
                );
              }
              rethrow;
            }
            if (!releasedBlockingOpenVpnProfile &&
                error.code == 'device_location_locked' &&
                connectionProtocol == VpnProtocol.wireGuard &&
                currentDeviceId != null) {
              if (_api is AmneziaApiRepository) {
                // A concurrent AmneziaWG attachment can itself explain the
                // lock. Never infer permission to remove OpenVPN from a 409.
                final latest = await _refreshDevicesForConnection(
                  migrationContext: migrationContext,
                );
                networkAttempt.check();
                migrationContext?.check();
                final device = _deviceFromSnapshot(latest, currentDeviceId);
                if (device == null ||
                    _hasAmnezia(device) ||
                    hasAmneziaProfile ||
                    !device.profiles.any(
                      (item) =>
                          item.protocol == VpnProtocol.openVpn &&
                          item.status == 'active',
                    )) {
                  rethrow;
                }
              }
              releasedBlockingOpenVpnProfile = true;
              await _releaseOpenVpnForWireGuard(
                activeProfile: activeProfile,
                networkAttempt: networkAttempt,
                migrationContext: migrationContext,
              );
              operation.check();
              networkAttempt.check();
              migrationContext?.check();
              continue;
            }
            if (!replacedRevokedIdentity &&
                error.code == 'device_identity_revoked') {
              // The server has already revoked this identity, so no DELETE is
              // needed or allowed here. Remove the unusable account-scoped
              // material and retry exactly once with fresh native keys.
              await _replaceRevokedLocalIdentity(
                activeProfile.userId,
                networkAttempt: networkAttempt,
                migrationContext: migrationContext,
              );
              operation.check();
              networkAttempt.check();
              migrationContext?.check();
              replacedRevokedIdentity = true;
              continue;
            }
            // A guest cannot remove its other devices: its own refusal says
            // what to do instead.
            if (replacedRevokedIdentity &&
                error.code == 'device_limit' &&
                !activeProfile.isGuest) {
              throw const _ControllerFailure('revoked_identity_device_limit');
            }
            rethrow;
          }
        }
        // Native code emits `connected` only after its own real tunnel proof.
        // The controller deliberately does not claim success here.
      } on _OpenVpnRevocationHandled {
        // Cleanup owns its message; the next connection requires a new user action.
      } on _RegisteredElsewhere catch (found) {
        operation.check();
        networkAttempt.check();
        // Offered, the location wanted is connected to at once. Otherwise
        // the attempt ends here: the connection page then says that it is
        // unavailable, and another tap still connects there.
        final Location? offered = _listed(found.location.id);
        selectedLocation = offered ?? _keep(found.location);
        return offered != null;
      } on SessionOperationCancelled {
        rethrow;
      } on ApiFailure catch (error) {
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        guestRenewed = await _handleSessionFailure(
          error,
          operation,
          owner: owner,
          allowGuestRenewal: !afterGuestRenewal,
        );
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        final Future<NetworkReachability?>? probe = _reachabilityProbe(error);
        final NetworkReachability? reachability = probe == null
            ? null
            : await probe;
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        void check() {
          operation.check();
          networkAttempt.check();
          migrationContext?.check();
        }

        // Started from the cache, or failed with its own notice. Only a
        // WireGuard attempt may start the WireGuard cache.
        try {
          if (_preparedGateway == null &&
              connectionProtocol == VpnProtocol.wireGuard &&
              await _connectCachedWireGuard(
                failure: error,
                reachability: reachability,
                accountId: activeProfile.userId,
                location: location,
                check: check,
              )) {
            return false;
          }
        } on SessionOperationCancelled {
          rethrow;
        } on VpnDisclosureCancelled {
          check();
          return false;
        } on _ControllerFailure catch (failure) {
          check();
          _publishStartFailure(failure.code, _controllerFailureNotice(failure));
          return false;
        } on NativeVpnException catch (failure) {
          check();
          if (_startStoppedOutside(failure.code)) return false;
          _publishStartFailure(
            failure.code,
            _nativeNotice(failure.code, protocol: VpnProtocol.wireGuard),
          );
          return false;
        } catch (_) {
          check();
          _publishStartFailure(
            'tunnel_start_failed',
            _controllerNotice(
              'tunnel_start_unexpected',
              diagnosticCode: 'APP-CONNECT · tunnel_start_unexpected',
            ),
          );
          return false;
        }
        final bool suggestStealth =
            !amnezia &&
            reachability == NetworkReachability.online &&
            await _suggestsStealth(error, location.id);
        check();
        _setNotice(
          ApiErrorMessages.fromFailure(
            error,
            reachability: reachability,
            suggestStealth: suggestStealth,
          ),
        );
        if (_explainGuestRefusal(error)) {
          // Said with the way out a guest has.
        } else if (amnezia || hasAmneziaProfile) {
          _explainAmneziaFailure(error, amnezia: amnezia);
          if (error.code == 'amneziawg_version_unsupported' ||
              error.code == 'ipv6_unavailable') {
            await refreshLocations(quiet: true);
            check();
          }
        }
        await _refreshAfterCapacityFailure(error, location.id, check: check);
      } on VpnDisclosureCancelled {
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        // "Not now" leaves the app usable and carries no error notice.
      } on _ControllerFailure catch (failure) {
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        _publishStartFailure(failure.code, _controllerFailureNotice(failure));
      } on NativeVpnException catch (error) {
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        if (_startStoppedOutside(error.code)) return false;
        _publishStartFailure(
          error.code,
          _startFailureNotice(error.code, connectionProtocol),
        );
        // Every stealth candidate failed: the entries are asked once more.
        if (error.code == 'stealth_handshake_timeout') {
          _requestStealthAfterFailure();
        }
      } catch (_) {
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        _publishStartFailure(
          'tunnel_start_failed',
          _controllerNotice(
            'tunnel_start_unexpected',
            diagnosticCode: 'APP-CONNECT · tunnel_start_unexpected',
          ),
        );
      } finally {
        if (operation.isCurrent && identical(owner, _connectionOwner)) {
          migrationContext?.connectionOwner = null;
          _releaseConnectionWork();
          _syncTunnelMetricsTimer();
          _followLocationAfterAttempt();
          notifyListeners();
          if (_devicesDoubtful) _prepareProfilesInBackground();
        }
      }
      return false;
    } on SessionOperationCancelled {
      // The renewal retired this attempt's operation; retry once with the new
      // token unless the user cancelled or another attempt started meanwhile.
      return guestRenewed &&
          !afterGuestRenewal &&
          !_disposed &&
          attemptEpoch == _networkAttemptEpoch &&
          (locationChange?.isCurrent ?? true);
    }
  });

  /// No catalogue was read yet: the tap asks for it again, as an attempt that
  /// shows and can be cancelled. Says why no location could be selected.
  Future<void> _readCatalogueForAttempt(SessionOperation operation) async {
    final Object owner = _beginConnectionWork();
    _tunnelAttemptOwner = _catalogueAttemptOwner = owner;
    final int epoch = ++_networkAttemptEpoch;
    _clearNoticeForAttempt();
    notifyListeners();
    try {
      int generation;
      do {
        final Future<void> read = refreshLocations();
        generation = _locationsRefreshGeneration;
        await read;
        operation.check();
        if (epoch != _networkAttemptEpoch) {
          throw const SessionOperationCancelled();
        }
        // Replaced meanwhile by another read: neither its answer nor its
        // failure was published here.
      } while (selectedLocation == null &&
          generation != _locationsRefreshGeneration);
      if (selectedLocation == null && !_isShown(_locationsFailure)) {
        notice = const AppNotice(
          titleKey: 'locations.emptyTitle',
          messageKey: 'locations.emptyHint',
        );
      }
    } finally {
      if (operation.isCurrent && identical(owner, _connectionOwner)) {
        _releaseConnectionWork();
        notifyListeners();
      }
    }
  }

  /// The person stopped the VPN from the system settings while native code
  /// was starting it: native code answers with a cancellation and is back to
  /// idle. That is no failure. The same code without a start begun is a
  /// refusal, and stays an error.
  bool _startStoppedOutside(String code) =>
      code == 'session_operation_cancelled' &&
      _attemptStarted &&
      tunnelState.phase == VpnRuntimePhase.idle;

  /// A start that failed before native code reported its own state: [shown]
  /// tells it, and the error state says what it left. The last known
  /// protection (lockdown) decides what the error says, and so does the
  /// tunnel it replaces: one not yet stopped still runs.
  void _publishStartFailure(String messageCode, AppNotice shown) {
    notice = shown;
    tunnelState = VpnRuntimeState(
      phase: VpnRuntimePhase.error,
      messageCode: messageCode,
      systemProtection: tunnelState.systemProtection,
      noTunnelLeft: _leavesNoTunnel(tunnelState),
      hostWithoutTunnel: _keepsHostWithoutTunnel(tunnelState),
    );
  }

  Future<void> disconnect({
    bool cancelPendingConnection = true,
    bool userRequested = false,
    bool forceNativeStop = false,
  }) => ConnectionTiming.run('disconnect', () async {
    if (cancelPendingConnection) _cancelLocationChange();
    _disconnectsInFlight++;
    try {
      if (cancelPendingConnection) {
        _networkAttemptEpoch++;
        _releaseConnectionWork();
        notifyListeners();
      }
      final SessionOperation operation = _sessionOperation;
      if (!operation.isCurrent) return;
      try {
        if (tunnelState.phase == VpnRuntimePhase.idle && !forceNativeStop) {
          return;
        }
        final VpnProtocol? stoppingProtocol = tunnelState.protocol;
        notice = null;
        tunnelState = VpnRuntimeState(
          phase: VpnRuntimePhase.disconnecting,
          protocol: tunnelState.protocol,
        );
        notifyListeners();
        try {
          final VpnSystemProtectionGateway? systemGateway =
              userRequested && _tunnel is VpnSystemProtectionGateway
              ? _tunnel as VpnSystemProtectionGateway
              : null;
          if (systemGateway == null) {
            await _tunnel.disconnect().timeout(const Duration(seconds: 15));
          } else {
            await systemGateway.disconnectByUser().timeout(
              const Duration(seconds: 15),
            );
          }
          _tunnelStopped = Stopwatch()..start();
          _dropTunnelConnections();
          operation.check();
          if (systemGateway == null) {
            tunnelState = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
          } else {
            final VpnRuntimeState snapshot = await _tunnel.getState().timeout(
              const Duration(seconds: 5),
            );
            operation.check();
            _dropConnectionsOnTunnelEntry(snapshot);
            tunnelState = snapshot;
          }
        } on TimeoutException {
          operation.check();
          tunnelState = const VpnRuntimeState(
            phase: VpnRuntimePhase.error,
            messageCode: 'tunnel_stop_timeout',
          );
          notice = _controllerNotice(
            'flutter_disconnect_timeout',
            diagnosticCode: 'VPN-STOP · flutter_disconnect_timeout',
          );
        } on NativeVpnException catch (error) {
          operation.check();
          // A stop refused before it began (a newer command, a failed resume
          // write) leaves the tunnel running: only a reported stop ends it.
          // iOS may have already published the same failure with the
          // retained tunnel's location, protocol and transport.
          if (!needsStopConfirmation || tunnelState.messageCode != error.code) {
            tunnelState = VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: stoppingProtocol,
              messageCode: error.code,
              noTunnelLeft: _leavesNoTunnel(tunnelState),
            );
          }
          notice = _nativeNotice(error.code, protocol: stoppingProtocol);
        } catch (_) {
          operation.check();
          tunnelState = VpnRuntimeState(
            phase: VpnRuntimePhase.error,
            protocol: stoppingProtocol,
            messageCode: 'flutter_disconnect_unexpected',
          );
          notice = _controllerNotice(
            'flutter_disconnect_unexpected',
            diagnosticCode: 'APP-STOP · flutter_disconnect_unexpected',
          );
        }
        _syncTunnelMetricsTimer();
        if (!isTunnelActive && isSignedIn) {
          _reloadCatalogueIfMissing(orKept: !isConnecting);
        }
        notifyListeners();
      } on SessionOperationCancelled {
        return;
      }
    } finally {
      _disconnectsInFlight--;
      notifyListeners();
      // A follow a tunnel held waits for this stop to end: native code's
      // state may reach this controller before or after this answer.
      _followMigrationHeldByTunnel();
    }
  });

  /// Cancels local preparation and asks native code to confirm a stop even
  /// before Flutter has observed a tunnel state. Accepted remote migrations
  /// remain tracked, but can never continue this cancelled tunnel attempt.
  Future<void> cancelConnectionAttempt() async {
    if (canCancelConnectionAttempt) {
      await disconnect(forceNativeStop: true);
      return;
    }
    // The attempt completed while the last frame still showed Cancel: the
    // tap must not be dropped with the tunnel left up, so it stops it.
    if (!_disposed &&
        _sessionOperation.isCurrent &&
        !isDisconnecting &&
        isConnected) {
      await requestUserDisconnect();
    }
  }

  /// The visible Disconnect control respects Android's system-owned
  /// always-on/lockdown setting. Internal disconnects (server changes,
  /// cleanup, logout) intentionally continue to call [disconnect] directly.
  Future<void> requestUserDisconnect() async {
    // Read before the cancellation below releases this controller's own
    // connection work (see idleShown).
    final bool ownAttempt = canCancelConnectionAttempt;
    // Revoke automatic restart before even waiting for Android's settings read.
    _cancelLocationChange();
    // A stop already under way: its button is disabled from the next frame
    // on, and a tap on the frame still on screen adds nothing to it. Once a
    // stop began, native code no longer holds the VPN established and
    // publishes its permanent VPN as unknown (Android 12+): read here, that
    // second tap opened Android's settings while the first stop was ending.
    if (isDisconnecting || tunnelState.phase == VpnRuntimePhase.disconnecting) {
      return;
    }
    // After a completed end (sign-out, expiry), nothing reopens the scope
    // before an admission or a return to the app: without an account, this
    // stop opens it, or the welcome page's « Se déconnecter » (a VPN host
    // without a tunnel) would do nothing. A session, or an end still under
    // way, keeps its own scope.
    _ensureAnonymousGuestScope();
    final SessionOperation operation = _sessionOperation;
    // Only the stop of a connected tunnel may lead to a review request.
    final bool wasConnected = tunnelState.phase == VpnRuntimePhase.connected;
    // A system restore still waiting has no tunnel the settings could stop,
    // and Android tells nothing true of the permanent VPN before a VPN is
    // established: the app ends that restore itself, so nothing is restored
    // after the user stopped it (native code decides the same).
    final bool systemRestoreWaiting =
        tunnelState.isReconnecting &&
        tunnelState.messageCode == 'system_vpn_restoring';
    // Nor has an error native code published once no tunnel of this app was
    // left: a restore that failed for good keeps its service for Android's
    // permanent VPN, which then reads as unknown. Native code decides that
    // stop: it ends a restore's state in the app, and opens Android's settings
    // itself for anything else the permanent VPN may hold.
    final VpnRuntimePhase phase = tunnelState.phase;
    // Nor has an idle state this controller is not connecting from: a frame
    // still on screen once the IDLE that ended a wait was read. Native code
    // knows whether that IDLE ended a restore (it then stops it in the app)
    // and follows Android's answer otherwise.
    final bool idleShown = phase == VpnRuntimePhase.idle && !ownAttempt;
    // Nor has a connection Android has not established yet (a restore's
    // attempt, a tile's connection): before a VPN is established, native code
    // publishes the permanent VPN its settings tell, not Android's answer for
    // the service, and decides that stop from Android's own answer.
    final bool handshakeShown =
        (phase == VpnRuntimePhase.authorizing ||
            phase == VpnRuntimePhase.preparing ||
            phase == VpnRuntimePhase.connecting) &&
        !tunnelState.isReconnecting;
    // Nor has, for sure, a tunnel native code no longer holds established: an
    // error that may still hold one (an unconfirmed stop keeps its engine,
    // its interface perhaps gone) and a tunnel recovery (OpenVPN's without
    // the interface it keeps, at worst). Native code then publishes the
    // permanent VPN its settings tell, unknown on Android 12+, never Android's
    // answer for the service: read here, that unknown sent the stop to
    // Android's settings even with no permanent VPN. Native code decides from
    // Android's own answer: off, it stops (or tries again) in the app; on, or
    // unknown (Android 8 and 9), it opens the settings itself. For an OpenVPN
    // recovery with no VPN established, where Android answers off knowing
    // nothing, it decides from what the app knows of the permanent VPN (its
    // settings, or Android's answer while that VPN was established).
    final bool tunnelUncertain =
        (phase == VpnRuntimePhase.error && !tunnelState.noTunnelLeft) ||
        (tunnelState.isReconnecting && !systemRestoreWaiting);
    // What is left is decided here: the stop of a connected tunnel, whose
    // flags are Android's own answers for the VPN it established, and of this
    // controller's own connection before native code shows it.
    final bool nativeDecidesStop =
        systemRestoreWaiting ||
        (phase == VpnRuntimePhase.error && tunnelState.noTunnelLeft) ||
        idleShown ||
        handshakeShown ||
        tunnelUncertain;
    if (supportsSystemProtectionSettings) {
      await refreshSystemProtection(notify: false);
      if (!operation.isCurrent) return;
      final SystemVpnProtection protection = systemProtection;
      if (!nativeDecidesStop && protection.alwaysOn != false) {
        _reviewAfterStopInSettings = wasConnected;
        if (await openSystemVpnSettings()) return;
        // No visit took place: Android's VPN settings cannot open on this
        // device (some Android TV builds have none). The tap did nothing and
        // left the tunnel up (VM campaign of 11/12/2026): the stop is made in
        // the app instead, as without a permanent VPN, and no review waits
        // for a return from those settings. Native code, whose own attempt
        // fails the same way, stops the tunnel in the app too.
        _reviewAfterStopInSettings = false;
        if (!operation.isCurrent) return;
        // A second tap whose settings failed first already stops it.
        if (isDisconnecting ||
            tunnelState.phase == VpnRuntimePhase.disconnecting) {
          return;
        }
      }
      await disconnect(userRequested: true, forceNativeStop: idleShown);
      if (wasConnected) _afterUserStop();
      return;
    }
    await disconnect();
    if (wasConnected) _afterUserStop();
  }

  Future<void> _prepareTunnelRequest(String accountId) =>
      ConnectionTiming.measure('prepare.native', () async {
        final VpnSystemProtectionGateway? gateway =
            _tunnel is VpnSystemProtectionGateway
            ? _tunnel as VpnSystemProtectionGateway
            : null;
        if (gateway != null) {
          await gateway.prepareTunnelRequest(accountId: accountId);
        }
      });

  /// Opens Android's VPN settings. False when they could not open, nothing
  /// shown (a device without them, as some Android TV builds are).
  Future<bool> openSystemVpnSettings() async {
    if (!PlatformFeatures.supportsSystemProtection) return false;
    final VpnSystemProtectionGateway? gateway =
        _tunnel is VpnSystemProtectionGateway
        ? _tunnel as VpnSystemProtectionGateway
        : null;
    if (gateway == null) return false;
    try {
      await gateway.openVpnSettings();
      return true;
    } catch (_) {
      // Android Settings is an optional handoff. Its availability must not
      // alter the live tunnel state or show a misleading protection status.
      // The hint that sends a stop there is no longer shown in this run.
      if (!_disposed && !_vpnSettingsUnavailable) {
        _vpnSettingsUnavailable = true;
        notifyListeners();
      }
      return false;
    }
  }

  /// Called when this app returns from Android Settings. This performs only a
  /// local platform read; it never connects or calls the control-plane API.
  Future<void> refreshSystemProtection({bool notify = true}) async {
    if (!PlatformFeatures.supportsSystemProtection) return;
    final VpnSystemProtectionGateway? gateway =
        _tunnel is VpnSystemProtectionGateway
        ? _tunnel as VpnSystemProtectionGateway
        : null;
    if (gateway == null) return;
    try {
      final SystemVpnProtection protection = await gateway
          .getSystemVpnProtection();
      if (_disposed) return;
      tunnelState = tunnelState.copyWith(systemProtection: protection);
      if (notify) notifyListeners();
    } catch (_) {
      if (_disposed) return;
      tunnelState = tunnelState.copyWith(
        systemProtection: const SystemVpnProtection(),
      );
      if (notify) notifyListeners();
    }
  }

  /// [hidden]: the app is no longer on screen. An inactive app (split
  /// screen, the notification shade over it) is still visible.
  void onAppPaused({bool hidden = true}) {
    _lifecycleRevision++;
    // Each state decides: hidden -> inactive is the app on screen again.
    _appInBackground = hidden;
    if (hidden) _timesHidden++;
    if (!_disposed) _syncTunnelMetricsTimer();
    _billing.onAppPaused();
  }

  Future<void> onAppResumed() async {
    if (_disposed) return;
    final lifecycleRevision = ++_lifecycleRevision;
    _diagnosticResumeAt = DateTime.now();
    _diagnosticReconciliation = lifecycleRevision;
    _appInBackground = false;
    _syncTunnelMetricsTimer();
    final resumedOperation = _sessionOperation;
    final authenticationGeneration = _authenticationGeneration;
    final mayResumeGuest = !isAuthenticating;
    await _reconcileTunnelState();
    if (_diagnosticReconciliation == lifecycleRevision) {
      _diagnosticReconciliation = null;
    }
    if (_disposed) return;
    _afterReturnFromVpnSettings();
    // Authentication may have started and finished while the snapshot waited.
    // That earlier resume must not revive a credential for another account.
    if (mayResumeGuest &&
        !isAuthenticating &&
        !_storedSessionUnreadable &&
        authenticationGeneration == _authenticationGeneration &&
        identical(resumedOperation, _sessionOperation)) {
      if (profile?.isGuest == true || profile?.profileRedacted == true) {
        if (!awaitingClaimedProfile && _guestExpiresWithin(Duration.zero)) {
          await _renewGuestSession();
        } else {
          await refreshGuestAccount();
        }
      } else if (isSignedIn && _personalSession && _renewalStore != null) {
        await _refreshPersonalSessionOnResume();
      } else if (_guestRecoveryDeferredHere &&
          profile == null &&
          !isInitializing &&
          !isGuestActionBusy) {
        await _retryGuestRecovery(asked: false);
        notifyListeners();
      } else if (_session == null && !isInitializing && !isGuestActionBusy) {
        await _resumeGuestSession(_sessionOperation);
      }
    }
    // A registered account without the VPN right, or whose address was not
    // confirmed: either may have changed meanwhile, or the read after a
    // purchase may have failed. The guest and redacted profiles were read
    // above.
    if (!isAuthenticating &&
        profile?.isGuest == false &&
        profile?.profileRedacted == false &&
        (profile?.canUseVpn == false || mayNeedEmailVerification)) {
      unawaited(refreshGuestAccount());
    }
    // Started before the slower work below, which cannot hold or skip it.
    if (isSignedIn) _reloadCatalogueIfMissing(orKept: true);
    _refreshStealthInBackground();
    if (_preparedGateway != null && isSignedIn && !_deviceListKnown) {
      unawaited(refreshDevices());
    } else {
      _prepareProfilesInBackground();
    }
    // A newer pause or resume owns Play while the tunnel/profile reads wait.
    if (!_disposed && lifecycleRevision == _lifecycleRevision) {
      unawaited(_billing.onAppResumed());
      // After the session's access was refreshed above.
      unawaited(_renewDueOpenVpnCertificate());
    }
    await refreshSystemProtection();
    _syncDiagnosticSession();
    await _diagnostics?.retryPending();
  }

  Future<void> _reconcileTunnelState() async {
    if (isInitializing || sessionTermination != null) return;
    final operation = _sessionOperation;
    final requestedFor = tunnelState;
    final revision = _tunnelStateRevision;
    final connectionOwner = _connectionOwner;
    final networkEpoch = _networkAttemptEpoch;
    final generation = ++_tunnelSnapshotGeneration;
    try {
      final state = await _tunnel.getState().timeout(
        const Duration(seconds: 5),
      );
      if (!_disposed &&
          identical(operation, _sessionOperation) &&
          identical(requestedFor, tunnelState) &&
          revision == _tunnelStateRevision &&
          identical(connectionOwner, _connectionOwner) &&
          networkEpoch == _networkAttemptEpoch &&
          generation == _tunnelSnapshotGeneration &&
          sessionTermination == null) {
        _onTunnelState(state);
      }
    } catch (_) {
      // A resume snapshot is informative; retain newer events and proven state.
    }
  }

  Future<bool> revokeDevice(VpnDevice device) =>
      _revokeDeviceById(device.deviceId);

  /// A 401 renews a guest token once: the revocation then runs again with the
  /// new token, as a connection does (A13-dart-vpn-02).
  Future<bool> _revokeDeviceById(
    String deviceId, {
    bool afterGuestRenewal = false,
    bool amneziaOnly = false,
  }) async {
    final lineage = _sessionOperation.lineage;
    final epoch = _deviceEpoch;
    final lastProfile = amneziaOnly && amneziaOnlyProfile;
    if (_accessDueForRenewal && !await _renewAccessForOperation()) {
      return false;
    }
    final SessionOperation operation = _sessionOperation;
    if (!operation.isCurrent ||
        !identical(lineage, operation.lineage) ||
        epoch != _deviceEpoch ||
        (amneziaOnly &&
            (!canRevokeAmneziaProfile ||
                currentDeviceId != deviceId ||
                lastProfile != amneziaOnlyProfile))) {
      return false;
    }
    var guestRenewed = false;
    try {
      final UserProfile? activeProfile = profile;
      if (!isSignedIn ||
          activeProfile == null ||
          token == null ||
          isRevoking ||
          isChangingLocation ||
          isConnecting ||
          isIdentityBusy) {
        return false;
      }
      final owner = _IdentityMutation(revokesDevice: true);
      _identityMutation = owner;
      notice = null;
      notifyListeners();
      try {
        final bool revokingCurrent = deviceId == currentDeviceId;
        final _IdentityOperation? target = revokingCurrent
            ? _identityScope(deviceId)
            : null;
        if (revokingCurrent) {
          _cancelProfilePreparation();
          final guarded = amneziaOnly || hasAmneziaProfile;
          await disconnect();
          operation.check();
          target!.check();
          if (guarded && tunnelState.phase != VpnRuntimePhase.idle) {
            return false;
          }
        }
        if (amneziaOnly) {
          _checkAmneziaRetry();
          // The confirmation distinguished a profile-only removal from
          // releasing the last slot. Recheck that distinction at the API.
          final devices = await _refreshDevicesForConnection();
          target!.check();
          final device = _deviceFromSnapshot(devices, deviceId);
          if (!_hasAmnezia(device) ||
              !hasAmneziaProfile ||
              lastProfile != amneziaOnlyProfile ||
              tunnelState.phase != VpnRuntimePhase.idle) {
            return false;
          }
        }
        if (amneziaOnly) {
          await _markAmneziaRelease(
            operation,
            activeProfile.userId,
            identityContext: target,
          );
          target!.check();
        }
        Future<void> send() => _authorized((access) {
          operation.check();
          target?.check();
          if (amneziaOnly) {
            if (!hasAmneziaProfile ||
                lastProfile != amneziaOnlyProfile ||
                tunnelState.phase != VpnRuntimePhase.idle) {
              throw const SessionOperationCancelled();
            }
            return (_api as AmneziaApiRepository).revokeAmneziaProfile(
              token: access,
              deviceId: deviceId,
            );
          }
          return _api.revokeDevice(token: access, deviceId: deviceId);
        });
        await (revokingCurrent ? _changingDevice(send) : send());
        operation.check();
        target?.check();
        if (revokingCurrent) {
          if (amneziaOnly && !lastProfile) {
            _removedAmneziaAt = (
              lineage,
              activeDeviceLocation?.id ?? selectedLocation?.id ?? '',
            );
          } else {
            _deviceRemovedIn = lineage;
            if (activeProfile.isGuest) {
              _noteGuestRefusal('guest.deviceRemoved');
            }
          }
        }
        // The API removed it: the list says so whatever its next read becomes.
        if (!amneziaOnly || lastProfile) _removeFromDevices(deviceId);
        if (amneziaOnly && !lastProfile) {
          await (_tunnel as AmneziaNativeGateway).clearAmneziaIdentity(
            accountId: activeProfile.userId,
            deviceId: deviceId,
          );
          target!.check();
          _removeAmneziaMetadata(deviceId);
        } else if (revokingCurrent) {
          await _tunnel.clearAccountIdentity(
            accountId: activeProfile.userId,
            expectedDeviceId: deviceId,
          );
          operation.check();
          target!.check();
          await _sessionWrite(
            operation,
            () => _sessionStore.clearCurrentDeviceId(
              userId: activeProfile.userId,
            ),
            identityContext: target,
          );
          operation.check();
          target.check();
          await _sessionWrite(
            operation,
            () => _sessionStore.clearLocationMigration(
              userId: activeProfile.userId,
              deviceId: deviceId,
            ),
            identityContext: target,
          );
          operation.check();
          target.check();
          currentDeviceId = null;
          _resetMigration();
        }
        if (revokingCurrent) _amneziaRenewalLineage = null;
        await refreshDevices();
        operation.check();
        notice = amneziaOnly
            ? _amneziaNotice('connection.amneziaRemoved')
            : _controllerNotice('device_revoked');
        return true;
      } on SessionOperationCancelled {
        return false;
      } on ApiFailure catch (error) {
        operation.check();
        guestRenewed = await _handleSessionFailure(
          error,
          operation,
          owner: owner,
          allowGuestRenewal: !afterGuestRenewal,
        );
        operation.check();
        _setApiFailureNotice(error);
        if (amneziaOnly) _explainAmneziaFailure(error, amnezia: true);
        return false;
      } catch (_) {
        operation.check();
        notice = _controllerNotice(
          'revoke_unexpected',
          diagnosticCode: 'APP-DEVICE · revoke_unexpected',
        );
        return false;
      } finally {
        // Whatever retires this operation (a session end, a guest renewal)
        // releases the revocation with it.
        if (identical(_identityMutation, owner)) {
          _identityMutation = null;
        }
        if (operation.isCurrent) {
          notifyListeners();
        }
      }
    } on SessionOperationCancelled {
      // The renewal retired this operation: revoke once more with its token.
      if (!guestRenewed) return false;
    }
    if (!identical(lineage, _sessionOperation.lineage) ||
        epoch != _deviceEpoch ||
        (amneziaOnly && lastProfile != amneziaOnlyProfile)) {
      return false;
    }
    return _revokeDeviceById(
      deviceId,
      afterGuestRenewal: true,
      amneziaOnly: amneziaOnly,
    );
  }

  Future<void> resetRevokedIdentity() async {
    if (_amneziaKeyRevoked || hasAmneziaProfile) return;
    final SessionOperation operation = _sessionOperation;
    if (!operation.isCurrent ||
        isConnecting ||
        isIdentityBusy ||
        isChangingLocation) {
      return;
    }
    final owner = _IdentityMutation();
    _identityMutation = owner;
    try {
      final UserProfile? activeProfile = profile;
      if (!isSignedIn || activeProfile == null) return;
      final String? deviceId = currentDeviceId;
      final _IdentityOperation target = _identityScope(deviceId);
      await disconnect();
      operation.check();
      target.check();
      try {
        await _tunnel.clearAccountIdentity(
          accountId: activeProfile.userId,
          expectedDeviceId: deviceId,
        );
        operation.check();
        target.check();
        await _sessionWrite(
          operation,
          () =>
              _sessionStore.clearCurrentDeviceId(userId: activeProfile.userId),
          identityContext: target,
        );
        operation.check();
        target.check();
        if (deviceId != null) {
          await _sessionWrite(
            operation,
            () => _sessionStore.clearLocationMigration(
              userId: activeProfile.userId,
              deviceId: deviceId,
            ),
            identityContext: target,
          );
          operation.check();
          target.check();
        }
        currentDeviceId = null;
        _resetMigration();
        notice = null;
        if (identical(_identityMutation, owner)) {
          _identityMutation = null;
        }
        await connect();
        operation.check();
      } on SessionOperationCancelled {
        rethrow;
      } catch (_) {
        operation.check();
        notice = _controllerNotice(
          'identity_renewal_unexpected',
          diagnosticCode: 'APP-IDENTITY · identity_renewal_unexpected',
        );
        notifyListeners();
      }
    } on SessionOperationCancelled {
      return;
    } finally {
      if (identical(_identityMutation, owner)) {
        _identityMutation = null;
        if (operation.isCurrent) notifyListeners();
      }
    }
  }

  Future<void> _replaceRevokedLocalIdentity(
    String userId, {
    _MigrationContext? migrationContext,
    required IpActivationAttempt networkAttempt,
  }) async {
    final SessionOperation operation = _sessionOperation;
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    final String? deviceId = currentDeviceId;
    final _IdentityOperation target = _identityScope(deviceId);
    await _tunnel.clearAccountIdentity(
      accountId: userId,
      expectedDeviceId: deviceId,
    );
    operation.check();
    target.check();
    networkAttempt.check();
    migrationContext?.check();
    await _sessionWrite(
      operation,
      () => _sessionStore.clearCurrentDeviceId(userId: userId),
      migrationContext: migrationContext,
      identityContext: target,
    );
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    if (deviceId != null) {
      await _sessionWrite(
        operation,
        () => _sessionStore.clearLocationMigration(
          userId: userId,
          deviceId: deviceId,
        ),
        migrationContext: migrationContext,
        identityContext: target,
      );
      operation.check();
      networkAttempt.check();
      migrationContext?.check();
    }
    currentDeviceId = null;
    networkAttempt.deviceId = null;
    networkAttempt.deviceEpoch = _deviceEpoch;
    _resetMigration();
    notice = null;
  }

  Future<void> renewOpenVpnProfile() => _renewOpenVpnProfile();

  /// The certificate is asked for before a connected tunnel stops, so that a
  /// refusal costs nothing. Native code prepares the renewal beside the
  /// identity in use, then stops the tunnel and reconnects in one call.
  ///
  /// The node drops the session of the replaced certificate before the API
  /// answers, and that answer cannot cross the tunnel any more. Without one,
  /// the tunnel is stopped and the same CSR, which the API recognizes, sent
  /// again outside it. iOS keeps this work running for a while if the app is
  /// hidden ([_announceAppRequest]).
  ///
  /// [automatic]: started by [_renewDueOpenVpnCertificate], not by the user.
  /// It keeps the notice it finds unless it ends with one of its own, leaves
  /// the tunnel running if the app is hidden before the request, and never
  /// restarts a tunnel stopped meanwhile. If the app was hidden on the way,
  /// it shows its failure only when that costs the tunnel.
  ///
  /// [resumed]: the automatic renewal this one takes up again, without a
  /// tunnel.
  Future<void> _renewOpenVpnProfile({
    bool automatic = false,
    _InterruptedRenewal? resumed,
  }) => ConnectionTiming.run(
    'renewal',
    () async {
      final SessionOperation operation = _sessionOperation;
      if (!operation.isCurrent ||
          isChangingLocation ||
          isConnecting ||
          isIdentityBusy ||
          openVpnRevocation != null) {
        return;
      }
      try {
        final UserProfile? activeProfile = profile;
        final String? deviceId = currentDeviceId;
        if (!isSignedIn ||
            activeProfile == null ||
            token == null ||
            deviceId == null) {
          return;
        }
        final context = _identityScope(deviceId);
        final Object owner = _beginConnectionWork();
        _tunnelAttemptOwner = owner;
        final networkAttempt = _networkAttempt();
        String? renewalLocationId;
        // Its failure leaves the page with a connection, or a newer one.
        final AppNotice? interruption = _isShown(resumed?.notice)
            ? notice
            : null;
        if (interruption != null) notice = null;
        var interrupted = resumed != null;
        final AppNotice? foundNotice = automatic ? notice : null;
        AppNotice? keptNotice;
        final int hidden = _timesHidden;
        bool wasHidden() => automatic && _timesHidden != hidden;
        var requested = false;
        ApiFailure? unanswered;
        final int originalRun = _tunnelRun;
        // Set once this renewal stops the tunnel, or asks native code to.
        var replacing = resumed != null;
        // [show] records a failure in every case. Its notice stays only for
        // an app that was not hidden on the way, or without its tunnel.
        void tell(void Function() show) {
          final AppNotice? before = notice;
          show();
          if (wasHidden() && (!replacing || isConnected)) notice = before;
        }
        if (!automatic) notice = null;
        notifyListeners();
        try {
          // A manual renewal can reconnect the tunnel. A stop while the
          // access rotates must cancel that restart, even in the same session.
          networkAttempt.check();
          if (_accessDueForRenewal) {
            if (!await _renewAccessForOperation()) return;
            networkAttempt.check();
          }
          // A renewal the API would refuse changes nothing.
          final OpenVpnCertificateStatus certificate = await _tunnel
              .getOpenVpnCertificateStatus(
                accountId: activeProfile.userId,
                deviceId: deviceId,
              );
          operation.check();
          networkAttempt.check();
          context.check();
          if (certificate.retryAfterSeconds case final int wait) {
            throw _openVpnRequestsHeld(wait);
          }
          // A renewal never moves the device. Its saved selection may already
          // name a move that failed, and the activation carries no location.
          // Check the binding before preparing a new key.
          final DeviceList devices;
          try {
            devices = await _refreshDevicesForConnection();
          } on ApiNetworkException {
            operation.check();
            networkAttempt.check();
            context.check();
            await _leaveOpenVpnRenewalPending(activeProfile.userId, deviceId);
            operation.check();
            networkAttempt.check();
            context.check();
            rethrow;
          }
          operation.check();
          networkAttempt.check();
          context.check();
          final location = _deviceFromSnapshot(devices, deviceId)?.location;
          if (location == null) {
            throw const _ControllerFailure('openvpn_renewal_unexpected');
          }
          renewalLocationId = location.id;
          await _prepareTunnelRequest(activeProfile.userId);
          operation.check();
          networkAttempt.check();
          await _refreshIpCapability(networkAttempt, location.id);
          networkAttempt.check();
          if (locations.any(
            (offered) =>
                offered.id == location.id &&
                !offered.supports(VpnProtocol.openVpn),
          )) {
            throw const _ControllerFailure('protocol_unavailable_at_location');
          }
          // The API revokes the certificate in use as it issues the new one,
          // and iOS may soon suspend a hidden app: an automatic renewal waits
          // for the next return.
          if (automatic && _appInBackground) return;
          // Stopped meanwhile, from iOS's Settings for one: the next
          // connection renews.
          bool stopped() =>
              tunnelState.phase == VpnRuntimePhase.idle ||
              tunnelState.phase == VpnRuntimePhase.disconnecting;
          bool stoppedMeanwhile() =>
              automatic &&
              (_tunnelRun != originalRun ||
                  _attemptStarted ||
                  (!replacing && stopped()));
          if (stoppedMeanwhile()) return;
          // An OpenVPN error may hide a stop never confirmed: that tunnel may
          // carry no request, and its stop is confirmed first.
          Future<void> stopTunnel() async {
            replacing = true;
            interrupted = automatic;
            // That stop clears it; retired or closed before, it stays so.
            if (_isShown(foundNotice)) keptNotice = notice;
            await _stopActiveTunnelBeforeChange();
            operation.check();
            networkAttempt.check();
            context.check();
          }

          if (tunnelState.phase == VpnRuntimePhase.error) await stopTunnel();
          final bool permissionGranted = await ConnectionTiming.measure(
            'permission.android',
            _tunnel.requestVpnPermission,
          );
          operation.check();
          networkAttempt.check();
          context.check();
          if (!permissionGranted) {
            throw _ControllerFailure(await _vpnPermissionRefusal());
          }
          if ((automatic && _appInBackground) || stoppedMeanwhile()) return;

          // Both opening a socket and rotating a refused access can take
          // long enough for the app or the tunnel to disappear. Before
          // writing, neither has caused any certificate to be replaced.
          void checkRenewal() {
            if (stoppedMeanwhile()) throw const SessionOperationCancelled();
            if (automatic && !replacing && _appInBackground) {
              requested = false;
              throw const SessionOperationCancelled();
            }
          }

          // A single budget for the actual POSTs after losing an answer,
          // including a retry with a new access, IP family or CSR.
          var resends = 0;
          void beforeRenewal() {
            if (stoppedMeanwhile()) throw const SessionOperationCancelled();
            if (unanswered case final ApiFailure lost) {
              if (resends == _renewalResends) throw lost;
              resends++;
            }
            requested = true;
          }

          // Native code gives the same CSR until its certificate is received.
          Future<OpenVpnActivation?> ask() async {
            final String csr = await _tunnel.getOrCreateOpenVpnCsr(
              accountId: activeProfile.userId,
              deviceId: deviceId,
              renewal: true,
            );
            operation.check();
            networkAttempt.check();
            context.check();
            // Permission and CSR preparation can both outlive the foreground.
            // Once sent, the request may have revoked the old certificate,
            // so its recovery continues even when hidden.
            if (automatic && !requested && _appInBackground) return null;
            return (await _requestOpenVpnActivation(
              context: context,
              accountId: activeProfile.userId,
              deviceId: deviceId,
              csr: csr,
              renewal: true,
              networkAttempt: networkAttempt,
              answerWait: replacing ? null : _renewalAnswerWait,
              beforeRenewal: beforeRenewal,
              checkRenewal: checkRenewal,
            )).activation;
          }

          Future<OpenVpnActivation?> obtain() async {
            while (true) {
              try {
                return await ask();
              } on ApiFailure catch (error) {
                if (!_renewalUnderWay(error)) rethrow;
                unanswered = error;
                operation.check();
                networkAttempt.check();
                context.check();
                if (stoppedMeanwhile()) throw const SessionOperationCancelled();
                final int retryAfter = error.retryAfterSeconds ?? 0;
                if (!replacing) {
                  if (_neverSent(error) || stopped()) rethrow;
                  await stopTunnel();
                  // A lost response has no server deadline. A pending
                  // operation can already carry one on the first answer.
                  if (retryAfter <= 0) continue;
                }
                // Do not hold the connection owner longer than one answer
                // window for a server delay. A long wait or one on the last
                // resend belongs to the device's next request, even if the
                // app comes back immediately.
                if (resends == _renewalResends ||
                    retryAfter > _renewalAnswerWait.inSeconds) {
                  if (retryAfter > 0) {
                    await _deferOpenVpnRequests(
                      activeProfile.userId,
                      deviceId,
                      retryAfter,
                    );
                  }
                  rethrow;
                }
                await _migrationDelay(
                  retryAfter > _renewalResendPause.inSeconds
                      ? Duration(seconds: retryAfter)
                      : _renewalResendPause,
                );
                operation.check();
                networkAttempt.check();
                context.check();
              }
            }
          }

          final OpenVpnActivation? activation = await obtain();
          if (activation == null) return;
          unanswered = null;
          interrupted = false;
          operation.check();
          networkAttempt.check();
          context.check();
          if (stoppedMeanwhile()) return;
          tell(
            () => _showIpv4Fallback(
              networkAttempt,
              dualStack: activation.network.dualStack,
            ),
          );
          replacing = true;
          await _tunnel.connectOpenVpn(
            accountId: activeProfile.userId,
            activation: activation,
            location: location,
            renewal: true,
          );
          operation.check();
          networkAttempt.check();
          context.check();
        } on _OpenVpnRevocationHandled {
          // A new connection is explicit, after confirmed cleanup.
          interrupted = false;
        } on SessionOperationCancelled {
          interrupted = false;
          rethrow;
        } on ApiFailure catch (error) {
          context.check();
          operation.check();
          networkAttempt.check();
          context.check();
          // A refusal ends it; a request lost leaves it to the next return.
          interrupted = interrupted && _renewalUnderWay(error);
          await _handleSessionFailure(error, operation, owner: owner);
          operation.check();
          networkAttempt.check();
          context.check();
          tell(() => _setApiFailureNotice(error));
          if (renewalLocationId == null) return;
          await _refreshAfterCapacityFailure(
            error,
            renewalLocationId,
            check: () {
              operation.check();
              networkAttempt.check();
              context.check();
            },
          );
        } on VpnDisclosureCancelled {
          operation.check();
          networkAttempt.check();
          context.check();
        } on _ControllerFailure catch (failure) {
          context.check();
          operation.check();
          networkAttempt.check();
          context.check();
          tell(() => notice = _controllerFailureNotice(failure));
        } on NativeVpnException catch (error) {
          context.check();
          operation.check();
          networkAttempt.check();
          context.check();
          if (_startStoppedOutside(error.code)) return;
          // Refused before the stop: the tunnel still runs the certificate
          // just replaced, which the next return asks for again.
          if (automatic && replacing && isConnected) _automaticRenewal = null;
          // The step that failed, often the reconnection: the certificate
          // may well be renewed.
          tell(
            () =>
                notice = _startFailureNotice(error.code, VpnProtocol.openVpn),
          );
        } catch (_) {
          context.check();
          operation.check();
          networkAttempt.check();
          context.check();
          tell(
            () => notice = _controllerNotice(
              'openvpn_renewal_unexpected',
              diagnosticCode: 'APP-OVPN-RENEW · renewal_unexpected',
            ),
          );
        } finally {
          if (operation.isCurrent && identical(owner, _connectionOwner)) {
            // Keep the half-life reference when a resend succeeded. An
            // unanswered request, or one deferred to the next foreground,
            // must instead be eligible again on that return.
            if ((wasHidden() && !requested) ||
                (automatic && unanswered != null)) {
              _automaticRenewal = null;
            }
            notice ??= keptNotice;
            _releaseConnectionWork();
            if (interrupted && !isConnected) {
              notice ??= interruption;
              _interruptedRenewal = _InterruptedRenewal(
                locationId: selectedLocation?.id,
                preference: protocolPreference,
                notice: notice,
              );
            }
            notifyListeners();
          }
          // A refused renewal leaves its request pending without any tunnel
          // state to announce it.
          unawaited(_refreshOpenVpnCertificate());
        }
      } on SessionOperationCancelled {
        return;
      }
    },
  );

  /// A renewal asked for while the API cannot be reached, with no tunnel to
  /// keep: native code prepares the request and keeps it pending, so the
  /// next connection renews the certificate, from the application, the tile
  /// or Android, as the options then announce. That connection checks the
  /// device's location itself. A live tunnel is left alone: nothing asked
  /// for its certificate yet, and a prepared request makes the next
  /// connection renew.
  Future<void> _leaveOpenVpnRenewalPending(
    String accountId,
    String deviceId,
  ) async {
    if (tunnelState.phase != VpnRuntimePhase.idle &&
        tunnelState.phase != VpnRuntimePhase.error) {
      return;
    }
    try {
      await _tunnel.getOrCreateOpenVpnCsr(
        accountId: accountId,
        deviceId: deviceId,
        renewal: true,
      );
    } catch (_) {
      // The network failure is the one to report.
    }
  }

  Future<void> signOut() => _signOut();

  Future<void> _signOut({
    Object? authenticationOwner,
    bool deletedGuest = false,
    bool deletedAccount = false,
  }) async {
    // Local logout cannot depend on provider availability. Invalidate pending
    // Google admission immediately; private recovery tickets remain if offline.
    final googleCancellation = _googleAuth.hasPendingIntent
        ? _googleAuth.cancel()
        : Future<bool>.value(true);
    final String? oldToken = token;
    final Future<bool>? nativeLogout = _beginNativeLogout(
      deletion: deletedGuest
          ? SessionEndCause.deletedGuest
          : deletedAccount
          ? SessionEndCause.deletedAccount
          : null,
    );
    final Future<void> ending = _terminateSession(
      authenticationOwner: authenticationOwner,
      deletedGuest: deletedGuest,
      deletedAccount: deletedAccount,
    );
    unawaited(googleCancellation.then<void>((_) {}, onError: (Object _) {}));
    unawaited(_googleAuth.clearCredentialState());
    if (oldToken != null) {
      unawaited(_logoutRemotely(oldToken, nativeLogout: nativeLogout));
    }
    await ending;
    await googleCancellation;
  }

  /// The session is logged out by native code, which writes the logout
  /// durably (the refresh token of a renewable session, which must still be
  /// stored, otherwise the access: always for guests and restricted Play
  /// sessions, never converted) before the end below clears the session
  /// (_clearNativeSession waits for its answer), then sends it until the
  /// server answers.
  Future<bool>? _beginNativeLogout({SessionEndCause? deletion}) {
    final SessionRenewalStore? store = _renewalStore;
    final UserProfile? owner = profile;
    final AuthSession? session = _session;
    // A transient startup read can leave the restoration page without an
    // access token. Native code can still resolve the stored grant itself.
    if (store == null ||
        (session == null && !_storedSessionUnreadable && !_storedSessionReading)) {
      return null;
    }
    final Future<bool> logout = store.logoutSession(
      userId: owner?.userId,
      accessToken: session?.accessToken,
      deletion: deletion,
    );
    _pendingNativeLogout = logout.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return logout;
  }

  Future<void> _logoutRemotely(
    String oldToken, {
    Future<bool>? nativeLogout,
  }) async {
    try {
      // Written durably by native code, which sends it until answered.
      if (nativeLogout != null && await nativeLogout) return;
    } catch (_) {
      // Without that answer the access-token logout below still applies.
    }
    try {
      await _api.logout(oldToken).timeout(const Duration(seconds: 20));
    } catch (_) {
      // Remote logout must never restore or modify a locally ended session.
    }
  }

  /// A retry keeps the causes of the end it completes or joins.
  Future<void> retrySessionTermination() =>
      _terminateSession(abandoned: _sessionAbandoned, retry: true);

  bool get canResetCorruptStorage {
    final result = sessionTermination;
    final store = _sessionStore;
    return !_disposed &&
        _terminationTask == null &&
        result != null &&
        !result.inProgress &&
        result.tunnelStopped &&
        result.stopError == null &&
        !result.sessionCleared &&
        result.storageError == 'secure_storage_corrupt' &&
        store is CorruptStorageRecoveryStore &&
        (store as CorruptStorageRecoveryStore).supportsCorruptStorageReset;
  }

  /// A confirmation belongs only to the failed purge shown in its dialog.
  Future<void> resetCorruptStorage(SessionTerminationResult expected) async {
    if (!identical(expected, sessionTermination) || !canResetCorruptStorage) {
      return;
    }
    await _terminateSession(
      abandoned: _sessionAbandoned,
      retry: true,
      recovery: _sessionStore as CorruptStorageRecoveryStore,
    );
  }

  /// A voluntary end revokes automatic guest recovery. Guest deletion also
  /// removes the credentials, and any account deletion the account's whole
  /// local scope. An expiry keeps recovery and shows the expiry
  /// notice. An abandoned automatic admission only erases what it may have
  /// committed: recovery, its message and any Retry-After delay are kept.
  /// Requests joining one end are merged, in Dart as in native storage.
  Future<void> _terminateSession({
    bool expired = false,
    bool abandoned = false,
    bool retry = false,
    bool deletedGuest = false,
    bool deletedAccount = false,
    CorruptStorageRecoveryStore? recovery,
    Object? authenticationOwner,
  }) {
    if (expired && !retry && !abandoned) {
      final waiting = _deferExpiryDuringDeletion();
      if (waiting != null) return waiting;
    }
    if (authenticationOwner == null ||
        !_ownsAuthentication(authenticationOwner)) {
      _authenticationOwner = null;
    }
    _sessionExpired = _sessionExpired || expired;
    if (_terminationTask != null) {
      _terminationDeletedGuest |= deletedGuest;
      _terminationDeletedAccount |= deletedAccount;
      // A voluntary request joining any end still revokes recovery. A retry
      // is never one: it only completes the end it joins.
      if (!retry && !abandoned && !expired) {
        _forgetGuestRecovery();
        _terminationVoluntary = true;
      }
      _sessionAbandoned = _sessionAbandoned && abandoned;
      _joinNativeEnd();
      return _terminationTask!;
    }
    _sessionAbandoned = abandoned;
    if (!retry) _terminationDeletedGuest = deletedGuest;
    if (!retry) _terminationDeletedAccount = deletedAccount;
    if (!retry) _terminationVoluntary = !abandoned && !expired;
    // The voluntary end sent below revokes guest recovery itself, with the
    // session purge: no registered intent still waits for its opt-out.
    if (_terminationVoluntary) _guestRecoveryBlocked = false;
    _sentEndCauses.clear();
    _clockAheadSession = null;
    // A renewal still waiting on a native write cannot own the next scope; the
    // native end fences its late write (C1-02).
    _guestRenewal = null;
    _terminationGeneration++;
    final Completer<void> done = Completer<void>();
    _terminationTask = done.future;
    _sessionOperation.invalidate();
    _releaseDeletionWaiters();
    _invalidateGuestResume();
    _guestActionOwner = null;
    _guestObservedAccess = null;
    _guestProfileReadFor = null;
    _guestHomeUserId = null;
    if (!abandoned) _forgetGuestRecovery();
    _storedSessionUnreadable = false;
    _registeredSession = null;
    _offlineStart = null;
    _cancelLocationChange();
    _locationChangeOperation = null;
    _invalidateListRefreshes();
    _identityMutation = null;
    _releaseConnectionWork();
    _completedRevocations.clear();
    _forgetRevocation();
    _amneziaRenewalLineage = null;
    _amneziaRetry = null;
    _session = null;
    _firstRegistration = null;
    _accountRestorationOwner = null;
    _pendingVerificationNeeded = null;
    profile = null;
    currentDeviceId = null;
    _resetMigration();
    _cancelProfilePreparation();
    _deviceListKnown = false;
    _removedAmneziaAt = null;
    _deviceRemovedIn = null;
    _guestRefusal = null;
    deviceListMayBeOutdated = false;
    deviceList = const DeviceList(limit: 2, devices: <VpnDevice>[]);
    mayNeedEmailVerification = false;
    isInitializing = false;
    isLoadingDevices = false;
    _tunnelMetricsTimer?.cancel();
    _tunnelMetricsTimer = null;
    tunnelState = VpnRuntimeState(
      phase: VpnRuntimePhase.disconnecting,
      protocol: tunnelState.protocol,
      messageCode: 'session_ending',
    );
    notice = null;
    sessionTermination = SessionTerminationResult(
      tunnelStopped: false,
      sessionCleared: false,
      inProgress: true,
      sessionExpired: _sessionExpired,
    );
    notifyListeners();
    unawaited(_finishSessionTermination(done, recovery));
    return done.future;
  }

  Future<void> _finishSessionTermination(
    Completer<void> done,
    CorruptStorageRecoveryStore? recovery,
  ) async {
    try {
      // Drain submitted writes, but never wait for pending API requests. A
      // stuck write cannot hold the end: native storage fences it by itself,
      // and later writes start a new queue instead of waiting behind it.
      var drained = true;
      await _sessionWrites.timeout(
        _sessionWriteDrainLimit,
        onTimeout: () {
          drained = false;
        },
      );
      if (!drained) _sessionWrites = Future<void>.value();
      final Future<SessionTerminationResult> clearing = _clearNativeSession(
        recovery,
      );
      final SessionTerminationResult result;
      try {
        result = await clearing.timeout(_sessionClearLimit);
      } on TimeoutException {
        if (_disposed) return;
        // Unconfirmed, not in progress: the cleanup page offers a retry, and a
        // late native answer still completes this end if nothing replaced it.
        sessionTermination = const SessionTerminationResult(
          tunnelStopped: false,
          sessionCleared: false,
          stopError: 'session_termination_unconfirmed',
        );
        final int generation = _terminationGeneration;
        unawaited(
          clearing.then<void>((late) {
            if (!_disposed &&
                _terminationTask == null &&
                generation == _terminationGeneration &&
                sessionTermination != null) {
              _applySessionTermination(late);
              notifyListeners();
            }
          }, onError: (Object _) {}),
        );
        return;
      }
      if (_disposed) return;
      _applySessionTermination(result);
    } catch (_) {
      if (!_disposed) {
        sessionTermination = const SessionTerminationResult(
          tunnelStopped: false,
          sessionCleared: false,
          stopError: 'session_termination_unconfirmed',
          storageError: 'secure_storage_write_failed',
        );
      }
    } finally {
      _terminationTask = null;
      done.complete();
      if (!_disposed) notifyListeners();
    }
  }

  /// An account deletion comes first: native code treats it as a voluntary
  /// end on its own, and an end completed before it arrived would no longer
  /// know the account whose scope it erases.
  List<SessionEndCause> get _requiredEndCauses => <SessionEndCause>[
    if (_terminationDeletedAccount) SessionEndCause.deletedAccount,
    if (_sessionExpired) SessionEndCause.expired,
    if (_terminationDeletedGuest)
      SessionEndCause.deletedGuest
    else if (_terminationVoluntary)
      SessionEndCause.voluntary,
    if (!_sessionExpired && !_terminationVoluntary) SessionEndCause.abandoned,
  ];

  /// Sends every cause of this end at once: native storage merges requests
  /// that join one end. A store without causes gets the legacy flag once.
  Future<SessionTerminationResult> _clearNativeSession(
    CorruptStorageRecoveryStore? recovery,
  ) async {
    // Never before native code has answered a logout: it reads and writes
    // down the refresh token that this end erases. It waits for neither the
    // server nor the tunnel mutex. A late answer still completes the end.
    final Future<void>? logout = _pendingNativeLogout;
    if (logout != null) {
      await logout;
      if (identical(_pendingNativeLogout, logout)) _pendingNativeLogout = null;
    }
    final SecureSessionStore store = _sessionStore;
    if (recovery != null) {
      // Native code retains the causes of the failed purge. Only this one
      // explicitly confirmed request may replace an unreadable envelope.
      _sentEndCauses.addAll(_requiredEndCauses);
      return recovery.resetCorruptStorage();
    }
    if (store is! SessionEndCauseStore) {
      _sentEndCauses.addAll(_requiredEndCauses);
      final result = await store.clearSession(
        expired: _sessionExpired || _sessionAbandoned,
      );
      if (_terminationDeletedGuest && result.sessionCleared) {
        try {
          await _guestStore?.clearGuestCredentials();
        } catch (_) {
          return SessionTerminationResult(
            tunnelStopped: result.tunnelStopped,
            stopError: result.stopError,
            sessionCleared: false,
            storageError: 'secure_storage_write_failed',
          );
        }
      }
      return result;
    }
    final List<SessionEndCause> causes = _requiredEndCauses;
    _sentEndCauses.addAll(causes);
    final List<SessionTerminationResult> results =
        await Future.wait(<Future<SessionTerminationResult>>[
          for (final SessionEndCause cause in causes)
            (store as SessionEndCauseStore).clearSessionFor(cause),
        ]);
    return results.last;
  }

  /// A cause added once the end was sent joins the same native end.
  void _joinNativeEnd() {
    final SecureSessionStore store = _sessionStore;
    if (_sentEndCauses.isEmpty || store is! SessionEndCauseStore) return;
    for (final SessionEndCause cause in _requiredEndCauses) {
      if (_sentEndCauses.add(cause)) {
        unawaited(
          (store as SessionEndCauseStore)
              .clearSessionFor(cause)
              .then<void>((_) {}, onError: (Object _) {}),
        );
      }
    }
  }

  void _forgetGuestRecovery() {
    _guestMessage = null;
    _guestRecoveryNotice = null;
    _guestRecoveryDeferral = null;
    _guestRetryDelay?.timer.cancel();
    _guestRetryDelay = null;
  }

  void _applySessionTermination(SessionTerminationResult result) {
    if (result.tunnelStopped) _dropTunnelConnections();
    sessionTermination = result.isComplete ? null : result;
    tunnelState = VpnRuntimeState(
      phase: result.tunnelStopped
          ? VpnRuntimePhase.idle
          : VpnRuntimePhase.error,
      protocol: result.tunnelStopped ? null : tunnelState.protocol,
      messageCode: result.stopError,
    );
    if (result.isComplete && _sessionExpired) {
      _showSessionExpiredNotice();
    }
  }

  void clearNotice() {
    notice = null;
    notifyListeners();
  }

  /// Whether [origin], or the notice refined from it, is the one shown.
  bool _isShown(AppNotice? origin) {
    final AppNotice? shown = notice;
    return origin != null &&
        shown != null &&
        (identical(shown, origin) || identical(_refinedNotices[shown], origin));
  }

  /// Removes [origin] once it no longer applies; a notice from elsewhere
  /// shown since then stays.
  void retireNotice(AppNotice? origin) {
    if (!_disposed && _isShown(origin)) clearNotice();
  }

  /// A new attempt replaces the previous notice, except the clock notice: it
  /// says what the next launch will decide (C4-04).
  void _clearNoticeForAttempt() {
    if (notice?.arguments['code'] != 'device_clock_ahead') notice = null;
  }

  Future<void> _handleInitialSessionWriteFailure(
    NativeVpnException error,
  ) async {
    // A failed commit may have left native session material behind. Reuse the
    // confirmed stop/erase transition before admitting another login.
    await _terminateSession();
    if (!_disposed && sessionTermination == null && _session == null) {
      notice = _nativeNotice(error.code);
      notifyListeners();
    }
  }

  Future<bool> _setSession(
    AuthSession session, {
    required bool verificationNeeded,
    bool Function()? authorizationCurrent,
  }) async {
    final SessionOperation operation = _sessionOperation;
    operation.check();
    void checkAuthorization() {
      if (authorizationCurrent?.call() == false) {
        throw const SessionOperationCancelled();
      }
    }

    checkAuthorization();
    _withdrawAutomaticDiagnostics();
    // An explicit sign-in revokes automatic guest recovery before its session
    // is written: an older guest can never replace this account later, even
    // if its first restoration fails and it expires before succeeding.
    _guestRecoveryDeferral = null;
    final guestStore = _guestStore;
    if (guestStore != null) {
      try {
        await _sessionWrite(operation, () {
          checkAuthorization();
          return guestStore.writeGuestAutoResume(false);
        });
      } on NativeVpnException {
        // Restoration repeats this durable opt-out before publishing the
        // account, and stays pending (with a retry) until it succeeds.
      }
      operation.check();
      checkAuthorization();
    }
    await _sessionWrite(operation, () {
      checkAuthorization();
      return _sessionStore.writeSession(session);
    });
    operation.check();
    checkAuthorization();
    _issuedSession = session;
    _registeredSession = session;
    _storedSessionUnreadable = false;
    _session = session;
    _pendingVerificationNeeded = verificationNeeded;
    return _restoreAccount(
      verificationNeeded: verificationNeeded,
      notify: false,
      authorizationCurrent: authorizationCurrent,
    );
  }

  Future<void> retryAccountRestoration() async {
    // A running guest recovery or its Retry-After delay owns the next attempt.
    if (!hasPendingAccountRestoration ||
        isConnecting ||
        isRestoringAccount ||
        isGuestActionBusy ||
        !_sessionOperation.isCurrent) {
      return;
    }
    notice = null;
    try {
      if (_storedSessionUnreadable) {
        _storedSessionReading = true;
        notifyListeners();
        try {
          await _restoreStoredSession(_sessionOperation);
        } finally {
          _storedSessionReading = false;
          notifyListeners();
        }
        // These paths may end without _restoreAccount: the catalogue is
        // still owed.
        _reloadCatalogueIfMissing();
        return;
      }
      if (_guestRecoveryDeferredHere) {
        await _retryGuestRecovery(asked: true);
        _reloadCatalogueIfMissing();
        notifyListeners();
        return;
      }
      await _restoreAccount(verificationNeeded: _pendingVerificationNeeded);
    } on SessionOperationCancelled {
      // Logout or another account owns the UI now.
    }
  }

  Future<bool> _restoreAccount({
    bool? verificationNeeded,
    bool notify = true,
    String? expectedUserId,
    bool Function()? authorizationCurrent,
  }) async {
    final SessionOperation operation = _sessionOperation;
    operation.check();
    final AuthSession? expiring = _session;
    if (expiring == null || _accountRestorationOwner != null) return false;
    final Object owner = Object();
    if (!_sessionLive(expiring)) {
      // The renewal is part of the restoration: up to its whole wait on a
      // silent network, the retry shows it and is not sent twice.
      _accountRestorationOwner = owner;
      if (notify) notifyListeners();
      bool renewed = false;
      try {
        renewed = await _renewExpiredAccess(expiring, operation);
      } finally {
        if (identical(_accountRestorationOwner, owner)) {
          _accountRestorationOwner = null;
          if (!renewed && operation.isCurrent && notify) notifyListeners();
        }
      }
      if (!renewed) return false;
    }
    // The same session, with the access native code may have renewed.
    final AuthSession? session = _session;
    if (session == null || _accountRestorationOwner != null) return false;
    final _SessionIdentity identity = _identityOf(session)!;
    final int deviceEpoch = _deviceEpoch;
    _accountRestorationOwner = owner;
    _cancelProfilePreparation();
    profile = null;
    _resetMigration();
    if (notify) notifyListeners();
    void check() {
      operation.check();
      if (!identical(_accountRestorationOwner, owner) ||
          authorizationCurrent?.call() == false ||
          !identical(_identityOf(_session), identity) ||
          _deviceEpoch != deviceEpoch) {
        throw const SessionOperationCancelled();
      }
    }

    bool published = false;
    try {
      final _DeletionDoubt? doubt = _ambiguousAccountDeletions[this];
      final UserProfile restoredProfile = await _restoreProfileOrFindTunnel(
        check,
      );
      check();
      if (doubt?.concerns(
            restoredProfile.userId,
            guest: restoredProfile.isGuest,
          ) ==
          true) {
        _liftDeletionDoubt(doubt);
      }
      if (expectedUserId != null && restoredProfile.userId != expectedUserId) {
        throw const NativeVpnException('invalid_arguments');
      }
      final guestStore = _guestStore;
      if (guestStore != null &&
          !restoredProfile.isGuest &&
          !restoredProfile.profileRedacted &&
          restoredProfile.canManageAccount) {
        await _sessionWrite(operation, () async {
          check();
          // A separate sign-in opts out before its account is bound. When
          // restoring an already bound guest with recovery still enabled,
          // the first personal profile proves this guest was converted,
          // even if the answer or its credential cleanup was lost. Pending
          // sign-ins must retain any other guest's recovery credentials.
          if (!identical(session, _registeredSession)) {
            final resume = await _readGuestAutoResume();
            check();
            if (resume == null) {
              throw const NativeVpnException('secure_storage_read_failed');
            }
            if (resume) return _clearConvertedGuest(guestStore, identity);
          }
          return guestStore.writeGuestAutoResume(false);
        });
        check();
      }
      // A renewable session is already bound to its account and native code
      // owns its stored access: writing an older one would end its renewal.
      if (identity.renewal != _AccessRenewal.renewable) {
        await _sessionWrite(operation, () {
          check();
          return _sessionStore.writeSession(
            session,
            userId: restoredProfile.userId,
          );
        });
        check();
      }
      Future<String?> readRestoredDevice() async {
        try {
          return await _sessionStore.readCurrentDeviceId(
            userId: restoredProfile.userId,
          );
        } on NativeVpnException catch (error) {
          if (error.code != 'secure_storage_corrupt') rethrow;
          check();
          // Its Keystore key is gone for good: the device binding is forgotten
          // and a new device is registered at the next connection (P6).
          await _sessionWrite(operation, () {
            check();
            return _sessionStore.clearCurrentDeviceId(
              userId: restoredProfile.userId,
            );
          });
          return null;
        }
      }

      final String? restoredDevice = await readRestoredDevice();
      check();
      final registration = _tunnel;
      final Location? firstLocation = restoredDevice == null &&
              registration is WireGuardRegistrationGateway
          ? await (registration as WireGuardRegistrationGateway)
                .readWireGuardRegistration(accountId: restoredProfile.userId)
          : null;
      check();
      final OpenVpnRevocationResult? revocation = restoredDevice == null
          ? null
          : await _tunnel.getOpenVpnRevocation(
              accountId: restoredProfile.userId,
              deviceId: restoredDevice,
            );
      check();
      if (revocation != null &&
          (revocation.accountId != restoredProfile.userId ||
              revocation.deviceId != restoredDevice)) {
        throw const NativeVpnException('invalid_arguments');
      }
      // The account's own profile says whether its address is confirmed
      // (absent: unknown). An e-mail sign-in has no answer of its own: an
      // unconfirmed address was never shown after it (23/11/2026).
      final bool profileUnconfirmed = _unconfirmedAddress(restoredProfile);
      final bool reminderRequested =
          profileUnconfirmed ||
          (verificationNeeded ??
              ((await _safe<bool?>(
                    _preferences.readVerificationNeeded(
                      userId: restoredProfile.userId,
                    ),
                  )) ??
                  false));
      check();
      // The address may have been confirmed outside this app since the last
      // launch. Only an unknown status can still need the old reminder.
      final bool restoredVerification =
          reminderRequested && !restoredProfile.hasVerifiedEmail;
      if (verificationNeeded != null ||
          profileUnconfirmed ||
          reminderRequested != restoredVerification) {
        final write = _sessionWrite(operation, () {
          check();
          return _preferences.writeVerificationNeeded(
            userId: restoredProfile.userId,
            value: restoredVerification,
          );
        });
        if (verificationNeeded == null && restoredProfile.hasVerifiedEmail) {
          // A stale local hint must not prevent a verified user's return.
          // A later restoration retries the cleanup if the write failed.
          await _safe<void>(write);
        } else {
          await write;
        }
        check();
      }
      DeviceList restoredDevices = const DeviceList(limit: 2, devices: []);
      var listed = false;
      final int devicesGeneration = ++_devicesRefreshGeneration;
      isLoadingDevices = true;
      try {
        restoredDevices = await _authorized(_api.listDevices);
        check();
        listed = true;
      } on ApiFailure catch (error) {
        check();
        await _handleSessionFailure(error, operation);
        check();
        // Device metadata can be refreshed later; secure admission below is
        // still required before publishing a usable account.
        if (devicesGeneration == _devicesRefreshGeneration) {
          _setApiFailureNotice(error);
          _devicesFailure = notice;
        }
      } finally {
        if (operation.isCurrent &&
            devicesGeneration == _devicesRefreshGeneration) {
          isLoadingDevices = false;
        }
      }
      DeviceLocationMigration? migration;
      if (restoredDevice != null) {
        try {
          migration = await _sessionStore.readLocationMigration(
            userId: restoredProfile.userId,
            deviceId: restoredDevice,
          );
          check();
          if (migration != null && migration.deviceId != restoredDevice) {
            throw const CorruptLocationMigration();
          }
          // A ready POST may have been stored just before process death.
          // The device list just read can complete its final check even if
          // the selected protocol is no longer offered at the destination.
          if (migration != null &&
              migration.status == LocationMigrationStatus.ready &&
              devicesGeneration == _devicesRefreshGeneration &&
              _confirmsMigration(restoredDevices, migration)) {
            try {
              await _sessionWrite(operation, () {
                check();
                return _sessionStore.clearLocationMigration(
                  userId: restoredProfile.userId,
                  deviceId: restoredDevice,
                );
              });
              check();
              migration = null;
            } on NativeVpnException catch (error) {
              // Keep the record and its retry action without denying sign-in.
              check();
              notice = _nativeNotice(error.code);
            }
          }
        } on CorruptLocationMigration {
          check();
          await _sessionWrite(operation, () {
            check();
            return _sessionStore.clearLocationMigration(
              userId: restoredProfile.userId,
              deviceId: restoredDevice,
            );
          });
          check();
          migration = null;
        }
      }
      check();
      final onboardingStore = _sessionStore;
      final previouslyActivated =
          restoredProfile.isGuest &&
          onboardingStore is GuestOnboardingStore &&
          await _safe<bool>(
                (onboardingStore as GuestOnboardingStore)
                    .readGuestOnboardingCompleted(
                      userId: restoredProfile.userId,
                    ),
              ) ==
              true;
      check();
      // Publish one coherent account only after secure binding and all local
      // admission records have been read. The pending page keeps VPN controls.
      profile = restoredProfile;
      // Signed in again, whichever way: that expiry is over.
      if (_isShown(_expiryNotice)) notice = null;
      if (previouslyActivated) _guestHomeUserId = restoredProfile.userId;
      currentDeviceId = restoredDevice;
      _firstRegistration = firstLocation == null
          ? null
          : (at: firstLocation, generation: _locationSelectionGeneration);
      if (devicesGeneration == _devicesRefreshGeneration) {
        deviceList = restoredDevices;
        _deviceListKnown = listed;
        deviceListMayBeOutdated = !listed;
        if (listed) _devicesDoubtful = false;
      }
      mayNeedEmailVerification = restoredVerification;
      _pendingVerificationNeeded = null;
      if (restoredDevice != null) {
        _revocationOperation = _identityScope(restoredDevice);
        _revocationResult =
            revocation?.isComplete == true || revocation?.stale == true
            ? null
            : revocation;
      }
      final _MigrationContext context = _migrationScope();
      context.value = migration;
      _followRegisteredLocation();
      // Followed on its own only while no tunnel runs. A tunnel
      // running meanwhile (the quick tile, for one, replays its last proven
      // profile without reading the migration) is never stopped unasked:
      // the card and its resume button stay, and that explicit follow
      // ([resumeLocationMigration]) stops it. Once that tunnel no longer
      // runs, the follow starts by itself ([_followMigrationHeldByTunnel]).
      if (migration?.status.isPending == true &&
          !isConnecting &&
          !isIdentityBusy) {
        if (_noTunnelRunning) {
          unawaited(_followLocationMigration(context, refreshFirst: false));
        } else {
          _holdMigrationFollow(context);
        }
      }
      _noticeClockAhead(session);
      _tellDeviceRemoved();
      // Every account publication ends here: a catalogue missed before it
      // (offline start, failed reload) is loaded now, in the background.
      _reloadCatalogueIfMissing();
      unawaited(_refreshOpenVpnCertificate());
      _scheduleSessionUpgrade();
      published = true;
      return true;
    } on ApiFailure catch (error) {
      check();
      // The session refused, with the latest access it was given.
      final AuthSession refused = _session!;
      final bool unauthorized =
          error.statusCode == 401 || error.code == 'unauthorized';
      final bool registered =
          unauthorized &&
          expectedUserId == null &&
          identical(refused, _registeredSession);
      final bool? guestRecovery =
          !registered &&
              expectedUserId == null &&
              !_guestResuming &&
              unauthorized &&
              _guestStore != null
          ? await _readGuestAutoResume()
          : false;
      if (registered) {
        // A refused registered session never resumes the guest behind it. If
        // recovery cannot be revoked now, it stays pending with a notice.
        if (!await _confirmGuestOptOut(operation)) return false;
        check();
      } else if (guestRecovery == null) {
        // A transient read decides nothing: the session and its tunnel are
        // kept and the restoration stays pending with a retry (P5).
        check();
        notice = _nativeNotice('secure_storage_read_failed');
        return false;
      } else if (guestRecovery) {
        operation.check();
        // The cached token may have been revoked before its local expiry.
        // Release restoration ownership before reentering it with the same
        // durable guest credential and native device binding.
        _accountRestorationOwner = null;
        final _GuestRecovery recovery = await _resumeGuestSession(
          operation,
          previous: refused,
        );
        if (_guestRecoveryRefused(recovery, operation, refused)) {
          await _terminateSession(expired: true);
        }
        return recovery == _GuestRecovery.admitted;
      }
      await _handleSessionFailure(error, operation);
      check();
      _setApiFailureNotice(error);
      return false;
    } on NativeVpnException catch (error) {
      check();
      notice = _nativeNotice(error.code);
      return false;
    } finally {
      if (identical(_accountRestorationOwner, owner)) {
        _accountRestorationOwner = null;
        // Every admitted session (startup, sign-in, registration, Google,
        // guest) reads whether Stealth is offered, once it is signed in.
        if (published) {
          _refreshStealthInBackground();
          _prepareProfilesInBackground();
        }
        if (operation.isCurrent && notify) notifyListeners();
      }
    }
  }

  Future<DeviceLocationMigration?> _readLocationMigration(
    _MigrationContext context,
  ) async {
    context.check();
    final String? deviceId = context.deviceId;
    if (deviceId == null) return null;
    try {
      final DeviceLocationMigration? saved = await _sessionStore
          .readLocationMigration(userId: context.userId, deviceId: deviceId);
      context.check();
      if (saved != null && saved.deviceId != deviceId) {
        throw const CorruptLocationMigration();
      }
      return saved;
    } on CorruptLocationMigration {
      context.check();
      await _clearStoredMigration(context);
      context.check();
      return null;
    } catch (_) {
      context.check();
      rethrow;
    }
  }

  Future<void> _followLocationMigration(
    _MigrationContext context, {
    required bool refreshFirst,
  }) async {
    Object? owner;
    try {
      context.check();
      final DeviceLocationMigration? saved = context.value;
      if (saved == null || isConnecting || isIdentityBusy) return;
      // Asked for or started here, this follow replaces the one a running
      // tunnel held ([_followMigrationHeldByTunnel]).
      _heldMigrationFollow = null;
      owner = _beginConnectionWork();
      context.connectionOwner = owner;
      notice = null;
      notifyListeners();
      try {
        // A ready record only needs the device list. The migration endpoint
        // may have retired it already and no running tunnel needs to stop.
        final ready = saved.status == LocationMigrationStatus.ready;
        if (!ready) {
          // Removed from the account meanwhile, the device has no migration
          // left to follow, and its record would keep every selector locked.
          if (refreshFirst || (_deviceListKnown && currentDevice == null)) {
            final devices = await _refreshDevicesForConnection(
              migrationContext: context,
            );
            context.check();
            if (_deviceFromSnapshot(devices, saved.deviceId) == null) {
              await _abandonMigration(context);
            }
          }
          await _stopActiveTunnelBeforeChange();
          context.check();
        }
        final DeviceLocationMigration current = refreshFirst && !ready
            ? await _pollLocationMigration(context, saved)
            : saved;
        context.check();
        await _waitForLocationMigration(context, current);
        context.check();
      } on SessionOperationCancelled {
        rethrow;
      } on ApiFailure catch (error) {
        context.check();
        await _handleSessionFailure(error, context.session, owner: owner);
        context.check();
        _setApiFailureNotice(error);
        await _refreshAfterCapacityFailure(
          error,
          saved.targetLocationId,
          check: context.check,
        );
      } on _ControllerFailure catch (failure) {
        context.check();
        notice = _controllerFailureNotice(failure);
      } on NativeVpnException catch (error) {
        context.check();
        notice = _nativeNotice(error.code);
      } catch (_) {
        context.check();
        notice = _controllerFailureNotice(
          const _ControllerFailure('location_migration_verification_failed'),
        );
      }
    } on SessionOperationCancelled {
      // The replacing account/device owns the UI and further requests.
    } finally {
      if (owner != null &&
          context.isCurrent &&
          identical(owner, _connectionOwner)) {
        _releaseConnectionWork();
        context.connectionOwner = null;
        _syncTunnelMetricsTimer();
        // Without a migration left, the device it followed may be gone.
        if (context.value == null) _tellDeviceRemoved();
        notifyListeners();
      }
    }
  }

  /// Holds the follow of [context]'s pending migration while a tunnel runs
  /// ([_followMigrationHeldByTunnel]).
  void _holdMigrationFollow(_MigrationContext context) {
    final DeviceLocationMigration? migration = context.value;
    if (migration == null) return;
    _heldMigrationFollow = (
      context: context,
      migrationId: migration.migrationId,
    );
  }

  /// The follow of a pending migration that the account's restoration or a
  /// guest renewal held while a tunnel ran (B1) starts by itself, once, as
  /// soon as no tunnel of this app runs ([_noTunnelRunning], as for that
  /// hold): that tunnel failed (the quick tile's attempt the app was opened
  /// during, for one), or a stop or a cancellation ended it. Left alone, the
  /// migration kept the main button inert. Work under way (a connection, an
  /// identity change, a stop) keeps it held until the next tunnel state or
  /// the end of a stop. It is dropped once its account, device or session
  /// changed, or its migration is no longer the one held, still pending; a
  /// follow asked for ([resumeLocationMigration]) replaces it. A running
  /// tunnel is still never stopped unasked.
  void _followMigrationHeldByTunnel() {
    final held = _heldMigrationFollow;
    if (held == null) return;
    final _MigrationContext context = held.context;
    final DeviceLocationMigration? migration = context.value;
    if (!context.isCurrent ||
        migration == null ||
        migration.migrationId != held.migrationId ||
        !migration.status.isPending) {
      _heldMigrationFollow = null;
      return;
    }
    if (!_noTunnelRunning ||
        isStartingLocationMigration ||
        isConnecting ||
        isChangingLocation ||
        isIdentityBusy ||
        isDisconnecting) {
      return;
    }
    _heldMigrationFollow = null;
    unawaited(_followLocationMigration(context, refreshFirst: true));
  }

  Future<_LocationPreparation> _prepareLocationForConnection({
    required UserProfile activeProfile,
    required _SessionIdentity session,
    required Location location,
    required VpnProtocol protocol,
    required IpActivationAttempt networkAttempt,
  }) => ConnectionTiming.measure('prepare.location', () async {
    final _MigrationContext context = _migrationScope();
    context.check();
    if (context.userId != activeProfile.userId ||
        !identical(context.identity, session)) {
      throw const SessionOperationCancelled();
    }
    context.connectionOwner = _connectionOwner;
    try {
      final DeviceList snapshot = await _refreshDevicesForConnection(
        migrationContext: context,
      );
      context.check();
      if (context.deviceId == null) {
        final pending = _firstRegistrationLocation;
        if (pending != null && pending.id != location.id) {
          throw _RegisteredElsewhere(pending);
        }
        return const _LocationPreparation.ready();
      }
      VpnDevice? device = _deviceFromSnapshot(snapshot, context.deviceId);
      if (context.value == null) {
        final Location? registered = _registeredElsewhere(device, location);
        if (registered != null) throw _RegisteredElsewhere(registered);
      }
      if (device != null &&
          _hasAmnezia(device) &&
          device.location?.id != location.id &&
          _api is AmneziaApiRepository &&
          _tunnel is AmneziaNativeGateway) {
        // The device moves: its AmneziaWG profile, which the API keeps at
        // its node, is released first, without asking the user for it.
        if (!await _releaseAmneziaForMove(
          context,
          activeProfile,
          device,
          networkAttempt,
        )) {
          return const _LocationPreparation.ready();
        }
        final DeviceList released = await _refreshDevicesForConnection(
          migrationContext: context,
        );
        context.check();
        device = _deviceFromSnapshot(released, context.deviceId);
      }
      final amneziaDevice = _hasAmnezia(device) ? device : null;
      final String? deviceWithoutOpenVpn = _deviceWithoutOpenVpn(device);
      DeviceLocationMigration? saved =
          context.value ?? await _readLocationMigration(context);
      context.check();
      context.value = saved;
      if (saved != null && device == null) {
        // The migration left with its device, which is registered again.
        await _clearStoredMigration(context);
        saved = null;
      }
      if (saved != null) {
        _validateMigration(context, saved);
        if (saved.targetLocationId != location.id &&
            saved.status != LocationMigrationStatus.ready) {
          throw _ControllerFailure(
            'location_migration_pending',
            arguments: <String, Object?>{'target': _migrationTargetLabel()},
          );
        }
        if (saved.targetLocationId == location.id) {
          await _stopActiveTunnelBeforeChange();
          context.check();
          final DeviceLocationMigration current =
              saved.status == LocationMigrationStatus.blocked
              ? await _pollLocationMigration(context, saved)
              : saved;
          context.check();
          final bool ready = await _waitForLocationMigration(context, current);
          context.check();
          return _LocationPreparation(
            ready: ready,
            migrated: ready,
            context: ready ? context : null,
            amneziaDevice: amneziaDevice,
            deviceWithoutOpenVpn: deviceWithoutOpenVpn,
          );
        }
      }
      if (device == null ||
          device.location == null ||
          device.location!.id == location.id) {
        return _LocationPreparation.ready(
          // Existing profiles are attached idempotently by device ID. This
          // includes a WG-only device when resuming an incomplete prefetch.
          amneziaDevice:
              _preparedGateway != null &&
                  _api is AmneziaApiRepository &&
                  device?.location?.id == location.id
              ? device
              : amneziaDevice,
          missingDevice: device == null,
          deviceWithoutOpenVpn: deviceWithoutOpenVpn,
        );
      }
      // WireGuard keeps its direct device registration contract.
      if (protocol == VpnProtocol.wireGuard) {
        return const _LocationPreparation.ready();
      }
      // The other protocols can use it too: the API moves a device at once
      // when its WireGuard key is registered elsewhere, without waiting for
      // the node it leaves, unless an OpenVPN profile holds it there.
      final String sourceLocationId = device.location!.id;
      final bool canRegister =
          _activeWireGuard(device) && location.supports(VpnProtocol.wireGuard);
      final VpnProfile? openVpn = _activeOpenVpn(device);
      Future<_LocationPreparation> register() async {
        await _stopActiveTunnelBeforeChange();
        context.check();
        if (openVpn != null) {
          await _releaseOpenVpnForWireGuard(
            activeProfile: activeProfile,
            networkAttempt: networkAttempt,
            migrationContext: context,
          );
        }
        if (context.value != null) await _clearStoredMigration(context);
        context.check();
        return _LocationPreparation.ready(
          registersFirst: true,
          deviceWithoutOpenVpn: deviceWithoutOpenVpn,
        );
      }

      if (canRegister &&
          (openVpn == null
              ? protocol == VpnProtocol.amneziaWg
              : _expiresBeforeMoveEnds(openVpn))) {
        return await register();
      }
      final bool ready;
      try {
        ready = await _migrateCurrentDeviceTo(
          context,
          location,
          saved,
          networkAttempt,
        );
      } on ApiFailure catch (error) {
        context.check();
        // Refused, with nothing recorded, because the node the device leaves
        // must confirm the move, and it left the catalogue: it may never
        // answer. Still offered, it only has to catch up.
        if (!canRegister ||
            error.code != 'target_unavailable' ||
            context.value != null ||
            locations.any((item) => item.id == sourceLocationId)) {
          rethrow;
        }
        return await register();
      }
      context.check();
      return _LocationPreparation(
        ready: ready,
        migrated: ready,
        context: ready ? context : null,
        deviceWithoutOpenVpn: deviceWithoutOpenVpn,
      );
    } catch (_) {
      context.check();
      rethrow;
    } finally {
      if (context.isCurrent) context.connectionOwner = null;
    }
  });

  Future<DeviceList> _refreshDevicesForConnection({
    _MigrationContext? migrationContext,
  }) async {
    final SessionOperation operation = _sessionOperation;
    operation.check();
    migrationContext?.check();
    final int generation = ++_devicesRefreshGeneration;
    isLoadingDevices = true;
    notifyListeners();
    try {
      final DeviceList received = await _authorized(_api.listDevices);
      operation.check();
      migrationContext?.check();
      if (generation == _devicesRefreshGeneration) {
        deviceList = received;
        _deviceListKnown = true;
        _devicesDoubtful = false;
        deviceListMayBeOutdated = false;
        if (_isShown(_devicesFailure)) notice = null;
      }
      // Connection admission uses its own checked snapshot; a newer UI refresh
      // may own publication without changing this operation's input mid-flight.
      return received;
    } on ApiFailure {
      if (!_disposed &&
          operation.isCurrent &&
          generation == _devicesRefreshGeneration) {
        deviceListMayBeOutdated = true;
      }
      rethrow;
    } finally {
      if (!_disposed &&
          operation.isCurrent &&
          generation == _devicesRefreshGeneration) {
        isLoadingDevices = false;
        notifyListeners();
      }
    }
  }

  VpnProfile? _activeOpenVpn(VpnDevice? device) {
    for (final profile in device?.profiles ?? const <VpnProfile>[]) {
      if (profile.protocol == VpnProtocol.openVpn &&
          profile.status == 'active') {
        return profile;
      }
    }
    return null;
  }

  /// The id of [device] when the list just read shows it without any OpenVPN
  /// profile.
  String? _deviceWithoutOpenVpn(VpnDevice? device) =>
      device != null &&
          device.profiles.isNotEmpty &&
          !device.profiles.any(
            (profile) => profile.protocol == VpnProtocol.openVpn,
          )
      ? device.deviceId
      : null;

  /// The API refuses to move a device whose OpenVPN certificate has less than
  /// five minutes left. It checks once more when the old node lets the device
  /// go: the move would then stay blocked for good. As much is added for the
  /// time the move takes.
  static const Duration _moveCertificateMargin = Duration(minutes: 10);

  bool _expiresBeforeMoveEnds(VpnProfile openVpn) {
    final DateTime? expiresAt = openVpn.expiresAt;
    if (expiresAt == null) return false;
    final DateTime now = _session?.serverNow ?? DateTime.now();
    return !expiresAt.isAfter(now.add(_moveCertificateMargin));
  }

  VpnDevice? _deviceFromSnapshot(DeviceList snapshot, String? deviceId) =>
      snapshot.devices.cast<VpnDevice?>().firstWhere(
        (device) => device?.deviceId == deviceId,
        orElse: () => null,
      );

  bool _confirmsMigration(
    DeviceList snapshot,
    DeviceLocationMigration record,
  ) =>
      _deviceFromSnapshot(snapshot, record.deviceId)?.location?.id ==
      record.targetLocationId;

  /// The catalogue, target or requested connection can change during an
  /// access rotation or while the transport opens its socket. Check on each
  /// send and again before HTTP writes the first byte of this mutation.
  Future<T> _authorizedLocationMutation<T>(
    Future<T> Function(String) send, {
    required void Function() check,
  }) {
    void beforeWrite() {
      check();
      _checkP2pChoice();
    }

    return _authorized(
      (token) => ApiRequestDeadline.guarded(
        () => send(token),
        beforeWrite: beforeWrite,
      ),
      check: beforeWrite,
    );
  }

  Future<bool> _migrateCurrentDeviceTo(
    _MigrationContext context,
    Location location,
    DeviceLocationMigration? saved,
    IpActivationAttempt networkAttempt,
  ) async {
    context.check();
    final String? deviceId = context.deviceId;
    if (deviceId == null) return true;
    await _stopActiveTunnelBeforeChange();
    context.check();
    if (saved != null && saved.targetLocationId != location.id) {
      if (saved.status != LocationMigrationStatus.ready) {
        throw _ControllerFailure(
          'location_migration_pending',
          arguments: <String, Object?>{'target': _migrationTargetLabel()},
        );
      }
      await _clearStoredMigration(context);
      context.check();
    }
    final DeviceLocationMigration migration;
    bool recordStored = false;
    if (saved != null && saved.targetLocationId == location.id) {
      migration = saved;
    } else {
      // The POST can be accepted after the local connection is cancelled.
      // Keep its account/device ownership separate from the continuation.
      _migrationStartRequest = context;
      notifyListeners();
      try {
        // The API answers a repeated request with the move it already began.
        migration = await _changingDevice(
          () => _resendLostAnswer(
            () => _authorizedLocationMutation(
              (access) => _api.startLocationMigration(
                token: access,
                deviceId: deviceId,
                locationId: location.id,
              ),
              check: () {
                context.check();
                networkAttempt.check();
              },
            ),
            wait: context.wait,
            check: context.check,
          ),
        );
        await _retainAcceptedMigration(context, migration, location.id);
        recordStored = true;
      } finally {
        if (identical(_migrationStartRequest, context)) {
          _migrationStartRequest = null;
          notifyListeners();
        }
      }
    }
    context.check();
    _validateMigration(context, migration, targetLocationId: location.id);
    return _waitForLocationMigration(
      context,
      migration,
      recordStored: recordStored,
    );
  }

  /// Executes the documented WireGuard transition for a logical device whose
  /// OpenVPN profile locks its location: registering its WireGuard key at the
  /// new location can then move it. Server revocation is completed first;
  /// only then is the matching local OpenVPN identity removed. The WireGuard
  /// key, logical device id and account session are deliberately untouched.
  Future<void> _releaseOpenVpnForWireGuard({
    required UserProfile activeProfile,
    required IpActivationAttempt networkAttempt,
    _MigrationContext? migrationContext,
  }) async {
    final SessionOperation operation = _sessionOperation;
    void check() {
      operation.check();
      networkAttempt.check();
      migrationContext?.check();
      _checkP2pChoice();
    }

    check();
    final String? deviceId = currentDeviceId;
    if (deviceId == null) {
      throw const _ControllerFailure('invalid_device');
    }
    // The device binding outlives a cancelled move but never a replacement
    // device, even if an old device ID is selected again in the meantime.
    final target = _identityScope(deviceId);
    // Record the exact identity before sending DELETE. The server may finish
    // the release even when this move is cancelled or the app is closed.
    final releaseId = await _tunnel.markOpenVpnRelease(
      accountId: activeProfile.userId,
      deviceId: deviceId,
    );
    check();
    // The release is idempotent. Sent again when its answer is lost: the API
    // may have revoked the certificate, whose key must then be erased here.
    await _resendLostAnswer(
      () => _authorizedLocationMutation(
        (access) => _api.revokeOpenVpnProfile(token: access, deviceId: deviceId),
        check: check,
      ),
      wait: migrationContext?.wait ?? operation.wait,
      check: check,
    );
    // A cancelled move must still retire the released key. Native code
    // checks the binding and both generations before stopping any tunnel.
    target.check();
    await _tunnel.clearReleasedOpenVpnIdentity(
      accountId: activeProfile.userId,
      deviceId: deviceId,
      releaseId: releaseId,
    );
    check();
  }

  void _validateMigration(
    _MigrationContext context,
    DeviceLocationMigration value, {
    DeviceLocationMigration? expected,
    String? targetLocationId,
    bool checkContinuation = true,
  }) {
    if (checkContinuation) {
      context.check();
    } else {
      context.checkAccount();
    }
    if (context.deviceId == null ||
        value.deviceId != context.deviceId ||
        (targetLocationId != null &&
            value.targetLocationId != targetLocationId) ||
        (expected != null &&
            (value.migrationId != expected.migrationId ||
                value.targetLocationId != expected.targetLocationId ||
                value.sourceLocationId != expected.sourceLocationId))) {
      throw const _ControllerFailure('location_migration_conflict');
    }
  }

  Future<void> _retainAcceptedMigration(
    _MigrationContext context,
    DeviceLocationMigration migration,
    String targetLocationId,
  ) async {
    _validateMigration(
      context,
      migration,
      targetLocationId: targetLocationId,
      checkContinuation: false,
    );
    // Publish before writing so a storage failure still leaves a resumable
    // record in this session. Rebinding never revives the cancelled owner.
    final record = context.isCurrent ? context : _migrationScope();
    record.value = migration;
    notifyListeners();
    await _sessionWrite(context.session, () {
      context.checkAccount();
      return _sessionStore.writeLocationMigration(
        userId: context.userId,
        migration: migration,
      );
    });
    context.checkAccount();
  }

  Future<DeviceLocationMigration> _pollLocationMigration(
    _MigrationContext context,
    DeviceLocationMigration previous,
  ) async {
    _validateMigration(context, previous);
    final DeviceLocationMigration received;
    try {
      received = await _authorized(
        (access) => _api.getLocationMigration(
          token: access,
          deviceId: previous.deviceId,
          migrationId: previous.migrationId,
        ),
      );
    } on ApiFailure catch (error) {
      context.check();
      if (error.statusCode != 404 && error.statusCode != 410) rethrow;
      // The API no longer knows this migration: completed and retired, or
      // forgotten with or without its device. The device list decides.
      final DeviceList snapshot = await _refreshDevicesForConnection(
        migrationContext: context,
      );
      context.check();
      if (!_confirmsMigration(snapshot, previous)) {
        await _abandonMigration(context);
      }
      return DeviceLocationMigration(
        migrationId: previous.migrationId,
        deviceId: previous.deviceId,
        sourceLocationId: previous.sourceLocationId,
        targetLocationId: previous.targetLocationId,
        status: LocationMigrationStatus.ready,
      );
    }
    context.check();
    _validateMigration(context, received, expected: previous);
    return received;
  }

  /// The device list just read shows a migration that cannot complete. Its
  /// record goes, so that both selectors and the next connection are free.
  Future<Never> _abandonMigration(_MigrationContext context) async {
    await _clearStoredMigration(context);
    throw const _ControllerFailure('location_migration_conflict');
  }

  Future<void> _clearStoredMigration(_MigrationContext context) async {
    context.check();
    final String? deviceId = context.deviceId;
    if (deviceId == null) return;
    try {
      await _sessionWrite(context.session, () {
        context.check();
        return _sessionStore.clearLocationMigration(
          userId: context.userId,
          deviceId: deviceId,
        );
      });
    } catch (_) {
      context.check();
      rethrow;
    }
    context.check();
    context.value = null;
  }

  /// Reads the progress of a change whose tunnel is already stopped, while
  /// the server goes on with it: a lost answer, a 429 or a 5xx does not end
  /// it. The read is sent again after the delay the server names, or two
  /// seconds. A fourth failure in a row, or a longer delay, is thrown.
  Future<T> _readThroughFailures<T>(
    Future<T> Function() read, {
    required Future<void> Function(Future<void> pending) wait,
    required void Function() check,
  }) async {
    for (var failures = 1; ; failures++) {
      try {
        return await read();
      } on ApiFailure catch (error) {
        check();
        final int seconds = error.retryAfterSeconds ?? 2;
        if (failures > 3 || seconds > 30 || !_isTransientFailure(error)) {
          rethrow;
        }
        await wait(_migrationDelay(Duration(seconds: seconds)));
        check();
      }
    }
  }

  /// [recordStored]: [migration] was just written successfully (the accepted
  /// POST), so its first pending cycle need not write it again.
  Future<bool> _waitForLocationMigration(
    _MigrationContext context,
    DeviceLocationMigration migration, {
    bool recordStored = false,
  }) => ConnectionTiming.measure('migration.total', () async {
    _validateMigration(context, migration);
    DeviceLocationMigration current = migration;
    // The record this loop knows to be stored. A poll that repeats it is not
    // written again: each write is an encrypted record and a full-file commit.
    Map<String, Object?>? written = recordStored
        ? migration.toStorageJson()
        : null;
    int unhintedWaits = 0;
    for (int attempt = 0; ; attempt++) {
      context.check();
      if (current.status == LocationMigrationStatus.activating ||
          current.status == LocationMigrationStatus.ready) {
        _noteLocationChangeActivation();
      }
      if (current.status == LocationMigrationStatus.blocked) {
        await _storeLocationMigration(context, current);
        context.check();
        notice = _controllerNotice('location_migration_blocked');
        notifyListeners();
        return false;
      }
      if (current.status == LocationMigrationStatus.ready) {
        final DeviceList snapshot = await _readThroughFailures(
          () => _refreshDevicesForConnection(migrationContext: context),
          wait: context.wait,
          check: context.check,
        );
        context.check();
        if (_deviceFromSnapshot(snapshot, current.deviceId) == null) {
          await _abandonMigration(context);
        }
        if (!_confirmsMigration(snapshot, current)) {
          throw const _ControllerFailure(
            'location_migration_verification_failed',
          );
        }
        // A follow can finish without a new registration. The old
        // location no longer describes the device's WireGuard endpoint.
        if (_stealth?.target?.locationId != current.targetLocationId) {
          _stealth?.target = null;
        }
        await _clearStoredMigration(context);
        context.check();
        notifyListeners();
        return true;
      }
      if (attempt >= _migrationMaxPollAttempts) break;
      final Map<String, Object?> record = current.toStorageJson();
      if (written != null && mapEquals(written, record)) {
        _validateMigration(context, current);
        context.value = current;
      } else {
        await _storeLocationMigration(context, current);
        written = record;
      }
      context.check();
      notifyListeners();
      // A server hint is always honoured. Without one, check again after
      // 0.5 s and 1 s before settling on 2 s, so a migration that finishes
      // quickly does not hold the change for whole periods.
      final int? hint = current.retryAfterSeconds;
      final Duration wait = hint != null
          ? Duration(seconds: hint)
          : switch (unhintedWaits++) {
              0 => const Duration(milliseconds: 500),
              1 => const Duration(seconds: 1),
              _ => const Duration(seconds: 2),
            };
      await ConnectionTiming.measure(
        'migration.retry_wait',
        () => context.wait(_migrationDelay(wait)),
      );
      context.check();
      current = await _readThroughFailures(
        () => _pollLocationMigration(context, current),
        wait: context.wait,
        check: context.check,
      );
      context.check();
    }
    await _storeLocationMigration(context, current);
    context.check();
    notice = _controllerNotice(
      'location_migration_slow',
      arguments: <String, Object?>{
        'target': _migrationTargetLabel(current.targetLocationId),
      },
    );
    notifyListeners();
    return false;
  });

  Future<void> _storeLocationMigration(
    _MigrationContext context,
    DeviceLocationMigration migration,
  ) async {
    _validateMigration(context, migration);
    await _sessionWrite(context.session, () {
      _validateMigration(context, migration);
      return _sessionStore.writeLocationMigration(
        userId: context.userId,
        migration: migration,
      );
    });
    context.check();
    context.value = migration;
  }

  Future<void> _connectWireGuard(
    UserProfile activeProfile,
    Location location, {
    required IpActivationAttempt networkAttempt,
    required VpnDevice? amneziaDevice,
    String? expectedDeviceId,
    _MigrationContext? migrationContext,
  }) => ConnectionTiming.measure('wireguard.prepare_connect', () async {
    final SessionOperation operation = _sessionOperation;
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    final String publicKey = await _tunnel.getOrCreateWireGuardPublicKey(
      accountId: activeProfile.userId,
    );
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    final registration = await _wireGuardConfiguration(
      networkAttempt,
      amneziaDevice,
      publicKey,
      location,
    );
    final configuration = registration.configuration;
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    if (expectedDeviceId != null &&
        configuration.deviceId != expectedDeviceId) {
      throw const _ControllerFailure('location_migration_device_changed');
    }
    final _StealthTarget target = await _rememberDevice(
      activeProfile.userId,
      configuration,
      location,
      publicKey: registration.publicKey,
      networkAttempt: networkAttempt,
      migrationContext: migrationContext,
    );
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    await _settleVerificationReminder(
      operation,
      activeProfile.userId,
      migrationContext: migrationContext,
      networkAttempt: networkAttempt,
    );
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    networkAttempt.check();
    _showIpv4Fallback(
      networkAttempt,
      dualStack: configuration.network.dualStack,
    );
    void check() {
      operation.check();
      networkAttempt.check();
      migrationContext?.check();
    }

    // A fresh device or a completed move supersedes old prepared profiles.
    // Finish the secondary preparations here too, before native routing.
    final prepared = _preparedGateway;
    if (prepared != null) {
      _prepareProfilesInBackground(afterRegistration: true);
      await _joinProfilePreparation(networkAttempt, location);
      check();
      if (protocolPreference == ProtocolPreference.stealth) {
        await _stealthTransport(target: target, check: check);
        check();
      }
      _checkP2pChoice();
      await prepared.connectPreparedProfile(
        accountId: activeProfile.userId,
        deviceId: target.deviceId,
        locationId: location.id,
        preference: protocolPreference,
      );
      check();
      return;
    }
    final transport = await _stealthTransport(target: target, check: check);
    check();
    _checkP2pChoice();
    if (transport == null) {
      await _tunnel.connectWireGuard(
        accountId: activeProfile.userId,
        configuration: configuration,
        location: location,
      );
    } else {
      // A refusal of native code (stealth_entries_unavailable included)
      // ends the attempt: nothing is started in its place.
      await _stealthGateway!.connectWireGuardTransport(
        accountId: activeProfile.userId,
        configuration: configuration,
        location: location,
        transport: transport,
      );
    }
    check();
  });

  Future<void> _connectOpenVpn(
    UserProfile activeProfile,
    Location location, {
    required IpActivationAttempt networkAttempt,
    required VpnDevice? amneziaDevice,
    String? expectedDeviceId,
    _MigrationContext? migrationContext,
    bool preserveExistingCertificate = false,
    String? deviceWithoutOpenVpn,
  }) => ConnectionTiming.measure('openvpn.prepare_connect', () async {
    final SessionOperation operation = _sessionOperation;
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    final String deviceId = await _ensureLogicalDevice(
      activeProfile: activeProfile,
      location: location,
      networkAttempt: networkAttempt,
      amneziaDevice: amneziaDevice,
      expectedDeviceId: expectedDeviceId,
      migrationContext: migrationContext,
    );
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    final context = _identityScope(
      deviceId,
      migrationContext: migrationContext,
    );
    try {
      final OpenVpnCertificateStatus certificateStatus = await _tunnel
          .getOpenVpnCertificateStatus(
            accountId: activeProfile.userId,
            deviceId: deviceId,
          );
      operation.check();
      networkAttempt.check();
      migrationContext?.check();
      context.check();
      networkAttempt.check();
      if (certificateStatus.retryAfterSeconds case final int wait) {
        throw _openVpnRequestsHeld(wait);
      }
      bool renews = certificateStatus.requiresRenewal;
      if (deviceId == deviceWithoutOpenVpn &&
          (certificateStatus.pendingRelease != null ||
              renews ||
              certificateStatus.phase != OpenVpnCertificatePhase.missing)) {
        // A DELETE with no reply can also have revoked a CSR whose first
        // certificate never arrived. Without a release marker such a CSR
        // must be replayed. Older installs may hold an unmarked certificate.
        final releaseId =
            certificateStatus.pendingRelease ??
            await _tunnel.markOpenVpnRelease(
              accountId: activeProfile.userId,
              deviceId: deviceId,
            );
        context.check();
        networkAttempt.check();
        await _tunnel.clearReleasedOpenVpnIdentity(
          accountId: activeProfile.userId,
          deviceId: deviceId,
          releaseId: releaseId,
        );
        operation.check();
        networkAttempt.check();
        migrationContext?.check();
        context.check();
        renews = false;
      }
      final String csr = await _tunnel.getOrCreateOpenVpnCsr(
        accountId: activeProfile.userId,
        deviceId: deviceId,
        renewal: renews,
      );
      operation.check();
      networkAttempt.check();
      migrationContext?.check();
      context.check();
      final (:activation, :renewal) = await _requestOpenVpnActivation(
        context: context,
        accountId: activeProfile.userId,
        deviceId: deviceId,
        csr: csr,
        renewal: renews,
        networkAttempt: networkAttempt,
      );
      operation.check();
      networkAttempt.check();
      migrationContext?.check();
      context.check();
      networkAttempt.check();
      if (currentDevice case final VpnDevice device) {
        // A location that leaves the catalogue is kept with the profiles this
        // device is known to have there, this one included.
        _updateProfiles(deviceId, device.location, <VpnProfile>[
          for (final VpnProfile item in device.profiles)
            if (item.protocol != VpnProtocol.openVpn) item,
          VpnProfile(
            protocol: VpnProtocol.openVpn,
            status: 'active',
            expiresAt: activation.notAfter,
          ),
        ]);
      }
      _showIpv4Fallback(
        networkAttempt,
        dualStack: activation.network.dualStack,
      );
      await _settleVerificationReminder(
        operation,
        activeProfile.userId,
        migrationContext: migrationContext,
        identityContext: context,
        networkAttempt: networkAttempt,
      );
      operation.check();
      networkAttempt.check();
      migrationContext?.check();
      context.check();
      networkAttempt.check();
      _checkP2pChoice();
      await _tunnel.connectOpenVpn(
        accountId: activeProfile.userId,
        activation: activation,
        location: location,
        preserveExistingCertificate: preserveExistingCertificate,
        renewal: renewal,
      );
      operation.check();
      networkAttempt.check();
      migrationContext?.check();
      context.check();
    } catch (_) {
      context.check();
      rethrow;
    }
  });

  Future<String> _ensureLogicalDevice({
    required UserProfile activeProfile,
    required Location location,
    required IpActivationAttempt networkAttempt,
    required VpnDevice? amneziaDevice,
    String? expectedDeviceId,
    _MigrationContext? migrationContext,
  }) => ConnectionTiming.measure('device.ensure', () async {
    final SessionOperation operation = _sessionOperation;
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    final String publicKey = await _tunnel.getOrCreateWireGuardPublicKey(
      accountId: activeProfile.userId,
    );
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    final registration = await _wireGuardConfiguration(
      networkAttempt,
      amneziaDevice,
      publicKey,
      location,
    );
    final configuration = registration.configuration;
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    if (expectedDeviceId != null &&
        configuration.deviceId != expectedDeviceId) {
      throw const _ControllerFailure('location_migration_device_changed');
    }
    await _rememberDevice(
      activeProfile.userId,
      configuration,
      location,
      publicKey: registration.publicKey,
      networkAttempt: networkAttempt,
      migrationContext: migrationContext,
    );
    operation.check();
    networkAttempt.check();
    migrationContext?.check();
    return configuration.deviceId;
  });

  Future<_StealthTarget> _rememberDevice(
    String userId,
    DeviceConfiguration configuration,
    Location location, {
    required String publicKey,
    required IpActivationAttempt networkAttempt,
    _MigrationContext? migrationContext,
    String? amneziaKey,
  }) async {
    final SessionOperation operation = _sessionOperation;
    operation.check();
    migrationContext?.check();
    networkAttempt.check();
    _devicesDoubtful = false;
    _guestRefusal = null;
    // Both protocols register the logical device. A new endpoint
    // supersedes any previous target, including for requests in flight.
    final _StealthTarget target = (
      accountId: userId,
      deviceId: configuration.deviceId,
      locationId: location.id,
      destination: configuration.endpoint,
    );
    _stealthStateForSession()?.target = target;
    if (target.deviceId != currentDeviceId) {
      // A list asked for before this device existed does not say it is gone.
      _devicesRefreshGeneration++;
      isLoadingDevices = false;
    }
    currentDeviceId = target.deviceId;
    networkAttempt.deviceId = currentDeviceId;
    networkAttempt.deviceEpoch = _deviceEpoch;
    await _sessionWrite(operation, () {
      networkAttempt.check();
      return _writeCurrentDevice(userId, target.deviceId, amneziaKey);
    }, migrationContext: migrationContext);
    operation.check();
    migrationContext?.check();
    networkAttempt.check();
    final gateway = _preparedGateway;
    if (gateway != null && location.supports(VpnProtocol.wireGuard)) {
      _deviceRemovedIn = null;
      final profiles = currentDevice?.profiles ?? const <VpnProfile>[];
      _updateProfiles(target.deviceId, location, [
        for (final item in profiles)
          if (item.protocol != VpnProtocol.wireGuard) item,
        const VpnProfile(protocol: VpnProtocol.wireGuard, status: 'active'),
      ]);
      await _sessionWrite(
        operation,
        () => gateway.cacheWireGuardProfile(
          accountId: userId,
          configuration: configuration,
          location: location,
          publicKey: publicKey,
        ),
        migrationContext: migrationContext,
        networkAttempt: networkAttempt,
      );
      networkAttempt.check();
      migrationContext?.check();
    }
    return target;
  }

  /// An unconfirmed iOS stop can retain any engine. OpenVPN also requires
  /// an explicit stop before creating another CSR after an error (A09-01).
  bool get _tunnelAlreadyStopped {
    final VpnRuntimePhase current = tunnelState.phase;
    return current == VpnRuntimePhase.idle ||
        (current == VpnRuntimePhase.error &&
            !needsStopConfirmation &&
            tunnelState.protocol != VpnProtocol.openVpn);
  }

  /// No tunnel of this app runs: [_tunnelAlreadyStopped], or an OpenVPN error
  /// native code published once it had released its engine
  /// ([VpnRuntimeState.noTunnelLeft]), even beside a VPN host it keeps
  /// without a tunnel ([VpnRuntimeState.hostWithoutTunnel]: on Android 10+
  /// after a failed connection, a tile's for one; on any version after a
  /// permanent VPN restore that failed for good). That host carries no
  /// traffic: counted as a tunnel, it left a pending migration unfollowed
  /// behind an inert main button (VM campaign of 11/12/2026). The error's
  /// stop (A09-01) cuts nothing and keeps that host under idle, which offers
  /// no stop of it; after such a restore, it also ends the resume record,
  /// already blocked. Known limit, as in 1.1.0 and as
  /// [resumeLocationMigration] does.
  bool get _noTunnelRunning =>
      _tunnelAlreadyStopped ||
      (tunnelState.phase == VpnRuntimePhase.error && tunnelState.noTunnelLeft);

  void _dropTunnelConnections() {
    if (_api is ApiConnectionReuse) {
      (_api as ApiConnectionReuse).dropIdleConnections();
    }
  }

  // iOS may keep reporting a connected tunnel across a suspension in which
  // the user replaced it. A new native start time also marks a route change.
  void _dropConnectionsOnTunnelEntry(VpnRuntimeState next) {
    if (next.phase != VpnRuntimePhase.connected) return;
    if (tunnelState.phase != VpnRuntimePhase.connected ||
        tunnelState.connectedAt != next.connectedAt ||
        tunnelState.protocol != next.protocol ||
        tunnelState.transport != next.transport ||
        tunnelState.locationId != next.locationId) {
      _tunnelRun++;
      if (PlatformFeatures.isIos) _dropTunnelConnections();
    }
  }

  Future<void> _stopActiveTunnelBeforeChange() =>
      ConnectionTiming.measure('tunnel.stop_previous', () async {
        final SessionOperation operation = _sessionOperation;
        operation.check();
        if (_tunnelAlreadyStopped) return;
        await disconnect(cancelPendingConnection: false);
        operation.check();
        if (tunnelState.phase != VpnRuntimePhase.idle) {
          throw const _ControllerFailure('tunnel_stop_failed');
        }
      });

  void _onTunnelState(VpnRuntimeState state) {
    if (_disposed) return;
    _tunnelStateRevision++;
    final VpnRuntimeState? attemptBase = _attemptBaseState;
    if (attemptBase != null && !_sameRuntimeStep(attemptBase, state)) {
      _attemptStateMoved = true;
    }
    if (state.phase == VpnRuntimePhase.preparing ||
        (state.phase == VpnRuntimePhase.connecting && !state.isReconnecting)) {
      _attemptStarted = true;
    }
    _recordDiagnosticState(state);
    final cleanup = state.openVpnRevocation;
    if (cleanup != null &&
        cleanup.accountId == profile?.userId &&
        cleanup.deviceId == currentDeviceId &&
        !_completedRevocations.contains(_revocationKey(cleanup))) {
      if (cleanup.isComplete || cleanup.stale) {
        _completedRevocations.add(_revocationKey(cleanup));
        _revocationResult = null;
      } else {
        _revocationOperation = _identityScope(cleanup.deviceId);
        _revocationResult = cleanup;
      }
    }
    final SessionTerminationResult? ending = state.sessionTermination;
    // Only an end still in progress carries its cause. A completed expiry
    // must not turn a later voluntary logout into an expiry. During its own
    // end, Dart already knows the causes it asked for: an older bridge that
    // publishes its legacy flag cannot turn an abandoned end into an expiry.
    if (ending != null && !ending.isComplete) {
      if (_terminationTask == null) {
        _sessionExpired = _sessionExpired || ending.sessionExpired;
      }
      sessionTermination = ending;
    } else if (ending != null &&
        _terminationTask == null &&
        _session == null &&
        sessionTermination?.inProgress == true) {
      // No request of this controller waits for the end shown in progress:
      // a previous engine asked for it, its cause joined once the end before
      // it was settled, or its answer timed out before native code reported
      // it in progress. This state is what reports it complete.
      _applySessionTermination(ending);
    }
    if (sessionTermination != null) {
      notifyListeners();
      return;
    }
    // A post-handshake stall may exhaust the final stealth candidate
    // after the start Future already completed. While a start is in flight,
    // its exception owns this refresh. Ignore repeated error snapshots.
    final exhausted =
        !isConnecting &&
        state.phase == VpnRuntimePhase.error &&
        state.messageCode == 'stealth_handshake_timeout' &&
        (tunnelState.phase != VpnRuntimePhase.error ||
            tunnelState.messageCode != state.messageCode);
    final bool countersOnly = _differsOnlyInCounters(tunnelState, state);
    final bool proven =
        state.phase == VpnRuntimePhase.connected &&
        tunnelState.phase != VpnRuntimePhase.connected;
    // A launcher query made before this tunnel started cannot prove that
    // a package Android just skipped has since been reinstalled.
    if (state.skippedExclusions.isNotEmpty &&
        (proven ||
            state.connectedAt != tunnelState.connectedAt ||
            !listEquals(
              state.skippedExclusions,
              tunnelState.skippedExclusions,
            ))) {
      _launcherApps = null;
    }
    _noteTunnelForReview(tunnelState, state);
    final bool hadTunnel = !_noTunnelRunning;
    // Discard any direct sockets before the first API call on the VPN.
    _dropConnectionsOnTunnelEntry(state);
    tunnelState = state;
    // Stopped by iOS, or by a native call which replaces it.
    if (hadTunnel && _noTunnelRunning) _dropTunnelConnections();
    _tunnelSamples.value = state;
    _syncTunnelMetricsTimer();
    _noticeNativeError(state);
    // An active tunnel hid a missing catalogue; a stopped one would show it.
    if (!isTunnelActive && isSignedIn) _reloadCatalogueIfMissing();
    // A connection, also one native code made alone, may have renewed it.
    if (!countersOnly &&
        (state.phase == VpnRuntimePhase.connected ||
            state.phase == VpnRuntimePhase.idle ||
            state.phase == VpnRuntimePhase.error)) {
      unawaited(_refreshOpenVpnCertificate());
    }
    if (proven) _interruptedRenewal = null;
    // Entries past their refresh date are asked again, through the tunnel.
    if (proven) _refreshStealthAfterConnection();
    if (exhausted) _requestStealthAfterFailure();
    if (!countersOnly) notifyListeners();
    // A tunnel that held a migration's follow may have just ended.
    _followMigrationHeldByTunnel();
  }

  /// Every tunnel sample, for the widgets that show its counters.
  ValueListenable<VpnRuntimeState?> get tunnelSamples => _tunnelSamples;

  // Two samples of the same connected tunnel where only bytes and the latest
  // handshake moved: nothing outside the metrics card depends on them. Any
  // other event still notifies, even when nothing changed, as before.
  static bool _differsOnlyInCounters(VpnRuntimeState a, VpnRuntimeState b) =>
      a.phase == VpnRuntimePhase.connected &&
      b.phase == VpnRuntimePhase.connected &&
      a.protocol == b.protocol &&
      a.transport == b.transport &&
      a.messageCode == b.messageCode &&
      a.connectedAt == b.connectedAt &&
      a.locationId == b.locationId &&
      a.locationName == b.locationName &&
      a.sessionTermination == null &&
      b.sessionTermination == null &&
      a.openVpnRevocation == null &&
      b.openVpnRevocation == null &&
      listEquals(a.ipFamilies, b.ipFamilies) &&
      listEquals(a.excludedApps, b.excludedApps) &&
      listEquals(a.skippedExclusions, b.skippedExclusions) &&
      a.systemProtection.alwaysOn == b.systemProtection.alwaysOn &&
      a.systemProtection.lockdown == b.systemProtection.lockdown &&
      a.systemProtection.resumeState == b.systemProtection.resumeState &&
      a.systemProtection.resumeError == b.systemProtection.resumeError;

  /// The notices of a stop that may still end after they are shown.
  static const Set<String> _unconfirmedStopCodes = <String>{
    'wireguard_stop_timeout',
    'openvpn_stop_timeout',
    'tunnel_stop_timeout',
    'flutter_disconnect_timeout',
    'flutter_disconnect_unexpected',
  };

  /// Each native error is shown once: a resume snapshot of an error already
  /// shown, then dismissed, does not bring it back; a new error does. An error
  /// that arrives behind another notice is shown once that notice is gone.
  ///
  /// A stalled stealth recovery (stealth_recovery_stalled) is no error, yet
  /// it says why the tunnel does not come back, with the notice of the
  /// entries it lacks: shown once per recovery, also across its waits for a
  /// network, and taken away with the recovery, which may end on its own
  /// (a tunnel proven again). Neither is a start from the system settings,
  /// which leaves the tunnel off (start_requires_app): its notice says to
  /// start it from the app.
  void _noticeNativeError(VpnRuntimeState state) {
    final String? code = state.messageCode;
    const String stalled = VpnRuntimeState.stealthRecoveryStalledCode;
    if (_shownNativeError == stalled && !state.isStealthRecoveryStalled) {
      // The same recovery, waiting for a network or trying entries again:
      // its notice, dismissed or not, is not set a second time.
      if (state.isWireGuardRecovery) return;
      final AppNotice? shown = notice;
      if (shown != null &&
          shown.titleKey == 'notice.native.title' &&
          shown.arguments['code'] == _nativeLocalizationCode(stalled)) {
        notice = null;
      }
      _shownNativeError = null;
    }
    // The stop which was not confirmed in time has now ended.
    if (state.phase == VpnRuntimePhase.idle &&
        _unconfirmedStopCodes.contains(notice?.arguments['code'])) {
      notice = null;
    }
    // An internal cancellation (a disconnect during an OpenVPN start, for
    // instance) is not an error to show (A11-openvpn-kotlin-01).
    if ((state.phase != VpnRuntimePhase.error &&
            !state.isStealthRecoveryStalled &&
            !state.isStartLeftToApp) ||
        code == null ||
        code == 'session_operation_cancelled') {
      _shownNativeError = null;
      return;
    }
    if (code == _shownNativeError) return;
    // Another notice holds the only slot: nothing is marked, and the next
    // snapshot or event shows the error. The same native notice, already set
    // by a connection or a disconnection, counts as shown.
    final AppNotice? current = notice;
    if (current != null &&
        !(current.titleKey == 'notice.native.title' &&
            current.arguments['code'] == _nativeLocalizationCode(code))) {
      return;
    }
    _shownNativeError = code;
    notice ??= _nativeNotice(
      code,
      protocol: state.protocol,
      record: false,
      retryAt: state.retryAt,
    );
  }

  void _syncTunnelMetricsTimer() {
    // While nothing is on screen, a steady WireGuard tunnel needs no sample
    // (the resume reconciles its state). OpenVPN keeps it: the sample is one
    // of the paths that detect its failures. A recovery keeps it too.
    final bool hiddenSteadyWireGuard =
        _appInBackground &&
        tunnelState.phase == VpnRuntimePhase.connected &&
        (tunnelState.protocol == VpnProtocol.wireGuard ||
            tunnelState.protocol == VpnProtocol.amneziaWg);
    if (hiddenSteadyWireGuard ||
        (tunnelState.phase != VpnRuntimePhase.connected &&
            !tunnelState.isWireGuardRecovery)) {
      _tunnelMetricsTimer?.cancel();
      _tunnelMetricsTimer = null;
      return;
    }
    _tunnelMetricsTimer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => _refreshTunnelMetrics(),
    );
  }

  Future<void> _refreshTunnelMetrics() async {
    if (isConnecting ||
        _tunnelMetricsRefreshInFlight ||
        (tunnelState.phase != VpnRuntimePhase.connected &&
            !tunnelState.isWireGuardRecovery)) {
      return;
    }
    _tunnelMetricsRefreshInFlight = true;
    final VpnRuntimeState requestedFor = tunnelState;
    try {
      final VpnRuntimeState refreshed = await _tunnel.getState();
      if (identical(tunnelState, requestedFor)) {
        _onTunnelState(refreshed);
      }
    } catch (_) {
      // Statistics are informative only. Never tear down a proven tunnel or
      // replace its precise state because one metrics sample was unavailable.
    } finally {
      _tunnelMetricsRefreshInFlight = false;
    }
  }

  /// The notice of a start native code refused, or that ended as one.
  /// Keep an unavailable manual choice selected and explain why it could
  /// not start. An outdated engine requires an app update.
  AppNotice _startFailureNotice(String code, VpnProtocol protocol) {
    if (code != 'stealth_entries_unavailable' ||
        protocolPreference != ProtocolPreference.stealth ||
        stealthProposable) {
      return _nativeNotice(code, protocol: protocol);
    }
    _recordDiagnosticError(code, protocol: protocol);
    return _controllerNotice(
      stealthUpdateRequired
          ? 'stealth_update_required'
          : 'stealth_preference_unavailable',
    );
  }

  /// [retryAt] (openvpn_renewal_rate_limited) says when the API accepts the
  /// renewal again: the message then names the time left.
  AppNotice _nativeNotice(
    String code, {
    VpnProtocol? protocol,
    bool record = true,
    DateTime? retryAt,
  }) {
    if (record) _recordDiagnosticError(code, protocol: protocol);
    final String localizationCode = _nativeLocalizationCode(code);
    final int milliseconds = retryAt == null
        ? 0
        : retryAt.difference(DateTime.now()).inMilliseconds;
    final int? wait = milliseconds > 0
        ? ((milliseconds + 999) ~/ 1000).clamp(1, ApiRetryAfter.maximumSeconds)
        : null;
    return AppNotice(
      titleKey: 'notice.native.title',
      messageKey:
          protocol == VpnProtocol.amneziaWg &&
              code.endsWith('_handshake_timeout')
          ? 'connection.amneziaTimeout'
          : wait == null
          ? 'notice.native.message'
          : 'notice.retryAfter',
      arguments: <String, Object?>{
        'code': localizationCode,
        'protocol': _protocolName(protocol),
        if (wait != null) 'seconds': wait,
      },
      diagnosticCode: '${_diagnosticStage(code, protocol)} · $code',
    );
  }

  String _nativeLocalizationCode(String code) => switch (code) {
    'openvpn_activation_invalid' ||
    'profile_rejected' ||
    'profile_too_large' ||
    'profile_invalid_encoding' ||
    'profile_forbidden_directive' ||
    'profile_missing_required_directive' ||
    'profile_invalid' ||
    'profile_invalid_remote' ||
    'profile_invalid_address' ||
    'profile_invalid_dns' ||
    'profile_invalid_cipher' ||
    'profile_invalid_ciphers' ||
    'profile_invalid_verification_name' ||
    'profile_invalid_server_name' ||
    'profile_invalid_certificate' ||
    'profile_invalid_ca' ||
    'profile_invalid_tls_crypt_v2' ||
    'profile_invalid_identity_alias' ||
    // iOS: a profile, tls-crypt key or client option Core refused.
    'openvpn_profile_crypto_failed' ||
    'openvpn_client_config_failed' => 'openvpn_profile_rejected',
    'openvpn_certificate_identity_mismatch' ||
    // iOS: the private key does not match the certificate, or Core cannot
    // load it.
    'openvpn_local_identity_mismatch' ||
    'openvpn_local_identity_failed' ||
    'openvpn_certificate_expiry_mismatch' ||
    'openvpn_migration_certificate_mismatch' ||
    'openvpn_identity_unavailable' ||
    'openvpn_csr_required' ||
    'openvpn_renewal_not_prepared' ||
    'openvpn_renewal_state_invalid' ||
    'openvpn_external_pki_failed' => 'openvpn_identity_inconsistent',
    'openvpn_renewal_required' => 'openvpn_certificate_expired',
    'tun_failed' ||
    'tun_establish_failed' ||
    'tun_plan_rejected' ||
    'tun_establish_exception' ||
    // iOS: the tunnel settings were refused or did not match the
    // activation's addresses and routes.
    'openvpn_network_configuration_failed' => 'tun_configuration_rejected',
    'openvpn_dns_configuration_failed' => 'tun_dns_missing',
    // iOS: the packet bridge, or Core's own interface, could not be opened.
    'openvpn_adapter_failed' => 'tun_interface_create_failed',
    'openvpn_certificate_validation_failed' => 'certificate_validation_failed',
    'connection_failed' => 'openvpn_connection_failed',
    // iOS: a stalled Core, stopped by the extension before or after its
    // connection, without a more specific terminal event.
    'openvpn_core_stalled' => 'openvpn_core_status_error',
    'openvpn_no_server_response' => 'openvpn_connection_timeout',
    'openvpn_transport_failed' => 'transport_failed',
    'openvpn_client_certificate_rejected' => 'tls_alert_bad_certificate',
    'openvpn_tls_handshake_failed' => 'tls_handshake_failed',
    'openvpn_dynamic_challenge_required' ||
    'openvpn_proxy_credentials_required' => 'openvpn_credentials_required',
    'openvpn_relay_failed' => 'openvpn_proxy_failed',
    'account_id_required' => 'invalid_account_id',
    'activity_destroyed' => 'vpn_permission_request_interrupted',
    'stealth_entries_invalid' ||
    VpnRuntimeState.stealthRecoveryStalledCode => 'stealth_entries_unavailable',
    _ => code,
  };
  String _protocolName(VpnProtocol? protocol) => switch (protocol) {
    VpnProtocol.wireGuard => 'WireGuard',
    VpnProtocol.openVpn => 'OpenVPN',
    VpnProtocol.amneziaWg => 'AmneziaWG',
    null => 'VPN',
  };

  String _diagnosticStage(String code, VpnProtocol? protocol) {
    if (code.startsWith('amneziawg_')) {
      if (code.contains('stop')) return 'AWG-STOP';
      if (code.contains('handshake')) return 'AWG-HANDSHAKE';
      if (code.contains('identity') || code.contains('key')) {
        return 'AWG-IDENTITY';
      }
      if (code.contains('configuration')) return 'AWG-CONFIG';
      return 'AWG-START';
    }
    if (code.startsWith('wireguard_')) {
      if (code.contains('stop')) return 'WG-STOP';
      if (code.contains('handshake')) return 'WG-HANDSHAKE';
      if (code.contains('identity') || code.contains('key')) {
        return 'WG-IDENTITY';
      }
      if (code.contains('configuration')) return 'WG-CONFIG';
      if (code.contains('service')) return 'WG-SERVICE';
      return 'WG-START';
    }
    if (code.startsWith('stealth_')) return 'WG-STEALTH';
    if (code == 'cached_profile_unavailable') return 'WG-CACHE';
    if (code.startsWith('tun_')) return 'OVPN-TUN';
    if (code.startsWith('tls_') ||
        code == 'certificate_validation_failed' ||
        code == 'transport_failed') {
      return 'OVPN-TLS';
    }
    if (code.startsWith('profile_') ||
        code.contains('profile') ||
        code.contains('certificate') ||
        code.contains('csr') ||
        code.contains('identity')) {
      return 'OVPN-PROFILE';
    }
    if (code.startsWith('openvpn_') || code == 'connection_failed') {
      if (code.contains('stop')) return 'OVPN-STOP';
      if (code.contains('service')) return 'OVPN-SERVICE';
      return 'OVPN-CORE';
    }
    if (code.contains('permission')) return 'VPN-AUTH';
    if (code.contains('storage')) return 'VPN-STORAGE';
    if (code.contains('stop')) {
      return switch (protocol) {
        VpnProtocol.wireGuard => 'WG-STOP',
        VpnProtocol.openVpn => 'OVPN-STOP',
        VpnProtocol.amneziaWg => 'AWG-STOP',
        null => 'VPN-STOP',
      };
    }
    if (code.contains('bridge') || code.contains('native')) {
      return 'VPN-BRIDGE';
    }
    return 'VPN-STATE';
  }

  /// A 401 ends the session unless a guest renewal replaces its token. The
  /// [owner] of the failing connection or identity work may hand its session
  /// over to that renewal. Returns true when the token was renewed: the
  /// caller's operation is then retired. A renewal that cannot run now (another
  /// owner, network, server or Keystore unavailable, Retry-After) keeps the
  /// session, its tunnel and a notice, and aborts the caller; a later request
  /// renews it. Without [allowGuestRenewal] (the retry after a renewal, whose
  /// new token is refused too) nothing is renewed again: the session is kept
  /// with the same notice instead of looping. A registered session ends as
  /// an expiry, or as its deletion after an unanswered deletion request
  /// ([_endRefusedSession]).
  Future<bool> _handleSessionFailure(
    ApiFailure error,
    SessionOperation operation, {
    Object? owner,
    bool allowGuestRenewal = true,
  }) async {
    operation.check();
    if (error.code != 'unauthorized' && error.statusCode != 401) return false;
    if (profile?.isGuest == true && !awaitingClaimedProfile) {
      switch (allowGuestRenewal
          ? await _renewGuestSession(owner: owner)
          : _GuestRecovery.busy) {
        case _GuestRecovery.admitted:
          return true;
        case _GuestRecovery.deferred || _GuestRecovery.busy:
          // Busy: a reset, purchase or another connection owns this moment.
          operation.check();
          _noticeGuestUnavailable();
          notifyListeners();
          throw const SessionOperationCancelled();
        case _GuestRecovery.pending || _GuestRecovery.refused:
          operation.check();
      }
    }
    await _endRefusedSession();
    return false;
  }

  /// The end of the current session once its access is refused: an expiry,
  /// unless its renewal refused after an unanswered deletion request of this
  /// registered account tells that the deletion was most likely processed
  /// ([_endRegisteredProbablyDeleted]).
  Future<void> _endRefusedSession() =>
      _deferExpiryDuringDeletion() ??
      _endRegisteredProbablyDeleted() ??
      _terminateSession(expired: true);

  /// One request to native code about the access of [identity]'s session
  /// ([upgrade]: converts it first; [force]: renews it whatever the device
  /// clock says, unless native code already holds another access than the
  /// [refusedAccess]), sent after the requests before it so that their answers
  /// are adopted in order. [userId] is null while the account is not known
  /// yet. A request no longer [wanted] is not sent.
  ///
  /// Only a refusal of the session (session_unauthorized,
  /// session_refresh_expired) ends it. Any other failure, and a native answer
  /// that takes longer than [_renewalWaitLimit] (native code may hold its
  /// renewal lock on a silent network), keeps the local session: it is
  /// temporary. Only a bridge without these methods (or refusing a session
  /// it never renewed) leaves the historical behaviour.
  Future<(_Freshness, SessionRenewal?)> _askRenewal(
    _SessionIdentity identity, {
    required bool upgrade,
    required bool Function() wanted,
    String? userId,
    bool force = false,
    String? refusedAccess,
  }) {
    final SessionRenewalStore? store = _renewalStore;
    if (store == null || (upgrade && userId == null)) {
      return Future.value((_Freshness.unsupported, null));
    }
    final Future<(_Freshness, SessionRenewal?)> result = _renewals.then((
      _,
    ) async {
      if (!wanted()) return (_Freshness.unsupported, null);
      try {
        final SessionRenewal renewal =
            await (upgrade
                    ? store.upgradeSession(userId: userId!)
                    : store.ensureFreshSession(
                        userId: userId,
                        force: force,
                        refusedAccessToken: force ? refusedAccess : null,
                      ))
                .timeout(_renewalWaitLimit);
        identity.renewal = renewal.renewable
            ? _AccessRenewal.renewable
            : _AccessRenewal.classic;
        if (upgrade) identity.upgradeSettled = true;
        return (_Freshness.fresh, renewal);
      } on SessionRenewalFailure catch (failure) {
        switch (failure.error) {
          case SessionRenewalError.unauthorized ||
              SessionRenewalError.refreshExpired:
            if (upgrade) identity.upgradeSettled = true;
            identity.refused = true;
            return (_Freshness.refused, null);
          case SessionRenewalError.invalid when upgrade:
            // A malformed conversion is a client defect, which native code
            // logs without any value: it is not asked again.
            identity.upgradeSettled = true;
            return (_Freshness.unsupported, null);
          case SessionRenewalError.unavailable || SessionRenewalError.invalid:
            // Native code keeps a conversion owed, or its renewal state.
            return (_Freshness.unavailable, null);
        }
      } on NativeVpnException catch (error) {
        if (identity.renewal != _AccessRenewal.renewable &&
            (error.code == 'native_bridge_unavailable' ||
                error.code == 'invalid_arguments')) {
          if (upgrade) identity.upgradeSettled = true;
          return (_Freshness.unsupported, null);
        }
        return (_Freshness.unavailable, null);
      } catch (_) {
        // A timeout or an unexpected failure.
        return (_Freshness.unavailable, null);
      }
    });
    _renewals = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  /// Asks native code for the current access of the session ([upgrade]:
  /// converts it first) and adopts it in place.
  Future<_Freshness> _refreshAccess(
    _SessionIdentity identity, {
    bool upgrade = false,
    bool force = false,
    String? refusedAccess,
  }) async {
    bool current() =>
        !_disposed &&
        sessionTermination == null &&
        identical(_identityOf(_session), identity);
    final (outcome, renewal) = await _askRenewal(
      identity,
      upgrade: upgrade,
      force: force,
      refusedAccess: refusedAccess,
      userId: profile?.userId,
      wanted: current,
    );
    // A session ended or replaced meanwhile decides nothing from this answer.
    if (!current()) return _Freshness.unsupported;
    if (renewal != null) {
      final changed = renewal.session.accessToken != _session?.accessToken;
      _adoptRenewal(identity, renewal);
      // A new token could also come from an earlier native rotation. A
      // fresh server response is needed before discarding a deletion doubt.
      final doubt = _currentDeletionDoubt;
      if (changed && doubt != null && !doubt.guest && current()) {
        await _confirmAccountAfterRotation(doubt, renewal.session);
        if (!current()) return _Freshness.unsupported;
      }
    }
    return outcome;
  }

  /// Adopts the access native code returned for [identity]'s session, while
  /// it is the current one. The session keeps its identity: work in flight
  /// continues with the new token.
  void _adoptRenewal(_SessionIdentity identity, SessionRenewal renewal) {
    final AuthSession? current = _session;
    if (_disposed ||
        current == null ||
        sessionTermination != null ||
        !identical(_identityOf(current), identity)) {
      return;
    }
    final AuthSession next = renewal.session;
    if (next.accessToken == current.accessToken &&
        next.expiresAt == current.expiresAt) {
      return;
    }
    _sessionIdentities[next] = identity;
    if (identical(_registeredSession, current)) _registeredSession = next;
    _session = next;
    // Billing (syncAccount) and diagnostics (setSession) take it from here.
    notifyListeners();
  }

  /// Converts a personal session once it is established (sign-in,
  /// registration, Google admission, restoration). No rotation interrupts an
  /// interactive security flow: behind a pending Google intent (and its
  /// Turnstile challenge) it waits for the intent to end (_googleChanged).
  void _scheduleSessionUpgrade() {
    final _SessionIdentity? identity = _identityOf(_session);
    if (_disposed ||
        identity == null ||
        !_personalSession ||
        sessionTermination != null ||
        _renewalStore == null ||
        identity.renewal == _AccessRenewal.renewable ||
        identity.upgradeSettled ||
        identity.upgrading ||
        _googleAuth.hasPendingIntent) {
      return;
    }
    identity.upgrading = true;
    unawaited(() async {
      try {
        // A refused conversion means its access is refused: an expiry.
        if (await _refreshAccess(identity, upgrade: true) ==
                _Freshness.refused &&
            identical(_identityOf(_session), identity)) {
          await _endRefusedSession();
        }
      } finally {
        identity.upgrading = false;
      }
    }());
  }

  /// Back in the foreground: a conversion still owed is asked again, and a
  /// renewable session takes its current access, renewed first when it
  /// expires soon (or by a background renewal meanwhile).
  Future<void> _refreshPersonalSessionOnResume() async {
    final _SessionIdentity? identity = _identityOf(_session);
    if (identity == null) return;
    if (identity.renewal != _AccessRenewal.renewable) {
      _scheduleSessionUpgrade();
      return;
    }
    if (await _refreshAccess(identity) == _Freshness.refused &&
        identical(_identityOf(_session), identity)) {
      await _endRefusedSession();
    }
  }

  /// A renewable session whose access expires within five minutes: an
  /// authenticated operation renews it first ([_renewAccessForOperation]).
  /// A rotation not needed yet waits for an interactive security flow.
  bool get _accessDueForRenewal {
    final AuthSession? session = _session;
    if (session == null ||
        !_personalSession ||
        _identityOf(session)!.renewal != _AccessRenewal.renewable ||
        !_accessExpiring(session)) {
      return false;
    }
    return !session.expiresAt.isAfter(DateTime.now()) ||
        !_googleAuth.hasPendingIntent;
  }

  /// False when the session changed or native code refused it (expiry).
  /// After a temporary failure the operation starts
  /// anyway: the server's dates, not the device clock, judge its access.
  Future<bool> _renewAccessForOperation() async {
    final _SessionIdentity identity = _identityOf(_session)!;
    final outcome = await _refreshAccess(identity);
    if (_disposed || !identical(_identityOf(_session), identity)) return false;
    if (outcome != _Freshness.refused) return true;
    await _endRefusedSession();
    return false;
  }

  /// Before restoring [expired], native code may renew its access: a
  /// renewable session outlives it. A temporary failure keeps the session
  /// pending, with a notice; any other outcome ends it as an expiry, as
  /// before.
  Future<bool> _renewExpiredAccess(
    AuthSession expired,
    SessionOperation operation,
  ) async {
    final _SessionIdentity identity = _identityOf(expired)!;
    final _Freshness outcome =
        _renewalStore == null || identity.renewal == _AccessRenewal.classic
        ? _Freshness.unsupported
        : await _refreshAccess(identity);
    operation.check();
    final AuthSession? current = _session;
    if (current == null || !identical(_identityOf(current), identity)) {
      throw const SessionOperationCancelled();
    }
    if (outcome == _Freshness.fresh && _sessionLive(current)) return true;
    if (outcome == _Freshness.unavailable) {
      await _findTunnelWithoutRenewal();
      operation.check();
      _noticeRenewalUnavailable();
      return false;
    }
    await _endRefusedSession();
    return false;
  }

  /// Sends [request] with the current access token. A 401 on a personal
  /// session (or one still being restored) forces one renewal by native code,
  /// whatever the device clock says, shared by every 401 to that token: the
  /// request is sent again only with a different token. Otherwise the 401
  /// ends the session as before. A temporary renewal failure keeps the
  /// session: the request then fails like the network. A success proves that
  /// an unanswered deletion request sent earlier did not delete the account.
  /// [check] throws once the command that needs [request] is no longer wanted.
  /// It runs before each sending: the renewal can last, and what was cancelled
  /// meanwhile is never sent again.
  Future<T> _authorized<T>(
    Future<T> Function(String token) request, {
    void Function()? check,
  }) async {
    final AuthSession? session = _session;
    if (session == null) throw const SessionOperationCancelled();
    final _DeletionDoubt? doubt = _currentDeletionDoubt;
    check?.call();
    try {
      final T answer = await request(session.accessToken);
      _liftDeletionDoubt(doubt);
      return answer;
    } on ApiFailure catch (error) {
      if (error.code != 'unauthorized' && error.statusCode != 401) rethrow;
      final String? renewed = await _accessAfterUnauthorized(session);
      if (renewed == null) rethrow;
      check?.call();
      final T answer = await request(renewed);
      _liftDeletionDoubt(doubt);
      return answer;
    }
  }

  Future<String?> _accessAfterUnauthorized(AuthSession used) async {
    final _SessionIdentity identity = _identityOf(used)!;
    final AuthSession? current = _session;
    if (_disposed ||
        current == null ||
        !_renewalOwner(identity) ||
        (profile != null && !_personalSession) ||
        // A classic session whose conversion was answered: nothing renews it.
        (identity.upgradeSettled &&
            identity.renewal != _AccessRenewal.renewable)) {
      return null;
    }
    // Another request already took a different access.
    if (current.accessToken != used.accessToken) return current.accessToken;
    // Concurrent 401s to one access share one renewal: a rotation retires the
    // previous access at once, so a second one would refuse the first retry.
    final _UnauthorizedRenewal? shared = _unauthorizedRenewal;
    final Future<_Freshness> renewal;
    if (shared != null &&
        shared.refused == used.accessToken &&
        identical(shared.identity, identity)) {
      renewal = shared.outcome;
    } else {
      // A conversion still owed (perhaps lost on its way back) is resumed:
      // the access it replaces is refused once the server has converted it.
      final bool upgrade =
          profile != null && identity.renewal != _AccessRenewal.renewable;
      renewal = _refreshAccess(
        identity,
        upgrade: upgrade,
        force: !upgrade,
        refusedAccess: used.accessToken,
      );
      final _UnauthorizedRenewal entry = _UnauthorizedRenewal(
        used.accessToken,
        identity,
        renewal,
      );
      _unauthorizedRenewal = entry;
      unawaited(
        renewal.then<void>(
          (_) {
            if (identical(_unauthorizedRenewal, entry)) {
              _unauthorizedRenewal = null;
            }
          },
          onError: (Object _, StackTrace _) {
            if (identical(_unauthorizedRenewal, entry)) {
              _unauthorizedRenewal = null;
            }
          },
        ),
      );
    }
    final _Freshness outcome = await renewal;
    if (outcome == _Freshness.unavailable) {
      // The first request received a 401. Only the access rotation failed,
      // before a retry could be sent with a fresh token.
      throw const ApiNetworkException(definitelyNotSent: true);
    }
    final String? renewed = _session?.accessToken;
    return outcome == _Freshness.fresh &&
            _renewalOwner(identity) &&
            renewed != used.accessToken
        ? renewed
        : null;
  }

  bool _renewalOwner(_SessionIdentity identity) =>
      _renewalStore != null && identical(_identityOf(_session), identity);

  /// Diagnostics send with the session's access: one that expires soon is
  /// renewed first. Nothing else changes (no notice, no end of session).
  Future<void> _freshAccessForDiagnostics() async {
    if (_accessDueForRenewal) await _refreshAccess(_identityOf(_session)!);
  }

  /// A billing request sent with [token]. When it is the current personal
  /// session's access, it is renewed first if it expires soon, and a 401
  /// forces one renewal and one retry ([_authorized]). Any other token (a
  /// guest's, a session ended meanwhile) is sent as it is, as before.
  Future<T> _billingRequest<T>(
    String token,
    Future<T> Function(String token) request,
  ) async {
    final AuthSession? session = _session;
    if (session == null || session.accessToken != token || !_personalSession) {
      return request(token);
    }
    final _SessionIdentity identity = _identityOf(session)!;
    if (_accessDueForRenewal) await _refreshAccess(identity);
    if (!identical(_identityOf(_session), identity)) return request(token);
    return _authorized(request);
  }

  /// The access could not be renewed for now: the session stays, and the
  /// user is asked to try again.
  void _noticeRenewalUnavailable() =>
      _setApiFailureNotice(const ApiNetworkException());

  /// Temporary unavailability: a later attempt may succeed, so nothing that
  /// belongs to the session is erased or revoked because of it.
  bool _isTransientNativeFailure(NativeVpnException error) =>
      error.code == 'secure_storage_read_failed' ||
      error.code == 'native_bridge_unavailable';

  bool _isTransientFailure(Object error) => switch (error) {
    ApiNetworkException() => true,
    ApiFailure(:final int statusCode) => statusCode == 429 || statusCode >= 500,
    NativeVpnException() => _isTransientNativeFailure(error),
    _ => false,
  };

  void _showSessionExpiredNotice() {
    _setNotice(
      ApiErrorMessages.fromFailure(
        const ApiException(statusCode: 401, errorCode: 'unauthorized'),
      ),
    );
    _expiryNotice = notice;
  }

  /// Another one at each refusal, not const: the page then shows it again.
  void _noticeSubscriptionRequired() => notice = AppNotice(
    titleKey: 'billing.title',
    messageKey: 'guest.premiumRequired',
  );

  void _setNotice(ApiErrorMessage message) {
    if (message.machineCode case final String code) {
      _recordDiagnosticError(
        code,
        domain: 'api',
        httpStatus: message.httpStatus,
      );
      // The server refuses until the address is confirmed: show the
      // confirmation and its resend button, wherever the refusal came from.
      if (code == 'email_verification_required') _noteUnconfirmedAddress();
      // The right this profile shows ended since: the offer replaces what
      // would read as an outage, and the profile is read again.
      if (code == 'subscription_required') {
        _noticeSubscriptionRequired();
        unawaited(refreshGuestAccount());
        return;
      }
    }
    notice = AppNotice(
      titleKey: message.titleKey,
      messageKey: message.messageKey,
      arguments: message.arguments,
      diagnosticCode: message.diagnosticCode,
      requestId: message.requestId,
    );
  }

  /// Shows [failure] at once, as before. When it may come from the phone's
  /// network, native code is asked what it sees, and the same notice, still
  /// shown, then says it: no Internet, a captive portal, a network without
  /// Internet, or an API that does not answer from this network. Recorded
  /// once, with the failure's own code.
  void _setApiFailureNotice(
    ApiFailure failure, {
    void Function(AppNotice original, AppNotice refined)? onTransferred,
  }) {
    _setNotice(ApiErrorMessages.fromFailure(failure));
    final Future<NetworkReachability?>? probe = _reachabilityProbe(failure);
    final AppNotice? shown = notice;
    if (probe == null || shown == null) return;
    // Do not retain a dismissed sheet indefinitely on a stalled channel.
    final result = onTransferred == null
        ? probe
        : probe.timeout(const Duration(seconds: 5), onTimeout: () => null);
    unawaited(
      result.then<void>((NetworkReachability? reachability) async {
        if (reachability == null ||
            _disposed ||
            isTunnelActive ||
            (onTransferred == null && !identical(notice, shown))) {
          return;
        }
        final bool suggestStealth =
            reachability == NetworkReachability.online &&
            await _suggestsStealth(failure, selectedLocation?.id);
        // The native read of the advice let other work run meanwhile.
        if (_disposed || isTunnelActive) return;
        final ApiErrorMessage message = ApiErrorMessages.fromFailure(
          failure,
          reachability: reachability,
          suggestStealth: suggestStealth,
        );
        final AppNotice refined = AppNotice(
          titleKey: message.titleKey,
          messageKey: message.messageKey,
          arguments: message.arguments,
          diagnosticCode: message.diagnosticCode,
        );
        if (!identical(notice, shown)) {
          onTransferred?.call(shown, refined);
          return;
        }
        _refinedNotices[refined] = shown;
        notice = refined;
        notifyListeners();
      }),
    );
  }

  /// What native code sees of the physical networks after [failure], or
  /// null when that cannot change its message: a failure that does not
  /// come from the network, a platform without the probe, or a tunnel of
  /// this app running or recovering (the API is then reached through it).
  /// The future answers null for a probe that fails or cannot tell.
  Future<NetworkReachability?>? _reachabilityProbe(ApiFailure failure) =>
      ApiErrorMessages.networkFailure(failure) ? _networkReachability() : null;

  /// [_reachabilityProbe], whatever failed.
  Future<NetworkReachability?>? _networkReachability() {
    final Object tunnel = _tunnel;
    if (tunnel is! NetworkReachabilityProbe || isTunnelActive) return null;
    return () async {
      try {
        final NetworkReachability reachability = await tunnel
            .networkReachability();
        return reachability == NetworkReachability.unknown
            ? null
            : reachability;
      } catch (_) {
        return null;
      }
    }();
  }

  /// The message of an account action that failed outside a notice (Google
  /// sign-in, subscription, restoration) when [error] may come from the
  /// phone's network, once native code has said what it sees: no Internet,
  /// a captive portal, a network without Internet, or an API that does not
  /// answer from this network. Null without a probe, as for
  /// [_reachabilityProbe]: the action then keeps its own message.
  Future<String?>? _accountNetworkMessage(Object error) {
    if (error is! ApiFailure) return null;
    final Future<NetworkReachability?>? probe = _reachabilityProbe(error);
    if (probe == null) return null;
    return probe.then(
      (NetworkReachability? reachability) => switch (reachability) {
        NetworkReachability.offline => 'network.offline',
        NetworkReachability.captive => 'network.captivePortal',
        NetworkReachability.unvalidated => 'network.unvalidated',
        NetworkReachability.online => 'network.apiUnreachable',
        NetworkReachability.unknown || null => null,
      },
    );
  }

  /// Advice to choose Automatic or Stealth when the API does not answer
  /// from this network: only while the mode is offered and not chosen, and
  /// only where that choice could start without the API
  /// ([_connectCachedWireGuard]): a [failure] of the network itself,
  /// WireGuard chosen, and entries this device keeps, still valid, for
  /// [locationId], as native code reads them now. Never under OpenVPN: the
  /// last proven profile, the only one started without the API, is then
  /// most often an OpenVPN one. Whether it is a WireGuard profile for
  /// [locationId] is not known here (cached_profile_unavailable).
  Future<bool> _suggestsStealth(ApiFailure failure, String? locationId) async {
    if (failure is! ApiNetworkException ||
        locationId == null ||
        effectiveProtocolPreference != ProtocolPreference.wireGuard ||
        !await _stealthCacheProposable()) {
      return false;
    }
    return effectiveProtocolPreference == ProtocolPreference.wireGuard &&
        _stealth?.cache?.locationId == locationId;
  }

  /// A registered account that manages itself, whose profile says its
  /// address is not confirmed. Guests and redacted profiles have no address.
  bool _unconfirmedAddress(UserProfile account) =>
      !account.isGuest &&
      !account.profileRedacted &&
      account.canManageAccount &&
      account.emailVerified == false;

  /// The server accepted this account's device: a stored reminder no longer
  /// applies, unless the profile itself says that its address is not
  /// confirmed (an earlier purchase can open the VPN before that).
  Future<void> _settleVerificationReminder(
    SessionOperation operation,
    String userId, {
    _MigrationContext? migrationContext,
    _IdentityOperation? identityContext,
    IpActivationAttempt? networkAttempt,
  }) async {
    final UserProfile? account = profile;
    if (account != null && _unconfirmedAddress(account)) return;
    mayNeedEmailVerification = false;
    await _sessionWrite(
      operation,
      () => _preferences.writeVerificationNeeded(userId: userId, value: false),
      migrationContext: migrationContext,
      identityContext: identityContext,
      networkAttempt: networkAttempt,
    );
  }

  void _noteUnconfirmedAddress() {
    final UserProfile? account = profile;
    if (account == null ||
        account.isGuest ||
        account.profileRedacted ||
        !account.canManageAccount) {
      return;
    }
    mayNeedEmailVerification = true;
    unawaited(
      _safe<void>(
        _preferences.writeVerificationNeeded(
          userId: account.userId,
          value: true,
        ),
      ),
    );
  }

  AppNotice _controllerNotice(
    String code, {
    Map<String, Object?> arguments = const <String, Object?>{},
    String? diagnosticCode,
  }) {
    if (diagnosticCode != null) _recordDiagnosticError(code, domain: 'client');
    return AppNotice(
      titleKey: 'notice.controller.title',
      messageKey: 'notice.controller.message',
      arguments: <String, Object?>{'code': code, ...arguments},
      diagnosticCode: diagnosticCode,
    );
  }

  /// Android refuses the VPN permission without asking anything while another
  /// app is the permanent VPN (VM Android 17, 20/11/2026): the refusal is then
  /// not the user's. The reason only chooses the message; the refusal stands.
  Future<String> _vpnPermissionRefusal() async {
    final Object tunnel = _tunnel;
    if (tunnel is ForeignVpnProbe) {
      try {
        if (await tunnel.anotherVpnActive()) return 'vpn_permission_other_vpn';
      } catch (_) {
        // Unknown: shown as the usual refusal.
      }
    }
    return 'vpn_permission_denied';
  }

  AppNotice _controllerFailureNotice(_ControllerFailure failure) {
    if (failure.code == 'amneziawg_activating') {
      return _amneziaNotice('connection.amneziaActivating');
    }
    if (failure.code == 'amneziawg_configuration_invalid') {
      return _controllerNotice(
        failure.code,
        diagnosticCode: 'APP-LOGIC · invalid_configuration',
      );
    }
    return _controllerNotice(
      failure.code,
      arguments: failure.arguments,
      diagnosticCode: 'APP-LOGIC · ${failure.code}',
    );
  }

  String _migrationTargetLabel([String? target]) {
    final String? targetId = target ?? locationMigration?.targetLocationId;
    if (targetId == null) return '';
    return locations
            .cast<Location?>()
            .firstWhere(
              (Location? location) => location?.id == targetId,
              orElse: () => null,
            )
            ?.displayName ??
        targetId;
  }

  Future<T?> _safe<T>(Future<T> future) async {
    try {
      return await future;
    } catch (_) {
      return null;
    }
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    _billing.syncAccount();
    _syncGuestHomeAdmission();
    _syncDiagnosticSession();
    super.notifyListeners();
  }

  void _notifyDiagnosticListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _announceAppRequest(false);
    _cancelProfilePreparation();
    _tunnelSamples.dispose();
    _authenticationOwner = null;
    _googleAuth.removeListener(_googleChanged);
    _googleAuth.dispose();
    _releaseDeletionWaiters();
    _guestRetryDelay?.timer.cancel();
    _billing.removeListener(_guestBillingChanged);
    _billing.dispose();
    if (_timingObserver != null) {
      ConnectionTiming.observerFactories.remove(_timingObserver);
    }
    _diagnostics?.removeListener(_diagnosticsChanged);
    _diagnostics?.dispose();
    _sessionOperation.invalidate();
    _invalidateListRefreshes();
    _resetMigration();
    _tunnelMetricsTimer?.cancel();
    _tunnelSubscription.cancel();
    super.dispose();
  }

  void _invalidateListRefreshes() {
    _locationsRefreshGeneration++;
    _capacityRejectedLocations.clear();
    _devicesRefreshGeneration++;
    isLoadingLocations = false;
    isLoadingDevices = false;
  }
}

class _OpenVpnRevocationHandled implements Exception {
  const _OpenVpnRevocationHandled();
}

/// Billing requests of a store that renews sessions: each one goes through
/// [_send], which renews the current session's access when needed.
class _RenewingBillingApi implements BillingApiRepository {
  const _RenewingBillingApi(this._inner, this._send);

  final BillingApiRepository _inner;
  final Future<T> Function<T>(
    String token,
    Future<T> Function(String token) request,
  )
  _send;

  @override
  Future<BillingSubscription> getSubscription(String token) =>
      _send(token, _inner.getSubscription);

  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) =>
      _send(token, _inner.getPurchaseContext);

  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) => _send(
    token,
    (access) =>
        _inner.verifyPurchase(token: access, purchaseToken: purchaseToken),
  );
}

/// What native code last reported about renewing a session.
enum _AccessRenewal { unknown, classic, renewable }

/// One account session across the renewals of its access token (contract
/// session-renewal): work started with a previous token continues with the
/// renewed one. Any other session has its own, even with an equal token: a
/// login, a session read back from storage, a guest admission or a guest
/// token renewal.
class _SessionIdentity {
  _AccessRenewal renewal = _AccessRenewal.unknown;
  // The committed claim and its profile can be reconciled independently.
  bool guestCredentialsCleared = false;
  // The conversion was answered (or cannot be asked): this process does not
  // ask it again. A temporary failure leaves it owed.
  bool upgradeSettled = false;
  bool upgrading = false;
  // Native code refused to renew this session (session_unauthorized,
  // session_refresh_expired): its end follows.
  bool refused = false;
}

/// How a request to native code about the current access ended.
enum _Freshness {
  /// The access native code returned was adopted, renewed or not.
  fresh,

  /// A temporary failure: the local session is kept.
  unavailable,

  /// The session can no longer be renewed: it ends as an expiry, or as a
  /// deletion most likely processed ([VpnAppController._endRefusedSession]).
  refused,

  /// Nothing renews it here (no native owner, a stale request, a defect):
  /// the historical behaviour applies.
  unsupported,
}

/// The renewal asked after a 401 to [refused], in [identity]'s session.
class _UnauthorizedRenewal {
  _UnauthorizedRenewal(this.refused, this.identity, this.outcome);
  final String refused;
  final _SessionIdentity identity;
  final Future<_Freshness> outcome;
}

/// Identity work in flight. Only a device revocation shows as such in the
/// device list; an identity reset or an OpenVPN cleanup retry does not.
class _IdentityMutation {
  _IdentityMutation({this.revokesDevice = false});
  final bool revokesDevice;
}

class _IdentityOperation extends SessionOperation {
  _IdentityOperation(this.session, this.matches);
  final SessionOperation session;
  final bool Function() matches;
  @override
  bool get isCurrent => super.isCurrent && session.isCurrent && matches();
  @override
  void check() {
    if (!isCurrent) throw const SessionOperationCancelled();
  }
}

class _ControllerFailure implements Exception {
  const _ControllerFailure(
    this.code, {
    this.arguments = const <String, Object?>{},
  });

  final String code;
  final Map<String, Object?> arguments;
}

/// See [VpnAppController._registeredElsewhere].
class _RegisteredElsewhere implements Exception {
  const _RegisteredElsewhere(this.location);

  final Location location;
}

/// See [VpnAppController._interruptedRenewal]: the choices it was made under,
/// and the notice it left.
class _InterruptedRenewal {
  const _InterruptedRenewal({
    required this.locationId,
    required this.preference,
    required this.notice,
  });

  final String? locationId;
  final ProtocolPreference preference;
  final AppNotice? notice;
}

class _LocationPreparation {
  const _LocationPreparation({
    required this.ready,
    required this.migrated,
    this.context,
    this.amneziaDevice,
    this.deviceWithoutOpenVpn,
  }) : missingDevice = false,
       registersFirst = false;

  final VpnDevice? amneziaDevice;
  final bool missingDevice;

  /// The device moves by registering its WireGuard key at the new location.
  final bool registersFirst;

  /// The current device, when the API lists it without any OpenVPN profile.
  final String? deviceWithoutOpenVpn;

  const _LocationPreparation.ready({
    this.amneziaDevice,
    this.missingDevice = false,
    this.registersFirst = false,
    this.deviceWithoutOpenVpn,
  }) : ready = true,
       migrated = false,
       context = null;

  final bool ready;
  final bool migrated;
  final _MigrationContext? context;
}

/// Ephemeral ownership only; the encrypted migration wire format is unchanged.
class _MigrationContext extends SessionOperation {
  _MigrationContext({
    required this.session,
    required this.userId,
    required this.identity,
    required this.deviceId,
    required this.matchesAccount,
    required this.matches,
  });
  final SessionOperation session;
  final String userId;
  // Its requests send the session's current access token.
  final _SessionIdentity identity;
  final String? deviceId;
  final bool Function() matchesAccount;
  final bool Function() matches;
  DeviceLocationMigration? value;
  Object? connectionOwner;

  bool get isAccountCurrent => session.isCurrent && matchesAccount();

  void checkAccount() {
    if (!isAccountCurrent) throw const SessionOperationCancelled();
  }

  @override
  bool get isCurrent => super.isCurrent && isAccountCurrent && matches();

  @override
  void check() {
    if (!isCurrent) throw const SessionOperationCancelled();
  }

  @override
  Future<void> wait(Future<void> pending) => session.wait(super.wait(pending));
}
