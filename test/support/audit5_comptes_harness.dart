// Doubles for the account and purchase corrections: a small server that knows
// its accounts, StoreKit, and a storage that follows the native contract of
// the guest credentials and of the renewable sessions.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

const storeOwner = '724b2228-6ac6-4b6c-8e98-5f34b941e6fd';
const oldCredential = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';
const unauthorized = ApiException(statusCode: 401, errorCode: 'unauthorized');
const networkDown = ApiNetworkException(stage: 'connect');

ApiException refusal(int status, [String code = 'http_error']) =>
    ApiException(statusCode: status, errorCode: code);

const noSubscription = BillingSubscription(
  status: 'inactive',
  hasAccess: false,
);
final activeSubscription = BillingSubscription(
  status: 'active',
  hasAccess: true,
  provider: 'app_store',
  expiresAt: DateTime.utc(2099),
);

PlaySubscriptionPlan storePlan(String period, {bool trial = false}) {
  final yearly = period == 'yearly';
  final price = yearly ? '37,99 €' : '4,79 €';
  final micros = yearly ? 37990000 : 4790000;
  final duration = yearly ? 'P1Y' : 'P1M';
  return PlaySubscriptionPlan(
    productId: 'premium',
    basePlanId: period,
    offerToken: yearly
        ? 'com.fuzevpn.premium.yearly'
        : 'com.fuzevpn.premium.month',
    offerId: trial ? 'freetest' : null,
    formattedPrice: price,
    currencyCode: 'EUR',
    billingPeriod: duration,
    priceAmountMicros: micros,
    pricingPhases: trial
        ? <PlayPricingPhase>[
            const PlayPricingPhase(
              formattedPrice: '0,00 €',
              priceAmountMicros: 0,
              currencyCode: 'EUR',
              billingPeriod: 'P2W',
              billingCycleCount: 1,
              recurrenceMode: 2,
            ),
            PlayPricingPhase(
              formattedPrice: price,
              priceAmountMicros: micros,
              currencyCode: 'EUR',
              billingPeriod: duration,
              billingCycleCount: 0,
              recurrenceMode: 1,
            ),
          ]
        : null,
  );
}

PlayPurchase storePurchase(String id, {bool acknowledged = true}) =>
    PlayPurchase(
      productId: 'premium',
      purchaseToken: 'jws-$id',
      storeKitTransactionId: id,
      state: 'purchased',
      obfuscatedAccountId: storeOwner,
      acknowledged: acknowledged,
    );

UserProfile guestProfile(String userId, {bool canUseVpn = false}) =>
    UserProfile(
      userId: userId,
      identityKind: 'guest',
      hasSessionCapabilities: true,
      profileRedacted: true,
      canManageAccount: false,
      canClaimAccount: true,
      canUseVpn: canUseVpn,
    );

class AccountsServer extends Fake
    implements
        VpnApiRepository,
        GuestApiRepository,
        BillingApiRepository,
        AccountDeletionRepository {
  /// Every request, by route, in order.
  final calls = <String>[];
  int count(String route) => calls.where((call) => call == route).length;

  /// Thrown by a route until removed.
  final down = <String, Object>{};

  /// Consumed first, one per request of the route; null lets it through.
  final once = <String, List<Object?>>{};

  /// The account of each access token.
  final sessions = <String, UserProfile>{};

  /// Zero answers before the next frame, as no real server does.
  Duration latency = Duration.zero;

  void _answer(String route) {
    calls.add(route);
    final script = once[route];
    if (script != null && script.isNotEmpty) {
      final next = script.removeAt(0);
      if (next != null) throw next;
      return;
    }
    if (down[route] case final Object failure) throw failure;
  }

  UserProfile _account(String token) => sessions[token] ?? (throw unauthorized);

  @override
  Future<UserProfile> me(String token) async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    _answer('me');
    return _account(token);
  }

  @override
  Future<List<Location>> locations() async => const <Location>[];

  /// Holds the next answers of the device list, already granted.
  Completer<void>? devicesGate;

  @override
  Future<DeviceList> listDevices(String token) async {
    _answer('devices');
    _account(token);
    await devicesGate?.future;
    return const DeviceList(limit: 2, devices: <VpnDevice>[]);
  }

  @override
  Future<void> logout(String token) async {}

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    _answer('login');
    sessions['login-token'] = registeredAccount;
    return AuthSession(
      accessToken: 'login-token',
      expiresAt: DateTime.utc(2099),
    );
  }

  /// The account opened by [login].
  UserProfile registeredAccount = const UserProfile(
    userId: 'registered-user',
    emailVerified: true,
  );

  /// Guest credentials sent, the refusals of some, and the guest of the rest.
  final credentials = <String>[];
  final consents = <(bool, bool)>[];
  final verifications = <(String, String)>[];
  final refusedCredentials = <String, ApiFailure>{};
  final guests = <String, String>{};

  /// The next accepted credential opens its guest, but the answer is lost.
  bool loseGuestAnswer = false;

  GuestSessionResult _openGuest(String credential) {
    final userId = guests.putIfAbsent(
      credential,
      () => 'guest-${guests.length + 1}',
    );
    final token = '$userId-token-${credentials.length}';
    sessions[token] = guestProfile(userId);
    return GuestSessionResult(
      session: AuthSession(accessToken: token, expiresAt: DateTime.utc(2099)),
      userId: userId,
    );
  }

  @override
  Future<GuestSessionResult> createGuestSession({
    required String guestCredential,
    bool termsAccepted = false,
    bool privacyAccepted = false,
  }) async {
    credentials.add(guestCredential);
    consents.add((termsAccepted, privacyAccepted));
    _answer('guest');
    if (refusedCredentials[guestCredential] case final ApiFailure failure) {
      throw failure;
    }
    final result = _openGuest(guestCredential);
    if (loseGuestAnswer) {
      loseGuestAnswer = false;
      throw const ApiNetworkException(code: 'network_timeout');
    }
    return result;
  }

  @override
  Future<GuestRestoreResult> restoreGuestSession({
    required String purchaseToken,
    required String guestCredential,
  }) async {
    credentials.add(guestCredential);
    _answer('guest-restore');
    final opened = _openGuest(guestCredential);
    return GuestRestoreResult(
      session: opened.session,
      userId: opened.userId,
      purchaseStatus: 'verified',
      subscription: activeSubscription,
    );
  }

  @override
  Future<void> requestAccountDeletion(String token) async {
    _answer('deletion');
    _account(token);
  }

  @override
  Future<void> deleteAccount(String token, {required String currentPassword}) =>
      requestAccountDeletion(token);

  BillingSubscription subscription = noSubscription;

  @override
  Future<BillingSubscription> getSubscription(String token) async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    _answer('subscription');
    return subscription;
  }

  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    _answer('context');
    return BillingPurchaseContext(
      obfuscatedAccountId: storeOwner,
      purchaseAllowed: !subscription.hasAccess,
    );
  }

  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) async {
    verifications.add((token, purchaseToken));
    _answer('verify');
    subscription = activeSubscription;
    return BillingVerification(
      purchaseStatus: 'verified',
      subscription: subscription,
    );
  }
}

class AppStoreGateway implements StoreKitGateway {
  final _events = StreamController<PlayBillingEvent>.broadcast();
  List<PlaySubscriptionPlan> plans = <PlaySubscriptionPlan>[
    storePlan('monthly'),
    storePlan('yearly'),
  ];
  List<PlayPurchase> owned = <PlayPurchase>[];

  /// Zero answers before the next frame, as StoreKit never does.
  Duration latency = Duration.zero;

  /// Thrown by the payment sheet until removed.
  Object? launchFailure;

  /// The event sent once the payment sheet closes, after the launch returned.
  String? sheetAnswer;
  int launches = 0;
  int managementOpened = 0;

  void emit(PlayBillingEvent event) => _events.add(event);

  @override
  Stream<PlayBillingEvent> get events => _events.stream;
  @override
  Future<List<PlaySubscriptionPlan>> queryPlans() async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    return plans;
  }

  @override
  Future<List<PlayPurchase>> queryOwnedPurchases() async => List.of(owned);
  @override
  Future<List<PlayPurchase>> queryUnfinishedPurchases() async => const [];
  @override
  Future<void> syncPurchases() async {}
  @override
  Future<void> finishTransaction(String purchaseToken) async {}
  @override
  Future<void> launchSubscription({
    required PlaySubscriptionPlan plan,
    required String obfuscatedAccountId,
  }) async {
    launches++;
    if (launchFailure case final Object failure) throw failure;
    if (sheetAnswer case final String type) {
      Timer(
        latency,
        () => emit(
          PlayBillingEvent(
            type: type,
            purchases: const [],
            obfuscatedAccountId: obfuscatedAccountId,
          ),
        ),
      );
    }
  }

  @override
  Future<void> openSubscriptionManagement() async => managementOpened++;
  @override
  void dispose() => unawaited(_events.close());
}

/// The app's own gateway: the receipts are also checked at each launch.
class LaunchCheckGateway extends AppStoreGateway
    implements BillingSessionGateway {
  /// Thrown by the read of the receipts until removed.
  Object? readFailure;

  @override
  Future<void> invalidateAccount() async {}

  @override
  Future<List<PlayPurchase>> queryOwnedPurchases() async =>
      readFailure == null ? super.queryOwnedPurchases() : throw readFailure!;
}

class AccountsStore extends Fake
    implements
        SecureSessionStore,
        SessionEndCauseStore,
        SessionRenewalStore,
        GuestCredentialStore,
        GuestSessionRenewalStore {
  AuthSession? session;
  String? credential, pendingCredential;
  bool autoResume = false;
  String? deviceId = 'my-device';
  final causes = <SessionEndCause>[];

  /// Local data of an account erased as for a deletion.
  final purges = <String>[];

  /// Refuses the renewals forced by a 401, as for a revoked session. Any
  /// other renewal returns the stored access without asking the server.
  bool refuseRenewal = false;
  AuthSession Function()? rotateOnce;

  @override
  Future<AuthSession?> readSession() async => session;
  @override
  Future<void> writeSession(AuthSession value, {String? userId}) async =>
      session = value;
  @override
  Future<void> replaceGuestSession(
    AuthSession value, {
    required String userId,
  }) async => session = value;

  SessionRenewal _current() => SessionRenewal(
    renewable: true,
    session:
        session ??
        (throw const SessionRenewalFailure(SessionRenewalError.unauthorized)),
  );
  @override
  Future<SessionRenewal> upgradeSession({required String userId}) async =>
      _current();
  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async {
    if (rotateOnce != null) {
      session = rotateOnce!();
      rotateOnce = null;
    }
    if (force && refuseRenewal) {
      throw const SessionRenewalFailure(SessionRenewalError.unauthorized);
    }
    return _current();
  }

  @override
  Future<bool> logoutSession({
    String? userId,
    String? accessToken,
    SessionEndCause? deletion,
  }) async => false;

  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) async {
    session = null;
    return SessionTerminationResult(
      tunnelStopped: true,
      sessionCleared: true,
      sessionExpired: expired,
    );
  }

  @override
  Future<SessionTerminationResult> clearSessionFor(SessionEndCause cause) {
    causes.add(cause);
    if (cause == SessionEndCause.deletedGuest) {
      credential = pendingCredential = null;
    }
    if (cause != SessionEndCause.expired &&
        cause != SessionEndCause.abandoned) {
      autoResume = false;
    }
    return clearSession(expired: cause == SessionEndCause.expired);
  }

  @override
  Future<String?> readGuestCredential() async => credential;

  /// Natively, the active credential replaces the pending one in one commit.
  @override
  Future<void> writeGuestCredential(String value) async {
    credential = value;
    pendingCredential = null;
  }

  @override
  Future<String?> readPendingGuestCredential() async => pendingCredential;
  @override
  Future<void> writePendingGuestCredential(String value) async =>
      pendingCredential = value;
  @override
  Future<bool> readGuestAutoResume() async => autoResume;
  @override
  Future<void> writeGuestAutoResume(bool enabled) async => autoResume = enabled;
  @override
  Future<void> clearGuestCredentials() async {
    credential = pendingCredential = null;
    autoResume = false;
  }

  @override
  Future<String?> readCurrentDeviceId({required String userId}) async =>
      deviceId;
  @override
  Future<void> clearCurrentDeviceId({required String userId}) async {
    purges.add('device:$userId');
    deviceId = null;
  }

  @override
  Future<DeviceLocationMigration?> readLocationMigration({
    required String userId,
    required String deviceId,
  }) async => null;
  @override
  Future<void> clearLocationMigration({
    required String userId,
    required String deviceId,
  }) async => purges.add('migration:$userId');
}

class _Preferences extends Fake implements AppPreferenceStore {
  @override
  Future<String?> readThemeMode() async => 'light';
  @override
  Future<String?> readLocale() async => 'fr';
  @override
  Future<String?> readSelectedProtocol() async => 'wireguard';
  @override
  Future<String?> readSelectedLocation() async => null;
  @override
  Future<bool?> readVerificationNeeded({required String userId}) async => false;
  @override
  Future<void> writeVerificationNeeded({
    required String userId,
    required bool value,
  }) async {}
}

class _Tunnel extends Fake implements VpnTunnelGateway {
  _Tunnel(this.store);
  final AccountsStore store;
  @override
  Stream<VpnRuntimeState> get states => const Stream.empty();
  @override
  Future<VpnRuntimeState> getState() async =>
      const VpnRuntimeState(phase: VpnRuntimePhase.idle);
  @override
  Future<OpenVpnRevocationResult?> getOpenVpnRevocation({
    required String accountId,
    required String deviceId,
  }) async => null;
  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) async => store.purges.add('identity:$accountId');
}

class AccountsHarness {
  AccountsHarness({AppStoreGateway? shop}) : shop = shop ?? AppStoreGateway() {
    controller = _newController();
  }

  /// A registered account signed in with a renewable session.
  factory AccountsHarness.registered({
    bool canUseVpn = true,
    AppStoreGateway? shop,
  }) {
    final h = AccountsHarness(shop: shop);
    h.store.session = AuthSession(
      accessToken: 'stored-token',
      expiresAt: DateTime.utc(2099),
    );
    h.server.registeredAccount = UserProfile(
      userId: 'registered-user',
      emailVerified: true,
      canUseVpn: canUseVpn,
    );
    h.server.sessions['stored-token'] = h.server.registeredAccount;
    return h;
  }

  /// A guest signed in, whose credential is kept.
  factory AccountsHarness.guest() {
    final h = AccountsHarness()..keepOldCredential();
    h.store.session = AuthSession(
      accessToken: 'stored-token',
      expiresAt: DateTime.utc(2099),
    );
    h.server.guests[oldCredential] = 'guest-1';
    h.server.sessions['stored-token'] = guestProfile(
      'guest-1',
      canUseVpn: true,
    );
    return h;
  }

  final server = AccountsServer();
  final AppStoreGateway shop;
  final store = AccountsStore();
  late VpnAppController controller;

  VpnAppController _newController() => VpnAppController(
    api: server,
    sessionStore: store,
    preferences: _Preferences(),
    tunnel: _Tunnel(store),
    billingApi: server,
    billingGateway: shop,
  );

  /// The credential of an earlier guest of this iPhone.
  void keepOldCredential() {
    store.credential = oldCredential;
    store.autoResume = true;
  }

  /// The server and the store then answer several frames later.
  void answerLater() =>
      server.latency = shop.latency = const Duration(milliseconds: 120);

  Future<void> start() async {
    await controller.initialize();
    await pumpEventQueue();
  }

  /// A later launch on the same storage.
  Future<void> relaunch() async {
    controller.dispose();
    controller = _newController();
    await start();
  }

  /// The app leaves the screen, then comes back.
  Future<void> away() async {
    controller.billing.onAppLifecycleLeft(hidden: true);
    controller.onAppPaused();
    controller.billing.onAppLifecycleResumed();
    await controller.onAppResumed();
    await pumpEventQueue();
  }

  void dispose() => controller.dispose();
}
