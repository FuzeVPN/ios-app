// Purchase messages: a check that nobody asked for stays silent when it fails
// for the moment, and an outage is never announced as a service that does not
// exist yet.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';

import 'support/audit5_comptes_harness.dart';

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<AccountsHarness> account() async {
    final h = AccountsHarness.registered();
    addTearDown(h.dispose);
    await h.start();
    return h;
  }

  group('return to the app', () {
    /// A purchase of this session, verified and announced.
    Future<AccountsHarness> purchased() async {
      final h = await account();
      final billing = h.controller.billing;
      await billing.loadPlans();
      await billing.purchase(billing.plans.first);
      h.shop.owned = [storePurchase('1')];
      h.shop.emit(
        PlayBillingEvent(
          type: 'purchases',
          obfuscatedAccountId: storeOwner,
          purchases: [storePurchase('1', acknowledged: false)],
        ),
      );
      await pumpEventQueue();
      expect(billing.messageKey, 'billing.success');
      expect(billing.hasUnsettledPurchase, isFalse);
      return h;
    }

    /// A subscriber whose access is known, without any message.
    Future<AccountsHarness> subscriber() async {
      final h = await account();
      h.server.subscription = activeSubscription;
      h.shop.owned = [storePurchase('1')];
      await h.controller.billing.refreshSubscription();
      await h.away();
      expect(h.server.count('verify'), 1);
      expect(h.controller.billing.subscription?.hasAccess, isTrue);
      expect(h.controller.billing.messageKey, isNull);
      return h;
    }

    for (final failure in <Object>[refusal(503), refusal(429), networkDown]) {
      test('$failure of the check keeps the success of a purchase', () async {
        final h = await purchased();
        final billing = h.controller.billing;
        final checked = h.server.count('verify');
        h.server.down['verify'] = failure;
        await h.away();
        expect(h.server.count('verify'), greaterThan(checked));
        expect(billing.messageKey, 'billing.success');
        expect(billing.hasUnsettledPurchase, isFalse);
        expect(billing.subscription?.hasAccess, isTrue);
      });

      test('$failure of the check tells a subscriber nothing', () async {
        final h = await subscriber();
        final billing = h.controller.billing;
        final checked = h.server.count('verify');
        h.server.down['verify'] = failure;
        await h.away();
        expect(h.server.count('verify'), greaterThan(checked));
        expect(billing.messageKey, isNull);
        expect(billing.hasUnsettledPurchase, isFalse);
        h.server.down.clear();
        await h.away();
        expect(billing.messageKey, isNull);
      });

      test('$failure of the access read tells a subscriber nothing', () async {
        final h = await subscriber();
        h.server.down['subscription'] = failure;
        h.server.down['context'] = failure;
        await h.away();
        expect(h.controller.billing.messageKey, isNull);
        expect(h.controller.billing.subscription?.hasAccess, isTrue);
      });
    }

    test('a receipt of another account is still reported', () async {
      final h = await subscriber();
      h.server.down['verify'] = refusal(409, 'app_store_account_mismatch');
      await h.away();
      expect(h.controller.billing.messageKey, isNotNull);
    });

    test('a requested restore still reports the failure', () async {
      final h = await subscriber();
      h.server.down['verify'] = refusal(503);
      await h.controller.billing.restorePurchases();
      expect(h.controller.billing.messageKey, isNotNull);
      expect(h.controller.billing.messageKey, isNot('billing.success'));
      expect(h.controller.billing.messageKey, isNot('billing.restored'));
    });
  });

  group('launch', () {
    /// The app opened on a stored receipt while [breakDown] is in force.
    Future<AccountsHarness> launched({
      required bool subscribed,
      required void Function(AccountsHarness h, LaunchCheckGateway shop)
      breakDown,
    }) async {
      final shop = LaunchCheckGateway();
      final h = AccountsHarness.registered(shop: shop);
      addTearDown(h.dispose);
      if (subscribed) h.server.subscription = activeSubscription;
      shop.owned = [storePurchase('1')];
      breakDown(h, shop);
      await h.start();
      expect(h.controller.billing.isBusy, isFalse);
      return h;
    }

    for (final (name, route, breakDown)
        in <
          (String, String?, void Function(AccountsHarness, LaunchCheckGateway))
        >[
          for (final failure in <Object>[
            refusal(503),
            refusal(429),
            networkDown,
          ])
            (
              '$failure of the check',
              'verify',
              (h, _) => h.server.down['verify'] = failure,
            ),
          (
            '503 of the purchase context',
            'context',
            (h, _) => h.server.down['context'] = refusal(503),
          ),
          (
            'failure of the store',
            null,
            (_, shop) =>
                shop.readFailure = const PlayBillingException('unavailable'),
          ),
        ]) {
      test('$name tells a subscriber nothing, then or later', () async {
        final h = await launched(subscribed: true, breakDown: breakDown);
        final billing = h.controller.billing;
        if (route != null) expect(h.server.count(route), greaterThan(0));
        expect(billing.subscription?.hasAccess, isTrue);
        expect(billing.messageKey, isNull);
        expect(billing.hasUnsettledPurchase, isFalse);
        // No purchase was made: its success is not announced either.
        h.server.down.clear();
        (h.shop as LaunchCheckGateway).readFailure = null;
        await h.away();
        expect(billing.messageKey, isNull);
        expect(h.server.count('verify'), greaterThan(0));
      });

      test('$name is told to who has no access', () async {
        final h = await launched(subscribed: false, breakDown: breakDown);
        expect(h.controller.billing.messageKey, isNotNull);
      });
    }

    test('a receipt of another account is still reported', () async {
      final h = await launched(
        subscribed: true,
        breakDown: (h, _) => h.server.down['verify'] = refusal(
          409,
          'app_store_account_mismatch',
        ),
      );
      expect(
        h.controller.billing.messageKey,
        BillingController.appleAccountMismatchMessageKey,
      );
    });
  });

  group('failed access read', () {
    final actions = <String, Future<void> Function(BillingController)>{
      'refresh': (billing) => billing.refreshSubscription(),
      'offers': (billing) => billing.loadPlans(),
      'purchase': (billing) => billing.purchase(storePlan('monthly')),
      'restore': (billing) => billing.restorePurchases(),
    };
    for (final MapEntry(key: name, value: action) in actions.entries) {
      for (final (status, message) in [
        (500, 'guest.serviceUnavailable'),
        (503, 'guest.serviceUnavailable'),
        (429, 'guest.serviceUnavailable'),
        (404, 'billing.comingSoon'),
      ]) {
        test('$name, $status: $message', () async {
          final h = await account();
          final billing = h.controller.billing;
          if (name == 'purchase') await billing.loadPlans();
          h.server.down['subscription'] = refusal(status);
          h.server.down['context'] = refusal(status);
          await action(billing);
          await pumpEventQueue();
          expect(billing.messageKey, message);
          expect(h.shop.launches, 0);
        });
      }
    }
  });
}
