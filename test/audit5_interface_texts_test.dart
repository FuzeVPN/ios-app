// Texts of the shared translations as iOS shows them, in every language.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/platform_features.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/widgets/vpn_disclosure_text.dart';

import 'support/interface_harness.dart';

void main() {
  testWidgets('the name iOS takes the endings of each language', (
    tester,
  ) async {
    // "Android" loses its own ending: neither "iOSs" nor "iOSissa".
    final glued = RegExp(r'iOS\p{L}', unicode: true);
    for (final language in AppLanguages.all) {
      final copy = lookupAppLocalizations(language.locale);
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(language.tag),
          locale: language.locale,
          supportedLocales: AppLanguages.supportedLocales,
          localeListResolutionCallback: AppLanguages.resolve,
          localizationsDelegates: AppLocalizationDelegates.all,
          home: const Scaffold(
            body: SingleChildScrollView(child: VpnDisclosureText()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final shown = [
        tester
            .widget<Text>(find.byKey(const ValueKey('vpn-disclosure-body')))
            .data!,
        for (final key in [
          'status.authorizingDetail',
          'status.vpnRevokedDetail',
          'status.otherVpnDetail',
          'notice.permissionDenied.message',
        ])
          AppCopy.resolve(copy, key),
        for (final code in [
          'vpn_permission_denied',
          'vpn_permission_other_vpn',
        ])
          AppCopy.resolve(
            copy,
            'notice.native.message',
            arguments: {'code': code},
          ),
      ];
      for (final text in shown) {
        expect(text, isNot(contains('Android')), reason: language.tag);
        if (const {
          'sv',
          'da',
          'nb',
          'fi',
          'hr',
          'pl',
          'sl',
        }.contains(language.tag)) {
          expect(text, isNot(matches(glued)), reason: language.tag);
        }
      }
    }
  }, variant: iosOnly);

  testWidgets('each ending follows the rule of its language', (tester) async {
    for (final (locale, shared, expected) in const [
      ('sv', 'med Androids VPN', 'med iOS VPN'),
      ('sv', 'Android-inställningarna', 'iOS-inställningarna'),
      ('da', 'med Androids VPN', 'med iOS’ VPN'),
      ('nb', 'med Androids VPN', 'med iOS’ VPN'),
      ('fi', 'Androidin asetukset', 'iOS:n asetukset'),
      ('fi', 'Androidissa: valitse', 'iOS:ssä: valitse'),
      ('fi', 'Android-puhelimella', 'iOS-puhelimella'),
      ('hr', 'Androidovu uslugu', 'iOS-ovu uslugu'),
      ('hr', 'u Androidu:', 'u iOS-u:'),
      ('pl', 'ustawienia Androida', 'ustawienia iOS-a'),
      ('pl', 'z Androidem', 'z iOS-em'),
      ('sl', 'v Androidu', 'v iOS-u'),
      ('en', 'Android’s VPN', 'iOS’s VPN'),
      ('fr', 'les réglages Android', 'les réglages iOS'),
    ]) {
      expect(
        PlatformFeatures.brandText(shared, localeName: locale),
        expected,
        reason: locale,
      );
    }
  }, variant: iosOnly);

  test('the number of diagnostic events is written for every count', () {
    final digit = RegExp(r'\p{Nd}', unicode: true);
    for (final language in AppLanguages.all) {
      final copy = lookupAppLocalizations(language.locale);
      final written = <String>{};
      for (var count = 2; count <= 1000; count++) {
        final text = copy.diagnostics_eventCount(count);
        expect(text, matches(digit), reason: '${language.tag} $count');
        written.add(text);
      }
      // Each of them says its own.
      expect(written, hasLength(999), reason: language.tag);
    }
  });

  test('an unusable OpenVPN access names something the user can do', () {
    for (final language in AppLanguages.all) {
      final copy = lookupAppLocalizations(language.locale);
      String message(String code) => copy.notice_api_message(code);
      final advice = copy.notice_native_message(
        'stealth_engine_unavailable',
        'stealth',
      );
      for (final code in [
        'invalid_openvpn_csr',
        'openvpn_operation_terminal',
      ]) {
        final text = message(code);
        final reason = '${language.tag} $code';
        // The words already translated for a missing protocol, and nothing
        // else: the app has no action that renews this identity.
        expect(text, isNotEmpty, reason: reason);
        expect(advice, endsWith(text), reason: reason);
        expect(text.length, lessThan(advice.length), reason: reason);
        expect(text, isNot(message('__unknown__')), reason: reason);
      }
    }
    expect(
      french.notice_api_message('openvpn_operation_terminal'),
      'Choisissez un autre protocole.',
    );
  });

  // Its record is erased with it, and the card that resumed it.
  test('a location change given up asks to try again, not to resume', () {
    const code = 'location_migration_conflict';
    for (final language in AppLanguages.all) {
      final copy = lookupAppLocalizations(language.locale);
      expect(
        copy.notice_controller_message(code, ''),
        copy.notice_api_message(code),
        reason: language.tag,
      );
    }
    expect(
      french.notice_controller_message(code, ''),
      'Actualisez les appareils puis réessayez le changement d’emplacement.',
    );
  });

  test('a copied text says so in every language', () {
    for (final language in AppLanguages.all) {
      final copy = lookupAppLocalizations(language.locale);
      final texts = {
        for (final key in ['action.copy', 'action.copied', 'action.copyFailed'])
          AppCopy.resolve(copy, key),
      };
      expect(texts, hasLength(3), reason: language.tag);
      expect(texts, everyElement(isNot(startsWith('action'))));
    }
  });

  test('Kazakh separates the engine from the word after it', () {
    // Every branch of every message: only a case ending follows.
    final texts = File('lib/l10n/app_kk.arb').readAsStringSync();
    final words = RegExp(r'қозғалтқышы\p{L}*', unicode: true);
    expect(
      {for (final word in words.allMatches(texts)) word[0]},
      {'қозғалтқышы', 'қозғалтқышын', 'қозғалтқышына'},
    );
  });
}
