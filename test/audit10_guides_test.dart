import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

import 'support/licenses_harness.dart';

void main() {
  const launcher = MethodChannel('plugins.flutter.io/url_launcher');
  const source = 'https://github.com/FuzeVPN/ios-app/tree/ios-v1.4.0-80400';
  for (final reference in [true, false]) {
    final titre = reference
        ? 'témoin politique de confidentialité'
        : 'adresse du tag dans les licences';
    testWidgets('audit10 guides ouvre le lien · $titre', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      final clicks = <String>[];
      final h = LicenseHarness(<String, Object?>{
        'app_version': '1.4.0',
        'app_build': 80400,
      });
      final copy = lookupAppLocalizations(const Locale('fr'));
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
        call,
      ) async {
        if (call.method != 'launch') return null;
        clicks.add((call.arguments as Map)['url'] as String);
        return true;
      });
      try {
        await h.controller.initialize();
        await tester.pumpWidget(
          AnimatedBuilder(
            animation: h.controller,
            builder: (context, _) => MaterialApp(
              locale: const Locale('fr'),
              supportedLocales: AppLanguages.supportedLocales,
              localeListResolutionCallback: AppLanguages.resolve,
              localizationsDelegates: AppLocalizationDelegates.all,
              theme: FuzeVpnTheme.light(),
              home: HomeShell(controller: h.controller),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(copy.nav_account).last);
        await tester.pumpAndSettle();
        final tile = find.text(
          reference ? copy.settings_privacy : copy.settings_licenses,
        );
        await tester.scrollUntilVisible(
          tile,
          220,
          scrollable: find
              .descendant(
                of: find.byType(AccountPage),
                matching: find.byType(Scrollable),
              )
              .first,
          maxScrolls: 80,
        );
        await tester.pumpAndSettle();
        await tester.tap(tile);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        if (!reference) {
          expect(find.byType(LicensePage), findsOneWidget);
          final legal = find.textContaining(source);
          expect(legal, findsOneWidget);
          await tester.tap(legal);
          await tester.pump(const Duration(milliseconds: 300));
        }
        expect(clicks, [
          reference ? 'https://fuzevpn.com/fr/privacy.html' : source,
        ]);
      } finally {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          launcher,
          null,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        h.controller.dispose();
        await h.tunnel.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
