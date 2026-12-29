import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';

import '../support/audit5_comptes_harness.dart';
import '../support/audit6_achats_harness.dart';
import '../support/interface_harness.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tapKey(tester, key);
}

Future<PurchaseHarness> _checkout(WidgetTester tester) async {
  usePhone(tester, phoneSe);
  final h = PurchaseHarness();
  addTearDown(h.dispose);
  await h.controller.initialize();
  await tester.pumpWidget(
    FuzeVpnApp(controller: h.controller, autoInitialize: false),
  );
  await tester.pumpAndSettle();
  await _tap(tester, 'welcome-start');
  await _tap(tester, 'subscription-plan-monthly');
  final buy = _key('subscription-continue');
  await tester.ensureVisible(buy);
  await tester.pumpAndSettle();
  await tester.tap(buy);
  await tester.pump();
  expect(h.shop.launches, 1);
  return h;
}

final _receipt = storePurchase('413', acknowledged: false);

// StoreKit can sign the same transaction again when reading its queue.
PlayPurchase _queued({String owner = storeOwner, String state = 'purchased'}) =>
    PlayPurchase(
      productId: 'premium',
      purchaseToken: 'jws-queue',
      storeKitTransactionId: _receipt.storeKitTransactionId,
      state: state,
      obfuscatedAccountId: owner,
      acknowledged: false,
      unfinishedOnly: true,
    );

void _refuseReceipt(PurchaseHarness h) {
  h.server.down['verify'] = refusal(409, 'app_store_account_mismatch');
  h.server.down['guest-restore'] = refusal(409, 'app_store_account_mismatch');
  h.shop.owned = [_receipt];
  h.shop.answer('purchases', [_receipt]);
}

class _DelayedQueue extends PurchaseShop {
  final release = Completer<void>();
  bool reading = false;
  final finished = <String>[];

  @override
  Future<List<PlayPurchase>> queryUnfinishedPurchases() async {
    reading = true;
    await release.future;
    return [_queued()];
  }

  @override
  Future<void> finishTransaction(String purchaseToken) async {
    finished.add(purchaseToken);
  }
}

void main() {
  setUpAll(loadAppFonts);

  for (final welcome in [false, true]) {
    final page = welcome ? 'welcome' : 'offers';
    testWidgets(
      'a newly refused StoreKit purchase can be recovered on $page without leaving the app',
      (tester) async {
        final h = await _checkout(tester);
        final original = h.store.credential;
        expect(original, isNotNull);
        if (welcome) h.shop.unfinished = [_queued()];
        _refuseReceipt(h);
        await tester.pumpAndSettle();
        if (welcome) {
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
        }

        final signIn = welcome ? 'welcome-sign-in' : 'subscription-sign-in';
        final restore = welcome
            ? 'welcome-restore'
            : 'subscription-selection-restore';
        final manage = welcome
            ? 'welcome-manage-subscription'
            : 'subscription-paywall-manage';
        expect(h.server.count('verify'), 1);
        expect(h.shop.reads, isNot(contains('sync')));
        expect(h.server.count('guest-restore'), 0);
        expect(h.controller.canManageUnlinkedGuestReceipt, isFalse);
        expect(_key(manage), findsNothing);
        expect(tester.widget<OutlinedButton>(_key(signIn)).enabled, isTrue);
        expect(tester.widget<TextButton>(_key(restore)).enabled, isTrue);

        await _tap(tester, restore);
        expect(h.server.count('guest-restore'), 1);
        expect(h.server.credentials, hasLength(2));
        expect(h.server.credentials.first, original);
        expect(h.server.credentials.last, isNot(original));
        expect(h.store.credential, original);
        expect(h.controller.canManageUnlinkedGuestReceipt, isTrue);
        expect(h.controller.canShowHome, isFalse);
        await _tap(tester, manage);
        expect(h.server.count('verify'), 1);
        expect(h.shop.managementOpened, 1);
        expect(h.shop.launches, 1);
      },
      variant: iosOnly,
    );
  }

  for (final condition in [
    'partial queue',
    'no current receipt',
    'another transaction',
    'same transaction with a different owner',
    'pending transaction',
  ]) {
    testWidgets('keep the guest with $condition', (tester) async {
      final h = PurchaseHarness();
      addTearDown(h.dispose);
      await h.controller.initialize();
      await h.controller.beginGuestPurchase(storePlan('monthly'));
      expect(h.shop.launches, 1);
      _refuseReceipt(h);
      switch (condition) {
        case 'partial queue':
          h.shop.unfinishedIncomplete = true;
        case 'no current receipt':
          h.shop.owned = [];
        case 'another transaction':
          h.shop.owned.add(storePurchase('414'));
        case 'same transaction with a different owner':
          h.shop.unfinished = [_queued(owner: paidOwner)];
        case 'pending transaction':
          h.shop.unfinished = [_queued(state: 'pending')];
      }
      await tester.pump();
      expect(h.server.count('verify'), 1);
      expect(h.controller.billing.isBusy, isFalse);
      expect(h.controller.canSwitchForRestore, isFalse);
      expect(await h.controller.restoreWithFreshGuestCredential(), isFalse);
      expect(h.server.count('guest-restore'), 0);
      expect(h.userId, 'guest-1');
      expect(h.controller.canManageUnlinkedGuestReceipt, isFalse);
    }, variant: iosOnly);
  }

  testWidgets('an old queue cannot block a new login', (tester) async {
    final shop = _DelayedQueue()..owned = [_receipt];
    final server = PurchaseServer()
      ..down['verify'] = refusal(409, 'app_store_account_mismatch');
    BillingAccount login(String id) =>
        BillingAccount(userId: id, accessToken: 'test-$id', scope: Object());
    var account = login('first');
    final billing = BillingController(
      gateway: shop,
      api: server,
      currentAccount: () => account,
    );
    addTearDown(billing.dispose);
    await billing.loadPlans();
    await billing.purchase(billing.plans.first);
    shop.answer('purchases', [_receipt]);
    await tester.pump();
    expect(shop.reading, isTrue);
    expect(billing.holdsOnlyForeignReceipts, isFalse);
    account = login('second');
    billing.syncAccount();
    await billing.refreshSubscription();
    shop.release.complete();
    await tester.pump();
    expect(billing.playCheckoutBlocked, isFalse);
    expect(billing.purchaseAllowed, isTrue);
    expect(billing.messageKey, isNull);
    expect(server.count('verify'), 1);
    expect(shop.finished, isEmpty);
  }, variant: iosOnly);
}
