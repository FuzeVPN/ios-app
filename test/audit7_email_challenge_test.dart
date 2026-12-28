import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/widgets/account_deletion_dialog.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

const _channel = MethodChannel('com.fuzevpn/security_challenge');
const _email = 'b@example.test';
const _password = 'fixture password';
const _confirm = ValueKey('email-challenge-confirm');

class _Server extends ApiHttpTransport {
  final requests = <ApiHttpRequest>[];
  final replies = <ApiHttpResponse>[];

  void respond(int status, [String? error]) {
    replies.add(
      ApiHttpResponse(
        statusCode: status,
        headers: {
          'cache-control': 'no-store',
          if (status == 503) 'retry-after': '75',
        },
        body: jsonEncode({
          if (error != null) 'error': error,
          if (status == 201) ...{
            'access_token': 'token-b',
            'expires_at': '2099-01-01T00:00:00Z',
          },
        }),
      ),
    );
  }

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    return replies.removeAt(0);
  }
}

class _Api extends InterfaceApi implements EmailChallengeRepository {
  final server = _Server();
  late final client = ApiClient(transport: server);

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
    String? turnstileToken,
  }) => client.login(
    email: email,
    password: password,
    turnstileToken: turnstileToken,
  );

  @override
  Future<void> requestPasswordReset(String email, {String? turnstileToken}) =>
      client.requestPasswordReset(email, turnstileToken: turnstileToken);
}

class _Harness {
  final api = _Api();
  final tunnel = InterfaceTunnel();
  late final store = SessionStore(tunnel, nativeModel: true);
  late final controller = VpnAppController(
    api: api,
    sessionStore: store,
    preferences: SessionPreferences(),
    tunnel: tunnel,
    billingGateway: InterfaceShop(),
    billingApi: InterfaceBilling(),
  );
  final challenges = <MethodCall>[];
  bool cancel = false;
  Completer<void>? wait;

  Future<void> show(
    WidgetTester tester, {
    bool deletion = false,
    bool guest = false,
  }) async {
    addTearDown(() async {
      controller.dispose();
      await tunnel.close();
    });
    usePhone(tester, phone15);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      challenges.add(call);
      await wait?.future;
      if (cancel) throw PlatformException(code: 'cancelled');
      return {
        'requestId': call.arguments['requestId'],
        'token': 'test-proof-${challenges.length}',
      };
    });
    if (deletion || guest) {
      store.activeUser = guest ? 'guest-a' : 'registered-b';
      store.accountSessions[store.activeUser!] = session(
        guest ? 'token-a' : 'token-b',
      );
      if (guest) {
        store.credential = guestCredential;
        store.autoResume = true;
      }
      if (deletion) api.hasPassword = false;
    }
    await controller.initialize();
    await tester.pumpWidget(
      interfaceApp(
        controller,
        home: () => AuthenticationPage(controller: controller, loginOnly: true),
      ),
    );
    await tester.pumpAndSettle();
    if (deletion) {
      unawaited(
        showAccountDeletionRequest(
          tester.element(find.byType(AuthenticationPage)),
          controller,
        ),
      );
      await tester.pumpAndSettle();
    }
  }

  Future<void> signIn(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-email')),
      _email,
    );
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-password')),
      _password,
    );
    await press(tester, find.byKey(const ValueKey('auth-login-submit')));
  }

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  void checkPrompt(String action) {
    expect(api.server.requests, hasLength(1));
    expect(
      jsonDecode(api.server.requests.first.body!),
      isNot(contains('turnstile_token')),
    );
    final call = challenges.single;
    expect(call.method, 'solve');
    expect(
      (call.arguments as Map).keys,
      unorderedEquals(['requestId', 'title', 'cancelLabel', 'action']),
    );
    expect(call.arguments['action'], action);
    expect(call.arguments.toString(), isNot(contains(_password)));
    expect(call.arguments.toString(), isNot(contains(_email)));
    expect(find.byKey(_confirm), findsOneWidget);
  }
}

void main() {
  for (final guest in [false, true]) {
    testWidgets('login waits for a manual confirmation, guest=$guest', (
      tester,
    ) async {
      final h = _Harness();
      await h.show(tester, guest: guest);
      h.api.server
        ..respond(403, 'turnstile_required')
        ..respond(201);
      await h.signIn(tester);
      h.checkPrompt('login');
      if (guest) expect(h.controller.profile?.isGuest, isTrue);
      await h.press(tester, find.byKey(_confirm));
      await tester.pumpAndSettle();
      expect(h.api.server.requests, hasLength(2));
      expect(jsonDecode(h.api.server.requests.last.body!), {
        'email': _email,
        'password': _password,
        'turnstile_token': 'test-proof-1',
      });
      expect(h.controller.profile?.userId, 'registered-b');
    }, variant: iosOnly);
  }

  for (final deletion in [false, true]) {
    testWidgets('reset asks for password_reset, deletion=$deletion', (
      tester,
    ) async {
      final h = _Harness();
      await h.show(tester, deletion: deletion);
      h.api.server
        ..respond(403, 'turnstile_required')
        ..respond(202);
      if (deletion) {
        await h.press(
          tester,
          find.byKey(const ValueKey('delete-account-forgot-password')),
        );
      } else {
        await h.press(tester, find.text(french.action_forgotPassword));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField).last, _email);
        await h.press(tester, find.text(french.passwordReset_send));
      }
      h.checkPrompt('password_reset');
      await h.press(tester, find.byKey(_confirm));
      await tester.pumpAndSettle();
      expect(h.api.server.requests, hasLength(2));
      expect(jsonDecode(h.api.server.requests.last.body!), {
        'email': _email,
        'turnstile_token': 'test-proof-1',
      });
      expect(h.api.deletions, 0);
      expect(
        find.text(french.notice_controller_message('password_reset_sent', '')),
        findsOneWidget,
      );
    }, variant: iosOnly);
  }

  for (final outcome in [
    'native cancellation',
    'dismissal',
    'expiry',
    'invalid',
    'unavailable',
  ]) {
    testWidgets('no implicit retry after $outcome', (tester) async {
      final h = _Harness();
      await h.show(tester);
      h.api.server.respond(403, 'turnstile_required');
      h.cancel = outcome == 'native cancellation';
      await h.signIn(tester);
      if (!h.cancel) {
        h.checkPrompt('login');
        switch (outcome) {
          case 'dismissal':
            await tester.tap(find.text(french.action_cancel));
          case 'expiry':
            await tester.pump(const Duration(minutes: 5));
          case 'invalid':
            h.api.server.respond(403, 'turnstile_invalid');
            await h.press(tester, find.byKey(_confirm));
          case 'unavailable':
            h.api.server.respond(503, 'turnstile_unavailable');
            await h.press(tester, find.byKey(_confirm));
            await tester.pumpAndSettle();
            await h.signIn(tester);
            expect(h.controller.notice?.arguments['seconds'], greaterThan(60));
        }
      }
      await tester.pumpAndSettle();
      expect(h.challenges, hasLength(1));
      expect(
        h.api.server.requests,
        hasLength(['invalid', 'unavailable'].contains(outcome) ? 2 : 1),
      );
      expect(h.controller.isAuthenticating, isFalse);
      expect(h.controller.isSignedIn, isFalse);
      expect(h.controller.notice?.titleKey, startsWith('google.challenge'));
      expect(find.byKey(_confirm), findsNothing);
    }, variant: iosOnly);
  }

  testWidgets('the form owns the prompt and duplicate logins stay blocked', (
    tester,
  ) async {
    final h = _Harness();
    await h.show(tester);
    h.api.server.respond(403, 'turnstile_required');
    h.wait = Completer<void>();
    await h.signIn(tester);
    expect(h.challenges, hasLength(1));
    expect(
      await h.controller.signIn(email: _email, password: _password),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    h.wait!.complete();
    await tester.pumpAndSettle();
    expect(h.api.server.requests, hasLength(1));
    expect(h.controller.isAuthenticating, isFalse);
    expect(h.controller.isSignedIn, isFalse);
    expect(find.byKey(_confirm), findsNothing);
  }, variant: iosOnly);

  testWidgets('a refused password consumes its proof and keeps the guest', (
    tester,
  ) async {
    final h = _Harness();
    await h.show(tester, guest: true);
    h.api.server
      ..respond(403, 'turnstile_required')
      ..respond(401, 'invalid_credentials')
      ..respond(403, 'turnstile_required')
      ..respond(201);
    await h.signIn(tester);
    await h.press(tester, find.byKey(_confirm));
    await tester.pumpAndSettle();
    expect(h.controller.profile?.isGuest, isTrue);
    expect(h.controller.notice?.arguments['code'], 'invalid_credentials');
    await h.signIn(tester);
    await h.press(tester, find.byKey(_confirm));
    await tester.pumpAndSettle();
    expect(h.controller.profile?.userId, 'registered-b');
    expect(
      h.api.server.requests.map((r) => jsonDecode(r.body!)['turnstile_token']),
      [null, 'test-proof-1', null, 'test-proof-2'],
    );
  }, variant: iosOnly);

  testWidgets('a normal login and a rate limit do not open the challenge', (
    tester,
  ) async {
    final h = _Harness();
    await h.show(tester);
    h.api.server
      ..respond(429, 'rate_limited')
      ..respond(201);
    await h.signIn(tester);
    await tester.pumpAndSettle();
    expect(h.api.server.requests, hasLength(1));
    await h.signIn(tester);
    await tester.pumpAndSettle();
    expect(h.challenges, isEmpty);
    expect(h.controller.isSignedIn, isTrue);
    for (final request in h.api.server.requests) {
      expect(jsonDecode(request.body!), isNot(contains('turnstile_token')));
    }
  }, variant: iosOnly);
}
