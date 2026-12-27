import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/public_links.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

const _monthly = PlaySubscriptionPlan(
  productId: 'premium',
  basePlanId: 'monthly',
  offerToken: 'onboarding-offer',
  formattedPrice: '4,99 €',
  currencyCode: 'EUR',
  billingPeriod: 'P1M',
  priceAmountMicros: 4990000,
);
const _inactive = BillingSubscription(status: 'inactive', hasAccess: false);
final _active = BillingSubscription(
  status: 'active',
  hasAccess: true,
  provider: 'google_play',
  expiresAt: DateTime.utc(2099),
);
const _pendingPurchase = PlayPurchase(
  productId: 'premium',
  purchaseToken: 'onboarding-purchase',
  state: 'pending',
  obfuscatedAccountId: 'onboarding-owner',
  acknowledged: false,
);
const _paidPurchase = PlayPurchase(
  productId: 'premium',
  purchaseToken: 'onboarding-purchase',
  state: 'purchased',
  obfuscatedAccountId: 'onboarding-owner',
  acknowledged: false,
);

const _password = 'account-password';

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  Future<_Harness> mountAccount(
    WidgetTester tester, {
    bool activated = false,
    bool registered = false,
    _Store? store,
  }) async {
    final h = _Harness(store: store);
    addTearDown(h.dispose);
    await tester.binding.setSurfaceSize(const Size(430, 2800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    h.store.session = AuthSession(
      accessToken: 'onboarding-token',
      expiresAt: DateTime.utc(2099),
    );
    if (!registered) {
      h.store.credential = 'saved-credential';
      h.store.autoResume = true;
    }
    if (activated) h.store.admittedUsers.add('onboarding-guest');
    h.api.canUseVpn = activated;
    h.api.registered = registered;
    await h.mount(tester);
    if (registered || activated) {
      await tester.tap(find.text('Compte'));
      await tester.pumpAndSettle();
    } else {
      _expectWelcome(tester);
    }
    return h;
  }

  for (final account in ['checkout', 'active guest', 'registered']) {
    testWidgets('iOS deletion from $account requires server acceptance', (
      tester,
    ) async {
      final h = await mountAccount(
        tester,
        activated: account == 'active guest',
        registered: account == 'registered',
      );
      await _tap(tester, 'delete-account');
      await _tap(tester, 'delete-account-cancel');
      expect(h.api.deletions, isEmpty);
      expect(h.controller.isSignedIn, isTrue);
      h.api.refuseDeletion = true;
      await _tap(tester, 'delete-account');
      if (h.api.registered) await _typePassword(tester);
      await _tap(tester, 'delete-account-continue');
      await tester.pumpAndSettle();
      expect(h.api.deletions, ['onboarding-token']);
      expect(h.controller.notice?.messageKey, 'account.deletionFailed');
      expect(h.store.session, isNotNull);
      expect(h.store.clearCalls, 0);
      // A refused deletion keeps the account's local scope.
      expect(h.store.events, isEmpty);
      if (!h.api.registered) expect(h.store.credential, isNotNull);
      // The refusal is said over the page.
      expect(
        find.byKey(const ValueKey('delete-account-failure')),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Fermer'));
      await tester.pumpAndSettle();
      h.api.refuseDeletion = false;
      await _tap(tester, 'delete-account');
      if (h.api.registered) await _typePassword(tester);
      await _tap(tester, 'delete-account-continue');
      await tester.pumpAndSettle();
      expect(h.api.deletions, ['onboarding-token', 'onboarding-token']);
      expect(h.controller.notice?.messageKey, 'account.deletionAccepted');
      expect(h.store.clearCalls, 1);
      expect(h.store.credential, isNull);
      expect(h.store.autoResume, isFalse);
      expect(h.store.session, isNull);
      // The account's keys and device binding are purged before the end.
      expect(h.store.events, _purgedThenEnded(_userOf(h)));
      _expectWelcome(tester);
      expect(find.byKey(const ValueKey('delete-account')), findsNothing);
    }, variant: ios);
  }

  // The accepted deletion purges the whole local scope of
  // the account (VPN identities, device binding, pending location
  // migration) while its session still exists, then ends the session.
  for (final registered in [false, true]) {
    testWidgets('iOS accepted deletion purges the account identity and device '
        '(registered: $registered)', (tester) async {
      final h = await mountAccount(tester, registered: registered);
      h.controller.currentDeviceId = 'deleted-device';
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'account.deletionAccepted');
      expect(h.controller.isSignedIn, isFalse);
      expect(h.controller.currentDeviceId, isNull);
      expect(
        h.store.events,
        _purgedThenEnded(_userOf(h), deviceId: 'deleted-device'),
      );
    }, variant: ios);
  }

  // A bridge that receives end causes is also sent the
  // account deletion: native code then erases the account's whole scope with
  // its session. A refused deletion or a sign-out never sends it.
  for (final registered in [false, true]) {
    testWidgets('iOS persists the deletion cause before ending the session '
        '(registered: $registered)', (tester) async {
      final store = _CauseRenewingStore();
      final h = await mountAccount(
        tester,
        registered: registered,
        store: store,
      );
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(store.logoutReasons, [
        registered ? SessionEndCause.deletedAccount : SessionEndCause.deletedGuest,
      ]);
      expect(store.causes.first, SessionEndCause.deletedAccount);
    }, variant: ios);

    testWidgets('iOS accepted deletion sends the account deletion cause '
        '(registered: $registered)', (tester) async {
      final store = _CauseStore();
      final h = await mountAccount(
        tester,
        registered: registered,
        store: store,
      );
      h.api.refuseDeletion = true;
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'account.deletionFailed');
      expect(h.controller.isSignedIn, isTrue);
      expect(store.causes, isEmpty);
      h.api.refuseDeletion = false;
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'account.deletionAccepted');
      expect(h.controller.isSignedIn, isFalse);
      expect(store.causes, [
        SessionEndCause.deletedAccount,
        registered ? SessionEndCause.voluntary : SessionEndCause.deletedGuest,
      ]);
      if (!registered) expect(store.credential, isNull);
    }, variant: ios);
  }

  for (final registered in [false, true]) {
    testWidgets('iOS sign-out never sends the account deletion cause '
        '(registered: $registered)', (tester) async {
      final store = _CauseStore();
      final h = await mountAccount(
        tester,
        registered: registered,
        store: store,
      );
      await h.controller.signOut();
      await tester.pumpAndSettle();
      expect(h.controller.isSignedIn, isFalse);
      expect(store.causes, [SessionEndCause.voluntary]);
    }, variant: ios);
  }

  for (final registered in [false, true]) {
    testWidgets('iOS deletion probably processed sends the account deletion '
        'cause (registered: $registered)', (tester) async {
      final _SendsCauses store = registered
          ? _CauseRenewingStore()
          : _CauseStore();
      final h = await mountAccount(
        tester,
        registered: registered,
        store: store,
      );
      h.api.deletionFailure = const ApiNetworkException(stage: 'http');
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'account.deletionFailed');
      expect(store.causes, isEmpty);
      h.api.deletionFailure = null;
      h.api.accountDeleted = true;
      if (store is _CauseRenewingStore) {
        store.refusal = SessionRenewalError.refreshExpired;
      }
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(
        h.controller.notice?.messageKey,
        'account.deletionProbablyProcessed',
      );
      expect(h.controller.isSignedIn, isFalse);
      expect(store.causes, [
        SessionEndCause.deletedAccount,
        registered ? SessionEndCause.voluntary : SessionEndCause.deletedGuest,
      ]);
    }, variant: ios);
  }

  // A guest renewal refused after a lost deletion answer ends the session as
  // that deletion; without one it stays an expiry, which keeps the scope.
  for (final lost in [true, false]) {
    testWidgets('iOS guest refresh sends the account deletion cause only '
        'after a lost deletion answer ($lost)', (tester) async {
      final store = _CauseStore();
      final h = await mountAccount(tester, store: store);
      if (lost) {
        h.api.deletionFailure = const ApiNetworkException(
          code: 'network_timeout',
        );
        await h.requestDeletion();
        await tester.pumpAndSettle();
        expect(store.causes, isEmpty);
      }
      h.api.accountDeleted = true;
      await h.controller.refreshGuestAccount();
      await tester.pumpAndSettle();
      expect(h.controller.isSignedIn, isFalse);
      if (lost) {
        expect(store.causes, [
          SessionEndCause.deletedAccount,
          SessionEndCause.deletedGuest,
        ]);
      } else {
        expect(store.causes, isNotEmpty);
        expect(store.causes, isNot(contains(SessionEndCause.deletedAccount)));
        expect(store.causes, isNot(contains(SessionEndCause.deletedGuest)));
        expect(store.causes, isNot(contains(SessionEndCause.voluntary)));
      }
    }, variant: ios);
  }

  // A refused identity purge is retried once the device binding is cleared,
  // with no expected device; a binding stored natively that differs from
  // the captured one also loses its pending location migration.
  for (final registered in [false, true]) {
    testWidgets('iOS deletion retries a refused identity purge after clearing '
        'the device (registered: $registered)', (tester) async {
      final h = await mountAccount(tester, registered: registered);
      h.controller.currentDeviceId = 'deleted-device';
      h.store.storedDevice = 'stored-device';
      h.tunnel.clearIdentityFailures = 1;
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'account.deletionAccepted');
      expect(h.controller.isSignedIn, isFalse);
      expect(h.store.events, [
        'clearAccountIdentity:${_userOf(h)}:deleted-device',
        'clearCurrentDeviceId:${_userOf(h)}',
        'clearAccountIdentity:${_userOf(h)}:null',
        'clearLocationMigration:${_userOf(h)}:deleted-device',
        'clearLocationMigration:${_userOf(h)}:stored-device',
        'clearSession',
      ]);
      expect(h.tunnel.clearIdentityFailures, 0);
    }, variant: ios);
  }

  for (final registered in [false, true]) {
    testWidgets('iOS deletion still ends the session when the local purge '
        'fails (registered: $registered)', (tester) async {
      final h = await mountAccount(tester, registered: registered);
      h.controller.currentDeviceId = 'deleted-device';
      h.tunnel.clearIdentityFailures = 2;
      h.store.failClearDevice = true;
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'account.deletionAccepted');
      expect(h.controller.isSignedIn, isFalse);
      expect(h.controller.sessionTermination, isNull);
      expect(h.store.session, isNull);
      expect(h.store.clearCalls, 1);
      // Without a cleared binding the identity purge is not retried, but the
      // migration of the captured device is still removed.
      expect(h.store.events, [
        'clearAccountIdentity:${_userOf(h)}:deleted-device',
        'clearCurrentDeviceId:${_userOf(h)}',
        'clearLocationMigration:${_userOf(h)}:deleted-device',
        'clearSession',
      ]);
      _expectWelcome(tester);
    }, variant: ios);
  }

  for (final registered in [false, true]) {
    testWidgets('iOS deletion ends the session when the retried identity '
        'purge fails again (registered: $registered)', (tester) async {
      final h = await mountAccount(tester, registered: registered);
      h.controller.currentDeviceId = 'deleted-device';
      h.tunnel.clearIdentityFailures = 2;
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'account.deletionAccepted');
      expect(h.controller.isSignedIn, isFalse);
      expect(h.controller.sessionTermination, isNull);
      expect(h.store.clearCalls, 1);
      expect(h.store.events, [
        'clearAccountIdentity:${_userOf(h)}:deleted-device',
        'clearCurrentDeviceId:${_userOf(h)}',
        'clearAccountIdentity:${_userOf(h)}:null',
        'clearLocationMigration:${_userOf(h)}:deleted-device',
        'clearSession',
      ]);
      _expectWelcome(tester);
    }, variant: ios);
  }

  for (final sameGuest in [true, false]) {
    testWidgets(
      'iOS deletion renews a 401 only for the same guest ($sameGuest)',
      (tester) async {
        final h = await mountAccount(tester);
        h.api.expiredToken = true;
        h.api.renewedUser = sameGuest ? 'onboarding-guest' : 'other-guest';
        await h.requestDeletion();
        await tester.pumpAndSettle();
        expect(h.api.createdCredentials, ['saved-credential']);
        expect(h.api.deletions, [
          'onboarding-token',
          if (sameGuest) 'renewed-token',
        ]);
        expect(h.controller.isSignedIn, !sameGuest);
        expect(h.store.clearCalls, sameGuest ? 1 : 0);
        expect(_purges(h), sameGuest ? _purged('onboarding-guest') : isEmpty);
        expect(
          h.controller.notice?.messageKey,
          sameGuest ? 'account.deletionAccepted' : 'account.deletionFailed',
        );
      },
      variant: ios,
    );
  }

  // The server recorded the request but its answer was lost.
  // The retry meets a revoked session: it ends it as probably processed and
  // purges the guest credentials instead of failing again.
  for (final registered in [false, true]) {
    testWidgets('iOS deletion after a lost answer ends a revoked session '
        '(registered: $registered)', (tester) async {
      // A registered session is renewable: native code refuses its renewal.
      final renewing = _RenewingStore();
      final h = await mountAccount(
        tester,
        registered: registered,
        store: registered ? renewing : null,
      );
      h.api.deletionFailure = const ApiNetworkException(stage: 'http');
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'account.deletionFailed');
      expect(h.controller.isSignedIn, isTrue);
      expect(h.store.clearCalls, 0);
      h.api.deletionFailure = null;
      h.api.accountDeleted = true;
      renewing.refusal = SessionRenewalError.refreshExpired;
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.api.deletions, ['onboarding-token', 'onboarding-token']);
      expect(
        h.api.createdCredentials,
        registered ? isEmpty : ['saved-credential'],
      );
      if (registered) expect(renewing.forcedRenewals, ['onboarding-token']);
      expect(
        h.controller.notice?.messageKey,
        'account.deletionProbablyProcessed',
      );
      expect(h.controller.isSignedIn, isFalse);
      expect(h.store.session, isNull);
      expect(h.store.clearCalls, 1);
      expect(h.store.credential, isNull);
      expect(h.store.autoResume, isFalse);
      expect(h.controller.guestMessageKey, isNull);
      expect(h.store.events, _purgedThenEnded(_userOf(h)));
      _expectWelcome(tester);
    }, variant: ios);
  }

  for (final (name, earlier) in <(String, List<Object>)>[
    ('without an earlier request', const []),
    (
      'after a failure before sending',
      const [ApiNetworkException(stage: 'connect')],
    ),
    (
      'after an explicit answer',
      const [
        ApiNetworkException(stage: 'http'),
        ApiException(statusCode: 403, errorCode: 'forbidden'),
      ],
    ),
  ]) {
    testWidgets('iOS deletion refused for a revoked guest fails $name', (
      tester,
    ) async {
      final h = await mountAccount(tester);
      for (final failure in earlier) {
        h.api.deletionFailure = failure;
        await h.requestDeletion();
        await tester.pumpAndSettle();
        expect(h.controller.notice?.messageKey, 'account.deletionFailed');
      }
      h.api.deletionFailure = null;
      h.api.accountDeleted = true;
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.api.deletions, hasLength(earlier.length + 1));
      expect(h.api.createdCredentials, ['saved-credential']);
      expect(h.controller.notice?.messageKey, 'account.deletionFailed');
      expect(h.controller.isSignedIn, isTrue);
      expect(h.store.clearCalls, 0);
      expect(h.store.credential, 'saved-credential');
      expect(h.store.events, isEmpty);
    }, variant: ios);
  }

  // Only an explicit refusal of a renewable session's refresh token counts:
  // a classic session, a temporary failure or the same access keep the 401.
  for (final (name, refusal, renewable)
      in <(String, SessionRenewalError?, bool)>[
        ('a classic session', null, false),
        ('a renewal unavailable', SessionRenewalError.unavailable, true),
        ('a renewal returning the same access', null, true),
      ]) {
    testWidgets('iOS deletion of a revoked registered account fails '
        'after a lost answer with $name', (tester) async {
      final renewing = _RenewingStore();
      final h = await mountAccount(
        tester,
        registered: true,
        store: renewable ? renewing : null,
      );
      h.api.deletionFailure = const ApiNetworkException(stage: 'http');
      await h.requestDeletion();
      await tester.pumpAndSettle();
      h.api.deletionFailure = null;
      h.api.accountDeleted = true;
      renewing.refusal = refusal;
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.api.deletions, ['onboarding-token', 'onboarding-token']);
      expect(
        renewing.forcedRenewals,
        renewable ? ['onboarding-token'] : <String?>[],
      );
      expect(h.controller.notice?.messageKey, 'account.deletionFailed');
      expect(h.controller.isSignedIn, isTrue);
      expect(h.store.clearCalls, 0);
      expect(h.store.session, isNotNull);
      expect(h.store.events, isEmpty);
    }, variant: ios);
  }

  // A lost answer, then any guest request meets the revoked session first:
  // its refused renewal ends the session as the deletion, not as an expiry.
  for (final lost in [true, false]) {
    testWidgets('iOS guest refresh after a lost deletion answer purges the '
        'guest ($lost)', (tester) async {
      final h = await mountAccount(tester);
      if (lost) {
        h.api.deletionFailure = const ApiNetworkException(
          code: 'network_timeout',
        );
        await h.requestDeletion();
        await tester.pumpAndSettle();
        expect(h.controller.notice?.messageKey, 'account.deletionFailed');
      }
      h.api.accountDeleted = true;
      await h.controller.refreshGuestAccount();
      await tester.pumpAndSettle();
      expect(h.api.createdCredentials, ['saved-credential']);
      expect(h.controller.isSignedIn, isFalse);
      expect(h.store.clearCalls, 1);
      expect(h.store.session, isNull);
      if (lost) {
        expect(
          h.controller.notice?.messageKey,
          'account.deletionProbablyProcessed',
        );
        expect(h.store.credential, isNull);
        expect(h.store.autoResume, isFalse);
        // The probable deletion purges the guest's scope too.
        expect(h.store.events, _purgedThenEnded('onboarding-guest'));
        _expectWelcome(tester);
      } else {
        // Without a lost deletion answer this stays an expiry: recovery kept.
        expect(
          h.controller.notice?.messageKey,
          isNot('account.deletionProbablyProcessed'),
        );
        expect(h.store.credential, 'saved-credential');
        expect(_purges(h), isEmpty);
      }
    }, variant: ios);
  }

  // After a lost deletion answer of a registered account,
  // its revoked session meets a refused renewal outside the deletion dialog
  // (a 401 to any request, a return to the foreground). The session ends as
  // that deletion, with its scope purged; without a lost answer the same
  // refusal stays an expiry, which keeps the scope.
  for (final path in ['a refused request', 'a return to the foreground']) {
    for (final lost in [true, false]) {
      testWidgets('iOS registered session refused after $path ends as the '
          'deletion only after a lost answer ($lost)', (tester) async {
        final store = _CauseRenewingStore();
        final h = await mountAccount(tester, registered: true, store: store);
        h.controller.currentDeviceId = 'deleted-device';
        if (lost) {
          h.api.deletionFailure = const ApiNetworkException(
            code: 'network_timeout',
          );
          await h.requestDeletion();
          await tester.pumpAndSettle();
          expect(h.controller.notice?.messageKey, 'account.deletionFailed');
          expect(h.controller.isSignedIn, isTrue);
          expect(store.causes, isEmpty);
          expect(store.events, isEmpty);
        }
        // The server deleted the account and revoked its sessions.
        h.api.devicesRevoked = true;
        if (path == 'a refused request') {
          store.refusal = SessionRenewalError.unauthorized;
          await h.controller.refreshDevices();
          expect(store.forcedRenewals, ['onboarding-token']);
        } else {
          store.freshRefusal = SessionRenewalError.unauthorized;
          await h.controller.onAppResumed();
        }
        await tester.pumpAndSettle();
        expect(h.controller.isSignedIn, isFalse);
        expect(store.session, isNull);
        if (lost) {
          expect(
            h.controller.notice?.messageKey,
            'account.deletionProbablyProcessed',
          );
          expect(store.causes, [
            SessionEndCause.deletedAccount,
            SessionEndCause.voluntary,
          ]);
          // The account's keys and device binding are purged before the end.
          expect(
            store.events,
            [
              ..._purgedThenEnded(
                'registered-user',
                deviceId: 'deleted-device',
              ),
              // One end per cause: the deletion, then the voluntary end.
              'clearSession',
            ],
          );
          _expectWelcome(tester);
        } else {
          expect(
            h.controller.notice?.messageKey,
            isNot('account.deletionProbablyProcessed'),
          );
          expect(store.causes, contains(SessionEndCause.expired));
          expect(
            store.causes,
            isNot(contains(SessionEndCause.deletedAccount)),
          );
          expect(_purges(h), isEmpty);
        }
      }, variant: ios);
    }
  }

  testWidgets(
    'iOS deletion retries a failed local cleanup without resending the request',
    (tester) async {
      final h = await mountAccount(tester);
      h.store.pendingCredential = 'pending-credential';
      h.store.failClearCredentials = true;
      await h.requestDeletion();
      await tester.pumpAndSettle();
      expect(h.controller.sessionTermination?.sessionCleared, isFalse);
      expect(h.store.credential, isNotNull);
      h.store.failClearCredentials = false;
      await h.controller.retrySessionTermination();
      await tester.pumpAndSettle();
      expect(h.api.deletions, ['onboarding-token']);
      expect(h.controller.sessionTermination, isNull);
      expect(h.store.credential, isNull);
      expect(h.store.pendingCredential, isNull);
      // The retry completes the end without a second purge.
      expect(_purges(h), _purged('onboarding-guest'));
      _expectWelcome(tester);
    },
    variant: ios,
  );

  testWidgets('iOS deletion is bound to the confirmed session only', (
    tester,
  ) async {
    final h = await mountAccount(tester);
    final controller = h.controller;
    final session = controller.sessionIdentity!;
    h.api.deletionPending = Completer<void>();
    await controller.requestAccountDeletion(Object());
    expect(h.api.deletions, isEmpty);
    final first = controller.requestAccountDeletion(session);
    await controller.requestAccountDeletion(session);
    expect(h.api.deletions, ['onboarding-token']);
    await controller.signOut();
    h.api.deletionPending!.complete();
    await first;
    await tester.pumpAndSettle();
    expect(h.store.clearCalls, 1);
    expect(controller.notice, isNull);
    // A late acceptance after a sign-out purges nothing.
    expect(h.store.events, ['clearSession']);
  }, variant: ios);

  testWidgets('iOS deletion shows only the actual subscription manager', (
    tester,
  ) async {
    final h = await mountAccount(tester, registered: true);
    for (final (provider, host, brand) in [
      ('app_store', 'apps.apple.com', 'App Store'),
      ('google_play', 'play.google.com', 'Google Play'),
      // App Review 3.1.1: the web provider keeps its text without a link.
      ('sumup', null, 'site FuzeVPN'),
      ('other', null, null),
      (null, null, null),
    ]) {
      h.controller.billing.subscription = provider == null
          ? null
          : BillingSubscription(
              status: 'active',
              hasAccess: true,
              provider: provider,
            );
      await _tap(tester, 'delete-account');
      final dialog = find.byKey(const ValueKey('delete-account-warning'));
      expect(dialog, findsOneWidget);
      for (final name in ['App Store', 'Google Play', 'site FuzeVPN']) {
        expect(
          find.descendant(of: dialog, matching: find.textContaining(name)),
          name == brand ? findsOneWidget : findsNothing,
        );
      }
      expect(PublicLinks.subscriptionManager(provider)?.host, host);
      expect(
        find.descendant(of: dialog, matching: find.byType(OutlinedButton)),
        host == null ? findsNothing : findsOneWidget,
      );
      await _tap(tester, 'delete-account-cancel');
    }
  }, variant: ios);

  test('the web subscription portal is linked only outside iOS', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(PublicLinks.subscriptionManager('sumup'), isNull);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(PublicLinks.subscriptionManager('sumup')?.host, 'app.fuzevpn.com');
  });

  testWidgets('Start then Back preserves the initial welcome and label', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _tap(tester, 'welcome-start');
    expect(find.byType(SubscriptionPaywallPage), findsOneWidget);
    await _back(tester);
    _expectWelcome(tester);
    expect(h.api.createdCredentials, isEmpty);
    expect(h.store.credential, isNull);
  });

  testWidgets('Sign in then Back leaves Start unchanged and creates no guest', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _tap(tester, 'welcome-sign-in');
    expect(find.byType(AuthenticationPage), findsOneWidget);
    await _back(tester);
    _expectWelcome(tester);
    expect(h.api.createdCredentials, isEmpty);
    expect(h.store.session, isNull);
    expect(h.api.loginCalls, 0);
  });

  testWidgets('empty restoration then Sign in and Back keeps Start unchanged', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _tap(tester, 'welcome-restore');
    expect(h.controller.guestMessageKey, 'billing.restoreEmpty');
    _expectWelcome(tester);
    await _tap(tester, 'welcome-sign-in');
    await _back(tester);
    _expectWelcome(tester);
    expect(h.controller.guestMessageKey, 'billing.restoreEmpty');
    expect(h.api.loginCalls, 0);
  });

  testWidgets(
    'cancelled checkout and Back preserve welcome and resume the same guest on retry',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.mount(tester);
      await _checkout(tester, h);
      final credential = h.store.credential;
      expect(credential, isNotNull);
      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.profile?.userId, 'onboarding-guest');
      expect(h.controller.profile?.canUseVpn, isFalse);
      expect(h.controller.billing.subscription?.hasAccess, isFalse);
      h.gateway.emit(
        const PlayBillingEvent(
          type: 'cancelled',
          obfuscatedAccountId: 'onboarding-owner',
        ),
      );
      await tester.pumpAndSettle();
      expect(h.controller.billing.messageKey, 'billing.cancelled');
      await _back(tester);
      _expectWelcome(tester);
      expect(h.store.session?.accessToken, 'onboarding-token');
      expect(h.store.credential, credential);
      expect(h.store.clearCalls, 0);
      await _checkout(tester, h);
      expect(h.api.createdCredentials, <String>[credential!]);
      expect(h.gateway.openedOwners, <String>[
        'onboarding-owner',
        'onboarding-owner',
      ]);
      expect(h.controller.profile?.userId, 'onboarding-guest');
      h.gateway.emit(
        const PlayBillingEvent(
          type: 'cancelled',
          obfuscatedAccountId: 'onboarding-owner',
        ),
      );
      await tester.pumpAndSettle();
      await _back(tester);
      _expectWelcome(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a cancelled checkout remains at welcome after app restart', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _checkout(tester, h);
    h.gateway.emit(
      const PlayBillingEvent(
        type: 'cancelled',
        obfuscatedAccountId: 'onboarding-owner',
      ),
    );
    await tester.pumpAndSettle();
    final credential = h.store.credential;
    await h.restart(tester);
    _expectWelcome(tester);
    expect(h.controller.isSignedIn, isTrue);
    expect(h.controller.profile?.userId, 'onboarding-guest');
    expect(h.store.credential, credential);
    expect(h.api.createdCredentials, hasLength(1));
  });

  testWidgets(
    'an older expired Play guest with no device or marker resumes Home and persists admission',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.store.session = AuthSession(
        accessToken: 'onboarding-token',
        expiresAt: DateTime.utc(2099),
      );
      h.api.subscription = BillingSubscription(
        status: 'expired',
        hasAccess: false,
        provider: 'google_play',
        expiresAt: DateTime.utc(2020),
      );
      expect(h.store.admittedUsers, isEmpty);
      await h.mount(tester);
      expect(h.controller.currentDeviceId, isNull);
      expect(h.controller.profile?.canUseVpn, isFalse);
      // The fixture does not auto-restore purchases. Read the authoritative
      // subscription explicitly to reconstruct a pre-marker installation.
      await h.controller.billing.loadPlans();
      await tester.pumpAndSettle();
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(WelcomePage), findsNothing);
      expect(h.store.admittedUsers, contains('onboarding-guest'));
      expect(h.api.createdCredentials, isEmpty);
      h.api.subscription = _inactive;
      await h.restart(tester);
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(WelcomePage), findsNothing);
      expect(h.controller.currentDeviceId, isNull);
      expect(h.controller.profile?.canUseVpn, isFalse);
      expect(h.store.clearCalls, 0);
      expect(h.gateway.openedOwners, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'VPN permission alone without an active subscription keeps an unactivated guest at welcome',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.api.canUseVpn = true;
      h.store.session = AuthSession(
        accessToken: 'onboarding-token',
        expiresAt: DateTime.utc(2099),
      );
      await h.mount(tester);
      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.profile?.canUseVpn, isTrue);
      _expectWelcome(tester);
      await h.controller.billing.loadPlans();
      await tester.pumpAndSettle();
      expect(h.controller.billing.subscription?.hasAccess, isFalse);
      _expectWelcome(tester);
      expect(h.store.admittedUsers, isEmpty);
      expect(h.api.createdCredentials, isEmpty);
      expect(h.gateway.openedOwners, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  for (final status in <String>['pending', 'processing']) {
    testWidgets(
      '$status checkout stays at welcome after Back and restart, and cannot launch a second checkout',
      (tester) async {
        final h = _Harness();
        addTearDown(h.dispose);
        await h.mount(tester);
        await _checkout(tester, h);
        h.api.purchaseStatus = status;
        final purchase = status == 'pending' ? _pendingPurchase : _paidPurchase;
        h.gateway.owned = <PlayPurchase>[purchase];
        h.gateway.emit(
          PlayBillingEvent(
            type: 'purchases',
            purchases: <PlayPurchase>[purchase],
          ),
        );
        await tester.pumpAndSettle();
        expect(h.controller.profile?.canUseVpn, isFalse);
        expect(h.controller.billing.subscription?.hasAccess, isFalse);
        await _back(tester);
        _expectWelcome(tester);
        final credential = h.store.credential;
        await h.restart(tester);
        _expectWelcome(tester);
        await _checkout(tester, h);
        expect(h.gateway.openedOwners, <String>['onboarding-owner']);
        expect(h.store.credential, credential);
        expect(h.api.createdCredentials, hasLength(1));
        await _back(tester);
        _expectWelcome(tester);
        expect(tester.takeException(), isNull);
        // End the foreground scenario before the test binding checks timers.
        // Processing deliberately keeps its retry timer while the app is open.
        h.controller.billing.onAppPaused();
      },
    );
  }

  testWidgets(
    'verified payment waits for VPN permission, then opens Home and keeps it after expiration',
    (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.mount(tester);
      await _checkout(tester, h);
      h.api.subscription = _active;
      h.gateway.owned = const <PlayPurchase>[_paidPurchase];
      h.gateway.emit(
        const PlayBillingEvent(
          type: 'purchases',
          purchases: <PlayPurchase>[_paidPurchase],
        ),
      );
      await tester.pumpAndSettle();
      expect(h.controller.billing.subscription?.hasAccess, isTrue);
      expect(h.controller.profile?.canUseVpn, isFalse);
      expect(find.byType(HomeShell, skipOffstage: false), findsNothing);
      expect(find.byKey(const ValueKey('guest-activation')), findsNothing);
      h.api.canUseVpn = true;
      await h.controller.refreshGuestAccount();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('guest-activation')), findsOneWidget);
      await _tap(tester, 'guest-activation-use-vpn');
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(WelcomePage), findsNothing);
      h.api.canUseVpn = false;
      h.api.subscription = BillingSubscription(
        status: 'expired',
        hasAccess: false,
        provider: 'google_play',
        expiresAt: DateTime.utc(2020),
      );
      await h.controller.refreshGuestAccount();
      await h.controller.billing.refreshSubscription();
      await tester.pumpAndSettle();
      expect(h.controller.profile?.canUseVpn, isFalse);
      expect(h.controller.billing.subscription?.hasAccess, isFalse);
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(WelcomePage), findsNothing);
      expect(h.store.clearCalls, 0);
      expect(h.store.admittedUsers, contains('onboarding-guest'));
      // Inactive metadata may no longer expose historical subscription dates.
      // The per-identity admission record still preserves account management.
      h.api.subscription = _inactive;
      await h.restart(tester);
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(WelcomePage), findsNothing);
      expect(h.controller.profile?.canUseVpn, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}

String _userOf(_Harness h) =>
    h.api.registered ? 'registered-user' : 'onboarding-guest';

/// The local purge of a deleted account, as recorded by the doubles.
List<String> _purged(String userId, {String? deviceId}) => [
  'clearAccountIdentity:$userId:$deviceId',
  'clearCurrentDeviceId:$userId',
  if (deviceId != null) 'clearLocationMigration:$userId:$deviceId',
];

List<String> _purgedThenEnded(String userId, {String? deviceId}) => [
  ..._purged(userId, deviceId: deviceId),
  'clearSession',
];

List<String> _purges(_Harness h) => [
  for (final event in h.store.events)
    if (event != 'clearSession') event,
];

void _expectWelcome(WidgetTester tester) {
  expect(find.byType(WelcomePage), findsOneWidget);
  expect(find.byType(HomeShell), findsNothing);
  expect(find.byType(SubscriptionPaywallPage), findsNothing);
  final start = tester.widget<FilledButton>(
    find.byKey(const ValueKey('welcome-start')),
  );
  expect((start.child! as Text).data, 'Démarrer');
  expect(find.text('Voir les formules'), findsNothing);
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  // The native Play sheet owns its own window; the Flutter route shows an
  // indeterminate progress indicator until a callback arrives. Do not wait for
  // that intentionally continuous animation to settle.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _typePassword(WidgetTester tester) => tester.enterText(
  find.byKey(const ValueKey('delete-account-password')),
  _password,
);

Future<void> _back(WidgetTester tester) async {
  // Match Android's system Back independently of the custom app bar artwork.
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _checkout(WidgetTester tester, _Harness h) async {
  await _tap(tester, 'welcome-start');
  expect(find.byType(SubscriptionPaywallPage), findsOneWidget);
  await _tap(tester, 'subscription-plan-monthly');
  await _tap(tester, 'subscription-continue');
  expect(h.controller.isSignedIn, isTrue);
}

class _Harness {
  _Harness({_Store? store}) : store = store ?? _Store() {
    tunnel = _Tunnel(this.store.events);
    controller = _newController();
  }
  final api = _Api();
  final _Store store;
  late final _Tunnel tunnel;
  final gateway = _Gateway();
  late VpnAppController controller;
  VpnAppController _newController() => VpnAppController(
    api: api,
    sessionStore: store,
    preferences: _Preferences(),
    tunnel: tunnel,
    billingApi: api,
    billingGateway: gateway,
  );
  Future<void> mount(WidgetTester tester) async {
    await controller.initialize();
    await tester.pumpWidget(
      FuzeVpnApp(controller: controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
  }

  Future<void> restart(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    controller = _newController();
    await mount(tester);
  }

  /// The confirmed request of the current account.
  Future<void> requestDeletion() => controller.requestAccountDeletion(
    controller.sessionIdentity!,
    password: api.registered ? _password : null,
  );

  void dispose() => controller.dispose();
}

class _Api extends Fake
    implements
        VpnApiRepository,
        GuestApiRepository,
        BillingApiRepository,
        AccountDeletionRepository {
  final deletions = <String>[];
  bool registered = false;
  bool refuseDeletion = false;
  bool expiredToken = false;
  String renewedUser = 'onboarding-guest';
  Completer<void>? deletionPending;
  // Thrown after the request was recorded, as when its answer is lost.
  Object? deletionFailure;
  // The account is gone: its sessions and guest credential are revoked.
  bool accountDeleted = false;
  // The device list refuses the session, as any request after a deletion.
  bool devicesRevoked = false;

  @override
  Future<void> deleteAccount(String token, {required String currentPassword}) {
    expect(registered, isTrue);
    expect(currentPassword, _password);
    return _delete(token);
  }

  @override
  Future<void> requestAccountDeletion(String token) {
    expect(registered, isFalse);
    return _delete(token);
  }

  Future<void> _delete(String token) async {
    deletions.add(token);
    if (accountDeleted || (expiredToken && token == 'onboarding-token')) {
      throw const ApiException(statusCode: 401, errorCode: 'unauthorized');
    }
    if (refuseDeletion) throw StateError('unavailable');
    final failure = deletionFailure;
    if (failure != null) throw failure;
    await deletionPending?.future;
  }

  @override
  Future<void> logout(String token) async {}

  final createdCredentials = <String>[];
  int loginCalls = 0;
  bool canUseVpn = false;
  String purchaseStatus = 'verified';
  BillingSubscription subscription = _inactive;
  @override
  Future<List<Location>> locations() async => const <Location>[];
  @override
  Future<UserProfile> me(String token) async {
    if (accountDeleted) {
      throw const ApiException(statusCode: 401, errorCode: 'unauthorized');
    }
    return _profile(token);
  }

  UserProfile _profile(String token) => registered
      ? const UserProfile(userId: 'registered-user', emailVerified: true)
      : UserProfile(
          userId: token == 'renewed-token' ? renewedUser : 'onboarding-guest',
          identityKind: 'guest',
          hasSessionCapabilities: true,
          profileRedacted: true,
          canManageAccount: false,
          canClaimAccount: true,
          canUseVpn: canUseVpn,
        );
  @override
  Future<DeviceList> listDevices(String token) async {
    if (devicesRevoked) {
      throw const ApiException(statusCode: 401, errorCode: 'unauthorized');
    }
    return const DeviceList(limit: 2, devices: <VpnDevice>[]);
  }
  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    loginCalls++;
    throw StateError('No login was expected');
  }

  @override
  Future<GuestSessionResult> createGuestSession({
    required String guestCredential,
    bool termsAccepted = false,
    bool privacyAccepted = false,
  }) async {
    createdCredentials.add(guestCredential);
    if (accountDeleted) {
      throw const ApiException(statusCode: 401, errorCode: 'unauthorized');
    }
    return GuestSessionResult(
      session: AuthSession(
        accessToken: expiredToken ? 'renewed-token' : 'onboarding-token',
        expiresAt: DateTime.utc(2099),
      ),
      userId: renewedUser,
    );
  }

  @override
  Future<BillingSubscription> getSubscription(String token) async =>
      subscription;
  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async =>
      BillingPurchaseContext(
        obfuscatedAccountId: 'onboarding-owner',
        purchaseAllowed: !subscription.hasAccess,
      );
  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) async => BillingVerification(
    purchaseStatus: purchaseStatus,
    subscription: subscription,
  );
}

class _Store extends Fake
    implements
        SecureSessionStore,
        GuestCredentialStore,
        GuestOnboardingStore,
        GuestSessionRenewalStore {
  bool failClearCredentials = false;
  // Local purges and session ends, in their order.
  final events = <String>[];
  @override
  Future<void> replaceGuestSession(
    AuthSession value, {
    required String userId,
  }) async {
    session = value;
  }

  AuthSession? session;
  String? credential, pendingCredential;
  bool autoResume = false;
  int clearCalls = 0;
  final admittedUsers = <String>{};
  @override
  Future<bool> readGuestOnboardingCompleted({required String userId}) async =>
      admittedUsers.contains(userId);
  @override
  Future<void> writeGuestOnboardingCompleted({required String userId}) async {
    admittedUsers.add(userId);
  }

  @override
  Future<AuthSession?> readSession() async => session;
  @override
  Future<void> writeSession(AuthSession value, {String? userId}) async {
    session = value;
  }

  /// The device binding native code holds, read by a refused purge.
  String? storedDevice;
  bool failClearDevice = false;
  @override
  Future<String?> readCurrentDeviceId({required String userId}) async =>
      storedDevice;
  @override
  Future<void> clearCurrentDeviceId({required String userId}) async {
    events.add('clearCurrentDeviceId:$userId');
    if (failClearDevice) throw StateError('write failed');
  }

  @override
  Future<void> clearLocationMigration({
    required String userId,
    required String deviceId,
  }) async {
    events.add('clearLocationMigration:$userId:$deviceId');
  }

  @override
  Future<String?> readGuestCredential() async => credential;
  @override
  Future<void> writeGuestCredential(String value) async {
    credential = value;
    pendingCredential = null;
  }

  @override
  Future<String?> readPendingGuestCredential() async => pendingCredential;
  @override
  Future<void> writePendingGuestCredential(String value) async {
    pendingCredential = value;
  }

  @override
  Future<bool> readGuestAutoResume() async => autoResume;
  @override
  Future<void> writeGuestAutoResume(bool enabled) async {
    autoResume = enabled;
  }

  @override
  Future<void> clearGuestCredentials() async {
    if (failClearCredentials) throw StateError('write failed');
    credential = pendingCredential = null;
    autoResume = false;
  }

  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) async {
    clearCalls++;
    events.add('clearSession');
    session = null;
    return SessionTerminationResult(
      tunnelStopped: true,
      sessionCleared: true,
      sessionExpired: expired,
    );
  }
}

/// A store whose personal sessions native code renews by refresh token.
class _RenewingStore extends _Store implements SessionRenewalStore {
  final logoutReasons = <SessionEndCause?>[];

  /// Refuses every forced renewal (after a 401) with this error.
  SessionRenewalError? refusal;

  /// Refuses every other renewal (a return to the foreground, an operation)
  /// with this error.
  SessionRenewalError? freshRefusal;
  final forcedRenewals = <String?>[];

  SessionRenewal _current() {
    final value = session;
    if (value == null) {
      throw const SessionRenewalFailure(SessionRenewalError.unauthorized);
    }
    return SessionRenewal(renewable: true, session: value);
  }

  @override
  Future<SessionRenewal> upgradeSession({required String userId}) async =>
      _current();
  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async {
    if (force) {
      forcedRenewals.add(refusedAccessToken);
      final error = refusal;
      if (error != null) throw SessionRenewalFailure(error);
    } else if (freshRefusal case final SessionRenewalError error) {
      throw SessionRenewalFailure(error);
    }
    return _current();
  }

  @override
  Future<bool> logoutSession({
    String? userId,
    String? accessToken,
    SessionEndCause? deletion,
  }) async {
    logoutReasons.add(deletion);
    return false;
  }
}

/// A bridge that receives the cause of each end request, as native code
/// does: a guest deletion also removes the guest credentials.
mixin _SendsCauses on _Store implements SessionEndCauseStore {
  final causes = <SessionEndCause>[];

  @override
  Future<SessionTerminationResult> clearSessionFor(
    SessionEndCause cause,
  ) async {
    causes.add(cause);
    if (cause == SessionEndCause.deletedGuest) await clearGuestCredentials();
    return clearSession(expired: cause == SessionEndCause.expired);
  }
}

class _CauseStore extends _Store with _SendsCauses {}

class _CauseRenewingStore extends _RenewingStore with _SendsCauses {}

class _Preferences extends Fake implements AppPreferenceStore {
  @override
  Future<String?> readThemeMode() async => 'light';
  @override
  Future<String?> readLocale() async => 'fr';
  @override
  Future<String?> readSelectedProtocol() async => 'wireguard';
  @override
  Future<String?> readSelectedLocation() async => null;
  @override
  Future<bool?> readVerificationNeeded({required String userId}) async => false;
  @override
  Future<void> writeVerificationNeeded({
    required String userId,
    required bool value,
  }) async {}
}

class _Tunnel extends Fake implements VpnTunnelGateway {
  _Tunnel(this.events);
  final List<String> events;
  /// The number of identity purges still refused.
  int clearIdentityFailures = 0;
  @override
  Stream<VpnRuntimeState> get states => const Stream.empty();
  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) async {
    events.add('clearAccountIdentity:$accountId:$expectedDeviceId');
    if (clearIdentityFailures > 0) {
      clearIdentityFailures--;
      throw const NativeVpnException('tunnel_stop_failed');
    }
  }

  @override
  Future<VpnRuntimeState> getState() async =>
      const VpnRuntimeState(phase: VpnRuntimePhase.idle);
}

class _Gateway extends Fake implements PlayBillingGateway {
  final _events = StreamController<PlayBillingEvent>.broadcast();
  final openedOwners = <String>[];
  List<PlayPurchase> owned = const <PlayPurchase>[];
  @override
  Stream<PlayBillingEvent> get events => _events.stream;
  void emit(PlayBillingEvent event) => _events.add(event);
  @override
  Future<List<PlaySubscriptionPlan>> queryPlans() async => const [_monthly];
  @override
  Future<List<PlayPurchase>> queryOwnedPurchases() async => owned;
  @override
  Future<void> launchSubscription({
    required PlaySubscriptionPlan plan,
    required String obfuscatedAccountId,
  }) async => openedOwners.add(obfuscatedAccountId);
  @override
  void dispose() {}
}
