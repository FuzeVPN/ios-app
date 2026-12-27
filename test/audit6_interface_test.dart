// Screens: a sign-in refused or finished while something else runs, the
// password sheet above the keyboard, long words, what VoiceOver is told, and
// SmartDNS on a network just joined.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/guest_claim_page.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';
import 'package:fuzevpn_ios/widgets/vpn_disclosure_dialog.dart';

import 'fixtures/api_transport/synthetic_tls_fixture.dart';
import 'session/support/session_harness.dart';
import 'support/audit5_comptes_harness.dart' as accounts;
import 'support/interface_harness.dart';
import 'support/welcome_ui_fixture.dart';

const _homeIp = '81.2.69.160';
const _elsewhereIp = '198.51.100.24';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// The words of [paragraph] drawn on more than one line. A line may still end
/// after a hyphen.
List<String> _cutWords(RenderParagraph paragraph) {
  final text = paragraph.text.toPlainText();
  return [
    for (final word in RegExp(r'[^\s\-/·]+').allMatches(text))
      if ({
            for (final box in paragraph.getBoxesForSelection(
              TextSelection(baseOffset: word.start, extentOffset: word.end),
            ))
              box.top.round(),
          }.length >
          1)
        word[0]!,
  ];
}

/// A login that waits for [gate], if any.
class _SlowLoginServer extends accounts.AccountsServer {
  Completer<void>? gate;

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    await gate?.future;
    return super.login(email: email, password: password);
  }
}

class _SlowLoginHarness extends accounts.AccountsHarness {
  @override
  // ignore: overridden_fields
  final _SlowLoginServer server = _SlowLoginServer();
}

/// A storage that keeps the favorites of the device.
class _FavoritePreferences extends SessionPreferences
    implements FavoriteLocationStore {
  Set<String> saved = {paris.id};

  @override
  Future<Set<String>> readFavoriteLocations() async => saved;
  @override
  Future<void> writeFavoriteLocations(Set<String> value) async => saved = value;
}

/// No proxy of this machine between the app and the local server.
class _Direct extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri uri, Map<String, String>? environment) =>
      'DIRECT';
}

List<String> _requests(SessionApi api) => [
  for (final (request, _) in api.smartDnsCalls) request,
];

Future<void> _showSmartDns(WidgetTester tester, InterfaceHarness h) async {
  await tester.pumpWidget(
    interfaceApp(
      h.controller,
      home: () => SmartDnsPage(controller: h.controller),
    ),
  );
  await tester.pumpAndSettle();
}

/// The SmartDNS page over the whole app, which reads again on a return to it.
Future<void> _openSmartDns(WidgetTester tester, InterfaceHarness h) async {
  await h.showHome(tester);
  await tester.tap(find.text(french.nav_account).last);
  await tester.pumpAndSettle();
  await scrollToSee(tester, _key('smart-dns-open'));
  await tapKey(tester, 'smart-dns-open');
  expect(_key('smart-dns-page'), findsOneWidget);
}

SmartDnsStatus _limitedUntil(DateTime next) => SmartDnsStatus(
  available: true,
  eligible: true,
  dnsServers: const <String>['51.15.0.10'],
  ip: _elsewhereIp,
  currentIp: _homeIp,
  changesLeft: 0,
  nextChangeAt: next,
);

void main() {
  setUpAll(loadAppFonts);

  testWidgets('audit7 choisir un thème après une coupure', (tester) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await h.showHome(tester);
    h.tunnel.emit(connectedAt(h.controller.selectedLocation!));
    await tester.pumpAndSettle();
    await tester.tap(find.text(french.nav_account).last);
    await tester.pumpAndSettle();
    await scrollToSee(tester, _key('appearance-settings'));
    await tapKey(tester, 'appearance-settings');
    expect(h.controller.notice, isNull);
    h.tunnel.emit(
      const VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        protocol: VpnProtocol.wireGuard,
        messageCode: 'tunnel_disconnected',
        noTunnelLeft: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(h.controller.notice, isNotNull);
    await tapKey(tester, 'theme-dark');
    expect(tester.takeException(), isNull);
    expect(h.controller.themeMode, ThemeMode.dark);
    expect(find.byType(BottomSheet), findsNothing);
  }, variant: iosOnly);

  testWidgets('audit7 échec du stockage du thème à portée de vue', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await h.showHome(tester);
    await tester.tap(find.text(french.nav_account).last);
    await tester.pumpAndSettle();
    await scrollToSee(tester, _key('appearance-settings'));
    await tapKey(tester, 'appearance-settings');
    // SessionPreferences refuses this write, which is not implemented.
    await tapKey(tester, 'theme-dark');
    expect(h.controller.notice?.arguments['preference'], 'theme');
    expect(h.controller.themeMode, ThemeMode.dark);
    final error = find.text(french.notice_preferenceSave_title);
    final visible = error.hitTestable().evaluate().isNotEmpty;
    // Positive control. Only a manual scroll towards the top reveals it.
    await scrollToSee(tester, error, up: true);
    expect(error.hitTestable(), findsOneWidget);
    expect(visible, isTrue, reason: 'Notice hidden when the sheet closed');
  }, variant: iosOnly);

  testWidgets('audit7 titre des emplacements à grande taille', (tester) async {
    usePhone(tester, phone15, textScale: accessibilityScales.last);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await tester.pumpWidget(
      interfaceApp(
        h.controller,
        home: () => Scaffold(
          body: LocationsPage(
            controller: h.controller,
            onLocationSelected: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      _cutWords(
        tester.renderObject<RenderParagraph>(
          find.text(french.nav_locations).first,
        ),
      ),
      isEmpty,
    );
  }, variant: iosOnly);

  group('Sign-in', () {
    testWidgets('a guest’s login waits for the connection, and says so', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final h = SessionHarness.guest(
        session('token-a0'),
        tunnel: const VpnRuntimeState(phase: VpnRuntimePhase.idle),
      );
      await h.controller.initialize();
      final gate = Completer<void>();
      h.api.onRegister = (_, _) async {
        await gate.future;
        return deviceConfiguration;
      };
      unawaited(h.controller.connect());
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(
        interfaceApp(
          h.controller,
          home: () =>
              AuthenticationPage(controller: h.controller, loginOnly: true),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      bool enabled() =>
          tester
              .widget<ButtonStyleButton>(_key('auth-login-submit'))
              .onPressed !=
          null;
      expect(h.controller.isConnecting, isTrue);
      expect(enabled(), isFalse);
      expect(_key('auth-guest-busy-message'), findsOneWidget);
      expect(find.text(french.notice_retryLater), findsOneWidget);

      gate.complete();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.isConnecting, isFalse);
      expect(enabled(), isTrue);
      expect(_key('auth-guest-busy-message'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await h.close();
    }, variant: iosOnly);

    for (final (what, open, over) in <(String, Finder, Finder)>[
      (
        'diagnostics',
        find.byIcon(Icons.health_and_safety_outlined),
        _key('diagnostics-page'),
      ),
      ('the languages', find.byIcon(Icons.language), _key('language-de')),
    ]) {
      testWidgets('finished under $what: Back does not return to the form', (
        tester,
      ) async {
        usePhone(tester, phone15);
        final h = _SlowLoginHarness();
        addTearDown(h.dispose);
        await h.controller.initialize();
        await tester.pumpWidget(
          interfaceApp(
            h.controller,
            home: () => Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => AuthenticationPage(
                          controller: h.controller,
                          loginOnly: true,
                        ),
                      ),
                    ),
                    child: const Text('home'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('home'));
        await tester.pumpAndSettle();
        await tester.enterText(_key('auth-login-email'), 'a@example.test');
        await tester.enterText(_key('auth-login-password'), 'fixture-password');
        final submit = _key('auth-login-submit');
        h.server.gate = Completer<void>();
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pump();
        expect(h.controller.isAuthenticating, isTrue);
        await tester.ensureVisible(open);
        await tester.pump();
        await tester.tap(open);
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(over, findsOneWidget);

        h.server.gate!.complete();
        await tester.pumpAndSettle();
        expect(h.controller.isSignedIn, isTrue);
        // What the user was reading stays.
        expect(over, findsOneWidget);
        Navigator.of(tester.element(over)).pop();
        await tester.pumpAndSettle();
        expect(submit, findsNothing);
        expect(find.text('home'), findsOneWidget);
        expect(h.server.count('login'), 1);
      }, variant: iosOnly);
    }

    for (final (phone, keyboard, scale) in const [
      (phoneSe, 260.0, 1.94),
      (phone15, 336.0, 2.35),
      (phoneMax, 346.0, 2.76),
    ]) {
      testWidgets('$phone x$scale: the address of a forgotten password is '
          'seen above the keyboard', (tester) async {
        usePhone(tester, phone, textScale: scale);
        final h = await InterfaceHarness.signedOut();
        addTearDown(h.close);
        await tester.pumpWidget(
          interfaceApp(
            h.controller,
            home: () =>
                AuthenticationPage(controller: h.controller, loginOnly: true),
          ),
        );
        await tester.pumpAndSettle();
        final forgotten = find.text(french.action_forgotPassword);
        await scrollToSee(tester, forgotten);
        await tester.tap(forgotten);
        // The keyboard rises by steps, while the sheet opens.
        for (var i = 1; i <= 8; i++) {
          await tester.pump(const Duration(milliseconds: 40));
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard * i / 8);
          tester.view.padding = FakeViewPadding(top: phone.top);
        }
        await tester.pumpAndSettle();
        final sheet = find.byType(BottomSheet);
        final field = find.descendant(
          of: sheet,
          matching: find.byType(TextFormField),
        );
        final double keyboardTop = phone.height - keyboard;
        expect(tester.getRect(field).bottom, lessThanOrEqualTo(keyboardTop));
        await tester.enterText(field, 'prenom.nom@example.test');
        await tester.pumpAndSettle();
        expect(tester.getRect(field).bottom, lessThanOrEqualTo(keyboardTop));
        expect(tester.getRect(field).top, greaterThan(phone.top));
        // The rest of the sheet can still be reached.
        final send = find.descendant(
          of: sheet,
          matching: find.byType(FilledButton),
        );
        await scrollToSee(tester, send);
        expect(tester.takeException(), isNull);
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
      }, variant: iosOnly);
    }
  });

  for (final phone in const [phoneSe1, phoneSe, phone15]) {
    testWidgets('$phone: titles and links before an account keep their words '
        'whole', (tester) async {
      // Tall enough for the pages to build their last links.
      usePhone(tester, Phone(phone.width, 4000, phone.top, phone.bottom));
      for (final language in const ['fr', 'en', 'de', 'es', 'it', 'ro']) {
        final copy = lookupAppLocalizations(Locale(language));
        for (final (asGuest, page, texts)
            in <(bool, Widget Function(WelcomeUiController), List<String>)>[
              (
                false,
                (c) => WelcomePage(controller: c),
                [
                  copy.welcome_title,
                  copy.auth_termsLink,
                  copy.auth_privacyLink,
                ],
              ),
              (
                false,
                (c) => AuthenticationPage(controller: c, loginOnly: true),
                [copy.auth_welcome],
              ),
              (
                true,
                (c) => GuestClaimPage(controller: c),
                [copy.auth_termsLink, copy.auth_privacyLink],
              ),
              (
                false,
                (_) => const Scaffold(body: VpnDisclosureDialog()),
                [copy.vpnDisclosure_title],
              ),
            ]) {
          for (final scale in accessibilityScales) {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            final controller = WelcomeUiController()
              ..locale = Locale(language)
              ..profile = asGuest ? guestUiProfile(canUseVpn: true) : null;
            await tester.pumpWidget(
              welcomeUiTestApp(controller, page(controller)),
            );
            await tester.pump(const Duration(milliseconds: 300));
            for (final text in texts) {
              final label = find.text(text, skipOffstage: false);
              final reason = '$language x$scale "$text"';
              expect(label, findsOneWidget, reason: reason);
              expect(
                _cutWords(tester.renderObject<RenderParagraph>(label)),
                isEmpty,
                reason: reason,
              );
            }
            await tester.pumpWidget(const SizedBox());
            controller.dispose();
          }
        }
      }
    }, variant: iosOnly);
  }

  testWidgets('the title of a guest’s login keeps its words whole', (
    tester,
  ) async {
    usePhone(tester, phoneSe1);
    final h = await InterfaceHarness.guest();
    addTearDown(h.close);
    for (final scale in accessibilityScales) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpWidget(
        interfaceApp(
          h.controller,
          home: () =>
              Scaffold(body: AuthenticationDialog(controller: h.controller)),
        ),
      );
      await tester.pumpAndSettle();
      // The title comes before the button of the same name.
      final title = find.text(french.action_login).first;
      expect(_cutWords(tester.renderObject(title)), isEmpty, reason: 'x$scale');
    }
  }, variant: iosOnly);

  testWidgets('the title of a forgotten password keeps its words whole', (
    tester,
  ) async {
    usePhone(tester, phoneSe1, textScale: accessibilityScales.last);
    final h = await InterfaceHarness.signedOut();
    addTearDown(h.close);
    await tester.pumpWidget(
      interfaceApp(
        h.controller,
        home: () =>
            AuthenticationPage(controller: h.controller, loginOnly: true),
      ),
    );
    await tester.pumpAndSettle();
    final forgotten = find.text(french.action_forgotPassword);
    await scrollToSee(tester, forgotten);
    await tester.tap(forgotten);
    await tester.pumpAndSettle();
    final title = find.text(french.passwordReset_title);
    expect(_cutWords(tester.renderObject(title)), isEmpty);
  }, variant: iosOnly);

  testWidgets('a location is not read as a switch for its star', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    usePhone(tester, phoneMax);
    final h = SessionHarness();
    h.store.activeUser = 'registered-b';
    h.store.accountSessions['registered-b'] = session('token-b');
    final controller = VpnAppController(
      api: h.api,
      sessionStore: h.store,
      preferences: _FavoritePreferences(),
      tunnel: h.tunnel,
    );
    addTearDown(() async {
      controller.dispose();
      await h.close();
    });
    await controller.initialize();
    await tester.pumpWidget(
      interfaceApp(controller, home: () => HomeShell(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(french.nav_locations).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'r');
    await tester.pumpAndSettle();
    expect(find.byType(LocationRow), findsWidgets);
    final read = spoken(tester);
    expect([
      for (final data in read)
        if (data.label.isNotEmpty &&
            data.flagsCollection.isToggled != Tristate.none)
          data.label,
    ], isEmpty);
    // The star says what a press does, so whether it is a favorite.
    final stars = [for (final data in read) data.tooltip];
    expect(
      stars,
      containsAll(<String>[
        french.locations_removeFavorite(paris.displayName),
        french.locations_addFavorite(frankfurt.displayName),
      ]),
    );
    semantics.dispose();
  }, variant: iosOnly);

  testWidgets('a running tunnel explains why no protocol can be chosen', (
    tester,
  ) async {
    usePhone(tester, const Phone(393, 2400, 59, 34));
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await h.showHome(tester);
    await tester.tap(find.text(french.connection_advancedOptions));
    await tester.pumpAndSettle();
    bool selectable() => tester
        .widgetList<ProtocolOptionTile>(find.byType(ProtocolOptionTile))
        .any((tile) => tile.onSelected != null);
    final reason = find.text(french.connection_protocolLocked);
    expect(selectable(), isTrue);
    expect(reason, findsNothing);

    h.tunnel.emit(connectedAt(frankfurt));
    await tester.pumpAndSettle();
    expect(selectable(), isFalse);
    expect(reason, findsOneWidget);
    expect(
      tester.getRect(reason).top,
      greaterThan(tester.getRect(find.text(french.connection_protocol)).top),
    );

    h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
    await tester.pumpAndSettle();
    expect(selectable(), isTrue);
    expect(reason, findsNothing);
  }, variant: iosOnly);

  group('SmartDNS', () {
    test('a network just joined shows its own address', () async {
      SecurityContext.defaultContext.setTrustedCertificatesBytes(
        utf8.encode(syntheticRootPem),
      );
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChainBytes(utf8.encode(syntheticCertificatePem))
          ..usePrivateKeyBytes(utf8.encode(syntheticPrivateKeyPem)),
      );
      // A connection keeps the public address of the network it was opened on.
      var network = _elsewhereIp;
      final callers = <int, String>{};
      server.listen((request) async {
        final caller = callers.putIfAbsent(
          request.connectionInfo!.remotePort,
          () => network,
        );
        await request.drain<void>();
        final body = utf8.encode(
          jsonEncode(<String, Object?>{
            'available': true,
            'eligible': true,
            'dns_servers': <String>['51.15.0.10'],
            'ip': null,
            'ip_registered_at': null,
            'current_ip': caller,
            'current_ip_family': 'ipv4',
            'current_ip_matches': false,
            'changes_left': 3,
            'next_change_at': null,
            'choice': 'default',
            'effective_node': null,
            'fallback': false,
            'default_node': null,
            'nodes': <Object?>[],
            'services': <Object?>[],
            'last_used_at': null,
          }),
        );
        request.response
          ..headers.set('cache-control', 'no-store')
          ..headers.contentType = ContentType.json
          ..contentLength = body.length
          ..add(body);
        await request.response.close();
      });
      final client = ApiClient(
        baseUri: Uri.parse('https://localhost:${server.port}/'),
        transport: IoApiHttpTransport(),
      );
      final h = SessionHarness();
      h.api.onSmartDns = client.smartDns;
      try {
        await HttpOverrides.runWithHttpOverrides(() async {
          await h.controller.initialize();
          await h.controller.signIn(email: 'b@example.test', password: 'x');
          await pumpEventQueue();
          await h.controller.loadSmartDns();
          expect(h.controller.smartDnsCurrentIp, _elsewhereIp);
          network = _homeIp;
          await h.controller.refreshSmartDns();
          expect(h.controller.smartDnsCurrentIp, _homeIp);
        }, _Direct());
      } finally {
        await h.close();
        client.close();
        await server.close(force: true);
      }
    });

    /// A read under way that ends with [release].
    Completer<void> holdReads(SessionApi api) {
      final release = Completer<void>();
      api.onSmartDns = (_) async {
        await release.future;
        return api.smartDnsStatus = api.smartDnsWith();
      };
      return release;
    }

    testWidgets('a removal confirmed during a read follows it', (tester) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      await _openSmartDns(tester, h);
      final remove = _key('smart-dns-remove');
      await scrollToSee(tester, remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();

      // Another app, then back: the state is read again behind the question.
      final release = holdReads(h.api);
      final before = _requests(h.api).length;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_requests(h.api).skip(before), ['GET']);
      await tester.tap(_key('smart-dns-remove-confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(_key('smart-dns-remove-dialog'), findsNothing);
      expect(_key('smart-dns-progress'), findsOneWidget);
      release.complete();
      await tester.pumpAndSettle();
      expect(_requests(h.api).skip(before), ['GET', 'DELETE']);
      expect(h.controller.smartDns?.ip, isNull);
      expect(remove, findsNothing);
    }, variant: iosOnly);

    test('a change that waited is dropped once it has no object', () async {
      // Removed from another device meanwhile: the read already says so.
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      await h.controller.loadSmartDns();
      var release = holdReads(h.api);
      unawaited(h.controller.refreshSmartDns());
      final removal = h.controller.removeSmartDnsIp();
      expect(h.controller.smartDnsBusy, isTrue);
      h.api.smartDnsStatus = h.api.smartDnsWith(keepIp: false);
      release.complete();
      await removal;
      expect(_requests(h.api), ['GET', 'GET']);
      expect(h.controller.smartDns?.ip, isNull);
      expect(h.controller.smartDnsFailure, isNull);
      expect(h.controller.smartDnsBusy, isFalse);

      // The session ended meanwhile: nothing is asked for the next one.
      h.api.onSmartDns = null;
      h.api.smartDnsStatus = h.api.smartDnsWith(ip: _elsewhereIp);
      await h.controller.refreshSmartDns();
      final before = _requests(h.api).length;
      release = holdReads(h.api);
      unawaited(h.controller.refreshSmartDns());
      final late = h.controller.removeSmartDnsIp();
      await h.controller.signOut();
      release.complete();
      await late;
      expect(_requests(h.api).skip(before), ['GET']);
      expect(h.controller.smartDns, isNull);
      expect(h.controller.smartDnsBusy, isFalse);
    });

    testWidgets('no change left: the time of the next one, then the button '
        'comes back by itself', (tester) async {
      usePhone(tester, const Phone(393, 2400, 59, 34));
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      final next = DateTime.now().add(const Duration(minutes: 5));
      h.api.smartDnsStatus = h.api.smartDnsWith(ip: _elsewhereIp);
      h.api.onSmartDns = (_) async => _limitedUntil(next.toUtc());
      await _showSmartDns(tester, h);
      final authorize = _key('smart-dns-authorize');
      final when = _key('smart-dns-next-change');
      expect(tester.widget<FilledButton>(authorize).onPressed, isNull);
      final hour = next.hour.toString().padLeft(2, '0');
      final minute = next.minute.toString().padLeft(2, '0');
      expect(
        tester.widget<Text>(when).data,
        allOf(
          startsWith(french.smartDns_nextChange('').trimRight()),
          endsWith('$hour:$minute'),
        ),
      );
      await tester.pump(const Duration(minutes: 4));
      expect(_requests(h.api), ['GET']);

      // The service gives a change back at that time.
      h.api.onSmartDns = null;
      h.api.smartDnsStatus = h.api.smartDnsWith(changesLeft: 1);
      await tester.pump(const Duration(minutes: 1, seconds: 2));
      await tester.pumpAndSettle();
      expect(_requests(h.api), ['GET', 'GET']);
      expect(tester.widget<FilledButton>(authorize).onPressed, isNotNull);
      expect(when, findsNothing);
      // Nothing more is asked.
      await tester.pump(const Duration(hours: 1));
      expect(_requests(h.api), ['GET', 'GET']);
    }, variant: iosOnly);

    testWidgets('no change left: the time is written in every language', (
      tester,
    ) async {
      usePhone(tester, const Phone(393, 2400, 59, 34));
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      final next = DateTime.now().add(const Duration(hours: 5)).toUtc();
      h.api.onSmartDns = (_) async => _limitedUntil(next);
      for (final language in AppLanguages.all) {
        await tester.pumpWidget(
          interfaceApp(
            h.controller,
            locale: language.locale,
            home: () => SmartDnsPage(controller: h.controller),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: language.name);
        expect(_key('smart-dns-next-change'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    }, variant: iosOnly);

    testWidgets('still none at that time: read every minute, never behind '
        'another app nor after a failed read', (tester) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      // This device's clock is ahead of the service's.
      final next = DateTime.now().toUtc().subtract(const Duration(minutes: 3));
      h.api.onSmartDns = (_) async => _limitedUntil(next);
      await _openSmartDns(tester, h);
      // A moment already past is not announced.
      expect(_key('smart-dns-next-change'), findsNothing);
      var count = _requests(h.api).length;
      await tester.pump(const Duration(minutes: 1, seconds: 1));
      await tester.pumpAndSettle();
      expect(_requests(h.api), hasLength(++count));

      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(hours: 1));
      expect(_requests(h.api), hasLength(count));
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(_requests(h.api), hasLength(++count));
      await tester.pump(const Duration(minutes: 1, seconds: 1));
      await tester.pumpAndSettle();
      expect(_requests(h.api), hasLength(++count));

      h.api.onSmartDns = (_) async => throw const ApiNetworkException();
      await tester.pump(const Duration(minutes: 1, seconds: 1));
      await tester.pumpAndSettle();
      expect(_requests(h.api), hasLength(++count));
      expect(h.controller.smartDnsLoadFailed, isTrue);
      await tester.pump(const Duration(minutes: 30));
      expect(_requests(h.api), hasLength(count));
    }, variant: iosOnly);

    testWidgets('a refusal is announced alone, without the card around it', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      usePhone(tester, phoneSe1);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.smartDnsStatus = h.api.smartDnsWith(keepIp: false);
      await _showSmartDns(tester, h);
      expect(announced(tester), isEmpty);
      h.api.onAuthorizeSmartDnsIp = (_) async => throw const ApiException(
        statusCode: 409,
        errorCode: 'smartdns_ip_not_public',
      );
      final authorize = _key('smart-dns-authorize');
      await scrollToSee(tester, authorize);
      await tester.tap(authorize);
      await tester.pumpAndSettle();
      final reason = tester.widget<Text>(
        find.descendant(
          of: _key('smart-dns-address-failure'),
          matching: find.byType(Text),
        ),
      );
      expect(announced(tester), [reason.data]);
      semantics.dispose();
    }, variant: iosOnly);
  });

  testWidgets('a manual protocol is only refused by a known location', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await h.showHome(tester);
    bool open() => tester
        .widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text(french.connection_connect),
            matching: find.bySubtype<FilledButton>(),
          ),
        )
        .enabled;
    await h.controller.selectProtocolPreference(ProtocolPreference.amneziaWg);
    await tester.pumpAndSettle();
    expect(open(), isFalse);
    // The catalogue could not be read: a tap asks for it again.
    h.controller.selectedLocation = null;
    await h.controller.selectProtocolPreference(ProtocolPreference.amneziaWg);
    await tester.pumpAndSettle();
    expect(open(), isTrue);
  }, variant: iosOnly);
}
