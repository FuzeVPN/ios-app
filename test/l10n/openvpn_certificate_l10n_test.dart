// Renouvellement automatique du certificat OpenVPN : textes des 70 langues.
// Les deux avis natifs ne demandent plus un « renouvellement du profil » que
// l'interface ne proposait pas.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

String _native(AppLocalizations l, String code) => AppCopy.resolve(
  l,
  'notice.native.message',
  arguments: {'code': code, 'protocol': 'OpenVPN'},
);

void main() {
  test('les avis disent quoi faire quand le renouvellement automatique '
      'échoue', () {
    final fr = lookupAppLocalizations(const Locale('fr'));
    expect(
      _native(fr, 'openvpn_renewal_required'),
      'Le certificat OpenVPN n’a pas pu être renouvelé automatiquement. '
      'Relancez la connexion dans l’application.',
    );
    expect(
      _native(fr, 'openvpn_certificate_expired'),
      'Le certificat OpenVPN a expiré. Relancez la connexion dans '
      'l’application pour le renouveler.',
    );
    final en = lookupAppLocalizations(const Locale('en'));
    expect(
      _native(en, 'openvpn_renewal_required'),
      'The OpenVPN certificate could not be renewed automatically. '
      'Start a new connection in the app.',
    );
    expect(
      _native(en, 'openvpn_certificate_expired'),
      'The OpenVPN certificate has expired. Start a new connection in the '
      'app to renew it.',
    );
  });

  test('les deux avis nomment le certificat OpenVPN (70 langues)', () {
    for (final language in AppLanguages.all) {
      final l = lookupAppLocalizations(language.locale);
      final generic = _native(l, '__unknown__');
      final required = _native(l, 'openvpn_renewal_required');
      final expired = _native(l, 'openvpn_certificate_expired');
      for (final message in [required, expired]) {
        expect(message, contains('OpenVPN'), reason: language.tag);
        expect(message, isNot(generic), reason: language.tag);
        expect(message, isNot(contains('{')), reason: language.tag);
      }
      expect(required, isNot(expired), reason: language.tag);
    }
  });
}
