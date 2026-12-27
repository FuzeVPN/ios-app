import 'package:flutter/foundation.dart';

/// The channel names stay the same on both platforms. Capabilities that only
/// Android offers must be checked before invoking the shared bridge.
abstract final class PlatformFeatures {
  static bool get isIos => defaultTargetPlatform == TargetPlatform.iOS;
  static bool get supportsSplitTunnel => !isIos;
  static bool get supportsSystemProtection => !isIos;
  static bool get supportsQuickTile => !isIos;
  static bool get supportsVpnNotifications => !isIos;

  /// Whether `POST /v1/diagnostics` takes the reports of this platform. It
  /// refuses `ios`: reports are only prepared and saved to a file there.
  /// docs/IOS.md lists what the server must accept before this is true.
  static bool get supportsDiagnosticUpload => !isIos;

  static String get platformName => isIos ? 'iOS' : 'Android';

  /// Whether native code said that this device is an iPad; null when it did
  /// not say. Read once at startup, with the device profile.
  static bool? isIpad;

  /// The name of this device in its account's list.
  static String get deviceName => switch (isIpad) {
    final bool ipad when isIos => 'FuzeVPN — ${ipad ? 'iPad' : 'iPhone'}',
    _ => 'FuzeVPN — $platformName',
  };

  /// Localized, static copy only. Never rewrite a device name, a price,
  /// an address or any other value supplied by a user or the server.
  static String brandText(String text, {String? localeName}) {
    if (!isIos) return text;
    if (text.contains('Google Play') || text.contains('Google-Play')) {
      text = _storeCopy(text, localeName);
    }
    return _systemCopy(text, localeName)
        .replaceAll('Android', 'iOS')
        .replaceAll('اندروید', 'iOS')
        .replaceAll('VpnService', 'Network Extension')
        .replaceAll('Keystore', 'Keychain');
  }

  // The endings written for "Android" do not fit "iOS", which already ends in
  // s and is read letter by letter: the genitive adds no s in the Nordic
  // languages, and the case endings follow a colon in Finnish and a hyphen in
  // Croatian, Polish and Slovenian.
  static String _systemCopy(String text, String? localeName) =>
      switch (localeName) {
        'sv' => text._replaceSystem('Android(s)', (_) => 'iOS'),
        'da' || 'nb' => text._replaceSystem('Android(s)', (_) => 'iOS’'),
        'fi' => text._replaceSystem(
          'Android(in|issa)',
          (ending) => ending == 'in' ? 'iOS:n' : 'iOS:ssä',
        ),
        'hr' || 'pl' || 'sl' => text._replaceSystem(
          r'Android(ov\p{L}*|a|u|em)',
          (ending) => 'iOS-$ending',
        ),
        _ => text,
      };

  // The store name takes an article in several of the shared translations.
  // Each rule matches whole words only: "in Google Play" must not rewrite the
  // end of the German "ein Google Play-Abonnement".
  static String _storeCopy(String text, String? localeName) {
    final copy = text.replaceAll('Google-Play', 'Google Play');
    final adjusted = switch (localeName) {
      'fr' =>
        copy
            .replaceFirst(RegExp('^Google Play'), 'L’App Store')
            ._replaceWords('compte Google Play', 'compte de l’App Store')
            ._replaceWords(
              'abonnement Google Play',
              'abonnement souscrit via l’App Store',
            )
            ._replaceWords(
              'abonnements Google Play',
              'abonnements de l’App Store',
            )
            ._replaceWords('Google Play', 'l’App Store'),
      'en' =>
        copy
            .replaceFirst(RegExp('^Google Play'), 'The App Store')
            ._replaceWords(
              'a Google Play subscription',
              'an App Store subscription',
            )
            ._replaceWords(
              'in Google Play subscriptions',
              'in your App Store subscriptions',
            )
            .replaceAllMapped(
              _words('(with|from|by|through|in) Google Play'),
              (match) => '${match[1]} the App Store',
            ),
      'de' =>
        copy
            .replaceFirst(RegExp('^Google Play'), 'Der App Store')
            ._replaceWords('in Google Play', 'im App Store')
            ._replaceWords('Mit Google Play', 'Mit dem App Store')
            ._replaceWords('über Google Play', 'über den App Store')
            ._replaceWords('von Google Play', 'vom App Store'),
      'es' =>
        copy
            .replaceFirst(RegExp('^Google Play'), 'El App Store')
            ._replaceWords('de Google Play', 'del App Store')
            ._replaceWords('Google Play', 'el App Store'),
      // Match the inflections in the dedicated iOS renewal and trial terms.
      // In Estonian the genitive precedes "kaudu", "konto" and "tellimus".
      'et' =>
        copy
            .replaceAll(_words(r'Google Plays(?!\p{L})'), 'App Store’is')
            .replaceAll(
              _words(r'Google Play(?= (?:kaudu|konto|tellimus))'),
              'App Store’i',
            ),
      // In Croatian, decline "trgovina" and leave the store name intact.
      'hr' =>
        copy
            ._replaceWords('u Google Playu', 'u trgovini App Store')
            ._replaceWords('putem Google Playa', 'putem trgovine App Store'),
      // Apple writes "a App Store" in Portuguese: the article and its
      // contractions become feminine (do -> da, no -> na, pelo -> pela).
      'pt' =>
        copy
            .replaceFirst(RegExp('^Google Play'), 'A App Store')
            .replaceAllMapped(
              _words('([Oo]|[Dd]o|[Nn]o|[Pp]elo|[Aa]o) Google Play'),
              (match) => '${_portugueseFeminine(match[1]!)} App Store',
            ),
      // The case endings follow the back vowel of "Store", and Hungarian
      // writes "az" before a vowel.
      'hu' =>
        copy
            .replaceAll(
              RegExp(r'Google Play-?ben(?!\p{L})', unicode: true),
              'App Store-ban',
            )
            .replaceAll(
              RegExp(r'Google Play-?en(?!\p{L})', unicode: true),
              'App Store-on',
            )
            .replaceAllMapped(
              _words('([Aa]) (Google Play|App Store)'),
              (match) => '${match[1]}z ${match[2]}',
            ),
      'tr' => copy.replaceAllMapped(
        RegExp("Google Play(['’])de(n?)(?!\\p{L})", unicode: true),
        (match) => 'App Store${match[1]}da${match[2]}',
      ),
      'az' => copy.replaceAllMapped(
        RegExp(r'Google Play-də(n?)(?!\p{L})', unicode: true),
        (match) => 'App Store-da${match[1]}',
      ),
      _ => copy,
    };
    return adjusted.replaceAll('Google Play', 'App Store');
  }

  /// [pattern] is a regular expression; a match cannot start inside a word.
  static RegExp _words(String pattern) =>
      RegExp('(?<![\\p{L}\\p{M}\\p{N}_])(?:$pattern)', unicode: true);

  static const _portugueseArticles = {
    'o': 'a',
    'do': 'da',
    'no': 'na',
    'pelo': 'pela',
    'ao': 'à',
  };

  static String _portugueseFeminine(String article) {
    final feminine = _portugueseArticles[article.toLowerCase()]!;
    if (article[0] == article[0].toLowerCase()) return feminine;
    return feminine[0].toUpperCase() + feminine.substring(1);
  }
}

extension on String {
  /// Replaces [from], plain text without regular expression syntax, where it
  /// starts a word.
  String _replaceWords(String from, String to) =>
      replaceAll(PlatformFeatures._words(from), to);

  /// Rewrites the system name and its ending, the only group of [pattern], up
  /// to the end of the word.
  String _replaceSystem(String pattern, String Function(String ending) to) =>
      replaceAllMapped(
        RegExp('$pattern(?!\\p{L})', unicode: true),
        (match) => to(match[1]!),
      );
}
