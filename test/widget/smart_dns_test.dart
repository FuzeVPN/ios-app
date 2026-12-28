// SmartDNS on screen: its card under the ad blocker in the account screen,
// then its page, where the address of the home is authorized, replaced and
// removed, with what the service refuses, on a phone and with a TV remote.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/core/smart_dns.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/widgets/remote_focus.dart';
import 'package:fuzevpn_ios/widgets/television_remote.dart';

import '../session/support/session_harness.dart';

const _idle = VpnRuntimeState(phase: VpnRuntimePhase.idle);
const _home = '81.2.69.160';
const _elsewhere = '198.51.100.24';

const _noIp = 'Aucune adresse autorisée pour le moment.';
const _matches = 'Ce réseau est autorisé.';
const _allow = 'Autoriser cette adresse';
const _replace = 'Remplacer par cette adresse';
const _vpnOn =
    'Déconnectez le VPN pour voir et autoriser l’adresse de votre réseau.';
const _loadFailed = 'Ce réglage n’a pas pu être chargé. Réessayez.';
const _unavailable = 'Momentanément indisponible. Votre choix est conservé.';
const _limited =
    'Vous avez atteint la limite de changements d’adresse. Réessayez plus '
    'tard.';

final _card = find.byKey(const ValueKey('smart-dns'));
final _page = find.byKey(const ValueKey('smart-dns-page'));
final _authorize = find.byKey(const ValueKey('smart-dns-authorize'));
final _authorizedIp = find.byKey(const ValueKey('smart-dns-authorized-ip'));
final _currentIp = find.byKey(const ValueKey('smart-dns-current-ip'));
final _remove = find.byKey(const ValueKey('smart-dns-remove'));

Finder _node(String id) => find.byKey(ValueKey('smart-dns-node-$id'));

/// A signed-in account on the home network, VPN off; the server holds
/// [authorized] for it, if anything.
Future<SessionHarness> _account({
  String? authorized,
  VpnRuntimeState tunnel = _idle,
}) async {
  final h = SessionHarness();
  h.store.activeUser = 'registered-b';
  h.store.accountSessions['registered-b'] = session('token-b');
  h.store.deviceIds['registered-b'] = 'device-a';
  h.tunnel.state = tunnel;
  h.api.smartDnsStatus = h.api.smartDnsWith(
    ip: authorized,
    keepIp: authorized != null,
  );
  await h.controller.initialize();
  expect(h.controller.isSignedIn, isTrue, reason: observe(h));
  return h;
}

Widget _app(
  VpnAppController controller, {
  required Widget Function() home,
  DeviceProfile device = DeviceProfile.handheld,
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
    // As the app wraps its pages.
    builder: (BuildContext context, Widget? child) => DeviceProfileScope(
      profile: device,
      child: RemoteFocusHighlight(
        child: device.television ? TelevisionRemote(child: child!) : child!,
      ),
    ),
    home: home(),
  ),
);

Future<void> _showAccount(
  WidgetTester tester,
  SessionHarness h, {
  DeviceProfile device = DeviceProfile.handheld,
}) async {
  addTearDown(h.close);
  await tester.pumpWidget(
    _app(
      h.controller,
      device: device,
      home: () => Scaffold(body: AccountPage(controller: h.controller)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _showPage(
  WidgetTester tester,
  SessionHarness h, {
  Locale locale = const Locale('fr'),
  DeviceProfile device = DeviceProfile.handheld,
}) async {
  addTearDown(h.close);
  await tester.pumpWidget(
    _app(
      h.controller,
      locale: locale,
      device: device,
      home: () => SmartDnsPage(controller: h.controller),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

List<String> _requests(SessionHarness h) =>
    h.api.smartDnsCalls.map(((String, String) call) => call.$1).toList();

/// Whether the control that holds the primary focus is inside [target].
bool _focusIn(Finder target) {
  final BuildContext? focused = FocusManager.instance.primaryFocus?.context;
  return focused != null &&
      find
          .ancestor(
            of: find.byElementPredicate((Element e) => e == focused),
            matching: target,
            matchRoot: true,
          )
          .evaluate()
          .isNotEmpty;
}

/// Presses the remote's down arrow until the focus is inside [target].
Future<void> _arrowDownTo(WidgetTester tester, Finder target) =>
    _arrowTo(tester, target, LogicalKeyboardKey.arrowDown);

/// Presses the remote's up arrow until the focus is inside [target].
Future<void> _arrowUpTo(WidgetTester tester, Finder target) =>
    _arrowTo(tester, target, LogicalKeyboardKey.arrowUp);

Future<void> _arrowTo(
  WidgetTester tester,
  Finder target,
  LogicalKeyboardKey arrow,
) async {
  for (var press = 0; press < 40 && !_focusIn(target); press++) {
    await tester.sendKeyEvent(arrow);
    await tester.pumpAndSettle();
  }
  expect(
    _focusIn(target),
    isTrue,
    reason:
        'the remote never reached $target; focus on '
        '${FocusManager.instance.primaryFocus?.context?.widget}',
  );
}

void main() {
  group('carte du compte', () {
    for (final failed in [false, true]) {
      testWidgets(
        'SmartDNS opening during a node write, refresh fails = $failed',
        (tester) async {
          final h = await _account(authorized: _home);
          addTearDown(h.close);
          await h.controller.loadSmartDns();
          final old = h.api.smartDnsWith(choice: smartDnsLondon.id);
          final write = Completer<SmartDnsStatus>();
          h.api.onChooseSmartDnsNode = (_, _) => write.future;
          final save = h.controller.chooseSmartDnsNode(smartDnsLondon.id);
          h.api.smartDnsCallerIp = _elsewhere;
          final read = Completer<SmartDnsStatus>();
          h.api.onSmartDns = (_) => read.future;
          await tester.pumpWidget(
            _app(
              h.controller,
              home: () => SmartDnsPage(controller: h.controller),
            ),
          );
          await tester.pump();
          expect(_requests(h), ['GET', 'PUT london-01']);
          write.complete(old);
          await save;
          await tester.pump();
          expect(_requests(h), ['GET', 'PUT london-01', 'GET']);
          expect(find.text(_matches), findsNothing);
          expect(_authorize, findsNothing);
          if (failed) {
            read.completeError(const ApiNetworkException());
          } else {
            read.complete(h.api.smartDnsWith(choice: smartDnsLondon.id));
          }
          await tester.pumpAndSettle();
          expect(_requests(h), ['GET', 'PUT london-01', 'GET']);
          expect(find.text(_matches), findsNothing);
          expect(h.controller.smartDns?.ip, _home);
          expect(h.controller.smartDnsCurrentIp, failed ? null : _elsewhere);
          expect(_authorize, failed ? findsNothing : findsOneWidget);
          expect(
            find.text(_loadFailed),
            failed ? findsOneWidget : findsNothing,
          );
        },
      );
    }

    testWidgets('sous le bloqueur de publicité, avec l’état du compte', (
      tester,
    ) async {
      final h = await _account();
      await _showAccount(tester, h);
      await _reveal(tester, _card);
      // Both cards in view.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 200));
      await tester.pumpAndSettle();
      final adBlocker = find.byKey(const ValueKey('ad-blocker'));
      expect(adBlocker, findsOneWidget);
      expect(
        tester.getTopLeft(_card).dy,
        greaterThan(tester.getBottomLeft(adBlocker).dy),
      );
      expect(
        find.descendant(of: _card, matching: find.text('SmartDNS')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Regardez vos services de streaming sur une TV ou une console qui '
          'ne peut pas utiliser de VPN, depuis votre réseau domestique.',
        ),
        findsOneWidget,
      );
      expect(find.text(_noIp), findsOneWidget);
      expect(h.api.smartDnsCalls, <(String, String)>[('GET', 'token-b')]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('montre l’adresse autorisée', (tester) async {
      final h = await _account(authorized: _home);
      await _showAccount(tester, h);
      await _reveal(tester, _card);
      expect(find.text('Adresse autorisée · $_home'), findsOneWidget);
    });

    testWidgets('absente pour un invité, sans rien demander', (tester) async {
      final h = SessionHarness.guest(session('guest-token'), tunnel: _idle);
      h.store.deviceIds['guest-a'] = 'device-a';
      await h.controller.initialize();
      await _showAccount(tester, h);
      await _reveal(tester, find.text('Protection réseau'));
      expect(_card, findsNothing);
      expect(find.text('SmartDNS'), findsNothing);
      expect(h.api.smartDnsCalls, isEmpty);
    });

    testWidgets('retirée quand le service ne la propose pas à la session', (
      tester,
    ) async {
      final h = await _account();
      h.api.onSmartDns = (_) async => throw const ApiException(
        statusCode: 409,
        errorCode: 'account_login_required',
      );
      await _showAccount(tester, h);
      await _reveal(tester, find.text('Protection réseau'));
      expect(_requests(h), <String>['GET']);
      expect(_card, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('signale une lecture échouée, relue depuis la page', (
      tester,
    ) async {
      final h = await _account(authorized: _home);
      h.api.onSmartDns = (_) async => throw const ApiNetworkException();
      await _showAccount(tester, h);
      await _reveal(tester, _card);
      expect(
        find.descendant(of: _card, matching: find.text(_loadFailed)),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('smart-dns-open')));
      await tester.pumpAndSettle();
      expect(_page, findsOneWidget);
      expect(
        find.byKey(const ValueKey('smart-dns-load-failed')),
        findsOneWidget,
      );
      expect(_authorizedIp, findsNothing);

      h.api.onSmartDns = null;
      await tester.tap(find.byKey(const ValueKey('smart-dns-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('smart-dns-load-failed')), findsNothing);
      expect(
        find.descendant(of: _authorizedIp, matching: find.text(_home)),
        findsOneWidget,
      );
      expect(find.text(_matches), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sur une TV, sous le bloqueur, ouverte à la télécommande', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final h = await _account();
      await _showAccount(
        tester,
        h,
        device: const DeviceProfile(television: true),
      );
      // A TV has no VPN settings card: the section starts with the blocker.
      expect(find.text('Protection réseau'), findsNothing);
      final open = find.byKey(const ValueKey('smart-dns-open'));
      await _arrowDownTo(tester, open);
      expect(find.byKey(const ValueKey('remote-focus-ring')), findsOneWidget);
      expect(
        tester.getTopLeft(_card).dy,
        greaterThan(
          tester.getBottomLeft(find.byKey(const ValueKey('ad-blocker'))).dy,
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(_page, findsOneWidget);

      // The remote reaches the address of this network and authorizes it.
      await _arrowDownTo(tester, _authorize);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(_requests(h), containsAllInOrder(<String>['GET', 'PUT ip']));
      expect(h.controller.smartDns?.ip, _home);
      expect(find.text(_matches), findsOneWidget);
      // A TV has nowhere to paste an address.
      expect(find.byTooltip('Copier'), findsNothing);

      // Further down, nothing is skipped: the removal, then each server.
      for (final Finder next in <Finder>[
        _remove,
        _node(SmartDnsStatus.defaultChoice),
        _node(smartDnsLondon.id),
      ]) {
        await _arrowDownTo(tester, next);
      }
      final philadelphia = _node(smartDnsPhiladelphia.id);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(_focusIn(philadelphia), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(h.controller.smartDns?.choice, smartDnsPhiladelphia.id);
      expect(tester.takeException(), isNull);
    });
  });

  group('sur une TV, une page plus longue que l’écran', () {
    testWidgets('la télécommande en montre le bas, puis en ramène le haut', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final h = await _account(authorized: _home);
      // As many servers as the service offers: they outgrow the screen.
      final SmartDnsStatus offer = h.api.smartDnsStatus;
      h.api.smartDnsStatus = SmartDnsStatus(
        available: offer.available,
        eligible: offer.eligible,
        dnsServers: offer.dnsServers,
        ip: offer.ip,
        currentIp: offer.currentIp,
        changesLeft: offer.changesLeft,
        nextChangeAt: offer.nextChangeAt,
        choice: offer.choice,
        effectiveNode: offer.effectiveNode,
        fallback: offer.fallback,
        defaultNode: offer.defaultNode,
        nodes: <SmartDnsNode>[
          ...offer.nodes,
          for (var index = 1; index <= 15; index++)
            SmartDnsNode(
              id: 'node-$index',
              displayName: 'Serveur $index',
              countryCode: 'FR',
            ),
        ],
        services: offer.services,
      );
      await _showPage(tester, h, device: const DeviceProfile(television: true));
      final services = find.byKey(const ValueKey('smart-dns-services'));
      final description = find.byKey(const ValueKey('smart-dns-description'));
      final Rect list = tester.getRect(find.byType(Scrollable).first);

      // Nothing can be pressed after the last server: the remote still
      // stops on what follows it, and the page shows it whole.
      await _arrowDownTo(tester, _node('node-15'));
      expect(find.text('Netflix').hitTestable(), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        _focusIn(find.byKey(const ValueKey('smart-dns-services-stop'))),
        isTrue,
      );
      expect(find.byKey(const ValueKey('remote-focus-ring')), findsOneWidget);
      expect(find.text('Netflix').hitTestable(), findsOneWidget);
      expect(tester.getRect(services).bottom, lessThanOrEqualTo(list.bottom));
      expect(h.controller.smartDns?.choice, SmartDnsStatus.defaultChoice);

      // Back up, nothing is skipped: the addresses to enter, the removal,
      // then the top of the page returns, with the authorized address.
      await _arrowUpTo(
        tester,
        find.byKey(const ValueKey('smart-dns-servers-stop')),
      );
      expect(find.text(offer.dnsServers.first).hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_focusIn(_remove), isTrue);
      expect(find.text(_home).hitTestable(), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_focusIn(description), isTrue);
      expect(tester.getRect(description).top, greaterThanOrEqualTo(list.top));
      expect(find.text(_home).hitTestable(), findsOneWidget);
      expect(find.text(_matches).hitTestable(), findsOneWidget);
      expect(_requests(h), <String>['GET']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sur un téléphone, ces blocs ne prennent pas le focus', (
      tester,
    ) async {
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      for (final String block in <String>[
        'smart-dns-description',
        'smart-dns-servers-stop',
        'smart-dns-services-stop',
      ]) {
        final Finder stop = find.byKey(ValueKey(block));
        await _reveal(tester, stop);
        Widget? inside;
        tester
            .element(stop)
            .visitChildren((Element child) => inside = child.widget);
        expect(inside, isNot(isA<Focus>()), reason: block);
      }
    });
  });

  group('adresse du domicile', () {
    for (final previous in <String?>[null, _elsewhere]) {
      testWidgets('another device changes $previous before redraw', (
        tester,
      ) async {
        final h = await _account(authorized: previous);
        await _showPage(tester, h);
        expect(find.text(previous == null ? _allow : _replace), findsOneWidget);
        const replacement = '81.2.69.162';
        h.api.smartDnsStatus = h.api.smartDnsWith(ip: replacement);
        await h.controller.refreshSmartDns();
        // The frame still offers the old action until it rebuilds.
        await tester.tap(_authorize);
        await tester.pumpAndSettle();
        expect(_requests(h), ['GET', 'GET']);
        expect(h.api.smartDnsStatus.ip, replacement);
        expect(h.api.smartDnsStatus.changesLeft, 3);
        expect(find.text(replacement), findsOneWidget);
      });
    }

    testWidgets('autorise l’adresse affichée', (tester) async {
      final h = await _account();
      await _showPage(tester, h);
      expect(find.text(_noIp), findsOneWidget);
      expect(find.text('Adresse de ce réseau'), findsOneWidget);
      expect(
        find.descendant(of: _currentIp, matching: find.text(_home)),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, _allow), findsOneWidget);
      expect(find.byKey(const ValueKey('smart-dns-home-hint')), findsOneWidget);
      expect(_remove, findsNothing);

      final Completer<void> release = Completer<void>();
      h.api.onAuthorizeSmartDnsIp = (_) async {
        await release.future;
        return h.api.smartDnsStatus = h.api.smartDnsWith(
          ip: _home,
          changesLeft: 2,
        );
      };
      await tester.tap(_authorize);
      await tester.pump();
      await tester.pump();
      // One change at a time.
      expect(find.byKey(const ValueKey('smart-dns-progress')), findsOneWidget);
      expect(tester.widget<FilledButton>(_authorize).onPressed, isNull);
      release.complete();
      await tester.pumpAndSettle();

      expect(_requests(h), <String>['GET', 'GET', 'PUT ip']);
      expect(find.byKey(const ValueKey('smart-dns-progress')), findsNothing);
      expect(
        find.descendant(of: _authorizedIp, matching: find.text(_home)),
        findsOneWidget,
      );
      expect(find.text(_matches), findsOneWidget);
      expect(_authorize, findsNothing);
      expect(_remove, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('remplace l’adresse d’un autre réseau', (tester) async {
      final h = await _account(authorized: _elsewhere);
      await _showPage(tester, h);
      expect(
        find.descendant(of: _authorizedIp, matching: find.text(_elsewhere)),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, _replace), findsOneWidget);
      await tester.tap(_authorize);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: _authorizedIp, matching: find.text(_home)),
        findsOneWidget,
      );
      expect(find.text(_matches), findsOneWidget);
    });

    testWidgets('n’autorise pas une adresse qui a changé depuis', (
      tester,
    ) async {
      final h = await _account();
      await _showPage(tester, h);
      // The phone left the home Wi-Fi after the address was shown.
      h.api.smartDnsCallerIp = _elsewhere;
      await tester.tap(_authorize);
      await tester.pumpAndSettle();
      expect(_requests(h), <String>['GET', 'GET']);
      expect(find.text(_noIp), findsOneWidget);
      expect(
        find.descendant(of: _currentIp, matching: find.text(_elsewhere)),
        findsOneWidget,
      );
      expect(
        find.text('Ce choix n’a pas pu être enregistré. Réessayez.'),
        findsOneWidget,
      );
    });

    testWidgets('retire l’adresse après confirmation', (tester) async {
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      await tester.tap(_remove);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Retirer l’adresse autorisée ? SmartDNS cessera de fonctionner sur '
          'les appareils de votre domicile.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
      await tester.pumpAndSettle();
      expect(_requests(h), <String>['GET']);
      expect(_authorizedIp, findsOneWidget);

      await tester.tap(_remove);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('smart-dns-remove-confirm')));
      await tester.pumpAndSettle();
      expect(_requests(h), <String>['GET', 'DELETE']);
      expect(find.text(_noIp), findsOneWidget);
      expect(find.widgetWithText(FilledButton, _allow), findsOneWidget);
      expect(_remove, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('une nouvelle adresse invalide le retrait déjà ouvert', (
      tester,
    ) async {
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      await tester.tap(_remove);
      await tester.pumpAndSettle();
      final dialog = find.byKey(const ValueKey('smart-dns-remove-dialog'));
      expect(
        find.descendant(of: dialog, matching: find.text(_home)),
        findsOneWidget,
      );
      h.api.smartDnsStatus = h.api.smartDnsWith(ip: _elsewhere);
      await h.controller.refreshSmartDns();
      await tester.pumpAndSettle();
      final confirm = find.byKey(const ValueKey('smart-dns-remove-confirm'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
      await tester.pumpAndSettle();
      expect(_requests(h), ['GET', 'GET']);
      expect(h.controller.smartDns?.ip, _elsewhere);
      await tester.tap(_remove);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: dialog, matching: find.text(_elsewhere)),
        findsOneWidget,
      );
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(h.controller.smartDns?.ip, isNull);
    });

    testWidgets('retrait du service pendant une confirmation', (tester) async {
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      await tester.tap(_remove);
      await tester.pumpAndSettle();
      h.api.onSmartDns = (_) async => throw const ApiException(
        statusCode: 409,
        errorCode: 'account_login_required',
      );
      await h.controller.refreshSmartDns();
      await tester.pumpAndSettle();
      final confirm = find.byKey(const ValueKey('smart-dns-remove-confirm'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
      await tester.pumpAndSettle();
      expect(_requests(h), ['GET', 'GET']);
      expect(h.controller.smartDns, isNull);
      expect(_remove, findsNothing);
      expect(_authorize, findsNothing);
      expect(
        find.byKey(const ValueKey('smart-dns-unavailable')),
        findsOneWidget,
      );
    });

    testWidgets('VPN actif : rien à autoriser, puis relu à son arrêt', (
      tester,
    ) async {
      final h = await _account(tunnel: connectedAt(frankfurt));
      // Through the tunnel, the service sees one of its own servers.
      h.api.smartDnsCallerIp = '203.0.113.9';
      await _showPage(tester, h);
      expect(find.text(_vpnOn), findsOneWidget);
      expect(_currentIp, findsNothing);
      expect(_authorize, findsNothing);
      expect(find.text('203.0.113.9'), findsNothing);

      h.api.smartDnsCallerIp = _home;
      h.tunnel.emit(_idle);
      await tester.pumpAndSettle();
      expect(find.text(_vpnOn), findsNothing);
      expect(
        find.descendant(of: _currentIp, matching: find.text(_home)),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(_authorize).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });

    // On iOS, an error whose stop is not confirmed may keep
    // the tunnel. Its address is not offered, and it is read again once the
    // stop is confirmed.
    testWidgets('arrêt non confirmé sur iOS : rien à autoriser, puis relu', (
      tester,
    ) async {
      final h = await _account(
        tunnel: VpnRuntimeState(
          phase: VpnRuntimePhase.error,
          protocol: VpnProtocol.openVpn,
          messageCode: 'openvpn_stop_timeout',
          locationId: frankfurt.id,
        ),
      );
      expect(h.controller.needsStopConfirmation, isTrue, reason: observe(h));
      h.api.smartDnsCallerIp = '203.0.113.9';
      await _showPage(tester, h);
      expect(find.byKey(const ValueKey('smart-dns-vpn-on')), findsOneWidget);
      expect(_currentIp, findsNothing);
      expect(_authorize, findsNothing);
      expect(find.text('203.0.113.9'), findsNothing);

      h.api.smartDnsCallerIp = _home;
      h.tunnel.emit(_idle);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('smart-dns-vpn-on')), findsNothing);
      expect(
        find.descendant(of: _currentIp, matching: find.text(_home)),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(_authorize).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    const refusals = <(int, String, String)>[
      (409, 'smartdns_ip_is_vpn', _vpnOn),
      (
        409,
        'smartdns_ipv4_required',
        'SmartDNS a besoin d’une adresse IPv4, et ce réseau n’en fournit pas.',
      ),
      (
        409,
        'smartdns_ip_not_public',
        'Ce réseau n’a pas d’adresse publique qui lui soit propre : elle ne '
            'peut pas être autorisée.',
      ),
      (
        409,
        'smartdns_ip_taken',
        'Cette adresse est déjà autorisée par un autre compte.',
      ),
      (409, 'smartdns_ip_unverified', 'Réessayez dans quelques instants.'),
      (429, 'rate_limited', 'Réessayez dans quelques instants.'),
      (429, 'smartdns_ip_change_limited', _limited),
    ];
    for (final (int statusCode, String code, String message) in refusals) {
      testWidgets('refus $code', (tester) async {
        final h = await _account();
        await _showPage(tester, h);
        h.api.onAuthorizeSmartDnsIp = (_) async =>
            throw ApiException(statusCode: statusCode, errorCode: code);
        await tester.tap(_authorize);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('smart-dns-address-failure')),
            matching: find.text(message),
          ),
          findsOneWidget,
        );
        // Said once, and the address is still not authorized.
        expect(find.text(message), findsOneWidget);
        expect(find.text(_noIp), findsOneWidget);
        expect(
          tester.widget<FilledButton>(_authorize).onPressed,
          code == 'smartdns_ip_change_limited' ? isNull : isNotNull,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('limite atteinte : le bouton attend', (tester) async {
      final h = await _account(authorized: _elsewhere);
      h.api.smartDnsStatus = h.api.smartDnsWith(changesLeft: 0);
      await _showPage(tester, h);
      expect(tester.widget<FilledButton>(_authorize).onPressed, isNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-dns-limited')),
          matching: find.text(_limited),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      // Removing the address stays possible.
      expect(tester.widget<OutlinedButton>(_remove).onPressed, isNotNull);
    });

    testWidgets('sans abonnement actif, rien ne se modifie', (tester) async {
      final h = await _account();
      await _showPage(tester, h);
      h.api.onAuthorizeSmartDnsIp = (_) async => throw const ApiException(
        statusCode: 403,
        errorCode: 'subscription_required',
      );
      await tester.tap(_authorize);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-dns-inactive')),
          matching: find.text('Aucun abonnement actif.'),
        ),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(_authorize).onPressed, isNull);
      await _reveal(tester, _node(smartDnsPhiladelphia.id));
      expect(
        tester.widget<ListTile>(_node(smartDnsPhiladelphia.id)).enabled,
        isFalse,
      );
    });

    testWidgets('service arrêté : l’état reste lisible', (tester) async {
      final h = await _account(authorized: _elsewhere);
      h.api.onSmartDns = (_) async => SmartDnsStatus(
        available: false,
        eligible: true,
        dnsServers: const <String>['51.15.0.10'],
        ip: _elsewhere,
        currentIp: _home,
      );
      await _showPage(tester, h);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-dns-inactive')),
          matching: find.text(_unavailable),
        ),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(_authorize).onPressed, isNull);
      await _reveal(tester, find.text('51.15.0.10'));
      // No server on offer, no service named: neither section shows.
      expect(find.byKey(const ValueKey('smart-dns-nodes')), findsNothing);
      expect(find.byKey(const ValueKey('smart-dns-services')), findsNothing);
    });

    testWidgets('adresse que le service ne peut pas établir', (tester) async {
      final h = await _account();
      h.api.smartDnsCallerIp = null;
      await _showPage(tester, h);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-dns-current-unknown')),
          matching: find.text(_unavailable),
        ),
        findsOneWidget,
      );
      expect(_authorize, findsNothing);
    });

    testWidgets('réseau en IPv6 seulement', (tester) async {
      final h = await _account();
      h.api.onSmartDns = (_) async => SmartDnsStatus(
        available: true,
        eligible: true,
        currentIpIsIpv6: true,
      );
      await _showPage(tester, h);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-dns-ipv6')),
          matching: find.textContaining('IPv4'),
        ),
        findsOneWidget,
      );
      expect(_authorize, findsNothing);
    });
  });

  group('adresses DNS, serveur et services', () {
    for (final (available, eligible) in [(true, false), (false, true)]) {
      testWidgets(
        'SmartDNS inactive service, available = $available, eligible = $eligible',
        (tester) async {
          final h = await _account(authorized: _home);
          h.api.onSmartDns = (_) async => SmartDnsStatus(
            available: available,
            eligible: eligible,
            ip: _home,
            currentIp: _home,
            fallback: true,
            nodes: const [smartDnsLondon],
          );
          await _showPage(tester, h);
          expect(_requests(h), ['GET']);
          expect(find.byKey(const ValueKey('smart-dns-inactive')), findsOne);
          await _reveal(tester, _node(smartDnsLondon.id));
          expect(
            tester.widget<ListTile>(_node(smartDnsLondon.id)).enabled,
            isFalse,
          );
          expect(
            find.byKey(const ValueKey('smart-dns-fallback')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('smart-dns-no-relay')),
            findsNothing,
          );
        },
      );
    }

    testWidgets('SmartDNS has no working relay or selectable alternative', (
      tester,
    ) async {
      final h = await _account(authorized: _home);
      h.api.onSmartDns = (_) async => SmartDnsStatus(
        available: true,
        eligible: true,
        ip: _home,
        currentIp: _home,
        dnsServers: const ['51.15.0.10'],
      );
      await _showPage(tester, h);
      await _reveal(tester, find.byKey(const ValueKey('smart-dns-no-relay')));
      expect(find.text('Aucun serveur compatible disponible.'), findsOne);
      expect(find.byKey(const ValueKey('smart-dns-nodes')), findsNothing);
      expect(find.byKey(const ValueKey('smart-dns-inactive')), findsNothing);
    });

    testWidgets('adresses à saisir, copiables sur un téléphone', (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            final arguments = call.arguments as Map<Object?, Object?>;
            copied.add(arguments['text']! as String);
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
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      final second = find.byKey(const ValueKey('smart-dns-copy-51.15.0.11'));
      await _reveal(tester, second);
      expect(
        find.text(
          'Une fois votre adresse autorisée, saisissez ces adresses DNS dans '
          'les réglages réseau de votre TV, console ou routeur.',
        ),
        findsOneWidget,
      );
      expect(find.text('51.15.0.10'), findsOneWidget);
      expect(find.text('51.15.0.11'), findsOneWidget);
      expect(find.byTooltip('Copier 51.15.0.10'), findsOneWidget);
      expect(find.byTooltip('Copier 51.15.0.11'), findsOneWidget);
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(copied, <String>['51.15.0.11']);
      expect(
        find.descendant(of: second, matching: find.byIcon(Icons.check)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('permuter les DNS pendant une copie efface la coche', (
      tester,
    ) async {
      final copy = Completer<void>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') await copy.future;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      final first = find.byKey(const ValueKey('smart-dns-copy-51.15.0.10'));
      final second = find.byKey(const ValueKey('smart-dns-copy-51.15.0.11'));
      await _reveal(tester, first);
      await tester.tap(first);
      await tester.pump();
      h.api.onSmartDns = (_) async => SmartDnsStatus(
        available: true,
        eligible: true,
        ip: _home,
        currentIp: _home,
        dnsServers: const ['51.15.0.11', '51.15.0.10'],
      );
      await h.controller.refreshSmartDns();
      await tester.pumpAndSettle();
      copy.complete();
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(second).dy,
        lessThan(tester.getTopLeft(first).dy),
      );
      expect(
        find.descendant(of: second, matching: find.byIcon(Icons.check)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('choisit un serveur, puis revient au choix automatique', (
      tester,
    ) async {
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      final philadelphia = _node(smartDnsPhiladelphia.id);
      final automatic = _node(SmartDnsStatus.defaultChoice);
      await _reveal(tester, philadelphia);
      expect(find.text('Serveurs'), findsOneWidget);
      expect(
        find.descendant(of: automatic, matching: find.text('Automatique')),
        findsOneWidget,
      );
      // The automatic choice names the server it stands for.
      expect(
        find.descendant(of: automatic, matching: find.text('Londres')),
        findsOneWidget,
      );
      expect(tester.widget<ListTile>(automatic).selected, isTrue);
      expect(tester.widget<ListTile>(philadelphia).selected, isFalse);

      await tester.tap(philadelphia);
      await tester.pumpAndSettle();
      expect(_requests(h).last, 'PUT ${smartDnsPhiladelphia.id}');
      expect(tester.widget<ListTile>(philadelphia).selected, isTrue);
      expect(tester.widget<ListTile>(automatic).selected, isFalse);
      expect(find.byKey(const ValueKey('smart-dns-fallback')), findsNothing);

      await tester.tap(automatic);
      await tester.pumpAndSettle();
      expect(_requests(h).last, 'PUT default');
      expect(tester.widget<ListTile>(automatic).selected, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('serveur retiré de l’offre : le refus se lit sous la liste', (
      tester,
    ) async {
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      final philadelphia = _node(smartDnsPhiladelphia.id);
      await _reveal(tester, philadelphia);
      h.api.onChooseSmartDnsNode = (_, _) async => throw const ApiException(
        statusCode: 409,
        errorCode: 'smartdns_node_unavailable',
      );
      await tester.tap(philadelphia);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-dns-node-failure')),
          matching: find.text(
            'Ce serveur ne propose plus SmartDNS. Choisissez-en un autre.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('smart-dns-address-failure')),
        findsNothing,
      );
      expect(tester.widget<ListTile>(philadelphia).selected, isFalse);
    });

    testWidgets('audit7 SmartDNS empty list keeps the node refusal', (
      tester,
    ) async {
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      final philadelphia = _node(smartDnsPhiladelphia.id);
      await _reveal(tester, philadelphia);
      h.api.onChooseSmartDnsNode = (_, _) async {
        h.api.onSmartDns = (_) async => SmartDnsStatus(
          available: true,
          eligible: true,
          ip: _home,
          currentIp: _home,
        );
        throw const ApiException(
          statusCode: 409,
          errorCode: 'smartdns_node_unavailable',
        );
      };
      await tester.tap(philadelphia);
      await tester.pumpAndSettle();
      expect(philadelphia, findsNothing);
      expect(find.byKey(const ValueKey('smart-dns-node-failure')), findsOne);
    });

    testWidgets('serveur choisi en panne : un autre répond', (tester) async {
      final h = await _account(authorized: _home);
      h.api.onSmartDns = (_) async => SmartDnsStatus(
        available: true,
        eligible: true,
        ip: _home,
        currentIp: _home,
        choice: smartDnsPhiladelphia.id,
        effectiveNode: smartDnsLondon,
        fallback: true,
        defaultNode: smartDnsLondon,
        nodes: const <SmartDnsNode>[smartDnsLondon, smartDnsPhiladelphia],
      );
      await _showPage(tester, h);
      final fallback = find.byKey(const ValueKey('smart-dns-fallback'));
      await _reveal(tester, fallback);
      expect(
        find.descendant(
          of: fallback,
          matching: find.text(
            'Le serveur choisi est indisponible. Un autre répond pour le '
            'moment.',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('services compatibles', (tester) async {
      final h = await _account(authorized: _home);
      await _showPage(tester, h);
      final services = find.byKey(const ValueKey('smart-dns-services'));
      await _reveal(tester, services);
      expect(
        find.descendant(
          of: services,
          matching: find.text('Services compatibles'),
        ),
        findsOneWidget,
      );
      expect(find.text('Netflix'), findsOneWidget);
      expect(find.text('BBC iPlayer'), findsOneWidget);
    });
  });

  group('mise en page', () {
    testWidgets('lisible à 320 dp et 200 %', (tester) async {
      tester.view.physicalSize = const Size(320, 915);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = await _account(authorized: _elsewhere);
      await _showAccount(tester, h);
      await _reveal(tester, _card);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('smart-dns-open')));
      await tester.pumpAndSettle();
      expect(_page, findsOneWidget);
      for (final Finder target in <Finder>[
        _authorize,
        _remove,
        _node(smartDnsPhiladelphia.id),
        find.byKey(const ValueKey('smart-dns-services')),
      ]) {
        await tester.scrollUntilVisible(
          target,
          200,
          scrollable: find
              .descendant(of: _page, matching: find.byType(Scrollable))
              .first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('en arabe, les adresses restent de gauche à droite', (
      tester,
    ) async {
      final h = await _account(authorized: _elsewhere);
      await _showPage(tester, h, locale: const Locale('ar'));
      expect(Directionality.of(tester.element(_page)), TextDirection.rtl);
      for (final String address in <String>[_elsewhere, _home]) {
        expect(
          tester.widget<Text>(find.text(address)).textDirection,
          TextDirection.ltr,
        );
      }
      expect(tester.takeException(), isNull);
    });
  });
}
