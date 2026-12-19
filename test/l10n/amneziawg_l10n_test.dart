import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

const _keys = <String>[
  'connection.protocolAmneziaWgHint',
  'connection.renewAmneziaTitle',
  'connection.renewAmneziaBody',
  'connection.amneziaActivating',
  'connection.amneziaConflict',
  'connection.amneziaTimeout',
  'connection.amneziaRemoved',
];

void main() {
  test('AmneziaWG actions and states are localized in every language', () {
    for (final language in AppLanguages.all) {
      final strings = lookupAppLocalizations(language.locale);
      final texts = {
        for (final key in _keys) key: AppCopy.resolve(strings, key),
      };
      for (final MapEntry(:key, :value) in texts.entries) {
        final reason = '${language.tag} $key';
        expect(value.trim(), isNotEmpty, reason: reason);
        expect(value, isNot(key), reason: reason);
        expect(value, isNot(contains('{')), reason: reason);
        // Its description compares it with the protocol everyone knows.
        expect(
          value,
          contains(
            key == 'connection.protocolAmneziaWgHint'
                ? 'WireGuard'
                : 'AmneziaWG',
          ),
          reason: reason,
        );
      }
      expect(
        texts['connection.renewAmneziaBody'],
        contains('FuzeVPN'),
        reason: language.tag,
      );
      expect(
        AppCopy.resolve(
          strings,
          'connection.unavailable',
          arguments: const {'protocol': 'AmneziaWG'},
        ),
        contains('AmneziaWG'),
        reason: language.tag,
      );
    }
  });
}
