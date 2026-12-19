// Les erreurs réseau et les notices du mode Furtif utilisent les mêmes
// libellés que le sélecteur de protocole.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

const _apiCodes = <String>[
  'network_offline',
  'network_captive_portal',
  'network_unvalidated',
  'api_unreachable',
];
const _nativeCodes = <String>[
  'stealth_entries_unavailable',
  'stealth_engine_unavailable',
  'stealth_handshake_timeout',
  'cached_profile_unavailable',
];
const _controllerCodes = <String>[
  'stealth_preference_unavailable',
  'stealth_update_required',
];

String _resolve(
  AppLocalizations l,
  String key, [
  Map<String, Object?> arguments = const <String, Object?>{},
]) => AppCopy.resolve(l, key, arguments: arguments);

void main() {
  test('les textes de référence en français et en anglais', () {
    final fr = lookupAppLocalizations(const Locale('fr'));
    expect(
      _resolve(fr, 'notice.api.title', {'code': 'network_offline'}),
      'Pas de connexion Internet',
    );
    expect(
      _resolve(fr, 'notice.api.message', {'code': 'network_unvalidated'}),
      'Ce réseau ne semble pas donner accès à Internet. Essayez un autre '
      'réseau.',
    );
    expect(
      _resolve(fr, 'notice.api.message', {'code': 'api_unreachable'}),
      startsWith('FuzeVPN ne répond pas depuis ce réseau.'),
    );
    expect(
      _resolve(fr, 'notice.apiUnreachable.stealth'),
      contains('Automatique ou Furtif'),
    );
    expect(
      _resolve(fr, 'guest.networkOffline'),
      startsWith('Pas de connexion Internet.'),
    );
    final en = lookupAppLocalizations(const Locale('en'));
    expect(
      _resolve(en, 'notice.api.title', {'code': 'api_unreachable'}),
      'FuzeVPN not responding',
    );
    expect(
      _resolve(en, 'notice.controller.message', {
        'code': 'stealth_update_required',
      }),
      contains('Google Play'),
    );
  });

  test('chaque code a son titre et son message (70 langues)', () {
    for (final language in AppLanguages.all) {
      final l = lookupAppLocalizations(language.locale);
      final Map<String, String> seen = <String, String>{};
      void distinct(String key, String code, String text, String generic) {
        expect(text, isNot(generic), reason: '${language.tag} $key $code');
        expect(text.trim(), isNotEmpty, reason: '${language.tag} $code');
        expect(text, isNot(contains('{')), reason: '${language.tag} $code');
        seen['$key/$code'] = text;
      }

      for (final key in ['notice.api.title', 'notice.api.message']) {
        final generic = _resolve(l, key, {'code': '__unknown__'});
        for (final code in _apiCodes) {
          distinct(key, code, _resolve(l, key, {'code': code}), generic);
        }
      }
      for (final key in ['notice.native.title', 'notice.native.message']) {
        final generic = _resolve(l, key, {
          'code': '__unknown__',
          'protocol': 'WireGuard',
        });
        for (final code in _nativeCodes) {
          final text = _resolve(l, key, {
            'code': code,
            'protocol': 'WireGuard',
          });
          distinct(key, code, text, generic);
        }
      }
      for (final key in [
        'notice.controller.title',
        'notice.controller.message',
      ]) {
        final generic = _resolve(l, key, {'code': '__unknown__'});
        for (final code in _controllerCodes) {
          distinct(key, code, _resolve(l, key, {'code': code}), generic);
        }
      }
      // The four network messages say four different things.
      expect(
        _apiCodes
            .map((code) => seen['notice.api.message/$code'])
            .toSet()
            .length,
        4,
        reason: language.tag,
      );
      final stealth = _resolve(l, 'connection.protocolStealth');
      final unavailable =
          seen['notice.controller.message/stealth_preference_unavailable'];
      expect(unavailable, contains(stealth), reason: language.tag);
      expect(
        unavailable,
        isNot(contains(_resolve(l, 'connection.protocolAutomatic'))),
        reason: '${language.tag}: no silent fallback to Automatic',
      );
      expect(
        seen['notice.native.message/stealth_entries_unavailable'],
        contains('WireGuard'),
        reason: language.tag,
      );
      for (final code in _nativeCodes.take(3)) {
        expect(
          seen['notice.native.title/$code'],
          contains(stealth),
          reason: '${language.tag} $code',
        );
      }
      expect(
        seen['notice.api.title/api_unreachable'],
        contains('FuzeVPN'),
        reason: language.tag,
      );
      final advice = _resolve(l, 'notice.apiUnreachable.stealth');
      expect(advice, contains(stealth), reason: language.tag);
      expect(
        advice,
        isNot(seen['notice.api.message/api_unreachable']),
        reason: language.tag,
      );
      final offline = _resolve(l, 'guest.networkOffline');
      final unreachable = _resolve(l, 'guest.apiUnreachable');
      for (final text in [offline, unreachable, advice]) {
        expect(text, isNot(contains('{')), reason: language.tag);
        expect(text, isNot(startsWith('guest.')), reason: language.tag);
        expect(text, isNot(startsWith('notice.')), reason: language.tag);
      }
      expect(offline, isNot(unreachable), reason: language.tag);
      expect(unreachable, contains('FuzeVPN'), reason: language.tag);
    }
  });

  test('the network messages of a guest, of Google and of a subscription '
      'reuse the translated texts (70 languages)', () {
    for (final language in AppLanguages.all) {
      final l = lookupAppLocalizations(language.locale);
      String message(String code) =>
          _resolve(l, 'notice.api.message', {'code': code});
      final Map<String, String> expected = <String, String>{
        'guest.captivePortal': message('network_captive_portal'),
        'network.offline': _resolve(l, 'guest.networkOffline'),
        'network.captivePortal': message('network_captive_portal'),
        'network.unvalidated': message('network_unvalidated'),
        'network.apiUnreachable': _resolve(l, 'guest.apiUnreachable'),
      };
      for (final MapEntry(:key, :value) in expected.entries) {
        final String text = _resolve(l, key);
        expect(text, value, reason: '${language.tag} $key');
        expect(text, isNot(key), reason: '${language.tag} $key');
        expect(text.trim(), isNotEmpty, reason: '${language.tag} $key');
      }
      // Four different things for four different networks.
      expect(
        <String>{
          for (final key in expected.keys)
            if (key.startsWith('network.')) _resolve(l, key),
        }.length,
        4,
        reason: language.tag,
      );
      expect(
        _resolve(l, 'guest.captivePortal'),
        isNot(_resolve(l, 'guest.networkOffline')),
        reason: language.tag,
      );
    }
    final fr = lookupAppLocalizations(const Locale('fr'));
    expect(
      _resolve(fr, 'guest.captivePortal'),
      'Ce réseau demande de vous connecter sur sa page Web. Connectez-vous, '
      'puis réessayez.',
    );
  });
}
