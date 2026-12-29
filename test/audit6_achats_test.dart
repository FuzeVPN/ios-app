// Purchases: a subscription paid on another device is found again, a failed
// synchronisation or a missing network is told for what it is, and no payment
// sheet opens once its page is left or while another payment is due.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/core/stealth.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/widgets/account_deletion_dialog.dart';
import 'package:fuzevpn_ios/widgets/notice_card.dart';

import 'support/audit5_comptes_harness.dart';
import 'support/audit6_achats_harness.dart';

const _unlinked = BillingController.playExistingReceiptMessageKey;
const _onHold = BillingController.playPaymentIssueMessageKey;

Finder _key(String key) => find.byKey(ValueKey<String>(key));

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  Future<PurchaseHarness> started(PurchaseHarness h) async {
    addTearDown(h.dispose);
    await h.start();
    return h;
  }

  for (final temporaryFirst in [false, true]) {
    test(
      'audit7 restore after final refusal, prior503=$temporaryFirst',
      () async {
        final h = await started(PurchaseHarness());
        await h.leaveCheckout();
        h.shop.unfinished = [
          const PlayPurchase(
            productId: 'premium',
            purchaseToken: 'jws-old',
            storeKitTransactionId: '5',
            state: 'purchased',
            obfuscatedAccountId: storeOwner,
            acknowledged: false,
            unfinishedOnly: true,
          ),
        ];
        if (temporaryFirst) {
          h.server.down['verify'] = refusal(503, 'app_store_unavailable');
          expect(await h.controller.restoreGuestPurchases(), isFalse);
          await pumpEventQueue();
          expect(h.userId, 'guest-1');
          expect(h.server.count('guest-restore'), 0);
        }
        h.server.down['verify'] = refusal(409, 'app_store_account_mismatch');
        await h.controller.restoreGuestPurchases();
        await pumpEventQueue();
        expect(h.userId, 'guest-1');
        expect(h.controller.canRestoreWithFreshGuestCredential, isTrue);
        h.server.down.clear();
        await h.controller.restoreWithFreshGuestCredential();
        await pumpEventQueue();
        expect(
          [h.userId, h.server.count('guest-restore') > 0],
          ['guest-paid', true],
        );
      },
    );
  }

  test('a guest can switch after a partial queue becomes complete', () async {
    final h = await started(PurchaseHarness());
    await h.leaveCheckout();
    h.shop.unfinished = [
      const PlayPurchase(
        productId: 'premium',
        purchaseToken: 'jws-earlier',
        storeKitTransactionId: '49',
        state: 'purchased',
        obfuscatedAccountId: storeOwner,
        acknowledged: false,
        unfinishedOnly: true,
      ),
    ];
    h.server.down['verify'] = refusal(503, 'app_store_unavailable');
    await h.away();
    expect(h.server.count('verify'), 2);
    h.shop.unfinished.clear();
    h.shop.unfinishedIncomplete = true;
    await h.controller.restoreGuestPurchases();
    await pumpEventQueue();
    expect(h.userId, 'guest-1');
    expect(h.server.count('guest-restore'), 0);
    expect(h.store.causes, isEmpty);
    h.shop.unfinishedIncomplete = false;
    h.server.down.clear();
    await h.controller.restoreGuestPurchases();
    await pumpEventQueue();
    expect(h.controller.canRestoreWithFreshGuestCredential, isTrue);
    await h.controller.restoreWithFreshGuestCredential();
    await pumpEventQueue();
    expect(h.userId, 'guest-paid');
    expect(h.server.count('guest-restore'), 1);
    expect(h.store.causes, hasLength(1));
  });

  test('audit7 renewing the same guest keeps its pending approval', () async {
    final h = await started(PurchaseHarness());
    h.shop.sheetAnswer = 'pending';
    await h.controller.beginGuestPurchase(storePlan('monthly'));
    await pumpEventQueue();
    final billing = h.controller.billing;
    final token = h.store.session!.accessToken;
    expect(billing.hasUnsettledPurchase, isTrue);
    expect(billing.approvalAsked, isTrue);
    h.server.once['me'] = [unauthorized];
    await h.away();
    expect(h.userId, 'guest-1');
    expect(h.store.session!.accessToken, isNot(token));
    final pending = billing.hasUnsettledPurchase;
    final asked = billing.approvalAsked;
    h.shop.owned = [paidReceipt];
    await h.controller.restoreGuestPurchases();
    await pumpEventQueue();
    await h.controller.restoreGuestPurchases();
    await pumpEventQueue();
    expect(
      [pending, asked, h.userId, h.server.count('guest-restore')],
      [true, true, 'guest-1', 0],
    );
  });

  test('audit7 B1 guest renewal between sheet and Ask to Buy', () async {
    final h = await started(PurchaseHarness());
    await h.controller.beginGuestPurchase(storePlan('monthly'));
    await pumpEventQueue();
    final billing = h.controller.billing;
    final token = h.store.session!.accessToken;
    expect(billing.awaitingPaymentDecision, isTrue);
    h.server.once['me'] = [unauthorized];
    await h.away();
    expect(h.userId, 'guest-1');
    expect(h.store.session!.accessToken, isNot(token));
    h.shop.answer('pending');
    await pumpEventQueue();
    expect(billing.hasUnsettledPurchase, isTrue);
    expect(billing.approvalAsked, isTrue);
    expect(billing.awaitingPaymentDecision, isTrue);
    h.shop.owned = [paidReceipt];
    await h.controller.restoreGuestPurchases();
    await pumpEventQueue();
    expect(h.userId, 'guest-1');
    expect(h.server.count('guest-restore'), 0);
  });

  test('audit7 B2 unrelated same-owner update during checkout', () async {
    final h = await started(PurchaseHarness.registered());
    final billing = h.controller.billing;
    await billing.loadPlans();
    await billing.purchase(billing.plans.first);
    expect(billing.awaitingPaymentDecision, isTrue);
    h.shop.emit(
      PlayBillingEvent(
        type: 'purchases',
        purchases: [storePurchase('101', acknowledged: false)],
      ),
    );
    await pumpEventQueue();
    expect(h.server.count('verify'), 1);
    expect(billing.awaitingPaymentDecision, isTrue);
    h.shop.answer('pending');
    await pumpEventQueue();
    expect(billing.awaitingPaymentDecision, isTrue);
    expect(billing.approvalAsked, isTrue);
    final error = await h.controller.requestAccountDeletion(
      h.controller.sessionIdentity!,
      password: 'password',
    );
    expect(h.server.count('deletion'), 0);
    expect(error?.messageKey, 'account.deletionPaymentPending');
  });

  test('a refused deletion cancels the old preparation but permits a new '
      'checkout', () async {
    final h = await started(PurchaseHarness.registered());
    final billing = h.controller.billing;
    await billing.loadPlans();
    final plan = billing.plans.first;
    final invalidations = h.shop.invalidations;
    final before = billing.purchase(plan);
    final hold = h.server.deletionGate = Completer<void>();
    h.server.down['deletion'] = refusal(401, 'invalid_current_password');
    final deletion = h.controller.requestAccountDeletion(
      h.controller.sessionIdentity!,
      password: 'bad-password',
    );
    await before;
    expect(h.shop.invalidations, greaterThan(invalidations));
    expect(billing.deletingAccount, isTrue);
    expect(billing.purchaseAllowed, isFalse);
    await billing.purchase(plan);
    expect(h.shop.launches, 0);
    hold.complete();
    expect((await deletion)?.messageKey, 'account.deletionWrongPassword');
    expect(billing.deletingAccount, isFalse);
    expect(billing.purchaseAllowed, isTrue);
    h.shop.sheetAnswer = 'cancelled';
    await billing.purchase(plan);
    await pumpEventQueue();
    expect(h.shop.launches, 1);
    expect(billing.isBusy, isFalse);
  });

  test('changing accounts drops the previous approval', () async {
    final h = await started(PurchaseHarness.registered());
    final billing = h.controller.billing;
    await billing.loadPlans();
    h.shop.sheetAnswer = 'pending';
    await billing.purchase(billing.plans.first);
    await pumpEventQueue();
    expect(billing.approvalAsked, isTrue);
    await h.controller.signOut();
    await pumpEventQueue();
    expect(billing.approvalAsked, isFalse);
    expect(billing.awaitingPaymentDecision, isFalse);
  });

  group('a checkout left on this iPhone', () {
    Future<PurchaseHarness> left() async {
      final h = await started(PurchaseHarness());
      await h.leaveCheckout();
      return h;
    }

    /// The guest of this iPhone, and its credential, are still the ones in use.
    void expectKept(PurchaseHarness h) {
      expect(h.userId, 'guest-1');
      expect(h.store.causes, isEmpty);
      expect(h.server.guests[h.store.credential], 'guest-1');
      expect(h.controller.isGuestActionBusy, isFalse);
    }

    Future<void> offerSwitch(PurchaseHarness h) async {
      expect(await h.controller.restoreGuestPurchases(), isFalse);
      expectKept(h);
      expect(
        h.controller.guestMessageKey,
        BillingController.appleAccountMismatchMessageKey,
      );
      expect(h.controller.canManageUnlinkedGuestReceipt, isFalse);
      expect(h.controller.canRestoreWithFreshGuestCredential, isTrue);
      expect(h.server.count('guest-restore'), 0);
    }

    test('does not hide the subscription paid on another', () async {
      final h = await left();
      await offerSwitch(h);
      expect(await h.controller.restoreWithFreshGuestCredential(), isTrue);
      await pumpEventQueue();
      expect(h.userId, 'guest-paid');
      expect(h.controller.canShowHome, isTrue);
      expect(h.controller.guestMessageKey, 'billing.restored');
      expect(h.controller.sessionTermination, isNull);
      expect(h.store.causes, [SessionEndCause.abandoned]);
      expect(h.server.guests[h.store.credential], 'guest-paid');
      expect(h.store.pendingCredential, isNull);
      expect(h.store.autoResume, isTrue);
      expect(h.controller.isGuestActionBusy, isFalse);
    });

    test('finds it again from Continue, without a payment', () async {
      final h = await left();
      final launches = h.shop.launches;
      await h.controller.beginGuestPurchase(storePlan('monthly'));
      await pumpEventQueue();
      expectKept(h);
      expect(h.controller.canRestoreWithFreshGuestCredential, isTrue);
      expect(await h.controller.restoreWithFreshGuestCredential(), isTrue);
      expect(h.userId, 'guest-paid');
      expect(h.shop.launches, launches);
      expect(h.controller.billing.subscription?.hasAccess, isTrue);
    });

    test('keeps its guest while the server refuses the receipt', () async {
      final h = await left();
      await offerSwitch(h);
      h.server.down['guest-restore'] = refusal(409, 'account_login_required');
      expect(await h.controller.restoreWithFreshGuestCredential(), isFalse);
      expect(h.userId, 'guest-1');
      expect(h.store.causes, isEmpty);
      expect(h.controller.guestMessageKey, 'guest.loginRequired');

      // The owner of the receipt was deleted: only the store manages it.
      h.server.down['guest-restore'] = refusal(
        409,
        'app_store_account_mismatch',
      );
      expect(await h.controller.restoreWithFreshGuestCredential(), isFalse);
      expect(h.userId, 'guest-1');
      expect(h.controller.guestMessageKey, _unlinked);
      expect(h.controller.canManageUnlinkedGuestReceipt, isTrue);
      await h.controller.openUnlinkedGuestReceiptManagement();
      expect(h.shop.managementOpened, 1);
    });

    test('a removed foreign receipt retires the guest warning only after '
        'a successful read', () async {
      final h = await left();
      await offerSwitch(h);
      h.server.down['guest-restore'] = refusal(
        409,
        'app_store_account_mismatch',
      );
      expect(await h.controller.restoreWithFreshGuestCredential(), isFalse);
      expect(h.controller.guestMessageKey, _unlinked);
      h.shop.owned = [];
      h.shop.readFailure = const PlayBillingException('network');
      await h.away();
      expect(h.controller.guestMessageKey, _unlinked);
      h.shop.readFailure = null;
      await h.away();
      expect(h.controller.billing.purchaseAllowed, isTrue);
      expect(h.controller.guestMessageKey, isNull);
      expect(h.controller.billing.messageKey, isNull);
    });

    final guards = <String, void Function(PurchaseHarness)>{
      'a running tunnel': (h) =>
          h.controller.tunnelState = const VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.wireGuard,
          ),
      'an unconfirmed stop': (h) =>
          h.controller.tunnelState = const VpnRuntimeState(
            phase: VpnRuntimePhase.error,
            protocol: VpnProtocol.wireGuard,
          ),
      'a connection in progress': (h) => h.controller.isConnecting = true,
      'a right to the VPN': (h) =>
          h.controller.profile = guestProfile('guest-1', canUseVpn: true),
      'a subscription on hold': (h) =>
          h.server.subscription = subscriptionOf('app_store', 'past_due'),
      'an unreadable queue of transactions': (h) =>
          h.shop.unfinishedUnreadable = true,
      'a paid transaction the server has not verified': (h) {
        h.shop.unfinished = [
          const PlayPurchase(
            productId: 'premium',
            purchaseToken: 'jws-old',
            storeKitTransactionId: '5',
            state: 'purchased',
            obfuscatedAccountId: storeOwner,
            acknowledged: false,
            unfinishedOnly: true,
          ),
        ];
        h.server.down['verify'] = refusal(503, 'app_store_unavailable');
      },
    };
    for (final MapEntry(key: reason, value: arrange) in guards.entries) {
      test('is not given up with $reason', () async {
        final h = await left();
        arrange(h);
        await h.controller.restoreGuestPurchases();
        await h.controller.restoreWithFreshGuestCredential();
        await pumpEventQueue();
        expect(h.server.count('guest-restore'), 0);
        expectKept(h);
      });
    }

    test('is not given up while a parent must approve its payment', () async {
      final h = await started(PurchaseHarness());
      h.shop.sheetAnswer = 'pending';
      await h.controller.beginGuestPurchase(storePlan('monthly'));
      await pumpEventQueue();
      expect(h.controller.billing.hasUnsettledPurchase, isTrue);
      h.shop.owned = [paidReceipt];
      await h.controller.beginGuestPurchase(storePlan('monthly'));
      await pumpEventQueue();
      expect(h.server.count('guest-restore'), 0);
      expectKept(h);
      // An explicit restore dismisses the indication, not the payment that
      // the parent may still approve.
      for (var i = 0; i < 2; i++) {
        await h.controller.restoreGuestPurchases();
        await pumpEventQueue();
        expect(h.server.count('guest-restore'), 0);
        expectKept(h);
      }
    });

    for (final verified in [true, false]) {
      test('is not given up for a payment confirmed meanwhile '
          '(verified=$verified)', () async {
        final h = await left();
        await offerSwitch(h);
        final gate = h.server.restoreGate = Completer<void>();
        final restoring = h.controller.restoreWithFreshGuestCredential();
        while (h.server.count('guest-restore') < 1) {
          await pumpEventQueue();
        }
        if (!verified) {
          h.server.down['verify'] = refusal(503, 'app_store_unavailable');
        }
        h.shop.answer('purchases', [storePurchase('8', acknowledged: false)]);
        await pumpEventQueue();
        gate.complete();
        expect(await restoring, isFalse);
        await pumpEventQueue();
        expect(h.userId, 'guest-1');
        expect(h.store.causes, isEmpty);
        expect(h.server.guests[h.store.credential], 'guest-1');
        // The credential the server has accepted waits for the next time.
        expect(h.server.guests[h.store.pendingCredential], 'guest-paid');
      });
    }

    test('finishes the restoration later when native code does not confirm '
        'its end', () async {
      final h = await left();
      await offerSwitch(h);
      h.store.endUnconfirmed = true;
      expect(await h.controller.restoreWithFreshGuestCredential(), isFalse);
      expect(h.controller.sessionTermination, isNotNull);
      expect(h.controller.guestMessageKey, 'guest.restoreError');
      final pending = h.store.pendingCredential;
      expect(h.server.guests[pending], 'guest-paid');

      h.store.endUnconfirmed = false;
      await h.controller.retrySessionTermination();
      await pumpEventQueue();
      expect(h.controller.sessionTermination, isNull);
      expect(await h.controller.restoreGuestPurchases(), isTrue);
      expect(h.userId, 'guest-paid');
      expect(h.store.credential, pending);
    });

    test('does not sign in the other guest after a logout', () async {
      final h = await left();
      await offerSwitch(h);
      final gate = h.store.endGate = Completer<void>();
      final restoring = h.controller.restoreWithFreshGuestCredential();
      while (h.controller.sessionTermination == null) {
        await pumpEventQueue();
      }
      final logout = h.controller.signOut();
      await pumpEventQueue();
      gate.complete();
      expect(await restoring, isFalse);
      await logout;
      await pumpEventQueue();
      expect(h.controller.isSignedIn, isFalse);
      expect(h.store.session, isNull);
      expect(h.store.autoResume, isFalse);
      expect(h.controller.isGuestActionBusy, isFalse);
    });

    test('leaves an activated guest with its own account', () async {
      final h = await started(PurchaseHarness.activatedGuest());
      expect(h.controller.canShowHome, isTrue);
      h.shop.owned = [paidReceipt];
      await h.controller.restoreGuestPurchases();
      await pumpEventQueue();
      expect(h.server.count('guest-restore'), 0);
      expectKept(h);
      expect(
        h.controller.guestMessageKey,
        BillingController.appleAccountMismatchMessageKey,
      );
      expect(h.controller.canManageUnlinkedGuestReceipt, isFalse);
    });
  });

  group('a failed synchronisation', () {
    for (final code in ['unavailable', 'cancelled', 'network']) {
      test('($code) does not hide the receipt already on the iPhone', () async {
        final guest = await started(PurchaseHarness());
        guest.shop
          ..syncFailure = code
          ..owned = [paidReceipt];
        expect(await guest.controller.restoreGuestPurchases(), isTrue);
        expect(guest.shop.reads, ['sync', 'owned']);
        expect(guest.userId, 'guest-paid');
        expect(guest.controller.guestMessageKey, 'billing.restored');

        final account = await started(PurchaseHarness.registered());
        account.shop
          ..syncFailure = code
          ..owned = [storePurchase('1')]
          ..reads.clear();
        final billing = account.controller.billing;
        await billing.restorePurchases(userInitiated: true);
        expect(account.shop.reads, ['sync', 'owned']);
        expect(billing.subscription?.hasAccess, isTrue);
        expect(billing.messageKey, 'billing.restored');
        // Again with an access already active.
        await billing.restorePurchases(userInitiated: true);
        expect(billing.messageKey, 'billing.restored');
      });
    }

    test('does not dismiss an approval still awaited', () async {
      final h = await started(PurchaseHarness.registered());
      final billing = h.controller.billing;
      await billing.loadPlans();
      h.shop.sheetAnswer = 'pending';
      await billing.purchase(billing.plans.first);
      await pumpEventQueue();
      expect(billing.hasUnsettledPurchase, isTrue);
      h.shop
        ..syncFailure = 'unavailable'
        ..owned = [paidReceipt];
      await billing.restorePurchases(userInitiated: true);
      expect(billing.hasUnsettledPurchase, isTrue);
      h.shop.syncFailure = null;
      await billing.restorePurchases(userInitiated: true);
      expect(billing.hasUnsettledPurchase, isFalse);
    });

    for (final (code, message) in [
      ('unavailable', 'billing.restoreError'),
      ('network', 'billing.restoreError'),
      ('cancelled', null),
    ]) {
      test('($code) is told when the iPhone holds no receipt', () async {
        final h = await started(PurchaseHarness.registered());
        h.shop.syncFailure = code;
        await h.controller.billing.restorePurchases(userInitiated: true);
        expect(h.controller.billing.messageKey, message);
        expect(h.controller.billing.isBusy, isFalse);
      });
    }

    for (final (code, network, message) in [
      ('network', NetworkReachability.offline, 'guest.networkOffline'),
      ('network', NetworkReachability.captive, 'guest.captivePortal'),
      ('network', NetworkReachability.unknown, 'guest.networkOffline'),
      ('network', NetworkReachability.online, 'billing.restoreError'),
      ('unavailable', NetworkReachability.offline, 'guest.networkOffline'),
      ('unavailable', NetworkReachability.online, 'guest.restoreError'),
      ('unavailable', NetworkReachability.unknown, 'guest.restoreError'),
      ('cancelled', NetworkReachability.offline, 'guest.networkOffline'),
      ('cancelled', NetworkReachability.online, null),
    ]) {
      test('($code, ${network.name}) blames the network only when it is '
          'missing', () async {
        final h = await started(PurchaseHarness());
        h.shop.syncFailure = code;
        h.reachability = network;
        expect(await h.controller.restoreGuestPurchases(), isFalse);
        expect(h.controller.guestMessageKey, message);
        expect(h.controller.isGuestActionBusy, isFalse);
      });
    }
  });

  group('the catalogue', () {
    test('of a missing network does not blame the iPhone', () async {
      final h = await started(PurchaseHarness());
      final billing = h.controller.billing;
      h.shop.catalogueFailure = 'network';
      await billing.loadPlans();
      expect(billing.messageKey, 'billing.catalogError');
      h.shop.catalogueFailure = 'unavailable';
      await billing.loadPlans();
      expect(billing.messageKey, 'billing.storeUnavailable');
    });

    test('that fails after the guest is created says why, until it loads '
        'again', () async {
      final h = await started(PurchaseHarness());
      h.shop.catalogueFailure = 'network';
      await h.controller.beginGuestPurchase(storePlan('monthly'));
      expect(h.controller.guestMessageKey, 'billing.catalogError');
      h.shop.catalogueFailure = null;
      await h.controller.billing.loadPlans();
      expect(h.controller.guestMessageKey, isNull);
    });

    test('with another price says that the offer changed', () async {
      final h = await started(PurchaseHarness());
      h.shop.plans = [storePlan('monthly'), storePlan('yearly')];
      await h.controller.beginGuestPurchase(storePlan('monthly', trial: true));
      expect(h.controller.guestMessageKey, 'billing.offerChanged');
      expect(h.shop.launches, 0);
    });
  });

  for (final status in [404, 429, 503]) {
    test('an active subscriber is not told that the purchase context failed '
        '($status)', () async {
      final h = await started(
        PurchaseHarness.registered(
          subscription: subscriptionOf('paypal', 'active', hasAccess: true),
        ),
      );
      final billing = h.controller.billing;
      final failed = status == 404
          ? 'billing.comingSoon'
          : 'guest.serviceUnavailable';
      h.server.down['context'] = refusal(status);
      await billing.refreshSubscriptionIfStale();
      expect(billing.messageKey, isNull);
      await billing.refreshSubscription();
      expect(billing.messageKey, isNull);
      await billing.loadPlans();
      expect(billing.messageKey, isNull);
      // A restore needs that context: its failure is told.
      await billing.restorePurchases(userInitiated: true);
      expect(billing.messageKey, failed);

      // So is a subscription that could not be read, or one without access.
      h.server.down['subscription'] = refusal(503);
      await billing.refreshSubscription();
      expect(billing.messageKey, 'guest.serviceUnavailable');
      h.server.down.remove('subscription');
      h.server.subscription = noSubscription;
      await billing.refreshSubscription();
      expect(billing.messageKey, failed);
    });
  }

  group('a payment due elsewhere', () {
    for (final provider in ['sumup', 'paypal', 'google_play']) {
      test('($provider) opens no payment sheet here', () async {
        final h = await started(
          PurchaseHarness.registered(
            subscription: subscriptionOf(provider, 'past_due'),
          ),
        );
        final billing = h.controller.billing;
        await billing.loadPlans();
        expect(billing.purchaseAllowed, isFalse);
        expect(billing.purchaseBlockedMessageKey, 'billing.otherPaymentDue');
        await billing.purchase(billing.plans.first);
        expect(h.shop.launches, 0);
        expect(billing.messageKey, 'billing.otherPaymentDue');

        // Settled or closed by its provider: a purchase is offered again.
        h.server.subscription = subscriptionOf(provider, 'expired');
        await billing.loadPlans();
        expect(billing.purchaseBlockedMessageKey, isNull);
        await billing.purchase(billing.plans.first);
        expect(h.shop.launches, 1);
      });
    }

    test('stays the App Store subject for its own subscription', () async {
      final h = await started(
        PurchaseHarness.registered(
          subscription: subscriptionOf('app_store', 'past_due'),
        ),
      );
      final billing = h.controller.billing;
      // Before any read of the receipts, the server's word is the only one.
      h.shop.readFailure = const PlayBillingException('unavailable');
      expect(billing.otherPaymentDue, isFalse);
      expect(billing.purchaseBlockedMessageKey, isNull);
    });
  });

  test('a payment settled in the App Store retires its message', () async {
    final h = await started(PurchaseHarness());
    h.server
      ..paidSubscription = BillingSubscription(
        status: 'past_due',
        hasAccess: false,
        provider: 'app_store',
        expiresAt: DateTime.utc(2026, 12, 20),
      )
      ..paidGuestCanUseVpn = false;
    h.shop.owned = [
      const PlayPurchase(
        productId: 'premium',
        purchaseToken: 'jws-paid',
        storeKitTransactionId: '77',
        state: 'purchased',
        obfuscatedAccountId: paidOwner,
        acknowledged: true,
        suspended: true,
      ),
    ];
    await h.controller.restoreGuestPurchases();
    await pumpEventQueue();
    expect(h.controller.guestMessageKey, _onHold);

    h.server
      ..subscription = activeSubscription
      ..sessions.updateAll(
        (_, account) => guestProfile(account.userId, canUseVpn: true),
      );
    h.shop.owned = [paidReceipt];
    await h.away();
    expect(h.controller.billing.subscription?.hasAccess, isTrue);
    expect(h.controller.guestMessageKey, isNull);
  });

  test('a receipt without a token can recover an existing guest', () async {
    final h = await started(PurchaseHarness());
    h.shop.owned = [
      const PlayPurchase(
        productId: 'premium',
        purchaseToken: 'jws-code',
        storeKitTransactionId: '78',
        state: 'purchased',
        obfuscatedAccountId: null,
        acknowledged: true,
      ),
    ];
    await h.controller.restoreGuestPurchases();
    await pumpEventQueue();
    expect(h.server.count('guest-restore'), 1);
    expect(h.server.count('verify'), 1);
    expect(h.controller.guestMessageKey, 'billing.restored');
    await h.controller.billing.loadPlans();
    expect(h.controller.canManageUnlinkedGuestReceipt, isFalse);
  });

  group('A message that the next answer contradicts is withdrawn:', () {
    const cut = ApiNetworkException(stage: 'http');

    test('no connection, once the server answers', () async {
      final h = PurchaseHarness.registered();
      addTearDown(h.dispose);
      await h.start();
      await h.controller.billing.loadPlans();
      h.reachability = NetworkReachability.offline;
      h.server.down['subscription'] = cut;
      await h.away();
      expect(h.controller.billing.messageKey, 'network.offline');
      h.reachability = NetworkReachability.online;
      h.server.down.clear();
      await h.away();
      expect(h.controller.billing.messageKey, isNull);
      expect(h.controller.billing.purchaseAllowed, isTrue);
    });

    test('a guest without access is not told of a failure that is '
        'over', () async {
      final h = PurchaseHarness();
      addTearDown(h.dispose);
      await h.start();
      await h.leaveCheckout();
      h.shop.owned = [];
      h.server.down['context'] = cut;
      h.reachability = NetworkReachability.offline;
      await h.controller.restoreGuestPurchases();
      expect(h.controller.guestMessageKey, 'network.offline');
      h.reachability = NetworkReachability.online;
      h.server.down.clear();
      // The plans read again after the answer do not erase it.
      await h.controller.billing.loadPlans(keepMessage: true);
      expect(h.controller.guestMessageKey, 'network.offline');
      await h.away();
      expect(h.controller.billing.subscription?.hasAccess, isFalse);
      expect(h.controller.billing.purchaseAllowed, isTrue);
      expect(h.controller.guestMessageKey, isNull);
    });

    test('without an account, a failure is over once the plans are '
        'read', () async {
      final h = PurchaseHarness();
      addTearDown(h.dispose);
      await h.start();
      h
        ..reachability = NetworkReachability.offline
        ..shop.syncFailure = 'network';
      await h.controller.restoreGuestPurchases();
      final failure = h.controller.guestMessageKey;
      expect(failure, 'guest.networkOffline');
      h.reachability = NetworkReachability.online;
      await h.controller.billing.loadPlans(keepMessage: true);
      expect(h.controller.guestMessageKey, failure);
      await h.controller.billing.loadPlans();
      expect(h.controller.isSignedIn, isFalse);
      expect(h.controller.billing.plans, isNotEmpty);
      expect(h.controller.guestMessageKey, isNull);
    });

    for (final message in [
      'billing.purchaseError',
      'billing.restoreEmpty',
      'billing.restoreError',
      BillingController.playPaymentIssueMessageKey,
      BillingController.playExistingReceiptMessageKey,
    ]) {
      test('$message, once the access is open elsewhere', () async {
        final h = PurchaseHarness.registered();
        addTearDown(h.dispose);
        await h.start();
        h.controller.billing.messageKey = message;
        await h.controller.billing.loadPlans(keepMessage: true);
        expect(h.controller.billing.messageKey, message);
        h.server
          ..subscription = subscriptionOf('sumup', 'active', hasAccess: true)
          ..allowVpn(true);
        await h.away();
        expect(h.controller.billing.subscription?.hasAccess, isTrue);
        expect(h.controller.billing.messageKey, isNull);
      });
    }

    for (final message in ['billing.catalogError', 'billing.inactive']) {
      test('$message, once the access is open', () async {
        final h = PurchaseHarness.registered();
        addTearDown(h.dispose);
        await h.start();
        if (message == 'billing.inactive') {
          h.shop.owned = [storePurchase('1', acknowledged: false)];
          h.server.verification = const BillingVerification(
            purchaseStatus: 'verified',
            subscription: noSubscription,
          );
          await h.controller.billing.restorePurchases(userInitiated: true);
          h.shop.owned = [];
        } else {
          h.shop.catalogueFailure = 'network';
          await h.controller.billing.loadPlans();
        }
        expect(h.controller.billing.messageKey, message);
        h.server
          ..subscription = subscriptionOf('sumup', 'active', hasAccess: true)
          ..allowVpn(true);
        await h.away();
        expect(h.controller.billing.messageKey, isNull);
      });
    }

    test('restored purchases, once the access has ended', () async {
      final h = PurchaseHarness.activatedGuest();
      addTearDown(h.dispose);
      await h.start();
      h.server.verifiedCanUseVpn = true;
      h.shop.owned = [storePurchase('1', acknowledged: false)];
      await h.controller.billing.restorePurchases(userInitiated: true);
      expect(h.controller.billing.messageKey, 'billing.restored');
      h.shop.owned = [];
      h.server
        ..subscription = noSubscription
        ..allowVpn(false);
      await h.away();
      expect(h.controller.billing.subscription?.hasAccess, isFalse);
      expect(h.controller.billing.messageKey, isNull);
    });

    test('what the restoration of a guest met, then what it gave', () async {
      final h = PurchaseHarness();
      addTearDown(h.dispose);
      h.store
        ..credential = oldCredential
        ..autoResume = true;
      h.server
        ..guests[oldCredential] = 'guest-1'
        ..verifiedCanUseVpn = true
        ..down['guest'] = cut
        ..down['guest-restore'] = cut;
      h
        ..reachability = NetworkReachability.offline
        ..shop.owned = [storePurchase('1', acknowledged: false)];
      await h.start();
      await h.controller.restoreGuestPurchases();
      expect(h.controller.guestMessageKey, 'guest.networkOffline');
      h.reachability = NetworkReachability.online;
      h.server.down.clear();
      await h.away();
      expect(h.controller.billing.subscription?.hasAccess, isTrue);
      expect(h.controller.guestMessageKey, isNull);
    });
  });

  test('a renewal verified on the return opens the VPN of a guest', () async {
    final h = PurchaseHarness.activatedGuest();
    addTearDown(h.dispose);
    h.server
      ..verifiedCanUseVpn = true
      ..subscription = activeSubscription
      ..allowVpn(true);
    await h.start();
    await h.away();
    expect(h.controller.profile?.canUseVpn, isTrue);
    // The server learns the new period from the receipt alone.
    h.server
      ..subscription = noSubscription
      ..allowVpn(false)
      ..verification = BillingVerification(
        purchaseStatus: 'verified',
        subscription: subscriptionOf('app_store', 'active', hasAccess: true),
      );
    h.shop.owned = [storePurchase('2', acknowledged: false)];
    await h.away();
    expect(h.controller.billing.subscription?.hasAccess, isTrue);
    expect(h.controller.profile?.canUseVpn, isTrue);
    final reads = h.server.count('me');
    await h.controller.billing.refreshSubscription();
    await pumpEventQueue();
    expect(h.server.count('me'), reads);
  });

  test('a subscriber from elsewhere is not told that nothing was '
      'restored', () async {
    final h = PurchaseHarness.registered(
      subscription: subscriptionOf('sumup', 'active', hasAccess: true),
    );
    addTearDown(h.dispose);
    await h.start();
    expect(h.shop.reads, contains('owned'));
    expect(h.controller.billing.subscription?.hasAccess, isTrue);
    expect(h.controller.billing.messageKey, isNull);
    // Asked for, the same answer is given.
    await h.controller.billing.restorePurchases(userInitiated: true);
    expect(h.controller.billing.messageKey, 'billing.restoreEmpty');
  });

  group('on screen', () {
    Future<void> show(
      WidgetTester tester,
      PurchaseHarness h,
      Widget Function(PurchaseHarness h) page,
    ) async {
      tester.view
        ..physicalSize = const Size(393, 2400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(h.dispose);
      await h.controller.initialize();
      await tester.pump();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          supportedLocales: AppLanguages.supportedLocales,
          localizationsDelegates: AppLocalizationDelegates.all,
          theme: FuzeVpnTheme.light(),
          home: page(h),
        ),
      );
      await tester.pumpAndSettle();
    }

    Widget welcome(PurchaseHarness h) => WelcomePage(controller: h.controller);
    Widget paywall(PurchaseHarness h) =>
        SubscriptionPaywallPage(controller: h.controller);
    Widget card(PurchaseHarness h) => Scaffold(
      body: SingleChildScrollView(
        child: SubscriptionCard(appController: h.controller),
      ),
    );

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.tap(_key(key));
      await tester.pumpAndSettle();
    }

    String text(WidgetTester tester, String key) =>
        tester.element(find.byType(Scaffold).last).copy(key);

    bool enabled(WidgetTester tester, String key) =>
        tester.widget<ButtonStyleButton>(_key(key)).enabled;

    for (final onCard in [true, false]) {
      testWidgets(
        'audit7 a store update permits retrying access while the sheet '
        'is unanswered (card=$onCard)',
        (tester) async {
          final h = PurchaseHarness.registered();
          await show(tester, h, onCard ? card : paywall);
          final billing = h.controller.billing;
          if (onCard) await billing.loadPlans();
          await billing.purchase(billing.plans.first);
          expect(billing.canRefreshSubscription, isFalse);
          h.server.down['me'] = networkDown;
          h.shop.emit(
            PlayBillingEvent(
              type: 'purchases',
              purchases: [storePurchase('101', acknowledged: false)],
            ),
          );
          await tester.pumpAndSettle();
          final key = onCard
              ? 'subscription-refresh'
              : 'subscription-access-refresh';
          expect(enabled(tester, key), isTrue);
          expect(h.controller.profile?.canUseVpn, isFalse);
          expect(billing.awaitingPaymentDecision, isTrue);
          if (onCard) expect(enabled(tester, 'subscription-restore'), isFalse);
          h.server.down.remove('me');
          h.server.allowVpn(true);
          await tap(tester, key);
          expect(h.controller.profile?.canUseVpn, isTrue);
          expect(billing.awaitingPaymentDecision, isTrue);
          if (!onCard) expect(enabled(tester, 'subscription-use-vpn'), isTrue);
          expect(h.shop.launches, 1);
          h.shop.answer('cancelled');
          await tester.pumpAndSettle();
          expect(billing.isBusy, isFalse);
          expect(billing.subscription?.hasAccess, isTrue);
        },
        variant: ios,
      );
    }

    testWidgets('audit7 verified StoreKit revocations update the open card '
        'and the account profile', (tester) async {
      final h = PurchaseHarness.registered(subscription: activeSubscription);
      await show(tester, h, card);
      expect(find.text(text(tester, 'billing.active')), findsOneWidget);
      expect(h.controller.profile?.canUseVpn, isTrue);
      final reads = h.server.count('me');
      h.server
        ..subscription = noSubscription
        ..allowVpn(false);
      h.shop.answer('revoked');
      await tester.pumpAndSettle();
      expect(find.text(text(tester, 'billing.active')), findsNothing);
      expect(_key('subscription-open'), findsOneWidget);
      expect(h.controller.profile?.canUseVpn, isFalse);
      expect(h.server.count('me'), reads + 1);
      expect(h.server.count('verify'), 0);
    }, variant: ios);

    testWidgets('audit7 dismissing Restore does not cancel Ask to Buy', (
      tester,
    ) async {
      final h = PurchaseHarness();
      await show(tester, h, welcome);
      await tap(tester, 'welcome-start');
      await tap(tester, 'subscription-plan-monthly');
      await tester.tap(_key('subscription-continue'));
      await tester.pump();
      h.shop.answer('pending');
      await tester.pumpAndSettle();
      expect(h.controller.billing.hasUnsettledPurchase, isTrue);
      h.shop.syncFailure = 'cancelled';
      await tap(tester, 'subscription-selection-restore');
      expect(h.controller.billing.hasUnsettledPurchase, isTrue);
      String shown() => ['billing.pending', 'billing.cancelled']
          .where((key) => find.text(text(tester, key)).evaluate().isNotEmpty)
          .join(',');
      final onPaywall = shown();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(_key('welcome-restore'), findsOne);
      final onWelcome = shown();
      final paid = h.payGuest();
      h.shop.answer('purchases', [paid]);
      await tester.pumpAndSettle();
      expect(h.controller.profile?.canUseVpn, isTrue);
      expect([onPaywall, onWelcome], ['billing.pending', 'billing.pending']);
    }, variant: ios);

    testWidgets('audit7 account being deleted cannot open a new payment', (
      tester,
    ) async {
      final h = PurchaseHarness.registered();
      await show(tester, h, card);
      h.shop.sheetAnswer = 'cancelled';
      final hold = h.server.deletionGate = Completer<void>();
      final deleting = h.controller.requestAccountDeletion(
        h.controller.sessionIdentity!,
        password: 'account-password',
      );
      await tester.pumpAndSettle();
      expect(h.controller.deletingAccount, isTrue);
      for (final key in [
        'subscription-open',
        'subscription-plan-monthly',
        'subscription-continue',
      ]) {
        if (_key(key).evaluate().isNotEmpty) await tap(tester, key);
      }
      final launches = h.shop.launches;
      expect(h.controller.deletingAccount, isTrue);
      hold.complete();
      await deleting;
      await tester.pumpAndSettle();
      expect(h.server.count('deletion'), 1);
      expect(h.controller.isSignedIn, isFalse);
      expect(
        launches,
        0,
        reason: 'Payment opened before account deletion finished',
      );
    }, variant: ios);

    testWidgets('a declined Ask to Buy can be checked before confirming '
        'deletion again', (tester) async {
      final h = PurchaseHarness.registered();
      await show(tester, h, card);
      final billing = h.controller.billing;
      await billing.loadPlans();
      h.shop.sheetAnswer = 'pending';
      await billing.purchase(billing.plans.first);
      await tester.pumpAndSettle();
      expect(billing.awaitingPaymentDecision, isTrue);
      final dialog = showAccountDeletionRequest(
        tester.element(find.byType(Scaffold)),
        h.controller,
      );
      await tester.pumpAndSettle();
      await tester.enterText(_key('delete-account-password'), 'password');
      await tap(tester, 'delete-account-continue');
      final failure = _key('delete-account-failure');
      expect(failure, findsOne);
      expect(h.server.count('deletion'), 0);
      h.shop.reads.clear();
      await tester.tap(
        find.descendant(
          of: failure,
          matching: find.text(text(tester, 'billing.restore')),
        ),
      );
      await tester.pumpAndSettle();
      await dialog;
      expect(h.shop.reads, ['sync', 'owned']);
      expect(billing.awaitingPaymentDecision, isFalse);
      expect(h.server.count('deletion'), 0);
      await h.controller.requestAccountDeletion(
        h.controller.sessionIdentity!,
        password: 'password',
      );
      await tester.pumpAndSettle();
      expect(h.server.count('deletion'), 1);
      expect(h.controller.isSignedIn, isFalse);
    }, variant: ios);

    testWidgets('Restore on the offers finds the subscription paid on another '
        'device', (tester) async {
      final h = PurchaseHarness();
      await show(tester, h, paywall);
      await h.leaveCheckout(settle: () => tester.pump(Duration.zero));
      await tester.pumpAndSettle();
      await tap(tester, 'subscription-selection-restore');
      expect(h.userId, 'guest-1');
      expect(h.controller.canRestoreWithFreshGuestCredential, isTrue);
      await tap(tester, 'subscription-selection-restore');
      expect(h.userId, 'guest-paid');
      expect(h.controller.canShowHome, isTrue);
    }, variant: ios);

    testWidgets('a restore given up while a parent decides does not hide the '
        'purchase then accepted', (tester) async {
      final h = PurchaseHarness();
      await show(tester, h, paywall);
      await tap(tester, 'subscription-plan-monthly');
      await tester.tap(_key('subscription-continue'));
      await tester.pump();
      h.shop.answer('pending');
      await tester.pumpAndSettle();
      expect(h.controller.billing.hasUnsettledPurchase, isTrue);

      // The Apple password prompt of the restore is closed.
      h.shop.syncFailure = 'cancelled';
      await tap(tester, 'subscription-selection-restore');
      expect(find.text(text(tester, 'billing.pending')), findsOne);
      expect(find.text(text(tester, 'billing.cancelled')), findsNothing);

      final paid = h.payGuest();
      h.shop.answer('purchases', [paid]);
      await tester.pumpAndSettle();
      expect(h.controller.billing.messageKey, 'billing.success');
      expect(h.controller.profile?.canUseVpn, isTrue);
      expect(h.controller.guestMessageKey, isNull);
      expect(find.text(text(tester, 'billing.cancelled')), findsNothing);
      expect(_key('guest-activation'), findsOne);
      expect(_key('guest-activation-create-account'), findsOne);
    }, variant: ios);

    for (final missed in [0, 2]) {
      testWidgets('a right read late, after $missed taps that failed, still '
          'opens the activation page', (tester) async {
        final h = PurchaseHarness();
        await show(tester, h, paywall);
        await tap(tester, 'subscription-plan-monthly');
        await tester.tap(_key('subscription-continue'));
        await tester.pump();
        h.server.down['me'] = const ApiNetworkException(stage: 'http');
        h.shop.answer('purchases', [h.payGuest()]);
        await tester.pumpAndSettle();
        expect(h.controller.billing.messageKey, 'billing.success');
        expect(h.controller.profile?.canUseVpn, isFalse);
        expect(_key('guest-activation'), findsNothing);
        for (var i = 0; i < missed; i++) {
          await tap(tester, 'subscription-access-refresh');
          expect(_key('guest-activation'), findsNothing);
        }
        h.server.down.clear();
        await tap(tester, 'subscription-access-refresh');
        expect(h.controller.profile?.canUseVpn, isTrue);
        expect(_key('guest-activation'), findsOne);
        expect(_key('guest-activation-create-account'), findsOne);
      }, variant: ios);
    }

    testWidgets('a refresh that failed is no longer told once the right is '
        'read', (tester) async {
      final h = PurchaseHarness.registered(
        subscription: subscriptionOf('app_store', 'active', hasAccess: true),
      );
      h.server.allowVpn(false);
      await show(tester, h, paywall);
      const cut = ApiNetworkException(stage: 'http');
      h.reachability = NetworkReachability.offline;
      h.server.down.addAll({'me': cut, 'subscription': cut});
      await tap(tester, 'subscription-access-refresh');
      expect(h.controller.billing.messageKey, 'network.offline');
      h.reachability = NetworkReachability.online;
      h.server
        ..down.clear()
        ..allowVpn(true);
      await tap(tester, 'subscription-access-refresh');
      expect(h.controller.profile?.canUseVpn, isTrue);
      expect(h.controller.billing.messageKey, isNull);
    }, variant: ios);

    testWidgets('nor is a restoration that failed, for a guest', (
      tester,
    ) async {
      final h = PurchaseHarness();
      await show(tester, h, paywall);
      await tap(tester, 'subscription-plan-monthly');
      await tester.tap(_key('subscription-continue'));
      await tester.pump();
      const cut = ApiNetworkException(stage: 'http');
      h.server.down['me'] = cut;
      h.shop.answer('purchases', [h.payGuest()]);
      await tester.pumpAndSettle();
      h.reachability = NetworkReachability.offline;
      h.server.down['subscription'] = cut;
      await tap(tester, 'subscription-selection-restore');
      expect(h.controller.guestMessageKey, 'network.offline');
      h.reachability = NetworkReachability.online;
      h.server.down.clear();
      await tap(tester, 'subscription-access-refresh');
      expect(h.controller.profile?.canUseVpn, isTrue);
      expect(h.controller.guestMessageKey, isNull);
      expect(h.controller.billing.messageKey, isNull);
    }, variant: ios);

    /// The offers opened from a home page, where an approval is awaited.
    Future<PurchaseHarness> awaitApproval(WidgetTester tester) async {
      final h = PurchaseHarness();
      await show(
        tester,
        h,
        (h) => Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              key: const ValueKey('open'),
              onPressed: () => Navigator.of(
                context,
              ).push<void>(MaterialPageRoute<void>(builder: (_) => paywall(h))),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tap(tester, 'open');
      await tap(tester, 'subscription-plan-monthly');
      await tester.tap(_key('subscription-continue'));
      await tester.pump();
      h.shop.answer('pending');
      await tester.pumpAndSettle();
      return h;
    }

    testWidgets('a purchase accepted during a restore keeps its activation '
        'page', (tester) async {
      final h = await awaitApproval(tester);
      final sync = h.shop.syncGate = Completer<void>();
      await tester.tap(_key('subscription-selection-restore'));
      await tester.pump();
      h.shop.answer('purchases', [h.payGuest()]);
      await tester.pump();
      sync.complete();
      await tester.pumpAndSettle();
      expect(h.controller.billing.messageKey, 'billing.success');
      expect(_key('guest-activation'), findsOne);
      expect(_key('guest-activation-create-account'), findsOne);
    }, variant: ios);

    testWidgets('restores that find nothing do not hide the purchase then '
        'accepted', (tester) async {
      final h = await awaitApproval(tester);
      for (var i = 0; i < 3; i++) {
        await tap(tester, 'subscription-selection-restore');
        expect(find.text(text(tester, 'billing.restoreEmpty')), findsOne);
      }
      h.shop.answer('purchases', [h.payGuest()]);
      await tester.pumpAndSettle();
      expect(h.controller.billing.messageKey, 'billing.success');
      expect(_key('guest-activation'), findsOne);
    }, variant: ios);

    for (final (name, failure, network, message) in [
      (
        'an outage',
        refusal(503),
        NetworkReachability.unknown,
        'guest.serviceUnavailable',
      ),
      (
        'no network',
        networkDown,
        NetworkReachability.offline,
        'network.offline',
      ),
      (
        'a captive portal',
        networkDown,
        NetworkReachability.captive,
        'network.captivePortal',
      ),
      (
        'an unvalidated network',
        networkDown,
        NetworkReachability.unvalidated,
        'network.unvalidated',
      ),
      (
        'a silent service',
        networkDown,
        NetworkReachability.online,
        'network.apiUnreachable',
      ),
    ]) {
      testWidgets('a restore that failed ($name) says nothing more once the '
          'purchase is verified', (tester) async {
        final h = PurchaseHarness();
        await show(tester, h, paywall);
        await tap(tester, 'subscription-plan-monthly');
        await tester.tap(_key('subscription-continue'));
        await tester.pump();
        h.server.down['verify'] = refusal(503, 'app_store_unavailable');
        final paid = h.payGuest();
        h.shop.answer('purchases', [paid]);
        await tester.pumpAndSettle();
        expect(h.controller.billing.hasUnsettledPurchase, isTrue);

        h.reachability = network;
        h.server.down['subscription'] = failure;
        await tap(tester, 'subscription-selection-restore');
        expect(h.controller.guestMessageKey, message);
        expect(find.text(text(tester, message)), findsOne);

        h.reachability = NetworkReachability.unknown;
        h.server.down.clear();
        await h.away(settle: tester.pumpAndSettle);
        expect(h.controller.billing.messageKey, 'billing.restored');
        expect(h.controller.profile?.canUseVpn, isTrue);
        expect(h.controller.guestMessageKey, isNull);
        expect(find.text(text(tester, message)), findsNothing);
        expect(_key('subscription-use-vpn'), findsOne);
      }, variant: ios);
    }

    testWidgets('a refused purchase is explained and can be asked again', (
      tester,
    ) async {
      final h = PurchaseHarness.registered();
      h.server.purchaseAllowed = false;
      await show(tester, h, paywall);
      await tap(tester, 'subscription-plan-monthly');
      expect(enabled(tester, 'subscription-continue'), isFalse);
      expect(find.text(text(tester, 'billing.purchaseRefused')), findsOne);

      h.server.purchaseAllowed = true;
      await tap(tester, 'subscription-retry-plans');
      expect(find.text(text(tester, 'billing.purchaseRefused')), findsNothing);
      expect(_key('subscription-retry-plans'), findsNothing);
      expect(enabled(tester, 'subscription-continue'), isTrue);

      // Refused at the last moment: said once, with the same way out.
      h.server.purchaseAllowed = false;
      await tap(tester, 'subscription-continue');
      expect(h.shop.launches, 0);
      expect(find.text(text(tester, 'billing.purchaseRefused')), findsOne);
      expect(enabled(tester, 'subscription-retry-plans'), isTrue);
    }, variant: ios);

    /// The offers refused to an account whose address is not confirmed.
    Future<PurchaseHarness> unconfirmed(WidgetTester tester) async {
      final h = PurchaseHarness.registered(verified: false);
      h.server.purchaseAllowed = false;
      await show(tester, h, paywall);
      await tap(tester, 'subscription-plan-monthly');
      expect(h.controller.mayNeedEmailVerification, isTrue);
      expect(find.text(text(tester, 'verification.message')), findsOne);
      expect(find.text(text(tester, 'billing.purchaseRefused')), findsNothing);
      expect(enabled(tester, 'subscription-continue'), isFalse);
      return h;
    }

    Future<void> resend(WidgetTester tester) async {
      await tester.tap(find.text(text(tester, 'verification.resend')));
      await tester.pumpAndSettle();
    }

    void expectOffered(WidgetTester tester) {
      expect(_key('subscription-verification'), findsNothing);
      expect(find.text(text(tester, 'billing.purchaseRefused')), findsNothing);
      expect(_key('subscription-retry-plans'), findsNothing);
      expect(enabled(tester, 'subscription-continue'), isTrue);
    }

    testWidgets('an address to confirm is said on the offers, and what its '
        'resend answers', (tester) async {
      final h = await unconfirmed(tester);
      final answer = _key('subscription-verification-notice');
      h.server.resendFailure = refusal(429, 'rate_limited');
      await resend(tester);
      expect(h.server.resent, 0);
      expect(h.controller.notice?.arguments['code'], 'rate_limited');
      expect(answer, findsOne);

      h.server.resendFailure = null;
      await resend(tester);
      expect(h.server.resent, 1);
      expect(h.controller.notice?.arguments['code'], 'verification_email_sent');
      expect(answer, findsOne);
      expect(find.text(text(tester, 'verification.message')), findsOne);

      // Still refused, then confirmed in the mail app.
      await tap(tester, 'subscription-retry-plans');
      expect(find.text(text(tester, 'verification.message')), findsOne);
      h.confirmAddress();
      await tap(tester, 'subscription-retry-plans');
      expectOffered(tester);
      await tester.tap(_key('subscription-continue'));
      await tester.pump(const Duration(seconds: 1));
      expect(h.shop.launches, 1);
    }, variant: ios);

    testWidgets('an address confirmed in the mail app opens the offers on the '
        'return', (tester) async {
      final h = await unconfirmed(tester);
      await resend(tester);
      h.confirmAddress();
      await h.away(settle: tester.pumpAndSettle);
      expectOffered(tester);
      expect(h.controller.notice, isNull);
    }, variant: ios);

    testWidgets('an address read as confirmed while the app stays on screen '
        'opens the offers', (tester) async {
      final h = await unconfirmed(tester);
      await resend(tester);
      h.confirmAddress();
      await h.controller.refreshGuestAccount();
      await tester.pumpAndSettle();
      expect(h.controller.mayNeedEmailVerification, isFalse);
      expectOffered(tester);
    }, variant: ios);

    for (final verified in [false, true]) {
      testWidgets('a refusal at the last moment ends once the purchase is '
          'allowed (verified=$verified)', (tester) async {
        final h = PurchaseHarness.registered(verified: verified);
        await show(tester, h, paywall);
        await tap(tester, 'subscription-plan-monthly');
        h.server.purchaseAllowed = false;
        await tap(tester, 'subscription-continue');
        expect(h.controller.billing.messageKey, 'billing.purchaseRefused');
        h.confirmAddress();
        await h.away(settle: tester.pumpAndSettle);
        expectOffered(tester);
      }, variant: ios);
    }

    for (final refused in ['purchaseRefused', 'otherPaymentDue']) {
      testWidgets('a refusal at the last moment ends with the access '
          '($refused)', (tester) async {
        final h = PurchaseHarness.registered();
        await show(tester, h, paywall);
        await tap(tester, 'subscription-plan-monthly');
        if (refused == 'purchaseRefused') {
          h.server.purchaseAllowed = false;
        } else {
          h.server.subscription = subscriptionOf('sumup', 'past_due');
        }
        await tap(tester, 'subscription-continue');
        expect(h.controller.billing.messageKey, 'billing.$refused');
        h.server
          ..subscription = subscriptionOf('sumup', 'active', hasAccess: true)
          ..sessions['stored-token'] = const UserProfile(
            userId: 'registered-user',
            emailVerified: true,
            canUseVpn: true,
          );
        await h.away(settle: tester.pumpAndSettle);
        expect(h.controller.billing.subscription?.hasAccess, isTrue);
        expect(h.controller.billing.messageKey, isNull);
      }, variant: ios);
    }

    /// A guest the server did not open at launch, whose receipt is here.
    Future<PurchaseHarness> paidGuestAway(
      WidgetTester tester, {
      bool activated = false,
    }) async {
      final h = PurchaseHarness();
      if (activated) h.store.deviceId = 'my-device';
      h.store
        ..credential = oldCredential
        ..autoResume = true;
      h.server
        ..guests[oldCredential] = 'guest-1'
        ..down['guest'] = refusal(503);
      await show(tester, h, paywall);
      h.shop.owned = [storePurchase('1', acknowledged: false)];
      h.server.down.clear();
      return h;
    }

    testWidgets('a subscriber found again on the return keeps the outcome of '
        'the restoration', (tester) async {
      final h = await paidGuestAway(tester);
      // The offers have nothing to say to an account with the access.
      h.shop.catalogueFailure = 'network';
      await h.away(settle: tester.pumpAndSettle);
      expect(h.userId, 'guest-1');
      expect(h.controller.billing.subscription?.hasAccess, isTrue);
      expect(h.controller.billing.messageKey, 'billing.restored');
    }, variant: ios);

    testWidgets('a purchase not verified yet keeps saying what to do on the '
        'return', (tester) async {
      final h = await paidGuestAway(tester);
      h.server.down['verify'] = refusal(503, 'app_store_unavailable');
      await h.away(settle: tester.pumpAndSettle);
      expect(h.userId, 'guest-1');
      expect(h.controller.billing.hasUnsettledPurchase, isTrue);
      expect(h.controller.billing.messageKey, 'billing.verificationError');
    }, variant: ios);

    // The receipt could not be checked: the offers wait for its outcome.
    for (final activated in [false, true]) {
      for (final receipt in [false, true]) {
        testWidgets('the outcome of a restoration asked for stays with the '
            'offers (activated=$activated, receipt=$receipt)', (tester) async {
          final h = await paidGuestAway(tester, activated: activated);
          h.server.down['verify'] = refusal(503, 'app_store_unavailable');
          await h.away(settle: tester.pumpAndSettle);
          expect(h.controller.canShowHome, activated);
          expect(h.controller.billing.messageKey, 'billing.verificationError');
          h.server.down.clear();
          if (receipt) {
            h.server.verification = const BillingVerification(
              purchaseStatus: 'verified',
              subscription: noSubscription,
            );
          } else {
            h.shop.owned = [];
          }
          await tap(tester, 'subscription-selection-restore');
          final outcome = receipt ? 'billing.inactive' : 'billing.restoreEmpty';
          expect(h.controller.billing.messageKey, outcome);
          expect(h.controller.billing.catalogLoaded, isTrue);
          expect(_key('subscription-plan-monthly'), findsOne);
          if (!receipt) expect(find.text(text(tester, outcome)), findsOne);
        }, variant: ios);
      }
    }

    testWidgets('the access can be read again when it has ended', (
      tester,
    ) async {
      final h = PurchaseHarness.activatedGuest();
      h.server
        ..subscription = activeSubscription
        ..allowVpn(true);
      await show(tester, h, paywall);
      h.server
        ..subscription = noSubscription
        ..allowVpn(false);
      await h.controller.refreshGuestAccount();
      await tester.pumpAndSettle();
      await tap(tester, 'subscription-access-refresh');
      expect(h.controller.billing.subscription?.hasAccess, isFalse);
      expect(_key('subscription-access-refresh'), findsNothing);
    }, variant: ios);

    testWidgets('a guest found again on the return keeps the offers', (
      tester,
    ) async {
      final h = PurchaseHarness();
      h.store
        ..credential = oldCredential
        ..autoResume = true;
      h.server
        ..guests[oldCredential] = 'guest-1'
        ..down['guest'] = refusal(503);
      await show(tester, h, paywall);
      await tap(tester, 'subscription-plan-monthly');
      expect(enabled(tester, 'subscription-continue'), isTrue);

      h.server.down.clear();
      await h.away(settle: tester.pumpAndSettle);
      expect(h.userId, 'guest-1');
      expect(_key('subscription-plan-monthly'), findsOne);
      expect(find.text(text(tester, 'billing.restoreEmpty')), findsNothing);
      expect(_key('subscription-retry-plans'), findsNothing);
      await tap(tester, 'subscription-plan-monthly');
      expect(enabled(tester, 'subscription-continue'), isTrue);

      // Once: a catalogue that fails then says so.
      h.shop.catalogueFailure = 'network';
      await h.controller.billing.loadPlans();
      await tester.pumpAndSettle();
      expect(find.text(text(tester, 'billing.catalogError')), findsOne);
    }, variant: ios);

    testWidgets('an address confirmed does not repeat a refusal that '
        'stands', (tester) async {
      final h = await unconfirmed(tester);
      h.confirmAddress();
      h.server.purchaseAllowed = false;
      await h.controller.refreshGuestAccount();
      await tester.pumpAndSettle();
      expect(find.text(text(tester, 'billing.purchaseRefused')), findsOne);
      expect(enabled(tester, 'subscription-retry-plans'), isTrue);
    }, variant: ios);

    testWidgets('an address already confirmed opens the offers instead of a '
        'resend', (tester) async {
      final h = await unconfirmed(tester);
      h.confirmAddress();
      await resend(tester);
      expect(h.server.resent, 0);
      expectOffered(tester);
    }, variant: ios);

    testWidgets('an earlier notice and the result of a restore stay apart from '
        'the address to confirm', (tester) async {
      final h = await unconfirmed(tester);
      // Its refused connection said it on the connection page.
      await h.controller.connect();
      await tester.pumpAndSettle();
      expect(
        h.controller.notice?.arguments['code'],
        'email_verification_required',
      );
      expect(find.byType(NoticeCard), findsNothing);
      await tap(tester, 'subscription-selection-restore');
      expect(find.text(text(tester, 'billing.restoreEmpty')), findsOne);
      expect(find.text(text(tester, 'verification.message')), findsOne);
    }, variant: ios);

    testWidgets('a purchase refused at the last moment says to confirm the '
        'address too', (tester) async {
      final h = PurchaseHarness.registered(verified: false);
      await show(tester, h, paywall);
      await tap(tester, 'subscription-plan-monthly');
      expect(_key('subscription-verification'), findsNothing);
      h.server.purchaseAllowed = false;
      await tap(tester, 'subscription-continue');
      expect(h.shop.launches, 0);
      expect(h.controller.billing.messageKey, 'billing.purchaseRefused');
      expect(find.text(text(tester, 'verification.message')), findsOne);
      expect(find.text(text(tester, 'billing.purchaseRefused')), findsNothing);
    }, variant: ios);

    testWidgets('a small screen shows what the resend answers', (tester) async {
      await unconfirmed(tester);
      tester.view.physicalSize = const Size(375, 667);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      // The button at the top of the screen: its reminder is above, unseen.
      final button = find.text(text(tester, 'verification.resend'));
      await Scrollable.ensureVisible(tester.element(button));
      await tester.pumpAndSettle();
      await resend(tester);
      final answer = tester.getRect(_key('subscription-verification-notice'));
      expect(answer.top, greaterThanOrEqualTo(0));
      expect(answer.top, lessThan(667 / 2));
    }, variant: ios);

    testWidgets('leaving the offers during a resend asks for nothing more', (
      tester,
    ) async {
      final h = await unconfirmed(tester);
      h.confirmAddress();
      h.server.latency = const Duration(milliseconds: 250);
      await tester.tap(find.text(text(tester, 'verification.resend')));
      await tester.pump();
      final contexts = h.server.count('context');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.mayNeedEmailVerification, isFalse);
      expect(h.server.count('context'), contexts);
      expect(tester.takeException(), isNull);
    }, variant: ios);

    testWidgets('an answer that is missing can be asked again too', (
      tester,
    ) async {
      final h = PurchaseHarness.registered();
      h.server.down['context'] = refusal(503);
      await show(tester, h, paywall);
      expect(find.text(text(tester, 'guest.serviceUnavailable')), findsOne);
      h.server.down.clear();
      await tap(tester, 'subscription-retry-plans');
      expect(find.text(text(tester, 'guest.serviceUnavailable')), findsNothing);
      await tap(tester, 'subscription-plan-monthly');
      expect(enabled(tester, 'subscription-continue'), isTrue);
    }, variant: ios);

    for (final (name, page, message) in [
      ('card', card, 'subscription-payment-due'),
      ('offers', paywall, 'subscription-blocked'),
    ]) {
      testWidgets('a payment due elsewhere is said on the $name', (
        tester,
      ) async {
        final h = PurchaseHarness.registered(
          subscription: subscriptionOf('sumup', 'past_due'),
        );
        await show(tester, h, page);
        await h.controller.billing.loadPlans();
        await tester.pumpAndSettle();
        expect(_key(message), findsOne);
        expect(find.text(text(tester, 'billing.otherPaymentDue')), findsOne);

        h.server.subscription = subscriptionOf('sumup', 'expired');
        await h.controller.billing.loadPlans();
        await tester.pumpAndSettle();
        expect(
          find.text(text(tester, 'billing.otherPaymentDue')),
          findsNothing,
        );
      }, variant: ios);
    }

    for (final registered in [true, false]) {
      testWidgets('leaving the offers opens no payment sheet '
          '(registered=$registered)', (tester) async {
        final h = registered ? PurchaseHarness.registered() : PurchaseHarness();
        await show(
          tester,
          h,
          (h) => Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                key: const ValueKey('open'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(builder: (_) => paywall(h)),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tap(tester, 'open');
        await tap(tester, 'subscription-plan-monthly');
        h.server.latency = h.shop.latency = const Duration(milliseconds: 250);
        await tester.tap(_key('subscription-continue'));
        await tester.pump(const Duration(milliseconds: 20));
        await tester.tap(find.byType(BackButton));
        for (var i = 0; i < 100; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.byType(SubscriptionPaywallPage), findsNothing);
        expect(h.shop.launches, 0);
        expect(h.controller.billing.isBusy, isFalse);
        expect(h.controller.isGuestActionBusy, isFalse);

        // The next page prepares its own purchase.
        h.server.latency = h.shop.latency = Duration.zero;
        await tap(tester, 'open');
        await tap(tester, 'subscription-plan-monthly');
        await tester.tap(_key('subscription-continue'));
        // The sheet stays open: its progress never settles.
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(h.shop.launches, 1);
      }, variant: ios);
    }

    testWidgets('native code drops the checkout of a page left while it '
        'prepares', (tester) async {
      final h = PurchaseHarness.registered();
      await show(tester, h, card);
      final billing = h.controller.billing;
      await billing.loadPlans();
      h.server.latency = const Duration(milliseconds: 250);
      final before = h.shop.invalidations;
      billing.cancelPurchasePreparation();
      expect(h.shop.invalidations, before, reason: 'nothing is prepared');
      final purchase = billing.purchase(billing.plans.first);
      billing.cancelPurchasePreparation();
      expect(h.shop.invalidations, before + 1);
      await tester.pump(const Duration(seconds: 1));
      await purchase;
      expect(h.shop.launches, 0);
      expect(billing.messageKey, 'billing.cancelled');
      expect(billing.isBusy, isFalse);
    }, variant: ios);

    testWidgets('Already purchased waits for the plans of a page just left', (
      tester,
    ) async {
      final h = PurchaseHarness();
      h.shop.catalogueGate = Completer<void>();
      await show(tester, h, welcome);
      await tester.tap(_key('welcome-start'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byType(BackButton));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.billing.isBusy, isTrue);
      expect(enabled(tester, 'welcome-restore'), isFalse);
      expect(find.text(text(tester, 'billing.verifying')), findsOne);

      h.shop.catalogueGate!.complete();
      await tester.pumpAndSettle();
      expect(enabled(tester, 'welcome-restore'), isTrue);
      expect(find.text(text(tester, 'welcome.alreadyPurchased')), findsOne);
    }, variant: ios);

    testWidgets('the welcome page still tells a payment not yet verified', (
      tester,
    ) async {
      final h = PurchaseHarness();
      await show(tester, h, welcome);
      expect(find.text(text(tester, 'billing.pending')), findsNothing);
      await h.controller.beginGuestPurchase(storePlan('monthly'));
      h.server.once['verify'] = [refusal(503, 'app_store_unavailable')];
      final paid = storePurchase('1', acknowledged: false);
      h.shop
        ..owned = [paid]
        ..answer('purchases', [paid]);
      await tester.pumpAndSettle();
      expect(h.controller.billing.hasUnsettledPurchase, isTrue);
      expect(find.text(text(tester, 'billing.pending')), findsOne);
    }, variant: ios);

    for (final approval in [true, false]) {
      testWidgets('the account card still tells a payment that waits '
          '(approval=$approval)', (tester) async {
        final h = PurchaseHarness.registered();
        await show(tester, h, card);
        final billing = h.controller.billing;
        await billing.loadPlans();
        await billing.purchase(billing.plans.first);
        if (approval) {
          h.shop.answer('pending');
        } else {
          h.server.once['verify'] = [refusal(503, 'app_store_unavailable')];
          h.shop.answer('purchases', [storePurchase('1', acknowledged: false)]);
        }
        await tester.pumpAndSettle();
        // The next visit of the account tab clears the message.
        await billing.refreshSubscription();
        await tester.pumpAndSettle();
        expect(billing.messageKey, isNull);
        expect(find.text(text(tester, 'billing.pending')), findsOne);
      }, variant: ios);
    }

    for (final provider in ['paypal', 'google_play', 'app_store', 'sumup']) {
      testWidgets('audit7 single Premium status for $provider', (tester) async {
        final h = PurchaseHarness.registered(
          subscription: subscriptionOf(provider, 'active', hasAccess: true),
        );
        await show(tester, h, card);
        await h.controller.billing.refreshSubscription();
        await tester.pumpAndSettle();
        expect(find.text(text(tester, 'billing.active')), findsOne);
      }, variant: ios);
    }

    for (final (provider, store) in [
      ('paypal', 'PayPal'),
      ('google_play', 'Google Play'),
      ('app_store', 'App Store'),
      ('sumup', 'site FuzeVPN'),
      ('unknown', null),
    ]) {
      testWidgets('the active card names the correct store for $provider', (
        tester,
      ) async {
        final h = PurchaseHarness.registered(
          subscription: subscriptionOf(provider, 'active', hasAccess: true),
        );
        await show(tester, h, card);
        await h.controller.billing.refreshSubscription();
        await tester.pumpAndSettle();
        expect(find.text(text(tester, 'billing.active')), findsOne);
        if (store != null) expect(find.textContaining(store), findsOne);
        if (provider == 'google_play') {
          expect(find.textContaining('App Store'), findsNothing);
        }
        // The account can also become active during the last checkout read.
        final billing = h.controller.billing;
        await billing.loadPlans();
        await billing.purchase(billing.plans.first);
        await tester.pumpAndSettle();
        expect(h.shop.launches, 0);
        expect(find.text(text(tester, 'billing.active')), findsOne);
        if (store != null) expect(find.textContaining(store), findsOne);
      }, variant: ios);
    }

    testWidgets('the card of a subscriber announces no payment that waits', (
      tester,
    ) async {
      final h = PurchaseHarness.registered(subscription: activeSubscription);
      h.shop.owned = [storePurchase('1')];
      await show(tester, h, card);
      final billing = h.controller.billing;
      h.server.once['verify'] = [refusal(503, 'app_store_unavailable')];
      await billing.restorePurchases(userInitiated: true);
      await billing.refreshSubscription();
      await tester.pumpAndSettle();
      expect(billing.hasUnsettledPurchase, isTrue);
      expect(find.text(text(tester, 'billing.active')), findsOne);
      expect(find.text(text(tester, 'billing.pending')), findsNothing);
    }, variant: ios);
  });
}
