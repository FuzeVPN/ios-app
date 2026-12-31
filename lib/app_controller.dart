import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, mapEquals, setEquals, visibleForTesting;
import 'package:flutter/material.dart';

import 'billing_controller.dart';
import 'core/amneziawg.dart';
import 'core/api_client.dart' show ApiClient, ApiRequestDeadline, AppleAuthApi;
import 'core/api_exception.dart';
import 'core/apple_credentials.dart';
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
part 'app_controller_migration.dart';
part 'app_controller_offline.dart';
part 'app_controller_openvpn.dart';
part 'app_controller_preferences.dart';
part 'app_controller_preparation.dart';
part 'app_controller_restoration.dart';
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
    AppleCredentialGateway? appleGateway,
    GooglePendingAuthStore? applePendingStore,
  }) => VpnAppController._(
    api,
    sessionStore,
    preferences,
    tunnel,
    migrationDelay: migrationDelay ?? Future<void>.delayed,
    stealthDelay: stealthDelay ?? Future<void>.delayed,
    migrationMaxPollAttempts: migrationMaxPollAttempts,
    diagnostics: diagnostics,
    billingGateway: billingGateway,
    billingApi: billingApi,
    googleGateway: googleGateway,
    googlePendingStore: googlePendingStore,
    googleAuthOverride: googleAuthOverride,
    appleGateway: appleGateway,
    applePendingStore: applePendingStore,
  );

  VpnAppController._(
    this._api,
    this._sessionStore,
    this._preferences,
    this._tunnel, {
    required this._migrationDelay,
    required this._stealthDelay,
    required this._migrationMaxPollAttempts,
    this._diagnostics,
    PlayBillingGateway? billingGateway,
    BillingApiRepository? billingApi,
    GoogleCredentialGateway? googleGateway,
    GooglePendingAuthStore? googlePendingStore,
    GoogleAuthController? googleAuthOverride,
    AppleCredentialGateway? appleGateway,
    GooglePendingAuthStore? applePendingStore,
  }) {
    if (_migrationMaxPollAttempts < 1) {
      throw ArgumentError.value(
        _migrationMaxPollAttempts,
        'migrationMaxPollAttempts',
        'must_be_positive',
      );
    }
    final BillingApiRepository billingRequests =
        billingApi ??
        _capability<BillingApiRepository>(_api) ??
        const UnavailableBillingApi();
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
          api: _capability<GoogleAuthApiRepository>(_api),
          gateway: googleGateway,
          pendingStore: googlePendingStore,
          identity: _googleIdentity,
          identityMatches: _googleIdentityMatches,
          canBegin: (purpose) =>
              _appleAuth?.hasPendingIntent != true && _canBeginGoogle(purpose),
          admitSession: _admitGoogleSession,
          admitClaim: _admitGoogleClaim,
          networkMessage: _accountNetworkMessage,
        );
    _googleAuth.addListener(_googleChanged);
    if (appleGateway != null &&
        applePendingStore != null &&
        _api is ApiClient) {
      final apple = _appleApi = AppleAuthApi(_api, appleGateway);
      _appleAuth = GoogleAuthController(
        api: apple,
        pendingStore: applePendingStore,
        identity: _googleIdentity,
        identityMatches: _googleIdentityMatches,
        canBegin: (purpose) =>
            !_googleAuth.hasPendingIntent && _canBeginGoogle(purpose),
        admitSession: (result, before, current) =>
            _admitGoogleSession(result, before, current, apple: true),
        admitClaim: (before, current) =>
            _admitGoogleClaim(before, current, apple: true),
        networkMessage: _accountNetworkMessage,
      )..addListener(_googleChanged);
    }
    _tunnelSubscription = _tunnel.states.listen(_onTunnelState);
    _billing.addListener(_guestBillingChanged);
    _diagnostics?.addListener(_notifyDiagnosticListeners);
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
  AppleAuthApi? _appleApi;
  GoogleAuthController? _appleAuth;
  GoogleAuthController? get appleAuth => _appleAuth;
  bool get _hasPendingProviderIntent =>
      _googleAuth.hasPendingIntent || _appleAuth?.hasPendingIntent == true;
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
  String? _diagnosticOwner;
  int _diagnosticCollectionEpoch = 0;
  int? _diagnosticExportEpoch;
  bool _checkingTunnelSample = false;
  DateTime? _diagnosticResumeAt;
  int? _diagnosticReconciliation;
  int _diagnosticPreferenceEpoch = 0;
  int _diagnosticManualConsentEpoch = 0;
  Future<void> _diagnosticPreferenceWrites = Future<void>.value();
  Future<void> _uiPreferenceWrites = Future<void>.value();
  final Map<String, int> _uiPreferenceEpochs = {};
  late final _favorites = _StoredSelection(
    this,
    FavoriteLocations.checked,
    syncAccount: false,
  );
  late final _exclusions = _StoredSelection(
    this,
    ExcludedApps.checked,
    syncAccount: true,
  );
  bool get favoritesSaveFailed => _favorites.saveFailed;
  set favoritesSaveFailed(bool value) => _favorites.saveFailed = value;
  bool get favoritesLoadFailed => _favorites.loadFailed;
  set favoritesLoadFailed(bool value) => _favorites.loadFailed = value;
  bool get excludedAppsLoadFailed => _exclusions.loadFailed;
  set excludedAppsLoadFailed(bool value) => _exclusions.loadFailed = value;
  bool get excludedAppsSaveFailed => _exclusions.saveFailed;
  set excludedAppsSaveFailed(bool value) => _exclusions.saveFailed = value;
  // The packages of the launcher's last answer; null until read.
  Set<String>? _launcherApps;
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
  final _wireGuardEnrollments = <String, Future<void>>{};
  late final _enrollment = _EnrollmentState.forStore(_preferences);
  String? _pendingMove;
  Timer? _preparationRetry;
  bool _preparationRetryRequired = false;
  bool _deviceListKnown = false;
  int? get knownDeviceLimit =>
      _deviceListKnown && !deviceListMayBeOutdated ? deviceList.limit : null;

  // Guest and redacted sessions only receive their own device.
  int? get knownDeviceUsage {
    if (knownDeviceLimit == null ||
        profile?.isGuest != false ||
        deviceSignInRequired) {
      return null;
    }
    return deviceList.devices.length;
  }

  _DeviceCleanup? _deviceCleanup;

  bool get deviceCleanupPending =>
      _deviceCleanup != null &&
      _deviceCleanup!.deviceId == currentDeviceId &&
      identical(_deviceCleanup!.lineage, _sessionOperation.lineage);

  Future<void> retryDeviceCleanup() async {
    if (deviceCleanupPending) await _revokeDeviceById(_deviceCleanup!.deviceId);
  }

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

  /// A failed read or an unconfirmed change left the inventory uncertain.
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
  DateTime? _locationsRetry;
  DateTime? _devicesRetry;
  bool get _delayDevices => _devicesRetry?.isAfter(DateTime.now()) ?? false;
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
  ReviewPromptState? _unsavedReviewPrompt;
  bool _restoringReviewTunnel = false;
  bool _reviewAfterStopInSettings = false;
  // Android's VPN settings could not open during this controller's life
  // (vpnSettingsUnavailable).
  bool _vpnSettingsUnavailable = false;
  // Each tunnel sample, counters included. The metrics card listens to it, so
  // a sample that only moves counters (the 1 s poll while connected) no longer
  // rebuilds the whole app.
  final ValueNotifier<VpnRuntimeState?> _tunnelSamples = ValueNotifier(null);
  int _tunnelStateRevision = 0;
  // A path recovery invalidates old HTTP connections and address samples.
  // Only a replacement invalidates renewal of the same OpenVPN session.
  int _tunnelRun = 0;
  int _tunnelSession = 0;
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
  // Connect can move a device to a saved choice without a picker operation.
  // Renewing an existing certificate and following a migration have no such
  // target and must not validate against a different UI preference.
  ({Location target, VpnProtocol protocol})? _ordinaryChoice;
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
  PlayPurchase? _unclaimedPurchase;
  String? _freshRecoveryKey;
  _GuestRetryDelay? _guestRetryDelay;

  /// End of the guest Retry-After delay in force, if any.
  DateTime? get guestRetryAfter => _guestRetryDelay?.deadline;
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
  int? _guestProfileReadFor;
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
  bool get _guestFlowBusy =>
      _guestActionOwner != null ||
      _guestRetryDelay != null ||
      _guestRenewing ||
      _guestResuming;
  bool get needsGuestChoice =>
      !isSignedIn &&
      (_unclaimedPurchase != null ||
          _guestMessage == 'guest.credentialRejected');
  bool get canRestoreWithFreshGuestCredential =>
      !_billing.hasUnlinkedGuestReceipt &&
      !_billing.hasUnsettledPurchase &&
      (_billing.storeAccountMismatch ||
          _freshRecoveryKey != null ||
          _guestMessage == BillingController.appleAccountMismatchMessageKey);
  bool get isGuestActionBusy =>
      _guestFlowBusy || _identityOf(_session)?.paidAccessRefreshing == true;
  bool get paidProfileUnavailable =>
      _identityOf(_session)?.profileReadFailed == true &&
      _billing.subscription?.hasAccess == true &&
      profile?.canUseVpn == false;
  Future<void> refreshPaidAccess() => _refreshPaidAccess();
  String? get guestMessageKey => _guestMessage;
  Future<bool> beginGuestPurchase(PlaySubscriptionPlan plan) =>
      _beginGuestPurchase(plan);
  Future<bool> restoreGuestPurchases() => _restoreGuestPurchases();
  void dismissGuestOutcome() => _dismissGuestOutcome();

  /// An unowned receipt or a deleted guest can only be managed in the store.
  bool get canManageUnlinkedGuestReceipt =>
      !_disposed &&
      !canShowHome &&
      _billing.hasUnlinkedGuestReceipt &&
      _billing.supportsPlay;

  Future<void> openUnlinkedGuestReceiptManagement() async {
    if (!canManageUnlinkedGuestReceipt ||
        isGuestActionBusy ||
        _billing.isBusy) {
      return;
    }
    final revision = _billing.accountRevision;
    final opened = await _billing.openStoreManagement();
    if (revision != _billing.accountRevision ||
        !canManageUnlinkedGuestReceipt) {
      return;
    }
    if (opened && _guestMessage != 'billing.managementError') return;
    _guestMessage = opened
        ? BillingController.playExistingReceiptMessageKey
        : 'billing.managementError';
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
  int _publishedCatalogueGeneration = 0;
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
  _DeletedAccount? _terminationDeletion;
  final Set<SessionEndCause> _sentEndCauses = <SessionEndCause>{};
  // The server owns the expiry of a session it delivered in this process; the
  // device clock is trusted only for a session read back from storage.
  AuthSession? _issuedSession;
  // A delivered session the device clock already placed in the past.
  // Only the issuing server's clock or a 401 can trigger its renewal.
  AuthSession? _clockAheadSession;
  // The native error already shown (and maybe dismissed since): each error
  // is shown once.
  ({String code, AppNotice notice})? _shownNativeError;
  VpnRuntimeState? _deferredNativeError;
  // The splash screen exposes the current state but has no notice card.
  AppNotice? _startupNativeNotice;
  // A transient Keystore read keeps the stored session in place: restoration
  // stays pending until a retry can read it.
  bool _storedSessionUnreadable = false;
  Object? _storedReadOwner;
  bool get _storedSessionReading => _storedReadOwner != null;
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

  SessionRenewalStore? get _renewalStore =>
      _capability<SessionRenewalStore>(_sessionStore);

  /// Neither a guest nor a restricted Play session: those keep their own
  /// resume path and are never converted.
  bool get _personalSession {
    final UserProfile? value = profile;
    return value != null && !value.isGuest && !value.profileRedacted;
  }

  // A pending interactive login can defer rotation until actual expiry.
  bool _needsAccessRotation(AuthSession session) =>
      !session.expiresAt.isAfter(DateTime.now().add(_accessRenewalMargin)) &&
      (!session.expiresAt.isAfter(DateTime.now()) ||
          !_hasPendingProviderIntent);

  // Opens the scope of a new admission, without the expiry of a previous end
  // (a guest token renewal continues its lineage instead). The caller first
  // retires the scope it replaces, if that one is still live.
  void _openSessionScope() {
    _sessionOperation = SessionOperation();
    _sessionExpired = false;
    if (identical(notice, _terminationDeletion?.notice)) notice = null;
    _terminationDeletion = null;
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
  final _failedPreferences = <String>{};
  bool get _locationSaveFailed => _failedPreferences.contains('location');
  bool _protocolReadPending = false;
  bool _locationReadPending = false;
  // Storage recovered, but the ID has never been displayed. A later
  // catalogue request must reveal its row before it can enrol this device.
  bool _recoveredLocationPending = false;
  AppNotice? _choiceReadFailure;
  bool get protocolSaveFailed =>
      _failedPreferences.contains('protocol') || _protocolReadPending;
  bool get waitingForChoiceCatalogue =>
      _recoveredLocationPending && !_connectionChoicesPending;
  bool get canRetryConnectionChoices =>
      (_connectionChoicesPending || _recoveredLocationPending) &&
      isSignedIn &&
      canSelectProtocol;

  Future<void> retryConnectionChoices() async {
    if (canRetryConnectionChoices) await _retryConnectionChoices();
  }

  /// The first engine to try. The runtime reports which engine succeeded.
  VpnProtocol get selectedProtocol => protocolPreference.engine;
  VpnRuntimeState _tunnelState = const VpnRuntimeState(
    phase: VpnRuntimePhase.idle,
  );
  VpnRuntimeState get tunnelState => _tunnelState;
  set tunnelState(VpnRuntimeState next) {
    final wasActive = isTunnelActive;
    _tunnelState = next;
    // A start may change routes and stop before the first connected event.
    // Invalidate cached and in-flight samples once on entry, ignoring polls.
    if (!wasActive && isTunnelActive) {
      _tunnelRun++;
      _smartDnsState?.staleAddress = true;
    }
  }

  List<Location> locations = const <Location>[];
  Location? selectedLocation;
  DeviceList deviceList = const DeviceList(limit: 2, devices: <VpnDevice>[]);
  UserProfile? profile;
  AuthSession? _session;
  Object? _amneziaRenewalLineage;
  ({Object lineage, DateTime deadline, ApiFailure error})? _amneziaRetry;
  String? _currentDeviceId;
  int _deviceEpoch = 0;
  String? get currentDeviceId => _currentDeviceId;
  set currentDeviceId(String? value) {
    _firstRegistration = null;
    _pendingMove = null;
    if (value != _currentDeviceId) {
      _deviceEpoch++;
      _deviceCleanup = null;
      _resetMigration();
      _forgetRevocation();
      _devicesDoubtful = false;
      _silentProfile = null;
      // Both the certificate and the pending rotation belong to that device.
      _interruptedRenewal = null;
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

  static bool _settledTunnelPhase(VpnRuntimePhase phase) => const {
    VpnRuntimePhase.idle,
    VpnRuntimePhase.error,
    VpnRuntimePhase.connected,
  }.contains(phase);

  /// Renewing replaces the certificate from a settled state only.
  bool get canRenewOpenVpnCertificate =>
      _canChangeVpnSetup &&
      openVpnRevocation == null &&
      openVpnCertificate != null &&
      _settledTunnelPhase(tunnelState.phase) &&
      _renewalLocationOffersOpenVpn;

  // The last automatic renewal: its account and device, the certificate it
  // started from, and when.
  ({String scope, DateTime notAfter, DateTime started})? _automaticRenewal;
  // [_timesHidden] when the app last looked for a certificate due.
  int _renewalChecked = 0;
  // The startup catalogue still expected, until it is published or fails.
  Future<void>? _startupCatalogue;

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
  static bool _renewalUnderWay(ApiFailure error, {bool afterPending = false}) =>
      _answerLost(error) ||
      (error.statusCode == 409 &&
          (error.code == 'openvpn_operation_pending' ||
              // A node still applying the issued profile sends Retry-After.
              // Older API nodes may omit the delay on an exact replay.
              // Only treat an unreadable 409 without a delay as pending
              // after the API already confirmed this operation was pending.
              (error.code == 'api_error' &&
                  (afterPending || (error.retryAfterSeconds ?? 0) > 0))));

  // An automatic renewal that stopped the tunnel and got no answer, until
  // connection work or a tunnel follows it.
  _InterruptedRenewal? _interruptedRenewal;

  _MigrationContext? _migrationContext;
  // A cancelled follow relinquishes ownership, not the server's read limit.
  ({String user, String id, DateTime until})? _migrationRetry;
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
      if (_releaseIdentity(owner) && context.isCurrent) notifyListeners();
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
        if ((result.accountId, result.deviceId, result.csrSha256) !=
            (target.accountId, target.deviceId, target.csrSha256)) {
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

  void _checkOrdinaryLocationChoice() {
    final choice = _ordinaryChoice;
    if (choice == null) return;
    final target = choice.target;
    if (selectedLocation?.id != target.id) {
      throw const SessionOperationCancelled();
    }
    final offered = _listed(target.id);
    if (offered == null) {
      // The service still answers for a profile at an unlisted node. Never
      // move an existing identity there on the strength of a stale row.
      final registered = _registeredLocation;
      if (registered == null || registered.id == target.id) return;
      _refuseLocationChoice(target, p2p: false);
      throw const SessionOperationCancelled();
    }
    if (!offered.supports(choice.protocol)) {
      notice = _controllerNotice('protocol_unavailable_at_location');
      notifyListeners();
      throw const SessionOperationCancelled();
    }
    // A previous attempt can leave the saved destination different from the
    // device's. An ordinary Connect would then release profiles and move it.
    // At its own location the entries request still decides.
    if (protocolPreference == ProtocolPreference.stealth) {
      final registered = _registeredLocation;
      if (registered != null &&
          registered.id != target.id &&
          !validateLocationProtocol(offered)) {
        throw const SessionOperationCancelled();
      }
    }
  }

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

  // Read the current migration at each call. It can start after permission.
  static void _checkAttempt(
    SessionOperation operation,
    IpActivationAttempt networkAttempt,
    SessionOperation? context,
  ) {
    operation.check();
    networkAttempt.check();
    context?.check();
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
      _publishConnectionCatalogue(
        received,
        generation,
        capacityGeneration,
        locationId,
      );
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
        attempt.requestIpv6 = !attempt.fellBack && served.supportsAmneziaIpv6;
      } else {
        attempt.requestIpv6 =
            !attempt.fellBack &&
            matching.isNotEmpty &&
            matching.first.supportsIpv6;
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

  // The bridge holds deadlines across commands. A cancelled request can
  // report a later deadline after the next command's bridge read, even
  // while that command opens a socket. Keep that overlap visible to its
  // synchronous write guard, without consuming the current command's own
  // retries (which wait in the renewal loop).
  ({String account, String device, int seconds, Stopwatch clock})?
  _lateOpenVpnDelay;

  int _lateOpenVpnWait(String account, String device) {
    final delay = _lateOpenVpnDelay;
    if (delay == null || (delay.account, delay.device) != (account, device)) {
      return 0;
    }
    return delay.seconds - delay.clock.elapsed.inSeconds;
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
    Future<void> Function()? beforeRenewal,
    void Function()? checkRenewal,
    void Function()? onReplacePending,
  }) async {
    // Only the POST is timed, never access rotation following a refusal.
    // The replacement CSR uses the same IP attempt and resend budget.
    Future<OpenVpnActivation> activate(String key, bool renew) async {
      context.check();
      final command = _connectionOwner;
      ApiException? held;
      void check() {
        context.check();
        networkAttempt.check();
        _checkLocationChoice();
      }

      void beforeWrite() {
        check();
        checkRenewal?.call();
        final wait = _lateOpenVpnWait(accountId, deviceId);
        if (wait > 0) {
          final failure = _openVpnRequestsHeld(wait);
          held = failure;
          throw failure;
        }
      }

      // A server deadline belongs to the device, even when a stop has
      // cancelled the command. Record it before the IP attempt checks ownership.
      Future<OpenVpnActivation> rememberDeadline(
        Future<OpenVpnActivation> request,
      ) async {
        try {
          return await request;
        } on ApiFailure catch (error) {
          if (identical(error, held)) rethrow;
          final seconds = error.retryAfterSeconds ?? 0;
          if (seconds > 0 &&
              (error.statusCode == 429 || _renewalUnderWay(error))) {
            if (isConnecting &&
                !identical(command, _connectionOwner) &&
                (profile?.userId, currentDeviceId) == (accountId, deviceId) &&
                seconds >= _lateOpenVpnWait(accountId, deviceId)) {
              _lateOpenVpnDelay = (
                account: accountId,
                device: deviceId,
                seconds: seconds,
                clock: Stopwatch()..start(),
              );
            }
            await _deferOpenVpnRequests(accountId, deviceId, seconds);
          }
          rethrow;
        }
      }

      Future<OpenVpnActivation> send(bool ipv6) {
        var afterUnauthorized = false;
        return _authorized((access) async {
          // A 401 followed by an access rotation invokes this callback twice.
          // Only a renewal has a resend budget or a deadline.
          if (afterUnauthorized) beforeWrite();
          if (beforeRenewal != null) await beforeRenewal();
          beforeWrite();
          afterUnauthorized = renew;
          final issue = renew
              ? _api.renewOpenVpnProfile
              : _api.createOpenVpnProfile;
          Future<OpenVpnActivation> request() => issue(
            token: access,
            deviceId: deviceId,
            csrPem: key,
            requestIpv6: ipv6,
          );
          return rememberDeadline(
            answerWait == null
                ? ApiRequestDeadline.guarded(request, beforeWrite: beforeWrite)
                : ApiRequestDeadline.run(
                    answerWait,
                    request,
                    beforeWrite: beforeWrite,
                  ),
          );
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
        if ((error.statusCode, error.code) !=
            (409, 'openvpn_profile_revoked')) {
          rethrow;
        }
        await _cleanOpenVpnRevocation(
          context,
          OpenVpnRevocationResult(
            accountId: accountId,
            deviceId: deviceId,
            csrSha256: sha256.convert(utf8.encode(key)).toString(),
          ),
        );
        context.check();
        throw const _OpenVpnRevocationHandled();
      }
    }

    try {
      return (activation: await activate(csr, renewal), renewal: renewal);
    } on ApiFailure catch (error) {
      context.check();
      if ((error.statusCode, error.code) != (409, 'openvpn_renewal_expired')) {
        rethrow;
      }
    }
    final fresh = await _tunnel.getOrCreateOpenVpnCsr(
      accountId: accountId,
      deviceId: deviceId,
      renewal: true,
      replacePending: true,
    );
    context.check();
    onReplacePending?.call();
    return (activation: await activate(fresh, true), renewal: true);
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

  /// An API delay still holds this device. Show the remaining wait using
  /// the rate-limit message and do not send a new request.
  static ApiException _openVpnRequestsHeld(int seconds) => ApiException(
    statusCode: 429,
    errorCode: 'rate_limited',
    retryAfterSeconds: seconds,
  );

  // Cancelling a tap releases its waits without cancelling the shared
  // background registration or the other profiles being prepared.
  SessionOperation? _connectionOwner;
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

  SessionOperation _beginConnectionWork() {
    final owner = SessionOperation();
    _connectionOwner = owner;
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

  void _releaseConnectionWork() {
    _ordinaryChoice = null;
    _connectionOwner?.invalidate();
    _connectionOwner = null;
    _lateOpenVpnDelay = null;
    _interruptedRenewal = null;
    _announceAppRequest(false);
    // Native code says `connected` before it answers the start: a tunnel
    // proven during this work had its stealth entries left to now, when
    // they are past their refresh date (never during a disconnection).
    if (tunnelState.phase == VpnRuntimePhase.connected && !isDisconnecting) {
      _refreshStealthAfterConnection();
    }
  }

  AppNotice? notice;
  bool isInitializing = true;
  bool isLoadingLocations = false;
  bool isLoadingDevices = false;
  // The authentication attempt in flight, if any: its owner is the attempt.
  Object? _authenticationOwner;
  Object? _deletionOwner;
  _RegisteredDeletion? _registeredDeletion;
  _DeletionDoubt? _deletionDoubt;
  int _authenticationGeneration = 0;
  bool get _isAuthenticating => _authenticationOwner != null;
  bool get isAuthenticating => _isAuthenticating || _hasPendingProviderIntent;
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

  void _finishAuthentication(Object owner, {bool notify = false}) {
    if (!_ownsAuthentication(owner)) return;
    _authenticationOwner = null;
    if (notify) notifyListeners();
  }

  bool get isConnecting => _connectionOwner != null;

  // Older widget fixtures simulate a busy controller without running a tunnel.
  @visibleForTesting
  set isConnecting(bool value) {
    if (value == isConnecting) return;
    if (value) {
      _beginConnectionWork();
    } else {
      _releaseConnectionWork();
    }
  }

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
  // Identity work includes a connection owner and every device revocation.
  bool get _canChangeVpnSetup =>
      !_disposed &&
      !isInitializing &&
      !isAuthenticating &&
      !isRestoringAccount &&
      _identityWorkIdle &&
      !isDisconnecting &&
      !isLocationMigrationLocked;
  bool get canSelectProtocol => _canChangeVpnSetup && !isTunnelActive;
  bool get canCancelConnectionAttempt =>
      _canInterruptStart &&
      (isConnecting ||
          isChangingLocation ||
          tunnelState.phase == VpnRuntimePhase.authorizing ||
          tunnelState.phase == VpnRuntimePhase.preparing ||
          tunnelState.phase == VpnRuntimePhase.connecting);

  // Following an existing migration also owns connection work, but does
  // not start a tunnel or invalidate the outcome of an explicit stop.
  bool get _startingTunnel =>
      isChangingLocation ||
      (isConnecting && identical(_connectionOwner, _tunnelAttemptOwner));

  /// The phase the connection card shows. Native code reports its first phase
  /// only once the API and identity steps are done (up to seconds with
  /// OpenVPN), while the button already offers Cancel. Until then an attempt
  /// this controller started shows « Préparation » instead of a stale
  /// « Déconnecté » or the previous attempt's error. Any phase native code
  /// reports wins, so the card never claims a tunnel it has not reported.
  VpnRuntimePhase get presentedTunnelPhase {
    if (isConnected && _checkingTunnelSample) return VpnRuntimePhase.connecting;
    final VpnRuntimePhase phase = tunnelState.phase;
    if (!canCancelConnectionAttempt || !_startingTunnel) return phase;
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
            _capacityRejectedLocations.containsKey(selected.id) ||
            (_catalogueLoaded && _listed(selected.id) == null));
  }

  VpnDevice? get currentDevice =>
      _deviceFromSnapshot(deviceList, currentDeviceId);

  VpnDevice? _deviceFromSnapshot(DeviceList snapshot, String? deviceId) {
    if (deviceId == null) return null;
    for (final device in snapshot.devices) {
      if (device.deviceId == deviceId) return device;
    }
    return null;
  }

  /// The notice of the last device list read, while it is shown and that read
  /// failed.
  AppNotice? get deviceListFailure => _isShown(_devicesFailure) ? notice : null;
  bool get showingLocationsFailure => _isShown(_locationsFailure);

  Future<void> initialize() async {
    final SessionOperation operation = _sessionOperation;
    isInitializing = true;
    notifyListeners();
    try {
      unawaited(_initializeDiagnostics());
      unawaited(loadExcludedApps());
      await reloadFavoriteLocations();
      operation.check();
      await _enrollment.load();
      operation.check();
      final savedLocation = await _restoreStartupPreferences(operation);
      operation.check();
      final revision = _tunnelStateRevision;
      final restoredState = await _safe(_tunnel.getState());
      operation.check();
      // A newer event can end or replace the tunnel during the startup read.
      if (restoredState != null && revision == _tunnelStateRevision) {
        // An iOS attempt may first be proven in the snapshot, before its
        // event. The persisted start also deduplicates the reverse order.
        if (restoredState.connectedAt != null || restoredState.isReconnecting) {
          _noteTunnelForReview(tunnelState, restoredState);
        }
        _dropConnectionsOnTunnelEntry(restoredState);
        tunnelState = restoredState;
        _updateTunnelPresentation();
      }
      await refreshSystemProtection(notify: false);
      operation.check();
      final pending = sessionTermination ?? tunnelState.sessionTermination;
      if (pending?.sessionExpired == true) _sessionExpired = true;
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
      // published after it. The startup page lasts the longer of the two
      // requests, but a catalogue that stays silent does not hold it: the
      // answer is then published on the page shown.
      final publishCatalogue = _startStartupCatalogue(savedLocation);
      try {
        if (!await _restoreStoredSession(operation)) return;
      } finally {
        final published = _startupCatalogue = publishCatalogue().whenComplete(
          () => _startupCatalogue = null,
        );
        await published.timeout(const Duration(seconds: 2), onTimeout: () {});
      }
      if (_session == null && pending?.isComplete == true && _sessionExpired) {
        _showSessionExpiredNotice();
      }
    } on SessionOperationCancelled {
      // The shared session termination already owns the UI.
    } finally {
      // Guest renewal can replace the account operation while the public
      // catalogue is pending. Only disposal or termination retires startup.
      if (!_disposed && isInitializing) {
        isInitializing = false;
        // Only now can the current error be shown, or queued behind an API
        // or storage notice that replaced it during startup.
        if (sessionTermination == null) _noticeNativeError(tunnelState);
        notifyListeners();
        // A tunnel the app finds running may hold a certificate due.
        unawaited(_renewDueOpenVpnCertificate());
      }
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
    _notifyChanges(syncAccount: false);
  }

  Locale? _supportedLocale(String? value) => AppLanguages.parse(value);

  Future<void> _syncNotificationLocale() async {
    if (!PlatformFeatures.supportsVpnNotifications) return;
    final VpnNotificationLocaleGateway? localized =
        _capability<VpnNotificationLocaleGateway>(_tunnel);
    if (localized != null) {
      await _safe<void>(
        localized.setNotificationLocale(locale?.toLanguageTag()),
      );
    }
  }

  // During a connection, an older success can still remove a protocol if the
  // newer request failed or is still pending. Never replace a newer success,
  // reselect a destination, or give this response ownership of the spinner.
  bool _publishConnectionCatalogue(
    List<Location> received,
    int generation,
    int capacityGeneration,
    String? locationId,
  ) {
    final choosing = isChangingLocation || _ordinaryChoice != null;
    if (generation != _locationsRefreshGeneration &&
        (!choosing || generation <= _publishedCatalogueGeneration)) {
      return false;
    }
    _setCatalogue(
      _filterCapacityRejections(received, capacityGeneration),
      generation: generation,
    );
    if (choosing && selectedLocation?.id == locationId) {
      selectedLocation = _listed(locationId) ?? selectedLocation;
    }
    return true;
  }

  // The catalogue is public. Device limits follow the session, including
  // its renewed access, and end with it. Manual refresh remains available.
  void _delayListRetry(ApiFailure failure, {required bool devices}) {
    if (failure.statusCode != 429) return;
    final until = DateTime.now().add(
      Duration(seconds: failure.retryAfterSeconds ?? 60),
    );
    if (devices) {
      _devicesRetry = until;
    } else {
      _locationsRetry = until;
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
    if (_disposed ||
        !operation.isCurrent ||
        (quiet && (_locationsRetry?.isAfter(DateTime.now()) ?? false))) {
      return;
    }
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
      if (_disposed || !operation.isCurrent) return;
      if (generation != _locationsRefreshGeneration) {
        final published = _publishConnectionCatalogue(
          received,
          generation,
          capacityGeneration,
          selectedLocation?.id,
        );
        if (published && notify) notifyListeners();
        return;
      }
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
    } on ApiFailure catch (error) {
      if (!isCurrent()) return;
      _delayListRetry(error, devices: false);
      if (!quiet) _locationsFailure = _showListFailure(error);
    } finally {
      if (isCurrent()) {
        isLoadingLocations = false;
        if (notify) notifyListeners();
      }
    }
  }

  // Every catalogue this controller publishes: an empty one, whatever emptied
  // it, is not a loaded catalogue.
  void _setCatalogue(List<Location> value, {int? generation}) {
    _locationsRetry = null;
    _publishedCatalogueGeneration = generation ?? _locationsRefreshGeneration;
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

  Location? _listed(String? id) {
    if (id == null) return null;
    for (final location in locations) {
      if (location.id == id) return location;
    }
    return null;
  }

  void _publishLocations(
    List<Location> received, {
    required int capacityGeneration,
    required int selectionGeneration,
    required String? savedLocation,
    required bool keepSelection,
  }) {
    _setCatalogue(_filterCapacityRejections(received, capacityGeneration));
    if (_catalogueLoaded && _isShown(_locationsFailure)) notice = null;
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
    // Keep an explicit newer choice or an in-flight target even when omitted.
    // Falling back to another country could otherwise move a registered device.
    final preferred = _listed(preferredId);
    if (preferred != null) {
      selectedLocation = preferred;
    } else if (!selectionChanged && !keepSelection) {
      selectedLocation = registered == null
          ? locations.firstOrNull
          : _listed(registered.id) ?? _keep(registered);
    }
    if (_recoveredLocationPending && selectedLocation != null) {
      _recoveredLocationPending = false;
      return;
    }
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
    request.ignore();
    // The restoration does not start a second request meanwhile.
    isLoadingLocations = true;
    return () async {
      if (_disposed) return;
      // Taken after the restoration: a session end or a new guest scope
      // meanwhile does not drop this public catalogue.
      final SessionOperation operation = _sessionOperation;
      final int generation = ++_locationsRefreshGeneration;
      bool isCurrent() =>
          !_disposed && generation == _locationsRefreshGeneration;
      isLoadingLocations = true;
      try {
        final List<Location> received = await request;
        // A connection asked meanwhile reads another one: this answer still
        // serves the same session, but never replaces a newer one.
        if (!isCurrent() &&
            (!operation.isCurrent ||
                generation <= _publishedCatalogueGeneration)) {
          return;
        }
        _publishLocations(
          received,
          capacityGeneration: capacityGeneration,
          selectionGeneration: selectionGeneration,
          savedLocation: savedLocation,
          keepSelection: keepSelection,
        );
      } on ApiFailure catch (error) {
        if (isCurrent()) _delayListRetry(error, devices: false);
        // The restoration's notice, or the end that cleared it, wins as it
        // did when this failure was reported first.
        if (isCurrent() &&
            notice == null &&
            terminationGeneration == _terminationGeneration) {
          _locationsFailure = _showListFailure(error);
        }
      } catch (_) {
        // Like a failure: a later restoration, resume or refresh loads it.
      } finally {
        if (isCurrent()) isLoadingLocations = false;
        // A session ended or replaced meanwhile leaves no later notify: a
        // home admitted while this request was pending repaints here.
        if (!_disposed) notifyListeners();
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
    reload.ignore();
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
    if (_session != null && _separateLogin) {
      return _signInSeparately(
        email: email,
        password: password,
        onCredentialsAccepted: onCredentialsAccepted,
        confirmChallenge: confirmChallenge,
      );
    }
    return _authenticateEmail(
      (owner, operation) => _emailLogin(
        email: email,
        password: password,
        confirm: confirmChallenge,
        owner: owner,
        operation: operation,
      ),
      onCredentialsAccepted,
      verificationNeeded: false,
    );
  }

  /// [onCredentialsAccepted]: as for [signIn], once the account is created.
  Future<bool> register(
    RegisterAccountRequest request, {
    VoidCallback? onCredentialsAccepted,
  }) => _authenticateEmail(
    (_, _) => _api.register(request),
    onCredentialsAccepted,
    verificationNeeded: true,
  );

  bool get canSwitchForRestore =>
      !canRestoreWithFreshGuestCredential ||
      !isSignedIn ||
      _canSwitchForRestore;

  bool get _separateLogin =>
      profile?.isGuest == true ||
      profile?.profileRedacted == true ||
      (canRestoreWithFreshGuestCredential && _canSwitchForRestore);

  bool get _authenticationBlocked =>
      _disposed || isAuthenticating || isGuestActionBusy;

  // Both entry points own the same session scope. Only a separate sign-in
  // from a guest account first ends another session.
  Future<bool> _authenticateEmail(
    Future<AuthSession?> Function(Object, SessionOperation) authenticate,
    VoidCallback? onCredentialsAccepted, {
    required bool verificationNeeded,
  }) async {
    if (_authenticationBlocked ||
        sessionTermination != null ||
        _session != null) {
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
        final session = await authenticate(authenticationOwner, operation);
        operation.check();
        if (session == null) return false;
        onCredentialsAccepted?.call();
        final restored = await _setSession(
          session,
          verificationNeeded: verificationNeeded,
          verificationEmailUnsent:
              session is RegistrationResult && !session.verificationEmailSent,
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
        _finishAuthentication(authenticationOwner, notify: true);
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
    if (_authenticationBlocked || sessionTermination != null) return false;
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
      _finishAuthentication(owner, notify: true);
    }
  }

  ({SessionOperation operation, Future<void> request})? _verificationResend;
  // Even a generic failure (e.g. rate_limited) belongs to this resend only.
  WeakReference<AppNotice>? _verificationFailure;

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
      _verificationFailure = null;
      notice = null;
      notifyListeners();
      operation.check();
      if (_accessDueForRenewal && !await _renewAccessForOperation()) return;
      operation.check();
      try {
        await _authorized(
          (access) => ApiRequestDeadline.guarded(
            () => _api.resendVerification(access),
            beforeWrite: operation.check,
          ),
          check: operation.check,
        );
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
        // A resume may have confirmed the address while this response was
        // in flight. Preserve any newer notice, including a session failure.
        if (profile?.hasVerifiedEmail == true && !mayNeedEmailVerification) {
          return;
        }
        _setApiFailureNotice(error);
        if (notice case final shown?) {
          _verificationFailure = WeakReference(shown);
        }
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

  // Only the latest read may publish. Connection still consumes its own
  // checked result, and restoration publishes only after account admission.
  bool Function() _beginDeviceRead(SessionOperation operation) {
    final generation = ++_devicesRefreshGeneration;
    isLoadingDevices = true;
    return () =>
        !_disposed &&
        operation.isCurrent &&
        generation == _devicesRefreshGeneration;
  }

  void _invalidateDeviceRead() {
    _devicesRefreshGeneration++;
    isLoadingDevices = false;
  }

  void _finishDeviceRead(bool Function() ownsList, {bool notify = true}) {
    if (!ownsList()) return;
    isLoadingDevices = false;
    if (notify) notifyListeners();
  }

  // A missing list at account admission is not a confirmed empty list.
  // A local mutation supersedes earlier reads, but says nothing about the
  // freshness of other rows, the limit, or the identity of this handset.
  void _applyDeviceChange(List<VpnDevice> devices) {
    _invalidateDeviceRead();
    deviceList = DeviceList(
      limit: deviceList.limit,
      devices: List.unmodifiable(devices),
    );
  }

  void _publishDeviceList(DeviceList? received) {
    deviceList = received ?? const DeviceList(limit: 2, devices: []);
    _deviceListKnown = received != null;
    deviceListMayBeOutdated = received == null;
    if (received != null) {
      _devicesRetry = null;
      _devicesDoubtful = false;
    }
  }

  Future<DeviceList> _refreshDevicesForConnection({
    _MigrationContext? migrationContext,
  }) async {
    final SessionOperation operation = _sessionOperation;
    operation.check();
    migrationContext?.check();
    final ownsList = _beginDeviceRead(operation);
    notifyListeners();
    try {
      final DeviceList received = await _authorized(_api.listDevices);
      operation.check();
      migrationContext?.check();
      if (ownsList()) {
        _publishDeviceList(received);
        if (_isShown(_devicesFailure)) notice = null;
      }
      // Connection admission uses its own checked snapshot; a newer UI refresh
      // may own publication without changing this operation's input mid-flight.
      return received;
    } on ApiFailure catch (error) {
      if (ownsList()) {
        _delayListRetry(error, devices: true);
        deviceListMayBeOutdated = true;
      }
      rethrow;
    } finally {
      _finishDeviceRead(ownsList);
    }
  }

  /// [quiet]: a read nobody asked for, whose failure is not shown.
  Future<void> _refreshDevices({bool quiet = false}) async {
    if (quiet && _delayDevices) return;
    if (_accessDueForRenewal && !await _renewAccessForOperation()) return;
    final SessionOperation operation = _sessionOperation;
    if (_disposed || !operation.isCurrent) return;
    try {
      if (token == null) return;
      final ownsList = _beginDeviceRead(operation);
      notifyListeners();
      try {
        final DeviceList received = await _authorized(_api.listDevices);
        operation.check();
        if (!ownsList()) return;
        final previous = currentDevice;
        _publishDeviceList(received);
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
        if (!ownsList()) return;
        _delayListRetry(error, devices: true);
        deviceListMayBeOutdated = true;
        if (quiet) return;
        _devicesFailure = _showListFailure(error);
      } finally {
        _finishDeviceRead(ownsList);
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
    _locationReadPending = false;
    _recoveredLocationPending = false;
    _preferredLocationId = location.id;
    _locationSelectionGeneration++;
    // Another location is another occasion to ask for stealth entries.
    _stealth?.unavailableDevices.clear();
    _prepareProfilesInBackground();
    // A provisional move must not outlive the unanswered registration
    // it replaces. Commit this choice together with its first binding.
    final change = _locationChangeOperation;
    if (change != null && _firstRegistration != null) {
      change.saveLocationOnBinding = true;
      notifyListeners();
      return;
    }
    await _persistUiPreference(
      'location',
      () => _preferences.writeSelectedLocation(location.id),
    );
  }

  Future<void> resumeLocationMigration() async {
    if (_accessDueForRenewal && !await _renewAccessForOperation()) return;
    if (!_sessionOperation.isCurrent ||
        needsStopConfirmation ||
        !_migrationWorkIdle ||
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
    if (preference != protocolPreference) _interruptedRenewal = null;
    _protocolReadPending = false;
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
    if ((_connectionChoicesPending || _recoveredLocationPending) &&
        !await _retryConnectionChoices()) {
      return;
    }
    await _connectWithRetry();
  }

  // A renewed guest and a recovered destination share one retry, even if the
  // second attempt encounters the other condition.
  Future<void> _connectWithRetry({
    _LocationChangeOperation? locationChange,
  }) async {
    if (await _connect(locationChange: locationChange)) {
      await _connect(locationChange: locationChange, retry: true);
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

  // Authorization and preparation can outlive the account snapshot taken
  // when the user tapped. Check the latest profile before a start.
  UserProfile _checkVpnAccess() {
    final current = profile;
    if (current == null) throw const SessionOperationCancelled();
    if (current.canUseVpn) return current;
    if (_unconfirmedAddress(current) && !_billing.purchaseAllowed) {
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
    throw const SessionOperationCancelled();
  }

  /// Retry once after a guest renewal or a corrected destination.
  Future<bool> _connect({
    _LocationChangeOperation? locationChange,
    bool retry = false,
  }) => ConnectionTiming.run('connection', () async {
    if (_guestSessionNearExpiry &&
        !await _renewGuestForConnection(allowCache: true)) {
      return false;
    }
    if (isDisconnecting ||
        needsStopConfirmation ||
        isStartingLocationMigration ||
        !identical(locationChange, _locationChangeOperation) ||
        openVpnRevocation != null) {
      return false;
    }
    final operation = _sessionOperation;
    var guestRenewed = false;
    var attemptEpoch = -1;
    try {
      locationChange?.check();
      operation.check();
      if (amneziaRenewalRequired) return false;
      final protocol = selectedProtocol;
      final amnezia = protocol == VpnProtocol.amneziaWg;
      final wireGuard = protocol == VpnProtocol.wireGuard;
      bool refuse(AppNotice shown) {
        notice = shown;
        notifyListeners();
        return false;
      }

      if (!isSignedIn) return refuse(_controllerNotice('vpn_sign_in_required'));
      if (deviceCleanupPending) return refuse(_DeviceCleanup.notice);
      if (deviceSignInRequired &&
          (_deviceGone || identical(_deviceRemovedIn, operation.lineage))) {
        return refuse(
          const AppNotice(
            titleKey: 'settings.account',
            messageKey: 'guest.profileUnavailable',
          ),
        );
      }
      final activeProfile = _checkVpnAccess();
      if (isIdentityBusy ||
          tunnelState.phase == VpnRuntimePhase.disconnecting) {
        return false;
      }
      // Capture the signed-in pair before the catalogue read can suspend.
      final activeSession = _identityOf(_session)!;
      if (selectedLocation == null) await _readCatalogueForAttempt(operation);
      final location = selectedLocation;
      if (location == null) return false;
      _checkLocationChoice();
      if (!location.supports(protocol) || (amnezia && !amneziaProposable)) {
        return refuse(_controllerNotice('protocol_unavailable_at_location'));
      }
      if (locationMigration case final migration?
          when migration.targetLocationId != location.id) {
        return refuse(
          _controllerNotice(
            'location_migration_pending',
            arguments: {'target': _migrationTargetLabel()},
          ),
        );
      }

      final prepared = _preparedGateway != null;
      final owner = _tunnelAttemptOwner = _beginConnectionWork();
      if (locationChange == null) {
        _ordinaryChoice = (target: location, protocol: protocol);
      }
      final attempt = _networkAttempt();
      attemptEpoch = _networkAttemptEpoch;
      _MigrationContext? migration;
      void check() => _checkAttempt(operation, attempt, migration);

      _clearNoticeForAttempt();
      notifyListeners();
      try {
        // The tap already owns Cancel, even during preparation or renewal.
        attempt.check();
        if (_profilePreparation != null) {
          await _joinProfilePreparation(attempt, location);
          attempt.check();
        }
        if (_accessDueForRenewal) {
          if (!await _renewAccessForOperation()) return false;
          attempt.check();
        }
        if (amnezia && !prepared) _checkAmneziaRetry();
        await _prepareTunnelRequest(activeProfile.userId);
        check();
        _checkLocationChoice();
        if (prepared &&
            await _connectPrepared(activeProfile, location, attempt)) {
          return false;
        }
        attempt.check();
        // Never release or move a profile while its POST is deferred.
        _checkEnrollment(activeProfile.userId, location.id);
        if (amnezia && prepared) _checkAmneziaRetry();
        await _refreshIpCapability(attempt, location.id, amnezia: amnezia);
        attempt.check();
        _checkLocationChoice();
        final preparation = await _prepareLocationForConnection(
          activeProfile: activeProfile,
          session: activeSession,
          location: _listed(location.id) ?? location,
          protocol: protocol,
          networkAttempt: attempt,
        );
        check();
        if (!preparation.ready) return false;
        migration = preparation.context;
        migration?.check();
        migration?.connectionOwner = owner;

        _checkLocationChoice();
        await _stopActiveTunnelBeforeChange();
        check();
        await _requestVpnPermission(check);
        check();
        _checkLocationChoice();
        _checkVpnAccess();
        // At most one key replacement and one OpenVPN release, in either order.
        final recovered = <String>{};
        const revoked = 'device_identity_revoked';
        while (true) {
          try {
            if (amnezia) {
              await _activateAmnezia(
                activeProfile,
                attempt,
                migration,
                missingDevice: preparation.missingDevice,
                hadProfile: _hasAmnezia(preparation.amneziaDevice),
                registersFirst: preparation.registersFirst,
              );
            } else {
              final start = wireGuard ? _connectWireGuard : _connectOpenVpn;
              await start(activeProfile.userId, location, attempt, preparation);
            }
            check();
            return false; // Native state alone confirms a working tunnel.
          } on ApiFailure catch (error) {
            check();
            final code = error.code;
            if (amnezia) {
              if (code == revoked) {
                await _noteAmneziaKeyRevoked(
                  operation,
                  activeProfile.userId,
                  migrationContext: migration,
                  networkAttempt: attempt,
                );
              }
              rethrow;
            }

            // Only a removed device may replace a revoked AmneziaWG key.
            final removed = code == revoked && currentDevice == null;
            if (preparation.amneziaDevice != null ||
                hasAmneziaProfile ||
                (_amneziaKeyRevoked && !removed) ||
                !recovered.add(code)) {
              rethrow;
            }
            switch (code) {
              case revoked:
                // The service already revoked the identity. No DELETE.
                await _replaceRevokedLocalIdentity(
                  activeProfile.userId,
                  networkAttempt: attempt,
                  migrationContext: migration,
                );
              case 'device_location_locked'
                  when wireGuard && currentDeviceId != null:
                if (_api is AmneziaApiRepository) {
                  // A concurrent sibling attachment can also explain a 409.
                  final latest = await _refreshDevicesForConnection(
                    migrationContext: migration,
                  );
                  check();
                  final device = _deviceFromSnapshot(latest, currentDeviceId);
                  if (_activeOpenVpn(device) == null ||
                      _hasAmnezia(device) ||
                      hasAmneziaProfile) {
                    rethrow;
                  }
                }
                await _releaseOpenVpnForWireGuard(
                  activeProfile: activeProfile,
                  targetLocationId: location.id,
                  networkAttempt: attempt,
                  migrationContext: migration,
                );
              case 'device_limit'
                  when recovered.contains(revoked) && !activeProfile.isGuest:
                throw const _ControllerFailure('revoked_identity_device_limit');
              default:
                rethrow;
            }
            check();
          }
        }
      } on _OpenVpnRevocationHandled {
        // Cleanup owns its message; the next connection requires a new user action.
      } on _RegisteredElsewhere catch (found) {
        attempt.check();
        // Retry only listed destinations. Keep any other one for the next tap.
        final offered = _listed(found.location.id);
        selectedLocation = offered ?? _keep(found.location);
        return offered != null;
      } on ApiFailure catch (error) {
        check();
        guestRenewed = await _handleSessionFailure(
          error,
          operation,
          owner: owner,
          allowGuestRenewal: !retry,
        );
        check();
        final probe = _reachabilityProbe(error);
        final reachability = probe == null ? null : await probe;
        check();
        // Cached WireGuard starts or fails with its own notice.
        try {
          if (!prepared &&
              wireGuard &&
              await _connectCachedWireGuard(
                failure: error,
                reachability: reachability,
                accountId: activeProfile.userId,
                location: location,
                check: check,
              )) {
            return false;
          }
        } catch (failure) {
          check();
          _reportStartFailure(failure, protocol, cached: true);
          return false;
        }
        final suggestStealth =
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
        if (!_explainGuestRefusal(error) && (amnezia || hasAmneziaProfile)) {
          _explainAmneziaFailure(error, amnezia: amnezia);
          if (error.code
              case 'amneziawg_version_unsupported' || 'ipv6_unavailable') {
            await refreshLocations(quiet: true);
            check();
          }
        }
        await _refreshAfterCapacityFailure(error, location.id, check: check);
      } catch (failure) {
        check();
        _reportStartFailure(failure, protocol);
      } finally {
        if (operation.isCurrent && identical(owner, _connectionOwner)) {
          migration?.connectionOwner = null;
          _releaseConnectionWork();
          _syncTunnelMetricsTimer();
          _followLocationAfterAttempt();
          notifyListeners();
          if (_devicesDoubtful) _prepareProfilesInBackground();
        }
      }
      return false;
    } on SessionOperationCancelled {
      // A renewal retires this operation. A later command still wins.
      return guestRenewed &&
          !_disposed &&
          attemptEpoch == _networkAttemptEpoch &&
          locationChange?.isCurrent != false;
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

  void _reportStartFailure(
    Object failure,
    VpnProtocol protocol, {
    bool cached = false,
    bool offline = false,
  }) {
    switch (failure) {
      case SessionOperationCancelled() || VpnDisclosureCancelled():
        // "Not now" leaves the app usable without an error notice.
        return;
      case _ControllerFailure():
        _publishStartFailure(failure.code, _controllerFailureNotice(failure));
      case NativeVpnException():
        if (_startStoppedOutside(failure.code)) return;
        _publishStartFailure(
          failure.code,
          cached
              ? _nativeNotice(failure.code, protocol: protocol)
              : _startFailureNotice(failure.code, protocol),
        );
        // A cache miss or timeout already handled its own entries.
        if (!cached &&
            !offline &&
            failure.code == 'stealth_handshake_timeout') {
          _requestStealthAfterFailure();
        }
      default:
        _publishStartFailure(
          'tunnel_start_failed',
          offline
              ? _controllerNotice('tunnel_start_unexpected')
              : _controllerNotice(
                  'tunnel_start_unexpected',
                  diagnosticCode: 'APP-CONNECT · tunnel_start_unexpected',
                ),
        );
    }
  }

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
    // Cancelling the change already retires the network attempt and its owner.
    if (cancelPendingConnection) _cancelLocationChange();
    _disconnectsInFlight++;
    try {
      if (cancelPendingConnection) notifyListeners();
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
          final gateway = userRequested ? _protectionGateway : null;
          const limit = Duration(seconds: 15);
          if (gateway == null) {
            await _tunnel.disconnect().timeout(limit);
          } else {
            await gateway.disconnectByUser().timeout(limit);
          }
          _tunnelStopped = Stopwatch()..start();
          _dropTunnelConnections();
          operation.check();
          if (gateway == null) {
            tunnelState = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
          } else {
            final snapshot = await _readTunnelSnapshot();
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
    // The last frame can still offer Cancel after a start or a deferred
    // renewal. Withdraw the restart even when no tunnel remains to stop.
    if (!_canInterruptStart) return;
    _interruptedRenewal = null;
    if (isConnected) await requestUserDisconnect();
  }

  VpnSystemProtectionGateway? get _protectionGateway =>
      _capability<VpnSystemProtectionGateway>(_tunnel);

  bool get _stoppingTunnel =>
      isDisconnecting || tunnelState.phase == VpnRuntimePhase.disconnecting;

  bool get _canInterruptStart =>
      !_disposed && _sessionOperation.isCurrent && !isDisconnecting;

  /// Internal stops bypass Android's optional handoff to VPN settings.
  Future<void> requestUserDisconnect() async {
    // Capture before cancellation releases our own connection work.
    final ownAttempt = canCancelConnectionAttempt;
    final stopping = _stoppingTunnel;
    final useSettings = supportsSystemProtectionSettings;
    if (stopping || useSettings) _cancelLocationChange();
    if (stopping) return;
    // The welcome screen may need to stop a VPN host after sign-out.
    _ensureAnonymousGuestScope();
    final wasConnected = isConnected;
    // On iOS a start may be accepted before its first state event.
    var forceStop = PlatformFeatures.isIos && ownAttempt;
    if (useSettings) {
      final operation = _sessionOperation;
      final idle = tunnelState.phase == VpnRuntimePhase.idle;
      forceStop = idle && !ownAttempt;
      // Only a connected tunnel or our own pre-event start has reliable
      // flags. Let native decide on a stale idle, handshake or recovery.
      final checkFlags = wasConnected || (idle && ownAttempt);
      await refreshSystemProtection(notify: false);
      if (!operation.isCurrent) return;
      if (checkFlags && systemProtection.alwaysOn != false) {
        _reviewAfterStopInSettings = wasConnected;
        if (await openSystemVpnSettings()) return;
        // Some TV builds have no Settings. Stop in the app unless a second
        // tap or a different account already took over.
        _reviewAfterStopInSettings = false;
        if (!operation.isCurrent || _stoppingTunnel) return;
      }
    }
    await disconnect(userRequested: useSettings, forceNativeStop: forceStop);
    if (wasConnected) _afterUserStop();
  }

  Future<void> _prepareTunnelRequest(String accountId) =>
      ConnectionTiming.measure('prepare.native', () async {
        final gateway = _protectionGateway;
        if (gateway != null) {
          await gateway.prepareTunnelRequest(accountId: accountId);
        }
      });

  /// A failed handoff hides the settings hint, never a live tunnel.
  Future<bool> openSystemVpnSettings() async {
    if (!supportsSystemProtectionSettings) return false;
    try {
      await _protectionGateway!.openVpnSettings();
      return true;
    } catch (_) {
      if (!_disposed && !_vpnSettingsUnavailable) {
        _vpnSettingsUnavailable = true;
        notifyListeners();
      }
      return false;
    }
  }

  /// A local read on return from Settings. An unavailable status stays unknown.
  Future<void> refreshSystemProtection({bool notify = true}) async {
    if (!supportsSystemProtectionSettings) return;
    SystemVpnProtection protection;
    try {
      protection = await _protectionGateway!.getSystemVpnProtection();
    } catch (_) {
      protection = const SystemVpnProtection();
    }
    if (_disposed) return;
    tunnelState = tunnelState.copyWith(systemProtection: protection);
    if (notify) notifyListeners();
  }

  /// [hidden]: the app is no longer on screen. An inactive app (split
  /// screen, the notification shade over it) is still visible.
  void onAppPaused({bool hidden = true}) {
    _lifecycleRevision++;
    // Each state decides: hidden -> inactive is the app on screen again.
    _appInBackground = hidden;
    if (hidden) _timesHidden++;
    if (hidden && _unsavedReviewPrompt != null) _updateReviewPrompt();
    // A suspended app closes no idle connection: one kept until its return
    // may be dead, and the first request would wait for its whole timeout.
    if (hidden && PlatformFeatures.isIos) _dropTunnelConnections();
    if (!_disposed) _syncTunnelMetricsTimer();
    _billing.onAppPaused();
  }

  Future<void> onAppResumed() async {
    if (_disposed) return;
    final lifecycleRevision = ++_lifecycleRevision;
    _diagnosticResumeAt = DateTime.now();
    _diagnosticReconciliation = lifecycleRevision;
    _appInBackground = false;
    _publishTunnelPresentation();
    _syncTunnelMetricsTimer();
    final resumedOperation = _sessionOperation;
    final authenticationGeneration = _authenticationGeneration;
    final mayResumeGuest = !isAuthenticating;
    await _reconcileTunnelState();
    if (_diagnosticReconciliation == lifecycleRevision) {
      _diagnosticReconciliation = null;
      _publishTunnelPresentation();
    }
    if (_disposed) return;
    _afterReturnFromVpnSettings();
    // Authentication may start and finish during the snapshot or profile read.
    bool sameAccount() =>
        !isAuthenticating &&
        authenticationGeneration == _authenticationGeneration &&
        identical(resumedOperation, _sessionOperation);
    if (mayResumeGuest && !_storedSessionUnreadable && sameAccount()) {
      if (profile?.isGuest == true || profile?.profileRedacted == true) {
        if (!awaitingClaimedProfile &&
            (_identityOf(_session)?.guestLoginRequired == true ||
                _guestExpiresWithin(Duration.zero))) {
          await _renewGuestSession();
        } else {
          await refreshGuestAccount();
        }
      } else if (isSignedIn && _renewalStore != null) {
        await _refreshPersonalSessionOnResume();
      } else {
        final deferred = _guestRecoveryDeferredHere && profile == null;
        if ((deferred || _session == null) &&
            !isInitializing &&
            !isGuestActionBusy) {
          if (deferred) {
            await _retryGuestRecovery(asked: false);
            notifyListeners();
          } else {
            await _resumeGuestSession(_sessionOperation);
          }
        }
      }
    }
    // A registered profile may have gained access or confirmed its address.
    if (sameAccount() &&
        _personalSession &&
        (profile?.canUseVpn == false || mayNeedEmailVerification)) {
      unawaited(refreshGuestAccount());
    }
    // Started before the slower work below, which cannot hold or skip it.
    if (isSignedIn) _reloadCatalogueIfMissing(orKept: true);
    _refreshStealthInBackground(resumed: true);
    if (_preparedGateway != null && isSignedIn && !_deviceListKnown) {
      if (!_delayDevices) unawaited(refreshDevices());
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

  Future<VpnRuntimeState> _readTunnelSnapshot() =>
      _tunnel.getState().timeout(const Duration(seconds: 5));

  Future<void> _reconcileTunnelState() async {
    if (isInitializing || sessionTermination != null) return;
    final operation = _sessionOperation;
    final requestedFor = tunnelState;
    final connectionOwner = _connectionOwner;
    // A new event, attempt or newer read supersedes this snapshot.
    _tunnelSnapshotGeneration++;
    (int, int, int) revisions() =>
        (_tunnelStateRevision, _networkAttemptEpoch, _tunnelSnapshotGeneration);
    final requestedAt = revisions();
    try {
      final state = await _readTunnelSnapshot();
      if (!_disposed &&
          identical(operation, _sessionOperation) &&
          identical(requestedFor, tunnelState) &&
          identical(connectionOwner, _connectionOwner) &&
          requestedAt == revisions() &&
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
    final resuming =
        !amneziaOnly && deviceId == currentDeviceId && deviceCleanupPending;
    if (!resuming &&
        _accessDueForRenewal &&
        !await _renewAccessForOperation()) {
      return false;
    }
    final SessionOperation operation = _sessionOperation;
    // A guest renewal can change the operation, never the requested device
    // or the distinction between removing a profile and releasing a slot.
    bool sameTarget() =>
        identical(lineage, _sessionOperation.lineage) &&
        epoch == _deviceEpoch &&
        (!amneziaOnly || lastProfile == amneziaOnlyProfile);
    if (!sameTarget() ||
        !_canMutateIdentity ||
        (amneziaOnly &&
            (!canRevokeAmneziaProfile || currentDeviceId != deviceId))) {
      return false;
    }
    final activeProfile = profile!;
    var guestRenewed = false;
    try {
      final owner = _IdentityMutation(revokesDevice: true);
      _identityMutation = owner;
      notice = null;
      notifyListeners();
      try {
        final local = deviceId == currentDeviceId;
        final target = local ? _identityScope(deviceId) : null;
        void checkRemoval() {
          operation.check();
          target?.check();
          if (amneziaOnly &&
              (!hasAmneziaProfile ||
                  lastProfile != amneziaOnlyProfile ||
                  tunnelState.phase != VpnRuntimePhase.idle)) {
            throw const SessionOperationCancelled();
          }
        }

        if (target != null) {
          _cancelProfilePreparation();
          final guarded = amneziaOnly || hasAmneziaProfile;
          await disconnect();
          target.check();
          if (guarded && tunnelState.phase != VpnRuntimePhase.idle) {
            return false;
          }
        }
        if (amneziaOnly) {
          _checkAmneziaRetry();
          final devices = await _refreshDevicesForConnection();
          checkRemoval();
          if (!_hasAmnezia(_deviceFromSnapshot(devices, deviceId))) {
            return false;
          }
          await _markAmneziaRelease(
            operation,
            activeProfile.userId,
            identityContext: target,
          );
          target!.check();
        }

        Future<void> send() => _authorized(
          (access) => ApiRequestDeadline.guarded(
            () => amneziaOnly
                ? (_api as AmneziaApiRepository).revokeAmneziaProfile(
                    token: access,
                    deviceId: deviceId,
                  )
                : _api.revokeDevice(token: access, deviceId: deviceId),
            beforeWrite: checkRemoval,
          ),
          check: checkRemoval,
        );
        if (!resuming) {
          try {
            await (local ? _changingDevice(send) : send());
          } on ApiFailure catch (error) {
            operation.check();
            // An unanswered DELETE may have succeeded. A missing target
            // also contradicts the cached row. Neither authorizes a local
            // purge. A refusal before sending leaves the count unchanged.
            if (_writeUnconfirmed(error) ||
                error is ApiException &&
                    (error.statusCode == 404 || error.statusCode == 408)) {
              _markDeviceListOutdated();
            }
            rethrow;
          }
        }
        operation.check();
        target?.check();
        if (amneziaOnly && !lastProfile) {
          _removedAmneziaAt = (
            lineage,
            activeDeviceLocation?.id ?? selectedLocation?.id ?? '',
          );
          await (_tunnel as AmneziaNativeGateway).clearAmneziaIdentity(
            accountId: activeProfile.userId,
            deviceId: deviceId,
          );
          target!.check();
          _removeAmneziaMetadata(deviceId);
        } else {
          // The API removed this device, regardless of the next list read.
          _removeFromDevices(deviceId);
          if (target != null) {
            _deviceRemovedIn = lineage;
            if (activeProfile.isGuest) _noteGuestRefusal('guest.deviceRemoved');
            final cleanup = resuming
                ? _deviceCleanup!
                : _DeviceCleanup(lineage, deviceId);
            _deviceCleanup = cleanup;
            try {
              await _sessionWrite(
                operation,
                () => cleanup.clear(
                  userId: activeProfile.userId,
                  store: _sessionStore,
                  tunnel: _tunnel,
                  binding: target,
                ),
                identityContext: target,
              );
              target.check();
              currentDeviceId = null;
              _resetMigration();
            } on SessionOperationCancelled {
              rethrow;
            } catch (_) {
              target.check();
              notice = _DeviceCleanup.notice;
              return false;
            }
          }
        }
        if (local) _amneziaRenewalLineage = null;
        if (!resuming) await refreshDevices();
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
        _releaseIdentity(owner);
        if (operation.isCurrent) notifyListeners();
      }
    } on SessionOperationCancelled {
      // Only a successful guest renewal can hand this removal to its successor.
      if (!guestRenewed || !sameTarget()) return false;
    }
    return _revokeDeviceById(
      deviceId,
      afterGuestRenewal: true,
      amneziaOnly: amneziaOnly,
    );
  }

  // Connection work and device changes share the same exclusion rule.
  bool get _identityWorkIdle => !isIdentityBusy && !isChangingLocation;
  bool get _canMutateIdentity =>
      _sessionOperation.isCurrent && isSignedIn && _identityWorkIdle;

  bool _releaseIdentity(_IdentityMutation owner) {
    if (!identical(_identityMutation, owner)) return false;
    _identityMutation = null;
    return true;
  }

  Future<void> resetRevokedIdentity() async {
    final operation = _sessionOperation;
    if (_amneziaKeyRevoked || hasAmneziaProfile) return;
    if (!operation.isCurrent || !_identityWorkIdle) return;
    final owner = _identityMutation = _IdentityMutation();
    try {
      if (!isSignedIn) return;
      final account = profile!.userId;
      final target = _identityScope(currentDeviceId);
      await disconnect();
      target.check();
      try {
        await _replaceRevokedLocalIdentity(account);
        _releaseIdentity(owner);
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
      if (_releaseIdentity(owner) && operation.isCurrent) notifyListeners();
    }
  }

  // A manual reset and a replacement during activation must erase exactly
  // the same binding, in the same order. Only activation keeps an IP attempt.
  Future<void> _replaceRevokedLocalIdentity(
    String userId, {
    _MigrationContext? migrationContext,
    IpActivationAttempt? networkAttempt,
  }) async {
    final operation = _sessionOperation;
    final deviceId = currentDeviceId;
    final target = _identityScope(deviceId);
    void check() {
      if (networkAttempt == null) {
        target.check();
      } else {
        _checkAttempt(operation, networkAttempt, migrationContext);
      }
    }

    check();
    await _tunnel.clearAccountIdentity(
      accountId: userId,
      expectedDeviceId: deviceId,
    );
    target.check();
    check();
    await _sessionWrite(
      operation,
      () => _sessionStore.clearCurrentDeviceId(userId: userId),
      migrationContext: migrationContext,
      identityContext: target,
    );
    check();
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
      check();
    }
    currentDeviceId = null;
    networkAttempt
      ?..deviceId = null
      ..deviceEpoch = _deviceEpoch;
    _resetMigration();
    notice = null;
  }

  Future<void> renewOpenVpnProfile() => _renewOpenVpnProfile();

  Future<void> signOut() => _signOut();

  Future<void> _signOut({
    Object? authenticationOwner,
    _DeletedAccount? deletion,
  }) async {
    // Local logout cannot depend on provider availability. Invalidate pending
    // Google admission immediately; private recovery tickets remain if offline.
    final cancellations = Future.wait([
      if (_googleAuth.hasPendingIntent) _googleAuth.cancel(),
      if (_appleAuth?.hasPendingIntent == true) _appleAuth!.cancel(),
    ]);
    final String? oldToken = token;
    final Future<bool>? nativeLogout = _beginNativeLogout(
      deletion: deletion?.cause,
    );
    final Future<void> ending = _terminateSession(
      authenticationOwner: authenticationOwner,
      deletion: deletion,
    );
    cancellations.ignore();
    unawaited(_googleAuth.clearCredentialState());
    if (oldToken != null) {
      unawaited(_logoutRemotely(oldToken, nativeLogout: nativeLogout));
    }
    await ending;
    await cancellations;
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
        (session == null &&
            !_storedSessionUnreadable &&
            !_storedSessionReading)) {
      return null;
    }
    final operation = _sessionOperation;
    Future<bool> enqueue() => store.logoutSession(
      userId: owner?.userId,
      accessToken: session?.accessToken,
      deletion: deletion,
    );
    Future<bool> recoverUnreadableLogout() async {
      try {
        if (await enqueue()) return true;
      } catch (_) {
        // The store may have been unavailable for this read too.
      }
      if (_disposed || !identical(operation, _sessionOperation)) return false;
      return enqueue();
    }

    // When Dart has no access to send itself, retry the native queue once
    // before allowing the end to erase the stored session.
    final logout = session == null ? recoverUnreadableLogout() : enqueue();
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
  Future<void> retrySessionTermination({SessionTerminationResult? expected}) {
    // A late native answer can settle the cleanup before the retry button
    // disappears. That tap cannot start another end or affect a new session.
    if (_disposed ||
        sessionTermination == null ||
        (expected != null && !identical(expected, sessionTermination))) {
      return Future<void>.value();
    }
    return _terminateSession(abandoned: _sessionAbandoned, retry: true);
  }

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
    _DeletedAccount? deletion,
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
      _terminationDeletion ??= deletion;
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
    if (!retry) {
      _terminationDeletion = deletion;
      _terminationVoluntary = !abandoned && !expired;
    }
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
    // A new login must not wait for the lookup in the retired scope.
    _guestResumeTask = null;
    _identityOf(_session)
      ?..profileRefresh = null
      ..profileRefreshQueued = false;
    _guestActionOwner = null;
    _guestObservedAccess = null;
    _migrationRetry = null;
    _guestProfileReadFor = null;
    _guestHomeUserId = null;
    if (!abandoned) {
      _forgetGuestRecovery(
        keepLogin: _sessionExpired && !_terminationVoluntary,
      );
    }
    _storedSessionUnreadable = false;
    _storedReadOwner = null;
    _registeredSession = null;
    _offlineStart = null;
    _devicesRetry = null;
    // Cancellation releases connection work without rebinding a migration
    // because this session is already invalid.
    _cancelLocationChange();
    _invalidateListRefreshes();
    _identityMutation = null;
    _completedRevocations.clear();
    _forgetRevocation();
    _amneziaRenewalLineage = null;
    _amneziaRetry = null;
    _session = null;
    _accountRestorationOwner = null;
    _pendingVerificationNeeded = null;
    profile = null;
    currentDeviceId = null;
    _cancelProfilePreparation();
    _deviceListKnown = false;
    _removedAmneziaAt = null;
    _deviceRemovedIn = null;
    _guestRefusal = null;
    deviceListMayBeOutdated = false;
    deviceList = const DeviceList(limit: 2, devices: <VpnDevice>[]);
    mayNeedEmailVerification = false;
    isInitializing = false;
    _tunnelMetricsTimer?.cancel();
    _tunnelMetricsTimer = null;
    tunnelState = VpnRuntimeState(
      phase: VpnRuntimePhase.disconnecting,
      protocol: tunnelState.protocol,
      messageCode: 'session_ending',
    );
    _startupNativeNotice = null;
    _deferredNativeError = null;
    _shownNativeError = null;
    notice = _terminationDeletion?.notice;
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
    if (_terminationDeletion != null) SessionEndCause.deletedAccount,
    if (_sessionExpired) SessionEndCause.expired,
    if (_terminationDeletion?.guest == true)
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
    final causes = _requiredEndCauses;
    _sentEndCauses.addAll(causes);
    if (recovery != null) {
      // Native code retains the causes of the failed purge. Only this one
      // explicitly confirmed request may replace an unreadable envelope.
      return recovery.resetCorruptStorage();
    }
    if (store is! SessionEndCauseStore) {
      final result = await store.clearSession(
        expired: _sessionExpired || _sessionAbandoned,
      );
      if (_terminationDeletion?.guest == true && result.sessionCleared) {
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
        (store as SessionEndCauseStore).clearSessionFor(cause).ignore();
      }
    }
  }

  void _forgetGuestRecovery({bool keepLogin = false}) {
    _unclaimedPurchase = null;
    _billing.rememberUnclaimedPurchase(null);
    _freshRecoveryKey = null;
    // The guest's expiry after a confirmed conversion is precisely when
    // the welcome screen must still point to the personal account.
    if (!keepLogin ||
        _guestMessageSource != _GuestMessageSource.recovery ||
        !const {
          'guest.loginRequired',
          'guest.credentialRejected',
        }.contains(_guestMessage)) {
      _guestMessage = null;
    }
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
    if (_terminationDeletion case final deletion?) {
      notice = deletion.notice;
    } else if (result.isComplete && _sessionExpired) {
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
    _deferredNativeError = null;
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
    bool verificationEmailUnsent = false,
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
    _identityOf(session)!.verificationEmailUnsent = verificationEmailUnsent;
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
      if (!_storedSessionUnreadable && _guestRecoveryDeferredHere) {
        await _retryGuestRecovery(asked: true);
        _reloadCatalogueIfMissing();
        notifyListeners();
        return;
      }
      if (_storedSessionUnreadable || _connectionChoicesPending) {
        final owner = Object();
        final operation = _sessionOperation;
        _storedReadOwner = owner;
        notifyListeners();
        try {
          // A bound session can survive a failed preference read. Keep its
          // identity and any prior refusal while retrying only missing data,
          // even when renewal or /me will not reach the service.
          if (_connectionChoicesPending) {
            await _retryConnectionChoices();
            operation.check();
          }
          if (_storedSessionUnreadable) {
            await _restoreStoredSession(operation);
          } else {
            await _restoreAccount(
              verificationNeeded: _pendingVerificationNeeded,
              notify: false,
            );
          }
        } finally {
          if (identical(_storedReadOwner, owner)) {
            _storedReadOwner = null;
            _prepareAdmittedProfiles(operation);
            notifyListeners();
          }
        }
        // The reload itself checks disposal and may still be owed without
        // a profile read. An older operation must never trigger the new one.
        if (operation.isCurrent) _reloadCatalogueIfMissing();
        return;
      }
      await _restoreAccount(verificationNeeded: _pendingVerificationNeeded);
    } on SessionOperationCancelled {
      // Logout or another account owns the UI now.
    }
  }

  Future<void> _connectWireGuard(
    String accountId,
    Location location,
    IpActivationAttempt attempt,
    _LocationPreparation preparation,
  ) => ConnectionTiming.measure('wireguard.prepare_connect', () async {
    final SessionOperation operation = _sessionOperation;
    final migrationContext = preparation.context;
    void check() => _checkAttempt(operation, attempt, migrationContext);

    final (configuration, target) = await _ensureLogicalDevice(
      accountId,
      location,
      attempt,
      preparation,
    );
    check();
    await _settleVerificationReminder(
      operation,
      accountId,
      migrationContext: migrationContext,
      networkAttempt: attempt,
    );
    check();
    _showIpv4Fallback(attempt, dualStack: configuration.network.dualStack);
    // A fresh device or a completed move supersedes old prepared profiles.
    // Finish the secondary preparations here too, before native routing.
    final prepared = _preparedGateway;
    if (prepared != null) {
      _prepareProfilesInBackground(
        afterRegistration: true,
        ipv4Fallback: attempt.fellBack && !configuration.network.dualStack,
      );
      await _joinProfilePreparation(attempt, location);
      check();
      if (protocolPreference == ProtocolPreference.stealth) {
        await _stealthTransport(target: target, check: check);
        check();
      }
      if (_discardWithdrawnAmnezia(accountId, target.deviceId, location)
          case final discard?) {
        await discard;
        check();
      }
      _checkStartTarget(location);
      await prepared.connectPreparedProfile(
        accountId: accountId,
        deviceId: target.deviceId,
        locationId: location.id,
        preference: protocolPreference,
      );
      check();
      return;
    }
    final transport = await _stealthTransport(target: target, check: check);
    check();
    _checkStartTarget(location);
    if (transport == null) {
      await _tunnel.connectWireGuard(
        accountId: accountId,
        configuration: configuration,
        location: location,
      );
    } else {
      // A refusal of native code (stealth_entries_unavailable included)
      // ends the attempt: nothing is started in its place.
      await _stealthGateway!.connectWireGuardTransport(
        accountId: accountId,
        configuration: configuration,
        location: location,
        transport: transport,
      );
    }
    check();
  });

  Future<void> _connectOpenVpn(
    String accountId,
    Location location,
    IpActivationAttempt attempt,
    _LocationPreparation preparation,
  ) => ConnectionTiming.measure('openvpn.prepare_connect', () async {
    final SessionOperation operation = _sessionOperation;
    final migrationContext = preparation.context;
    _checkAttempt(operation, attempt, migrationContext);
    final (configuration, _) = await ConnectionTiming.measure(
      'device.ensure',
      () => _ensureLogicalDevice(accountId, location, attempt, preparation),
    );
    final deviceId = configuration.deviceId;
    _checkAttempt(operation, attempt, migrationContext);
    final context = _identityScope(
      deviceId,
      migrationContext: migrationContext,
    );
    void check() {
      _checkAttempt(operation, attempt, migrationContext);
      context.check();
    }

    try {
      final certificateStatus = await _tunnel.getOpenVpnCertificateStatus(
        accountId: accountId,
        deviceId: deviceId,
      );
      check();
      if (certificateStatus.retryAfterSeconds case final int wait) {
        throw _openVpnRequestsHeld(wait);
      }
      bool renews = certificateStatus.requiresRenewal;
      if (deviceId == preparation.deviceWithoutOpenVpn &&
          (certificateStatus.pendingRelease != null ||
              renews ||
              certificateStatus.phase != OpenVpnCertificatePhase.missing)) {
        // A DELETE with no reply can also have revoked a CSR whose first
        // certificate never arrived. Without a release marker such a CSR
        // must be replayed. Older installs may hold an unmarked certificate.
        final releaseId =
            certificateStatus.pendingRelease ??
            await _tunnel.markOpenVpnRelease(
              accountId: accountId,
              deviceId: deviceId,
            );
        check();
        await _tunnel.clearReleasedOpenVpnIdentity(
          accountId: accountId,
          deviceId: deviceId,
          releaseId: releaseId,
        );
        check();
        renews = false;
      }
      final String csr = await _tunnel.getOrCreateOpenVpnCsr(
        accountId: accountId,
        deviceId: deviceId,
        renewal: renews,
      );
      check();
      final (:activation, :renewal) = await _requestOpenVpnActivation(
        context: context,
        accountId: accountId,
        deviceId: deviceId,
        csr: csr,
        renewal: renews,
        networkAttempt: attempt,
      );
      check();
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
      _showIpv4Fallback(attempt, dualStack: activation.network.dualStack);
      await _settleVerificationReminder(
        operation,
        accountId,
        migrationContext: migrationContext,
        identityContext: context,
        networkAttempt: attempt,
      );
      check();
      _checkStartTarget(location);
      await _tunnel.connectOpenVpn(
        accountId: accountId,
        activation: activation,
        location: location,
        preserveExistingCertificate: migrationContext != null,
        renewal: renewal,
      );
      check();
    } catch (_) {
      context.check();
      rethrow;
    }
  });

  Future<(DeviceConfiguration, _StealthTarget)> _ensureLogicalDevice(
    String accountId,
    Location location,
    IpActivationAttempt attempt,
    _LocationPreparation preparation,
  ) async {
    final SessionOperation operation = _sessionOperation;
    final migrationContext = preparation.context;
    void check() => _checkAttempt(operation, attempt, migrationContext);

    check();
    final String publicKey = await _tunnel.getOrCreateWireGuardPublicKey(
      accountId: accountId,
    );
    check();
    final registration = await _wireGuardConfiguration(
      attempt,
      preparation.amneziaDevice,
      publicKey,
      location,
    );
    final configuration = registration.configuration;
    check();
    if (migrationContext?.deviceId case final expected?
        when configuration.deviceId != expected) {
      throw const _ControllerFailure('location_migration_device_changed');
    }
    final target = await _rememberDevice(
      accountId,
      configuration,
      location,
      publicKey: registration.publicKey,
      networkAttempt: attempt,
      migrationContext: migrationContext,
    );
    check();
    return (configuration, target);
  }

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
    if (_firstRegistration?.at.id == location.id &&
        selectedLocation?.id == location.id &&
        (_locationChangeOperation?.saveLocationOnBinding == true ||
            (_preferredLocationId != null &&
                _preferredLocationId != location.id))) {
      _preferredLocationId = location.id;
      await _persistUiPreference(
        'location',
        () => _preferences.writeSelectedLocation(location.id),
      );
      operation.check();
      networkAttempt.check();
    }
    final recoveredMove = _pendingMove;
    currentDeviceId = target.deviceId;
    networkAttempt.deviceId = currentDeviceId;
    networkAttempt.deviceEpoch = _deviceEpoch;
    // The slot belongs to this device as soon as the API accepts it. Its
    // visibility must not depend on a local write or on profile caching.
    _deviceRemovedIn = null;
    final wireGuard = location.supports(VpnProtocol.wireGuard);
    final profiles = currentDevice?.profiles ?? const <VpnProfile>[];
    _updateProfiles(target.deviceId, location, [
      for (final item in profiles)
        if (!wireGuard || item.protocol != VpnProtocol.wireGuard) item,
      if (wireGuard)
        const VpnProfile(protocol: VpnProtocol.wireGuard, status: 'active'),
    ]);
    await _sessionWrite(operation, () {
      networkAttempt.check();
      return _writeCurrentDevice(userId, target.deviceId, amneziaKey);
    }, migrationContext: migrationContext);
    if (recoveredMove != null &&
        _enrollment.moves.remove(recoveredMove) != null) {
      await _safe(_enrollment.save());
    }
    operation.check();
    migrationContext?.check();
    networkAttempt.check();
    final gateway = _preparedGateway;
    if (gateway != null && wireGuard) {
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

  // Shared by session tracking and the counter-only notification filter.
  static (DateTime?, VpnProtocol?, VpnTransport, String?) _routeOf(
    VpnRuntimeState state,
  ) => (state.connectedAt, state.protocol, state.transport, state.locationId);

  // iOS may replace a connected tunnel behind the same phase on suspension.
  void _dropConnectionsOnTunnelEntry(VpnRuntimeState next) {
    if (!next.isConnected && !next.isReconnecting) return;
    final sameRoute = _routeOf(tunnelState) == _routeOf(next);
    if (sameRoute && next.isConnected && isConnected) return;

    // Unknown status and in-place recovery can temporarily hide the proof
    // of an existing OpenVPN session. Never bridge an intervening stop,
    // a system start, a different route, or a missing native start time.
    final continuous =
        (isConnected || tunnelState.isReconnecting) &&
        !next.isSystemRestore &&
        next.protocol == VpnProtocol.openVpn &&
        next.connectedAt != null &&
        next.locationId != null &&
        sameRoute;
    if (!continuous) _tunnelSession++;
    if (next.isConnected) {
      // The setter covers entry from idle. Count an active path change too.
      if (isTunnelActive) _tunnelRun++;
      if (PlatformFeatures.isIos) _dropTunnelConnections();
    }
  }

  Future<void> _stopActiveTunnelBeforeChange() =>
      ConnectionTiming.measure('tunnel.stop_previous', () async {
        final SessionOperation operation = _sessionOperation;
        operation.check();
        if (_tunnelAlreadyStopped) return;
        _checkLocationChoice();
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
    if (ending != null) {
      // Only an unfinished native end can contribute an expiry. A local
      // request already owns its causes, even on a legacy bridge.
      if (!ending.isComplete) {
        if (_terminationTask == null) {
          _sessionExpired = _sessionExpired || ending.sessionExpired;
        }
        sessionTermination = ending;
      } else if (_terminationTask == null &&
          _session == null &&
          sessionTermination?.inProgress == true) {
        // The outstanding end was started elsewhere or timed out locally.
        _applySessionTermination(ending);
      }
    }
    if (sessionTermination != null) {
      notifyListeners();
      return;
    }
    // A pending start owns its refresh. Ignore repeated error snapshots.
    bool exhausted(VpnRuntimeState sample) =>
        sample.phase == VpnRuntimePhase.error &&
        sample.messageCode == 'stealth_handshake_timeout';
    final refreshStealth =
        !isConnecting && exhausted(state) && !exhausted(tunnelState);
    final countersOnly = _differsOnlyInCounters(tunnelState, state);
    final proven = state.isConnected && !isConnected;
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
    final previousSession = _tunnelSession;
    _dropConnectionsOnTunnelEntry(state);
    tunnelState = state;
    // Stopped by iOS, or by a native call which replaces it.
    if (hadTunnel && _noTunnelRunning) _dropTunnelConnections();
    final presentationChanged = _updateTunnelPresentation();
    _tunnelSamples.value = state;
    _syncTunnelMetricsTimer();
    _noticeNativeError(state);
    // An active tunnel hid a missing catalogue; a stopped one would show it.
    if (!isTunnelActive && isSignedIn) _reloadCatalogueIfMissing();
    // A new tunnel may have renewed its certificate. Regaining the same
    // OpenVPN session must not supersede a foreground certificate read.
    final recovered = proven && previousSession == _tunnelSession;
    if (!countersOnly && !recovered && _settledTunnelPhase(state.phase)) {
      unawaited(_refreshOpenVpnCertificate());
    }
    if (proven) {
      _interruptedRenewal = null;
      _refreshStealthAfterConnection();
    }
    if (refreshStealth) _requestStealthAfterFailure();
    if (!countersOnly || presentationChanged) notifyListeners();
    // A tunnel that held a migration's follow may have just ended.
    _followMigrationHeldByTunnel();
  }

  /// Every tunnel sample, for the widgets that show its counters.
  ValueListenable<VpnRuntimeState?> get tunnelSamples => _tunnelSamples;

  // Session or revocation events always notify. Otherwise only changes
  // outside the metrics card invalidate the rest of the interface.
  static bool _differsOnlyInCounters(VpnRuntimeState a, VpnRuntimeState b) {
    bool steady(VpnRuntimeState s) =>
        s.isConnected &&
        s.sessionTermination == null &&
        s.openVpnRevocation == null;
    if (!steady(a) || !steady(b)) return false;
    // SystemVpnProtection is a fresh object on every wire read. Compare
    // values, not the identity of this sample or its lists.
    (bool?, bool?, SystemProtectionResumeState, String?) protection(
      SystemVpnProtection p,
    ) => (p.alwaysOn, p.lockdown, p.resumeState, p.resumeError);
    return _routeOf(a) == _routeOf(b) &&
        a.messageCode == b.messageCode &&
        a.locationName == b.locationName &&
        protection(a.systemProtection) == protection(b.systemProtection) &&
        listEquals(a.ipFamilies, b.ipFamilies) &&
        listEquals(a.excludedApps, b.excludedApps) &&
        listEquals(a.skippedExclusions, b.skippedExclusions);
  }

  /// The notices of a stop that may still end after they are shown.
  static const Set<String> _unconfirmedStopCodes = <String>{
    'wireguard_stop_timeout',
    'openvpn_stop_timeout',
    'tunnel_stop_timeout',
    'tunnel_stop_failed',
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
    // Re-evaluate only our own provisional notice. A replacement from
    // another operation keeps its place, even if it is also a native error.
    if (identical(notice, _startupNativeNotice)) notice = null;
    _startupNativeNotice = null;
    _deferredNativeError = null;
    final String? code = state.messageCode;
    const String stalled = VpnRuntimeState.stealthRecoveryStalledCode;
    if (_shownNativeError?.code == stalled && !state.isStealthRecoveryStalled) {
      // The same recovery, waiting for a network or trying entries again:
      // its notice, dismissed or not, is not set a second time.
      if (state.isWireGuardRecovery) return;
      if (_isShown(_shownNativeError?.notice)) notice = null;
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
    if (code == _shownNativeError?.code) return;
    // Terminal failures stop polling. Keep the pending observation only
    // while it is still current, until the occupied slot becomes available.
    final AppNotice? current = notice;
    if (current != null &&
        !(current.titleKey == 'notice.native.title' &&
            current.arguments['code'] == _nativeLocalizationCode(code))) {
      _deferredNativeError = state;
      return;
    }
    final shown = notice ??= _nativeNotice(
      code,
      protocol: state.protocol,
      record: false,
      retryAt: state.retryAt,
    );
    if (isInitializing) {
      if (current == null) _startupNativeNotice = notice;
    } else {
      _shownNativeError = (code: code, notice: shown);
    }
  }

  bool get _hasTunnelMetrics => isConnected || tunnelState.isWireGuardRecovery;

  void _syncTunnelMetricsTimer() {
    // Recovery and OpenVPN keep sampling for failures even when hidden.
    final sleeping =
        _appInBackground &&
        isConnected &&
        (tunnelState.protocol == VpnProtocol.wireGuard ||
            tunnelState.protocol == VpnProtocol.amneziaWg);
    if (sleeping || !_hasTunnelMetrics) {
      _tunnelMetricsTimer?.cancel();
      _tunnelMetricsTimer = null;
      return;
    }
    _tunnelMetricsTimer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => _refreshTunnelMetrics(),
    );
  }

  // A delayed or failed read must not leave the last proof on screen.
  void _publishTunnelPresentation() {
    if (_updateTunnelPresentation()) _notifyDiagnosticListeners();
  }

  Future<void> _refreshTunnelMetrics() async {
    _publishTunnelPresentation();
    // Runner publishes a sample every second: only a late one is read.
    final DateTime? observed = tunnelState.observedAt;
    if (PlatformFeatures.isIos &&
        observed != null &&
        DateTime.now().difference(observed).abs() < const Duration(seconds: 2)) {
      return;
    }
    if (isConnecting || _tunnelMetricsRefreshInFlight || !_hasTunnelMetrics) {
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
        'protocol': _protocolLabels(protocol).name,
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
  ({String name, String stop}) _protocolLabels(VpnProtocol? protocol) =>
      switch (protocol) {
        VpnProtocol.wireGuard => (name: 'WireGuard', stop: 'WG-STOP'),
        VpnProtocol.openVpn => (name: 'OpenVPN', stop: 'OVPN-STOP'),
        VpnProtocol.amneziaWg => (name: 'AmneziaWG', stop: 'AWG-STOP'),
        null => (name: 'VPN', stop: 'VPN-STOP'),
      };

  String _diagnosticStage(String code, VpnProtocol? protocol) {
    final amnezia = code.startsWith('amneziawg_');
    if (amnezia || code.startsWith('wireguard_')) {
      final engine = amnezia ? 'AWG' : 'WG';
      if (code.contains('stop')) return '$engine-STOP';
      if (code.contains('handshake')) return '$engine-HANDSHAKE';
      if (code.contains('identity') || code.contains('key')) {
        return '$engine-IDENTITY';
      }
      if (code.contains('configuration')) return '$engine-CONFIG';
      if (!amnezia && code.contains('service')) return 'WG-SERVICE';
      return '$engine-START';
    }
    if (code.startsWith('stealth_')) return 'WG-STEALTH';
    if (code == 'cached_profile_unavailable') return 'WG-CACHE';
    if (code.startsWith('tun_')) return 'OVPN-TUN';
    const tlsErrors = {'certificate_validation_failed', 'transport_failed'};
    if (code.startsWith('tls_') || tlsErrors.contains(code)) return 'OVPN-TLS';
    const profileTerms = ['profile', 'certificate', 'csr', 'identity'];
    if (profileTerms.any(code.contains)) return 'OVPN-PROFILE';
    if (code.startsWith('openvpn_') || code == 'connection_failed') {
      if (code.contains('stop')) return 'OVPN-STOP';
      if (code.contains('service')) return 'OVPN-SERVICE';
      return 'OVPN-CORE';
    }
    if (code.contains('permission')) return 'VPN-AUTH';
    if (code.contains('storage')) return 'VPN-STORAGE';
    if (code.contains('stop')) return _protocolLabels(protocol).stop;
    if (code.contains('bridge') || code.contains('native')) return 'VPN-BRIDGE';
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
    if (!_accessRefused(error)) return false;
    if (profile?.isGuest == true && !awaitingClaimedProfile) {
      switch (allowGuestRenewal
          ? await _renewGuestSession(owner: owner, accessRefused: true)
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
    // Only a definitive answer discharges the pending conversion.
    (_Freshness, SessionRenewal?) settled(
      _Freshness result, [
      SessionRenewal? value,
    ]) {
      if (upgrade) identity.upgradeSettled = true;
      return (result, value);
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
        return settled(_Freshness.fresh, renewal);
      } on SessionRenewalFailure catch (failure) {
        switch (failure.error) {
          case SessionRenewalError.unauthorized ||
              SessionRenewalError.refreshExpired:
            identity.refused = true;
            return settled(_Freshness.refused);
          case SessionRenewalError.invalid when upgrade:
            // A malformed conversion is a client defect, which native code
            // logs without any value: it is not asked again.
            return settled(_Freshness.unsupported);
          case SessionRenewalError.unavailable || SessionRenewalError.invalid:
            // Native code keeps a conversion owed, or its renewal state.
            return (_Freshness.unavailable, null);
        }
      } on NativeVpnException catch (error) {
        if (identity.renewal != _AccessRenewal.renewable &&
            (error.code == 'native_bridge_unavailable' ||
                error.code == 'invalid_arguments')) {
          return settled(_Freshness.unsupported);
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
    if (renewal == null) return outcome;
    final previous = _session!;
    final next = renewal.session;
    final changed = next.accessToken != previous.accessToken;
    if (!changed && next.expiresAt == previous.expiresAt) return outcome;

    // Preserve identity across a rotation. Listeners can synchronously
    // replace this session, so recheck before resolving a deletion doubt.
    _sessionIdentities[next] = identity;
    if (identical(_registeredSession, previous)) _registeredSession = next;
    _session = next;
    notifyListeners();
    if (changed && _currentDeletionDoubt?.guest == false && current()) {
      await _confirmAccountAfterRotation(next);
      if (!current()) return _Freshness.unsupported;
    }
    return outcome;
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
        _hasPendingProviderIntent) {
      return;
    }
    identity.upgrading = true;
    unawaited(
      _renewAccessForOperation(upgrade: true).whenComplete(() {
        identity.upgrading = false;
      }),
    );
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
    await _renewAccessForOperation();
  }

  /// A renewable session whose access expires within five minutes: an
  /// authenticated operation renews it first ([_renewAccessForOperation]).
  /// A rotation not needed yet waits for an interactive security flow.
  bool get _accessDueForRenewal {
    final session = _session;
    return session != null &&
        _personalSession &&
        _identityOf(session)!.renewal == _AccessRenewal.renewable &&
        _needsAccessRotation(session);
  }

  /// False when the session changed or native code refused it (expiry).
  /// After a temporary failure the operation starts
  /// anyway: the server's dates, not the device clock, judge its access.
  Future<bool> _renewAccessForOperation({bool upgrade = false}) async {
    final identity = _identityOf(_session)!;
    final outcome = await _refreshAccess(identity, upgrade: upgrade);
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
    // An expiry preserves guest recovery. Keep the pending personal admission
    // until the opt-out survives a relaunch, just as on the initial read.
    if (identical(current, _registeredSession)) {
      if (!await _confirmGuestOptOut(operation)) return false;
      operation.check();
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
    Future<T> send(String access) {
      check?.call();
      // A retry is a new request. An intervening deletion may now be in
      // doubt even if the original request predated it.
      return _withDeletionProof(() => request(access));
    }

    try {
      return await send(session.accessToken);
    } on ApiFailure catch (error) {
      if (!_accessRefused(error)) rethrow;
      final String? renewed = await _accessAfterUnauthorized(session);
      if (renewed == null) rethrow;
      try {
        return await send(renewed);
      } on ApiFailure catch (retryError) {
        // A second rotation can supersede this retry. Its refusal cannot
        // expire an access which the server has never refused.
        if (_accessRefused(retryError) && _session?.accessToken != renewed) {
          throw const SessionOperationCancelled();
        }
        rethrow;
      }
    }
  }

  Future<_Freshness>? _renewalForRefusedAccess(AuthSession used) {
    final pending = _unauthorizedRenewal;
    if (pending == null ||
        pending.refused != used.accessToken ||
        !identical(pending.identity, _identityOf(used))) {
      return null;
    }
    return pending.outcome;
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
    final shared = _renewalForRefusedAccess(used);
    final _Freshness outcome;
    if (shared != null) {
      outcome = await shared;
    } else {
      // A conversion still owed (perhaps lost on its way back) is resumed:
      // the access it replaces is refused once the server has converted it.
      final bool upgrade =
          profile != null && identity.renewal != _AccessRenewal.renewable;
      final renewal = _refreshAccess(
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
      try {
        outcome = await renewal;
      } finally {
        if (identical(_unauthorizedRenewal, entry)) _unauthorizedRenewal = null;
      }
    }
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
    if (session == null || session.accessToken != token) return request(token);
    if (!_personalSession) {
      return _withDeletionProof(
        () => request(token),
        stillCurrent: () => identical(session, _session),
      );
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

  // The list failure takes priority in either arrival order. Only an
  // interruption still on screen can be displaced, never a dismissed one.
  AppNotice? _showListFailure(ApiFailure failure) {
    if (tunnelState.phase == VpnRuntimePhase.error &&
        tunnelState.messageCode == _shownNativeError?.code &&
        _isShown(_shownNativeError?.notice)) {
      _shownNativeError = null;
      _deferredNativeError = tunnelState;
    }
    _setApiFailureNotice(failure);
    return notice;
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

  /// Keep the original error without a probe or while our VPN carries traffic.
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

  /// Off-card failures (Google sign-in, purchase and restoration) keep
  /// their own message unless the probe can refine it.
  Future<String?>? _accountNetworkMessage(Object error) {
    if (error is! ApiFailure) return null;
    return _reachabilityProbe(error)?.then(
      (reachability) => switch (reachability) {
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
  bool _hasRegisteredAddress(UserProfile account) =>
      !account.isGuest && !account.profileRedacted && account.canManageAccount;

  bool _unconfirmedAddress(UserProfile account) =>
      _hasRegisteredAddress(account) && account.emailVerified == false;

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
      () => _identityOf(_session)!.saveReminder(
        _preferences.writeVerificationNeeded(userId: userId, value: false),
      ),
      migrationContext: migrationContext,
      identityContext: identityContext,
      networkAttempt: networkAttempt,
    );
  }

  void _noteUnconfirmedAddress() {
    final UserProfile? account = profile;
    if (account == null || !_hasRegisteredAddress(account)) return;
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

  Future<void> _requestVpnPermission(
    void Function() check, {
    void Function()? beforeRequest,
  }) async {
    final granted = await ConnectionTiming.measure(
      'permission.android',
      () => NativeVpnBridge.requestPermissionForAttempt(
        _tunnel,
        beforeRequest ?? check,
      ),
    );
    if (granted) return; // Callers check again when their own await returns.
    check();
    // Android can refuse silently when another VPN is permanent. The probe
    // determines the message only, never the outcome.
    final Object tunnel = _tunnel;
    var refusal = 'vpn_permission_denied';
    if (tunnel is ForeignVpnProbe) {
      try {
        if (await tunnel.anotherVpnActive()) {
          refusal = 'vpn_permission_other_vpn';
        }
      } catch (_) {
        // The usual refusal also covers an unavailable probe.
      }
    }
    throw _ControllerFailure(refusal);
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
    final id = target ?? locationMigration?.targetLocationId;
    return _listed(id)?.displayName ?? id ?? '';
  }

  Future<T?> _safe<T>(Future<T> future) async {
    try {
      return await future;
    } catch (_) {
      return null;
    }
  }

  @override
  void notifyListeners() => _notifyChanges(syncAccount: true);

  // A local display preference cannot change the active account. It can
  // still make room for a pending tunnel notice when its own notice clears.
  void _notifyChanges({required bool syncAccount}) {
    if (_disposed) return;
    if (_deferredNativeError != null && notice == null) {
      final pending = _deferredNativeError;
      _deferredNativeError = null;
      if (identical(pending, tunnelState) && sessionTermination == null) {
        _noticeNativeError(tunnelState);
      }
    }
    if (syncAccount) {
      _billing.syncAccount();
      _syncGuestHomeAdmission();
      _syncDiagnosticSession();
    }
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
    _appleAuth?.removeListener(_googleChanged);
    _appleAuth?.dispose();
    _releaseDeletionWaiters();
    _guestRetryDelay?.timer.cancel();
    _billing.removeListener(_guestBillingChanged);
    _billing.dispose();
    if (_timingObserver != null) {
      ConnectionTiming.observerFactories.remove(_timingObserver);
    }
    _diagnostics?.removeListener(_notifyDiagnosticListeners);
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
    isLoadingLocations = false;
    _invalidateDeviceRead();
  }
}

T? _capability<T extends Object>(Object provider) =>
    provider is T ? provider : null;

bool _accessRefused(ApiFailure error) =>
    error.statusCode == 401 || error.code == 'unauthorized';

// A failed mutation may have reached the server. Individual operations
// add any explicit replies that invalidate their own local snapshot.
bool _writeUnconfirmed(ApiFailure? failure) => switch (failure) {
  ApiNetworkException(:final definitelyNotSent) => !definitelyNotSent,
  ApiProtocolException() => true,
  ApiFailure(:final int statusCode) => statusCode < 300 || statusCode >= 500,
  _ => false,
};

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
  bool verificationEmailUnsent = false;
  bool reminderWritePending = false;

  Future<void> saveReminder(Future<void> write) async {
    try {
      await write;
      reminderWritePending = false;
    } on SessionOperationCancelled {
      rethrow;
    } catch (_) {
      reminderWritePending = true;
    }
  }

  // Coalesce account reads only within this admission, including rotations
  // of its personal access. An old read cannot drain a new admission's queue.
  Future<bool>? profileRefresh;
  bool profileRefreshQueued = false;
  bool paidAccessRefreshing = false;
  bool profileReadFailed = false;
  // The committed claim and its profile can be reconciled independently.
  bool guestCredentialsCleared = false;
  bool guestLoginRequired = false;
  Object? latestGuestProfileRead;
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

/// The first device read corrected the proposed destination.
class _RegisteredElsewhere implements Exception {
  const _RegisteredElsewhere(this.location);

  final Location location;
}
