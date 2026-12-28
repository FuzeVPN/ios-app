import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';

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

class _RecordingShop extends LaunchCheckGateway {
  final payments = <PlaySubscriptionPlan>[];
  @override
  Future<void> launchSubscription({
    required PlaySubscriptionPlan plan,
    required String obfuscatedAccountId,
  }) async {
    payments.add(plan);
    return super.launchSubscription(
      plan: plan,
      obfuscatedAccountId: obfuscatedAccountId,
    );
  }
}

void main() {
  setUpAll(loadAppFonts);

  for (final late in [false, true]) {
    testWidgets('audit9 delete manager follows App Store arrival late=$late', (
      t,
    ) async {
      usePhone(t, phoneSe);
      final h = PurchaseHarness.registered();
      await _launch(t, h);
      await t.tap(find.byIcon(Icons.person_outline).last);
      await t.pumpAndSettle();
      await scrollToSee(t, _key('delete-account'));
      Future<void> receive() async {
        h.server.verifiedCanUseVpn = true;
        h.shop.emit(
          PlayBillingEvent(
            type: 'purchases',
            purchases: [storePurchase('801', acknowledged: false)],
          ),
        );
        await t.pumpAndSettle();
      }

      if (!late) await receive();
      await _tap(t, 'delete-account');
      if (late) await receive();
      expect(h.server.count('verify'), 1);
      expect(h.server.count('deletion'), 0);
      expect(h.controller.billing.subscription?.provider, 'app_store');
      expect(h.controller.billing.subscription?.hasAccess, true);
      expect(_key('delete-account-warning'), findsOneWidget);
      expect(_key('delete-account-manage-app_store'), findsOneWidget);
    }, variant: iosOnly);
  }

  // Preserve both accepted gestures in this frame, before Flutter repaints.
  for (final (before, after, waited) in [
    ('yearly', 'monthly', true),
    ('yearly', 'monthly', false),
    ('monthly', 'yearly', true),
    ('monthly', 'yearly', false),
  ]) {
    final direction = after == 'yearly' ? ' yearly' : '';
    testWidgets('audit9 checkout uses latest plan$direction waited=$waited', (
      t,
    ) async {
      usePhone(t, const Phone(1024, 1366, 24, 20));
      final shop = _RecordingShop()..sheetAnswer = 'cancelled';
      final h = AccountsHarness(shop: shop);
      addTearDown(h.dispose);
      await h.controller.initialize();
      await t.pump();
      await t.pumpWidget(
        interfaceApp(
          h.controller,
          home: () => WelcomePage(controller: h.controller),
        ),
      );
      await t.pumpAndSettle();
      await _tap(t, 'welcome-start');
      await _tap(t, 'subscription-plan-$before');
      final selected = _key('subscription-plan-$after');
      final go = _key('subscription-continue');
      expect(selected.hitTestable(), findsOneWidget);
      expect(go.hitTestable(), findsOneWidget);
      expect(t.widget<FilledButton>(go).enabled, isTrue);
      await t.tap(selected);
      if (waited) await t.pump();
      await t.tap(go);
      await t.pumpAndSettle();
      expect(
        t
            .getSemantics(selected)
            .getSemanticsData()
            .flagsCollection
            .isSelected
            .name,
        'isTrue',
      );
      expect(shop.payments.map((plan) => plan.basePlanId), [after]);
      expect(shop.payments.single.sameOffer(storePlan(after)), isTrue);
    }, variant: iosOnly);
  }
}
