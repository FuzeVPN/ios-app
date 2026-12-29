import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';

import '../support/audit5_comptes_harness.dart';
import '../support/audit6_achats_harness.dart';
import '../support/interface_harness.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

String _copy(WidgetTester t, String key) =>
    t.element(find.byType(Scaffold).last).copy(key);

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(_key(key));
  await t.pumpAndSettle();
  await tapKey(t, key);
}

Future<PurchaseHarness> _offers(WidgetTester t) async {
  usePhone(t, phoneSe);
  final h = PurchaseHarness();
  addTearDown(h.dispose);
  await h.controller.initialize();
  await t.pumpWidget(
    FuzeVpnApp(controller: h.controller, autoInitialize: false),
  );
  await t.pumpAndSettle();
  await _tap(t, 'welcome-start');
  await _tap(t, 'subscription-plan-monthly');
  return h;
}

Future<void> _approval(WidgetTester t, PurchaseHarness h) async {
  h.shop.sheetAnswer = 'pending';
  await _tap(t, 'subscription-continue');
  expect(h.controller.billing.approvalAsked, isTrue);
}

Future<void> _paid(WidgetTester t, PurchaseHarness h) async {
  h.server.down['me'] = networkDown;
  h.shop.emit(PlayBillingEvent(type: 'purchases', purchases: [h.payGuest()]));
  await t.pumpAndSettle();
  expect(h.controller.billing.subscription?.hasAccess, isTrue);
  expect(h.controller.canShowHome, isFalse);
}

class _ManagementShop extends LaunchCheckGateway {
  String? failure;
  Completer<void>? gate;

  @override
  Future<void> openSubscriptionManagement() async {
    managementOpened++;
    await gate?.future;
    if (failure case final code?) throw PlayBillingException(code);
  }
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('welcome rechecks paid access once and retires the action', (
    t,
  ) async {
    final h = await _offers(t);
    await _approval(t, h);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await _paid(t, h);
    final refresh = _key('welcome-access-refresh');
    final failure = _copy(t, 'guest.serviceUnavailable');
    expect(find.text(_copy(t, 'billing.active')), findsOneWidget);
    expect(find.text(failure), findsOneWidget);
    expect(find.text(_copy(t, 'billing.pending')), findsNothing);
    await t.ensureVisible(refresh);
    await t.pumpAndSettle();
    final before = h.server.count('me');
    h.server.latency = const Duration(milliseconds: 100);
    await t.tap(refresh);
    await t.tap(refresh);
    await t.pump(const Duration(milliseconds: 150));
    expect(t.widget<ButtonStyleButton>(refresh).enabled, isFalse);
    await t.pump(const Duration(milliseconds: 150));
    await t.pump(const Duration(milliseconds: 150));
    await t.pumpAndSettle();
    expect(h.server.count('me') - before, 1);
    expect(find.text(failure), findsOneWidget);
    expect(t.widget<ButtonStyleButton>(refresh).enabled, isTrue);
    h.server.down.remove('me');
    await _tap(t, 'welcome-access-refresh');
    expect(h.controller.canShowHome, isTrue);
    expect(h.shop.launches, 1);
    expect(refresh, findsNothing);
    expect(find.text(failure), findsNothing);
    await h.controller.signOut();
    await t.pumpAndSettle();
    expect(_key('welcome-start'), findsOneWidget);
    expect(refresh, findsNothing);
    expect(find.text(_copy(t, 'billing.active')), findsNothing);
  }, variant: iosOnly);

  for (final waiting in [false, true]) {
    testWidgets('one existing profile read answers refresh, sheet=$waiting', (
      t,
    ) async {
      final h = await _offers(t);
      if (waiting) {
        await t.ensureVisible(_key('subscription-continue'));
        await t.pumpAndSettle();
        await t.tap(_key('subscription-continue'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
      } else {
        await _approval(t, h);
      }
      await _paid(t, h);
      expect(h.controller.billing.awaitingPaymentDecision, waiting);
      final before = h.server.count('me');
      h.server.latency = const Duration(milliseconds: 100);
      final read = h.controller.refreshGuestAccount();
      final access = h.controller.refreshPaidAccess();
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(await read, isFalse);
      await access;
      expect(h.server.count('me') - before, 1);
      expect(h.controller.paidProfileUnavailable, isTrue);
      h.server.down.clear();
      h.server.latency = Duration.zero;
      await h.controller.billing.refreshSubscription();
      await t.pumpAndSettle();
      expect(h.controller.canShowHome, isTrue);
      expect(h.server.count('me') - before, 2);
      expect(h.controller.paidProfileUnavailable, isFalse);
      expect(h.controller.billing.awaitingPaymentDecision, waiting);
      if (waiting) {
        h.shop.answer('cancelled');
        await t.pumpAndSettle();
      }
      expect(h.controller.canShowHome, isTrue);
      expect(h.shop.launches, 1);
    }, variant: iosOnly);
  }

  for (final fail in [false, true]) {
    testWidgets('a running catalogue cannot delay access, failure=$fail', (
      t,
    ) async {
      final h = await _offers(t);
      await _approval(t, h);
      await _paid(t, h);
      final refresh = _key('subscription-access-refresh');
      final gate = h.shop.catalogueGate = Completer<void>();
      if (fail) h.shop.catalogueFailure = 'network';
      final catalogue = h.controller.billing.loadPlans();
      await t.pump();
      expect(h.controller.billing.isLoadingCatalog, isTrue);
      expect(t.widget<ButtonStyleButton>(refresh).enabled, isTrue);
      h.server.down.clear();
      await _tap(t, 'subscription-access-refresh');
      expect(h.controller.canShowHome, isTrue);
      expect(h.controller.billing.isLoadingCatalog, isTrue);
      gate.complete();
      await catalogue;
      await t.pumpAndSettle();
      expect(h.controller.canShowHome, isTrue);
      expect(h.shop.launches, 1);
    }, variant: iosOnly);
  }

  for (final (status, wait) in [(429, 60), (503, 17)]) {
    testWidgets(
      'guest recovery after $status waits ${wait}s and reuses the fresh credential',
      (t) async {
        final h = AccountsHarness()..shop.owned = [paidReceipt];
        addTearDown(h.dispose);
        final c = h.controller;
        await c.initialize();
        h.server.down['guest-restore'] = refusal(
          409,
          'app_store_account_mismatch',
        );
        expect(await c.restoreGuestPurchases(), isFalse);
        final refused = h.store.pendingCredential;
        h.server.down['guest-restore'] = ApiException(
          statusCode: status,
          errorCode: status == 429 ? 'rate_limited' : 'app_store_unavailable',
          retryAfterSeconds: 17,
        );
        expect(await c.restoreWithFreshGuestCredential(), isFalse);
        final fresh = h.store.pendingCredential;
        expect(fresh, isNot(refused));
        expect(h.server.count('guest-restore'), 2);
        expect(c.isGuestActionBusy, isTrue);
        expect(c.canManageUnlinkedGuestReceipt, isFalse);
        await t.pump(Duration(seconds: wait - 1));
        expect(await c.restoreWithFreshGuestCredential(), isFalse);
        expect(h.server.count('guest-restore'), 2);
        await t.pump(const Duration(seconds: 1));
        expect(c.isGuestActionBusy, isFalse);
        h.server.down['guest-restore'] = refusal(
          409,
          'app_store_account_mismatch',
        );
        expect(await c.restoreWithFreshGuestCredential(), isFalse);
        expect(h.server.credentials, [refused, fresh, fresh]);
        expect(c.canManageUnlinkedGuestReceipt, isTrue);
      },
      variant: iosOnly,
    );
  }

  testWidgets(
    'unclaimed restore keeps sign-in available before either guest consent',
    (t) async {
      usePhone(t, phoneSe);
      const receipt = PlayPurchase(
        productId: 'premium',
        purchaseToken: 'jws-no-account',
        storeKitTransactionId: '105',
        state: 'purchased',
        obfuscatedAccountId: null,
        acknowledged: false,
      );
      final h = AccountsHarness()..shop.owned = [receipt];
      addTearDown(h.dispose);
      h.server.down['guest-restore'] = refusal(
        409,
        'app_store_purchase_unclaimed',
      );
      await h.controller.initialize();
      await t.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await t.pumpAndSettle();
      await _tap(t, 'welcome-restore');
      expect(_key('welcome-start'), findsNothing);
      expect(t.widget<OutlinedButton>(_key('welcome-sign-in')).enabled, isTrue);
      final proceed = _key('guest-recovery-continue');
      expect(t.widget<FilledButton>(proceed).enabled, isFalse);
      await _tap(t, 'guest-recovery-terms');
      expect(t.widget<FilledButton>(proceed).enabled, isFalse);
      await _tap(t, 'guest-recovery-privacy');
      expect(t.widget<FilledButton>(proceed).enabled, isTrue);
      expect(h.server.count('guest'), 0);
      await _tap(t, 'guest-recovery-continue');
      expect(h.server.consents, [(true, true)]);
      expect(h.server.verifications, [
        (h.controller.token, receipt.purchaseToken),
      ]);
    },
    variant: iosOnly,
  );

  testWidgets(
    'the paywall also offers login or guest after an unclaimed restore',
    (t) async {
      final h = await _offers(t);
      h.shop.owned = [
        const PlayPurchase(
          productId: 'premium',
          purchaseToken: 'jws-no-account',
          storeKitTransactionId: '105',
          state: 'purchased',
          obfuscatedAccountId: null,
          acknowledged: false,
        ),
      ];
      h.server.down['guest-restore'] = refusal(
        409,
        'app_store_purchase_unclaimed',
      );
      await _tap(t, 'subscription-continue');
      expect(
        t.widget<OutlinedButton>(_key('subscription-sign-in')).enabled,
        isTrue,
      );
      expect(h.server.count('guest'), 0);
      expect(h.shop.launches, 0);
      await _tap(t, 'guest-recovery-terms');
      await _tap(t, 'guest-recovery-privacy');
      await _tap(t, 'guest-recovery-continue');
      expect(h.server.consents, [(true, true)]);
      expect(h.server.verifications, [(h.controller.token, 'jws-no-account')]);
      expect(h.shop.launches, 0);
    },
    variant: iosOnly,
  );

  testWidgets('management retries without restore and tracks its receipt', (
    t,
  ) async {
    final shop = _ManagementShop()..owned = [paidReceipt];
    final h = AccountsHarness(shop: shop);
    addTearDown(h.dispose);
    h.server.down['guest-restore'] = refusal(409, 'app_store_account_mismatch');
    final c = h.controller;
    await c.initialize();
    expect(await c.restoreGuestPurchases(), isFalse);
    expect(c.canManageUnlinkedGuestReceipt, isFalse);
    expect(await c.restoreWithFreshGuestCredential(), isFalse);
    for (final outcome in ['unavailable', 'cancelled', null]) {
      shop.failure = outcome;
      final gate = shop.gate = Completer<void>();
      final opening = c.openUnlinkedGuestReceiptManagement();
      await c.openUnlinkedGuestReceiptManagement();
      expect(c.billing.isManaging, isTrue);
      gate.complete();
      await opening;
      expect(c.billing.isManaging, isFalse);
      expect(c.canManageUnlinkedGuestReceipt, isTrue);
      expect(
        c.guestMessageKey,
        outcome == 'unavailable'
            ? 'billing.managementError'
            : 'billing.playReceiptUnlinked',
      );
    }
    expect(h.server.count('guest-restore'), 2);
    expect(shop.managementOpened, 3);
    shop.readFailure = const PlayBillingException('network');
    await c.restoreGuestPurchases();
    expect(c.canManageUnlinkedGuestReceipt, isTrue);
    shop
      ..readFailure = null
      ..owned = [storePurchase('82')];
    h.server.down['guest-restore'] = refusal(409, 'account_login_required');
    await c.restoreGuestPurchases();
    expect(c.canManageUnlinkedGuestReceipt, isFalse);
    expect(c.guestMessageKey, 'guest.loginRequired');
  }, variant: iosOnly);

  testWidgets('a late management failure cannot follow a new account', (
    t,
  ) async {
    final shop = _ManagementShop()..owned = [paidReceipt];
    final h = AccountsHarness(shop: shop);
    addTearDown(h.dispose);
    h.server.down['guest-restore'] = refusal(409, 'app_store_account_mismatch');
    final c = h.controller;
    await c.initialize();
    expect(await c.restoreGuestPurchases(), isFalse);
    expect(c.canManageUnlinkedGuestReceipt, isFalse);
    expect(await c.restoreWithFreshGuestCredential(), isFalse);
    shop.failure = 'unavailable';
    final gate = shop.gate = Completer<void>();
    final opening = c.openUnlinkedGuestReceiptManagement();
    shop.owned = [];
    expect(
      await c.signIn(email: 'a@example.test', password: 'fixture-password'),
      isTrue,
    );
    expect(c.canManageUnlinkedGuestReceipt, isFalse);
    gate.complete();
    await opening;
    await t.pump();
    expect(c.guestMessageKey, isNot('billing.managementError'));
    expect(c.billing.messageKey, isNot('billing.managementError'));
    expect(c.billing.subscription?.hasAccess, isFalse);
    expect(h.server.count('subscription'), 1);
    expect(shop.managementOpened, 1);
  }, variant: iosOnly);

  testWidgets('the next change still requires a new offer choice', (t) async {
    final h = await _offers(t);
    for (final trial in [true, false]) {
      h.shop.plans = [storePlan('monthly', trial: trial), storePlan('yearly')];
      await _tap(t, 'subscription-continue');
      expect(h.shop.launches, 0);
      expect(h.controller.guestMessageKey, 'billing.offerChanged');
      expect(
        t.widget<FilledButton>(_key('subscription-continue')).enabled,
        isFalse,
      );
      await _tap(t, 'subscription-plan-monthly');
      expect(h.controller.guestMessageKey, isNull);
    }
    h.shop.sheetAnswer = 'cancelled';
    await _tap(t, 'subscription-continue');
    expect(h.shop.launches, 1);
  }, variant: iosOnly);

  for (final approval in [false, true]) {
    testWidgets('one live restore status retains approval=$approval', (
      t,
    ) async {
      final h = await _offers(t);
      if (approval) await _approval(t, h);
      final restore = _key('subscription-selection-restore');
      await t.ensureVisible(restore);
      await t.pumpAndSettle();
      final gate = h.shop.syncGate = Completer<void>();
      await t.tap(restore);
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      final messages = {
        _copy(t, 'billing.restoring'),
        _copy(t, 'billing.verifying'),
      };
      final progress = find.byWidgetPredicate(
        (w) => w is Text && messages.contains(w.data),
      );
      expect(progress, findsOneWidget);
      await t.ensureVisible(progress);
      await t.pump();
      final spoken = announced(t).where(messages.contains).toList();
      final pending = find.text(_copy(t, 'billing.pending')).evaluate().length;
      gate.complete();
      await t.pumpAndSettle();
      expect(spoken, hasLength(1));
      expect(pending, approval ? 1 : 0);
    }, variant: iosOnly);
  }
}
