import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

Finder _byName(String name) => find.byKey(ValueKey(name));

void main() {
  setUpAll(loadAppFonts);

  for (final (login, secondTapMs) in [
    (true, -1),
    (true, 0),
    (true, 60),
    (false, -1),
    (false, 0),
    (false, 60),
  ]) {
    testWidgets(
      'audit10 preferences language second tap ms=$secondTapMs login=$login',
      (tester) async {
        usePhone(tester, phone15);
        final h = SessionHarness();
        addTearDown(h.close);
        final c = h.controller;
        await c.initialize();
        await c.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: c, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        if (login) {
          await tester.ensureVisible(_byName('welcome-sign-in'));
          await tester.pumpAndSettle();
          await tapKey(tester, 'welcome-sign-in');
          await tester.enterText(_byName('auth-login-email'), 'draft');
          await tester.pumpAndSettle();
        }
        final button = _byName(
          login ? 'auth-language-settings' : 'welcome-language-settings',
        );
        if (button.evaluate().isEmpty) {
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, 1800),
          );
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
        final english = _byName('language-en');
        await tester.ensureVisible(english);
        await tester.pumpAndSettle();
        expect(english.hitTestable(), findsOneWidget);
        final point = tester.getCenter(english);
        await tester.tapAt(point);
        if (secondTapMs >= 0) {
          if (secondTapMs > 0) {
            await tester.pump();
            await tester.pump(Duration(milliseconds: secondTapMs));
          }
          await tester.tapAt(point);
        }
        await tester.pumpAndSettle();
        final shown = find.byType(AuthenticationPage).evaluate().length;
        final welcome = _byName('welcome-sign-in').evaluate().length;
        final draft = _byName('auth-login-email').evaluate().isEmpty
            ? null
            : tester
                  .widget<TextFormField>(_byName('auth-login-email'))
                  .controller!
                  .text;
        final exception = tester.takeException();
        debugPrint(
          'audit10 preferences second tap ms=$secondTapMs login=$login shown=$shown welcome=$welcome draft=$draft locale=${c.locale} exception=$exception',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        expect(
          [exception, shown, welcome, draft, c.locale],
          [
            null,
            login ? 1 : 0,
            login ? 0 : 1,
            login ? 'draft' : null,
            const Locale('en'),
          ],
        );
      },
      variant: iosOnly,
    );
  }
}
