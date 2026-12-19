// Les libellés de protocole et leurs descriptions doivent correspondre dans
// les 70 langues prises en charge.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

// Dans l'ordre de l'écran : Automatique, WireGuard, OpenVPN, AmneziaWG,
// Furtif.
const _keys = <String>[
  'connection.protocolAutomatic',
  'connection.protocolAutomaticHint',
  'connection.protocolWireGuardHint',
  'connection.protocolOpenVpnHint',
  'connection.protocolAmneziaWgHint',
  'connection.protocolStealth',
  'connection.protocolStealthHint',
  'action.update',
];

void main() {
  test('les textes de référence en français et en anglais', () {
    final fr = lookupAppLocalizations(const Locale('fr'));
    expect(
      <String>[for (final key in _keys) AppCopy.resolve(fr, key)],
      [
        'Automatique',
        'Recommandé. FuzeVPN utilise la connexion la plus rapide et ne change '
            'de protocole que si votre réseau la bloque. Vous n’avez rien à '
            'régler.',
        'Le plus rapide. Connexion quasi instantanée et débits élevés, avec '
            'un chiffrement moderne : le bon choix au quotidien, pour le '
            'streaming et les jeux.',
        'La valeur sûre. Un protocole éprouvé depuis plus de vingt ans, '
            'audité à plusieurs reprises et reconnu pour sa fiabilité.',
        'Pour les réseaux qui bloquent WireGuard. À choisir seulement si la '
            'connexion échoue autrement.',
        'Furtif',
        'En dernier recours, pour les réseaux qui bloquent tous les VPN. '
            'Plus lent que les autres protocoles : à utiliser seulement si '
            'aucun autre ne se connecte.',
        'Mettre à jour',
      ],
    );
    final en = lookupAppLocalizations(const Locale('en'));
    expect(
      <String>[for (final key in _keys) AppCopy.resolve(en, key)],
      [
        'Automatic',
        'Recommended. FuzeVPN uses the fastest connection and only switches '
            'protocols if your network blocks that connection. There’s '
            'nothing for you to set up.',
        'The fastest. Near-instant connections and high speeds with modern '
            'encryption: the right choice for everyday use, streaming and '
            'gaming.',
        'The safe bet. A protocol proven over more than twenty years, '
            'audited multiple times and known for its reliability.',
        'For networks that block WireGuard. Only choose it if you can’t '
            'connect otherwise.',
        'Stealth',
        'As a last resort, for networks that block all VPNs. Slower than the '
            'other protocols: only use it if none of the others will connect.',
        'Update',
      ],
    );
  });

  test(
    'la tuile et la notification reprennent le libellé de l’application',
    () {
      for (final language in AppLanguages.all) {
        final source = File('lib/l10n/translations/${language.tag}.json');
        final pack =
            jsonDecode(source.readAsStringSync()) as Map<String, dynamic>;
        final android = pack['android'] as Map<String, dynamic>;
        final l = lookupAppLocalizations(language.locale);
        expect(
          android['vpn_protocol_stealth'],
          AppCopy.resolve(l, 'connection.protocolStealth'),
          reason: language.tag,
        );
      }
    },
  );

  test('chaque choix dit ce qu’il apporte (70 langues)', () {
    expect(AppLanguages.all, hasLength(70));
    for (final language in AppLanguages.all) {
      final l = lookupAppLocalizations(language.locale);
      final texts = <String, String>{
        for (final key in _keys) key: AppCopy.resolve(l, key),
      };
      for (final MapEntry(:key, :value) in texts.entries) {
        expect(value.trim(), isNotEmpty, reason: '${language.tag} $key');
        // Une clé inconnue est rendue telle quelle.
        expect(value, isNot(key), reason: '${language.tag} $key');
        expect(value, isNot(contains('{')), reason: '${language.tag} $key');
      }
      expect(
        texts.values.toSet(),
        hasLength(_keys.length),
        reason: '${language.tag}: two options share a text',
      );
      final stealth = texts['connection.protocolStealth']!;
      expect(stealth, language.tag == 'fr' ? 'Furtif' : 'Stealth');
      // Automatique se vend par son résultat, pas par la liste de ce qu'il
      // essaie.
      final automatic = texts['connection.protocolAutomaticHint']!;
      for (final name in ['WireGuard', 'AmneziaWG', 'OpenVPN', stealth]) {
        expect(automatic, isNot(contains(name)), reason: language.tag);
      }
      expect(
        texts['connection.protocolAmneziaWgHint'],
        contains('WireGuard'),
        reason: language.tag,
      );
      expect(
        texts['connection.protocolStealthHint'],
        contains('VPN'),
        reason: language.tag,
      );
      expect(
        AppCopy.resolve(l, 'notice.apiUnreachable.stealth'),
        contains(texts['connection.protocolAutomatic']),
        reason: '${language.tag}: Automatic is named alike',
      );
    }
  });

  test('les textes des écrans retirés ne sont plus livrés', () {
    final fr = lookupAppLocalizations(const Locale('fr'));
    for (final key in const <String>[
      'connection.protocolAutomaticDirectHint',
      'connection.amneziaLocationLocked',
      'connection.removeAmneziaTitle',
      'connection.removeAmneziaBody',
      'connection.removeOnlyAmneziaBody',
      'action.removeAmneziaProfile',
      'action.renew',
      'connection.certificate',
      'connection.certificateValidUntil',
      'connection.certificateExpired',
      'connection.certificateAutoRenewal',
    ]) {
      expect(AppCopy.resolve(fr, key), key);
    }
  });
}
