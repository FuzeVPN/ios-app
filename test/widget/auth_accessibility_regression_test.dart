import 'dart:async';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/guest_claim_page.dart';
import 'package:fuzevpn_ios/google_auth_controller.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

// Regressions reproduced by audit A15, with bundled fonts and no real services.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Archivo',
    )..addFont(rootBundle.load('assets/fonts/Archivo-Variable.ttf'))).load();
  });
  testWidgets('email validation remains complete at 320dp and 200%', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _UiController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(controller, const TextScaler.linear(2)));
    final submit = find.byKey(const ValueKey('auth-login-submit'));
    await tester.scrollUntilVisible(
      submit,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    final copy = AppLocalizations.of(
      tester.element(find.byType(AuthenticationPage)),
    );
    final error = find.text(copy.validation_email);
    expect(error, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(error);
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the first correction stays visible while the keyboard retreats at 312%',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(375, 667)
        ..viewInsets = const FakeViewPadding(bottom: 250);
      addTearDown(tester.view.reset);
      final controller = _UiController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_app(controller, const TextScaler.linear(3.12)));
      final email = find.byKey(const ValueKey('auth-login-email'));
      final password = find.byKey(const ValueKey('auth-login-password'));
      final copy = AppLocalizations.of(
        tester.element(find.byType(AuthenticationPage)),
      );
      await _reveal(tester, password);
      await tester.showKeyboard(password);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text(copy.validation_required), findsOneWidget);
      for (final inset in [250.0, 130.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        final area = tester.getRect(find.byType(ListView));
        final error = tester.getRect(find.text(copy.validation_email));
        expect(tester.getTopLeft(email).dy, greaterThanOrEqualTo(area.top - 1));
        expect(error.top, greaterThanOrEqualTo(area.top));
        expect(error.bottom, lessThanOrEqualTo(area.bottom));
      }
      // Flutter delays the first validation announcement by one second on iOS.
      await tester.pump(const Duration(seconds: 1));
      expect(controller.isAuthenticating, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Back is blocked until email login ends and can leave after failure',
    (tester) async {
      final controller = _UiController();
      addTearDown(controller.dispose);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        _app(
          controller,
          TextScaler.noScaling,
          navigator: navigator,
          home: const Scaffold(body: Text('audit root')),
        ),
      );
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => AuthenticationPage(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('auth-login-email')),
        'audit@example.invalid',
      );
      await tester.enterText(
        find.byKey(const ValueKey('auth-login-password')),
        'audit-only',
      );
      final submit = find.byKey(const ValueKey('auth-login-submit'));
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pump();
      expect(controller.isAuthenticating, isTrue);
      final back = find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(back).onPressed, isNull);
      final route = ModalRoute.of(
        tester.element(find.byType(AuthenticationPage)),
      )!;
      expect(route.popDisposition, RoutePopDisposition.doNotPop);
      expect(await navigator.currentState!.maybePop(), isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(route.isActive, isTrue);
      expect(controller.isAuthenticating, isTrue);
      controller.login.complete(false);
      await tester.pumpAndSettle();
      expect(find.byType(AuthenticationPage), findsOneWidget);
      expect(controller.isSignedIn, isFalse);
      expect(route.popDisposition, RoutePopDisposition.pop);
      expect(await navigator.currentState!.maybePop(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(AuthenticationPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a back swipe already under way prevents a new login', (
    tester,
  ) async {
    final controller = _UiController();
    addTearDown(controller.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      _app(
        controller,
        TextScaler.noScaling,
        navigator: navigator,
        home: const Scaffold(),
      ),
    );
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AuthenticationPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-email')),
      'audit@example.invalid',
    );
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-password')),
      'audit-password',
    );
    final submit = find.byKey(const ValueKey('auth-login-submit'));
    await _reveal(tester, submit);
    final callback = tester.widget<FilledButton>(submit).onPressed!;
    final swipe = await tester.startGesture(const Offset(2, 220));
    await swipe.moveBy(const Offset(90, 0));
    await tester.pump();
    expect(navigator.currentState!.userGestureInProgress, isTrue);
    callback();
    expect(controller.isAuthenticating, isFalse);
    await swipe.moveBy(const Offset(600, 0));
    await swipe.up();
    await tester.pumpAndSettle();
    expect(find.byType(AuthenticationPage), findsNothing);
    expect(controller.isSignedIn, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final initialWidth in [600.0, 1000.0]) {
    testWidgets(
      'login keeps controllers and values across 840dp from $initialWidth',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(initialWidth, 1000);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = _UiController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(_app(controller, TextScaler.noScaling));
        final email = find.byKey(const ValueKey('auth-login-email'));
        final password = find.byKey(const ValueKey('auth-login-password'));
        await tester.ensureVisible(email);
        await tester.enterText(email, 'audit@example.invalid');
        await tester.ensureVisible(password);
        await tester.enterText(password, 'audit-password');
        final emailController = tester.widget<TextFormField>(email).controller;
        final passwordController = tester
            .widget<TextFormField>(password)
            .controller;
        tester.view.physicalSize = Size(initialWidth == 600 ? 1000 : 600, 600);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextFormField>(email).controller,
          same(emailController),
        );
        expect(
          tester.widget<TextFormField>(password).controller,
          same(passwordController),
        );
        expect(emailController!.text, 'audit@example.invalid');
        expect(passwordController!.text, 'audit-password');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('login waits for final admission before closing its route', (
    tester,
  ) async {
    final controller = _UiController();
    addTearDown(controller.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      _app(
        controller,
        TextScaler.noScaling,
        navigator: navigator,
        home: const Scaffold(body: Text('audit root')),
      ),
    );
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AuthenticationPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-email')),
      'audit@example.invalid',
    );
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-password')),
      'audit-password',
    );
    final submit = find.byKey(const ValueKey('auth-login-submit'));
    await _reveal(tester, submit);
    await tester.tap(submit);
    await tester.pump();
    controller.publishProfileWhileBusy();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AuthenticationPage), findsOneWidget);
    expect(controller.isAuthenticating, isTrue);
    controller.login.complete(true);
    await tester.pumpAndSettle();
    expect(find.byType(AuthenticationPage), findsNothing);
    expect(controller.isSignedIn, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('password recovery error wraps at 320dp and 200%', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _UiController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(controller, const TextScaler.linear(2)));
    final copy = AppLocalizations.of(
      tester.element(find.byType(AuthenticationPage)),
    );
    final forgot = find.text(copy.action_forgotPassword);
    await _reveal(tester, forgot);
    await tester.tap(forgot);
    await tester.pumpAndSettle();
    final send = find.text(copy.passwordReset_send);
    await _reveal(tester, send);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(
      tester
          .renderObject<RenderParagraph>(find.text(copy.validation_email))
          .didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest claim email and password errors wrap at 200%', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _UiController()
      .._profile = const UserProfile(
        userId: 'audit-guest',
        identityKind: 'guest',
        canClaimAccount: true,
      );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        controller,
        const TextScaler.linear(2),
        home: GuestClaimPage(controller: controller),
      ),
    );
    final copy = AppLocalizations.of(
      tester.element(find.byType(GuestClaimPage)),
    );
    final password = find.byKey(const ValueKey('guest-claim-password'));
    await _reveal(tester, password);
    expect(
      tester
          .renderObject<RenderParagraph>(find.text(copy.form_passwordMin))
          .didExceedMaxLines,
      isFalse,
    );
    final submit = find.byKey(const ValueKey('guest-claim-submit'));
    await _reveal(tester, submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    for (final message in [copy.validation_email, copy.validation_password]) {
      expect(
        tester
            .renderObject<RenderParagraph>(find.text(message))
            .didExceedMaxLines,
        isFalse,
      );
    }
    await _reveal(tester, password);
    await tester.enterText(password, 'é' * 37);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.text(copy.validation_passwordTooLong),
          )
          .didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });
}

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).last,
    );
  } else {
    await tester.ensureVisible(finder);
  }
  await tester.pumpAndSettle();
}

Widget _app(
  _UiController controller,
  TextScaler scaler, {
  GlobalKey<NavigatorState>? navigator,
  Widget? home,
}) => MaterialApp(
  navigatorKey: navigator,
  locale: const Locale('fr'),
  supportedLocales: AppLanguages.supportedLocales,
  localizationsDelegates: AppLocalizationDelegates.all,
  // The app caches its theme. The test process switches platforms per case.
  theme: FuzeVpnTheme.light().copyWith(platform: defaultTargetPlatform),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: scaler),
    child: child!,
  ),
  home: home ?? AuthenticationPage(controller: controller),
);

class _UiController extends ChangeNotifier implements VpnAppController {
  @override
  bool get canManageUnlinkedGuestReceipt => false;

  final login = Completer<bool>();
  final registration = Completer<bool>();
  @override
  final googleAuth = GoogleAuthController();
  @override
  GoogleAuthController? get appleAuth => null;
  bool _busy = false;
  bool _signedIn = false;
  UserProfile? _profile;
  @override
  bool get isAuthenticating => _busy;
  @override
  bool get isSignedIn => _signedIn;
  @override
  UserProfile? get profile => _profile;
  @override
  bool get isGuestActionBusy => false;
  @override
  bool get awaitingClaimedProfile => false;
  @override
  final Object sessionIdentity = Object();
  @override
  String? get guestMessageKey => null;
  @override
  Locale? get locale => const Locale('fr');
  @override
  AppNotice? get notice => null;
  @override
  void clearNotice() {}
  void publishProfileWhileBusy() {
    _profile = const UserProfile(
      userId: 'audit-member',
      identityKind: 'registered',
      canManageAccount: true,
    );
    _signedIn = true;
    notifyListeners();
  }

  @override
  Future<bool> signIn({
    required String email,
    required String password,
    VoidCallback? onCredentialsAccepted,
    Future<String> Function()? confirmChallenge,
  }) async {
    _busy = true;
    notifyListeners();
    final result = await login.future;
    if (result) onCredentialsAccepted?.call();
    _busy = false;
    _signedIn = result;
    notifyListeners();
    return result;
  }

  @override
  Future<bool> register(
    RegisterAccountRequest request, {
    VoidCallback? onCredentialsAccepted,
  }) async {
    _busy = true;
    notifyListeners();
    final result = await registration.future;
    if (result) onCredentialsAccepted?.call();
    _busy = false;
    notifyListeners();
    return result;
  }

  @override
  void dispose() {
    googleAuth.dispose();
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
