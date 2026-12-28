// Synthetic accounts only. No platform or external service.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';

const _user = 'guest-1';
const _token = 'first-session';
const _email = 'first@example.test';
const _first = 'fixture-password';
const _second = 'fixture-second-password';
const _required = ApiException(
  statusCode: 409,
  errorCode: 'account_login_required',
);

UserProfile _personal({bool verified = false}) => UserProfile(
  userId: _user,
  email: _email,
  emailVerified: verified,
  hasSessionCapabilities: true,
);

class _Server extends AccountsServer {
  bool loseClaimAndRead = false;
  String? applied;
  int refusedClaims = 0;
  int acceptedClaims = 0;
  int posted = 0;
  Completer<void>? claimGate;
  Completer<void>? beforeRead;
  Completer<void>? afterRead;
  final claimSaved = Completer<void>();
  final earlyReadStarted = Completer<void>();
  final lateReadCaptured = Completer<void>();

  @override
  Future<UserProfile> me(String token) async {
    final pre = beforeRead;
    if (pre != null) {
      beforeRead = null;
      earlyReadStarted.complete();
      await pre.future;
      return super.me(token);
    }
    final post = afterRead;
    if (post != null) {
      afterRead = null;
      final profile = await super.me(token);
      lateReadCaptured.complete();
      await post.future;
      return profile;
    }
    return super.me(token);
  }

  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) async {
    posted++;
    final current = sessions[token];
    if (current == null) throw unauthorized;
    // The local service compares *both* fields for an existing conversion.
    // internal/store/guest_auth.go:277-282 and internal/api/guest_auth.go:242-243.
    if (!current.isGuest && (current.email != email || password != applied)) {
      refusedClaims++;
      throw _required;
    }
    acceptedClaims++;
    applied = password;
    sessions[token] = _personal();
    refusedCredentials[oldCredential] = _required;
    if (claimGate != null) {
      claimSaved.complete();
      await claimGate!.future;
    }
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

class _Store extends AccountsStore {
  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async => SessionRenewal(renewable: false, session: this.session!);
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('audit10 guest', () {
    late _Server api;
    late _Store store;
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
      store = _Store()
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
    });

    Future<void> start() async {
      await controller.initialize();
      await pumpEventQueue();
      expect(controller.canSubmitGuestClaim, isTrue);
      expect(controller.canShowHome, isTrue);
      expect(controller.isConnected, isFalse);
    }

    Future<bool> claim({String email = _email, String password = _first}) =>
        controller.claimGuestAccount(
          email: email,
          password: password,
          onCredentialsAccepted: () => offers++,
        );

    for (final change in ['none', 'address', 'password']) {
      test('G1 repeat after double loss, changed=$change', () async {
        await start();
        api.loseClaimAndRead = true;
        expect(await claim(), isFalse);
        expect(offers, 0);
        expect(controller.canSubmitGuestClaim, isTrue);
        expect(controller.guestMessageKey, 'guest.claimError');
        final success = await claim(
          email: change == 'address' ? 'second@example.test' : _email,
          password: change == 'password' ? _second : _first,
        );
        expect(controller.profile?.email, _email);
        expect(controller.profile?.canManageAccount, isTrue);
        expect(store.credential, isNull);
        expect(store.autoResume, isFalse);
        expect(api.applied, _first);
        expect(api.refusedClaims, change == 'none' ? 0 : 1);
        expect(offers, change == 'none' ? 1 : 0);
        expect(
          (success, controller.notice?.messageKey == 'guest.claimSuccess'),
          (change == 'none', change == 'none'),
          reason:
              'successful posts=${api.acceptedClaims}, refused posts=${api.refusedClaims}, offers=$offers',
        );
      });
    }

    for (final local in [true, false]) {
      test('G2 converted elsewhere with live VPN, local expiry=$local', () async {
        await start();
        controller.onAppPaused();
        if (local) clock = clock.add(const Duration(hours: 1));
        tunnel.state = session.connectedAt(session.frankfurt);
        api.sessions.clear();
        api.refusedCredentials[oldCredential] = _required;
        await controller.onAppResumed();
        await pumpEventQueue();
        expect(api.count('guest'), 1);
        expect(
          (
            controller.isConnected,
            store.causes.isEmpty,
            controller.guestMessageKey,
          ),
          (true, true, 'guest.loginRequired'),
          reason:
              'termination requests=${store.causes}, live session=${controller.isSignedIn}',
        );
      });
    }

    for (final mode in ['warm', 'cold', 'absent']) {
      test('G3 converted elsewhere without VPN, launch=$mode', () async {
        if (mode == 'warm') {
          await start();
          clock = clock.add(const Duration(hours: 1));
        } else {
          store.session = mode == 'cold'
              ? AuthSession(accessToken: _token, expiresAt: DateTime.utc(2020))
              : null;
        }
        api.sessions.clear();
        api.refusedCredentials[oldCredential] = _required;
        if (mode == 'warm') {
          await controller.onAppResumed();
        } else {
          await controller.initialize();
        }
        await pumpEventQueue();
        expect(controller.isSignedIn, isFalse);
        expect(api.count('guest'), 1);
        final initial = controller.guestMessageKey;
        for (var i = 0; i < 2; i++) {
          controller.onAppPaused();
          await controller.onAppResumed();
          await pumpEventQueue();
        }
        expect(
          (initial, store.autoResume, api.count('guest')),
          ('guest.loginRequired', false, 1),
          reason:
              'after 2 returns=${controller.guestMessageKey} ends=${store.causes}',
        );
      });
    }

    for (final local in [true, false]) {
      test('G4 converted elsewhere claiming, local expiry=$local', () async {
        await start();
        if (local) clock = clock.add(const Duration(hours: 1));
        api.sessions.clear();
        api.refusedCredentials[oldCredential] = _required;
        expect(await claim(), isFalse);
        if (controller.canSubmitGuestClaim) expect(await claim(), isFalse);
        await pumpEventQueue();
        expect(offers, 0);
        expect(
          (
            controller.canSubmitGuestClaim,
            api.count('guest'),
            controller.guestMessageKey,
          ),
          (false, 1, 'guest.loginRequired'),
          reason: 'posted=${api.posted}, account=${controller.profile?.userId}',
        );
      });
    }
    for (final converted in [false, true]) {
      test(
        'G5 personal login after automatic recovery conflict=$converted',
        () async {
          store.session = null;
          store.autoResume = converted;
          api.refusedCredentials[oldCredential] = _required;
          api.subscription = noSubscription;
          api.registeredAccount = _personal(verified: true);
          await controller.initialize();
          await pumpEventQueue();
          expect(
            controller.guestMessageKey,
            converted ? 'guest.loginRequired' : null,
          );
          expect(
            await controller.signIn(email: _email, password: _first),
            isTrue,
          );
          await pumpEventQueue();
          expect(controller.profile?.email, _email);
          expect(controller.profile?.canManageAccount, isTrue);
          expect(store.autoResume, isFalse);
          controller.dismissGuestOutcome();
          await controller.billing.loadPlans();
          await pumpEventQueue();
          expect(controller.guestMessageKey, isNull);
        },
      );
    }

    for (final reordered in [false, true]) {
      test(
        'G6 confirmation before older snapshot arrives, request inversion=$reordered',
        () async {
          await start();
          final pendingPost = api.claimGate = Completer<void>();
          final submit = claim();
          await api.claimSaved.future.timeout(const Duration(seconds: 3));
          final pendingRequest = api.beforeRead = Completer<void>();
          late Future<bool> refresh;
          if (reordered) {
            refresh = controller.refreshGuestAccount();
            await api.earlyReadStarted.future.timeout(
              const Duration(seconds: 3),
            );
          } else {
            api.beforeRead = null;
          }
          final pendingResponse = api.afterRead = Completer<void>();
          pendingPost.complete();
          await api.lateReadCaptured.future.timeout(const Duration(seconds: 3));
          api.sessions[_token] = _personal(verified: true);
          if (!reordered) refresh = controller.refreshGuestAccount();
          pendingRequest.complete();
          expect(await refresh, isTrue);
          expect(controller.profile?.emailVerified, isTrue);
          expect(controller.mayNeedEmailVerification, isFalse);
          pendingResponse.complete();
          expect(await submit, isTrue);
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
  });
}
