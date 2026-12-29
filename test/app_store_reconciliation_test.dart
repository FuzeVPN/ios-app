import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';

import 'support/audit5_comptes_harness.dart';
import 'support/audit6_achats_harness.dart';

const _delay = Duration(seconds: 5);
const _processing = BillingVerification(
  purchaseStatus: 'processing',
  subscription: noSubscription,
  retryAfter: _delay,
);
const _queued = PlayPurchase(
  productId: 'premium',
  purchaseToken: 'earlier-signature',
  storeKitTransactionId: '52',
  state: 'purchased',
  obfuscatedAccountId: storeOwner,
  acknowledged: false,
  unfinishedOnly: true,
);
final _current = storePurchase('52', acknowledged: false);

class _Server extends PurchaseServer {
  final verified = <String>[];

  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) {
    verified.add(purchaseToken);
    return super.verifyPurchase(token: token, purchaseToken: purchaseToken);
  }
}

class _Shop extends PurchaseShop {
  final finished = <String>[];
  Completer<void>? queueGate;
  bool partialQueue = false;

  @override
  Future<void> finishTransaction(String purchaseToken) async {
    finished.add(purchaseToken);
  }

  @override
  Future<List<PlayPurchase>> queryUnfinishedPurchases() async {
    await queueGate?.future;
    if (partialQueue) throw IncompleteStoreKitInventory(unfinished);
    return super.queryUnfinishedPurchases();
  }
}

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  late _Shop shop;
  late _Server api;
  late BillingAccount account;
  late BillingController billing;

  BillingAccount session(Object lineage) => BillingAccount(
    userId: 'owner',
    accessToken: 'test',
    scope: Object(),
    lineage: lineage,
  );

  void start() {
    shop = _Shop();
    api = _Server();
    account = session(Object());
    billing = BillingController(
      gateway: shop,
      api: api,
      currentAccount: () => account,
    );
    addTearDown(billing.dispose);
  }

  for (final newerApproval in [false, true]) {
    testWidgets(
      'a second signature updates a delayed receipt, newer approval=$newerApproval',
      (tester) async {
        start();
        shop.unfinished = [_queued];
        api.verification = _processing;
        await billing.restorePurchases();
        expect(billing.hasUnsettledPurchase, isFalse);
        if (newerApproval) {
          await billing.loadPlans();
          await billing.purchase(billing.plans.first);
          shop.answer('pending');
          await tester.pump();
          expect(billing.approvalAsked, isTrue);
        }
        await tester.pump(const Duration(seconds: 2));
        shop.owned = [_current];
        await billing.restorePurchases(userInitiated: true);
        expect(shop.reads, ['owned', 'sync', 'owned']);
        expect(billing.hasUnsettledPurchase, isTrue);
        expect(billing.subscription?.hasAccess, isFalse);
        await tester.pump(const Duration(milliseconds: 2999));
        expect(api.count('verify'), 1);
        expect(shop.finished, isEmpty);
        api.verification = null;
        await tester.pump(const Duration(milliseconds: 1));
        expect(api.verified, [_queued.purchaseToken, _current.purchaseToken]);
        expect(shop.finished, [_current.purchaseToken]);
        expect(billing.approvalAsked, newerApproval);
        expect(billing.awaitingPaymentDecision, newerApproval);
        expect(billing.hasUnsettledPurchase, newerApproval);
      },
      variant: ios,
    );
  }

  testWidgets('a newly visible queue entry updates a delayed finish', (
    tester,
  ) async {
    start();
    shop.owned = [storePurchase('52')];
    api.verification = _processing;
    await billing.restorePurchases();
    shop.unfinished = [_queued];
    await billing.onAppResumed();
    expect(api.count('verify'), 1);
    expect(shop.finished, isEmpty);
    api.verification = null;
    await tester.pump(_delay);
    expect(api.verified, [_current.purchaseToken, _current.purchaseToken]);
    expect(shop.finished, [_queued.purchaseToken]);
  }, variant: ios);

  testWidgets('another device has finished the delayed transaction', (
    tester,
  ) async {
    start();
    shop.owned = [_current];
    api.verification = _processing;
    await billing.restorePurchases();
    shop.owned = [storePurchase('52')];
    await billing.onAppResumed();
    api.verification = null;
    await tester.pump(_delay);
    expect(api.count('verify'), 2);
    expect(shop.finished, isEmpty);
    expect(billing.hasUnsettledPurchase, isFalse);
  }, variant: ios);

  testWidgets('a queued retry protects a guest until confirmed withdrawal', (
    tester,
  ) async {
    start();
    shop.unfinished = [_queued];
    api.verification = _processing;
    await billing.restorePurchases();
    shop.unfinished = [];
    shop.owned = [paidReceipt];
    await billing.onAppResumed();
    expect(billing.holdsOnlyForeignReceipts, isFalse);
    api.subscription = subscriptionOf('app_store', 'withdrawn');
    await billing.onAppResumed();
    expect(billing.holdsOnlyForeignReceipts, isTrue);
    await tester.pump(_delay);
    // Both restores send the foreign receipt, never retrying the withdrawn one.
    expect(api.verified, [
      _queued.purchaseToken,
      paidReceipt.purchaseToken,
      paidReceipt.purchaseToken,
    ]);
    expect(shop.finished, isEmpty);
  }, variant: ios);

  for (final reason in [
    'current',
    'queued',
    'current unreadable',
    'queue unreadable',
    'queue incomplete',
    'web withdrawal',
    'no withdrawal',
    'concurrent update',
  ]) {
    testWidgets('a delayed retry survives $reason', (tester) async {
      start();
      shop.owned = [_current];
      api.verification = _processing;
      await billing.restorePurchases();
      shop.owned = reason == 'current' ? [_current] : [];
      if (reason == 'queued') shop.unfinished = [_queued];
      if (reason == 'current unreadable') {
        shop.readFailure = const PlayBillingException('unavailable');
      }
      shop.unfinishedUnreadable = reason == 'queue unreadable';
      shop.partialQueue = reason == 'queue incomplete';
      api.subscription = reason == 'no withdrawal'
          ? noSubscription
          : subscriptionOf(
              reason == 'web withdrawal' ? 'paypal' : 'app_store',
              'withdrawn',
            );
      if (reason == 'concurrent update') shop.queueGate = Completer<void>();
      final restoring = billing.onAppResumed();
      if (shop.queueGate case final gate?) {
        await tester.pump();
        shop.emit(PlayBillingEvent(type: 'purchases', purchases: [_current]));
        await tester.pump();
        gate.complete();
      }
      await restoring;
      expect(billing.hasUnsettledPurchase, isTrue);
      expect(billing.purchaseAllowed, isFalse);
      expect(api.count('verify'), 1);
      api.verification = null;
      await tester.pump(_delay);
      expect(api.count('verify'), 2);
      expect(shop.finished, [_current.purchaseToken]);
    }, variant: ios);
  }

  testWidgets('a withdrawal retires only the missing transaction', (
    tester,
  ) async {
    start();
    final other = storePurchase('53', acknowledged: false);
    shop.owned = [_current, other];
    api.verification = _processing;
    await billing.restorePurchases();
    api.subscription = subscriptionOf('app_store', 'withdrawn');
    shop.owned = [other];
    await billing.onAppResumed();
    expect(billing.hasUnsettledPurchase, isTrue);
    expect(api.count('verify'), 2);
    api.verification = null;
    await tester.pump(_delay);
    expect(api.count('verify'), 3);
    expect(shop.finished, [other.purchaseToken]);
    expect(billing.hasUnsettledPurchase, isFalse);
  }, variant: ios);

  testWidgets('a delayed mismatch checks local ownership at Retry-After', (
    tester,
  ) async {
    start();
    await billing.loadPlans();
    await billing.purchase(billing.plans.first);
    shop.owned = [_current];
    shop.unfinished = [_queued];
    api.verification = _processing;
    shop.answer('purchases', [_current]);
    await tester.pump();
    api.verification = null;
    api.down['verify'] = refusal(409, 'app_store_account_mismatch');
    const tick = Duration(milliseconds: 1);
    await tester.pump(_delay - tick);
    expect(api.count('verify'), 1);
    expect(billing.hasUnsettledPurchase, isTrue);
    expect(billing.holdsOnlyForeignReceipts, isFalse);
    await tester.pump(tick);
    expect(api.count('verify'), 2);
    expect(billing.holdsOnlyForeignReceipts, isTrue);
    expect(billing.canManagePlaySubscription, isFalse);
    expect(billing.subscription?.hasAccess, isFalse);
    expect(shop.reads, isNot(contains('sync')));
    expect(shop.finished, isEmpty);
  }, variant: ios);

  testWidgets('a cached refusal cannot confirm a different StoreKit owner', (
    tester,
  ) async {
    start();
    await billing.loadPlans();
    await billing.purchase(billing.plans.first);
    shop.owned = [_current];
    shop.partialQueue = true;
    api.down['verify'] = refusal(409, 'app_store_account_mismatch');
    shop.answer('purchases', [_current]);
    await tester.pump();
    expect(billing.storeAccountMismatch, isTrue);
    expect(billing.holdsOnlyForeignReceipts, isFalse);

    final changed = PlayPurchase(
      productId: 'premium',
      purchaseToken: 'new-signature',
      storeKitTransactionId: _current.storeKitTransactionId,
      state: 'purchased',
      obfuscatedAccountId: paidOwner,
      acknowledged: false,
    );
    shop.owned = [changed];
    shop.partialQueue = false;
    api.down['verify'] = refusal(503, 'app_store_unavailable');
    shop.answer('purchases', [changed]);
    await tester.pump();
    expect(api.count('verify'), 2);
    expect(billing.playCheckoutBlocked, isTrue);
    expect(billing.holdsOnlyForeignReceipts, isFalse);
    expect(shop.finished, isEmpty);
  }, variant: ios);

  testWidgets('a new login does not inherit a previous session refusal', (
    tester,
  ) async {
    start();
    api.down['verify'] = refusal(409, 'app_store_account_mismatch');
    shop.owned = [_current];
    await billing.restorePurchases();
    expect(billing.playCheckoutBlocked, isTrue);
    account = session(Object());
    billing.syncAccount();
    await billing.refreshSubscription();
    expect(billing.playCheckoutBlocked, isFalse);
    expect(billing.canManagePlaySubscription, isFalse);
  }, variant: ios);

  testWidgets('only a new decision on the refused transaction clears it', (
    tester,
  ) async {
    start();
    await billing.restorePurchases();
    api.down['verify'] = refusal(409, 'app_store_account_mismatch');
    shop.emit(PlayBillingEvent(type: 'purchases', purchases: [_current]));
    await tester.pump();
    expect(billing.playCheckoutBlocked, isTrue);
    expect(billing.receiptMessageEnded(billing.messageKey), isFalse);
    api.down.clear();
    api.verification = const BillingVerification(
      purchaseStatus: 'verified',
      subscription: noSubscription,
    );
    shop.emit(
      PlayBillingEvent(type: 'purchases', purchases: [storePurchase('53')]),
    );
    await tester.pump();
    expect(billing.playCheckoutBlocked, isTrue);
    expect(shop.finished, isEmpty);
    api.verification = null;
    shop.emit(PlayBillingEvent(type: 'purchases', purchases: [_current]));
    await tester.pump();
    expect(billing.subscription?.hasAccess, isTrue);
    expect(shop.finished, [_current.purchaseToken]);
    api.subscription = subscriptionOf('app_store', 'expired');
    await billing.refreshSubscription();
    expect(billing.playCheckoutBlocked, isFalse);
    expect(billing.purchaseAllowed, isTrue);
  }, variant: ios);

  for (final (code, message) in [
    (
      'app_store_account_mismatch',
      BillingController.appleAccountMismatchMessageKey,
    ),
    (
      'app_store_test_purchase_not_allowed',
      BillingController.testPurchaseRejectedMessageKey,
    ),
  ]) {
    testWidgets('a confirmed disappearance clears $code', (tester) async {
      start();
      api.subscription = subscriptionOf('paypal', 'past_due');
      api.down['verify'] = refusal(409, code);
      shop.owned = [_current];
      await billing.restorePurchases();
      api.subscription = subscriptionOf('paypal', 'expired');
      await billing.loadPlans();
      expect(billing.playCheckoutBlockedMessageKey, message);
      final canManage = code != 'app_store_account_mismatch';
      expect(billing.canManagePlaySubscription, canManage);
      await billing.purchase(billing.plans.first);
      expect(shop.launches, 0);
      expect(billing.messageKey, message);
      await billing.openManagement();
      expect(shop.managementOpened, canManage ? 1 : 0);
      api.down['verify'] = refusal(503);
      await billing.restorePurchases();
      expect(billing.playCheckoutBlockedMessageKey, message);
      expect(billing.hasUnsettledPurchase, isFalse);
      account = session(account.lineage!);
      billing.syncAccount();
      await billing.refreshSubscription();
      expect(billing.playCheckoutBlockedMessageKey, message);
      shop.owned = [];
      shop.readFailure = const PlayBillingException('unavailable');
      await billing.onAppResumed();
      expect(billing.purchaseAllowed, isFalse);
      expect(billing.canManagePlaySubscription, canManage);
      shop.readFailure = null;
      await billing.onAppResumed();
      expect(billing.purchaseAllowed, isTrue);
      expect(billing.canManagePlaySubscription, isFalse);
      expect(shop.finished, isEmpty);
    }, variant: ios);
  }
}
