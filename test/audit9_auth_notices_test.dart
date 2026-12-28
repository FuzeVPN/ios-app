import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/features/auth/guest_claim_page.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

class _Api extends InterfaceApi {
  _Api(this.code);
  final String code;
  int claims = 0;
  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) async {
    claims++;
    throw ApiException(statusCode: 409, errorCode: code);
  }
}

Future<void> _press(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  expect(f.hitTestable(), findsOneWidget);
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);
  for (final scale in [1.0, 2.35, 3.12]) {
    for (final code in ['email_exists', 'guest_checkout_pending']) {
      testWidgets('audit9 guest claim $code visible scale=$scale', (t) async {
        usePhone(t, phoneSe, textScale: scale);
        final api = _Api(code);
        final tunnel = InterfaceTunnel();
        final store = SessionStore(tunnel, nativeModel: true)
          ..activeUser = 'guest-a'
          ..accountSessions['guest-a'] = session('token-a')
          ..credential = guestCredential
          ..autoResume = true;
        final controller = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: SessionPreferences(),
          tunnel: tunnel,
          billingGateway: InterfaceShop(),
          billingApi: InterfaceBilling(),
        );
        addTearDown(() async {
          controller.dispose();
          await tunnel.close();
        });
        await controller.initialize();
        expect(controller.canSubmitGuestClaim, isTrue);
        await t.pumpWidget(
          interfaceApp(
            controller,
            home: () => GuestClaimPage(controller: controller),
          ),
        );
        await t.pumpAndSettle();
        final email = find.byKey(const ValueKey('guest-claim-email'));
        await t.scrollUntilVisible(
          email,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await t.enterText(email, 'b@example.test');
        await t.enterText(
          find.byKey(const ValueKey('guest-claim-password')),
          'fixture password',
        );
        await t.pumpAndSettle();
        final submit = find.byKey(const ValueKey('guest-claim-submit'));
        await t.scrollUntilVisible(
          submit,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        await _press(t, submit);
        expect(api.claims, 1);
        expect(
          controller.guestMessageKey,
          code == 'email_exists'
              ? 'guest.emailExists'
              : 'guest.webCheckoutPending',
        );
        final message = code == 'email_exists'
            ? AppCopy.resolve(french, 'guest.emailExists')
            : french.notice_api_message(code);
        final target = find.text(message);
        debugPrint(
          'audit9 list=${t.getRect(find.byType(ListView).first)} message=${target.evaluate().isEmpty ? "not mounted" : t.getRect(target)} spoken=${announced(t)}',
        );
        expect(
          target.hitTestable(at: const Alignment(0, -0.95)),
          findsOneWidget,
        );
        expect(announced(t), contains(contains(message)));
      }, variant: iosOnly);
    }
    testWidgets('audit9 reset error visible scale=$scale', (t) async {
      usePhone(t, phoneSe, textScale: scale);
      final h = await InterfaceHarness.signedOut();
      addTearDown(h.close);
      h.api.onReset = () async => throw const ApiNetworkException();
      await t.pumpWidget(
        interfaceApp(
          h.controller,
          home: () => WelcomePage(controller: h.controller),
        ),
      );
      await t.pumpAndSettle();
      await _press(t, find.byKey(const ValueKey('welcome-sign-in')));
      final forgot = find.text(french.action_forgotPassword);
      await t.scrollUntilVisible(
        forgot,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await _press(t, forgot);
      final sheet = find.byType(BottomSheet);
      await t.enterText(
        find.descendant(of: sheet, matching: find.byType(TextFormField)),
        'b@example.test',
      );
      await t.pumpAndSettle();
      await _press(t, find.text(french.passwordReset_send));
      expect(h.api.resetCalls, 1);
      expect(h.controller.notice, isNull);
      final message = french.notice_api_message('network_unavailable');
      final target = find.descendant(of: sheet, matching: find.text(message));
      debugPrint(
        'audit9 sheet=${t.getRect(sheet)} message=${target.evaluate().isEmpty ? "not mounted" : t.getRect(target)} spoken=${announced(t)}',
      );
      expect(target.hitTestable(at: const Alignment(0, 0.95)), findsOneWidget);
      expect(announced(t), contains(contains(message)));
    }, variant: iosOnly);
  }
}
