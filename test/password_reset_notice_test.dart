import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/stealth.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';
import 'package:fuzevpn_ios/widgets/account_deletion_dialog.dart';

import 'support/interface_harness.dart';

class _ResetProbe extends InterfaceTunnel implements NetworkReachabilityProbe {
  final answer = Completer<NetworkReachability>();
  int calls = 0;

  @override
  Future<NetworkReachability> networkReachability() {
    calls++;
    return answer.future;
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);
  for (final (guest, scale, refusedLogin) in [
    (false, 1.0, false),
    (false, 3.12, false),
    (true, 1.0, false),
    (true, 3.12, false),
    (false, 3.12, true),
  ]) {
    testWidgets(
      '${refusedLogin ? "login failure" : "reset success"} is visible and '
      'announced on SE, guest=$guest, scale=$scale',
      (tester) async {
        usePhone(tester, phoneSe, textScale: scale);
        final h = guest
            ? await InterfaceHarness.guest()
            : await InterfaceHarness.signedOut();
        addTearDown(h.close);
        await tester.pumpWidget(
          interfaceApp(
            h.controller,
            home: () => guest
                ? AuthenticationDialog(controller: h.controller)
                : WelcomePage(controller: h.controller),
          ),
        );
        await tester.pumpAndSettle();
        if (!guest) {
          await _tap(tester, find.byKey(const ValueKey('welcome-sign-in')));
        }
        final email = find.byKey(const ValueKey('auth-login-email'));
        await tester.scrollUntilVisible(
          email,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        if (refusedLogin) {
          h.api.loginFailure = const ApiException(
            statusCode: 401,
            errorCode: 'invalid_credentials',
          );
          await tester.enterText(email, 'b@example.test');
          await tester.enterText(
            find.byKey(const ValueKey('auth-login-password')),
            'fixture password',
          );
          await _tap(tester, find.byKey(const ValueKey('auth-login-submit')));
          final refusal = french.notice_api_message('invalid_credentials');
          expect(find.text(refusal).hitTestable(), findsOneWidget);
          expect(announced(tester), contains(contains(refusal)));
          return;
        }
        await _tap(tester, find.text(french.action_forgotPassword));
        await tester.enterText(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(TextFormField),
          ),
          'b@example.test',
        );
        await _tap(tester, find.text(french.passwordReset_send));
        expect(find.byType(BottomSheet), findsNothing);
        expect(h.controller.notice?.arguments['code'], 'password_reset_sent');
        final message = french.notice_controller_message(
          'password_reset_sent',
          '',
        );
        expect(find.text(message).hitTestable(), findsOneWidget);
        expect(announced(tester), contains(contains(message)));
        expect(tester.takeException(), isNull);
      },
      variant: iosOnly,
    );
  }

  for (final deletion in [false, true]) {
    final form = deletion ? 'deletion dialog' : 'login sheet';
    for (final outcome in [
      'online',
      'offline',
      'dismiss',
      if (!deletion) 'dismiss notice',
      'retry',
      'second failure',
      'timeout',
    ]) {
      testWidgets('password reset in $form with pending probe: $outcome', (
        tester,
      ) async {
        usePhone(tester, phone15);
        final tunnel = _ResetProbe();
        final h = deletion
            ? await InterfaceHarness.account(
                hasPassword: false,
                withTunnel: tunnel,
              )
            : await InterfaceHarness.signedOut(withTunnel: tunnel);
        addTearDown(h.close);
        h.api.onReset = () async => throw const ApiNetworkException();
        await tester.pumpWidget(
          interfaceApp(
            h.controller,
            home: () => deletion
                ? Scaffold(
                    body: Builder(
                      builder: (context) => TextButton(
                        onPressed: () =>
                            showAccountDeletionRequest(context, h.controller),
                        child: const Text('Delete'),
                      ),
                    ),
                  )
                : AuthenticationPage(controller: h.controller, loginOnly: true),
          ),
        );
        await tester.pumpAndSettle();
        final modal = find.byType(deletion ? AlertDialog : BottomSheet);
        if (deletion) {
          await _tap(tester, find.text('Delete'));
        } else {
          await _tap(tester, find.text(french.action_forgotPassword));
          await tester.enterText(
            find.descendant(of: modal, matching: find.byType(TextFormField)),
            'client@example.test',
          );
        }
        final send = deletion
            ? find.byKey(const ValueKey('delete-account-forgot-password'))
            : find.text(french.passwordReset_send);
        Finder message(String code) => find.descendant(
          of: modal,
          matching: find.text(french.notice_api_message(code)),
        );
        await _tap(tester, send);
        expect(message('network_unavailable'), findsOneWidget);
        expect(h.controller.notice, isNull);
        expect(tunnel.calls, 1);
        if (outcome == 'dismiss') {
          Navigator.of(tester.element(modal)).pop();
          await tester.pumpAndSettle();
        } else if (outcome == 'dismiss notice') {
          await _tap(
            tester,
            find.descendant(
              of: modal,
              matching: find.byTooltip(french.notice_close),
            ),
          );
        } else if (outcome == 'second failure') {
          h.api.onReset = () async => throw const ApiException(
            statusCode: 429,
            errorCode: 'rate_limited',
          );
          await _tap(tester, send);
          expect(h.api.resetCalls, 2);
        } else if (outcome == 'retry') {
          h.api.onReset = null;
          await _tap(tester, send);
          expect(h.api.resetCalls, 2);
        } else if (outcome == 'timeout') {
          await tester.pump(const Duration(seconds: 6));
        }
        tunnel.answer.complete(
          outcome == 'offline'
              ? NetworkReachability.offline
              : NetworkReachability.online,
        );
        await tester.pumpAndSettle();
        if (outcome == 'retry') {
          if (deletion) {
            expect(
              find.text(
                french.notice_controller_message('password_reset_sent', ''),
              ),
              findsOneWidget,
            );
            expect(h.controller.notice, isNull);
          } else {
            expect(modal, findsNothing);
            expect(
              h.controller.notice?.arguments['code'],
              'password_reset_sent',
            );
          }
        } else {
          expect(h.controller.notice, isNull);
          if (outcome == 'dismiss') {
            expect(modal, findsNothing);
          } else if (outcome == 'dismiss notice') {
            expect(modal, findsOneWidget);
            expect(message('api_unreachable'), findsNothing);
            expect(message('network_unavailable'), findsNothing);
          } else if (outcome == 'second failure') {
            expect(modal, findsOneWidget);
            expect(message('api_unreachable'), findsNothing);
            expect(find.text(french.notice_tryAgainLater), findsOneWidget);
          } else {
            final expected = switch (outcome) {
              'offline' => 'network_offline',
              'timeout' => 'network_unavailable',
              _ => 'api_unreachable',
            };
            expect(message(expected), findsOneWidget);
          }
        }
        expect(tester.takeException(), isNull);
      }, variant: iosOnly);
    }
  }
}
