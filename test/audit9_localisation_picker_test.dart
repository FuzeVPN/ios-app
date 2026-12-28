import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'session/support/session_harness.dart';
import 'support/interface_harness.dart' as ui;

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _open(WidgetTester tester) async {
  await ui.loadAppFonts();
  ui.usePhone(tester, ui.phone15);
  final h = SessionHarness();
  addTearDown(h.close);
  await h.controller.initialize();
  await h.controller.setLocale(const Locale('fr'));
  await tester.pumpWidget(
    FuzeVpnApp(controller: h.controller, autoInitialize: false),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(_key('welcome-sign-in'));
  await tester.pumpAndSettle();
  await ui.tapKey(tester, 'welcome-sign-in');
  await tester.enterText(_key('auth-login-email'), 'draft');
  await tester.pumpAndSettle();
}

Future<void> _pick(WidgetTester tester) async {
  final button = _key('auth-language-settings');
  if (button.evaluate().isEmpty) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1800));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
  final english = _key('language-en');
  await tester.ensureVisible(english);
  await tester.pumpAndSettle();
  expect(english.hitTestable(), findsOneWidget);
  await tester.tap(english);
  await tester.pumpAndSettle();
}

void main() {
  for (final repeat in [false, true]) {
    testWidgets('audit9 l10n change after error resubmit $repeat', (
      tester,
    ) async {
      await _open(tester);
      final fr = lookupAppLocalizations(const Locale('fr'));
      final en = lookupAppLocalizations(const Locale('en'));
      Future<void> submit() async {
        await tester.ensureVisible(_key('auth-login-submit'));
        await tester.pumpAndSettle();
        await ui.tapKey(tester, 'auth-login-submit');
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
      }

      await submit();
      expect(find.text(fr.validation_email), findsOneWidget);
      await _pick(tester);
      if (repeat) await submit();
      expect(find.byType(AuthenticationPage), findsOneWidget);
      expect(find.text(en.form_email), findsOneWidget);
      expect(
        tester.widget<TextFormField>(_key('auth-login-email')).controller!.text,
        'draft',
      );
      expect(
        [
          find.text(fr.validation_email).evaluate().length,
          find.text(en.validation_email).evaluate().length,
          find.text(fr.validation_required).evaluate().length,
          find.text(en.validation_required).evaluate().length,
        ],
        [0, 1, 0, 1],
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: ui.iosOnly);
  }
}
