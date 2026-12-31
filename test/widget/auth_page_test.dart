import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

void main() {
  for (final width in [360.0, 1000.0]) {
    testWidgets(
      'failed login retains both fields after notice dismissal at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = _controller(api: _RejectedLoginApi());
        addTearDown(controller.dispose);
        await tester.pumpWidget(_testApp(controller));
        const emailKey = ValueKey('auth-login-email');
        const passwordKey = ValueKey('auth-login-password');
        await tester.enterText(find.byKey(emailKey), 'fixture@example.invalid');
        await tester.enterText(find.byKey(passwordKey), 'fixture password');
        final submit = find.byKey(const ValueKey('auth-login-submit'));
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(controller.notice, isNotNull);
        for (final dismiss in [false, true]) {
          if (dismiss) {
            controller.clearNotice();
            await tester.pumpAndSettle();
          }
          expect(
            tester.widget<TextFormField>(find.byKey(emailKey)).controller!.text,
            'fixture@example.invalid',
          );
          expect(
            tester
                .widget<TextFormField>(find.byKey(passwordKey))
                .controller!
                .text,
            'fixture password',
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('login does not impose the guest claim email limit', (
    tester,
  ) async {
    final api = _RejectedLoginApi();
    final controller = _controller(api: api);
    addTearDown(controller.dispose);
    await tester.pumpWidget(_testApp(controller));
    // A 64-byte local part and 191 bytes from the @ through the domain.
    final email = '${'é' * 32}@${'b' * 60}.${'c' * 60}.${'d' * 63}.test';
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-email')),
      email,
    );
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-password')),
      'fixture password',
    );
    final submit = find.byKey(const ValueKey('auth-login-submit'));
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(api.emails, [email]);
  });

  testWidgets('a password, hidden or shown, is never corrected nor learned', (
    tester,
  ) async {
    final controller = _controller();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_testApp(controller));
    void expectPrivate(Finder field, {required bool shown}) {
      final EditableText text = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(text.obscureText, !shown);
      expect(text.autocorrect, isFalse);
      expect(text.enableSuggestions, isFalse);
      expect(text.enableIMEPersonalizedLearning, isFalse);
      if (shown) expect(text.keyboardType, TextInputType.visiblePassword);
    }

    Future<void> reveal(Finder field) async {
      final Finder toggle = find.descendant(
        of: field,
        matching: find.byType(IconButton),
      );
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pump();
    }

    final Finder login = find.byKey(const ValueKey('auth-login-password'));
    expectPrivate(login, shown: false);
    await reveal(login);
    expectPrivate(login, shown: true);
    expect(tester.takeException(), isNull);
  });

  testWidgets('login keeps its existing nonempty password validation', (
    tester,
  ) async {
    final controller = _controller();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_testApp(controller));
    final password = tester.widget<TextFormField>(
      find.byType(TextFormField).at(1),
    );
    expect(password.validator!(''), isNotNull);
    expect(password.validator!('é'), isNull);
    expect(password.validator!('a' * 73), isNull);
  });

  for (final language in AppLanguages.all) {
    testWidgets(
      'compact authentication ${language.tag} stays scrollable at 200 percent text',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final VpnAppController controller = _controller();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(
              tester.view,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: _testApp(controller, locale: language.locale),
          ),
        );

        final localizations = AppLocalizations.of(
          tester.element(find.byType(AuthenticationPage)),
        );
        expect(localizations.localeName.replaceAll('_', '-'), language.tag);
        expect(find.text('FuzeVPN'), findsOneWidget);
        final signIn = find.widgetWithText(
          FilledButton,
          localizations.action_login,
        );
        await tester.scrollUntilVisible(
          signIn,
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(signIn.hitTestable(), findsOneWidget);
        expect(find.byType(ListView), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Widget _testApp(
  VpnAppController controller, {
  Locale locale = const Locale('fr'),
}) => MaterialApp(
  locale: locale,
  supportedLocales: AppLanguages.supportedLocales,
  localeListResolutionCallback: AppLanguages.resolve,
  localizationsDelegates: AppLocalizationDelegates.all,
  theme: FuzeVpnTheme.light(),
  home: AuthenticationPage(controller: controller),
);

VpnAppController _controller({VpnApiRepository? api}) => VpnAppController(
  api: api ?? _UnusedApi(),
  sessionStore: _UnusedStore(),
  preferences: _UnusedPreferences(),
  tunnel: _IdleTunnel(),
);

class _UnusedApi implements VpnApiRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RejectedLoginApi extends _UnusedApi {
  final emails = <String>[];

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    emails.add(email);
    throw const ApiException(statusCode: 401, errorCode: 'invalid_credentials');
  }
}

class _UnusedStore implements SecureSessionStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedPreferences implements AppPreferenceStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _IdleTunnel implements VpnTunnelGateway {
  @override
  Stream<VpnRuntimeState> get states => const Stream<VpnRuntimeState>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
