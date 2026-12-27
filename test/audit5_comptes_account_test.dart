// Account side of the purchase and account corrections: the VPN right read
// again after a failure, the doubt left by an unanswered deletion request,
// and a purchase without an account whose guest credential or receipt the
// server refuses.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/session_lifecycle.dart';

import 'support/audit5_comptes_harness.dart';

const _timeout = ApiNetworkException(code: 'network_timeout');

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<AccountsHarness> started(AccountsHarness h) async {
    addTearDown(h.dispose);
    await h.start();
    return h;
  }

  group('VPN right of a registered account', () {
    void grant(AccountsHarness h) => h.server.sessions['stored-token'] =
        const UserProfile(userId: 'registered-user', emailVerified: true);

    /// A verified purchase whose /v1/me then fails on the network.
    Future<AccountsHarness> purchased({
      required Object failure,
      bool fromSheet = true,
    }) async {
      final h = await started(AccountsHarness.registered(canUseVpn: false));
      final billing = h.controller.billing;
      await billing.loadPlans();
      expect(h.controller.profile?.canUseVpn, isFalse);
      h.server.down['me'] = failure;
      await billing.purchase(billing.plans.first);
      h.shop.owned = [storePurchase('1')];
      h.shop.emit(
        PlayBillingEvent(
          type: 'purchases',
          // BillingBridge.publish attaches a launch owner only to the
          // result of purchase(). Transaction.updates carries none.
          obfuscatedAccountId: fromSheet ? storeOwner : null,
          purchases: [storePurchase('1', acknowledged: false)],
        ),
      );
      await pumpEventQueue();
      expect(billing.messageKey, 'billing.success');
      expect(billing.awaitingPaymentDecision, !fromSheet);
      expect(h.controller.profile?.canUseVpn, isFalse);
      grant(h);
      return h;
    }

    for (final failure in <Object>[networkDown, refusal(503)]) {
      test('is read again after $failure', () async {
        final h = await purchased(failure: failure);
        h.server.down.remove('me');
        await h.controller.billing.refreshSubscription();
        await pumpEventQueue();
        expect(h.controller.profile?.canUseVpn, isTrue);
      });

      test(
        'is read again after $failure with only Transaction.updates',
        () async {
          final h = await purchased(failure: failure, fromSheet: false);
          final billing = h.controller.billing;
          final before = h.server.count('subscription');
          h.server.down.remove('me');
          await billing.refreshSubscription();
          await pumpEventQueue();
          expect(h.server.count('subscription'), before + 1);
          expect(h.controller.profile?.canUseVpn, isTrue);
          expect(billing.awaitingPaymentDecision, isTrue);
          expect(billing.isBusy, isTrue);
          expect(h.shop.launches, 1);
          h.shop.emit(
            const PlayBillingEvent(
              type: 'pending',
              obfuscatedAccountId: storeOwner,
            ),
          );
          await pumpEventQueue();
          expect(billing.approvalAsked, isTrue);
          expect(billing.isBusy, isFalse);
        },
      );
    }

    test('fails repeatedly without a loop of requests', () async {
      final h = await purchased(failure: networkDown);
      final read = h.server.count('me');
      await pumpEventQueue(times: 200);
      expect(h.server.count('me'), read);
      await h.controller.billing.refreshSubscription();
      await pumpEventQueue(times: 200);
      expect(h.server.count('me') - read, lessThanOrEqualTo(3));
      expect(h.controller.isSignedIn, isTrue);
    });

    test('granted without any change of subscription is read when the app '
        'comes back', () async {
      final h = await started(AccountsHarness.registered(canUseVpn: false));
      grant(h);
      await h.away();
      expect(h.controller.profile?.canUseVpn, isTrue);
    });

    test('already granted is not read on every return', () async {
      final h = await started(AccountsHarness.registered());
      final read = h.server.count('me');
      await h.away();
      expect(h.server.count('me'), read);
    });
  });

  group('doubt after an unanswered deletion request', () {
    /// A deletion request whose outcome is unknown.
    Future<void> askDeletion(AccountsHarness h, Object failure) async {
      h.server.down['deletion'] = failure;
      await h.controller.requestAccountDeletion(
        h.controller.sessionIdentity!,
        password: 'account-password',
      );
      h.server.down.remove('deletion');
      expect(h.controller.notice?.messageKey, 'account.deletionFailed');
      expect(h.controller.isSignedIn, isTrue);
    }

    /// The session is revoked for any reason, then a request meets it.
    Future<void> revoke(AccountsHarness h) async {
      h.server.sessions.clear();
      h.server.refusedCredentials[oldCredential] = unauthorized;
      h.store
        ..refuseRenewal = true
        ..causes.clear();
      await h.controller.refreshDevices();
      await pumpEventQueue();
      expect(h.controller.isSignedIn, isFalse);
    }

    void expectOrdinaryExpiry(AccountsHarness h) {
      expect(h.store.causes, everyElement(SessionEndCause.expired));
      expect(h.store.causes, isNotEmpty);
      expect(h.store.purges, isEmpty);
      expect(
        h.controller.notice?.messageKey,
        isNot('account.deletionProbablyProcessed'),
      );
    }

    void expectProbableDeletion(AccountsHarness h, String user) {
      expect(h.store.causes, contains(SessionEndCause.deletedAccount));
      expect(h.store.purges, contains('identity:$user'));
      expect(
        h.controller.notice?.messageKey,
        'account.deletionProbablyProcessed',
      );
    }

    for (final failure in <Object>[_timeout, refusal(503)]) {
      test('registered, $failure: a later answer lifts it', () async {
        final h = await started(AccountsHarness.registered());
        await askDeletion(h, failure);
        await h.controller.refreshDevices();
        await revoke(h);
        expectOrdinaryExpiry(h);
      });

      test('registered, $failure: a new sign-in lifts it', () async {
        final h = await started(AccountsHarness.registered());
        await askDeletion(h, failure);
        await h.controller.signOut();
        expect(
          await h.controller.signIn(
            email: 'a@example.test',
            password: 'fixture-password',
          ),
          isTrue,
        );
        // The new session becomes renewable, as natively.
        await pumpEventQueue();
        await revoke(h);
        expectOrdinaryExpiry(h);
      });

      test('registered, $failure: no answer since keeps it', () async {
        final h = await started(AccountsHarness.registered());
        await askDeletion(h, failure);
        await revoke(h);
        expectProbableDeletion(h, 'registered-user');
      });
    }

    test('audit7 fresh rotation after a 503 lifts deletion doubt', () async {
      final h = await started(AccountsHarness.registered());
      await askDeletion(h, refusal(503));

      // The service accepts a fresh rotation requested after the 503.
      h.store.rotateOnce = () {
        h.server.sessions['rotated'] = h.server.sessions.remove(
          'stored-token',
        )!;
        return AuthSession(
          accessToken: 'rotated',
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
        );
      };
      h.controller.billing.onAppLifecycleLeft(hidden: false);
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(h.controller.token, 'rotated');
      expect(h.server.sessions['rotated']?.userId, 'registered-user');

      await revoke(h);
      expectOrdinaryExpiry(h);
    });

    test(
      'an access returned without asking the server proves nothing',
      () async {
        final h = await started(AccountsHarness.registered());
        await askDeletion(h, _timeout);
        final asked = h.server.calls.length;
        // Only inactive: the purchases are not read again.
        h.controller.billing.onAppLifecycleLeft(hidden: false);
        await h.controller.onAppResumed();
        await pumpEventQueue();
        expect(h.server.calls, hasLength(asked));
        await revoke(h);
        expectProbableDeletion(h, 'registered-user');
      },
    );

    test('an answer to a request sent before proves nothing', () async {
      final h = await started(AccountsHarness.registered());
      final gate = h.server.devicesGate = Completer<void>();
      final reading = h.controller.refreshDevices();
      await askDeletion(h, _timeout);
      h.server.devicesGate = null;
      gate.complete();
      await reading;
      await revoke(h);
      expectProbableDeletion(h, 'registered-user');
    });

    test('guest: an answer about the account lifts it', () async {
      final h = await started(AccountsHarness.guest());
      await askDeletion(h, _timeout);
      expect(await h.controller.refreshGuestAccount(), isTrue);
      await revoke(h);
      expectOrdinaryExpiry(h);
      expect(h.store.credential, oldCredential);
      expect(h.store.autoResume, isTrue);
    });

    test('guest: a new session of the same guest lifts it', () async {
      final h = await started(AccountsHarness.guest());
      await askDeletion(h, _timeout);
      h.server.sessions.remove('stored-token');
      await h.controller.refreshDevices();
      expect(h.controller.isSignedIn, isTrue);
      expect(h.server.credentials, [oldCredential]);
      await revoke(h);
      expectOrdinaryExpiry(h);
      expect(h.store.credential, oldCredential);
    });

    test('guest: no answer since keeps it', () async {
      final h = await started(AccountsHarness.guest());
      await askDeletion(h, _timeout);
      await revoke(h);
      expectProbableDeletion(h, 'guest-1');
      expect(h.store.credential, isNull);
    });
  });

  group('purchase with a retained guest credential', () {
    Future<AccountsHarness> visitor() async {
      final h = await started(AccountsHarness()..keepOldCredential());
      return h;
    }

    Future<bool> buy(AccountsHarness h) async {
      await h.controller.billing.loadPlans();
      h.server.credentials.clear();
      return h.controller.beginGuestPurchase(h.shop.plans.first);
    }

    for (final status in [401, 403, 404, 410]) {
      test('refused for good ($status) opens another guest once', () async {
        final h = AccountsHarness()..keepOldCredential();
        h.server.refusedCredentials[oldCredential] = refusal(status);
        await started(h);
        expect(h.controller.isSignedIn, isFalse);

        expect(await buy(h), isTrue);
        expect(h.server.credentials, hasLength(2));
        expect(h.server.credentials.first, oldCredential);
        expect(h.store.credential, h.server.credentials.last);
        expect(h.store.credential, isNot(oldCredential));
        expect(h.store.pendingCredential, isNull);
        expect(h.shop.launches, 1);
      });
    }

    for (final failure in <ApiFailure>[
      refusal(503),
      networkDown,
      refusal(409, 'account_login_required'),
      refusal(403, 'account_login_required'),
    ]) {
      test('is kept after ${failure.statusCode} ${failure.code}', () async {
        final h = await visitor();
        await h.controller.signOut();
        h.store.credential = oldCredential;
        h.server.down['guest'] = failure;
        expect(await buy(h), isFalse);
        expect(h.server.credentials, [oldCredential]);
        expect(h.store.credential, oldCredential);
        expect(h.store.pendingCredential, isNull);
        expect(h.shop.launches, 0);
      });
    }

    test('survives a network filter that refuses every request', () async {
      final h = AccountsHarness()..keepOldCredential();
      h.server.down['guest'] = refusal(403);
      await started(h);
      expect(await buy(h), isFalse);
      expect(h.server.credentials, hasLength(2));
      expect(h.store.credential, oldCredential);
      expect(h.store.pendingCredential, isNull);

      h.server.down.clear();
      expect(await buy(h), isTrue);
      expect(h.server.credentials, [oldCredential]);
      expect(h.store.credential, oldCredential);
      expect(h.shop.launches, 1);
    });

    test('is replaced by the guest whose answer was lost', () async {
      final h = AccountsHarness()..keepOldCredential();
      h.server.refusedCredentials[oldCredential] = refusal(404);
      await started(h);
      h.server.loseGuestAnswer = true;
      expect(await buy(h), isFalse);
      final lost = h.server.credentials.last;
      expect(h.store.credential, oldCredential);
      expect(h.store.pendingCredential, lost);

      expect(await buy(h), isTrue);
      expect(h.server.credentials, [oldCredential, lost]);
      expect(h.server.guests.keys, [lost]);
      expect(h.store.credential, lost);
      expect(h.store.pendingCredential, isNull);
    });

    test('does not stay stuck on a pending credential refused too', () async {
      final h = AccountsHarness()..keepOldCredential();
      h.store.pendingCredential = 'pending-credential';
      h.server.refusedCredentials
        ..[oldCredential] = refusal(401)
        ..['pending-credential'] = refusal(401);
      await started(h);
      expect(await buy(h), isFalse);
      expect(h.server.credentials, [oldCredential, 'pending-credential']);
      expect(await buy(h), isTrue);
      expect(h.shop.launches, 1);
    });

    test('works again after a deletion whose answer was lost and a '
        'relaunch', () async {
      final h = await started(AccountsHarness.guest());
      h.server.down['deletion'] = _timeout;
      await h.controller.requestAccountDeletion(h.controller.sessionIdentity!);
      // The server deleted the guest and revoked its session.
      h.server.sessions.clear();
      h.server.refusedCredentials[oldCredential] = unauthorized;
      h.store.refuseRenewal = true;
      await h.relaunch();
      expect(h.controller.isSignedIn, isFalse);
      expect(h.store.credential, oldCredential);

      expect(await buy(h), isTrue);
      expect(h.shop.launches, 1);
      expect(h.store.credential, isNot(oldCredential));
    });
  });

  group('receipt whose owner opens no account any more', () {
    Future<AccountsHarness> visitor(String code) async {
      final h = AccountsHarness();
      h.shop.owned = [storePurchase('1')];
      h.server.down['guest-restore'] = refusal(409, code);
      return started(h);
    }

    Future<void> choosePlan(AccountsHarness h) async {
      await h.controller.billing.loadPlans();
      expect(
        await h.controller.beginGuestPurchase(h.shop.plans.first),
        isFalse,
      );
    }

    Future<void> restore(AccountsHarness h) async =>
        expect(await h.controller.restoreGuestPurchases(), isFalse);

    for (final (name, action) in [
      ('a plan', choosePlan),
      ('the restore', restore),
    ]) {
      test('$name offers the store management, never a payment', () async {
        final h = await visitor('app_store_account_mismatch');
        await action(h);
        expect(h.controller.guestMessageKey, 'billing.playReceiptUnlinked');
        expect(h.controller.canManageUnlinkedGuestReceipt, isTrue);
        expect(h.shop.launches, 0);
        await h.controller.openUnlinkedGuestReceiptManagement();
        expect(h.shop.managementOpened, 1);
      });

      test('$name still asks for the sign-in of a registered owner', () async {
        final h = await visitor('account_login_required');
        await action(h);
        expect(h.controller.guestMessageKey, 'guest.loginRequired');
        expect(h.controller.canManageUnlinkedGuestReceipt, isFalse);
      });
    }
  });
}
