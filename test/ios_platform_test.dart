import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/ios_services.dart';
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
    preferences: bridge,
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
    expect(
      PublicLinks.appUpdate(profile, language).toString(),
      'https://apps.apple.com/app/id6851749040',
    );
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

  test('the Google button font ships only with the Google service', () async {
    final manifest = await rootBundle.loadString('FontManifest.json');
    final families = [
      for (final font in jsonDecode(manifest) as List) font['family'],
    ];
    expect(families, contains('Archivo'));
    expect(families.contains('Google Sans'), IosServices.googleSignIn);
  });

  test('localized store and connection copy covers every iOS locale', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final oldNames = RegExp(
      'Android|اندروید|Google[ -]Play|VpnService|Keystore',
    );
    // A store rule never rewrites the end of a longer word
    // ("ein" -> "eim"). Articles and case endings agree with "App Store":
    // feminine in Portuguese, "az" and back-vowel endings in Hungarian,
    // back-vowel endings in Turkish and Azerbaijani.
    final brokenForms = {
      'de': RegExp(r'(?<!\p{L})(?:eim|keim|deim|seim|meim) ', unicode: true),
      'pt': RegExp(
        r'(?<!\p{L})(?:[Oo]|[Dd]o|[Nn]o|[Pp]elo|[Aa]o) App Store',
        unicode: true,
      ),
      'hu': RegExp(
        r'(?<!\p{L})[Aa] App Store|App Store-?(?:ben|en)(?!\p{L})',
        unicode: true,
      ),
      'tr': RegExp(r"App Store['’]den?(?!\p{L})", unicode: true),
      'az': RegExp(r'App Store-dən?(?!\p{L})', unicode: true),
      'et': RegExp(r'App Stores\b|App Store (?:kaudu|konto|tellimus)'),
      'hr': RegExp(r'App Store[au]\b'),
    };
    void expectWellFormed(String value, String languageTag, String reason) {
      final broken = brokenForms[languageTag];
      if (broken == null) return;
      expect(value, isNot(contains(broken)), reason: reason);
    }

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
        // With or without a trial, the App Store terms name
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
        expectWellFormed(value, local.localeName, '${language.tag} $key');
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
          expectWellFormed(value, local.localeName, '${language.tag} $code');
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
    final de = lookupAppLocalizations(const Locale('de'));
    expect(
      AppCopy.resolve(de, 'billing.deleteAccountWarning'),
      'Wenn Sie ein App Store-Abonnement haben, deaktiviert das Löschen Ihres '
      'FuzeVPN-Kontos dessen Verlängerung nicht. Verwalten oder deaktivieren '
      'Sie die Verlängerung separat im App Store.',
    );
    expect(
      PlatformFeatures.brandText(
        'Kein Google Play-Konto: dein Google-Play-Abonnement, Mit Google Play.',
        localeName: 'de',
      ),
      'Kein App Store-Konto: dein App Store-Abonnement, Mit dem App Store.',
    );
    final pt = lookupAppLocalizations(const Locale('pt'));
    expect(
      AppCopy.resolve(pt, 'billing.continue'),
      'Continuar com a App Store',
    );
    expect(
      AppCopy.resolve(pt, 'billing.storeUnavailable'),
      'A App Store não está disponível neste dispositivo.',
    );
    expect(
      AppCopy.resolve(pt, 'billing.deleteAccountWarning'),
      'Se você tem uma assinatura da App Store, excluir sua conta FuzeVPN não '
      'cancela a renovação. Gerencie ou cancele a renovação separadamente na '
      'App Store.',
    );
    expect(
      AppCopy.resolve(pt, 'billing.priceDisclosure'),
      startsWith('Preço fornecido pela App Store.'),
    );
    expect(
      PlatformFeatures.brandText(
        'Plano Google Play. Ao Google Play, pedido Google Play.',
        localeName: 'pt',
      ),
      'Plano App Store. À App Store, pedido App Store.',
    );
    for (final (tag, text) in [
      ('hu', 'Lemondás az App Store-ban'),
      ('tr', 'App Store’dan iptal'),
      ('az', 'App Store-da ləğv edin'),
      ('et', 'Tühista App Store’i kaudu'),
      ('hr', 'Otkazivanje u trgovini App Store'),
    ]) {
      final local = lookupAppLocalizations(Locale(tag));
      expect(AppCopy.resolve(local, 'billing.cancellation'), text, reason: tag);
    }
    final et = lookupAppLocalizations(const Locale('et'));
    expect(
      AppCopy.resolve(et, 'billing.deleteAccountWarning'),
      contains('App Store’i tellimus'),
    );
    expect(
      AppCopy.resolve(et, 'guest.restoreError'),
      contains('App Store’i kontoga'),
    );
    expect(
      AppCopy.resolve(
        et,
        'notice.controller.message',
        arguments: const {'code': 'stealth_update_required'},
      ),
      endsWith('App Store’is.'),
    );
    final hr = lookupAppLocalizations(const Locale('hr'));
    expect(
      AppCopy.resolve(hr, 'billing.deleteAccountWarning'),
      endsWith('u trgovini App Store.'),
    );
    expect(
      AppCopy.resolve(hr, 'guest.emailExists'),
      endsWith('putem trgovine App Store.'),
    );
    expect(
      AppCopy.resolve(
        lookupAppLocalizations(const Locale('hu')),
        'billing.storeUnavailable',
      ),
      'Az App Store nem érhető el ezen az eszközön.',
    );
    expect(
      AppCopy.resolve(fr, 'locations.changeActive', arguments: {'name': name}),
      contains(name),
    );
  });

  // The iOS renewal terms replace the Google Play ones only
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
    final pins =
        jsonDecode(File('tools/dependency-pins.json').readAsStringSync())
            as Map<String, dynamic>;
    for (final name in ['xray', 'amneziawg']) {
      final pin = pins[name] as Map<String, dynamic>;
      final files = pin['patched_files_sha256'] as Map<String, dynamic>;
      final notice = entries
          .singleWhere((e) => e.packages.contains(pin['module']))
          .paragraphs
          .map((paragraph) => paragraph.text)
          .join('\n');
      final listed = RegExp(r'[\w./-]+\.go\b').allMatches(notice);
      expect(
        listed.map((m) => m[0]),
        unorderedEquals(files.keys),
        reason: name,
      );
    }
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

  testWidgets(
    'OAuth configuration alone cannot enable Google or Apple on iOS',
    (tester) async {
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
        expect(find.byKey(const ValueKey('auth-google')), findsNothing);
        expect(find.byKey(const ValueKey('auth-apple')), findsNothing);
      }
    },
    variant: platform,
  );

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
