import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/public_links.dart';

void main() {
  test('builds localized public links for every supported language', () {
    for (final String language in <String>['fr', 'en', 'es', 'de']) {
      final Locale locale = Locale(language);

      expect(
        PublicLinks.privacy(locale).toString(),
        'https://fuzevpn.com/$language/privacy.html',
      );
      expect(
        PublicLinks.terms(locale).toString(),
        'https://fuzevpn.com/$language/terms.html',
      );
      expect(
        PublicLinks.security(locale).toString(),
        'https://fuzevpn.com/$language/security.html',
      );
      expect(
        PublicLinks.deleteAccount(locale).toString(),
        'https://fuzevpn.com/$language/privacy.html#rights-deletion',
      );
    }
  });

  test('falls back to French for an unsupported language', () {
    expect(
      PublicLinks.privacy(const Locale('it')).toString(),
      'https://fuzevpn.com/fr/privacy.html',
    );
    expect(
      PublicLinks.deleteAccount(const Locale('ar')).toString(),
      'https://fuzevpn.com/fr/privacy.html#rights-deletion',
    );
  });

  test('updates follow the installation channel, even on a TV', () {
    const fr = Locale('fr');
    expect(
      PublicLinks.appUpdate(const DeviceProfile(playInstall: true), fr),
      PublicLinks.playListing,
    );
    for (final profile in const [
      DeviceProfile.handheld,
      DeviceProfile(television: true, amazon: true),
      DeviceProfile(amazon: true, playInstall: true),
    ]) {
      expect(
        PublicLinks.appUpdate(profile, fr).toString(),
        'https://github.com/FuzeVPN/android-app/blob/main/docs/APK.fr.md',
      );
      expect(
        PublicLinks.appUpdate(profile, const Locale('de')).path,
        '/FuzeVPN/android-app/blob/main/docs/APK.md',
      );
    }
  });

  test('opens the app page on Google Play for an update', () {
    expect(
      PublicLinks.playListing.toString(),
      'https://play.google.com/store/apps/details?id=com.fuzevpn',
    );
  });
}
