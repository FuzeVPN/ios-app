// Local account fixtures only. No platform, network or StoreKit activity.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';

const _user = 'guest-1';
const _token = 'first-session';
const _email = 'first@example.test';

UserProfile _personal({bool verified = false}) => UserProfile(
  userId: _user,
  email: _email,
  emailVerified: verified,
  hasSessionCapabilities: true,
);

class _Server extends AccountsServer {
  bool loseClaimAndRead = false;
  final claimTokens = <String>[];
  Completer<void>? readBarrier;
  final readStarted = Completer<void>();

  @override
  Future<BillingSubscription> getSubscription(String token) async {
    if (sessions[token]?.userId != _user) throw unauthorized;
    return super.getSubscription(token);
  }

  @override
  Future<UserProfile> me(String token) async {
    final snapshot = await super.me(token);
    final barrier = readBarrier;
    if (barrier != null && !snapshot.isGuest) {
      readBarrier = null;
      readStarted.complete();
      await barrier.future;
    }
    return snapshot;
  }

  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) async {
    claimTokens.add(token);
    final current = sessions[token];
    if (current == null) throw unauthorized;
    if (current.isGuest && email == 'taken@example.test') {
      throw refusal(409, 'email_exists');
    }
    // Same user and original session. A changed address on a second
    // submission returns 409. See store/guest_auth.go:277-282.
    if (!current.isGuest && current.email != email) {
      throw refusal(409, 'account_login_required');
    }
    sessions[token] = _personal();
    if (loseClaimAndRead) {
      loseClaimAndRead = false;
      once['me'] = [networkDown];
      throw const ApiNetworkException(stage: 'http');
    }
    return const GuestClaimResult(
      emailVerified: false,
      verificationEmailSent: true,
    );
  }
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('audit9 guest', () {
    late _Server api;
    late AccountsStore store;
    late VpnAppController controller;
    late session.SessionTunnel tunnel;
    late DateTime clock;
    var offers = 0;

    setUp(() async {
      offers = 0;
      clock = DateTime.utc(2090);
      api = _Server()
        ..subscription = activeSubscription
        ..guests[oldCredential] = _user
        ..sessions[_token] = guestProfile(_user, canUseVpn: true);
      store = AccountsStore()
        ..credential = oldCredential
        ..autoResume = true
        ..session = AuthSession(
          accessToken: _token,
          expiresAt: clock.add(const Duration(hours: 1)),
          serverClock: () => clock,
        );
      tunnel = session.SessionTunnel();
      controller = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: session.SessionPreferences(),
        tunnel: tunnel,
        billingGateway: AppStoreGateway(),
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });
      await controller.initialize();
      await pumpEventQueue();
      expect(controller.canSubmitGuestClaim, isTrue);
      expect(controller.canShowHome, isTrue);
      expect(controller.isConnected, isFalse);
    });

    Future<bool> claim([String email = _email]) => controller.claimGuestAccount(
      email: email,
      password: 'fixture-password',
      onCredentialsAccepted: () => offers++,
    );

    for (final changed in [false, true]) {
      test(
        'G1 personal profile after lost claim, changed email=$changed',
        () async {
          api.loseClaimAndRead = true;
          expect(await claim(), isFalse);
          expect(offers, 0);
          expect(controller.canSubmitGuestClaim, isTrue);
          expect(controller.guestMessageKey, 'guest.claimError');
          final accepted = await claim(changed ? 'other@example.test' : _email);
          expect(accepted, !changed);
          expect(offers, changed ? 0 : 1);
          expect(controller.profile?.email, _email);
          expect(controller.profile?.canManageAccount, isTrue);
          expect(controller.profile?.profileRedacted, isFalse);
          expect(controller.token, _token);
          expect(
            (
              controller.guestMessageKey == 'guest.loginRequired',
              store.credential != null,
              store.autoResume,
            ),
            (false, false, false),
          );
        },
      );
    }

    for (final overlap in [false, true]) {
      test(
        'G2 email confirmation during claim profile read, overlap=$overlap',
        () async {
          final barrier = Completer<void>();
          if (overlap) api.readBarrier = barrier;
          final submitted = claim();
          if (overlap) {
            await api.readStarted.future.timeout(const Duration(seconds: 2));
          } else {
            expect(await submitted, isTrue);
          }
          controller.onAppPaused();
          api.sessions[_token] = _personal(verified: true);
          await controller.onAppResumed();
          await pumpEventQueue();
          expect(controller.profile?.emailVerified, isTrue);
          expect(controller.mayNeedEmailVerification, isFalse);
          barrier.complete();
          expect(await submitted, isTrue);
          await pumpEventQueue();
          expect(offers, 1);
          expect(
            (
              controller.profile?.emailVerified,
              controller.mayNeedEmailVerification,
            ),
            (true, false),
          );
        },
      );
    }

    for (final resume in [true, false]) {
      test(
        'G3 conversion across token expiry, resume before retry=$resume',
        () async {
          clock = clock.add(const Duration(hours: 1));
          api.sessions.clear();
          // A 401 before any conversion is certain. The guest credential still
          // opens its original account. Only an explicit retry is needed.
          final firstResult = await claim();
          if (resume) await controller.onAppResumed();
          final success = firstResult || await claim();
          await pumpEventQueue();
          expect(
            success,
            isTrue,
            reason:
                'claims=${api.claimTokens}, renewals=${api.count("guest")}, '
                'message=${controller.guestMessageKey}',
          );
          expect(controller.profile?.email, _email);
          expect(offers, 1);
        },
      );
    }

    test('G3 a server-only expiry renews without repeating the form', () async {
      api.sessions.clear();
      expect(await claim(), isFalse);
      expect(api.claimTokens, [_token]);
      expect(api.count('guest'), 1);
      expect(controller.token, isNot(_token));
      expect(offers, 0);
      expect(await claim(), isTrue);
      expect(api.claimTokens, [_token, controller.token]);
      expect(offers, 1);
    });

    test('G4 a converted guest keeps the VPN stop while it is live', () async {
      clock = clock.add(const Duration(hours: 1));
      tunnel.state = session.connectedAt(session.frankfurt);
      api.sessions.clear();
      api.refusedCredentials[oldCredential] = refusal(
        409,
        'account_login_required',
      );
      await controller.onAppResumed();
      await controller.onAppResumed();
      expect(controller.isConnected, isTrue);
      expect(controller.canSubmitGuestClaim, isFalse);
      expect(controller.guestMessageKey, 'guest.loginRequired');
      expect(api.count('guest'), 1);
      expect(tunnel.disconnectCalls, 0);
      expect(store.causes, isEmpty);
      tunnel.state = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
      await controller.onAppResumed();
      expect(controller.isSignedIn, isFalse);
      expect(store.autoResume, isFalse);
      expect(api.count('guest'), 1);
    });

    for (final read in ['refresh', 'claim', 'billing', 'billing twice']) {
      test('G5 guest deletion doubt after successful read via $read', () async {
        if (read == 'billing twice') {
          // Account tab has already displayed the entitlement before the 503.
          await controller.billing.refreshSubscription();
          await pumpEventQueue();
          expect(controller.billing.subscription?.hasAccess, isTrue);
        }
        api.once['deletion'] = [refusal(503)];
        await controller.requestAccountDeletion(controller.sessionIdentity!);
        expect(controller.notice?.messageKey, 'account.deletionFailed');
        expect(controller.isSignedIn, isTrue);
        final before = api.calls.length;
        switch (read) {
          case 'refresh':
            expect(await controller.refreshGuestAccount(), isTrue);
          case 'claim':
            expect(await claim('taken@example.test'), isFalse);
            expect(controller.guestMessageKey, 'guest.emailExists');
          case 'billing' || 'billing twice':
            await controller.billing.refreshSubscription();
            expect(controller.billing.subscription?.hasAccess, isTrue);
        }
        await pumpEventQueue();
        final reads = api.calls.skip(before).toList();
        expect(
          reads,
          contains(read.startsWith('billing') ? 'subscription' : 'me'),
        );
        expect(controller.profile?.userId, _user);
        expect(controller.profile?.isGuest, isTrue);
        // Same end as audit5_comptes_account_test.dart:139-158. This later
        // refusal is unrelated to the 503, as the read above succeeded.
        api.sessions.clear();
        api.refusedCredentials[oldCredential] = unauthorized;
        store.refuseRenewal = true;
        await controller.refreshDevices();
        await pumpEventQueue();
        expect(controller.isSignedIn, isFalse);
        expect(
          (
            controller.notice?.messageKey ==
                'account.deletionProbablyProcessed',
            store.credential == oldCredential,
            store.autoResume,
            store.purges.isEmpty,
          ),
          (false, true, true, true),
          reason:
              'reads=$reads, ends=${store.causes}, '
              'purges=${store.purges}',
        );
      });
    }

    for (final converted in [false, true]) {
      test(
        'G4 expired guest, revoke vs remote claim, converted=$converted',
        () async {
          clock = clock.add(const Duration(hours: 1));
          api.sessions.clear();
          api.refusedCredentials[oldCredential] = converted
              ? refusal(409, 'account_login_required')
              : unauthorized;
          api.down['subscription'] = unauthorized;
          await controller.onAppResumed();
          await controller.connect();
          await controller.connect();
          await pumpEventQueue();
          expect(controller.isConnected, isFalse);
          expect(
            controller.isSignedIn,
            isFalse,
            reason:
                'renewals=${api.count("guest")}, '
                'guest=${controller.guestMessageKey}, '
                'notice=${controller.notice?.messageKey}, '
                'can submit=${controller.canSubmitGuestClaim}',
          );
        },
      );
    }
  });
}
