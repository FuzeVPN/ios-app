import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';

import 'session/support/session_harness.dart' as harness;
import 'support/audit5_comptes_harness.dart';
import 'support/audit6_achats_harness.dart';
import 'support/interface_harness.dart' as ui;

class _RestorationServer extends PurchaseServer {
  int denied = 0;
  @override
  Future<BillingSubscription> getSubscription(String token) async {
    if (!sessions.containsKey(token)) {
      denied++;
      throw unauthorized;
    }
    return super.getSubscription(token);
  }

  final oldMeEntered = Completer<void>();
  final oldMeRelease = Completer<void>();
  bool holdOldRead = false;
  int paidMe = 0;
  @override
  Future<UserProfile> me(String token) async {
    if (sessions[token]?.userId == 'guest-paid') paidMe++;
    if (holdOldRead && token == 'A') {
      holdOldRead = false;
      oldMeEntered.complete();
      await oldMeRelease.future;
    }
    return super.me(token);
  }
}

void main() {
  void simulateIos() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final restart in [false, true]) {
    for (final blocked in [false, true]) {
      test(
        'audit10 restauration A relance=$restart attente côté service=$blocked',
        () async {
          final h = PurchaseHarness();
          await h.start();
          if (blocked) {
            await h.controller.beginGuestPurchase(storePlan('monthly'));
            await pumpEventQueue();
            h.server.verification = const BillingVerification(
              purchaseStatus: 'pending',
              subscription: noSubscription,
            );
            h.server.purchaseAllowed = false;
            h.shop.answer('purchases', [
              storePurchase('25', acknowledged: false),
            ]);
            await pumpEventQueue();
            expect(h.server.count('verify'), 1);
            expect(h.controller.billing.hasUnsettledPurchase, true);
          } else {
            await h.leaveCheckout();
          }
          final original = h.store.credential;
          expect(h.server.subscription.status, 'inactive');
          expect(h.userId, 'guest-1');
          expect(h.controller.canShowHome, false);
          final VpnAppController c;
          if (!restart) {
            addTearDown(h.dispose);
            h.shop.owned = [paidReceipt];
            c = h.controller;
          } else {
            h.dispose();

            // Même stockage. Après changement de compte de boutique, seule la
            // transaction de B est visible. L'API du premier invité est inchangée.
            final tunnel = harness.SessionTunnel();
            final shop = PurchaseShop()..owned = [paidReceipt];
            c = VpnAppController(
              api: h.server,
              sessionStore: h.store,
              tunnel: tunnel,
              preferences: harness.SessionPreferences(),
              billingGateway: shop,
              billingApi: h.server,
            );
            addTearDown(() async {
              c.dispose();
              await tunnel.close();
            });
            await c.initialize();
            await pumpEventQueue();
          }
          expect(c.profile?.userId, 'guest-1');
          expect(c.canShowHome, false);
          final contexts = h.server.count('context');
          await c.restoreGuestPurchases();
          await pumpEventQueue();
          expect(h.server.count('context'), greaterThan(contexts));
          expect(c.profile?.userId, 'guest-1');
          expect(c.canManageUnlinkedGuestReceipt, isFalse);
          expect(h.server.count('guest-restore'), 0);
          expect(await c.restoreWithFreshGuestCredential(), !blocked);
          expect([
            c.profile?.userId,
            h.store.credential == original,
            h.server.count('guest-restore'),
            h.store.causes.length,
          ], blocked ? ['guest-1', true, 0, 0] : ['guest-paid', false, 1, 1]);
        },
      );
    }
  }
  for (final resume in [false, true]) {
    test(
      'audit10 restauration B refus du jeton avant restauration, retour intermédiaire=$resume',
      () async {
        simulateIos();
        final server = _RestorationServer();
        final store = PurchaseStore()..deviceId = null;
        final shop = PurchaseShop()..sheetAnswer = 'cancelled';
        final tunnel = harness.SessionTunnel();
        final c = VpnAppController(
          api: server,
          sessionStore: store,
          tunnel: tunnel,
          preferences: harness.SessionPreferences(),
          billingGateway: shop,
          billingApi: server,
        );
        addTearDown(() async {
          c.dispose();
          await tunnel.close();
        });
        await c.initialize();
        await c.beginGuestPurchase(storePlan('monthly'));
        await pumpEventQueue();
        shop.owned = [paidReceipt];
        expect(c.profile?.userId, 'guest-1');
        final old = c.token;
        final initial = server.count('guest');
        server.sessions.remove(old);
        if (resume) {
          c.billing.onAppLifecycleLeft(hidden: true);
          c.onAppPaused();
          c.billing.onAppLifecycleResumed();
          await c.onAppResumed();
          await pumpEventQueue();
        }
        await c.restoreGuestPurchases();
        await pumpEventQueue();
        expect(c.profile?.userId, 'guest-1');
        expect(server.count('guest-restore'), 0);
        expect(c.canRestoreWithFreshGuestCredential, isTrue);
        expect(await c.restoreWithFreshGuestCredential(), isTrue);
        await pumpEventQueue();
        expect(
          [
            c.profile?.userId,
            server.count('guest') - initial,
            server.count('guest-restore'),
            c.canShowHome,
          ],
          ['guest-paid', 1, 1, true],
          reason:
              'Avis ${c.guestMessageKey} et appels ${server.calls}, GET abonnement refusés=${server.denied}',
        );
      },
    );
  }
  for (final held in [false, true]) {
    test(
      'audit10 restauration C actualisation du profil B après déconnexion, ancien GET retenu=$held',
      () async {
        simulateIos();
        final server = _RestorationServer()
          ..sessions['A'] = harness.accountB
          ..paidGuestCanUseVpn = false;
        final store = PurchaseStore()
          ..deviceId = null
          ..session = harness.session('A');
        final tunnel = harness.SessionTunnel();
        final shop = PurchaseShop();
        final c = VpnAppController(
          api: server,
          sessionStore: store,
          tunnel: tunnel,
          preferences: harness.SessionPreferences(),
          billingGateway: shop,
          billingApi: server,
        );
        addTearDown(() async {
          if (!server.oldMeRelease.isCompleted) server.oldMeRelease.complete();
          c.dispose();
          await tunnel.close();
        });
        await c.initialize();
        await pumpEventQueue();
        expect(c.isSignedIn, true);
        server.holdOldRead = true;
        final old = c.refreshGuestAccount();
        await server.oldMeEntered.future;
        if (!held) {
          server.oldMeRelease.complete();
          await old;
        }
        await c.signOut();
        expect(c.isSignedIn, false);
        shop.owned = [paidReceipt];
        await c.restoreGuestPurchases();
        await pumpEventQueue();
        expect(c.profile?.userId, 'guest-paid');
        expect(c.billing.subscription?.hasAccess, true);
        expect(c.canShowHome, false);
        server.allowVpn(true);
        final previous = server.paidMe;
        final refresh = c.refreshGuestAccount();
        await pumpEventQueue();
        final before = (c.canShowHome, server.paidMe > previous);
        if (held) server.oldMeRelease.complete();
        await old;
        await refresh;
        await pumpEventQueue();
        expect(c.canShowHome, true);
        expect(before, (true, true));
      },
    );
  }

  for (final priorRestore in [false, true]) {
    testWidgets(
      'audit10 restauration D demande de connexion après admission du titulaire, restauration préalable=$priorRestore',
      (t) async {
        final h = PurchaseHarness();
        addTearDown(h.dispose);
        await h.controller.initialize();
        await t.pump();
        h.shop.owned = [storePurchase('37', acknowledged: false)];
        if (priorRestore) {
          h.server.down['guest-restore'] = refusal(
            409,
            'account_login_required',
          );
          await h.controller.restoreGuestPurchases();
          expect(h.controller.guestMessageKey, 'guest.loginRequired');
        }
        h.server.verification = const BillingVerification(
          purchaseStatus: 'pending',
          subscription: noSubscription,
        );
        h.server.purchaseAllowed = false;
        expect(
          await h.controller.signIn(
            email: 'a@example.test',
            password: 'fixture',
          ),
          isTrue,
        );
        await t.pump();
        expect(h.controller.isSignedIn, true);
        expect(h.controller.canShowHome, true);
        expect(h.server.count('verify'), 1);
        expect(h.controller.billing.hasUnsettledPurchase, true);
        await t.pumpWidget(
          ui.interfaceApp(
            h.controller,
            home: () => Scaffold(
              body: SingleChildScrollView(
                child: SubscriptionCard(appController: h.controller),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final open = find.byKey(const ValueKey('subscription-open'));
        await t.ensureVisible(open);
        await t.pumpAndSettle();
        await t.tap(open);
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('subscription-paywall-page')),
          findsOneWidget,
        );
        expect(
          [
            h.controller.guestMessageKey,
            find
                .byKey(const ValueKey('subscription-sign-in'))
                .evaluate()
                .length,
          ],
          [null, 0],
        );
      },
      variant: ui.iosOnly,
    );
  }
}
