// Doubles for the purchase corrections: a server where the receipt of a guest
// that paid on another device opens that guest only, an App Store whose
// synchronisation, catalogue and payment sheet can fail or wait, and a tunnel
// that knows the phone's networks.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/core/stealth.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'audit5_comptes_harness.dart';

/// The guest that paid on another device with the same Apple Account.
const paidOwner = '11111111-2222-4333-8444-555555555555';
const paidReceipt = PlayPurchase(
  productId: 'premium',
  purchaseToken: 'jws-paid',
  storeKitTransactionId: '77',
  state: 'purchased',
  obfuscatedAccountId: paidOwner,
  acknowledged: true,
);

BillingSubscription subscriptionOf(
  String? provider,
  String status, {
  bool hasAccess = false,
}) => BillingSubscription(
  status: status,
  hasAccess: hasAccess,
  provider: provider,
);

class PurchaseServer extends AccountsServer {
  Completer<void>? deletionGate;

  @override
  Future<void> deleteAccount(
    String token, {
    required String currentPassword,
  }) async {
    if (deletionGate != null) await deletionGate!.future;
    await super.deleteAccount(token, currentPassword: currentPassword);
  }

  /// The answer of the purchase context for an account without access.
  bool purchaseAllowed = true;

  /// What the restoration of [paidReceipt] opens.
  BillingSubscription paidSubscription = activeSubscription;
  bool paidGuestCanUseVpn = true;

  /// Holds the next restoration once the server has received it.
  Completer<void>? restoreGate;

  /// Confirmation e-mails sent; [resendFailure] refuses them.
  int resent = 0;
  Object? resendFailure;

  /// A confirmed address is accepted too, without any e-mail.
  @override
  Future<void> resendVerification(String token) async {
    if (resendFailure case final Object failure) throw failure;
    if (sessions[token]?.hasVerifiedEmail != true) resent++;
  }

  /// The answer of a receipt check, in place of an active subscription.
  BillingVerification? verification;

  /// Whether a receipt check gives the right to the VPN at once.
  bool verifiedCanUseVpn = false;

  void allowVpn(bool allowed) => sessions.updateAll(
    (_, account) => account.isGuest
        ? guestProfile(account.userId, canUseVpn: allowed)
        : UserProfile(
            userId: account.userId,
            emailVerified: account.emailVerified,
            canUseVpn: allowed,
          ),
  );

  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) async {
    if (purchaseToken == paidReceipt.purchaseToken && !_paid(token)) {
      calls.add('verify');
      throw refusal(409, 'app_store_account_mismatch');
    }
    final previous = subscription;
    final opened = await super.verifyPurchase(
      token: token,
      purchaseToken: purchaseToken,
    );
    if (verifiedCanUseVpn) allowVpn(true);
    if (verification case final BillingVerification answer) {
      subscription = answer.subscription;
      return answer;
    }
    if (purchaseToken == paidReceipt.purchaseToken) {
      subscription = previous;
      return BillingVerification(
        purchaseStatus: 'verified',
        subscription: subscription,
      );
    }
    return opened;
  }

  bool _paid(String token) => sessions[token]?.userId == 'guest-paid';

  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async {
    final context = await super.getPurchaseContext(token);
    return BillingPurchaseContext(
      obfuscatedAccountId: _paid(token)
          ? paidOwner
          : context.obfuscatedAccountId,
      purchaseAllowed: purchaseAllowed && context.purchaseAllowed,
    );
  }

  @override
  Future<GuestRestoreResult> restoreGuestSession({
    required String purchaseToken,
    required String guestCredential,
  }) async {
    final owner = purchaseToken == paidReceipt.purchaseToken
        ? 'guest-paid'
        : null;
    if (owner != null && (guests[guestCredential] ?? owner) != owner) {
      credentials.add(guestCredential);
      calls.add('guest-restore');
      throw refusal(409, 'guest_credential_conflict');
    }
    final known = guests.containsKey(guestCredential);
    if (owner != null) guests[guestCredential] = owner;
    final GuestRestoreResult opened;
    try {
      opened = await super.restoreGuestSession(
        purchaseToken: purchaseToken,
        guestCredential: guestCredential,
      );
    } catch (_) {
      if (!known) guests.remove(guestCredential);
      rethrow;
    }
    await restoreGate?.future;
    sessions[opened.session.accessToken] = guestProfile(
      opened.userId,
      canUseVpn: paidGuestCanUseVpn,
    );
    subscription = paidSubscription;
    return GuestRestoreResult(
      session: opened.session,
      userId: opened.userId,
      purchaseStatus: opened.purchaseStatus,
      subscription: paidSubscription,
    );
  }
}

class PurchaseShop extends LaunchCheckGateway {
  /// 'sync' and 'owned', in order.
  final reads = <String>[];

  /// The StoreKit code that the synchronisation or the catalogue fails with.
  String? syncFailure, catalogueFailure;

  /// Holds the next answers of the catalogue, or of the synchronisation.
  Completer<void>? catalogueGate, syncGate;
  List<PlayPurchase> unfinished = <PlayPurchase>[];
  bool unfinishedUnreadable = false;
  bool unfinishedIncomplete = false;

  /// Preparations dropped in native code.
  int invalidations = 0;

  @override
  Future<void> invalidateAccount() async => invalidations++;

  @override
  Future<void> syncPurchases() async {
    reads.add('sync');
    await syncGate?.future;
    if (syncFailure case final String code) throw PlayBillingException(code);
  }

  @override
  Future<List<PlayPurchase>> queryOwnedPurchases() {
    reads.add('owned');
    return super.queryOwnedPurchases();
  }

  @override
  Future<List<PlayPurchase>> queryUnfinishedPurchases() async {
    if (unfinishedUnreadable) throw const PlayBillingException('unavailable');
    if (unfinishedIncomplete) {
      throw IncompleteStoreKitInventory(List.of(unfinished));
    }
    return List.of(unfinished);
  }

  @override
  Future<List<PlaySubscriptionPlan>> queryPlans() async {
    await catalogueGate?.future;
    if (catalogueFailure case final String code) {
      throw PlayBillingException(code);
    }
    return super.queryPlans();
  }

  /// The outcome of a payment sheet opened for the guest of this iPhone.
  void answer(String type, [List<PlayPurchase> purchases = const []]) => emit(
    PlayBillingEvent(
      type: type,
      purchases: purchases,
      obfuscatedAccountId: storeOwner,
    ),
  );
}

class PurchaseStore extends AccountsStore {
  /// The next end of a session is not confirmed by native code.
  bool endUnconfirmed = false;

  /// Holds the end of a session.
  Completer<void>? endGate;

  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) async {
    await endGate?.future;
    if (endUnconfirmed) {
      return const SessionTerminationResult(
        tunnelStopped: false,
        sessionCleared: false,
        stopError: 'session_termination_unconfirmed',
      );
    }
    return super.clearSession(expired: expired);
  }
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

class _Tunnel extends Fake
    implements VpnTunnelGateway, NetworkReachabilityProbe {
  NetworkReachability reachability = NetworkReachability.unknown;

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
  Future<NetworkReachability> networkReachability() async => reachability;
}

class PurchaseHarness {
  PurchaseHarness() {
    store.deviceId = null;
    controller = VpnAppController(
      api: server,
      sessionStore: store,
      preferences: _Preferences(),
      tunnel: _tunnel,
      billingApi: server,
      billingGateway: shop,
    );
  }

  /// A registered account without a right to the VPN.
  factory PurchaseHarness.registered({
    BillingSubscription subscription = noSubscription,
    bool verified = true,
  }) {
    final h = PurchaseHarness();
    h.server
      ..subscription = subscription
      ..sessions['stored-token'] = UserProfile(
        userId: 'registered-user',
        emailVerified: verified,
        canUseVpn: subscription.hasAccess,
      );
    return h..storeSession();
  }

  /// A guest whose subscription ended, already admitted to the home.
  factory PurchaseHarness.activatedGuest() {
    final h = PurchaseHarness()..store.deviceId = 'my-device';
    h.store
      ..credential = oldCredential
      ..autoResume = true;
    h.server
      ..guests[oldCredential] = 'guest-1'
      ..sessions['stored-token'] = guestProfile('guest-1');
    return h..storeSession();
  }

  final server = PurchaseServer();
  final shop = PurchaseShop();
  final store = PurchaseStore();
  final _tunnel = _Tunnel();
  late final VpnAppController controller;

  void storeSession() => store.session = AuthSession(
    accessToken: 'stored-token',
    expiresAt: DateTime.utc(2099),
  );

  set reachability(NetworkReachability value) => _tunnel.reachability = value;

  /// The address of [PurchaseHarness.registered] is confirmed elsewhere; the
  /// server then allows the purchase it refused.
  void confirmAddress() {
    server
      ..purchaseAllowed = true
      ..sessions['stored-token'] = const UserProfile(
        userId: 'registered-user',
        emailVerified: true,
      );
  }

  String? get userId => controller.profile?.userId;

  Future<void> start() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await controller.initialize();
    await pumpEventQueue();
  }

  /// A checkout whose payment sheet was closed: its guest stays signed in,
  /// without anything of its own. Meanwhile another device paid. The sheet
  /// answers from a timer, which a widget test runs with [settle].
  Future<void> leaveCheckout({
    Future<void> Function() settle = pumpEventQueue,
  }) async {
    shop.sheetAnswer = 'cancelled';
    await controller.beginGuestPurchase(storePlan('monthly'));
    await settle();
    shop
      ..sheetAnswer = null
      ..owned = [paidReceipt];
    expect(userId, 'guest-1');
    expect(controller.canShowHome, isFalse);
    expect(controller.billing.isBusy, isFalse);
  }

  /// The app leaves the screen, then comes back.
  Future<void> away({Future<void> Function() settle = pumpEventQueue}) async {
    controller.billing.onAppLifecycleLeft(hidden: true);
    controller.onAppPaused();
    controller.billing.onAppLifecycleResumed();
    await controller.onAppResumed();
    await settle();
  }

  /// The payment of this iPhone's guest gets through: the server opens its
  /// VPN once it has verified the receipt.
  PlayPurchase payGuest() {
    server.sessions.updateAll(
      (_, account) => guestProfile(account.userId, canUseVpn: true),
    );
    final paid = storePurchase('1', acknowledged: false);
    shop.owned = [paid];
    return paid;
  }

  void dispose() => controller.dispose();
}
