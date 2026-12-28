import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';

import 'support/audit5_comptes_harness.dart';
import 'support/audit6_achats_harness.dart';
import 'support/interface_harness.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _launch(WidgetTester t, PurchaseHarness h) async {
  addTearDown(h.dispose);
  await h.controller.initialize();
  await t.pump();
  await t.pumpWidget(
    FuzeVpnApp(controller: h.controller, autoInitialize: false),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String k) async {
  await t.ensureVisible(_key(k));
  await t.pumpAndSettle();
  await t.tap(_key(k));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  for (final failure in ['cancelled', 'network']) {
    testWidgets(
      'audit9 guest approval remains visible after restore $failure',
      (t) async {
        usePhone(t, phoneSe);
        final h = PurchaseHarness();
        await _launch(t, h);
        await _tap(t, 'welcome-start');
        await _tap(t, 'subscription-plan-monthly');
        h.shop.sheetAnswer = 'pending';
        await _tap(t, 'subscription-continue');
        expect(h.controller.billing.hasUnsettledPurchase, true);
        final pending = t
            .element(_key('subscription-selection-restore'))
            .copy('billing.pending');
        final restoreFailure = t
            .element(_key('subscription-selection-restore'))
            .copy('billing.restoreError');
        final expectedFailure = failure == 'network'
            ? findsOneWidget
            : findsNothing;
        expect(find.text(pending), findsOneWidget);
        h.shop.syncFailure = failure;
        await _tap(t, 'subscription-selection-restore');
        expect(h.controller.billing.awaitingPaymentDecision, true);
        expect(h.controller.billing.approvalAsked, true);
        final screenCount = find.text(pending).evaluate().length;
        expect(find.text(restoreFailure), expectedFailure);
        final visible = h.controller.billing.messageKey;
        await t.tap(find.byType(BackButton));
        await t.pumpAndSettle();
        expect(_key('welcome-start'), findsOneWidget);
        final homeCount = find.text(pending).evaluate().length;
        expect(find.text(restoreFailure), expectedFailure);
        final guest = h.controller.guestMessageKey;
        final paid = h.payGuest();
        h.shop.emit(PlayBillingEvent(type: 'purchases', purchases: [paid]));
        await t.pumpAndSettle();
        expect(h.controller.profile?.canUseVpn, true);
        expect(
          [screenCount, homeCount],
          [1, 1],
          reason: 'paywall=$visible welcome=$guest',
        );
      },
      variant: iosOnly,
    );
  }

  for (final reopen in [false, true]) {
    testWidgets(
      'audit9 retry VPN profile during missing direct response reopen=$reopen',
      (t) async {
        usePhone(t, phoneSe);
        final h = PurchaseHarness();
        await _launch(t, h);
        await _tap(t, 'welcome-start');
        await _tap(t, 'subscription-plan-monthly');
        final buy = _key('subscription-continue');
        await t.ensureVisible(buy);
        await t.pumpAndSettle();
        await t.tap(buy);
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        expect(h.shop.launches, 1);
        expect(h.controller.billing.awaitingPaymentDecision, true);
        h.server.down['me'] = networkDown;
        h.shop.emit(
          PlayBillingEvent(
            type: 'purchases',
            purchases: [storePurchase('271', acknowledged: false)],
          ),
        );
        await t.pumpAndSettle();
        expect(h.controller.billing.subscription?.hasAccess, true);
        expect(h.controller.profile?.canUseVpn, false);
        expect(h.controller.canShowHome, false);
        expect(h.controller.billing.canRefreshSubscription, true);
        final refresh = _key('subscription-access-refresh');
        expect(t.widget<ButtonStyleButton>(refresh).enabled, true);
        h.server.down.remove('me');
        h.server.allowVpn(true);
        if (reopen) {
          await t.tap(find.byType(BackButton));
          await t.pumpAndSettle();
          await t.ensureVisible(_key('welcome-start'));
          await t.pumpAndSettle();
          await t.tap(_key('welcome-start'));
          for (var i = 0; i < 30; i++) {
            await t.pump(const Duration(milliseconds: 500));
          }
        }
        final enabled = t.widget<ButtonStyleButton>(refresh).enabled;
        expect(h.controller.billing.canRefreshSubscription, true);
        final before = h.server.count('me');
        await t.ensureVisible(refresh);
        await t.pump();
        await t.tap(refresh);
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(h.controller.billing.awaitingPaymentDecision, true);
        final state = [
          enabled,
          h.server.count('me') > before,
          h.controller.profile?.canUseVpn,
          h.controller.canShowHome,
        ];
        h.shop.answer('cancelled');
        await t.pumpAndSettle();
        expect(state, [
          true,
          true,
          true,
          true,
        ], reason: 'Enabled refresh, profile read, VPN right, home admission');
      },
      variant: iosOnly,
    );
  }
}
