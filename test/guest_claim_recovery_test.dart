// The conversion can outlive the response, the profile read and the first
// attempt to remove the credential. Only its initiating session is converted.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';

const _user = 'fixture-id';
const _token = 'fixture-session';
const _email = 'fixture@example.test';

class _Server extends AccountsServer {
  bool lost = false;
  final guestDelete = <String>[];

  @override
  Future<void> requestAccountDeletion(String token) async {
    guestDelete.add(token);
    throw refusal(409, 'account_login_required');
  }

  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) async {
    sessions[token] = UserProfile(
      userId: _user,
      email: email,
      emailVerified: false,
      canUseVpn: true,
    );
    down['me'] = refusal(503);
    if (lost) throw const ApiNetworkException(stage: 'http');
    return const GuestClaimResult(
      emailVerified: false,
      verificationEmailSent: true,
    );
  }
}

class _Store extends AccountsStore implements PendingAdmissionStore {
  int failClear = 0;
  bool pending = false;
  bool unavailable = false;

  @override
  Future<bool> readStoredSessionIsPendingAdmission() async => pending;

  @override
  Future<bool> readGuestAutoResume() async {
    if (unavailable) {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    return super.readGuestAutoResume();
  }

  @override
  Future<void> clearGuestCredentials() async {
    if (failClear-- > 0) {
      throw const NativeVpnException('secure_storage_write_failed');
    }
    return super.clearGuestCredentials();
  }
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('conversion', () {
    late _Server api;
    late _Store store;
    late VpnAppController controller;
    late DateTime now;

    VpnAppController build() {
      final tunnel = session.SessionTunnel();
      final c = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: session.SessionPreferences(),
        tunnel: tunnel,
      );
      addTearDown(() async {
        c.dispose();
        await tunnel.close();
      });
      return c;
    }

    setUp(() async {
      now = DateTime.now();
      api = _Server();
      api.sessions[_token] = guestProfile(_user, canUseVpn: true);
      store = _Store()
        ..deviceId = null
        ..credential = oldCredential
        ..autoResume = true
        ..session = AuthSession(
          accessToken: _token,
          expiresAt: now.add(const Duration(hours: 1)),
          serverClock: () => now,
        );
      controller = build();
      await controller.initialize();
      await pumpEventQueue();
      expect(controller.profile?.isGuest, isTrue);
    });

    Future<void> claim() async {
      expect(
        await controller.claimGuestAccount(
          email: _email,
          password: 'fixture-password',
        ),
        !api.lost,
      );
      await pumpEventQueue();
    }

    test('post-claim action must not call guest deletion endpoint', () async {
      await claim();
      expect(controller.awaitingClaimedProfile, isTrue);
      expect(store.autoResume, isFalse);
      expect(controller.canRequestAccountDeletion, isFalse);
      await controller.requestAccountDeletion(controller.sessionIdentity!);
      expect(api.guestDelete, isEmpty);
      api.down.remove('me');
      await controller.refreshGuestAccount();
      expect(controller.profile?.isGuest, isFalse);
      expect(controller.canRequestAccountDeletion, isTrue);
    });

    test('a personal renewal can recover the converted profile', () async {
      await claim();
      now = now.add(const Duration(hours: 2));
      api.down.remove('me');
      api.sessions['renewed'] = api.sessions.remove(_token)!;
      store.rotateOnce = () => AuthSession(
        accessToken: 'renewed',
        expiresAt: now.add(const Duration(hours: 1)),
        serverClock: () => now,
      );
      await controller.onAppResumed();
      await pumpEventQueue();
      expect(controller.awaitingClaimedProfile, isFalse);
      expect(controller.profile?.isGuest, isFalse);
      expect(controller.token, 'renewed');
      expect(api.count('guest'), 0);
    });

    for (final pending in [false, true]) {
      test(
        'another account keeps the guest credential (pending $pending)',
        () async {
          store
            ..pending = pending
            ..autoResume = pending
            ..session = AuthSession(
              accessToken: 'other',
              expiresAt: now.add(const Duration(hours: 1)),
            );
          api.sessions['other'] = UserProfile(
            userId: 'other-user',
            email: 'other@example.test',
            emailVerified: true,
          );
          final relaunched = build();
          await relaunched.initialize();
          await pumpEventQueue();
          expect(relaunched.profile?.userId, 'other-user');
          expect(store.credential, oldCredential);
          expect(store.autoResume, isFalse);
        },
      );
    }

    for (final resume in [true, false]) {
      test('a converted guest exits an expired session on '
          '${resume ? "resume" : "connect"}', () async {
        await claim();
        expect(controller.awaitingClaimedProfile, isTrue);
        expect(store.autoResume, isFalse);
        now = now.add(const Duration(hours: 2));
        api.down.remove('me');
        api.sessions.clear();
        final reads = api.count('me');
        if (resume) {
          await controller.onAppResumed();
          await pumpEventQueue();
        }
        await controller.connect();
        await pumpEventQueue();
        expect(controller.awaitingClaimedProfile, isFalse);
        expect(controller.isSignedIn, isFalse);
        expect(api.count('me'), greaterThan(reads));
        expect(api.count('guest'), 0);
      });
    }

    test('an unreadable recovery marker is kept until retry', () async {
      api.lost = true;
      await claim();
      api.down.remove('me');
      store.unavailable = true;
      final relaunched = build();
      await relaunched.initialize();
      expect(relaunched.hasPendingAccountRestoration, isTrue);
      expect(store.autoResume, isTrue);
      expect(store.credential, oldCredential);
      store.unavailable = false;
      await relaunched.retryAccountRestoration();
      expect(relaunched.profile?.isGuest, isFalse);
      expect(store.credential, isNull);
    });

    for (final mode in ['lost reply', 'one failed write']) {
      test('cold restore cleans stale guest after $mode', () async {
        if (mode == 'lost reply') api.lost = true;
        if (mode == 'one failed write') store.failClear = 1;
        await claim();
        api.down.remove('me');
        final relaunched = build();
        await relaunched.initialize();
        await pumpEventQueue();
        expect(relaunched.profile?.isGuest, isFalse);
        expect(relaunched.profile?.userId, _user);
        expect(store.credential, isNull);
        expect(store.autoResume, isFalse);
      });
    }
  });
}
