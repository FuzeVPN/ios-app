import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'support/audit5_comptes_harness.dart';
import 'support/audit6_achats_harness.dart';

const _processing = BillingVerification(
  purchaseStatus: 'processing',
  subscription: noSubscription,
  retryAfter: Duration(seconds: 60),
);
const _queue = PlayPurchase(
  productId: 'premium',
  purchaseToken: 'jws-74',
  storeKitTransactionId: '74',
  state: 'purchased',
  obfuscatedAccountId: storeOwner,
  acknowledged: false,
  unfinishedOnly: true,
);
final _current = storePurchase('74', acknowledged: false);

class _Shop extends PurchaseShop {
  final finished = <String>[];
  @override
  Future<void> finishTransaction(String purchaseToken) async {
    finished.add(purchaseToken);
  }

  void update(PlayPurchase purchase) =>
      emit(PlayBillingEvent(type: 'purchases', purchases: [purchase]));
}

class _State {
  final shop = _Shop();
  final server = PurchaseServer();
  final account = BillingAccount(
    userId: 'owner',
    accessToken: 'synthetic',
    scope: Object(),
  );
  late final billing = BillingController(
    gateway: shop,
    api: server,
    currentAccount: () => account,
  );
  Future<void> resume() async {
    billing.onAppLifecycleLeft(hidden: true);
    billing.onAppPaused();
    billing.onAppLifecycleResumed();
    await billing.onAppResumed();
  }
}

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  for (final live in [true, false]) {
    testWidgets(
      'audit10 achat A approbation dans la file puis active, notification=$live',
      (tester) async {
        final s = _State();
        final b = s.billing;
        try {
          await b.loadPlans();
          await b.purchase(b.plans.first);
          s.shop.answer('pending');
          await tester.pump();
          expect(b.awaitingPaymentDecision, isTrue);
          // Une approbation arrive entre la lecture des droits et celle de la file.
          s.shop.unfinished = [_queue];
          s.server.verification = _processing;
          await s.resume();
          expect(s.server.count('verify'), 1);
          // La même transaction fait maintenant partie des droits courants.
          s.shop.owned = [_current];
          if (live) s.shop.update(_current);
          await tester.pump();
          await s.resume();
          await tester.pump(const Duration(seconds: 59));
          expect(s.server.count('verify'), 1);
          s.server.verification = null;
          await tester.pump(const Duration(seconds: 1));
          expect(s.server.count('verify'), 2);
          expect(b.subscription?.hasAccess, true);
          expect(s.shop.finished, [_current.purchaseToken]);
          expect(
            [
              b.approvalAsked,
              b.awaitingPaymentDecision,
              b.hasUnsettledPurchase,
            ],
            [false, false, false],
            reason: 'Avis publié ${b.messageKey}',
          );
        } finally {
          b.dispose();
        }
      },
      variant: ios,
    );
  }
  for (final delayed in [false, true]) {
    testWidgets(
      'audit10 achat B retrait confirmé et inventaires vides, traitement=$delayed',
      (tester) async {
        final s = _State();
        final b = s.billing;
        try {
          s.shop.owned = [_current];
          s.shop.unfinished = [_queue];
          s.server.verification = delayed
              ? _processing
              : const BillingVerification(
                  purchaseStatus: 'pending',
                  subscription: noSubscription,
                );
          await b.restorePurchases();
          expect(b.hasUnsettledPurchase, true);
          expect(s.server.count('verify'), 1);
          s.shop.owned = [];
          s.shop.unfinished = [];
          s.server.subscription = subscriptionOf('app_store', 'withdrawn');
          s.shop.answer('revoked');
          await tester.pump();
          expect(b.subscription?.status, 'withdrawn');
          await s.resume();
          expect(s.shop.reads, ['owned', 'owned']);
          final atResume = [
            b.hasUnsettledPurchase,
            b.purchaseAllowed,
            b.messageKey,
          ];
          s.server.verification = BillingVerification(
            purchaseStatus: 'verified',
            subscription: s.server.subscription,
          );
          await tester.pump(const Duration(seconds: 60));
          expect(
            [atResume, s.server.count('verify'), s.shop.finished],
            [
              [false, true, null],
              1,
              <String>[],
            ],
          );
        } finally {
          b.dispose();
        }
      },
      variant: ios,
    );
  }
  for (final restored in [false, true]) {
    testWidgets(
      'audit10 achat C refus définitif et échéance Web, restauration=$restored',
      (tester) async {
        final s = _State();
        final b = s.billing;
        try {
          s.server.subscription = subscriptionOf('paypal', 'past_due');
          s.server.purchaseAllowed = false;
          await b.loadPlans();
          s.server.down['verify'] = refusal(409, 'app_store_account_mismatch');
          s.shop.owned = [_current];
          s.shop.unfinished = [_queue];
          if (restored) {
            await b.restorePurchases();
          } else {
            s.shop.update(_current);
            await tester.pump();
          }
          expect(s.server.count('verify'), 1);
          expect(b.playCheckoutBlocked, true);
          expect(b.purchaseAllowed, false);
          // L'abonnement Web finit, le reçu Apple refusé reste bien présent.
          s.server.subscription = subscriptionOf('paypal', 'expired');
          s.server.purchaseAllowed = true;
          await b.refreshSubscription();
          expect(s.server.count('verify'), 1);
          expect(
            [
              b.playCheckoutBlocked,
              b.canManagePlaySubscription,
              b.storeAccountMismatch,
              b.purchaseAllowed,
            ],
            [true, false, true, false],
          );
        } finally {
          b.dispose();
        }
      },
      variant: ios,
    );
  }
  for (final resume in [true, false]) {
    test(
      'audit10 achat D expiration invitée à la vérification, retour=$resume',
      () async {
        final h = PurchaseHarness();
        addTearDown(h.dispose);
        await h.start();
        final b = h.controller.billing;
        await h.controller.beginGuestPurchase(storePlan('monthly'));
        await pumpEventQueue();
        expect(h.shop.launches, 1);
        expect(b.awaitingPaymentDecision, true);
        final expired = h.store.session!.accessToken;
        h.server.sessions.remove(expired);
        h.server.down.addAll({
          'subscription': unauthorized,
          'verify': unauthorized,
          'context': unauthorized,
        });
        void allowRenewed() {
          if (h.store.session != null &&
              h.store.session!.accessToken != expired) {
            h.server.down.clear();
          }
        }

        h.controller.addListener(allowRenewed);
        b.addListener(allowRenewed);
        h.server.verifiedCanUseVpn = true;
        h.shop.owned = [_current];
        h.shop.unfinished = [_queue];
        h.shop.answer('purchases', [_current]);
        await pumpEventQueue();
        if (resume) await h.away();
        for (int i = 0; i < 2 && b.subscription?.hasAccess != true; i++) {
          await h.controller.restoreGuestPurchases();
          await pumpEventQueue();
        }
        expect(h.userId, 'guest-1');
        expect(h.shop.launches, 1);
        expect(
          [
            h.store.session!.accessToken != expired,
            b.subscription?.hasAccess,
            h.controller.canShowHome,
          ],
          [true, true, true],
          reason: '${h.server.calls}, ${b.messageKey}',
        );
      },
    );
  }
}
