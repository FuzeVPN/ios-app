import 'package:flutter/widgets.dart';

import 'device_profile.dart';
import 'platform_features.dart';

/// Public FuzeVPN pages, store listings and subscription managers.
abstract final class PublicLinks {
  static const _appStoreId = String.fromEnvironment(
    'FUZE_APP_STORE_ID',
    defaultValue: '6851749040',
  );

  static final Uri appStoreListing =
      RegExp(r'^[1-9][0-9]*$').hasMatch(_appStoreId)
      ? Uri.https('apps.apple.com', '/app/id$_appStoreId')
      : Uri.https('apps.apple.com', '/search', {'term': 'FuzeVPN'});

  static final Uri appStoreSubscriptions = Uri.https(
    'apps.apple.com',
    '/account/subscriptions',
  );

  static Uri get subscriptions =>
      PlatformFeatures.isIos ? appStoreSubscriptions : playSubscriptions;

  /// App Review 3.1.1: the iOS app never links to the web checkout portal, so
  /// a web subscription keeps only the `billing.webManaged` text there.
  static Uri? subscriptionManager(String? provider) => switch (provider) {
    'app_store' => appStoreSubscriptions,
    'google_play' => playSubscriptions,
    'sumup' when !PlatformFeatures.isIos => Uri.https(
      'app.fuzevpn.com',
      '/login',
    ),
    _ => null,
  };

  /// The contact address already printed at the foot of the service's e-mails.
  static final Uri support = Uri(scheme: 'mailto', path: 'contact@fuzevpn.com');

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
    if (PlatformFeatures.isIos) return appStoreListing;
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
        : 'en';
    return Uri.https('fuzevpn.com', '/$language/$page');
  }
}
