// A signed-in account on real iPhone screens (sizes, system insets and the
// app's fonts), with what the server and the store answer.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import '../session/support/session_harness.dart';

final iosOnly = TargetPlatformVariant.only(TargetPlatform.iOS);
final french = lookupAppLocalizations(const Locale('fr'));

/// The widest text setting of iOS, and the largest accessibility ones.
const accessibilityScales = <double>[1.35, 1.94, 2.35, 2.76, 3.12];

class Phone {
  const Phone(this.width, this.height, this.top, this.bottom);

  final double width;
  final double height;
  final double top;
  final double bottom;

  @override
  String toString() => '${width.toInt()}x${height.toInt()}';
}

const phoneSe1 = Phone(320, 568, 20, 0);
const phoneSe = Phone(375, 667, 20, 0);
const phone15 = Phone(393, 852, 59, 34);
const phoneMax = Phone(440, 956, 62, 34);
const phones = <Phone>[phoneSe1, phoneSe, phone15, phoneMax];

Future<void> loadAppFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (family, files) in const [
    ('Archivo', ['assets/fonts/Archivo-Variable.ttf']),
    (
      'IBM Plex Mono',
      [
        'assets/fonts/IBMPlexMono-Regular.ttf',
        'assets/fonts/IBMPlexMono-SemiBold.ttf',
      ],
    ),
    ('Noto Sans Arabic', ['assets/fonts/NotoSansArabic.ttf']),
    ('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']),
  ]) {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }
}

void usePhone(WidgetTester tester, Phone phone, {double textScale = 1}) {
  final insets = FakeViewPadding(top: phone.top, bottom: phone.bottom);
  tester.view
    ..physicalSize = Size(phone.width, phone.height)
    ..devicePixelRatio = 1
    ..padding = insets
    ..viewPadding = insets;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// The app's own wrapping: every notification rebuilds it.
Widget interfaceApp(
  VpnAppController controller, {
  required Widget Function() home,
  Locale locale = const Locale('fr'),
}) => AnimatedBuilder(
  animation: controller,
  builder: (_, _) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppLanguages.supportedLocales,
    localeListResolutionCallback: AppLanguages.resolve,
    localizationsDelegates: AppLocalizationDelegates.all,
    theme: FuzeVpnTheme.light(),
    builder: (BuildContext context, Widget? child) =>
        DeviceProfileScope(profile: DeviceProfile.handheld, child: child!),
    home: home(),
  ),
);

/// Whether a person sees all of [target]: nothing covers or cuts it.
bool fullySeen(WidgetTester tester, Finder target) {
  if (target.evaluate().isEmpty) return false;
  final box = tester.renderObject<RenderBox>(target.first);
  final area = box.localToGlobal(Offset.zero) & box.size;
  for (var y = area.top + 1; y < area.bottom; y += 4) {
    final point = Offset(area.center.dx, y);
    if (y < 0 || y > tester.view.physicalSize.height) return false;
    if (!tester
        .hitTestOnBinding(point)
        .path
        .any((entry) => entry.target == box)) {
      return false;
    }
  }
  return true;
}

/// Scrolls like a finger, a little at a time, until [target] is fully seen.
Future<void> scrollToSee(
  WidgetTester tester,
  Finder target, {
  bool up = false,
}) async {
  for (var i = 0; i < 200 && !fullySeen(tester, target); i++) {
    final page = find.byType(Scrollable).hitTestable().first;
    final gesture = await tester.startGesture(tester.getCenter(page));
    await gesture.moveBy(Offset(0, up ? 20 : -20));
    await gesture.moveBy(Offset(0, up ? 30 : -30));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.moveBy(Offset.zero);
    await gesture.up();
    await tester.pumpAndSettle();
  }
  expect(fullySeen(tester, target), isTrue, reason: '$target');
}

/// Types the password of the registered account and confirms its deletion.
Future<void> confirmDeletion(
  WidgetTester tester, {
  String password = 'account-password',
}) async {
  final field = find.byKey(const ValueKey('delete-account-password'));
  await tester.ensureVisible(field);
  await tester.enterText(field, password);
  final confirm = find.byKey(const ValueKey('delete-account-continue'));
  await tester.ensureVisible(confirm);
  await tester.pumpAndSettle();
  await tester.tap(confirm);
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

/// What a screen reader meets, in its order.
List<SemanticsData> spoken(WidgetTester tester) => [
  for (final node in tester.semantics.simulatedAccessibilityTraversal())
    node.getSemanticsData(),
];

/// The texts iOS announces by itself: a live region says its own label only.
List<String> announced(WidgetTester tester) => [
  for (final data in spoken(tester))
    if (data.flagsCollection.isLiveRegion) data.label,
];

/// The live regions on screen: iOS announces one when its node is new or its
/// text changes.
Set<int> liveRegions(WidgetTester tester) => {
  for (final node in tester.semantics.simulatedAccessibilityTraversal())
    if (node.getSemanticsData().flagsCollection.isLiveRegion) node.id,
};

/// Answers the clipboard, or refuses it.
void useClipboard(WidgetTester tester, {required bool Function() works}) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (MethodCall call) async {
      if (call.method == 'Clipboard.setData' && !works()) {
        throw PlatformException(code: 'clipboard');
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

class InterfaceTunnel extends SessionTunnel
    implements DiagnosticPlatformGateway {
  bool exportFails = false;

  @override
  Future<VpnRuntimeState> diagnosticSnapshot() => getState();

  @override
  Future<Map<String, Object?>> diagnosticMetadata() async => {
    'app_version': '1.0.0',
    'app_build': 1,
  };

  @override
  Future<bool> exportDiagnosticReport(String json) async => exportFails
      ? throw const NativeVpnException('diagnostic_export_failed')
      : true;
}

class _NoTransport extends ApiHttpTransport {
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) =>
      throw UnimplementedError();
}

class InterfaceApi extends SessionApi implements AccountDeletionRepository {
  bool canUseVpn = true;

  /// False for an account opened with Google alone; null on an older API.
  bool? hasPassword;
  Object? profileFailure;

  /// The account of a guest's token: a registered one once it is claimed.
  UserProfile guestAccount = guestA;
  Object? deletionFailure;
  int deletions = 0;

  /// The passwords sent to confirm the deletion of the registered account.
  final deletionPasswords = <String>[];

  @override
  Future<UserProfile> me(String token) async {
    if (profileFailure != null) throw profileFailure!;
    return token == 'token-b'
        ? UserProfile(
            userId: 'registered-b',
            email: 'b@example.test',
            emailVerified: true,
            hasPassword: hasPassword,
            canUseVpn: canUseVpn,
          )
        : guestAccount;
  }

  @override
  Future<void> deleteAccount(String token, {required String currentPassword}) {
    deletionPasswords.add(currentPassword);
    return requestAccountDeletion(token);
  }

  /// Holds the answers to the deletion requests.
  Future<void>? deletionGate;

  /// The addresses that were sent a link to choose a password.
  final resetEmails = <String>[];

  @override
  Future<void> requestPasswordReset(String email) {
    resetEmails.add(email);
    return super.requestPasswordReset(email);
  }

  @override
  Future<void> requestAccountDeletion(String token) async {
    deletions++;
    await deletionGate;
    if (deletionFailure != null) throw deletionFailure!;
  }
}

class InterfaceShop implements PlayBillingGateway {
  final _events = StreamController<PlayBillingEvent>.broadcast();

  @override
  Stream<PlayBillingEvent> get events => _events.stream;

  @override
  Future<List<PlaySubscriptionPlan>> queryPlans() async => const [
    PlaySubscriptionPlan(
      productId: 'premium',
      basePlanId: 'monthly',
      offerToken: 'monthly',
      formattedPrice: '4,79 €',
      currencyCode: 'EUR',
      billingPeriod: 'P1M',
      priceAmountMicros: 4790000,
    ),
  ];

  @override
  Future<void> launchSubscription({
    required PlaySubscriptionPlan plan,
    required String obfuscatedAccountId,
  }) async {}

  @override
  Future<List<PlayPurchase>> queryOwnedPurchases() async => const [];

  @override
  Future<void> openSubscriptionManagement() async {}

  @override
  void dispose() => unawaited(_events.close());
}

class InterfaceBilling implements BillingApiRepository {
  BillingSubscription subscription = const BillingSubscription(
    status: 'none',
    hasAccess: false,
  );

  @override
  Future<BillingSubscription> getSubscription(String token) async =>
      subscription;

  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async =>
      const BillingPurchaseContext(
        obfuscatedAccountId: '724b2228-6ac6-4b6c-8e98-5f34b941e6fd',
        purchaseAllowed: true,
      );

  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) async => BillingVerification(
    purchaseStatus: 'verified',
    subscription: subscription,
  );
}

class InterfaceHarness {
  InterfaceHarness._({InterfaceTunnel? withTunnel})
    : tunnel = withTunnel ?? InterfaceTunnel() {
    store = SessionStore(tunnel, nativeModel: true);
    controller = VpnAppController(
      api: api,
      sessionStore: store,
      preferences: SessionPreferences(),
      tunnel: tunnel,
      billingGateway: InterfaceShop(),
      billingApi: billing,
      diagnostics: DiagnosticService(
        transport: _NoTransport(),
        baseUri: Uri.parse('https://fixture.invalid'),
        scheduleRetries: false,
        monotonicMilliseconds: () => 0,
      ),
    );
  }

  final api = InterfaceApi();
  final billing = InterfaceBilling();
  final InterfaceTunnel tunnel;
  late final SessionStore store;
  late final VpnAppController controller;

  /// The registered account, with or without the VPN right.
  static Future<InterfaceHarness> account({
    bool canUseVpn = true,
    bool? hasPassword,
    InterfaceTunnel? withTunnel,
  }) async {
    final h = InterfaceHarness._(withTunnel: withTunnel);
    h.store.activeUser = 'registered-b';
    h.store.accountSessions['registered-b'] = session('token-b');
    // No device yet: the app says that one the API does not list was removed.
    h.api.canUseVpn = canUseVpn;
    h.api.hasPassword = hasPassword;
    await h.controller.initialize();
    expect(h.controller.isSignedIn, isTrue);
    expect(h.controller.notice, isNull);
    return h;
  }

  /// A guest who has the VPN right.
  static Future<InterfaceHarness> guest() async {
    final h = InterfaceHarness._();
    h.store.activeUser = 'guest-a';
    h.store.accountSessions['guest-a'] = session('token-a');
    h.store.credential = guestCredential;
    h.store.autoResume = true;
    await h.controller.initialize();
    expect(h.controller.profile?.isGuest, isTrue);
    return h;
  }

  /// The app without an account.
  static Future<InterfaceHarness> signedOut({
    InterfaceTunnel? withTunnel,
  }) async {
    final h = InterfaceHarness._(withTunnel: withTunnel);
    await h.controller.initialize();
    expect(h.controller.isSignedIn, isFalse);
    return h;
  }

  Future<void> showHome(
    WidgetTester tester, {
    Locale locale = const Locale('fr'),
  }) async {
    await tester.pumpWidget(
      interfaceApp(
        controller,
        locale: locale,
        home: () => HomeShell(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> close() async {
    controller.dispose();
    await tunnel.close();
  }
}
