import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/apple_credentials.dart';
import 'package:fuzevpn_ios/core/google_credentials.dart';
import 'package:fuzevpn_ios/core/ios_services.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/google_auth_controller.dart';
import 'package:fuzevpn_ios/widgets/account_deletion_dialog.dart';

import '../session/support/session_harness.dart';
import '../support/interface_harness.dart';

const _expiry = '2099-01-01T00:00:00Z';
const _session = {
  'status': 'authenticated',
  'access_token': 'user-session',
  'email_verified': true,
  'expires_at': _expiry,
};
const _name = {'first_name': 'Élodie', 'last_name': 'Martin'};

class _Transport extends ApiHttpTransport {
  final requests = <ApiHttpRequest>[];
  final responses = <(int, Object)>[];
  void reply(int status, Object body) => responses.add((status, body));
  void challenge() {
    reply(200, {
      'browser_context_token': 'bct_test',
      'auth_generation': 8,
      'expires_at': _expiry,
    });
    reply(201, {
      'challenge_id': 'test-id',
      'nonce': 'opaque.NO_HASH',
      'context_token': 'act_challenge',
      'expires_at': _expiry,
    });
  }

  Map<String, dynamic> body(int index) =>
      jsonDecode(requests[index].body!) as Map<String, dynamic>;
  List<String> get paths => requests.map((r) => r.uri.path).toList();

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    final (status, data) = responses.removeAt(0);
    return ApiHttpResponse(
      statusCode: status,
      body: status == 204 ? '' : jsonEncode(data),
      headers: {
        'cache-control': 'no-store',
        if (status == 503) 'retry-after': '90',
      },
    );
  }
}

class _Native implements AppleCredentialGateway, GooglePendingAuthStore {
  String? saved;
  String? nonce;
  bool cancel = false;
  @override
  Future<AppleCredentialResult> signIn({
    required String requestId,
    required String nonce,
  }) async {
    this.nonce = nonce;
    if (cancel) throw const AppleCredentialException('cancelled');
    return AppleCredentialResult(
      requestId: requestId,
      identityToken: 'id-proof',
      authorizationCode: 'one-time-code',
      firstName: 'Élodie',
      lastName: 'Martin',
    );
  }

  @override
  Future<void> cancelSignIn({required String requestId}) async {}
  @override
  Future<String?> readPendingAuthentication() async => saved;
  @override
  Future<void> writePendingAuthentication(String payload) async {
    if (!validPendingAuthentication(payload, apple: true)) {
      throw StateError('invalid ticket');
    }
    saved = payload;
  }

  @override
  Future<void> clearPendingAuthentication() async => saved = null;
}

class _AccountClient extends ApiClient {
  _AccountClient(this.http) : super(transport: http);
  final _Transport http;

  @override
  Future<UserProfile> me(String token) async {
    final guest = token == 'token-a';
    if (guest && !http.paths.contains('/v1/auth/apple/claim')) return guestA;
    return UserProfile.fromJson({
      'user_id': guest ? 'guest-a' : 'registered-b',
      'email': 'abc@privaterelay.appleid.com',
      'linked_identities': ['apple'],
      'has_password': false,
      'email_verified': true,
    });
  }

  @override
  Future<List<Location>> locations() async => [frankfurt];
  @override
  Future<DeviceList> listDevices(String token) async =>
      const DeviceList(limit: 2, devices: []);
  @override
  Future<void> logout(String token) async {}
}

void main() {
  late _Transport http;
  late _Native native;
  late ApiClient client;
  late AppleAuthApi api;
  setUp(() {
    http = _Transport();
    native = _Native();
    client = ApiClient(transport: http);
    api = AppleAuthApi(client, native);
  });

  GoogleAuthController controller({bool guest = false}) {
    final auth = GoogleAuthController(
      api: api,
      pendingStore: native,
      identity: () => guest
          ? const GoogleIdentitySnapshot(
              userId: 'guest-id',
              accessToken: 'guest-session',
              isGuest: true,
            )
          : const GoogleIdentitySnapshot(),
      admitSession: (result, before, current) async =>
          current() && !guest && result.session.accessToken == 'user-session',
      admitClaim: (before, current) async =>
          current() &&
          guest &&
          before.accessToken == 'guest-session' &&
          http.paths.last.endsWith('/claim'),
    );
    addTearDown(auth.dispose);
    return auth;
  }

  test('073 rollout stays closed even with public OAuth and App Store IDs', () {
    expect([
      IosServices.googleSignIn,
      IosServices.appleSignIn,
      IosServices.appStore,
    ], everyElement(isFalse));
  });

  test('Apple alone is a linked identity without auth_methods', () {
    const data = {
      'user_id': 'apple-user',
      'email': 'abc@privaterelay.appleid.com',
      'has_password': false,
    };
    final profile = UserProfile.fromJson({
      ...data,
      'linked_identities': ['apple'],
    });
    expect(profile.hasPassword, false);
    expect(profile.authMethods, isNull);
    expect(profile.linkedTo('apple'), isTrue);
    expect(profile.linkedTo('google'), isFalse);
    // A method unknown to this version never opens the Apple proof by itself.
    final unlisted = UserProfile.fromJson({
      ...data,
      'auth_methods': ['apple'],
    });
    expect(unlisted.hasPassword, false);
    expect(unlisted.linkedTo('apple'), isFalse);
    for (final extra in [
      {
        'linked_identities': ['apple', 'apple'],
      },
      {'linked_identities': 'apple'},
      {
        'linked_identities': [null],
      },
    ]) {
      expect(
        () => UserProfile.fromJson({...data, ...extra}),
        throwsFormatException,
      );
    }
  });

  void continuation(String status, {bool guest = false}) {
    http.challenge();
    http.reply(200, {
      'status': status,
      'context_token': 'act_rotated',
      'expires_at': _expiry,
    });
    http.reply(200, {
      'status': status,
      'purpose': guest ? 'claim' : 'authenticate',
      'email': 'u@example.test',
      'email_verified': true,
      ..._name,
      'expires_at': _expiry,
    });
  }

  for (final guest in [false, true]) {
    test('Apple native challenge, name and consent, guest=$guest', () async {
      final auth = controller(guest: guest);
      continuation(
        guest ? 'guest_claim_required' : 'registration_required',
        guest: guest,
      );
      await auth.begin(
        guest ? GoogleAuthPurpose.claim : GoogleAuthPurpose.authenticate,
      );
      expect(http.paths, [
        '/v1/auth/browser/context',
        '/v1/auth/apple/challenge',
        '/v1/auth/apple/verify',
        '/v1/auth/apple/context',
      ]);
      expect(http.body(1), {
        'purpose': guest ? 'claim' : 'authenticate',
        'client': 'native',
      });
      expect(native.nonce, 'opaque.NO_HASH');
      expect(http.body(2), {
        'challenge_id': 'test-id',
        'identity_token': 'id-proof',
        'authorization_code': 'one-time-code',
        ..._name,
      });
      expect(http.requests[3].method, 'GET');
      expect(native.saved, contains('act_rotated'));
      for (final secret in [
        'Élodie',
        'one-time-code',
        'opaque.NO_HASH',
        'id-proof',
        'guest-session',
      ]) {
        expect(native.saved, isNot(contains(secret)));
      }
      http.reply(
        guest ? 200 : 201,
        guest
            ? {
                'status': 'authenticated',
                'user_id': 'guest-id',
                'identity_kind': 'registered',
                'email_verified': true,
              }
            : _session,
      );
      await auth.completeProfile(
        countryCode: 'FR',
        termsAccepted: true,
        privacyAccepted: true,
      );
      expect(
        http.paths.last,
        guest ? '/v1/auth/apple/claim' : '/v1/auth/apple/register',
      );
      expect(http.body(4), {
        ..._name,
        'terms_accepted': true,
        'privacy_accepted': true,
        'country_code': 'FR',
      });
      for (final (i, r) in http.requests.indexed) {
        expect(
          r.headers['authorization'],
          i < 2
              ? (guest ? 'Bearer guest-session' : null)
              : i == 2
              ? 'Bearer act_challenge'
              : 'Bearer act_rotated',
        );
        if (i != 0) {
          expect(r.headers['x-fuze-browser-context'], 'bct_test');
          expect(r.headers['x-fuze-auth-generation'], '8');
        }
      }
      expect(auth.state.step, GoogleAuthStep.authenticated);
      expect(native.saved, isNull);
    });
  }

  test('existing linked Apple account opens a session directly', () async {
    http.challenge();
    http.reply(201, _session);
    final auth = controller();
    await auth.begin(GoogleAuthPurpose.authenticate);
    expect(auth.state.step, GoogleAuthStep.authenticated);
    expect(native.saved, isNull);
  });

  for (final email in [true, false]) {
    test('Apple association requires proof, email=$email', () async {
      final auth = controller();
      continuation('link_required');
      await auth.begin(GoogleAuthPurpose.authenticate);
      expect(auth.state.step, GoogleAuthStep.linkRequired);
      if (email) {
        http.reply(202, {});
        await auth.requestEmailLink();
        expect(http.paths.last, '/v1/auth/apple/link/email/request');
        http.reply(201, _session);
        await auth.confirmEmailLink('123456');
        expect(http.paths.last, '/v1/auth/apple/link/email/confirm');
        expect(http.body(5), {'code': '123456'});
      } else {
        http.reply(201, _session);
        await auth.linkWithPassword('example');
        expect(http.paths.last, '/v1/auth/apple/link');
        expect(http.body(4), {'current_password': 'example'});
      }
      expect(auth.state.step, GoogleAuthStep.authenticated);
    });
  }

  test('Apple unavailable never prompts the user', () async {
    http.challenge();
    http.responses.removeLast();
    http.reply(503, {'error': 'apple_auth_disabled'});
    final auth = controller();
    await auth.begin(GoogleAuthPurpose.authenticate);
    expect(native.nonce, isNull);
    expect(auth.state.messageKey, 'google.unavailable');
    expect(http.requests, hasLength(2));
    expect(native.saved, isNull);
  });

  test('cancellation invalidates the challenge without verifying', () async {
    http.challenge();
    http.reply(204, {});
    native.cancel = true;
    await controller().begin(GoogleAuthPurpose.authenticate);
    expect(http.paths.last, '/v1/auth/apple/cancel');
    expect(http.body(2), {'challenge_id': 'test-id'});
    expect(native.saved, isNull);
  });

  test('Apple deletion uses a fresh proof and the same session', () async {
    http.challenge();
    http.reply(200, {'status': 'reauthenticated', 'reauth_token': 'art_test'});
    http.reply(202, {});
    final proof = await api.deletionProof('user-session', check: () {});
    expect(http.body(1), {'purpose': 'delete', 'client': 'native'});
    expect(http.requests[0].headers['authorization'], 'Bearer user-session');
    expect(http.requests[1].headers['authorization'], 'Bearer user-session');
    expect(http.requests[2].headers['authorization'], 'Bearer act_challenge');
    await api.deleteAccount('user-session', proof);
    expect(http.paths.last, '/v1/account/delete');
    expect(http.body(3), {'reauth_token': 'art_test'});
    expect(http.requests[3].headers['authorization'], 'Bearer user-session');
    expect(native.saved, isNull);
  });

  test('a continuation cannot authorize deletion', () async {
    http.challenge();
    http.reply(200, {'status': 'reauthenticated', 'reauth_token': 'act_test'});
    http.reply(204, {});
    await expectLater(
      api.deletionProof('user-session', check: () {}),
      throwsA(isA<ApiProtocolException>()),
    );
    expect(http.paths.last, '/v1/auth/apple/cancel');
    expect(http.paths, isNot(contains('/v1/account/delete')));
  });

  test('provider tickets are never exchanged', () async {
    final browser = GoogleBrowserContext(
      browserContextToken: 'bct',
      authGeneration: 1,
      expiresAt: DateTime.utc(2099),
    );
    for (final (IdentityAuthApi target, String token) in [
      (api, 'gct_other'),
      (api, 'art_proof'),
      (client, 'act_apple'),
    ]) {
      await expectLater(
        target.getGoogleContext(browserContext: browser, contextToken: token),
        throwsA(isA<ApiProtocolException>()),
      );
    }
    expect(http.requests, isEmpty);
  });

  Future<(VpnAppController, SessionStore)> app({bool guest = false}) async {
    final tunnel = InterfaceTunnel();
    final store = SessionStore(tunnel, nativeModel: true);
    if (guest) {
      store.activeUser = 'guest-a';
      store.accountSessions['guest-a'] = session('token-a');
      store.credential = guestCredential;
      store.autoResume = true;
    }
    final c = VpnAppController(
      api: _AccountClient(http),
      sessionStore: store,
      preferences: SessionPreferences(),
      tunnel: tunnel,
      billingApi: InterfaceBilling(),
      appleGateway: native,
      applePendingStore: native,
    );
    addTearDown(c.dispose);
    await c.initialize();
    return (c, store);
  }

  testWidgets('a linked guest keeps its session through Apple conversion', (
    tester,
  ) async {
    final (c, store) = await app(guest: true);
    final original = c.sessionIdentity;
    expect(c.canSubmitGuestClaim, isTrue);
    continuation('guest_claim_required', guest: true);
    await c.appleAuth!.begin(GoogleAuthPurpose.claim);
    expect(c.appleAuth!.state.step, GoogleAuthStep.guestClaimRequired);
    http.reply(200, {
      'status': 'authenticated',
      'user_id': 'guest-a',
      'identity_kind': 'registered',
      'email_verified': true,
    });
    await c.appleAuth!.completeProfile(
      countryCode: 'FR',
      termsAccepted: true,
      privacyAccepted: true,
    );
    await tester.pumpAndSettle();
    expect(c.profile?.linkedTo('apple'), true);
    expect(c.profile?.isGuest, false);
    expect(c.sessionIdentity, same(original));
    expect(c.token, 'token-a');
    expect(store.credential, isNull);
    expect(http.paths.last, '/v1/auth/apple/claim');
  }, variant: iosOnly);

  testWidgets(
    'Apple sign-in and passwordless deletion through the real controller',
    (tester) async {
      final (c, _) = await app();
      await tester.pumpWidget(
        interfaceApp(
          c,
          home: () => AuthenticationPage(controller: c, loginOnly: true),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('auth-apple'));
      expect(button, findsOneWidget);
      expect(find.byKey(const ValueKey('auth-google')), findsNothing);
      http.challenge();
      http.reply(201, _session);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(c.profile?.linkedTo('apple'), true);
      expect(c.canRequestAccountDeletion, isTrue);
      expect(c.token, 'user-session');
      final context = tester.element(find.byType(AuthenticationPage));
      final dialog = showAccountDeletionRequest(context, c);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('delete-account-password')),
        findsNothing,
      );
      http.challenge();
      http.reply(200, {
        'status': 'reauthenticated',
        'reauth_token': 'art_fresh',
      });
      http.reply(202, {});
      final deletion = find.byKey(const ValueKey('delete-account-apple'));
      await tester.ensureVisible(deletion);
      await tester.tap(deletion);
      await tester.pumpAndSettle();
      await dialog;
      expect(c.isSignedIn, false);
      expect(http.paths.last, '/v1/account/delete');
      expect(http.body(http.requests.length - 1), {
        'reauth_token': 'art_fresh',
      });
    },
    variant: iosOnly,
  );
}
