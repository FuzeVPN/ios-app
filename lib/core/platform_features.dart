import 'package:flutter/foundation.dart';

/// The channel names stay the same on both platforms. Capabilities that only
/// Android offers must be checked before invoking the shared bridge.
abstract final class PlatformFeatures {
  static bool get isIos => defaultTargetPlatform == TargetPlatform.iOS;
  static bool get supportsSplitTunnel => !isIos;
  static bool get supportsSystemProtection => !isIos;
  static bool get supportsQuickTile => !isIos;
  static bool get supportsVpnNotifications => !isIos;

  static String get platformName => isIos ? 'iOS' : 'Android';
  static String get deviceName => 'FuzeVPN — $platformName';

  /// Localized, static copy only. Never rewrite a device name, a price,
  /// an address or any other value supplied by a user or the server.
  static String brandText(String text, {String? localeName}) {
    if (!isIos) return text;
    if (text.contains('Google Play') || text.contains('Google-Play')) {
      text = _storeCopy(text, localeName);
    }
    return text
        .replaceAll('Android', 'iOS')
        .replaceAll('اندروید', 'iOS')
        .replaceAll('VpnService', 'Network Extension')
        .replaceAll('Keystore', 'Keychain');
  }

  // The store name takes an article in several of the shared translations.
  static String _storeCopy(String text, String? localeName) {
    final copy = text.replaceAll('Google-Play', 'Google Play');
    final adjusted = switch (localeName) {
      'fr' =>
        copy
            .replaceFirst(RegExp('^Google Play'), 'L’App Store')
            .replaceAll('compte Google Play', 'compte de l’App Store')
            .replaceAll(
              'abonnement Google Play',
              'abonnement souscrit via l’App Store',
            )
            .replaceAll('abonnements Google Play', 'abonnements de l’App Store')
            .replaceAll('Google Play', 'l’App Store'),
      'en' =>
        copy
            .replaceFirst(RegExp('^Google Play'), 'The App Store')
            .replaceAll(
              'a Google Play subscription',
              'an App Store subscription',
            )
            .replaceAll(
              'in Google Play subscriptions',
              'in your App Store subscriptions',
            )
            .replaceAllMapped(
              RegExp(r'(with|from|by|through|in) Google Play'),
              (match) => '${match[1]} the App Store',
            ),
      'de' =>
        copy
            .replaceFirst(RegExp('^Google Play'), 'Der App Store')
            .replaceAll('in Google Play', 'im App Store')
            .replaceAll('Mit Google Play', 'Mit dem App Store')
            .replaceAll('über Google Play', 'über den App Store')
            .replaceAll('von Google Play', 'vom App Store'),
      'es' =>
        copy
            .replaceFirst(RegExp('^Google Play'), 'El App Store')
            .replaceAll(' de Google Play', ' del App Store')
            .replaceAll('Google Play', 'el App Store'),
      _ => copy,
    };
    return adjusted.replaceAll('Google Play', 'App Store');
  }
}
