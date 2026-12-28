import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';

/// The service processes the request before the response reaches the phone.
class _Server extends AccountsServer {
  final reply = Completer<void>();

  @override
  Future<void> deleteAccount(
    String token, {
    required String currentPassword,
  }) async {
    await super.deleteAccount(token, currentPassword: currentPassword);
    await reply.future;
  }
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('registered deletion while another call reports expiry', () {
    late _Server api;
    late AccountsStore store;
    late VpnAppController controller;
    late Future<AppNotice?> deletion;
    late Future<void> refresh;

    setUp(() async {
      api = _Server();
      api.sessions['original'] = api.registeredAccount;
      store = AccountsStore()
        ..deviceId = null
        ..session = AuthSession(
          accessToken: 'original',
          expiresAt: DateTime.utc(2099),
        );
      final tunnel = session.SessionTunnel();
      controller = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: session.SessionPreferences(),
        tunnel: tunnel,
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });
      await controller.initialize();
      await pumpEventQueue();
      deletion = controller.requestAccountDeletion(
        controller.sessionIdentity!,
        password: 'fixture-password',
      );
      await pumpEventQueue();
      expect(api.count('deletion'), 1);
      api.sessions.clear();
      store.refuseRenewal = true;
      refresh = controller.refreshDevices();
      await pumpEventQueue();
      expect(store.causes, isEmpty);
      expect(controller.deletingAccount, isTrue);
    });

    test('a definite refusal resumes ordinary expiry', () async {
      api.reply.completeError(refusal(409, 'billing_operation_in_progress'));
      await deletion;
      await refresh;
      expect(store.causes, [SessionEndCause.expired]);
      expect(store.purges, isEmpty);
      expect(controller.isSignedIn, isFalse);
      expect(controller.notice?.arguments['code'], 'unauthorized');
    });

    test('a lost response after sending can still mean deletion', () async {
      api.reply.completeError(const ApiNetworkException(stage: 'http'));
      await deletion;
      await refresh;
      expect(store.causes, [
        SessionEndCause.deletedAccount,
        SessionEndCause.voluntary,
      ]);
      expect(store.purges, contains('device:registered-user'));
      expect(
        controller.notice?.messageKey,
        'account.deletionProbablyProcessed',
      );
    });

    for (final accepted in [true, false]) {
      test('logout releases the expiry and ignores a late reply '
          '(accepted: $accepted)', () async {
        await controller.signOut();
        await refresh;
        expect(store.causes, [SessionEndCause.voluntary]);
        store.refuseRenewal = false;
        expect(
          await controller.signIn(
            email: 'account@example.test',
            password: 'fixture-password',
          ),
          isTrue,
        );
        await pumpEventQueue();
        if (accepted) {
          api.reply.complete();
        } else {
          api.reply.completeError(const ApiNetworkException(stage: 'http'));
        }
        await deletion;
        expect(controller.isSignedIn, isTrue);
        expect(controller.token, 'login-token');
        api.sessions.clear();
        store.refuseRenewal = true;
        await controller.refreshDevices();
        expect(store.causes, [
          SessionEndCause.voluntary,
          SessionEndCause.expired,
        ]);
        expect(store.purges, isEmpty);
      });
    }
  });

  for (final missing in [true, false]) {
    test('a rotated token needs proof for the same account '
        '(profile unavailable: $missing)', () async {
      final h = AccountsHarness.registered();
      addTearDown(h.dispose);
      await h.start();
      h.server.down['deletion'] = refusal(503);
      await h.controller.requestAccountDeletion(
        h.controller.sessionIdentity!,
        password: 'fixture-password',
      );
      final reads = h.server.count('me');
      if (missing) h.server.down['me'] = networkDown;
      h.store.rotateOnce = () {
        h.server.sessions['rotated'] = const UserProfile(userId: 'other');
        return AuthSession(
          accessToken: 'rotated',
          expiresAt: DateTime.utc(2099),
        );
      };
      h.controller.billing.onAppLifecycleLeft(hidden: false);
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(h.server.count('me'), reads + 1);
      expect(h.controller.profile?.userId, 'registered-user');
      h.server.sessions.clear();
      h.store.refuseRenewal = true;
      await h.controller.refreshDevices();
      expect(h.store.causes, contains(SessionEndCause.deletedAccount));
    });
  }
}
