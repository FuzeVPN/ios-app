import 'package:flutter/widgets.dart';

import 'device_profile.dart';

/// Public FuzeVPN pages, the app's Google Play page and the independent
/// Google Play subscription manager.
abstract final class PublicLinks {
  static final Uri playSubscriptions = Uri.https(
    'play.google.com',
    '/store/account/subscriptions',
    <String, String>{'sku': 'premium', 'package': 'com.fuzevpn'},
  );

  /// The app's Google Play page, where a newer version is installed.
  static final Uri playListing = Uri.https(
    'play.google.com',
    '/store/apps/details',
    <String, String>{'id': 'com.fuzevpn'},
  );

  /// Play and the APK releases use different signing keys. Unknown installers
  /// get the installation guide, including the release link and channel rules.
  static Uri appUpdate(DeviceProfile profile, Locale locale) {
    if (profile.updatesViaPlay) return playListing;
    final String guide = locale.languageCode == 'fr' ? 'APK.fr.md' : 'APK.md';
    return Uri.https(
      'github.com',
      '/FuzeVPN/android-app/blob/main/docs/$guide',
    );
  }

  static const Set<String> _supportedLanguages = <String>{
    'fr',
    'en',
    'es',
    'de',
  };

  static Uri privacy(Locale locale) => _page(locale, 'privacy.html');

  static Uri deleteAccount(Locale locale) =>
      privacy(locale).replace(fragment: 'rights-deletion');

  static Uri terms(Locale locale) => _page(locale, 'terms.html');

  static Uri security(Locale locale) => _page(locale, 'security.html');

  static Uri _page(Locale locale, String page) {
    final String requested = locale.languageCode.toLowerCase();
    final String language = _supportedLanguages.contains(requested)
        ? requested
        : 'fr';
    return Uri.https('fuzevpn.com', '/$language/$page');
  }
}
