import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

import 'support/session_harness.dart';

class _HeldReads extends SessionApi {
  final old = Completer<UserProfile>();
  final current = Completer<UserProfile>();
  static const unconfirmed = UserProfile(
    userId: 'registered-b',
    email: 'b@example.test',
    emailVerified: false,
  );

  @override
  Future<UserProfile> me(String token) async {
    meTokens.add(token);
    return switch (meTokens.length) {
      1 || 3 => unconfirmed,
      2 => old.future,
      4 => current.future,
      _ => accountB,
    };
  }
}

void main() {
  group('Session restoration lifecycle', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test(
      'reconnecting the same account isolates both profile queues',
      () async {
        final api = _HeldReads();
        final tunnel = SessionTunnel();
        final store = SessionStore(tunnel, nativeModel: true)
          ..activeUser = accountB.userId
          ..accountSessions[accountB.userId] = session('token-b');
        final c = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: SessionPreferences(),
          tunnel: tunnel,
        );
        addTearDown(() async {
          c.dispose();
          if (!api.old.isCompleted) api.old.complete(accountB);
          if (!api.current.isCompleted) api.current.complete(accountB);
          await tunnel.close();
        });
        await c.initialize();
        final first = c.refreshGuestAccount();
        expect(c.refreshGuestAccount(), same(first));
        await pumpEventQueue();
        expect(api.meTokens, hasLength(2));
        final oldIdentity = c.sessionIdentity;
        await c.signOut();
        expect(
          await c.signIn(email: 'b@example.test', password: 'fixture'),
          isTrue,
        );
        expect(c.sessionIdentity, isNot(same(oldIdentity)));
        final second = c.refreshGuestAccount();
        expect(second, isNot(same(first)));
        expect(c.refreshGuestAccount(), same(second));
        await pumpEventQueue();
        expect(api.meTokens, hasLength(4));
        api.old.complete(accountB);
        expect(await first, isFalse);
        await pumpEventQueue();
        expect(c.mayNeedEmailVerification, isTrue);
        expect(api.meTokens, hasLength(4));
        expect(c.refreshGuestAccount(), same(second));
        api.current.complete(_HeldReads.unconfirmed);
        expect(await second, isTrue);
        expect(api.meTokens, hasLength(5));
        expect(c.mayNeedEmailVerification, isFalse);
      },
    );

    for (final committed in [false, true]) {
      test('incomplete guest profile, committed=$committed', () async {
        final h = SessionHarness.guest(session('old', pastExpiry));
        addTearDown(h.close);
        h.api.meScript['token-a1'] = [
          if (committed) guestA,
          const ApiProtocolException(statusCode: 200),
        ];
        await h.controller.initialize();
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.hasPendingAccountRestoration, isTrue);
        expect(h.controller.profile, isNull);
        expect(h.store.stored?.accessToken, committed ? 'token-a1' : 'old');
        expect(h.store.causes, isEmpty);
        await h.controller.retryAccountRestoration();
        expect(h.controller.profile?.userId, guestA.userId);
        expect(h.api.createdCredentials, hasLength(committed ? 1 : 2));
        expect(h.store.replacements, [committed ? 'token-a1' : 'token-a2']);
        expect(h.tunnel.disconnectCalls, 0);
      });

      test('refused guest access, committed=$committed', () async {
        final h = SessionHarness.guest(
          session('old', pastExpiry),
          tunnel: const VpnRuntimeState(phase: VpnRuntimePhase.idle),
        );
        addTearDown(h.close);
        h.api.meScript['token-a1'] = [if (committed) guestA, unauthorized];
        await h.controller.initialize();
        await pumpEventQueue();
        expect(h.controller.profile, isNull);
        expect(h.store.replacements, [if (committed) 'token-a1']);
        expect(h.store.causes, [SessionEndCause.expired]);
        expect(h.store.stored, isNull);
        expect(h.store.credential, guestCredential);
        expect(h.api.createdCredentials, hasLength(1));
      });
    }

    test('an unexpected empty success allows a later recovery', () async {
      final h = SessionHarness.guest(session('old', pastExpiry));
      addTearDown(h.close);
      h.api.createFailures.add(
        ApiException.fromResponse(statusCode: 204, body: ''),
      );
      await h.controller.initialize();
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.profile, isNull);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(h.store.replacements, isEmpty);
      await h.controller.onAppResumed();
      expect(h.controller.profile?.userId, guestA.userId);
      expect(h.tunnel.disconnectCalls, 0);
    });

    test('a stop requested during recovery remains effective', () async {
      final h = SessionHarness.guest(session('old', pastExpiry));
      addTearDown(h.close);
      h.api.meScript['token-a1'] = [accountB];
      await h.controller.initialize();
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(h.controller.profile, isNull);
      expect(h.store.replacements, isEmpty);
      expect(h.tunnel.disconnectCalls, 0);
      final release = Completer<void>();
      h.api.onCreate = () => release.future;
      final retry = h.controller.retryAccountRestoration();
      await pumpEventQueue();
      expect(h.api.createdCredentials, hasLength(2));
      await h.controller.requestUserDisconnect();
      release.complete();
      await retry;
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 1);
      expect(h.tunnel.connections, isEmpty);
      expect(h.controller.isConnected, isFalse);
      expect(h.controller.profile?.userId, guestA.userId);
    });

    test(
      'an unreadable renewal after a 401 leaves the live VPN intact',
      () async {
        final h = SessionHarness.guest(session('old'));
        addTearDown(h.close);
        await h.controller.initialize();
        h.api.meScript['old'] = [unauthorized];
        h.api.createFailures.add(const ApiProtocolException(statusCode: 201));
        await h.controller.onAppResumed();
        expect(h.api.createdCredentials, hasLength(1));
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.token, 'old');
        expect(h.store.replacements, isEmpty);
        expect(h.store.causes, isEmpty);
        expect(h.tunnel.disconnectCalls, 0);
      },
    );

    for (final manual in [true, false]) {
      testWidgets('a 120s guest delay expires once, manual=$manual', (
        tester,
      ) async {
        final h = SessionHarness.guest(session('old', pastExpiry));
        h.api.createFailures.add(
          const ApiException(
            statusCode: 429,
            errorCode: 'rate_limited',
            retryAfterSeconds: 120,
          ),
        );
        try {
          await h.controller.initialize();
          for (final seconds in [59, 1, 1, 58]) {
            await tester.pump(Duration(seconds: seconds));
            await h.controller.retryAccountRestoration();
            await h.controller.onAppResumed();
            expect(h.api.createdCredentials, hasLength(1));
            expect(h.controller.isGuestActionBusy, isTrue);
          }
          await tester.pump(const Duration(seconds: 1));
          expect(h.controller.isGuestActionBusy, isFalse);
          if (manual) {
            await h.controller.retryAccountRestoration();
          } else {
            await h.controller.onAppResumed();
          }
          expect(h.api.createdCredentials, hasLength(2));
          expect(h.controller.isSignedIn, isTrue);
          expect(h.tunnel.disconnectCalls, 0);
        } finally {
          await h.close();
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets('a long guest delay is visible and permits leaving', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final h = SessionHarness.guest(session('old', pastExpiry));
      h.api.createFailures.add(
        const ApiException(
          statusCode: 503,
          errorCode: 'service_unavailable',
          retryAfterSeconds: 120,
        ),
      );
      try {
        await tester.pumpWidget(FuzeVpnApp(controller: h.controller));
        await tester.pump();
        await tester.pump();
        final countdown = find.byKey(
          const ValueKey('restoration-retry-countdown'),
        );
        expect(tester.widget<Text>(countdown).data, contains('120'));
        final leave = find.byKey(const ValueKey('restoration-sign-out'));
        expect(tester.widget<ButtonStyleButton>(leave).onPressed, isNotNull);
        await tester.tap(leave);
        await tester.pump();
        await tester.pump();
        expect(h.store.causes, [SessionEndCause.voluntary]);
        expect(h.controller.guestRetryAfter, isNull);
        expect(h.controller.hasPendingAccountRestoration, isFalse);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await h.close();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
