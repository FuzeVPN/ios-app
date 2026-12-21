import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/platform_features.dart';
import 'package:fuzevpn_ios/core/public_links.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';
import 'package:fuzevpn_ios/widgets/third_party_notices.dart';
import 'package:fuzevpn_ios/widgets/vpn_disclosure_dialog.dart';

class _Bridge extends NativeVpnBridge {
  @override
  Stream<VpnRuntimeState> get states => const Stream.empty();
}

VpnAppController _controller() {
  final bridge = _Bridge();
  final store = NativeSecureStore(bridge);
  final api = ApiClient();
  addTearDown(api.close);
  final controller = VpnAppController(
    api: api,
    sessionStore: store,
    preferences: store,
    tunnel: bridge,
  );
  addTearDown(controller.dispose);
  return controller;
}

Widget _app(Widget child, {DeviceProfile device = DeviceProfile.handheld}) =>
    MaterialApp(
      locale: const Locale('fr'),
      supportedLocales: AppLanguages.supportedLocales,
      localizationsDelegates: AppLocalizationDelegates.all,
      home: DeviceProfileScope(profile: device, child: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final platform = TargetPlatformVariant.only(TargetPlatform.iOS);

  test('device name, installation links and capabilities depend on the OS', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const profile = DeviceProfile.handheld;
    const language = Locale('fr');
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(PlatformFeatures.deviceName, 'FuzeVPN — iOS');
    expect(profile.updatesViaStore, isTrue);
    expect(profile.showSystemProtection, isFalse);
    expect(PlatformFeatures.supportsQuickTile, isFalse);
    expect(PlatformFeatures.supportsVpnNotifications, isFalse);
    expect(PublicLinks.appUpdate(profile, language).host, 'apps.apple.com');
    expect(
      PublicLinks.subscriptions.toString(),
      'https://apps.apple.com/account/subscriptions',
    );
    expect(sourceCodeRepository, 'https://github.com/FuzeVPN/ios-app');

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(PlatformFeatures.deviceName, 'FuzeVPN — Android');
    expect(profile.showSystemProtection, isTrue);
    expect(profile.supportsGoogleSignIn, isTrue);
    expect(profile.updatesViaStore, isFalse);
    expect(
      PublicLinks.appUpdate(profile, language).path,
      endsWith('APK.fr.md'),
    );
    expect(
      PublicLinks.appUpdate(const DeviceProfile(playInstall: true), language),
      PublicLinks.playListing,
    );
    expect(PublicLinks.subscriptions, PublicLinks.playSubscriptions);
    expect(sourceCodeRepository, 'https://github.com/FuzeVPN/android-app');
  });

  test('localized store and connection copy covers every iOS locale', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final oldNames = RegExp(
      'Android|اندروید|Google[ -]Play|VpnService|Keystore',
    );
    for (final language in AppLanguages.all) {
      final local = lookupAppLocalizations(language.locale);
      final disclosure = PlatformFeatures.brandText(local.vpnDisclosure_body);
      expect(disclosure, isNot(contains(oldNames)), reason: language.tag);
      expect(disclosure, contains('FuzeVPN'), reason: language.tag);
      for (final key in [
        'billing.continue',
        'billing.deleteAccountWarning',
        'billing.priceDisclosure',
        'billing.renewalMonthly',
        'billing.renewalYearly',
        'billing.playManaged',
        'billing.playOnHold',
        'billing.playReceiptUnlinked',
        'billing.restoreEmpty',
        'billing.storeUnavailable',
        'billing.trialTerms',
        'billing.cancellation',
        'billing.trialConfirmation',
        'guest.accountDescription',
        'guest.signOutWarning',
        'guest.restoreError',
        'guest.emailExists',
      ]) {
        final value = AppCopy.resolve(local, key);
        // AUDIT-IOS-3 07: with or without a trial, the App Store terms name
        // the 24-hour cancellation deadline.
        if (const {
          'billing.trialTerms',
          'billing.renewalMonthly',
          'billing.renewalYearly',
        }.contains(key)) {
          expect(value, contains('24'), reason: '${language.tag} $key');
        }
        expect(
          value,
          isNot(contains(oldNames)),
          reason: '${language.tag} $key',
        );
        expect(value, contains('App Store'), reason: '${language.tag} $key');
      }
      for (final code in [
        'vpn_permission_denied',
        'permission_request_in_progress',
        'secure_storage_write_failed',
        'tun_interface_create_failed',
        'stealth_update_required',
      ]) {
        for (final key in [
          'notice.native.message',
          'notice.controller.message',
        ]) {
          final value = AppCopy.resolve(local, key, arguments: {'code': code});
          expect(
            value,
            isNot(contains(oldNames)),
            reason: '${language.tag} $code',
          );
        }
      }
    }
    final en = lookupAppLocalizations(const Locale('en'));
    expect(
      AppCopy.resolve(en, 'billing.continue'),
      'Continue with the App Store',
    );
    const name = 'Google Play Android';
    final fr = lookupAppLocalizations(const Locale('fr'));
    expect(
      AppCopy.resolve(fr, 'billing.continue'),
      'Continuer avec l’App Store',
    );
    expect(
      AppCopy.resolve(fr, 'locations.changeActive', arguments: {'name': name}),
      contains(name),
    );
  });

  // AUDIT-IOS-3 07: the iOS renewal terms replace the Google Play ones only
  // on iOS. The test purchase refusal names neither Android nor Google Play.
  test('renewal terms and test purchase refusal depend on the OS', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final oldNames = RegExp('Android|Google[ -]Play');
    for (final language in AppLanguages.all) {
      final local = lookupAppLocalizations(language.locale);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final monthly = AppCopy.resolve(local, 'billing.renewalMonthly');
      final yearly = AppCopy.resolve(local, 'billing.renewalYearly');
      expect(monthly, local.billing_iosRenewalMonthly, reason: language.tag);
      expect(yearly, local.billing_iosRenewalYearly, reason: language.tag);
      expect(monthly, isNot(yearly), reason: language.tag);
      final refusal = AppCopy.resolve(local, 'billing.testPurchaseRejected');
      expect(refusal, local.billing_testPurchaseRejected, reason: language.tag);
      expect(refusal, contains('FuzeVPN'), reason: language.tag);
      expect(refusal, isNot(contains(oldNames)), reason: language.tag);

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(
        AppCopy.resolve(local, 'billing.renewalMonthly'),
        local.billing_renewalMonthly,
        reason: language.tag,
      );
      expect(
        AppCopy.resolve(local, 'billing.renewalYearly'),
        local.billing_renewalYearly,
        reason: language.tag,
      );
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(
      AppCopy.resolve(
        lookupAppLocalizations(const Locale('en')),
        'billing.renewalMonthly',
      ),
      'Renews automatically every month unless cancelled at least 24 hours '
      'before the end of the current period. You can cancel anytime in your '
      'App Store subscriptions.',
    );
    expect(
      AppCopy.resolve(
        lookupAppLocalizations(const Locale('fr')),
        'billing.renewalYearly',
      ),
      'Renouvellement automatique chaque année, sauf résiliation au moins '
      '24 h avant la fin de la période en cours. Vous pouvez résilier à tout '
      'moment dans les abonnements de l’App Store.',
    );
  });

  testWidgets('VPN disclosure uses iOS terms', (tester) async {
    await tester.pumpWidget(_app(const VpnDisclosureDialog()));
    await tester.pumpAndSettle();
    expect(find.textContaining('iOS'), findsOneWidget);
    expect(find.textContaining('VpnService'), findsNothing);
    expect(find.byKey(const ValueKey('vpn-disclosure-accept')), findsOneWidget);
  }, variant: platform);

  testWidgets('the license registry reflects the iOS build', (tester) async {
    registerThirdPartyNotices();
    await tester.pumpWidget(
      FuzeVpnApp(controller: _controller(), autoInitialize: false),
    );
    final entries = await tester.runAsync(
      () => LicenseRegistry.licenses.toList(),
    );
    final packages = entries!.expand((entry) => entry.packages).toSet();
    expect(
      packages,
      containsAll([
        'Flutter iOS templates',
        'FuzeVPN Go engine',
        'OpenVPN 3 Core',
        'Asio',
        'OpenSSL',
        'github.com/xtls/xray-core',
        'github.com/amnezia-vpn/amneziawg-go/v3',
      ]),
    );
    expect(packages, isNot(contains('WireGuard Android tunnel library')));
    expect(packages, isNot(contains('Android SDK Platforms')));
    expect(
      packages,
      isNot(contains('github.com/amnezia-vpn/amneziawg-android')),
    );
  }, variant: platform);

  testWidgets('account preferences omit the Android VPN settings', (
    tester,
  ) async {
    final controller = _controller();
    await tester.binding.setSurfaceSize(const Size(430, 2800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(Scaffold(body: AccountPage(controller: controller))),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('account-legal')), findsOneWidget);
    expect(find.byKey(const ValueKey('account-subscription')), findsOneWidget);
    expect(find.byKey(const ValueKey('open-diagnostics')), findsOneWidget);
    expect(find.byKey(const ValueKey('protection-guide-info')), findsNothing);
    expect(
      find.byKey(const ValueKey('protection-open-settings')),
      findsNothing,
    );
  }, variant: platform);

  testWidgets('the Google button follows the configured iOS OAuth client', (
    tester,
  ) async {
    final controller = _controller();
    const channel = MethodChannel('com.fuzevpn/device');
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final configured in [false, true]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getProfile');
        return {
          'television': false,
          'amazon': false,
          'google_auth': configured,
        };
      });
      final profile = await DeviceProfile.load();
      await tester.pumpWidget(
        _app(
          AuthenticationPage(controller: controller, loginOnly: true),
          device: profile,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('iOS'), findsOneWidget);
      expect(find.byKey(const ValueKey('auth-login-email')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('auth-google')),
        configured ? findsOneWidget : findsNothing,
      );
    }
  }, variant: platform);

  testWidgets('all five protocols remain available without per-app exclusion', (
    tester,
  ) async {
    final controller = _controller();
    expect(controller.supportsSystemProtectionSettings, isFalse);
    expect(controller.supportsSplitTunneling, isFalse);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: SingleChildScrollView(
            child: ProtocolOptions(
              controller: controller,
              showAlternatives: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final option in ProtocolPreference.values) {
      expect(
        find.byKey(ValueKey('protocol-option-${option.storageValue}')),
        findsOneWidget,
      );
    }
    expect(find.byKey(const ValueKey('split-tunnel-open')), findsNothing);
  }, variant: platform);
}
