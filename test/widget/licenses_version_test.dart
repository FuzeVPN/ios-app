// Passe finale du réaudit (30/10/2026), B27 (A17-supply-chain-05) : l'écran de
// licences affiche la version installée, lue dans la métadonnée native de
// diagnostic (versionName, versionCode), et renvoie aux sources de son tag.
// Quatrième audit iOS, point 12 : chaque build distribuée a son propre tag
// `ios-v<version>-<build>` (LICENSING.md), qu'un tag publié ne quitte jamais.
// Le lien porte donc la version et le numéro de build installés ; sans l'un
// d'eux, il renvoie à la racine du dépôt.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/widgets/third_party_notices.dart';

import '../support/licenses_harness.dart';

const _repository = 'https://github.com/FuzeVPN/android-app';

void main() {
  for (final known in [false, true]) {
    testWidgets('audit10 licenses copy and browser fallback known=$known', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      final semantics = tester.ensureSemantics();
      final browser = Completer<bool>();
      final copied = <String>[];
      final opened = <String>[];
      final h = LicenseHarness(<String, Object?>{
        if (known) ...{'app_version': '1.4.0', 'app_build': 80401},
      });
      final url = known
          ? 'https://github.com/FuzeVPN/ios-app/tree/ios-v1.4.0-80401'
          : 'https://github.com/FuzeVPN/ios-app';
      messenger.setMockMethodCallHandler(launcher, (call) async {
        opened.add((call.arguments as Map)['url'] as String);
        return browser.future;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      try {
        tester.view.physicalSize = const Size(375, 700);
        tester.view.devicePixelRatio = 1;
        await h.controller.initialize();
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('fr'),
            supportedLocales: AppLanguages.supportedLocales,
            localizationsDelegates: AppLocalizationDelegates.all,
            theme: FuzeVpnTheme.light(),
            home: Scaffold(body: AccountPage(controller: h.controller)),
          ),
        );
        await tester.pumpAndSettle();
        final tile = find.byKey(const ValueKey('account-licenses'));
        await tester.scrollUntilVisible(
          tile,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(tile);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.tap(find.byKey(const ValueKey('copy-license-source')));
        await tester.pump();
        expect(copied, [url]);
        expect(opened, isEmpty);
        final link = find.byKey(const ValueKey('open-license-source'));
        expect(tester.getSemantics(link).label, contains(url));
        await tester.tap(link);
        await tester.tap(link);
        await tester.pump();
        expect(opened, [url]);
        browser.complete(false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, [url]);
        expect(find.widgetWithText(SelectableText, url), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('copy-external-link')));
        await tester.pump();
        expect(copied, [url, url]);
      } finally {
        semantics.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        h.controller.dispose();
        await h.tunnel.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        messenger.setMockMethodCallHandler(launcher, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  group('lien des sources MPL du build installé', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('deux builds d’une même version ont chacune leur tag', () {
      const repository = 'https://github.com/FuzeVPN/ios-app';
      expect(sourceCodeTag('1.4.0', 80400), 'ios-v1.4.0-80400');
      final first = installedSourceCodeUrl('1.4.0 (80400)');
      final second = installedSourceCodeUrl('1.4.0 (80401)');
      expect(first, '$repository/tree/ios-v1.4.0-80400');
      expect(second, '$repository/tree/ios-v1.4.0-80401');
      expect(first, isNot(second));
      // A build name other than pubspec.yaml's is linked as installed.
      expect(
        installedSourceCodeUrl('1.4.1 (80400)'),
        '$repository/tree/ios-v1.4.1-80400',
      );
      // The tag is valid in a GitHub /tree/ address without any encoding.
      expect(Uri.parse(first).pathSegments.last, 'ios-v1.4.0-80400');
    });

    test('sans version ou build utilisable, la racine du dépôt', () {
      const repository = 'https://github.com/FuzeVPN/ios-app';
      for (final label in <String?>[
        null,
        '1.4.0',
        '1.4.0 ()',
        '1.4.0+dev (80400)',
        '1.4.0-rc.1 (80400)',
        '1.4.0.1 (80400)',
        '01.4.0 (80400)',
        '1.4.0 (2147483648)',
        '1.4.0 (80400) ',
      ]) {
        expect(installedSourceCodeUrl(label), repository, reason: '$label');
      }
    });
  });

  for (final locale in const <Locale>[Locale('fr'), Locale('en')]) {
    for (final (label, metadata, version, url)
        in <(String, Object, String?, String)>[
          (
            'version installée connue',
            <String, Object?>{'app_version': '0.2.10', 'app_build': 74016},
            '0.2.10 (74016)',
            '$_repository/tree/ios-v0.2.10-74016',
          ),
          (
            'build suivante de la même version',
            <String, Object?>{'app_version': '0.2.10', 'app_build': 74017},
            '0.2.10 (74017)',
            '$_repository/tree/ios-v0.2.10-74017',
          ),
          (
            'version sans numéro de build : aucun tag ne la désigne',
            <String, Object?>{'app_version': '0.2.10'},
            '0.2.10',
            _repository,
          ),
          (
            'témoin : métadonnée sans version',
            <String, Object?>{},
            null,
            _repository,
          ),
          (
            'témoin : métadonnée illisible',
            StateError('unavailable'),
            null,
            _repository,
          ),
        ]) {
      testWidgets(
        'écran de licences : version et sources ($label, ${locale.languageCode})',
        (tester) async {
          tester.view.physicalSize = const Size(700, 1400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final h = LicenseHarness(metadata);
          await h.controller.initialize();
          final copy = lookupAppLocalizations(locale);
          try {
            await tester.pumpWidget(
              AnimatedBuilder(
                animation: h.controller,
                builder: (context, _) => MaterialApp(
                  locale: locale,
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
            final tile = find.text(copy.settings_licenses);
            await tester.scrollUntilVisible(
              tile,
              300,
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
            // The license registry animates while it loads: advance a few frames.
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            expect(find.byType(LicensePage), findsOneWidget);
            // The page bears the menu entry's title ("Component licenses"), not
            // Flutter's own "Licenses"; every other Material text is unchanged.
            expect(
              find.descendant(
                of: find.byType(AppBar),
                matching: find.text(copy.settings_licenses),
              ),
              findsOneWidget,
            );
            final page = MaterialLocalizations.of(
              tester.element(find.byType(LicensePage)),
            );
            final app = MaterialLocalizations.of(
              tester.element(find.byType(HomeShell, skipOffstage: false)),
            );
            expect(page.licensesPageTitle, copy.settings_licenses);
            expect(app.licensesPageTitle, isNot(copy.settings_licenses));
            expect(page.backButtonTooltip, app.backButtonTooltip);
            expect(
              page.licensesPackageDetailText(2),
              app.licensesPackageDetailText(2),
            );
            if (version != null) {
              expect(h.tunnel.metadataReads, 1);
              expect(find.text(version), findsWidgets);
            } else {
              expect(find.textContaining('0.2.10'), findsNothing);
            }
            final legalese = AppCopy.resolve(
              copy,
              'settings.licensesLegalese',
              arguments: {'url': url},
            );
            expect(find.text(legalese), findsWidgets);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            h.controller.dispose();
            await h.tunnel.dispose();
          }
        },
      );
    }
  }
}
