// Rejouer sur une copie de 0be5cd7. Les doubles sont ceux du client.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';

import 'support/audit5_comptes_harness.dart';
import 'support/audit6_achats_harness.dart';

const _past = PlayPurchase(
  productId: 'premium',
  purchaseToken: 'jws-51',
  storeKitTransactionId: '51',
  state: 'purchased',
  obfuscatedAccountId: storeOwner,
  acknowledged: false,
  unfinishedOnly: true,
);
const _delayed = BillingVerification(
  purchaseStatus: 'processing',
  subscription: noSubscription,
  retryAfter: Duration(seconds: 60),
);

// Le droit s'ouvre exclusivement à la vérification du reçu courant.
class _History extends AccountsServer {
  _History(this.delayed);
  final bool delayed;
  final tokens = <String>[];
  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) async {
    tokens.add(purchaseToken);
    if (purchaseToken == _past.purchaseToken) {
      return BillingVerification(
        purchaseStatus: delayed ? 'processing' : 'pending',
        subscription: subscription,
        retryAfter: delayed ? const Duration(seconds: 60) : null,
      );
    }
    return super.verifyPurchase(token: token, purchaseToken: purchaseToken);
  }
}

void main() {
  Future<void> start(PurchaseHarness h) async {
    addTearDown(h.dispose);
    await h.start();
  }

  for (final live in [false, true]) {
    test(
      'audit9 achat A demande parentale puis ancien reçu, live=$live',
      () async {
        final h = PurchaseHarness.registered();
        // Ce reçu est connu du client AVANT la demande d'achat, et non finalisé.
        h.shop.unfinished = [_past];
        h.server.once['verify'] = [refusal(503, 'app_store_unavailable')];
        await start(h);
        final b = h.controller.billing;
        expect(h.server.count('verify'), 1);
        await b.loadPlans();
        expect(b.purchaseAllowed, isTrue);
        h.shop.sheetAnswer = 'pending';
        await b.purchase(b.plans.first);
        await pumpEventQueue();
        expect(b.awaitingPaymentDecision, isTrue);
        expect(b.approvalAsked, isTrue);
        h.server.verification = const BillingVerification(
          purchaseStatus: 'verified',
          subscription: noSubscription,
        );
        if (live) {
          h.shop.emit(
            PlayBillingEvent(
              type: 'purchases',
              purchases: [storePurchase('51', acknowledged: false)],
            ),
          );
        } else {
          await h.away();
        }
        await pumpEventQueue();
        expect(h.server.count('verify'), 2);
        expect(b.subscription?.hasAccess, isFalse);
        final pending = b.awaitingPaymentDecision;
        final asked = b.approvalAsked;
        // Refus du serveur synthétique afin de compter les demandes envoyées.
        h.server.down['deletion'] = refusal(401, 'invalid_current_password');
        final error = await h.controller.requestAccountDeletion(
          h.controller.sessionIdentity!,
          password: 'bad-password',
        );
        expect(
          [pending, asked, h.server.count('deletion'), error?.messageKey],
          [true, true, 0, 'account.deletionPaymentPending'],
        );
      },
    );
  }

  for (final renew in [false, true]) {
    test(
      'audit9 achat B droit confirmé sans réponse directe, rotation=$renew',
      () async {
        final h = PurchaseHarness();
        await start(h);
        final b = h.controller.billing;
        await h.controller.beginGuestPurchase(storePlan('monthly'));
        await pumpEventQueue();
        expect(b.awaitingPaymentDecision, isTrue);
        final oldToken = h.store.session!.accessToken;
        h.shop.owned = [storePurchase('85')];
        h.shop.emit(
          PlayBillingEvent(
            type: 'purchases',
            purchases: [storePurchase('85', acknowledged: false)],
          ),
        );
        await pumpEventQueue();
        expect(b.subscription?.hasAccess, isTrue);
        expect(b.canRefreshSubscription, isTrue);
        expect(h.controller.profile?.canUseVpn, isFalse);
        if (renew) h.server.once['me'] = [unauthorized];
        await h.away();
        expect(h.userId, 'guest-1');
        expect(h.store.session!.accessToken != oldToken, renew);
        expect(b.awaitingPaymentDecision, isTrue);
        expect(h.server.subscription.hasAccess, isTrue);
        final reads = h.server.count('subscription');
        await b.refreshSubscription();
        await pumpEventQueue();
        h.server.allowVpn(true);
        await h.controller.refreshGuestAccount();
        await pumpEventQueue();
        expect(h.controller.profile?.canUseVpn, isTrue);
        expect(
          [
            b.canRefreshSubscription,
            h.server.count('subscription') - reads,
            b.subscription?.hasAccess,
            b.awaitingPaymentDecision,
            h.shop.launches,
            h.controller.canShowHome,
          ],
          [true, 1, true, true, 1, true],
        );
      },
    );

    test(
      'audit9 achat C délai de 60 s pendant la reprise, rotation=$renew',
      () async {
        final h = PurchaseHarness.activatedGuest();
        await start(h);
        final oldToken = h.store.session!.accessToken;
        h.shop.owned = [storePurchase('96', acknowledged: false)];
        h.server.verification = _delayed;
        final elapsed = Stopwatch()..start();
        await h.controller.billing.restorePurchases();
        await pumpEventQueue();
        expect(h.server.count('verify'), 1);
        if (renew) h.server.once['me'] = [unauthorized];
        await h.away();
        expect(h.userId, 'guest-1');
        expect(h.store.session!.accessToken != oldToken, renew);
        expect(elapsed.elapsed, lessThan(const Duration(seconds: 60)));
        expect(h.server.count('verify'), 1);
      },
    );
  }

  for (final stale in [false, true]) {
    testWidgets(
      'audit9 achat D retour sans droit après offre retirée, avis=$stale',
      (tester) async {
        final h = PurchaseHarness.registered();
        addTearDown(h.dispose);
        await h.controller.initialize();
        await tester.pump();
        final b = h.controller.billing;
        await b.loadPlans();
        expect(b.purchaseAllowed, isTrue);
        // L'achat effectué ailleurs devient visible entre choix et validation.
        h.server.subscription = subscriptionOf(
          'paypal',
          'active',
          hasAccess: true,
        );
        if (stale) {
          await b.purchase(b.plans.first);
          expect(b.messageKey, 'billing.active');
        } else {
          await b.refreshSubscription();
        }
        expect(b.subscription?.hasAccess, isTrue);
        expect(h.shop.launches, 0);
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('fr'),
            supportedLocales: AppLanguages.supportedLocales,
            localizationsDelegates: AppLocalizationDelegates.all,
            theme: FuzeVpnTheme.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: SubscriptionCard(appController: h.controller),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        h.server.subscription = noSubscription;
        await h.away(settle: () => tester.pump());
        await tester.pumpAndSettle();
        expect(b.subscription?.hasAccess, isFalse);
        expect(b.purchaseAllowed, isTrue);
        expect(find.byKey(const ValueKey('subscription-open')), findsOneWidget);
        expect(find.text('Votre accès Premium est actif'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  for (final outage in [false, true]) {
    test(
      'audit9 achat E inventaire antérieur et file illisible, panne=$outage',
      () async {
        final h = PurchaseHarness();
        await start(h);
        await h.leaveCheckout();
        await h.away();
        expect(h.controller.billing.holdsOnlyForeignReceipts, isTrue);
        expect(h.userId, 'guest-1');
        h.shop.unfinishedUnreadable = true;
        if (outage) h.server.once['context'] = [refusal(503)];
        await h.controller.restoreGuestPurchases();
        await pumpEventQueue();
        expect(
          [h.userId, h.server.count('guest-restore'), h.store.causes.length],
          ['guest-1', 0, 0],
        );
      },
    );
  }

  for (final delayed in [false, true]) {
    testWidgets(
      'audit9 achat F découverte au retour pendant traitement ancien, délai=$delayed',
      (tester) async {
        final server = _History(delayed);
        final shop = PurchaseShop()..unfinished = [_past];
        final account = BillingAccount(
          userId: 'owner',
          accessToken: 'test-token',
          scope: Object(),
        );
        final b = BillingController(
          gateway: shop,
          api: server,
          currentAccount: () => account,
        );
        try {
          await b.restorePurchases();
          expect(server.tokens, ['jws-51']);
          await b.loadPlans();
          expect(b.purchaseAllowed, isTrue);
          await b.purchase(b.plans.first);
          shop.answer('pending');
          await tester.pump();
          expect(b.approvalAsked, isTrue);
          b.onAppLifecycleLeft(hidden: true);
          b.onAppPaused();
          // Approbation disponible dans l'inventaire au retour. Aucune
          // notification spontanée ne l'a encore relayée au contrôleur.
          shop.owned = [storePurchase('91', acknowledged: false)];
          b.onAppLifecycleResumed();
          await b.onAppResumed();
          for (int i = 0; i < 6; i++) {
            await tester.pump(const Duration(seconds: 60));
          }
          expect(
            server.tokens.where((t) => t == 'jws-51').length,
            delayed ? 6 : 2,
          );
          expect(
            [
              server.tokens.where((t) => t == 'jws-91').length,
              b.subscription?.hasAccess,
              b.awaitingPaymentDecision,
            ],
            [1, true, false],
          );
        } finally {
          b.dispose();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
