import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart';

// Pending admission without an active account returns the same classic
// session on iOS, per SessionModule.renew and binding.
class _PendingStore extends SessionStore implements SessionRenewalStore {
  _PendingStore(super.tunnel) : super(nativeModel: true);

  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async {
    return SessionRenewal(renewable: false, session: (await readSession())!);
  }

  @override
  Future<SessionRenewal> upgradeSession({required String userId}) async =>
      SessionRenewal(renewable: false, session: (await readSession())!);

  @override
  Future<bool> logoutSession({
    String? userId,
    String? accessToken,
    SessionEndCause? deletion,
  }) async => true;
}

class _HeldRefreshApi extends SessionApi {
  final reading = Completer<void>();
  final released = Completer<void>();
  int aReads = 0;
  int bReads = 0;
  @override
  Future<UserProfile> me(String token) async {
    if (token == 'old') {
      if (++aReads == 2) {
        reading.complete();
        await released.future;
      }
      return const UserProfile(
        userId: 'old-user',
        email: 'a@example.test',
        emailVerified: false,
      );
    }
    if (++bReads == 1) {
      return const UserProfile(
        userId: 'registered-b',
        email: 'b@example.test',
        emailVerified: false,
      );
    }
    return accountB;
  }
}

class _Reply extends ApiHttpTransport {
  _Reply(this.status, this.headers, this.body);
  final int status;
  final Map<String, String> headers;
  final String body;
  int calls = 0;
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    calls++;
    return ApiHttpResponse(statusCode: status, headers: headers, body: body);
  }
}

// Let the real client parse the HTTP replies under test.
class _ReopeningGuest extends SessionApi {
  _ReopeningGuest(this.client, this.probeMe);
  final ApiClient client;
  final bool probeMe;
  @override
  Future<GuestSessionResult> createGuestSession({
    required String guestCredential,
    bool termsAccepted = false,
    bool privacyAccepted = false,
  }) => probeMe
      ? super.createGuestSession(guestCredential: guestCredential)
      : client.createGuestSession(guestCredential: guestCredential);
  @override
  Future<UserProfile> me(String token) => client.me(token);
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final (label, refused, expiredAtStart) in [
    ('B expire avant la lecture initiale', false, true),
    ('B expire en attente après /me sans réseau', false, false),
    ('B expire en attente après /me refusé', true, false),
  ]) {
    test('audit10 session reprise au lancement suivant · $label', () async {
      final deadline = expiredAtStart
          ? pastExpiry
          : DateTime.now().add(const Duration(seconds: 1));
      final tunnel = SessionTunnel();
      final store = _PendingStore(tunnel)
        ..pending = session('token-b', deadline)
        ..autoResume = true
        ..credential = guestCredential;
      if (refused) {
        store.autoResumeWriteFailure = const NativeVpnException(
          'secure_storage_write_failed',
        );
      }
      final api = SessionApi()
        ..meScript['token-b'] = [
          refused ? unauthorized : const ApiNetworkException(),
        ];
      final c = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: SessionPreferences(),
        tunnel: tunnel,
      );
      addTearDown(() async {
        c.dispose();
        await tunnel.close();
      });
      await c.initialize();
      if (!expiredAtStart) {
        expect(c.hasPendingAccountRestoration, isTrue);
        expect(api.meTokens, ['token-b']);
        expect(store.pending, isNotNull);
        store.autoResumeWriteFailure = null;
        while (!DateTime.now().isAfter(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        await c.retryAccountRestoration();
      }
      await pumpEventQueue();
      expect(api.createdCredentials, isEmpty);
      final next = SessionHarness();
      addTearDown(next.close);
      next.store
        ..pending = store.pending
        ..activeUser = store.activeUser
        ..accountSessions.addAll(store.accountSessions)
        ..credential = store.credential
        ..autoResume = store.autoResume;
      await next.controller.initialize();
      await pumpEventQueue();
      expect(
        (
          store.autoResume,
          next.api.createdCredentials.length,
          next.controller.profile?.userId,
        ),
        (false, 0, null),
        reason:
            'causes=${store.causes}, opt-outs=${store.autoResumeWrites}, pending=${store.pending != null}',
      );
    });
  }

  for (final releaseEarly in [true, false]) {
    test(
      'audit10 session profil après sortie · réponse A avant B=$releaseEarly',
      () async {
        final tunnel = SessionTunnel();
        final store = SessionStore(tunnel, nativeModel: true)
          ..activeUser = 'old-user'
          ..accountSessions['old-user'] = session('old');
        final api = _HeldRefreshApi();
        final c = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: SessionPreferences(),
          tunnel: tunnel,
        );
        addTearDown(() async {
          if (!api.released.isCompleted) api.released.complete();
          c.dispose();
          await tunnel.close();
        });
        await c.initialize();
        expect(c.mayNeedEmailVerification, isTrue);
        await c.onAppResumed();
        await api.reading.future;
        expect(c.isGuestActionBusy, isFalse);
        await c.signOut();
        if (releaseEarly) api.released.complete();
        expect(
          await c.signIn(email: 'b@example.test', password: 'fixture'),
          isTrue,
        );
        expect(c.profile?.userId, 'registered-b');
        expect(c.mayNeedEmailVerification, isTrue);
        await c.onAppResumed();
        await pumpEventQueue();
        final atReturn = (api.bReads, c.mayNeedEmailVerification);
        if (!releaseEarly) api.released.complete();
        await pumpEventQueue();
        expect(c.profile?.userId, 'registered-b');
        expect((api.bReads, c.mayNeedEmailVerification), (2, false));
        expect(atReturn, (
          2,
          false,
        ), reason: 'Le retour de B doit relire son adresse sans attendre A.');
      },
    );
  }
  test(
    'audit10 session précondition · un opt-out échoué laisse B en attente devant A',
    () async {
      final h = SessionHarness();
      addTearDown(h.close);
      h.store
        ..autoResume = true
        ..credential = guestCredential;
      h.api.createFailures.add(const ApiNetworkException());
      await h.controller.initialize();
      expect(h.controller.isGuestActionBusy, isFalse);
      h.store.autoResumeWriteFailure = const NativeVpnException(
        'secure_storage_write_failed',
      );
      h.api.meScript['token-b'] = [const ApiNetworkException()];
      expect(
        await h.controller.signIn(email: 'b@example.test', password: 'fixture'),
        isFalse,
      );
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(h.store.autoResume, isTrue);
      expect(h.store.credential, guestCredential);
      expect(h.store.pending?.accessToken, 'token-b');
      expect(h.store.activeUser, isNull);
    },
  );

  for (final (label, probeMe, status, body) in [
    ('201 invité incomplet', false, 201, '{'),
    ('503 invité', false, 503, '{}'),
    ('200 profil incomplet', true, 200, '{'),
    ('503 profil', true, 503, '{}'),
  ]) {
    test('audit10 session relance invité avec tunnel · $label', () async {
      final reply = _Reply(status, {'cache-control': 'no-store'}, body);
      final client = ApiClient(transport: reply);
      final api = _ReopeningGuest(client, probeMe);
      final tunnel = SessionTunnel()..state = connectedAt(frankfurt);
      final store = _PendingStore(tunnel)
        ..activeUser = guestA.userId
        ..accountSessions[guestA.userId] = session('previous', pastExpiry)
        ..credential = guestCredential
        ..autoResume = true;
      final c = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: SessionPreferences(),
        tunnel: tunnel,
      );
      addTearDown(() async {
        c.dispose();
        client.close();
        await tunnel.close();
      });
      await c.initialize();
      await pumpEventQueue();
      expect(reply.calls, 1);
      expect(store.replacements, isEmpty);
      expect(c.isSignedIn, isFalse);
      expect(
        (
          tunnel.disconnectCalls,
          store.causes.length,
          c.hasPendingAccountRestoration,
        ),
        (0, 0, true),
        reason: 'causes=${store.causes}, message=${c.notice?.arguments}',
      );
    });
  }

  for (final after in [60, 120]) {
    testWidgets(
      'audit10 session invité · retour à 61 s pour Retry-After $after',
      (tester) async {
        final reply = _Reply(503, {'retry-after': '$after'}, '{}');
        final client = ApiClient(transport: reply);
        final api = _ReopeningGuest(client, false);
        final tunnel = SessionTunnel();
        final store = _PendingStore(tunnel)
          ..activeUser = guestA.userId
          ..accountSessions[guestA.userId] = session('previous', pastExpiry)
          ..credential = guestCredential
          ..autoResume = true;
        final c = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: SessionPreferences(),
          tunnel: tunnel,
        );
        try {
          await c.initialize();
          expect(reply.calls, 1);
          await tester.pump(const Duration(seconds: 59));
          await c.onAppResumed();
          expect(reply.calls, 1);
          await tester.pump(const Duration(seconds: 2));
          await c.onAppResumed();
          expect(reply.calls, after == 60 ? 2 : 1);
        } finally {
          c.dispose();
          client.close();
          await tunnel.close();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
}
