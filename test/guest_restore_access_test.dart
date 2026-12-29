import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';
import 'support/audit6_achats_harness.dart';
import 'support/interface_harness.dart' as ui;

class _HeldRenewal extends PurchaseServer {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<GuestSessionResult> createGuestSession({
    required String guestCredential,
    bool termsAccepted = false,
    bool privacyAccepted = false,
  }) async {
    if (guests.containsKey(guestCredential)) {
      started.complete();
      await release.future;
    }
    return super.createGuestSession(
      guestCredential: guestCredential,
      termsAccepted: termsAccepted,
      privacyAccepted: privacyAccepted,
    );
  }
}

void main() {
  Future<PurchaseHarness> checkout() async {
    final h = PurchaseHarness();
    addTearDown(h.dispose);
    await h.start();
    await h.leaveCheckout();
    h.shop.reads.clear();
    return h;
  }

  test('a pending payment survives a change of store and access token '
      'until the service permits checkout again', () async {
    final h = await checkout();
    final old = h.controller.token;
    final credential = h.store.credential;
    h.server
      ..purchaseAllowed = false
      ..verification = const BillingVerification(
        purchaseStatus: 'pending',
        subscription: noSubscription,
      );
    h.shop.answer('purchases', [storePurchase('62', acknowledged: false)]);
    await pumpEventQueue();
    expect(h.controller.billing.hasUnsettledPurchase, isTrue);
    h.server.once['context'] = [unauthorized];
    expect(await h.controller.restoreGuestPurchases(), isFalse);
    expect(h.controller.token, isNot(old));
    expect(h.controller.billing.hasUnsettledPurchase, isTrue);
    expect(h.controller.guestMessageKey, 'billing.pending');
    expect(h.controller.billing.holdsOnlyForeignReceipts, isFalse);
    expect(
      await h.controller.beginGuestPurchase(storePlan('monthly')),
      isFalse,
    );
    expect(h.shop.launches, 1);
    expect(h.server.count('guest-restore'), 0);
    expect(h.store.credential, credential);
    expect(h.store.pendingCredential, isNull);
    expect(h.store.causes, isEmpty);

    h.server.purchaseAllowed = true;
    expect(await h.controller.restoreGuestPurchases(), isFalse);
    expect(h.userId, 'guest-1');
    expect(h.controller.canRestoreWithFreshGuestCredential, isTrue);
    h.server.verification = null;
    expect(await h.controller.restoreWithFreshGuestCredential(), isTrue);
    expect(h.userId, 'guest-paid');
    expect(h.store.credential, isNot(credential));
    expect(h.controller.billing.hasUnsettledPurchase, isFalse);
  });

  for (final route in ['subscription', 'context']) {
    test(
      'a second refusal of $route ends the restore before store sync',
      () async {
        final h = await checkout();
        final opened = h.server.count('guest');
        final reads = h.server.count(route);
        h.server.down[route] = unauthorized;
        expect(await h.controller.restoreGuestPurchases(), isFalse);
        await pumpEventQueue();
        expect(h.server.count('guest'), opened + 1);
        expect(h.server.count(route), reads + 2);
        expect(h.server.count('guest-restore'), 0);
        expect(h.shop.reads, isEmpty);
        expect(h.userId, 'guest-1');
        expect(h.controller.isGuestActionBusy, isFalse);
        expect(h.controller.guestMessageKey, 'guest.serviceUnavailable');

        h.server.down.clear();
        expect(await h.controller.restoreGuestPurchases(), isFalse);
        expect(h.server.count('guest'), opened + 1);
        expect(h.shop.reads.where((read) => read == 'sync'), hasLength(1));
        expect(h.server.count('guest-restore'), 0);
        expect(h.controller.canRestoreWithFreshGuestCredential, isTrue);
        expect(await h.controller.restoreWithFreshGuestCredential(), isTrue);
        expect(h.userId, 'guest-paid');
      },
    );
  }

  test(
    'a renewed session for another guest cannot continue the restore',
    () async {
      final h = await checkout();
      final old = h.store.session;
      h.server.guests[h.store.credential!] = 'another-guest';
      h.server.once['subscription'] = [unauthorized];
      expect(await h.controller.restoreGuestPurchases(), isFalse);
      expect(h.userId, 'guest-1');
      expect(h.store.session, same(old));
      expect(h.shop.reads, isEmpty);
      expect(h.server.count('guest-restore'), 0);
      expect(h.store.causes, isEmpty);
    },
  );

  test(
    'a service outage does not renew or reuse an earlier inventory',
    () async {
      final h = await checkout();
      await h.away();
      expect(h.controller.billing.holdsOnlyForeignReceipts, isTrue);
      final opened = h.server.count('guest');
      h.server.once['context'] = [refusal(503)];
      expect(await h.controller.restoreGuestPurchases(), isFalse);
      expect(h.server.count('guest'), opened);
      expect(h.controller.billing.holdsOnlyForeignReceipts, isFalse);
      expect(h.server.count('guest-restore'), 0);
      expect(h.userId, 'guest-1');
    },
  );

  for (final action in ['leave checkout', 'leave explicit restore', 'logout']) {
    test('$action during guest renewal', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final server = _HeldRenewal();
      final store = PurchaseStore()..deviceId = null;
      final shop = PurchaseShop()..sheetAnswer = 'cancelled';
      final tunnel = session.SessionTunnel();
      final app = VpnAppController(
        api: server,
        sessionStore: store,
        preferences: session.SessionPreferences(),
        tunnel: tunnel,
        billingGateway: shop,
      );
      addTearDown(() async {
        debugDefaultTargetPlatformOverride = null;
        if (!server.release.isCompleted) server.release.complete();
        app.dispose();
        await tunnel.close();
      });
      await app.initialize();
      await app.beginGuestPurchase(storePlan('monthly'));
      await pumpEventQueue();
      shop.owned = [paidReceipt];
      server.once['subscription'] = [unauthorized];
      final restoring = action == 'leave checkout'
          ? app.beginGuestPurchase(storePlan('monthly'))
          : app.restoreGuestPurchases();
      await server.started.future.timeout(const Duration(seconds: 2));
      expect(app.isGuestActionBusy, isTrue);
      expect(await app.restoreGuestPurchases(), isFalse);
      if (action == 'logout') {
        await app.signOut();
      } else {
        app.billing.cancelPurchasePreparation();
      }
      server.release.complete();
      final continued = action == 'leave explicit restore';
      expect(await restoring, isFalse);
      expect(server.count('guest-restore'), 0);
      if (continued) {
        expect(app.canRestoreWithFreshGuestCredential, isTrue);
        expect(await app.restoreWithFreshGuestCredential(), isTrue);
      }
      await pumpEventQueue();
      expect(server.count('guest-restore'), continued ? 1 : 0);
      expect(shop.launches, 1);
      expect(app.isGuestActionBusy, isFalse);
      if (action == 'logout') {
        expect(app.isSignedIn, isFalse);
        expect(store.session, isNull);
        expect(store.autoResume, isFalse);
      } else {
        expect(app.profile?.userId, continued ? 'guest-paid' : 'guest-1');
      }
    });
  }

  for (final (paywall, foreign) in [
    (false, true),
    (true, true),
    (true, false),
  ]) {
    testWidgets('restore renews an activated guest without switching accounts, '
        'paywall=$paywall, foreign receipt=$foreign', (tester) async {
      final h = PurchaseHarness.activatedGuest();
      addTearDown(h.dispose);
      await h.controller.initialize();
      await tester.pumpWidget(
        ui.interfaceApp(
          h.controller,
          home: () => Scaffold(
            body: SingleChildScrollView(
              child: SubscriptionCard(appController: h.controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(h.controller.canShowHome, isTrue);
      Future<void> tap(String key) async {
        final button = find.byKey(ValueKey(key));
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      if (paywall) await tap('subscription-open');
      final old = h.controller.token;
      h.server.once['subscription'] = [unauthorized];
      if (foreign) h.shop.owned = [paidReceipt];
      await tap(
        paywall ? 'subscription-selection-restore' : 'subscription-restore',
      );
      expect(h.controller.token, isNot(old));
      expect(h.userId, 'guest-1');
      expect(h.store.credential, oldCredential);
      expect(h.server.count('guest-restore'), 0);
      expect(h.shop.reads.where((read) => read == 'sync'), hasLength(1));
      expect(h.controller.billing.playCheckoutBlocked, foreign);
      if (!foreign) {
        expect(h.controller.billing.purchaseAllowed, isTrue);
        expect(h.controller.billing.plans, isNotEmpty);
        expect(
          find.byKey(const ValueKey('subscription-plan-monthly')),
          findsOne,
        );
        expect(
          find.byKey(const ValueKey('subscription-retry-plans')),
          findsNothing,
        );
      }
    }, variant: ui.iosOnly);
  }
}
