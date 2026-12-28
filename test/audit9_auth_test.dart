import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

const email = ValueKey('auth-login-email');
const password = ValueKey('auth-login-password');
const submit = ValueKey('auth-login-submit');
const signIn = ValueKey('welcome-sign-in');
const confirm = ValueKey('email-challenge-confirm');
const challengeChannel = MethodChannel('com.fuzevpn/security_challenge');
const refused = ApiException(statusCode: 401, errorCode: 'invalid_credentials');

class _Api extends InterfaceApi implements EmailChallengeRepository {
  final proofs = <String?>[];
  @override
  Future<AuthSession> login({
    required String email,
    required String password,
    String? turnstileToken,
  }) async {
    proofs.add(turnstileToken);
    if (turnstileToken == null) {
      throw const ApiException(
        statusCode: 403,
        errorCode: 'turnstile_required',
      );
    }
    throw refused;
  }

  @override
  Future<void> requestPasswordReset(String email, {String? turnstileToken}) =>
      super.requestPasswordReset(email);
}

Future<void> press(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> fields(WidgetTester t) async {
  await t.scrollUntilVisible(
    find.byKey(email),
    150,
    scrollable: find.byType(Scrollable).first,
  );
  await t.enterText(find.byKey(email), 'b@example.test');
  await t.enterText(find.byKey(password), 'fixture password');
  await t.ensureVisible(find.byKey(submit));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    await (FontLoader(
      'Google Sans',
    )..addFont(rootBundle.load('assets/fonts/GoogleSans-Variable.ttf'))).load();
  });
  for (final google in [false, true]) {
    for (final isGuest in [true, false]) {
      for (final scale in [1.0, 3.12]) {
        testWidgets(
          'audit9 login refusal visible guest=$isGuest scale=$scale google=$google',
          (t) async {
            usePhone(t, phoneSe, textScale: scale);
            final h = isGuest
                ? await InterfaceHarness.guest()
                : await InterfaceHarness.signedOut();
            addTearDown(h.close);
            h.api.loginFailure = refused;
            await t.pumpWidget(
              MaterialApp(
                locale: const Locale('fr'),
                supportedLocales: AppLanguages.supportedLocales,
                localeListResolutionCallback: AppLanguages.resolve,
                localizationsDelegates: AppLocalizationDelegates.all,
                theme: FuzeVpnTheme.light(),
                builder: (BuildContext context, Widget? child) =>
                    DeviceProfileScope(
                      profile: DeviceProfile(googleAuthConfigured: google),
                      child: child!,
                    ),
                home: isGuest
                    ? const Scaffold()
                    : WelcomePage(controller: h.controller),
              ),
            );
            await t.pumpAndSettle();
            if (isGuest) {
              unawaited(
                showDialog<void>(
                  context: t.element(find.byType(Scaffold)),
                  barrierDismissible: false,
                  builder: (_) =>
                      AuthenticationDialog(controller: h.controller),
                ),
              );
              await t.pumpAndSettle();
            } else {
              await press(t, find.byKey(signIn));
            }
            await fields(t);
            await press(t, find.byKey(submit));
            expect(h.api.loginCalls, 1);
            expect(
              h.controller.notice?.arguments['code'],
              'invalid_credentials',
            );
            final message = french.notice_api_message('invalid_credentials');
            final target = find.text(message);
            debugPrint(
              'audit9 list=${t.getRect(find.byType(ListView).first)} message=${t.getRect(target)} spoken=${announced(t)}',
            );
            expect(target.hitTestable(), findsOneWidget);
            expect(announced(t), contains(contains(message)));
          },
          variant: iosOnly,
        );
      }
    }
  }
  for (final taps in [1, 2]) {
    for (final accept in [true, false]) {
      testWidgets('audit9 challenge taps=$taps confirm=$accept', (t) async {
        usePhone(t, phone15);
        final api = _Api();
        final tunnel = InterfaceTunnel();
        final ctrl = VpnAppController(
          api: api,
          sessionStore: SessionStore(tunnel, nativeModel: true),
          preferences: SessionPreferences(),
          tunnel: tunnel,
          billingGateway: InterfaceShop(),
          billingApi: InterfaceBilling(),
        );
        addTearDown(() async {
          ctrl.dispose();
          await tunnel.close();
        });
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          challengeChannel,
          (call) async => {
            'requestId': call.arguments['requestId'],
            'token': 'test-proof',
          },
        );
        await ctrl.initialize();
        await t.pumpWidget(
          interfaceApp(ctrl, home: () => WelcomePage(controller: ctrl)),
        );
        await t.pumpAndSettle();
        await press(t, find.byKey(signIn));
        await fields(t);
        await t.tap(find.byKey(submit));
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        expect(find.byKey(confirm), findsOneWidget);
        final target = accept
            ? find.byKey(confirm)
            : find.text(french.action_cancel);
        final point = t.getCenter(target);
        for (var i = 0; i < taps; i++) {
          await t.tapAt(point);
        }
        await t.pumpAndSettle();
        debugPrint(
          'audit9 page=${find.byType(AuthenticationPage).evaluate().length} welcome=${find.byKey(signIn).evaluate().length} proofs=${api.proofs} notice=${ctrl.notice?.messageKey}',
        );
        expect(api.proofs, [null, if (accept) 'test-proof']);
        expect(find.byType(AuthenticationPage), findsOneWidget);
        expect(
          t.widget<TextFormField>(find.byKey(email)).controller!.text,
          'b@example.test',
        );
        expect(ctrl.isAuthenticating, isFalse);
      }, variant: iosOnly);
    }
  }
}
