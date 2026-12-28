import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations_fr.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';

const _guest = 'guest-1';
const _token = 'stored-guest';
const _address = 'first@example.test';
final _converted = refusal(409, 'account_login_required');

class _Store extends AccountsStore {
  bool failOptOutOnce = false;

  @override
  Future<void> writeGuestAutoResume(bool enabled) async {
    if (!enabled && failOptOutOnce) {
      failOptOutOnce = false;
      throw const NativeVpnException('secure_storage_write_failed');
    }
    await super.writeGuestAutoResume(enabled);
  }

  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async => SessionRenewal(renewable: false, session: this.session!);
}

class _Profiles extends AccountsServer {
  final claimGate = Completer<void>();
  final submitted = Completer<void>();
  bool accept = false;
  final reads = <Completer<UserProfile>>[];

  @override
  Future<UserProfile> me(String token) =>
      reads.isEmpty ? super.me(token) : reads.removeAt(0).future;

  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) async {
    submitted.complete();
    await claimGate.future;
    if (accept) {
      return const GuestClaimResult(
        emailVerified: false,
        verificationEmailSent: true,
      );
    }
    throw _converted;
  }
}

void main() {
  late _Store store;
  late _Profiles api;
  late DateTime clock;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    clock = DateTime.utc(2090);
    api = _Profiles()
      ..subscription = activeSubscription
      ..sessions[_token] = guestProfile(_guest, canUseVpn: true)
      ..guests[oldCredential] = _guest;
    store = _Store()
      ..autoResume = true
      ..credential = oldCredential
      ..session = AuthSession(
        accessToken: _token,
        expiresAt: clock.add(const Duration(hours: 1)),
        serverClock: () => clock,
      );
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<VpnAppController> launch([session.SessionTunnel? tunnel]) async {
    final active = tunnel ?? session.SessionTunnel();
    final controller = VpnAppController(
      api: api,
      sessionStore: store,
      tunnel: active,
      preferences: session.SessionPreferences(),
      billingGateway: AppStoreGateway(),
    );
    addTearDown(() async {
      controller.dispose();
      await active.close();
    });
    await controller.initialize();
    await pumpEventQueue();
    return controller;
  }

  group('guest reconciliation', () {
    for (final expired in [true, false]) {
      test('cold VPN held until idle, expired locally=$expired', () async {
        if (expired) {
          store.session = AuthSession(
            accessToken: _token,
            expiresAt: DateTime.utc(2020),
          );
        }
        api.sessions.clear();
        api.refusedCredentials[oldCredential] = _converted;
        final tunnel = session.SessionTunnel()
          ..state = session.connectedAt(session.frankfurt);
        final controller = await launch(tunnel);
        await controller.onAppResumed();
        await controller.retryAccountRestoration();
        expect(controller.isConnected, isTrue);
        expect(controller.guestMessageKey, 'guest.loginRequired');
        expect(store.causes, isEmpty);
        expect(tunnel.disconnectCalls, 0);
        expect(api.count('guest'), 1);

        tunnel.state = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
        await controller.onAppResumed();
        expect(store.causes, [SessionEndCause.expired]);
        expect(store.autoResume, isFalse);
        expect(store.credential, oldCredential);
        expect(controller.guestMessageKey, 'guest.loginRequired');
        await launch();
        expect(api.count('guest'), 1);
      });
    }

    test('after a server refusal only the VPN stop is still pending', () async {
      final tunnel = session.SessionTunnel();
      final controller = await launch(tunnel);
      api.sessions.clear();
      api.refusedCredentials[oldCredential] = _converted;
      tunnel.state = session.connectedAt(session.frankfurt);
      await controller.onAppResumed();
      expect(controller.isConnected, isTrue);
      expect(controller.canSubmitGuestClaim, isFalse);
      expect(store.causes, isEmpty);
      final reads = api.count('me');
      api.down['me'] = networkDown;
      await controller.onAppResumed();
      expect(store.causes, isEmpty);
      tunnel.state = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
      await controller.onAppResumed();
      expect(store.causes, [SessionEndCause.expired]);
      expect(store.autoResume, isFalse);
      expect(api.count('guest'), 1);
      expect(api.count('me'), reads);
      expect(controller.guestMessageKey, 'guest.loginRequired');
    });

    test('a preventive check cannot retire a usable session', () async {
      final controller = await launch();
      api.refusedCredentials[oldCredential] = _converted;
      clock = clock.add(const Duration(minutes: 59));
      await controller.connect();
      expect(api.count('guest'), 1);
      expect(controller.token, _token);
      expect(controller.canSubmitGuestClaim, isTrue);
      expect(store.causes, isEmpty);
      expect(store.autoResume, isTrue);
      expect(await controller.refreshGuestAccount(), isTrue);
    });

    test(
      'a failed opt-out retries storage only, even after a failed login',
      () async {
        store
          ..session = null
          ..failOptOutOnce = true;
        api.refusedCredentials[oldCredential] = _converted;
        final controller = await launch();
        expect(store.autoResume, isTrue);
        expect(controller.guestMessageKey, 'guest.loginRequired');
        api.once['login'] = [unauthorized];
        expect(
          await controller.signIn(email: _address, password: 'bad-password'),
          isFalse,
        );
        expect(controller.guestMessageKey, 'guest.loginRequired');
        await controller.onAppResumed();
        expect(store.autoResume, isFalse);
        expect(store.credential, oldCredential);
        expect(api.count('guest'), 1);
        expect(controller.guestMessageKey, 'guest.loginRequired');
        await launch();
        expect(api.count('guest'), 1);
      },
    );

    for (final error in [networkDown, refusal(409, 'another_conflict')]) {
      test('unrelated ${error.code} allows a later recovery', () async {
        store.session = null;
        api.once['guest'] = [error];
        final controller = await launch();
        expect(controller.guestMessageKey, isNot('guest.loginRequired'));
        expect(store.autoResume, isTrue);
        await controller.onAppResumed();
        await pumpEventQueue();
        expect(api.count('guest'), 2);
        expect(controller.profile?.userId, _guest);
        expect(store.credential, oldCredential);
      });
    }

    test(
      'a concurrent read cannot announce a refused form as accepted',
      () async {
        final controller = await launch();
        var offered = false;
        final announcements = <String?>[];
        controller.addListener(
          () => announcements.add(controller.notice?.messageKey),
        );
        final submitted = controller.claimGuestAccount(
          email: _address,
          password: 'different-password',
          onCredentialsAccepted: () => offered = true,
        );
        await api.submitted.future;
        api.sessions[_token] = const UserProfile(
          userId: _guest,
          email: _address,
          emailVerified: true,
        );
        expect(await controller.refreshGuestAccount(), isTrue);
        api.claimGate.complete();
        expect(await submitted, isFalse);
        expect(offered, isFalse);
        expect(announcements, isNot(contains('guest.claimSuccess')));
        expect(controller.notice?.messageKey, 'guest.claimRecovered');
        final copy = AppCopy.resolve(
          AppLocalizationsFr(),
          controller.notice!.messageKey,
        );
        expect(copy, contains('compte'));
        expect(copy, contains('ni votre mot de passe'));
        expect(controller.profile?.hasVerifiedEmail, isTrue);
        expect(store.credential, isNull);

        // An independent read reports a real change of address.
        api.sessions[_token] = const UserProfile(
          userId: _guest,
          email: 'different@example.test',
          emailVerified: false,
        );
        expect(await controller.refreshGuestAccount(), isTrue);
        expect(controller.profile?.email, 'different@example.test');
        expect(controller.profile?.hasVerifiedEmail, isFalse);
        expect(controller.mayNeedEmailVerification, isTrue);
      },
    );

    for (final refreshFirst in [true, false]) {
      for (final earlierReadVerified in [true, false]) {
        test('older request arrives last, refresh first=$refreshFirst, '
            'older read verified=$earlierReadVerified', () async {
          final controller = await launch();
          final deviceReads = api.count('devices');
          final earlier = Completer<UserProfile>();
          final later = Completer<UserProfile>();
          api.accept = true;
          api.reads.addAll([earlier, later]);
          final submitted = controller.claimGuestAccount(
            email: _address,
            password: 'fixture-password',
          );
          await api.submitted.future;
          late Future<bool> refresh;
          if (refreshFirst) {
            refresh = controller.refreshGuestAccount();
          } else {
            api.claimGate.complete();
          }
          await pumpEventQueue();
          expect(api.reads, [later]);
          if (refreshFirst) {
            api.claimGate.complete();
          } else {
            refresh = controller.refreshGuestAccount();
          }
          await pumpEventQueue();
          expect(api.reads, isEmpty);
          later.complete(
            UserProfile(
              userId: _guest,
              email: _address,
              emailVerified: !earlierReadVerified,
              firstName: 'Latest',
              canUseVpn: false,
            ),
          );
          await pumpEventQueue();
          expect(controller.profile?.firstName, 'Latest');
          earlier.complete(
            UserProfile(
              userId: _guest,
              email: _address,
              emailVerified: earlierReadVerified,
              firstName: 'Older',
            ),
          );
          expect(await submitted, isTrue);
          await refresh;
          await pumpEventQueue();
          expect(controller.profile?.hasVerifiedEmail, isTrue);
          expect(controller.mayNeedEmailVerification, isFalse);
          expect(controller.profile?.firstName, 'Latest');
          expect(controller.profile?.canUseVpn, isFalse);
          expect(api.count('devices') - deviceReads, 1);
        });
      }
    }

    test('a confirmation never transfers other permissions or addresses', () {
      const current = UserProfile(
        userId: _guest,
        email: _address,
        emailVerified: false,
        canUseVpn: false,
        firstName: 'Current',
        authMethods: ['password'],
      );
      const proof = UserProfile(
        userId: _guest,
        email: ' FIRST@EXAMPLE.TEST ',
        emailVerified: true,
        firstName: 'Older',
        authMethods: ['google'],
      );
      final merged = current.withConcurrentVerificationFrom(proof);
      expect(merged.hasVerifiedEmail, isTrue);
      expect(merged.canUseVpn, isFalse);
      expect(merged.authMethods, ['password']);
      expect(merged.firstName, 'Current');
      expect(merged.email, _address);
      for (final other in const [
        UserProfile(userId: 'other', email: _address, emailVerified: true),
        UserProfile(
          userId: _guest,
          email: 'new@example.test',
          emailVerified: true,
        ),
        UserProfile(
          userId: _guest,
          email: _address,
          emailVerified: true,
          profileRedacted: true,
        ),
      ]) {
        expect(current.withConcurrentVerificationFrom(other), same(current));
      }
    });
  });
}
