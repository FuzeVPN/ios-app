// Deleting an account: a registered one is confirmed by its password on the
// server's own route, a guest asks on a route the server may not have, and
// every refusal says what to do next. The confirmation holds while the page
// below it changes.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

import 'support/audit5_comptes_harness.dart' as accounts;
import 'support/interface_harness.dart';

const _wrongPassword = ApiException(
  statusCode: 401,
  errorCode: 'invalid_current_password',
);
const _notDeployed = ApiException(statusCode: 404, errorCode: 'api_error');
const _closedToGuests = ApiException(
  statusCode: 409,
  errorCode: 'account_login_required',
);
const _timeout = ApiNetworkException(code: 'network_timeout');
const _dropped = VpnRuntimeState(
  phase: VpnRuntimePhase.error,
  messageCode: 'tunnel_disconnected',
);

final _warning = find.byKey(const ValueKey('delete-account-warning'));
final _failure = find.byKey(const ValueKey('delete-account-failure'));
final _password = find.byKey(const ValueKey('delete-account-password'));
final _retry = find.widgetWithText(FilledButton, french.action_retry);
// The account page behind the box offers it too.
final _support = find.descendant(
  of: find.byType(AlertDialog),
  matching: find.text(french.settings_contactSupport),
);

class _Transport extends ApiHttpTransport {
  _Transport(this.status, [this.body = '']);
  final int status;
  final String body;
  final sent = <ApiHttpRequest>[];

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    sent.add(request);
    return ApiHttpResponse(statusCode: status, headers: {}, body: body);
  }
}

/// The addresses opened outside the app.
List<String> _links(WidgetTester tester) {
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  final opened = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method != 'launch') return null;
    opened.add((call.arguments as Map<Object?, Object?>)['url']! as String);
    return true;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return opened;
}

/// Opens the confirmation from the account page.
Future<void> _open(WidgetTester tester, InterfaceHarness h) async {
  await h.showHome(tester);
  await tester.tap(find.text(french.nav_account));
  await tester.pumpAndSettle();
  final delete = find.byKey(const ValueKey('delete-account'));
  await scrollToSee(tester, delete);
  await tester.tap(delete);
  await tester.pumpAndSettle();
  expect(_warning, findsOneWidget);
}

Finder _said(String text) =>
    find.descendant(of: _failure, matching: find.text(text));

Future<void> _tapSeen(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  Future<InterfaceHarness> registered(
    WidgetTester tester, {
    bool? hasPassword = true,
    Phone phone = phoneSe,
  }) async {
    usePhone(tester, phone);
    final h = await InterfaceHarness.account(hasPassword: hasPassword);
    addTearDown(h.close);
    return h;
  }

  Future<InterfaceHarness> guest(WidgetTester tester) async {
    usePhone(tester, phoneSe);
    final h = await InterfaceHarness.guest();
    addTearDown(h.close);
    return h;
  }

  group('the request of a registered account', () {
    for (final status in [202, 200, 204, 400, 401, 404, 409, 429, 500]) {
      test('is accepted by the answer 202 only ($status)', () async {
        final transport = _Transport(status);
        final pending = ApiClient(
          transport: transport,
        ).deleteAccount('session-token', currentPassword: 'mot de passe é"');
        if (status == 202) {
          await pending;
        } else {
          await expectLater(pending, throwsA(isA<ApiFailure>()));
        }
        final request = transport.sent.single;
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/account/delete');
        expect(request.uri.query, isEmpty);
        expect(request.headers['authorization'], 'Bearer session-token');
        expect(jsonDecode(request.body!), {
          'current_password': 'mot de passe é"',
        });
      });
    }

    test('leaves its password out of the failure', () async {
      final client = ApiClient(
        transport: _Transport(401, '{"error":"invalid_current_password"}'),
      );
      await expectLater(
        client.deleteAccount('session-token', currentPassword: 'secret-word'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.errorCode, 'code', 'invalid_current_password')
              .having((e) => '$e', 'text', isNot(contains('secret-word'))),
        ),
      );
    });
  });

  group('a registered account', () {
    for (final phone in phones) {
      testWidgets('$phone: is deleted with its password', (tester) async {
        final h = await registered(tester, phone: phone);
        await _open(tester, h);
        await tester.ensureVisible(_password);
        expect(find.text(french.account_deletionPassword), findsOneWidget);
        expect(tester.widget<TextField>(_password).obscureText, isTrue);
        await confirmDeletion(tester, password: 'the password');
        expect(h.api.deletionPasswords, ['the password']);
        expect(h.controller.isSignedIn, isFalse);
        expect(h.controller.notice?.messageKey, 'account.deletionAccepted');
        expect(find.byType(AlertDialog), findsNothing);
      }, variant: iosOnly);
    }

    testWidgets('sends nothing without a password', (tester) async {
      final h = await registered(tester);
      await _open(tester, h);
      await _tapSeen(
        tester,
        find.byKey(const ValueKey('delete-account-continue')),
      );
      expect(h.api.deletions, 0);
      expect(_warning, findsOneWidget);
      expect(find.text(french.validation_required), findsOneWidget);
      await tester.enterText(_password, 'a');
      await tester.pump();
      expect(find.text(french.validation_required), findsNothing);
    }, variant: iosOnly);

    testWidgets('stays signed in after a wrong password, asked again at once', (
      tester,
    ) async {
      final h = await registered(tester);
      await _open(tester, h);
      h.api.deletionFailure = _wrongPassword;
      await confirmDeletion(tester, password: 'wrong');
      expect(h.api.deletionPasswords, ['wrong']);
      expect(h.controller.isSignedIn, isTrue);
      expect(h.store.accountSessions['registered-b'], isNotNull);
      expect(_failure, findsNothing);
      expect(
        fullySeen(tester, find.text(french.account_deletionWrongPassword)),
        isTrue,
      );
      // The refused password is not kept.
      expect(tester.widget<TextField>(_password).controller!.text, isEmpty);
      expect(h.controller.notice, isNull);

      h.api.deletionFailure = null;
      await confirmDeletion(tester, password: 'right');
      expect(h.api.deletionPasswords, ['wrong', 'right']);
      expect(h.controller.isSignedIn, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
    }, variant: iosOnly);

    testWidgets('can give up after a wrong password', (tester) async {
      final h = await registered(tester);
      await _open(tester, h);
      h.api.deletionFailure = _wrongPassword;
      await confirmDeletion(tester);
      await _tapSeen(
        tester,
        find.byKey(const ValueKey('delete-account-cancel')),
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(h.api.deletions, 1);
      expect(h.controller.isSignedIn, isTrue);
    }, variant: iosOnly);

    for (final (name, failure, text) in <(String, ApiException, String)>[
      (
        'a payment in progress',
        const ApiException(
          statusCode: 409,
          errorCode: 'billing_operation_in_progress',
        ),
        french.account_deletionPaymentPending,
      ),
      (
        'too many requests',
        const ApiException(
          statusCode: 429,
          errorCode: 'rate_limited',
          retryAfterSeconds: 2700,
        ),
        french.notice_retryAfterMinutes(45),
      ),
      (
        'too many requests without a delay',
        const ApiException(statusCode: 429, errorCode: 'rate_limited'),
        french.notice_tryAgainLater,
      ),
      (
        'a server failure',
        const ApiException(statusCode: 500, errorCode: 'server_error'),
        french.account_deletionFailed,
      ),
    ]) {
      testWidgets('is told of $name', (tester) async {
        final h = await registered(tester);
        await _open(tester, h);
        h.api.deletionFailure = failure;
        await confirmDeletion(tester);
        expect(h.api.deletions, 1);
        expect(h.controller.isSignedIn, isTrue);
        expect(fullySeen(tester, _said(text)), isTrue);
        // Trying again asks for the password again.
        await tester.tap(_retry);
        await tester.pumpAndSettle();
        expect(h.api.deletions, 1);
        expect(tester.widget<TextField>(_password).controller!.text, isEmpty);
        expect(find.text(french.account_deletionWrongPassword), findsNothing);
      }, variant: iosOnly);
    }

    for (final reset in [false, true]) {
      testWidgets(
        'audit7 keep support reference in deletion dialog reset=$reset',
        (tester) async {
          final h = await registered(tester, hasPassword: !reset);
          await _open(tester, h);
          final problem = ApiException.fromResponse(
            statusCode: 500,
            body: '{"error":"server_error","request_id":"R7A"}',
          );
          expect(problem.requestId, 'R7A');
          if (reset) {
            h.api.onReset = () async => throw problem;
            await _tapSeen(
              tester,
              find.byKey(const ValueKey('delete-account-forgot-password')),
            );
          } else {
            h.api.deletionFailure = problem;
            await confirmDeletion(tester);
            expect(h.api.deletions, 1);
          }
          expect(h.controller.isSignedIn, isTrue);
          expect(find.textContaining('R7A', findRichText: true), findsWidgets);
        },
        variant: iosOnly,
      );
    }

    for (final reset in [false, true]) {
      testWidgets('copies only the active support reference (reset=$reset)', (
        tester,
      ) async {
        final h = await registered(tester, hasPassword: !reset);
        await _open(tester, h);
        final problem = ApiException.fromResponse(
          statusCode: 500,
          body: '{"error":"server_error","request_id":"R7A","extra":"private"}',
        );
        final forgot = find.byKey(
          const ValueKey('delete-account-forgot-password'),
        );
        if (reset) {
          h.api.onReset = () async => throw problem;
          await _tapSeen(tester, forgot);
        } else {
          h.api.deletionFailure = problem;
          await confirmDeletion(tester, password: 'private');
        }

        final messenger = tester.binding.defaultBinaryMessenger;
        final copied = <String>[];
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        const reference = 'API-HTTP-500 \u00b7 server_error \u00b7 R7A';
        final dialog = find.byType(AlertDialog);
        expect(
          find.descendant(of: dialog, matching: find.textContaining(reference)),
          findsOneWidget,
        );
        final copy = find.descendant(
          of: dialog,
          matching: find.byKey(const ValueKey('notice-copy-reference')),
        );
        await _tapSeen(tester, copy);
        expect(copied, [reference]);
        if (reset) {
          h.api.onReset = null;
          await _tapSeen(tester, forgot);
        } else {
          h.api.deletionFailure = null;
          await _tapSeen(tester, _retry);
          await confirmDeletion(tester);
        }
        expect(find.textContaining('R7A'), findsNothing);
        expect(copy, findsNothing);
        expect(tester.takeException(), isNull);
      }, variant: iosOnly);
    }

    testWidgets('signed out while the server answers sees nothing more', (
      tester,
    ) async {
      final h = await registered(tester);
      await _open(tester, h);
      final answer = Completer<void>();
      h.api.deletionGate = answer.future;
      h.api.deletionFailure = _wrongPassword;
      await confirmDeletion(tester);
      expect(h.api.deletions, 1);
      await h.controller.signOut();
      answer.complete();
      await tester.pumpAndSettle();
      expect(h.controller.isSignedIn, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
      expect(h.controller.notice, isNull);
    }, variant: iosOnly);

    for (final presses in [1, 2]) {
      testWidgets('reset keeps deletion disabled after $presses taps', (
        tester,
      ) async {
        final h = await registered(tester, phone: phone15);
        final gate = Completer<void>();
        h.api.onReset = () => gate.future;
        await _open(tester, h);
        final send = find.byKey(
          const ValueKey('delete-account-forgot-password'),
        );
        final confirm = find.byKey(const ValueKey('delete-account-continue'));
        await tester.ensureVisible(send);
        await tester.pumpAndSettle();
        // Both taps can reach the same button before its next build.
        for (var i = 0; i < presses; i++) {
          await tester.tap(send);
        }
        await tester.pumpAndSettle();
        expect(h.api.resetCalls, 1);
        expect(h.controller.isAuthenticating, isTrue);
        expect(tester.widget<TextButton>(send).enabled, isFalse);
        expect(tester.widget<FilledButton>(confirm).enabled, isFalse);
        expect(_support, findsNothing);
        gate.complete();
        await tester.pumpAndSettle();
        expect(tester.widget<TextButton>(send).enabled, isTrue);
        expect(tester.widget<FilledButton>(confirm).enabled, isTrue);
        expect(_support, findsNothing);
        expect(h.api.deletions, 0);
        expect(tester.takeException(), isNull);
      }, variant: iosOnly);
    }

    testWidgets('without a password is sent the link to choose one', (
      tester,
    ) async {
      final h = await registered(tester, hasPassword: false);
      await _open(tester, h);
      // A Google password must not be typed here.
      expect(_password, findsNothing);
      expect(
        find.byKey(const ValueKey('delete-account-continue')),
        findsNothing,
      );
      await _tapSeen(
        tester,
        find.byKey(const ValueKey('delete-account-forgot-password')),
      );
      expect(h.api.resetEmails, ['b@example.test']);
      expect(h.api.deletions, 0);
      final sent = find.text(
        french.notice_controller_message('password_reset_sent', ''),
      );
      await tester.ensureVisible(sent);
      await tester.pumpAndSettle();
      expect(sent, findsOneWidget);
      expect(_support, findsNothing);
      // Said in the dialog, it is not left on the page.
      expect(h.controller.notice, isNull);
      expect(h.controller.isSignedIn, isTrue);
    }, variant: iosOnly);

    testWidgets('whose link is refused can reach the support', (tester) async {
      final opened = _links(tester);
      final h = await registered(tester, hasPassword: false);
      await _open(tester, h);
      h.api.onReset = () async =>
          throw const ApiException(statusCode: 403, errorCode: 'refused');
      await _tapSeen(
        tester,
        find.byKey(const ValueKey('delete-account-forgot-password')),
      );
      await _tapSeen(tester, _support);
      expect(opened, ['mailto:contact@fuzevpn.com']);
      expect(h.controller.isSignedIn, isTrue);
    }, variant: iosOnly);

    testWidgets('of an older API is still asked for its password', (
      tester,
    ) async {
      final h = await registered(tester, hasPassword: null);
      await _open(tester, h);
      expect(_password, findsOneWidget);
    }, variant: iosOnly);
  });

  group('a guest', () {
    for (final (name, refusal) in [
      ('the route is missing', _notDeployed),
      ('the route is closed to guests', _closedToGuests),
    ]) {
      testWidgets('reaches the support when $name', (tester) async {
        final opened = _links(tester);
        final h = await guest(tester);
        await _open(tester, h);
        expect(_password, findsNothing);
        h.api.deletionFailure = refusal;
        await _tapSeen(
          tester,
          find.byKey(const ValueKey('delete-account-continue')),
        );
        expect(h.api.deletions, 1);
        expect(h.api.deletionPasswords, isEmpty);
        expect(h.controller.isSignedIn, isTrue);
        expect(
          fullySeen(tester, _said(french.account_deletionUnavailable)),
          isTrue,
        );
        // The same request would be refused again.
        expect(_retry, findsNothing);
        await tester.tap(_support);
        await tester.pumpAndSettle();
        expect(opened, ['mailto:contact@fuzevpn.com']);
        expect(find.byType(AlertDialog), findsNothing);
        expect(h.api.deletions, 1);
      }, variant: iosOnly);
    }

    testWidgets('tries again after a cut, without any password', (
      tester,
    ) async {
      final h = await guest(tester);
      await _open(tester, h);
      h.api.deletionFailure = const ApiNetworkException();
      await _tapSeen(
        tester,
        find.byKey(const ValueKey('delete-account-continue')),
      );
      expect(_said(french.account_deletionFailed), findsOneWidget);
      h.api.deletionFailure = null;
      await tester.tap(_retry);
      await tester.pumpAndSettle();
      expect(h.api.deletions, 2);
      expect(h.api.deletionPasswords, isEmpty);
      expect(h.controller.isSignedIn, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
    }, variant: iosOnly);
  });

  testWidgets('a guest registered meanwhile is asked for the password', (
    tester,
  ) async {
    final h = await guest(tester);
    await _open(tester, h);
    h.api.deletionFailure = const ApiNetworkException();
    await _tapSeen(
      tester,
      find.byKey(const ValueKey('delete-account-continue')),
    );
    h.controller.profile = UserProfile(
      userId: h.controller.profile!.userId,
      email: 'b@example.test',
      emailVerified: true,
      canUseVpn: true,
    );
    await tester.tap(_retry);
    await tester.pumpAndSettle();
    expect(h.api.deletions, 1);
    expect(_password, findsOneWidget);
  }, variant: iosOnly);

  // The shared notice comes or goes above the row that opened the dialog,
  // which moves it.
  group('the confirmation holds when', () {
    testWidgets('a notice comes: the tunnel drops', (tester) async {
      final h = await registered(tester);
      await _open(tester, h);
      h.tunnel.emit(_dropped);
      await tester.pumpAndSettle();
      expect(h.controller.notice, isNotNull);
      await confirmDeletion(tester);
      expect(h.api.deletions, 1);
      expect(h.controller.isSignedIn, isFalse);
    }, variant: iosOnly);

    testWidgets('a notice comes: dropped while the app was left', (
      tester,
    ) async {
      final h = await registered(tester);
      await _open(tester, h);
      h.controller.onAppPaused(hidden: true);
      h.tunnel.state = _dropped;
      await tester.runAsync(() async {
        unawaited(h.controller.onAppResumed());
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(h.controller.notice, isNotNull);
      await confirmDeletion(tester);
      expect(h.api.deletions, 1);
      expect(h.controller.isSignedIn, isFalse);
    }, variant: iosOnly);

    testWidgets('a notice goes: the locations load again', (tester) async {
      final h = await registered(tester);
      h.api.locationsFailure = const ApiNetworkException();
      await h.controller.refreshLocations();
      expect(h.controller.notice, isNotNull);
      await _open(tester, h);
      h.api.locationsFailure = null;
      await h.controller.refreshLocations();
      await tester.pumpAndSettle();
      expect(h.controller.notice, isNull);
      await confirmDeletion(tester);
      expect(h.api.deletions, 1);
      expect(h.controller.isSignedIn, isFalse);
    }, variant: iosOnly);

    testWidgets('it is refused: nothing is sent', (tester) async {
      final h = await registered(tester);
      await _open(tester, h);
      h.tunnel.emit(_dropped);
      await tester.pumpAndSettle();
      await _tapSeen(
        tester,
        find.byKey(const ValueKey('delete-account-cancel')),
      );
      expect(h.api.deletions, 0);
      expect(h.controller.isSignedIn, isTrue);
    }, variant: iosOnly);
  });

  group('a wrong password', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    Future<accounts.AccountsHarness> signedIn() async {
      final h = accounts.AccountsHarness.registered();
      addTearDown(h.dispose);
      await h.start();
      return h;
    }

    Future<String?> ask(accounts.AccountsHarness h, Object? failure) async {
      if (failure != null) h.server.down['deletion'] = failure;
      final notice = await h.controller.requestAccountDeletion(
        h.controller.sessionIdentity!,
        password: 'account-password',
      );
      h.server.down.remove('deletion');
      return notice?.messageKey;
    }

    test('neither renews the session nor sends the request twice', () async {
      final h = await signedIn();
      // What a renewal would return.
      h.store.session = AuthSession(
        accessToken: 'renewed-token',
        expiresAt: DateTime.utc(2099),
      );
      h.server.sessions['renewed-token'] = h.server.registeredAccount;
      expect(await ask(h, _wrongPassword), 'account.deletionWrongPassword');
      expect(h.server.count('deletion'), 1);
      expect(h.controller.token, 'stored-token');
      expect(h.controller.isSignedIn, isTrue);
      expect(h.store.causes, isEmpty);
      expect(h.store.purges, isEmpty);
    });

    test('of a revoked session is not taken for a deletion', () async {
      final h = await signedIn();
      expect(await ask(h, _timeout), 'account.deletionFailed');
      h.store.refuseRenewal = true;
      expect(await ask(h, _wrongPassword), 'account.deletionWrongPassword');
      expect(h.controller.isSignedIn, isTrue);
      // The server just answered for this account: a later refusal of the
      // session is an expiry again.
      h.server.sessions.clear();
      await h.controller.refreshDevices();
      await pumpEventQueue();
      expect(h.controller.isSignedIn, isFalse);
      expect(h.store.purges, isEmpty);
      expect(h.store.causes, isNot(contains(SessionEndCause.deletedAccount)));
    });

    test('is told apart from the refusal that follows a deletion', () async {
      final h = await signedIn();
      expect(await ask(h, _timeout), 'account.deletionFailed');
      // The first request was processed: its session is revoked.
      h.server.sessions.clear();
      h.store.refuseRenewal = true;
      expect(await ask(h, null), isNull);
      await pumpEventQueue();
      expect(h.controller.isSignedIn, isFalse);
      expect(
        h.controller.notice?.messageKey,
        'account.deletionProbablyProcessed',
      );
      expect(h.store.causes, contains(SessionEndCause.deletedAccount));
    });
  });
}
