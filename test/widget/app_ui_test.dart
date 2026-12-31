import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/dns_filter.dart';
import 'package:fuzevpn_ios/core/excluded_apps.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';
import 'package:fuzevpn_ios/widgets/notice_card.dart';
import 'package:fuzevpn_ios/widgets/vpn_disclosure_dialog.dart';

import '../support/google_sans.dart';

const Location _frankfurt = Location(
  id: 'frankfurt-01',
  city: 'Frankfurt',
  countryCode: 'DE',
  displayName: 'Frankfurt 01',
  supportedProtocols: <VpnProtocol>{VpnProtocol.wireGuard, VpnProtocol.openVpn},
);

const Location _frankfurt02 = Location(
  id: 'frankfurt-02',
  city: 'Frankfurt',
  countryCode: 'DE',
  displayName: 'Frankfurt 02',
  supportedProtocols: <VpnProtocol>{VpnProtocol.wireGuard, VpnProtocol.openVpn},
);

const _hierarchyCatalogue = <Location>[
  _frankfurt,
  _frankfurt02,
  Location(
    id: 'berlin-01',
    city: 'Berlin',
    countryCode: 'DE',
    displayName: 'Berlin 01',
    supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.openVpn},
  ),
  Location(
    id: 'paris-01',
    city: 'Paris',
    countryCode: 'FR',
    displayName: 'Paris 01',
    supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.openVpn},
  ),
  Location(
    id: 'montreal-01',
    city: 'Montréal',
    countryCode: 'CA',
    displayName: 'Montréal 01',
    supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.openVpn},
  ),
];

const UserProfile _profile = UserProfile(
  userId: 'user-test',
  email: 'client@example.test',
  firstName: 'Client',
  lastName: 'Test',
  phone: '+33600000000',
  addressLine1: '1 rue Exemple',
  addressLine2: '',
  postalCode: '75001',
  city: 'Paris',
  countryCode: 'FR',
  emailVerified: true,
);

void main() {
  for (final protocol in VpnProtocol.values) {
    testWidgets(
      'tunnel_status_unknown is neutral and cancellable (${protocol.apiValue})',
      (tester) async {
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        final connected = VpnRuntimeState.fromWire({
          'status': 'connected',
          'protocol': protocol.apiValue,
        });
        final unknown = VpnRuntimeState.fromWire({
          'status': 'connecting',
          'protocol': protocol.apiValue,
          'message_code': 'tunnel_status_unknown',
        });
        h.tunnel.initialState = connected;
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        final l = lookupAppLocalizations(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        expect(find.text(l.status_connected), findsOneWidget);

        Future<void> report(VpnRuntimeState state) async {
          h.tunnel.initialState = state;
          h.tunnel._states.add(state);
          await tester.pump();
          await tester.pump();
        }

        await report(unknown);
        expect(h.controller.isConnected, isFalse);
        expect(h.controller.tunnelState.isReconnecting, isTrue);
        expect(find.text(l.diagnostics_running), findsOneWidget);
        expect(find.text(l.diagnostics_checkResult('unknown')), findsOneWidget);
        expect(find.text(l.status_connected), findsNothing);
        expect(find.text(l.status_connectedDetail), findsNothing);
        expect(find.byIcon(Icons.verified_user), findsNothing);
        expect(find.text(l.status_reconnectingDetail), findsNothing);
        expect(find.text(l.status_unprotectedDetail), findsNothing);
        final cancel = find.widgetWithText(FilledButton, l.action_cancel);
        expect(cancel, findsOneWidget);

        await report(connected);
        expect(find.text(l.status_connected), findsOneWidget);
        expect(find.text(l.diagnostics_running), findsNothing);
        expect(find.text(l.diagnostics_checkResult('unknown')), findsNothing);
        expect(cancel, findsNothing);
        expect(h.tunnel.disconnectCalls, 0);

        await report(unknown);
        await _scrollTo(tester, cancel);
        expect(cancel.hitTestable(), findsOneWidget);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final code in [
    'wireguard_waiting_network',
    'wireguard_recovering',
    // A stealth recovery without usable entries: native code keeps the tunnel.
    'stealth_recovery_stalled',
  ]) {
    testWidgets(
      '$code keeps disconnect accessible and never claims connected',
      (tester) async {
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        h.tunnel.initialState = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        );
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        final interrupted = VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.wireGuard,
          messageCode: code,
        );
        h.tunnel.initialState = interrupted;
        h.tunnel._states.add(interrupted);
        await tester.pump();
        await tester.pump();
        expect(h.controller.tunnelState.isReconnecting, isTrue);
        expect(find.text('Connecté'), findsNothing);
        expect(
          find.text(
            code == 'wireguard_waiting_network'
                ? 'En attente de réseau'
                : 'Reconnexion…',
          ),
          findsOneWidget,
        );
        // Only the stalled recovery says why the tunnel does not come back,
        // in the notice under the connection card.
        if (code == 'stealth_recovery_stalled') {
          expect(
            h.controller.notice?.arguments['code'],
            'stealth_entries_unavailable',
          );
          final Finder reason = find.text('Furtif n’est pas prêt');
          await _scrollTo(tester, reason);
          expect(reason, findsOneWidget);
          expect(
            find.text(
              'Le mode Furtif nécessite un profil WireGuard actif. Réessayez '
              'quand FuzeVPN sera joignable ou choisissez un autre protocole.',
            ),
            findsOneWidget,
          );
          expect(find.text('Connexion indisponible'), findsNothing);
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, 4000),
          );
          await tester.pumpAndSettle();
        } else {
          expect(h.controller.notice, isNull);
        }
        final cancel = find.widgetWithText(FilledButton, 'Annuler');
        await _scrollTo(tester, cancel);
        expect(cancel.hitTestable(), findsOneWidget);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        // The stop takes the stalled recovery's notice away with it.
        expect(h.controller.notice, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
  setUpAll(() async {
    if (!const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    await (FontLoader(
      'Archivo',
    )..addFont(rootBundle.load('assets/fonts/Archivo-Variable.ttf'))).load();
    await loadGoogleSans();
    await (FontLoader('IBM Plex Mono')
          ..addFont(rootBundle.load('assets/fonts/IBMPlexMono-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/IBMPlexMono-SemiBold.ttf')))
        .load();
    await (FontLoader(
      'Noto Sans Arabic',
    )..addFont(rootBundle.load('assets/fonts/NotoSansArabic.ttf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final code in [
    'node_unavailable',
    'server_full',
    'capacity_unavailable',
  ]) {
    testWidgets(
      'APP10 $code offers manual catalogue recovery without connection',
      (tester) async {
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        final message = ApiErrorMessages.fromFailure(
          ApiException(
            statusCode: code == 'server_full' ? 409 : 503,
            errorCode: code,
          ),
        );
        h.controller.notice = AppNotice(
          titleKey: message.titleKey,
          messageKey: message.messageKey,
          arguments: message.arguments,
          diagnosticCode: message.diagnosticCode,
        );
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        final reads = h.api.catalogueReads;
        final location = h.controller.selectedLocation;
        final refresh = find.byKey(
          const ValueKey('connection-error-refresh-locations'),
        );
        await _scrollTo(tester, refresh);
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(h.api.catalogueReads, reads + 1);
        expect(h.controller.selectedLocation?.id, location?.id);
        expect(h.controller.isConnecting, isFalse);
        expect(h.api.enrolledLocation, isNull);
        final choose = find.byKey(
          const ValueKey('connection-error-choose-location'),
        );
        await _scrollTo(tester, choose);
        await tester.tap(choose);
        await tester.pumpAndSettle();
        expect(h.api.enrolledLocation, isNull);
        expect(h.controller.profile?.userId, _profile.userId);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('APP10 expired session does not offer destination recovery', (
    tester,
  ) async {
    final h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    h.controller.notice = const AppNotice(
      titleKey: 'notice.api.title',
      messageKey: 'notice.api.message',
      arguments: {'code': 'unauthorized'},
      diagnosticCode: 'API-HTTP-401 · unauthorized',
    );
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('connection-error-refresh-locations')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('connection-error-choose-location')),
      findsNothing,
    );
  });

  testWidgets('APP10 copy action sends only safe diagnostic reference', (
    tester,
  ) async {
    final h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    h.controller.notice = const AppNotice(
      titleKey: 'notice.api.title',
      messageKey: 'notice.api.message',
      arguments: {'code': 'target_unavailable'},
      diagnosticCode: 'API-HTTP-503 · node_unavailable',
    );
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    final copy = find.byKey(const ValueKey('notice-copy-reference')).first;
    await _scrollTo(tester, copy);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(copied, 'API-HTTP-503 · node_unavailable');
  });

  testWidgets(
    'APP10 recovery controls remain reachable at 320dp and 200 percent',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      h.controller.notice = const AppNotice(
        titleKey: 'notice.api.title',
        messageKey: 'notice.api.message',
        arguments: {'code': 'target_unavailable'},
        diagnosticCode: 'API-HTTP-503 · node_unavailable',
      );
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      final navigationLabel = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Emplacements'),
      );
      final labelContext = tester.element(navigationLabel);
      expect(DefaultTextStyle.of(labelContext).maxLines, 1);
      expect(DefaultTextStyle.of(labelContext).softWrap, isFalse);
      expect(DefaultTextStyle.of(labelContext).overflow, TextOverflow.ellipsis);
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(navigationLabel).label,
        contains('Emplacements'),
      );
      semantics.dispose();
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/images/fuzevpn-emblem.png'),
          tester.element(find.byType(Scaffold).first),
        ),
      );
      await tester.pumpAndSettle();
      final notice = find.byKey(const ValueKey('connection-error-notice'));
      await _scrollTo(tester, notice);
      await Scrollable.ensureVisible(tester.element(notice), alignment: 0);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: notice,
          matching: find.text('Serveur temporairement indisponible'),
        ),
        findsOneWidget,
      );
      if (const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')) {
        await expectLater(
          find.byType(Scaffold).first,
          matchesGoldenFile('goldens/helper-app10-error-top-320-200.png'),
        );
      }
      final choose = find.byKey(
        const ValueKey('connection-error-choose-location'),
      );
      await _scrollTo(tester, choose);
      final refresh = find.byKey(
        const ValueKey('connection-error-refresh-locations'),
      );
      await Scrollable.ensureVisible(tester.element(refresh), alignment: 0);
      await tester.pumpAndSettle();
      expect(choose.hitTestable(), findsOneWidget);
      expect(refresh.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')) {
        await expectLater(
          find.byType(Scaffold).first,
          matchesGoldenFile('goldens/helper-app10-recovery-320-200.png'),
        );
      }
      tester.view.physicalSize = const Size(412, 915);
      tester.platformDispatcher.textScaleFactorTestValue = 1;
      await tester.pumpAndSettle();
      final copy = find.byKey(const ValueKey('notice-copy-reference')).first;
      await _scrollTo(tester, copy);
      if (const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')) {
        await expectLater(
          find.byType(Scaffold).first,
          matchesGoldenFile('goldens/helper-app10-recovery-412-100.png'),
        );
      }
      expect(tester.takeException(), isNull);
    },
    tags: 'golden',
  );

  testWidgets(
    'sign-out dialog keeps every word whole with 200% text at 320 dp',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compte'));
      await tester.pumpAndSettle();
      final signOut = find.byKey(const ValueKey('account-sign-out'));
      await _scrollTo(tester, signOut);
      await tester.tap(signOut);
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      // The AlertDialog itself fills the screen; its card is the first Material.
      final card = tester.getRect(
        find.descendant(of: dialog, matching: find.byType(Material)).first,
      );
      final copy = lookupAppLocalizations(const Locale('fr'));
      for (final text in <String>[
        copy.dialog_signOut,
        copy.dialog_signOutMessage,
        copy.action_cancel,
        copy.action_signOut,
      ]) {
        final label = find.descendant(of: dialog, matching: find.text(text));
        final paragraph = tester.renderObject<RenderParagraph>(label);
        // A paragraph narrower than its widest word cuts that word in two.
        expect(
          paragraph.size.width,
          greaterThanOrEqualTo(
            paragraph.getMinIntrinsicWidth(double.infinity) - 0.01,
          ),
          reason: text,
        );
        final drawn = tester.getRect(label);
        expect(
          drawn.left,
          greaterThanOrEqualTo(card.left - 0.01),
          reason: text,
        );
        expect(drawn.right, lessThanOrEqualTo(card.right + 0.01), reason: text);
      }
      await tester.tap(
        find.descendant(of: dialog, matching: find.text(copy.action_cancel)),
      );
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(h.controller.isSignedIn, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('location refresh failures are visible on the locations page', (
    WidgetTester tester,
  ) async {
    final _UiHarness h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Emplacements'));
    await tester.pumpAndSettle();
    h.api.locationsFailure = const ApiNetworkException();
    await h.controller.refreshLocations();
    await tester.pumpAndSettle();
    final NoticeCard notice = tester.widget<NoticeCard>(
      find.byType(NoticeCard),
    );
    expect(notice.notice, same(h.controller.notice));
    expect(notice.notice, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'hierarchy back is local to Locations and browsing makes no requests',
    (tester) async {
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      final reads = h.api.catalogueReads;
      await tester.tap(find.text('Emplacements'));
      await tester.pumpAndSettle();
      await _openFrankfurtServers(tester);
      await _scrollTo(
        tester,
        find.byKey(const ValueKey('select-location-frankfurt-02')),
      );
      expect(
        find.byKey(const ValueKey('select-location-frankfurt-02')),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _scrollTo(
        tester,
        find.byKey(const ValueKey('browse-city-DE-frankfurt')),
      );
      expect(
        find.byKey(const ValueKey('browse-city-DE-frankfurt')),
        findsOneWidget,
      );
      final route = ModalRoute.of(tester.element(find.byType(Scaffold).first))!;
      expect(route.popDisposition, RoutePopDisposition.doNotPop);
      await tester.tap(find.text('Compte'));
      await tester.pumpAndSettle();
      expect(route.popDisposition, RoutePopDisposition.bubble);
      await tester.tap(find.text('Emplacements'));
      await tester.pumpAndSettle();
      await _scrollTo(
        tester,
        find.byKey(const ValueKey('browse-city-DE-frankfurt')),
      );
      expect(
        find.byKey(const ValueKey('browse-city-DE-frankfurt')),
        findsOneWidget,
      );
      await _scrollTo(
        tester,
        find.byKey(const ValueKey('locations-back')),
        delta: -200,
      );
      await tester.tap(find.byKey(const ValueKey('locations-back')));
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byKey(const ValueKey('browse-country-DE')));
      expect(find.byKey(const ValueKey('browse-country-DE')), findsOneWidget);
      expect(route.popDisposition, RoutePopDisposition.bubble);
      expect(h.api.catalogueReads, reads);
      expect(h.tunnel.lifecycle, isEmpty);
      expect(h.controller.selectedLocation?.id, 'frankfurt-01');
      expect(tester.takeException(), isNull);
    },
  );

  group('bloqueur de publicité', () {
    Future<_UiHarness> openAccount(
      WidgetTester tester, {
      void Function(_UiApi api)? configure,
    }) async {
      final _UiHarness h = _UiHarness();
      addTearDown(h.close);
      configure?.call(h.api);
      h.store.session = _session;
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compte'));
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byKey(const ValueKey('ad-blocker')));
      return h;
    }

    final Finder adSwitch = find.byKey(const ValueKey('ad-blocker-switch'));
    SwitchListTile tile(WidgetTester tester) =>
        tester.widget<SwitchListTile>(adSwitch);

    testWidgets('lit le choix du compte puis l’active', (tester) async {
      final _UiHarness h = await openAccount(tester);
      expect(find.text('Bloqueur de publicité'), findsOneWidget);
      expect(
        find.text(
          'Bloque les publicités et les traceurs connus sur vos connexions '
          'VPN.',
        ),
        findsOneWidget,
      );
      expect(h.api.dnsFilterTokens, <String>[_session.accessToken]);
      expect(tile(tester).value, isFalse);
      expect(tile(tester).onChanged, isNotNull);

      final Completer<void> release = h.api.dnsFilterUpdateRelease =
          Completer<void>();
      await tester.tap(adSwitch);
      await tester.pump();
      expect(h.api.dnsFilterUpdates, <bool>[true]);
      expect(tile(tester).value, isTrue);
      expect(tile(tester).onChanged, isNull);

      release.complete();
      await tester.pumpAndSettle();
      expect(tile(tester).value, isTrue);
      expect(tile(tester).onChanged, isNotNull);
      expect(find.byKey(const ValueKey('ad-blocker-status')), findsNothing);
      expect(h.api.dnsFilterTokens, hasLength(1));
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
    });

    testWidgets('remet le choix du compte si l’enregistrement échoue', (
      tester,
    ) async {
      final _UiHarness h = await openAccount(tester);
      h.api.dnsFilterUpdateFailure = const ApiNetworkException();
      await tester.tap(adSwitch);
      await tester.pumpAndSettle();
      expect(h.api.dnsFilterUpdates, <bool>[true]);
      // Without an answer, the server's choice is read again: it kept false.
      expect(h.api.dnsFilterTokens, hasLength(2));
      expect(tile(tester).value, isFalse);
      expect(
        find.text('Ce choix n’a pas pu être enregistré. Réessayez.'),
        findsOneWidget,
      );
      expect(h.controller.token, _session.accessToken);

      h.api.dnsFilterUpdateFailure = null;
      await tester.tap(adSwitch);
      await tester.pumpAndSettle();
      expect(h.api.dnsFilterUpdates, <bool>[true, true]);
      expect(tile(tester).value, isTrue);
      expect(find.byKey(const ValueKey('ad-blocker-status')), findsNothing);
    });

    testWidgets('garde le choix enregistré quand seule la réponse se perd', (
      tester,
    ) async {
      final _UiHarness h = await openAccount(tester);
      h.api.dnsFilterUpdateLost = true;
      await tester.tap(adSwitch);
      await tester.pumpAndSettle();
      expect(h.api.dnsFilterUpdates, <bool>[true]);
      expect(h.api.dnsFilterTokens, hasLength(2));
      expect(tile(tester).value, isTrue);
      expect(tile(tester).onChanged, isNotNull);
      expect(find.byKey(const ValueKey('ad-blocker-status')), findsNothing);
    });

    testWidgets('relit le choix au retour sur l’écran Compte', (tester) async {
      final _UiHarness h = await openAccount(tester);
      expect(h.api.dnsFilterTokens, hasLength(1));
      expect(tile(tester).value, isFalse);
      // Changed on another device, then turned off for everyone.
      h.api.dnsFilterResult = const DnsFilterSettings(
        adBlocking: true,
        available: false,
      );
      await tester.tap(find.text('Connexion'));
      await tester.pumpAndSettle();
      expect(h.api.dnsFilterTokens, hasLength(1));
      await tester.tap(find.text('Compte'));
      await tester.pumpAndSettle();
      expect(h.api.dnsFilterTokens, hasLength(2));
      expect(tile(tester).value, isTrue);
      expect(
        find.text('Momentanément indisponible. Votre choix est conservé.'),
        findsOneWidget,
      );

      // Back in the foreground on this screen.
      h.api.dnsFilterResult = const DnsFilterSettings(
        adBlocking: false,
        available: true,
      );
      for (final AppLifecycleState state in const <AppLifecycleState>[
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(h.api.dnsFilterTokens, hasLength(3));
      expect(tile(tester).value, isFalse);
      expect(find.byKey(const ValueKey('ad-blocker-status')), findsNothing);
    });

    testWidgets('masque le bloqueur quand le serveur ne le propose pas', (
      tester,
    ) async {
      final _UiHarness h = _UiHarness();
      addTearDown(h.close);
      h.api.dnsFilterFailure = const ApiException(
        statusCode: 404,
        errorCode: 'not_found',
      );
      h.store.session = _session;
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compte'));
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.text('Protection réseau'));
      expect(h.api.dnsFilterTokens, <String>[_session.accessToken]);
      expect(find.byKey(const ValueKey('ad-blocker')), findsNothing);
      expect(find.text('Bloqueur de publicité'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('réessaie une lecture échouée et signale un arrêt général', (
      tester,
    ) async {
      final _UiHarness h = await openAccount(
        tester,
        configure: (api) => api.dnsFilterFailure = const ApiNetworkException(),
      );
      expect(
        find.text('Ce réglage n’a pas pu être chargé. Réessayez.'),
        findsOneWidget,
      );
      expect(tile(tester).value, isFalse);
      expect(tile(tester).onChanged, isNull);

      h.api
        ..dnsFilterFailure = null
        ..dnsFilterResult = const DnsFilterSettings(
          adBlocking: true,
          available: false,
        );
      await tester.tap(find.byKey(const ValueKey('ad-blocker-retry')));
      await tester.pumpAndSettle();
      expect(h.api.dnsFilterTokens, hasLength(2));
      expect(tile(tester).value, isTrue);
      expect(tile(tester).onChanged, isNotNull);
      expect(
        find.text('Momentanément indisponible. Votre choix est conservé.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('ad-blocker-retry')), findsNothing);
    });

    testWidgets('relit le choix pour une nouvelle session', (tester) async {
      final _UiHarness h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      await h.controller.initialize();
      expect(h.controller.adBlockerNeedsLoad, isTrue);
      await h.controller.loadAdBlocker();
      await h.controller.setAdBlocking(true);
      expect(h.controller.adBlocking, isTrue);
      expect(h.controller.adBlockerNeedsLoad, isFalse);

      await h.controller.signOut();
      expect(h.controller.supportsAdBlocker, isFalse);
      expect(h.controller.adBlocking, isNull);

      h.api
        ..loginSession = AuthSession(
          accessToken: 'session-b',
          expiresAt: DateTime.utc(2099),
        )
        ..dnsFilterResult = const DnsFilterSettings(
          adBlocking: false,
          available: true,
        );
      await h.controller.signIn(email: 'b@example.test', password: 'fixture');
      expect(h.controller.token, 'session-b');
      expect(h.controller.adBlockerNeedsLoad, isTrue);
      expect(h.controller.adBlocking, isNull);
      await h.controller.loadAdBlocker();
      expect(h.api.dnsFilterTokens, <String>[
        _session.accessToken,
        'session-b',
      ]);
      expect(h.controller.adBlocking, isFalse);
    });
  });

  testWidgets('account shows a failure only once', (WidgetTester tester) async {
    final _UiHarness h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compte'));
    await tester.pumpAndSettle();
    h.api.locationsFailure = const ApiNetworkException();
    await h.controller.refreshLocations();
    await tester.pumpAndSettle();
    expect(h.controller.notice, isNotNull);
    expect(find.byType(NoticeCard), findsOneWidget);
  });

  testWidgets(
    'connected location change confirms before stop then reconnects to the target',
    (tester) async {
      final h = _UiHarness();
      try {
        h.store.session = _session;
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        h.tunnel.completeConnections = true;
        h.tunnel.initialState = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          locationId: 'frankfurt-01',
        );
        h.controller.tunnelState = h.tunnel.initialState;
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.text('Changer d’emplacement'));
        await tester.tap(find.text('Changer d’emplacement'));
        await tester.pumpAndSettle();
        await _openFrankfurtServers(tester);
        final target = find.byKey(
          const ValueKey('select-location-frankfurt-02'),
        );
        await _scrollTo(tester, target);
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('location-change-dialog')),
          findsOneWidget,
        );
        expect(h.tunnel.lifecycle, isEmpty);
        await tester.tap(find.byKey(const ValueKey('location-change-cancel')));
        await tester.pumpAndSettle();
        expect(h.controller.selectedLocation?.id, 'frankfurt-01');
        expect(h.tunnel.lifecycle, isEmpty);
        await tester.tap(target);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('location-change-confirm')));
        await tester.pumpAndSettle();
        expect(h.tunnel.lifecycle, [
          'disconnect',
          'connect:wireguard:frankfurt-02',
        ]);
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.selectedLocation?.id, 'frankfurt-02');
        expect(h.controller.notice, isNull);
        expect(
          find.byKey(const ValueKey('location-change-dialog')),
          findsNothing,
        );
        expect(find.text('Votre connexion'), findsOneWidget);
        expect(find.text('Changement d’emplacement prêt'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await h.close();
      }
    },
  );

  testWidgets(
    'password reset failure is announced in the modal and can retry',
    (WidgetTester tester) async {
      final _UiHarness h = _UiHarness();
      addTearDown(h.close);
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byKey(const ValueKey('welcome-sign-in')));
      await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
      await tester.pumpAndSettle();
      await _reviewScrollTo(tester, find.text('Mot de passe oublié ?'));
      await tester.tap(find.text('Mot de passe oublié ?'));
      await tester.pumpAndSettle();
      h.api.passwordResetFailure = const ApiException(
        statusCode: 429,
        errorCode: 'rate_limited',
        retryAfterSeconds: 30,
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextFormField),
        ),
        'client@example.test',
      );
      await tester.tap(find.text('Envoyer le lien'));
      await tester.pumpAndSettle();
      final Finder modalNotice = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(NoticeCard),
      );
      expect(modalNotice, findsOneWidget);
      expect(tester.widget<NoticeCard>(modalNotice).notice, isNotNull);
      expect(h.controller.notice, isNull);
      h.api.passwordResetFailure = null;
      await tester.ensureVisible(find.text('Envoyer le lien'));
      await tester.tap(find.text('Envoyer le lien'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(h.controller.notice, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dismissed reset form safely returns a delayed failure to login',
    (WidgetTester tester) async {
      final _UiHarness h = _UiHarness();
      addTearDown(h.close);
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byKey(const ValueKey('welcome-sign-in')));
      await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
      await tester.pumpAndSettle();
      await _reviewScrollTo(tester, find.text('Mot de passe oublié ?'));
      await tester.tap(find.text('Mot de passe oublié ?'));
      await tester.pumpAndSettle();
      h.api.passwordResetRelease = Completer<void>();
      h.api.passwordResetFailure = const ApiNetworkException();
      await tester.enterText(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextFormField),
        ),
        'client@example.test',
      );
      await tester.tap(find.text('Envoyer le lien'));
      await tester.pump();
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pump(const Duration(milliseconds: 400));
      h.api.passwordResetRelease!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(h.controller.notice, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reset form covered by another route when its reply arrives stays usable',
    (WidgetTester tester) async {
      final _UiHarness h = _UiHarness();
      addTearDown(h.close);
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byKey(const ValueKey('welcome-sign-in')));
      await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
      await tester.pumpAndSettle();
      await _reviewScrollTo(tester, find.text('Mot de passe oublié ?'));
      await tester.tap(find.text('Mot de passe oublié ?'));
      await tester.pumpAndSettle();
      h.api.passwordResetRelease = Completer<void>();
      h.api.passwordResetFailure = const ApiNetworkException();
      final Finder field = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(field, 'client@example.test');
      await tester.tap(find.text('Envoyer le lien'));
      await tester.pump();
      expect(tester.widget<TextFormField>(field).enabled, isFalse);
      // The application shows its VPN disclosure above every route.
      final Future<bool> disclosure = showVpnDisclosureDialog(
        tester.element(find.byType(BottomSheet)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      h.api.passwordResetRelease!.complete();
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('vpn-disclosure-decline')));
      await tester.pumpAndSettle();
      expect(await disclosure, isFalse);
      // The reply arrived while the sheet was covered: it is left to the page.
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(h.controller.notice, isNotNull);
      expect(tester.widget<TextFormField>(field).enabled, isTrue);
      h.api.passwordResetRelease = null;
      h.api.passwordResetFailure = null;
      await tester.ensureVisible(find.text('Envoyer le lien'));
      await tester.tap(find.text('Envoyer le lien'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('network protection card explains the Android settings handoff', (
    tester,
  ) async {
    final h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Compte'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Protection réseau'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Protection réseau'), findsOneWidget);
    expect(find.text('Protection système à vérifier'), findsOneWidget);

    final info = find.byKey(const ValueKey('protection-guide-info'));
    await _scrollTo(tester, info);
    await tester.tap(info);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
      find.byKey(const ValueKey('protection-guide-scroll')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('protection-guide-warning')),
      findsOneWidget,
    );
    final openSettings = find.byKey(
      const ValueKey('protection-guide-open-settings'),
    );
    await tester.ensureVisible(openSettings);
    await tester.tap(openSettings);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });

  for (final locale in ['fr', 'en', 'es', 'de']) {
    testWidgets(
      'native confirmed families restore and disappear immediately ($locale)',
      (tester) async {
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        h.tunnel.initialState = VpnRuntimeState.fromWire({
          'phase': 'connected',
          'protocol': 'openvpn',
          'ip_families': ['ipv4', 'ipv6'],
        });
        await h.controller.initialize();
        await h.controller.setLocale(Locale(locale));
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pump();
        await _openConnectionDetails(tester);
        expect(find.text('IPv4 + IPv6'), findsOneWidget);
        h.tunnel._states.add(
          const VpnRuntimeState(
            phase: VpnRuntimePhase.connecting,
            protocol: VpnProtocol.openVpn,
            messageCode: 'openvpn_reconnecting',
            ipFamilies: ['ipv4', 'ipv6'],
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const ValueKey('tunnel-ip-families')), findsNothing);
        h.tunnel._states.add(
          const VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.wireGuard,
            ipFamilies: ['ipv4'],
          ),
        );
        await tester.pump();
        await tester.pump();
        await _openConnectionDetails(tester);
        expect(find.text('IPv4'), findsOneWidget);
        h.tunnel._states.add(
          const VpnRuntimeState(phase: VpnRuntimePhase.idle),
        );
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const ValueKey('tunnel-ip-families')), findsNothing);
      },
    );
  }

  for (final locale in <String, List<String>>{
    'fr': [
      'Profil OpenVPN révoqué',
      'Réessayer l’arrêt',
      'Réessayer le nettoyage',
      'Le profil OpenVPN révoqué a été supprimé. Appuyez sur Se connecter pour en créer un nouveau.',
    ],
    'en': [
      'OpenVPN profile revoked',
      'Retry shutdown',
      'Retry cleanup',
      'The revoked OpenVPN profile has been removed. Tap Connect to create a new one.',
    ],
    'es': [
      'Perfil OpenVPN revocado',
      'Reintentar detención',
      'Reintentar limpieza',
      'Se ha eliminado el perfil OpenVPN revocado. Pulse Conectar para crear uno nuevo.',
    ],
    'de': [
      'OpenVPN-Profil widerrufen',
      'Beenden erneut versuchen',
      'Bereinigung wiederholen',
      'Das widerrufene OpenVPN-Profil wurde entfernt. Tippen Sie auf Verbinden, um ein neues zu erstellen.',
    ],
  }.entries) {
    for (final stopped in [false, true]) {
      testWidgets(
        'restored OpenVPN cleanup retries without logging out (${locale.key}, stopped=$stopped)',
        (tester) async {
          final h = _UiHarness();
          addTearDown(h.close);
          h.store.session = _session;
          h.store._deviceIds['user-test'] = 'device-a';
          h.tunnel.pendingRevocation = OpenVpnRevocationResult(
            accountId: 'user-test',
            deviceId: 'device-a',
            csrSha256: 'a' * 64,
            tunnelStopped: stopped,
            stopError: stopped ? null : 'openvpn_stop_timeout',
            storageError: stopped ? 'openvpn_identity_clear_failed' : null,
          );
          await h.controller.initialize();
          await h.controller.setLocale(Locale(locale.key));
          await tester.pumpWidget(
            FuzeVpnApp(controller: h.controller, autoInitialize: false),
          );
          await tester.pumpAndSettle();
          expect(find.text(locale.value[0]), findsOneWidget);
          expect(find.byType(ProtocolOptionTile), findsNothing);
          expect(find.byType(TextFormField), findsNothing);
          expect(h.controller.isSignedIn, isTrue);
          await tester.tap(
            find.widgetWithText(FilledButton, locale.value[stopped ? 2 : 1]),
          );
          await tester.pumpAndSettle();
          expect(h.tunnel.cleanupCalls, 1);
          expect(h.controller.openVpnRevocation, isNull);
          expect(h.controller.isSignedIn, isTrue);
          await _scrollTo(tester, find.text(locale.value[3]));
          expect(find.text(locale.value[3]), findsOneWidget);
        },
      );
    }
  }

  for (final ownMigration in [false, true]) {
    testWidgets(
      'A3 account switch removes the old migration panel (B migration=$ownMigration)',
      (tester) async {
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        h.store._deviceIds['user-test'] = 'device-a';
        const aMigration = DeviceLocationMigration(
          migrationId: 'migration-a',
          deviceId: 'device-a',
          sourceLocationId: 'frankfurt-01',
          targetLocationId: 'frankfurt-02',
          status: LocationMigrationStatus.blocked,
        );
        h.store.migrations['user-test/device-a'] = aMigration;
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.text('Frankfurt 01 → Frankfurt 02'));
        expect(find.text('Frankfurt 01 → Frankfurt 02'), findsOneWidget);
        await h.controller.signOut();
        await tester.pumpAndSettle();
        h.api.loginSession = AuthSession(
          accessToken: 'session-b',
          expiresAt: DateTime.utc(2099),
        );
        h.api.profileResult = const UserProfile(
          userId: 'user-b',
          email: 'b@example.test',
          firstName: 'Compte',
          lastName: 'B',
          phone: '+33600000000',
          addressLine1: '1 rue Exemple',
          addressLine2: '',
          postalCode: '75001',
          city: 'Paris',
          countryCode: 'FR',
          emailVerified: true,
        );
        h.store._deviceIds['user-b'] = 'device-b';
        if (ownMigration) {
          h.store.migrations['user-b/device-b'] = const DeviceLocationMigration(
            migrationId: 'migration-b',
            deviceId: 'device-b',
            sourceLocationId: 'frankfurt-02',
            targetLocationId: 'frankfurt-01',
            status: LocationMigrationStatus.blocked,
          );
        }
        await h.controller.signIn(email: 'b@example.test', password: 'fixture');
        await tester.pumpAndSettle();
        await _scrollTo(
          tester,
          find.text(
            ownMigration ? 'Frankfurt 02 → Frankfurt 01' : 'Options avancées',
          ),
        );
        expect(find.text('Frankfurt 01 → Frankfurt 02'), findsNothing);
        expect(
          find.text('Changement d’emplacement'),
          ownMigration ? findsOneWidget : findsNothing,
        );
        if (ownMigration) {
          expect(find.text('Frankfurt 02 → Frankfurt 01'), findsOneWidget);
        }
        await tester.scrollUntilVisible(
          find.text('Options avancées'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Options avancées'));
        await tester.pumpAndSettle();
        final protocol = find.widgetWithText(ProtocolOptionTile, 'OpenVPN');
        expect(
          tester.widget<ProtocolOptionTile>(protocol).onSelected,
          ownMigration ? isNull : isNotNull,
        );
        if (!ownMigration) {
          await _scrollTo(tester, protocol);
          await tester.tap(protocol);
          await tester.pump();
          expect(h.controller.selectedProtocol, VpnProtocol.openVpn);
          await tester.tap(find.text('Emplacements'));
          await tester.pumpAndSettle();
          await _openFrankfurtServers(tester);
          await _scrollTo(tester, find.text('Frankfurt 02'));
          await tester.tap(find.text('Frankfurt 02'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('location-change-confirm')),
          );
          await tester.pumpAndSettle();
          expect(h.controller.selectedLocation?.id, 'frankfurt-02');
        }
        expect(h.store.migrations['user-test/device-a'], same(aMigration));
      },
    );
  }

  for (final locale in <String, List<String>>{
    'fr': ['Réessayer l’arrêt', 'Réessayer le nettoyage'],
    'en': ['Retry shutdown', 'Retry cleanup'],
    'es': ['Reintentar detención', 'Reintentar limpieza'],
    'de': ['Beenden erneut versuchen', 'Bereinigung wiederholen'],
  }.entries) {
    for (final stopped in [false, true]) {
      testWidgets(
        'cleanup blocks authentication and retries (${locale.key}, stopped=$stopped)',
        (tester) async {
          final h = _UiHarness();
          addTearDown(h.close);
          h.store.session = _session;
          await h.controller.initialize();
          await h.controller.setLocale(Locale(locale.key));
          h.store.terminationResult = SessionTerminationResult(
            tunnelStopped: stopped,
            sessionCleared: !stopped,
            stopError: stopped ? null : 'openvpn_stop_timeout',
            storageError: stopped ? 'secure_storage_write_failed' : null,
          );
          await tester.pumpWidget(
            FuzeVpnApp(controller: h.controller, autoInitialize: false),
          );
          await h.controller.signOut();
          await tester.pumpAndSettle();
          expect(find.byType(TextFormField), findsNothing);
          final retry = find.widgetWithText(
            FilledButton,
            locale.value[stopped ? 1 : 0],
          );
          expect(retry, findsOneWidget);
          h.store.terminationResult = const SessionTerminationResult.complete();
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(find.byType(WelcomePage), findsOneWidget);
          expect(h.store.clearCalls, 2);
        },
      );
    }
  }

  testWidgets(
    'cleanup takes priority over an open account dialog until confirmed',
    (tester) async {
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      await h.controller.initialize();
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(Scaffold).first),
          builder: (_) =>
              const AlertDialog(content: Text('obsolete account dialog')),
        ),
      );
      await tester.pumpAndSettle();
      h.store.clearRelease = Completer<void>();
      final ending = h.controller.signOut();
      await tester.pump();
      expect(find.text('obsolete account dialog'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
      h.store.clearRelease!.complete();
      await ending;
      await tester.pumpAndSettle();
      expect(find.byType(WelcomePage), findsOneWidget);
    },
  );

  testWidgets(
    'activity restoration keeps failed shutdown above authentication',
    (tester) async {
      final h = _UiHarness();
      addTearDown(h.close);
      h.tunnel.initialState = const VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        sessionTermination: SessionTerminationResult(
          tunnelStopped: false,
          sessionCleared: true,
          stopError: 'wireguard_stop_timeout',
          sessionExpired: true,
        ),
      );
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      expect(find.text('Réessayer l’arrêt'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(h.store.clearCalls, 0);
      await tester.tap(find.text('Réessayer l’arrêt'));
      await tester.pumpAndSettle();
      expect(find.byType(WelcomePage), findsOneWidget);
      expect(find.text('Session expirée'), findsOneWidget);
    },
  );

  // Item [A] checked on 23/11/2026: an account whose address is not confirmed
  // (email_verified false, no VPN until then) is asked to confirm it, with a
  // resend button, after an e-mail sign-in or a restored session.
  testWidgets('an unconfirmed e-mail address offers to resend the e-mail', (
    tester,
  ) async {
    final h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    h.api.profileResult = const UserProfile(
      userId: 'user-test',
      email: 'client@example.test',
      firstName: 'Client',
      lastName: 'Test',
      phone: '+33600000000',
      addressLine1: '1 rue Exemple',
      addressLine2: '',
      postalCode: '75001',
      city: 'Paris',
      countryCode: 'FR',
      emailVerified: false,
      canUseVpn: false,
    );
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    final l = lookupAppLocalizations(const Locale('fr'));
    final resend = find.text(l.verification_resend);
    await _scrollTo(tester, resend);
    expect(find.text(l.verification_message), findsOneWidget);
    expect(resend, findsOneWidget);
  });

  // VM Android 17, 20/11/2026: another app's VPN took the place (or the VPN
  // was stopped in Android's settings). The status says so, not "not confirmed".
  testWidgets('a VPN taken by another app says so under the status', (
    tester,
  ) async {
    final h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    h.tunnel.initialState = const VpnRuntimeState(
      phase: VpnRuntimePhase.error,
      protocol: VpnProtocol.wireGuard,
      messageCode: 'tun_permission_revoked',
    );
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    final l = lookupAppLocalizations(const Locale('fr'));
    expect(find.text(l.status_vpnRevokedDetail), findsOneWidget);
    expect(find.text(l.status_errorDetail), findsNothing);
  });

  // 26/11/2026: an ended tunnel said only "not confirmed". Without
  // Android's blocking, the status says the traffic is not protected and links
  // the protection guide; with it, nothing leaves outside the VPN. Native code
  // published the error once the tunnel was released: no location any more.
  for (final bool? lockdown in <bool?>[null, false, true]) {
    testWidgets('an ended tunnel says whether traffic is protected (lockdown: '
        '$lockdown)', (tester) async {
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      h.tunnel.initialState = VpnRuntimeState.fromWire(<Object?, Object?>{
        'status': 'error',
        'protocol': 'openvpn',
        'message_code': 'openvpn_profile_unavailable',
        'system_protection': <Object?, Object?>{
          'always_on': lockdown,
          'lockdown': lockdown,
        },
      });
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      final l = lookupAppLocalizations(const Locale('fr'));
      final guide = find.byKey(const ValueKey('tunnel-protection-guide'));
      if (lockdown == true) {
        expect(find.text(l.status_errorDetail), findsOneWidget);
        expect(find.text(l.status_unprotectedDetail), findsNothing);
        expect(guide, findsNothing);
        return;
      }
      expect(find.text(l.status_unprotectedDetail), findsOneWidget);
      expect(find.text(l.status_errorDetail), findsNothing);
      await _scrollTo(tester, guide);
      expect(
        find.descendant(of: guide, matching: find.text(l.protection_learnMore)),
        findsOneWidget,
      );
      await tester.tap(guide);
      await tester.pumpAndSettle();
      expect(find.text(l.protection_dialogTitle), findsOneWidget);
      expect(find.text(l.protection_guideBlock), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  // An unconfirmed stop, native or the app's own, may have left the engine
  // running: nothing is claimed.
  for (final String code in <String>[
    'openvpn_stop_timeout',
    'tunnel_stop_timeout',
    'tunnel_stop_failed',
    'flutter_disconnect_unexpected',
  ]) {
    testWidgets('an unconfirmed stop ($code) does not claim unprotected '
        'traffic', (tester) async {
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      h.tunnel.initialState = VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        protocol: VpnProtocol.openVpn,
        messageCode: code,
      );
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      final l = lookupAppLocalizations(const Locale('fr'));
      expect(find.text(l.status_errorDetail), findsOneWidget);
      expect(find.text(l.status_unprotectedDetail), findsNothing);
      expect(
        find.byKey(const ValueKey('tunnel-protection-guide')),
        findsNothing,
      );
    });
  }

  // 26/11/2026 review: native code still names the location of a tunnel it
  // has not released (a connection that failed before stopping it, a
  // retained interface): the error claims nothing about the traffic.
  testWidgets('a native error that keeps its tunnel does not claim '
      'unprotected traffic', (tester) async {
    final h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    h.tunnel.initialState = VpnRuntimeState.fromWire(const <Object?, Object?>{
      'status': 'error',
      'protocol': 'openvpn',
      'message_code': 'openvpn_identity_cleanup_pending',
      'location_id': 'frankfurt-01',
      'location_name': 'Frankfurt 01',
    });
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    final l = lookupAppLocalizations(const Locale('fr'));
    expect(find.text(l.status_errorDetail), findsOneWidget);
    expect(find.text(l.status_unprotectedDetail), findsNothing);
    expect(find.byKey(const ValueKey('tunnel-protection-guide')), findsNothing);
  });

  // 26/11/2026 review: a connection that fails before the running tunnel is
  // stopped (Android's preparation here; a location migration conflict
  // likewise) leaves that tunnel up: the status claims nothing. Without a
  // tunnel, the same failure says the traffic is not protected.
  for (final bool connected in <bool>[true, false]) {
    testWidgets('a failure before the previous tunnel stops says whether '
        'traffic is protected (connected: $connected)', (tester) async {
      final tunnel = _UiProtectedTunnel()
        ..prepareFailure = const NativeVpnException('native_operation_failed');
      final h = _UiHarness(withTunnel: tunnel);
      addTearDown(h.close);
      h.store.session = _session;
      if (connected) {
        tunnel.initialState = VpnRuntimeState.fromWire(const <Object?, Object?>{
          'status': 'connected',
          'protocol': 'wireguard',
          'location_id': 'frankfurt-01',
          'location_name': 'Frankfurt 01',
        });
      }
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await h.controller.connect();
      await tester.pumpAndSettle();
      final l = lookupAppLocalizations(const Locale('fr'));
      // The previous tunnel was never asked to stop.
      expect(tunnel.disconnectCalls, 0);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(
        find.text(l.status_unprotectedDetail),
        connected ? findsNothing : findsOneWidget,
      );
      expect(
        find.text(l.status_errorDetail),
        connected ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const ValueKey('tunnel-protection-guide')),
        connected ? findsNothing : findsOneWidget,
      );
    });
  }

  // Only a confirmed copy of the OpenVPN interface justifies a blocking claim.
  for (final (code, lockdown, held) in <(String, bool?, Object?)>[
    ('openvpn_reconnecting', null, true),
    ('openvpn_reconnecting', null, null),
    ('openvpn_reconnecting', null, 'true'),
    ('openvpn_reconnecting', false, false),
    ('openvpn_reconnecting', true, false),
    ('system_vpn_restoring', null, true),
    ('system_vpn_restoring', true, null),
  ]) {
    testWidgets('$code (lockdown: $lockdown, held: $held, ${held.runtimeType}) '
        'says whether traffic is held back', (tester) async {
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      h.tunnel.initialState =
          VpnRuntimeState.fromWire({
            'status': 'connecting',
            'protocol': 'openvpn',
            'message_code': code,
            if (held != null) 'openvpn_interface_held': held,
          }).copyWith(
            systemProtection: SystemVpnProtection(
              alwaysOn: lockdown,
              lockdown: lockdown,
            ),
          );
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pump();
      await tester.pump();
      final l = lookupAppLocalizations(const Locale('fr'));
      final bool blocked = code == 'openvpn_reconnecting' && held == true;
      final bool unprotected =
          (code == 'system_vpn_restoring' || held == false) && lockdown != true;
      expect(find.text(l.status_reconnecting), findsOneWidget);
      expect(
        find.text(l.status_reconnectingDetail),
        blocked ? findsOneWidget : findsNothing,
      );
      expect(
        find.text(l.status_unprotectedDetail),
        unprotected ? findsOneWidget : findsNothing,
      );
      expect(
        find.text(l.status_connectingDetail),
        !blocked && !unprotected ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const ValueKey('tunnel-protection-guide')),
        unprotected ? findsOneWidget : findsNothing,
      );
      await h.controller.disconnect();
      await tester.pump();
    });
  }

  // Audit of 9/12/2026, B11: a restore waiting for a network (its record says
  // waiting_network) says so, as the notification and the tile do. Unless
  // Android blocks traffic, its detail still says the traffic is not
  // protected and links the protection guide.
  for (final bool? lockdown in <bool?>[null, false, true]) {
    testWidgets('system_vpn_restoring waiting for a network (lockdown: '
        '$lockdown) says so', (tester) async {
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      h.tunnel.initialState = VpnRuntimeState(
        phase: VpnRuntimePhase.connecting,
        protocol: VpnProtocol.openVpn,
        messageCode: 'system_vpn_restoring',
        systemProtection: SystemVpnProtection(
          alwaysOn: lockdown,
          lockdown: lockdown,
          resumeState: SystemProtectionResumeState.waitingNetwork,
        ),
      );
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pump();
      await tester.pump();
      final l = lookupAppLocalizations(const Locale('fr'));
      final bool unprotected = lockdown != true;
      expect(h.controller.tunnelState.isWaitingForNetwork, isTrue);
      expect(find.text(l.status_waitingNetwork), findsOneWidget);
      expect(find.text(l.status_reconnecting), findsNothing);
      expect(
        find.text(l.status_unprotectedDetail),
        unprotected ? findsOneWidget : findsNothing,
      );
      expect(
        find.text(l.status_waitingNetworkDetail),
        unprotected ? findsNothing : findsOneWidget,
      );
      expect(find.text(l.status_connectingDetail), findsNothing);
      expect(
        find.byKey(const ValueKey('tunnel-protection-guide')),
        unprotected ? findsOneWidget : findsNothing,
      );
      await h.controller.disconnect();
      await tester.pump();
    });
  }

  testWidgets('a refusal caused by another VPN opens Android VPN settings', (
    tester,
  ) async {
    final tunnel = _UiProtectedTunnel();
    final h = _UiHarness(withTunnel: tunnel);
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    h.controller.tunnelState = const VpnRuntimeState(
      phase: VpnRuntimePhase.error,
      messageCode: 'vpn_permission_other_vpn',
    );
    h.controller.notice = const AppNotice(
      titleKey: 'notice.controller.title',
      messageKey: 'notice.controller.message',
      arguments: {'code': 'vpn_permission_other_vpn'},
      diagnosticCode: 'APP-LOGIC · vpn_permission_other_vpn',
    );
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    final l = lookupAppLocalizations(const Locale('fr'));
    expect(find.text(l.status_otherVpnDetail), findsOneWidget);
    final open = find.byKey(
      const ValueKey('connection-error-open-vpn-settings'),
    );
    await _scrollTo(tester, open);
    expect(
      find.text(l.notice_controller_title('vpn_permission_other_vpn')),
      findsOneWidget,
    );
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(tunnel.openVpnSettingsCalls, 1);
  });

  testWidgets('a refusal by the user offers no Android VPN settings', (
    tester,
  ) async {
    final h = _UiHarness(withTunnel: _UiProtectedTunnel());
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    h.controller.notice = const AppNotice(
      titleKey: 'notice.controller.title',
      messageKey: 'notice.controller.message',
      arguments: {'code': 'vpn_permission_denied'},
      diagnosticCode: 'APP-LOGIC · vpn_permission_denied',
    );
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('connection-error-open-vpn-settings')),
      findsNothing,
    );
  });

  // Seventh review of D1 and D2 (27/11): two taps on « Se déconnecter » with
  // no frame between them. The second one reaches the button of the frame
  // still on screen while the first stop runs; native code then reads the
  // permanent VPN as unknown (Android 12+: it no longer holds the VPN
  // established once a stop began), or still off (Android 8 to 11). Neither
  // opens Android's settings nor sends a second stop.
  for (final bool? duringStop in <bool?>[null, false]) {
    testWidgets('a second tap on Disconnect within one frame changes nothing '
        '(always-on read during the stop: $duringStop)', (tester) async {
      final tunnel = _UiStoppingTunnel()
        ..duringStop = SystemVpnProtection(
          alwaysOn: duringStop,
          lockdown: false,
        )
        ..initialState = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          systemProtection: _UiStoppingTunnel.connected,
        );
      final h = _UiHarness(withTunnel: tunnel);
      addTearDown(h.close);
      h.store.session = _session;
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      final l = lookupAppLocalizations(const Locale('fr'));
      final button = find.widgetWithText(FilledButton, l.connection_disconnect);
      await _scrollTo(tester, button);
      await tester.pumpAndSettle();
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.connected);

      // Microtasks only between the two taps: no frame is built.
      await tester.tap(button);
      await tester.idle();
      expect(tunnel.disconnectByUserCalls, 1);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      await tester.tap(button);
      await tester.idle();

      expect(tunnel.openVpnSettingsCalls, 0);
      expect(tunnel.disconnectByUserCalls, 1);
      // The next frame shows the stop, its button disabled.
      await tester.pump();
      final stopping = find.widgetWithText(
        FilledButton,
        l.connection_disconnecting,
      );
      expect(tester.widget<FilledButton>(stopping).onPressed, isNull);
      tunnel.release.complete();
      await tester.pumpAndSettle();
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(tunnel.openVpnSettingsCalls, 0);
      expect(tunnel.disconnectByUserCalls, 1);
    });
  }

  // VM campaign of 11/12/2026 (Android 9, its VPN settings disabled, as on
  // Android TV builds that have none): « Se déconnecter » opened nothing and
  // left the tunnel up, under a hint sending the stop to settings that never
  // open. The stop is made in the app, and that hint is no longer shown in
  // this run of the app.
  testWidgets('Disconnect whose Android VPN settings cannot open stops in the '
      'app and drops the settings hint', (tester) async {
    const VpnRuntimeState connected = VpnRuntimeState(
      phase: VpnRuntimePhase.connected,
      protocol: VpnProtocol.wireGuard,
    );
    final tunnel = _UiSettingsMissingTunnel()..initialState = connected;
    final h = _UiHarness(withTunnel: tunnel);
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    final l = lookupAppLocalizations(const Locale('fr'));
    final Finder button = find.widgetWithText(
      FilledButton,
      l.connection_disconnect,
    );
    final Finder hint = find.text(l.connection_androidDisconnectHint);
    await _scrollTo(tester, button);
    expect(hint, findsOneWidget);

    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(tunnel.openVpnSettingsCalls, 1);
    expect(tunnel.disconnectByUserCalls, 1);
    expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
    expect(button, findsNothing);

    // Connected again (from the tile, for instance): the hint is gone, and
    // the next tap stops in the app the same way.
    tunnel.initialState = connected;
    tunnel._states.add(connected);
    await tester.pumpAndSettle();
    await _scrollTo(tester, button);
    expect(button, findsOneWidget);
    expect(hint, findsNothing);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(tunnel.openVpnSettingsCalls, 2);
    expect(tunnel.disconnectByUserCalls, 2);
    expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
  });

  // Split tunneling: the advanced options open the apps kept out of the VPN.
  group('apps outside the VPN', () {
    Future<(_UiHarness, _UiSplitTunnel)> open(
      WidgetTester tester, {
      Set<String> saved = const <String>{},
      VpnRuntimeState? state,
    }) async {
      final tunnel = _UiSplitTunnel()..saved = saved;
      final h = _UiHarness(withTunnel: tunnel);
      addTearDown(h.close);
      h.store.session = _session;
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      if (state != null) h.controller.tunnelState = state;
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      final l = lookupAppLocalizations(const Locale('fr'));
      await _scrollTo(tester, find.text(l.connection_advancedOptions));
      await tester.tap(find.text(l.connection_advancedOptions));
      await tester.pumpAndSettle();
      final entry = find.byKey(const ValueKey('split-tunnel-open'));
      await _scrollTo(tester, entry);
      return (h, tunnel);
    }

    Future<void> openPage(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('split-tunnel-open')));
      await tester.pumpAndSettle();
    }

    testWidgets('a box keeps an app out of the VPN and saves it at once', (
      tester,
    ) async {
      final (h, tunnel) = await open(tester);
      final l = lookupAppLocalizations(const Locale('fr'));
      // No connected tunnel can attest to the current exclusions.
      expect(find.text(l.splitTunnel_allInVpn), findsNothing);
      await openPage(tester);
      expect(find.byKey(const ValueKey('split-tunnel-page')), findsOneWidget);
      expect(find.text(l.splitTunnel_intro), findsOneWidget);
      expect(
        find.byKey(const ValueKey('split-tunnel-lockdown-note')),
        findsOneWidget,
      );
      expect(find.text(l.splitTunnel_lockdownNote), findsOneWidget);
      expect(find.text('Banque'), findsOneWidget);
      expect(find.text('Jeu'), findsOneWidget);
      expect(find.byKey(const ValueKey('split-tunnel-pending')), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('split-tunnel-app-org.example.bank')),
      );
      await tester.pumpAndSettle();
      expect(tunnel.writes, <Set<String>>[
        <String>{'org.example.bank'},
      ]);
      // The search filters by name or package.
      await tester.enterText(
        find.byKey(const ValueKey('split-tunnel-search')),
        'jeu',
      );
      await tester.pumpAndSettle();
      expect(find.text('Banque'), findsNothing);
      expect(find.text('Jeu'), findsOneWidget);
      expect(find.byTooltip('Retour'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('split-tunnel-count')))
            .data,
        '1',
      );
      expect(h.controller.excludedApps, <String>{'org.example.bank'});
    });

    for (final lockdown in [false, true]) {
      testWidgets('removing the last exclusion keeps the actual list in the '
          'summary until reconnection (lockdown: $lockdown)', (tester) async {
        const bank = 'org.example.bank';
        final (h, tunnel) = await open(
          tester,
          saved: const {bank},
          state: VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.wireGuard,
            locationId: _frankfurt.id,
            excludedApps: const [bank],
            systemProtection: SystemVpnProtection(
              alwaysOn: lockdown,
              lockdown: lockdown,
            ),
          ),
        );
        final l = lookupAppLocalizations(const Locale('fr'));
        await openPage(tester);
        expect(
          find.text(l.splitTunnel_lockdownActive),
          lockdown ? findsOneWidget : findsNothing,
        );
        final row = find.byKey(
          const ValueKey('split-tunnel-app-org.example.bank'),
        );
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(tunnel.saved, isEmpty);
        expect(find.text(l.splitTunnel_reconnectMessage), findsOneWidget);
        expect(find.text(l.splitTunnel_lockdownActive), findsNothing);
        expect(
          find.byKey(const ValueKey('split-tunnel-lockdown')),
          lockdown ? findsOneWidget : findsNothing,
        );
        final applied = find.byKey(const ValueKey('split-tunnel-applied'));
        await tester.tap(applied);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: applied, matching: find.text(bank)),
          findsOneWidget,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        final entry = find.byKey(const ValueKey('split-tunnel-open'));
        await _scrollTo(tester, entry);
        expect(h.controller.appliedExcludedApps, [bank]);
        expect(h.controller.excludedAppsAwaitReconnect, isTrue);
        expect(find.text('${l.connection_title} · 1'), findsOneWidget);
        expect(find.text('${l.nav_settings} · 0'), findsOneWidget);
        expect(find.text(l.splitTunnel_reconnectMessage), findsOneWidget);
        expect(find.text(l.splitTunnel_allInVpn), findsNothing);

        tunnel.initialState = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          locationId: 'frankfurt-01',
          excludedApps: [],
        );
        tunnel._states.add(tunnel.initialState);
        await tester.pumpAndSettle();
        expect(find.text(l.splitTunnel_allInVpn), findsOneWidget);
        expect(find.text(l.splitTunnel_reconnectMessage), findsNothing);
        tunnel._states.add(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await tester.pumpAndSettle();
        expect(find.text(l.splitTunnel_allInVpn), findsNothing);
      });
    }

    testWidgets('an unknown active list promises neither inclusion nor '
        'lockdown for checked apps', (tester) async {
      await open(
        tester,
        state: const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          locationId: 'frankfurt-01',
          systemProtection: SystemVpnProtection(alwaysOn: true, lockdown: true),
        ),
      );
      final l = lookupAppLocalizations(const Locale('fr'));
      expect(find.text(l.splitTunnel_allInVpn), findsNothing);
      expect(find.text(l.diagnostics_checkResult('unknown')), findsOneWidget);
      await openPage(tester);
      await tester.tap(
        find.byKey(const ValueKey('split-tunnel-app-org.example.bank')),
      );
      await tester.pumpAndSettle();
      expect(find.text(l.diagnostics_checkResult('unknown')), findsOneWidget);
      expect(find.text(l.splitTunnel_lockdownActive), findsNothing);
      expect(find.text(l.splitTunnel_intro), findsNothing);
      expect(
        find.byKey(const ValueKey('split-tunnel-reconnect')),
        findsNothing,
      );
    });

    for (final (phase, protocol, code) in [
      (
        VpnRuntimePhase.connecting,
        VpnProtocol.wireGuard,
        'wireguard_recovering',
      ),
      (
        VpnRuntimePhase.connecting,
        VpnProtocol.wireGuard,
        'stealth_recovery_stalled',
      ),
      (VpnRuntimePhase.connecting, VpnProtocol.openVpn, 'openvpn_reconnecting'),
      (VpnRuntimePhase.error, VpnProtocol.wireGuard, 'native_operation_failed'),
    ]) {
      testWidgets('$code does not infer a retained tunnel’s exclusions '
          'from the saved checkboxes', (tester) async {
        await open(
          tester,
          saved: const {'org.example.bank'},
          state: VpnRuntimeState(
            phase: phase,
            protocol: protocol,
            messageCode: code,
            openVpnInterfaceHeld: protocol == VpnProtocol.openVpn ? true : null,
            systemProtection: const SystemVpnProtection(
              alwaysOn: true,
              lockdown: true,
            ),
          ),
        );
        final l = lookupAppLocalizations(const Locale('fr'));
        expect(find.text(l.diagnostics_checkResult('unknown')), findsOneWidget);
        expect(find.byKey(const ValueKey('split-tunnel-count')), findsNothing);
        expect(find.text(l.splitTunnel_allInVpn), findsNothing);
        await openPage(tester);
        expect(find.text(l.diagnostics_checkResult('unknown')), findsOneWidget);
        expect(find.text(l.splitTunnel_intro), findsNothing);
        expect(find.text(l.splitTunnel_lockdownActive), findsNothing);
        expect(find.text(l.splitTunnel_lockdownNote), findsNothing);
      });
    }

    testWidgets('a confirmed stop after failure restores future choices '
        'without promising traffic protection', (tester) async {
      await open(
        tester,
        state: const VpnRuntimeState(
          phase: VpnRuntimePhase.error,
          protocol: VpnProtocol.openVpn,
          noTunnelLeft: true,
        ),
      );
      final l = lookupAppLocalizations(const Locale('fr'));
      expect(find.text(l.splitTunnel_allInVpn), findsNothing);
      await openPage(tester);
      expect(find.text(l.diagnostics_checkResult('unknown')), findsNothing);
      expect(find.text(l.splitTunnel_intro), findsOneWidget);
    });

    testWidgets('when the current server is absent the page offers a '
        'catalogue refresh instead of disconnecting', (tester) async {
      final (_, tunnel) = await open(
        tester,
        saved: const {'org.example.bank'},
        state: const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          locationId: 'unlisted-01',
          excludedApps: [],
        ),
      );
      await openPage(tester);
      final button = find.byKey(const ValueKey('split-tunnel-reconnect'));
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      final unavailable = find.byKey(
        const ValueKey('split-tunnel-target-unavailable'),
      );
      expect(unavailable, findsOneWidget);
      expect(
        find.descendant(of: unavailable, matching: find.byType(TextButton)),
        findsOneWidget,
      );
      expect(tunnel.disconnectCalls, 0);
    });

    testWidgets('a failed reconnection leaves the VPN status and its '
        'failure visible on the exclusions page', (tester) async {
      const connected = VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        locationId: 'frankfurt-01',
        excludedApps: [],
        systemProtection: SystemVpnProtection(alwaysOn: false, lockdown: false),
      );
      final (h, tunnel) = await open(tester, state: connected);
      tunnel
        ..initialState = connected
        ..completeConnections = true
        ..prepareFailure = const NativeVpnException('native_operation_failed');
      await openPage(tester);
      await tester.tap(
        find.byKey(const ValueKey('split-tunnel-app-org.example.bank')),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('split-tunnel-reconnect'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tunnel.disconnectCalls, 1);
      expect(h.controller.isConnected, isFalse);
      final notice = h.controller.notice!;
      expect(notice.arguments['code'], 'native_operation_failed');
      final page = find.byKey(const ValueKey('split-tunnel-page'));
      final title = tester
          .element(page)
          .copy(notice.titleKey, arguments: notice.arguments);
      expect(
        find.descendant(of: page, matching: find.text(title)),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('split-tunnel-status')), findsOneWidget);
    });

    testWidgets(
      'a pending exclusion is not reported as blocked before reconnection',
      (tester) async {
        final (h, tunnel) = await open(
          tester,
          saved: <String>{'org.example.bank'},
          state: const VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.wireGuard,
            locationId: 'frankfurt-01',
            excludedApps: <String>[],
            systemProtection: SystemVpnProtection(
              alwaysOn: true,
              lockdown: true,
            ),
          ),
        );
        final l = lookupAppLocalizations(const Locale('fr'));
        await openPage(tester);
        expect(find.text(l.splitTunnel_reconnectMessage), findsOneWidget);
        final reconnect = find.byKey(const ValueKey('split-tunnel-reconnect'));
        expect(tester.widget<FilledButton>(reconnect).onPressed, isNotNull);
        expect(find.text(l.splitTunnel_lockdownActive), findsNothing);
        expect(find.text(l.splitTunnel_lockdownNote), findsNothing);
        expect(find.text(l.splitTunnel_intro), findsNothing);
        expect(tunnel.openVpnSettingsCalls, 0);
        // Only a new native snapshot confirms the app's exclusion.
        tunnel.initialState = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          locationId: 'frankfurt-01',
          excludedApps: ['org.example.bank'],
          systemProtection: SystemVpnProtection(alwaysOn: true, lockdown: true),
        );
        tunnel._states.add(tunnel.initialState);
        await tester.pumpAndSettle();
        expect(find.text(l.splitTunnel_lockdownActive), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('split-tunnel-open-settings')),
        );
        await tester.pumpAndSettle();
        expect(tunnel.openVpnSettingsCalls, 1);
        // The inverse change is pending until the next connection too.
        await tester.tap(
          find.byKey(const ValueKey('split-tunnel-app-org.example.bank')),
        );
        await tester.pumpAndSettle();
        expect(h.controller.excludedApps, isEmpty);
        expect(
          find.byKey(const ValueKey('split-tunnel-pending')),
          findsOneWidget,
        );
        expect(find.text(l.splitTunnel_lockdownActive), findsNothing);
        // Android has acknowledged a stop but may still hold the interface.
        tunnel._states.add(
          const VpnRuntimeState(
            phase: VpnRuntimePhase.disconnecting,
            protocol: VpnProtocol.wireGuard,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(find.text(l.diagnostics_checkResult('unknown')), findsOneWidget);
        expect(find.text(l.splitTunnel_intro), findsNothing);
        expect(find.text(l.splitTunnel_lockdownActive), findsNothing);
        tunnel._states.add(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await tester.pumpAndSettle();
        expect(find.text(l.splitTunnel_intro), findsOneWidget);
      },
    );

    // Third review of D1 and D2 (27/11): FuzeVPN idle while another app is
    // Android's permanent VPN with its lockdown, which Android 12+ tell
    // whichever app it is. The checked apps keep that app's VPN: the page
    // keeps its conditional note, never says they have no internet access.
    testWidgets('another app\'s lockdown while this app is idle keeps the '
        'conditional note', (tester) async {
      final (h, _) = await open(
        tester,
        saved: <String>{'org.example.bank'},
        state: const VpnRuntimeState(
          phase: VpnRuntimePhase.idle,
          systemProtection: SystemVpnProtection(lockdown: true),
        ),
      );
      final l = lookupAppLocalizations(const Locale('fr'));
      await openPage(tester);
      expect(h.controller.excludedApps, <String>{'org.example.bank'});
      expect(find.text(l.splitTunnel_lockdownActive), findsNothing);
      expect(
        find.byKey(const ValueKey('split-tunnel-lockdown-note')),
        findsOneWidget,
      );
    });

    testWidgets('an app uninstalled since leaves the list and its count', (
      tester,
    ) async {
      final (h, tunnel) = await open(
        tester,
        saved: <String>{'org.example.bank', 'org.example.gone'},
      );
      String count() => tester
          .widget<Text>(find.byKey(const ValueKey('split-tunnel-count')))
          .data!;
      expect(count(), '2');
      await openPage(tester);
      expect(find.text('Banque'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('split-tunnel-app-org.example.gone')),
        findsNothing,
      );
      expect(tunnel.saved, <String>{'org.example.bank'});
      expect(h.controller.excludedApps, <String>{'org.example.bank'});
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(count(), '1');
    });

    testWidgets('a tunnel started with an app uninstalled since is not '
        'offered a reconnection once that app is forgotten', (tester) async {
      final (h, tunnel) = await open(
        tester,
        saved: <String>{'org.example.bank', 'org.example.gone'},
        // The native snapshot distinguishes skipped packages.
        state: const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          locationId: 'frankfurt-01',
          excludedApps: <String>['org.example.bank'],
          skippedExclusions: <String>['org.example.gone'],
        ),
      );
      await openPage(tester);
      expect(tunnel.saved, <String>{'org.example.bank'});
      expect(find.byKey(const ValueKey('split-tunnel-pending')), findsNothing);
      // A real change still waits for the next connection.
      await tester.tap(
        find.byKey(const ValueKey('split-tunnel-app-org.example.bank')),
      );
      await tester.pumpAndSettle();
      expect(h.controller.excludedApps, isEmpty);
      expect(
        find.byKey(const ValueKey('split-tunnel-pending')),
        findsOneWidget,
      );
    });

    testWidgets('an unreadable app list offers to try again', (tester) async {
      final (_, tunnel) = await open(tester);
      tunnel.appsFailure = const NativeVpnException('native_operation_failed');
      final l = lookupAppLocalizations(const Locale('fr'));
      await openPage(tester);
      expect(find.text(l.splitTunnel_loadFailed), findsOneWidget);
      tunnel.appsFailure = null;
      await tester.tap(find.byKey(const ValueKey('split-tunnel-retry')));
      await tester.pumpAndSettle();
      expect(find.text(l.splitTunnel_loadFailed), findsNothing);
      expect(find.text('Banque'), findsOneWidget);
    });
  });

  testWidgets(
    'a completed native termination restores the expired-session notice',
    (tester) async {
      final h = _UiHarness();
      addTearDown(h.close);
      h.tunnel.initialState = const VpnRuntimeState(
        phase: VpnRuntimePhase.idle,
        sessionTermination: SessionTerminationResult(
          tunnelStopped: true,
          sessionCleared: true,
          sessionExpired: true,
        ),
      );
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      expect(find.text('Session expirée'), findsOneWidget);
      expect(find.byType(WelcomePage), findsOneWidget);
      expect(h.store.clearCalls, 0);
    },
  );

  testWidgets(
    'a late metrics sample cannot restore the interrupted OpenVPN session',
    (WidgetTester tester) async {
      final _UiHarness harness = _UiHarness();
      addTearDown(harness.close);
      harness.store.session = _session;
      await harness.controller.initialize();
      await tester.pumpWidget(
        FuzeVpnApp(controller: harness.controller, autoInitialize: false),
      );
      harness.tunnel._states.add(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.openVpn,
        ),
      );
      await tester.pump();
      harness.tunnel.pendingState = Completer<VpnRuntimeState>();
      await tester.pump(const Duration(seconds: 1));
      harness.tunnel._states.add(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.openVpn,
          messageCode: 'openvpn_reconnecting',
        ),
      );
      await tester.pump();
      harness.tunnel.pendingState!.complete(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.openVpn,
          receivedBytes: 999999,
        ),
      );
      await tester.pump();
      expect(harness.controller.tunnelState.isReconnecting, isTrue);
      expect(harness.controller.tunnelState.receivedBytes, isNull);
      expect(find.byIcon(Icons.verified_user), findsNothing);
      await harness.controller.disconnect();
      await tester.pump();
    },
  );

  for (final MapEntry<String, String> locale in <String, String>{
    'fr': 'Reconnexion…',
    'en': 'Reconnecting…',
    'es': 'Reconectando…',
    'de': 'Verbindung wird wiederhergestellt…',
  }.entries) {
    testWidgets(
      'OpenVPN recovery removes protection and allows cancellation (${locale.key})',
      (WidgetTester tester) async {
        final _UiHarness harness = _UiHarness();
        addTearDown(harness.close);
        harness.store.session = _session;
        await harness.controller.initialize();
        await harness.controller.setLocale(Locale(locale.key));
        await tester.pumpWidget(
          FuzeVpnApp(controller: harness.controller, autoInitialize: false),
        );
        harness.tunnel._states.add(
          VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.openVpn,
            connectedAt: DateTime.now().subtract(const Duration(minutes: 5)),
            receivedBytes: 1048576,
            sentBytes: 2097152,
          ),
        );
        await tester.pump();
        expect(harness.controller.isConnected, isTrue);
        expect(find.byIcon(Icons.verified_user), findsOneWidget);

        harness.tunnel._states.add(
          const VpnRuntimeState(
            phase: VpnRuntimePhase.connecting,
            protocol: VpnProtocol.openVpn,
            messageCode: 'openvpn_reconnecting',
          ),
        );
        await tester.pump();
        expect(harness.controller.isConnected, isFalse);
        expect(find.byIcon(Icons.verified_user), findsNothing);
        expect(find.text(locale.value), findsOneWidget);
        expect(harness.controller.tunnelState.connectedAt, isNull);
        expect(harness.controller.tunnelState.receivedBytes, isNull);
        expect(harness.controller.tunnelState.sentBytes, isNull);
        final String cancel = <String, String>{
          'fr': 'Annuler',
          'en': 'Cancel',
          'es': 'Cancelar',
          'de': 'Abbrechen',
        }[locale.key]!;
        final Finder cancelButton = find.widgetWithText(FilledButton, cancel);
        expect(tester.widget<FilledButton>(cancelButton).onPressed, isNotNull);
        await tester.ensureVisible(cancelButton);
        await tester.tap(cancelButton);
        await tester.pump();
        expect(harness.tunnel.disconnectCalls, 1);
        expect(harness.controller.tunnelState.phase, VpnRuntimePhase.idle);
      },
    );
  }

  testWidgets('a fresh OpenVPN proof starts new duration and counters', (
    WidgetTester tester,
  ) async {
    final _UiHarness harness = _UiHarness();
    addTearDown(harness.close);
    harness.store.session = _session;
    await harness.controller.initialize();
    await harness.controller.setLocale(const Locale('fr'));
    await tester.pumpWidget(
      FuzeVpnApp(controller: harness.controller, autoInitialize: false),
    );
    harness.tunnel._states.add(
      const VpnRuntimeState(
        phase: VpnRuntimePhase.connecting,
        protocol: VpnProtocol.openVpn,
        messageCode: 'openvpn_reconnecting',
      ),
    );
    await tester.pump();
    final DateTime freshProof = DateTime.now();
    final freshState = VpnRuntimeState(
      phase: VpnRuntimePhase.connected,
      protocol: VpnProtocol.openVpn,
      connectedAt: freshProof,
      receivedBytes: 0,
      sentBytes: 0,
    );
    // The periodic native poll must agree with the new connected event while
    // the user scrolls and opens the details panel.
    harness.tunnel.initialState = freshState;
    harness.tunnel._states.add(freshState);
    await tester.pump();
    expect(harness.controller.isConnected, isTrue);
    expect(find.text('Reconnexion…'), findsNothing);
    expect(harness.controller.tunnelState.connectedAt, freshProof);
    await _openConnectionDetails(tester);
    expect(find.text('00:00:00'), findsOneWidget);
    expect(find.text('0 B'), findsNWidgets(2));
    await harness.controller.disconnect();
    await tester.pump();
  });

  testWidgets(
    'language can be chosen before sign-in on an unsupported system locale',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.localesTestValue = const [Locale('xh')];
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = _UiHarness();
      addTearDown(h.close);
      await h.controller.initialize();
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      expect(
        AppLocalizations.of(
          tester.element(find.byType(Scaffold).first),
        ).localeName,
        'fr',
      );
      await tester.tap(find.byKey(const ValueKey('welcome-language-settings')));
      await tester.pumpAndSettle();
      final choices = tester.widgetList<ListTile>(find.byType(ListTile));
      expect(choices.map((choice) => choice.key), [
        const ValueKey('language-system'),
        ...AppLanguages.sorted.map(
          (language) => ValueKey('language-${language.tag}'),
        ),
      ]);
      final english = find.byKey(const ValueKey('language-en'));
      await tester.ensureVisible(english);
      await tester.pumpAndSettle();
      await tester.tap(english);
      await tester.pumpAndSettle();
      expect(h.preferences.locale, 'en');
      final localizations = AppLocalizations.of(
        tester.element(find.byType(Scaffold).first),
      );
      expect(localizations.localeName, 'en');
      final signIn = find.byKey(const ValueKey('welcome-sign-in'));
      await _scrollTo(tester, signIn);
      expect(signIn.hitTestable(), findsOneWidget);
      await h.controller.signIn(
        email: 'client@example.test',
        password: 'password',
      );
      await tester.pumpAndSettle();
      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.locale, const Locale('en'));
      expect(h.preferences.locale, 'en');
      expect(tester.takeException(), isNull);
    },
  );

  for (final guestProfile in [
    const UserProfile(
      userId: 'guest-ui',
      identityKind: 'guest',
      profileRedacted: true,
      canManageAccount: false,
      canClaimAccount: true,
      canUseVpn: true,
      email: 'hidden@example.invalid',
      firstName: 'Hidden',
    ),
    const UserProfile(
      userId: 'registered-ui',
      identityKind: 'registered',
      profileRedacted: true,
      canManageAccount: false,
      canClaimAccount: false,
      canUseVpn: true,
      email: 'hidden@example.invalid',
      firstName: 'Hidden',
    ),
  ]) {
    testWidgets(
      'settings ${guestProfile.identityKind} conceal identity and deletion while retaining Fuze Premium',
      (tester) async {
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        h.api.profileResult = guestProfile;
        // Settings belong to an already activated guest, not a checkout-only
        // identity that must still see the initial welcome.
        h.store.admittedGuests.add(guestProfile.userId);
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Compte'));
        await tester.pumpAndSettle();
        expect(find.text('hidden@example.invalid'), findsNothing);
        expect(find.text('Hidden'), findsNothing);
        expect(
          find.byKey(const ValueKey('guest-profile-description')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('guest-create-account')),
          guestProfile.isGuest ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('account-sign-out')),
          guestProfile.isGuest ? findsNothing : findsOneWidget,
        );
        await _scrollTo(
          tester,
          find.byKey(const ValueKey('account-subscription')),
        );
        expect(
          find.byKey(const ValueKey('account-subscription')),
          findsOneWidget,
        );
        await _scrollTo(tester, find.byKey(const ValueKey('account-legal')));
        expect(find.byKey(const ValueKey('delete-account')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  if (const bool.fromEnvironment('FUZEVPN_ONBOARDING_PREVIEWS')) {
    for (final dark in [false, true]) {
      testWidgets('export guest settings ${dark ? 'dark' : 'light'} preview', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(411, 915);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        h.api.profileResult = const UserProfile(
          userId: 'guest-preview',
          identityKind: 'guest',
          profileRedacted: true,
          canManageAccount: false,
          canClaimAccount: true,
          canUseVpn: true,
        );
        h.store.admittedGuests.add('guest-preview');
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        await h.controller.setThemeMode(
          dark ? ThemeMode.dark : ThemeMode.light,
        );
        h.controller.billing.subscription = const BillingSubscription(
          status: 'active',
          hasAccess: true,
          provider: 'google_play',
        );
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Compte'));
        await tester.pumpAndSettle();
        h.controller.billing.messageKey = null;
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        await _settleImages(tester);
        expect(
          find.byKey(const ValueKey('guest-create-account')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('delete-account')), findsNothing);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(FuzeVpnApp),
          matchesGoldenFile(
            '../../build/reports/welcome-guest-2026-10-04/previews/guest-settings-${dark ? 'dark' : 'light'}.png',
          ),
        );
      }, tags: 'onboarding-preview');
    }
  }

  testWidgets('delete account exposes the documented public request', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 915);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final opened = <String>[];
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
      call,
    ) async {
      if (call.method == 'launch') {
        opened.add((call.arguments as Map)['url'] as String);
        return false;
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        launcher,
        null,
      ),
    );
    final h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compte').last);
    await tester.pumpAndSettle();
    final deletion = find.byKey(const ValueKey('delete-account'));
    await _scrollTo(tester, deletion);
    expect(find.text('Supprimer mon compte'), findsOneWidget);
    if (const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')) {
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('account_legal.png')),
      );
    }
    await tester.tap(deletion);
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    final warning = find.byKey(const ValueKey('delete-account-warning'));
    expect(warning, findsOneWidget);
    final warningContext = tester.element(warning);
    expect(
      find.text(warningContext.copy('billing.deleteAccountWarning')),
      findsOneWidget,
    );
    final proceed = find.byKey(const ValueKey('delete-account-continue'));
    expect(
      find.text(warningContext.copy('billing.deleteAccountContinue')),
      findsOneWidget,
    );
    await tester.ensureVisible(proceed);
    await tester.tap(proceed);
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    expect(opened, ['https://fuzevpn.com/fr/privacy.html#rights-deletion']);
    expect(find.byKey(const ValueKey('copy-external-link')), findsOneWidget);
    if (const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')) {
      await expectLater(
        find.byType(AlertDialog),
        matchesGoldenFile(_goldenPath('account_legal_link_failure.png')),
      );
    }
    expect(h.controller.isSignedIn, isTrue);
    expect(h.store.session, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel account deletion preserves the Play subscription', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 915);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final opened = <String>[];
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
      call,
    ) async {
      if (call.method == 'launch') {
        opened.add((call.arguments as Map)['url'] as String);
        return true;
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        launcher,
        null,
      ),
    );
    final h = _UiHarness();
    addTearDown(h.close);
    h.store.session = _session;
    await h.controller.initialize();
    await h.controller.setLocale(const Locale('fr'));
    const subscription = BillingSubscription(
      status: 'active',
      hasAccess: true,
      provider: 'google_play',
    );
    h.controller.billing.subscription = subscription;
    final tunnelLifecycle = List<String>.of(h.tunnel.lifecycle);
    final disconnectCalls = h.tunnel.disconnectCalls;
    await tester.pumpWidget(
      FuzeVpnApp(controller: h.controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compte').last);
    await tester.pumpAndSettle();
    final deletion = find.byKey(const ValueKey('delete-account'));
    await _scrollTo(tester, deletion);
    await tester.tap(deletion);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('delete-account-warning')),
      findsOneWidget,
    );
    expect(opened, isEmpty);
    final cancel = find.byKey(const ValueKey('delete-account-cancel'));
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('delete-account-warning')), findsNothing);
    expect(opened, isEmpty);
    expect(h.controller.billing.subscription, same(subscription));
    expect(h.controller.isSignedIn, isTrue);
    expect(h.store.session, same(_session));
    expect(h.tunnel.lifecycle, tunnelLifecycle);
    expect(h.tunnel.disconnectCalls, disconnectCalls);
    expect(tester.takeException(), isNull);
  });

  for (final hasPlaySubscription in [true, false]) {
    testWidgets(
      'account deletion continues after failed Play management with '
      '${hasPlaySubscription ? 'Google Play' : 'unknown'} provider and unavailable billing',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 915);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        const playUrl =
            'https://play.google.com/store/account/subscriptions?sku=premium&package=com.fuzevpn';
        const deletionUrl =
            'https://fuzevpn.com/fr/privacy.html#rights-deletion';
        final opened = <String>[];
        const launcher = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          launcher,
          (call) async {
            if (call.method == 'launch') {
              final arguments = call.arguments as Map;
              final url = arguments['url'] as String;
              opened.add(url);
              expect(arguments['useWebView'], isFalse);
              if (url == playUrl) {
                if (hasPlaySubscription) {
                  throw PlatformException(code: 'unavailable');
                }
                return false;
              }
              return true;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            launcher,
            null,
          ),
        );
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        await h.controller.billing.refreshSubscription();
        expect(h.controller.billing.messageKey, 'billing.comingSoon');
        expect(h.controller.billing.subscription, isNull);
        if (hasPlaySubscription) {
          h.controller.billing.subscription = const BillingSubscription(
            status: 'active',
            hasAccess: true,
            provider: 'google_play',
          );
        }
        final subscription = h.controller.billing.subscription;
        final tunnelLifecycle = List<String>.of(h.tunnel.lifecycle);
        final disconnectCalls = h.tunnel.disconnectCalls;
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Compte').last);
        await tester.pumpAndSettle();
        final deletion = find.byKey(const ValueKey('delete-account'));
        await _scrollTo(tester, deletion);
        await tester.tap(deletion);
        await tester.pumpAndSettle();
        final warning = find.byKey(const ValueKey('delete-account-warning'));
        expect(warning, findsOneWidget);
        expect(opened, isEmpty);
        final manage = find.byKey(const ValueKey('delete-account-manage-play'));
        await tester.ensureVisible(manage);
        await tester.tap(manage);
        await tester.pumpAndSettle();
        expect(opened, [playUrl]);
        expect(warning, findsOneWidget);
        expect(
          find.byKey(const ValueKey('copy-external-link')),
          findsOneWidget,
        );
        final closeLabel = AppLocalizations.of(
          tester.element(find.byKey(const ValueKey('copy-external-link'))),
        ).action_close;
        await tester.tap(find.widgetWithText(TextButton, closeLabel));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('copy-external-link')), findsNothing);
        expect(warning, findsOneWidget);
        final proceed = find.byKey(const ValueKey('delete-account-continue'));
        await tester.ensureVisible(proceed);
        await tester.tap(proceed);
        await tester.pumpAndSettle();
        expect(opened, [playUrl, deletionUrl]);
        expect(warning, findsNothing);
        expect(h.controller.billing.subscription, same(subscription));
        expect(h.controller.billing.messageKey, 'billing.comingSoon');
        expect(h.controller.isSignedIn, isTrue);
        expect(h.store.session, same(_session));
        expect(h.tunnel.lifecycle, tunnelLifecycle);
        expect(h.tunnel.disconnectCalls, disconnectCalls);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final language in AppLanguages.all) {
    testWidgets(
      'account deletion warning fits ${language.tag} at 320dp and 200% text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final opened = <String>[];
        const launcher = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          launcher,
          (call) async {
            if (call.method == 'launch') {
              opened.add((call.arguments as Map)['url'] as String);
              return true;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            launcher,
            null,
          ),
        );
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        h.preferences.locale = language.tag;
        await h.controller.initialize();
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        final copy = AppLocalizations.of(
          tester.element(find.byType(Scaffold).first),
        );
        await _selectReviewDestination(tester, copy.nav_account);
        final deletion = find.byKey(const ValueKey('delete-account'));
        await _scrollTo(tester, deletion);
        // With long labels the row can be taller than the visible area, its
        // centre under the navigation bar: tap its title, as a user would.
        final deletionTitle = find
            .descendant(of: deletion, matching: find.byType(Text))
            .first;
        await tester.ensureVisible(deletion);
        await tester.pumpAndSettle();
        await tester.tap(deletionTitle);
        await tester.pumpAndSettle();
        final warning = find.byKey(const ValueKey('delete-account-warning'));
        expect(warning, findsOneWidget);
        final context = tester.element(warning);
        expect(Localizations.localeOf(context), language.locale);
        expect(MediaQuery.sizeOf(context).width, 320);
        expect(MediaQuery.textScalerOf(context).scale(16), 32);
        expect(
          find.text(context.copy('billing.deleteAccountWarning')),
          findsOneWidget,
        );
        expect(opened, isEmpty);
        final proceed = find.byKey(const ValueKey('delete-account-continue'));
        await tester.ensureVisible(proceed);
        await tester.pumpAndSettle();
        expect(proceed.hitTestable(), findsOneWidget);
        expect(tester.widget<FilledButton>(proceed).onPressed, isNotNull);
        final cancel = find.byKey(const ValueKey('delete-account-cancel'));
        await tester.ensureVisible(cancel);
        await tester.pumpAndSettle();
        expect(cancel.hitTestable(), findsOneWidget);
        expect(tester.widget<TextButton>(cancel).onPressed, isNotNull);
        expect(tester.takeException(), isNull);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(warning, findsNothing);
        expect(opened, isEmpty);
        await tester.ensureVisible(deletionTitle);
        await tester.pumpAndSettle();
        await tester.tap(deletionTitle);
        await tester.pumpAndSettle();
        await tester.ensureVisible(proceed);
        await tester.pumpAndSettle();
        expect(proceed.hitTestable(), findsOneWidget);
        await tester.tap(proceed);
        await tester.pumpAndSettle();
        final publicLanguage =
            const {
              'fr',
              'en',
              'es',
              'de',
            }.contains(language.locale.languageCode)
            ? language.locale.languageCode
            : 'en';
        expect(opened, [
          'https://fuzevpn.com/$publicLanguage/privacy.html#rights-deletion',
        ]);
        expect(warning, findsNothing);
        expect(h.controller.isSignedIn, isTrue);
        expect(h.store.session, same(_session));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'account deletion warning stays within 560dp on a wide display at 200% text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1920, 1080);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      h.preferences.locale = 'fr';
      await h.controller.initialize();
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      final copy = AppLocalizations.of(
        tester.element(find.byType(Scaffold).first),
      );
      await _selectReviewDestination(tester, copy.nav_account);
      final deletion = find.byKey(const ValueKey('delete-account'));
      await _scrollTo(tester, deletion);
      await tester.tap(deletion);
      await tester.pumpAndSettle();
      final warning = find.byKey(const ValueKey('delete-account-warning'));
      expect(warning, findsOneWidget);
      final context = tester.element(warning);
      expect(MediaQuery.sizeOf(context), const Size(1920, 1080));
      expect(MediaQuery.textScalerOf(context).scale(16), 32);
      expect(
        find.text(context.copy('billing.deleteAccountWarning')),
        findsOneWidget,
      );
      final panel = find.descendant(
        of: warning,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      );
      expect(panel, findsOneWidget);
      expect(tester.getSize(panel).width, lessThanOrEqualTo(560));
      for (final key in [
        'delete-account-manage-play',
        'delete-account-continue',
        'delete-account-cancel',
      ]) {
        final button = find.byKey(ValueKey(key));
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        expect(button.hitTestable(), findsOneWidget, reason: key);
        expect(
          tester.widget<ButtonStyleButton>(button).onPressed,
          isNotNull,
          reason: key,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('delete-account-cancel')));
      await tester.pumpAndSettle();
      expect(warning, findsNothing);
      expect(h.controller.isSignedIn, isTrue);
      expect(h.store.session, same(_session));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'bundled font and native licenses are included in the consultable registry',
    (tester) async {
      final h = _UiHarness();
      addTearDown(h.close);
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      final entries = await tester.runAsync(
        () => LicenseRegistry.licenses.toList(),
      );
      final packages = entries!.expand((entry) => entry.packages).toSet();
      expect(
        packages,
        containsAll(<String>[
          'Archivo',
          'IBM Plex Mono',
          'Noto Sans Arabic',
          'OpenVPN 3 Core',
          'OpenSSL',
          'WireGuard Android tunnel library',
          'wireguard-go',
          'github.com/amnezia-vpn/amneziawg-android',
          'github.com/amnezia-vpn/amneziawg-go/v3',
          'Asio',
          'fmt',
          'LZ4',
          'Go runtime',
          'golang.org/x/crypto',
          'golang.org/x/net',
          'golang.org/x/sys',
          // Go modules linked into libwg-go with the Stealth engine.
          'github.com/xtls/xray-core',
          'github.com/xtls/reality',
          'github.com/refraction-networking/utls',
          'github.com/apernet/quic-go',
          'github.com/quic-go/qpack',
          'github.com/google/uuid',
          'github.com/gorilla/websocket',
          'github.com/juju/ratelimit',
          'github.com/klauspost/compress',
          'github.com/klauspost/cpuid/v2',
          'github.com/miekg/dns',
          'github.com/molecule-man/go-brrr',
          'github.com/pires/go-proxyproto',
          'github.com/yuin/gopher-lua',
          'layeh.com/gopher-luar',
          'go4.org/netipx',
          'golang.org/x/crypto/x509roots/fallback',
          'golang.org/x/exp',
          'golang.org/x/sync',
          'golang.org/x/text',
          'google.golang.org/grpc',
          'google.golang.org/protobuf',
          'lukechampine.com/blake3',
        ]),
      );
      // wireguard-tools is not shipped: its licence is no longer listed.
      expect(packages, isNot(contains('wireguard-tools')));
      String text(String name) => entries
          .singleWhere((entry) => entry.packages.contains(name))
          .paragraphs
          .map((paragraph) => paragraph.text)
          .join('\n');
      for (final name in <String>[
        'OpenSSL',
        'wireguard-go',
        'Noto Sans Arabic',
        'github.com/xtls/xray-core',
        'github.com/juju/ratelimit',
        'google.golang.org/grpc',
      ]) {
        expect(text(name).length, greaterThan(500));
      }
      final android = text('github.com/amnezia-vpn/amneziawg-android');
      expect(android, contains('Apache License'));
      expect(android, contains('Jason A. Donenfeld'));
      final go = text('github.com/amnezia-vpn/amneziawg-go/v3');
      expect(go, contains('Copyright (C) 2017-2025 WireGuard LLC.'));
      expect(go, contains('Permission is hereby granted'));
      // MPL-2.0: both modified Xray-core files and where their sources are published.
      expect(text('github.com/xtls/xray-core'), contains('worker.go'));
      expect(text('github.com/xtls/xray-core'), contains('dialer.go'));
      expect(
        text('github.com/xtls/xray-core'),
        contains('https://github.com/FuzeVPN/android-app'),
      );
      expect(
        text('github.com/xtls/xray-core'),
        contains('Mozilla Public License Version 2.0'),
      );
      // LGPL-3.0 with its linking exception, accompanied by the GNU GPL text.
      expect(text('github.com/juju/ratelimit'), contains('special exception'));
      expect(
        text('github.com/juju/ratelimit'),
        contains('GNU GENERAL PUBLIC LICENSE'),
      );
      // Apache-2.0 NOTICE of gRPC.
      expect(
        text('google.golang.org/grpc'),
        contains('Copyright 2014 gRPC authors.'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  group('parcours widgets Android en français', () {
    testWidgets('affiche la connexion puis le formulaire d’inscription', (
      WidgetTester tester,
    ) async {
      final _UiHarness harness = _UiHarness();
      addTearDown(harness.close);
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('fr'));

      await tester.pumpWidget(_legacyAuthentication(harness.controller));

      expect(find.text('FuzeVPN'), findsOneWidget);
      expect(find.text('Connexion'), findsOneWidget);
      expect(find.text('Inscription'), findsOneWidget);
      expect(find.text('Adresse e-mail'), findsOneWidget);
      expect(find.text('Se connecter'), findsOneWidget);

      await tester.tap(find.text('Inscription'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Créez votre compte en trois étapes.'), findsOneWidget);
      expect(find.text('Compte'), findsOneWidget);
      expect(find.text('Étape 1 sur 3'), findsOneWidget);
      expect(find.text('Continuer'), findsOneWidget);
      expect(find.text('conditions d’utilisation'), findsNothing);
    });

    testWidgets(
      'la connexion simulée mène à l’accueil et permet de choisir OpenVPN',
      (WidgetTester tester) async {
        final _UiHarness harness = _UiHarness();
        addTearDown(harness.close);
        await harness.controller.initialize();
        await harness.controller.setLocale(const Locale('fr'));

        await tester.pumpWidget(
          FuzeVpnApp(controller: harness.controller, autoInitialize: false),
        );
        await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextFormField).at(0),
          'client@example.test',
        );
        await tester.enterText(
          find.byType(TextFormField).at(1),
          'mot-de-passe',
        );
        final submit = find.byKey(const ValueKey('auth-login-submit'));
        await _scrollTo(tester, submit);
        expect(submit.hitTestable(), findsOneWidget);
        await tester.tap(submit);
        await tester.pumpAndSettle();

        expect(harness.api.loginEmails, <String>['client@example.test']);
        expect(find.text('Votre connexion'), findsOneWidget);
        expect(find.text('Déconnecté'), findsOneWidget);
        expect(find.text('Frankfurt'), findsOneWidget);
        expect(find.text('Allemagne'), findsOneWidget);

        await _scrollTo(tester, find.text('Options avancées'));
        await tester.tap(find.text('Options avancées'));
        await tester.pumpAndSettle();

        expect(find.text('WireGuard'), findsOneWidget);
        expect(find.text('OpenVPN'), findsOneWidget);

        await _scrollTo(tester, find.text('OpenVPN'));
        await tester.tap(find.text('OpenVPN'));
        await tester.pump();

        expect(harness.controller.selectedProtocol, VpnProtocol.openVpn);

        await tester.tap(find.text('Emplacements'));
        await tester.pump();

        expect(find.text('Emplacements'), findsAtLeastNWidgets(2));
        expect(find.text('Allemagne'), findsOneWidget);
        expect(find.text('Frankfurt 01'), findsNothing);
        expect(find.byKey(const ValueKey('locations-search')), findsOneWidget);
        await _openFrankfurtServers(tester);

        await _scrollTo(tester, find.text('Frankfurt 02'));
        await tester.tap(find.text('Frankfurt 02'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('location-change-confirm')));
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.text('Votre connexion'), delta: -200);

        expect(find.text('Votre connexion'), findsOneWidget);
        expect(find.text('Frankfurt'), findsOneWidget);
        expect(find.text('Allemagne'), findsOneWidget);
        expect(harness.controller.selectedLocation?.id, 'frankfurt-02');
      },
    );

    testWidgets(
      'autorise la déconnexion dès la preuve native même si la connexion se finalise',
      (WidgetTester tester) async {
        final _UiHarness harness = _UiHarness();
        addTearDown(harness.close);
        harness.store.session = _session;
        await harness.controller.initialize();
        await harness.controller.setLocale(const Locale('fr'));
        harness.controller.isConnecting = true;

        await tester.pumpWidget(
          FuzeVpnApp(controller: harness.controller, autoInitialize: false),
        );
        harness.controller.tunnelState = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        );
        harness.controller.notifyListeners();
        await tester.pump();

        final Finder disconnectButton = find.widgetWithText(
          FilledButton,
          'Se déconnecter',
        );
        expect(disconnectButton, findsOneWidget);
        expect(
          tester.widget<FilledButton>(disconnectButton).onPressed,
          isNotNull,
        );

        await tester.tap(disconnectButton);
        await tester.pump();
        expect(harness.tunnel.disconnectCalls, 1);
      },
    );

    testWidgets('affiche les métriques locales du tunnel WireGuard', (
      WidgetTester tester,
    ) async {
      final _UiHarness harness = _UiHarness();
      addTearDown(harness.close);
      harness.store.session = _session;
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('fr'));
      final DateTime now = DateTime.now();
      harness.controller.tunnelState = VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        connectedAt: now.subtract(const Duration(seconds: 65)),
        locationId: 'frankfurt-02',
        locationName: 'Frankfurt 02',
        receivedBytes: 1536,
        sentBytes: 2048,
        latestHandshake: now.subtract(const Duration(seconds: 5)),
      );

      await tester.pumpWidget(
        FuzeVpnApp(controller: harness.controller, autoInitialize: false),
      );

      await _openConnectionDetails(tester);
      expect(find.text('Emplacement actif'), findsOneWidget);
      expect(find.text('Frankfurt 02'), findsOneWidget);
      expect(find.text('Durée'), findsOneWidget);
      expect(find.textContaining('00:01:'), findsOneWidget);
      expect(find.text('Reçus'), findsOneWidget);
      expect(find.text('1.5 KiB'), findsOneWidget);
      expect(find.text('Envoyés'), findsOneWidget);
      expect(find.text('2.0 KiB'), findsOneWidget);
      expect(find.text('Dernier échange sécurisé'), findsOneWidget);
      expect(find.textContaining('Il y a 00:00:'), findsOneWidget);
    });

    testWidgets(
      'affiche la progression et reprend une migration que rien ne suit plus',
      (WidgetTester tester) async {
        final _UiHarness harness = _UiHarness(migrationMaxPollAttempts: 1);
        addTearDown(harness.close);
        harness.store.session = _session;
        harness.store._deviceIds['user-test'] = 'device-test';
        harness.store.migrations['user-test/device-test'] =
            const DeviceLocationMigration(
              migrationId: 'migration-test',
              deviceId: 'device-test',
              sourceLocationId: 'frankfurt-01',
              targetLocationId: 'frankfurt-02',
              status: LocationMigrationStatus.draining,
              retryAfterSeconds: 7,
            );

        harness.api.migrationResult = harness.store.migrations.values.single;
        harness.api.enrolledLocation = _frankfurt;
        await harness.controller.initialize();
        await tester.pump();
        await harness.controller.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: harness.controller, autoInitialize: false),
        );

        final Finder button = find.widgetWithText(
          FilledButton,
          'Reprendre le changement',
        );
        expect(button, findsOneWidget);
        expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
        expect(find.text('Changement d’emplacement…'), findsNothing);
        await _scrollTo(
          tester,
          find.text('Changement d’emplacement'),
          settle: false,
        );
        expect(find.text('Changement d’emplacement'), findsOneWidget);
        expect(find.text('Frankfurt 01 → Frankfurt 02'), findsOneWidget);
        expect(
          find.text('Préparation du changement d’emplacement…'),
          findsOneWidget,
        );
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(
          find.text('Délai entre deux vérifications : 7 s.'),
          findsOneWidget,
        );
        // The card leaves it to the main button.
        expect(
          find.widgetWithText(OutlinedButton, 'Reprendre le changement'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'une migration prête sans confirmation reste vérifiable depuis la carte',
      (WidgetTester tester) async {
        final h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        h.store._deviceIds['user-test'] = 'device-test';
        h.store.migrations['user-test/device-test'] =
            const DeviceLocationMigration(
              migrationId: 'migration-test',
              deviceId: 'device-test',
              sourceLocationId: 'frankfurt-01',
              targetLocationId: 'frankfurt-02',
              status: LocationMigrationStatus.ready,
            );
        h.api.enrolledLocation = _frankfurt;
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        final retry = find.text('Reprendre le changement');
        await _scrollTo(tester, retry, settle: false);
        expect(find.text('Changement non confirmé'), findsOneWidget);
        expect(find.text('Emplacement mis à jour.'), findsNothing);
        expect(h.controller.isLocationMigrationLocked, isTrue);

        h.api.enrolledLocation = _frankfurt02;
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(h.controller.isLocationMigrationLocked, isFalse);
        expect(h.store.migrations, isEmpty);
        expect(h.controller.canSelectProtocol, isTrue);
        expect(retry, findsNothing);
        expect(h.tunnel.lifecycle, isEmpty);
      },
    );

    // Un tunnel lancé hors de l app (la tuile) tourne à l ouverture malgré
    // la migration en attente : rien ne le coupe. La carte et « Reprendre le
    // changement » restent ; c est ce bouton qui l arrête.
    testWidgets(
      'garde la carte et sa reprise sans couper le tunnel actif à l ouverture',
      (WidgetTester tester) async {
        final _UiHarness harness = _UiHarness(migrationMaxPollAttempts: 1);
        addTearDown(harness.close);
        harness.store.session = _session;
        harness.store._deviceIds['user-test'] = 'device-test';
        harness.store.migrations['user-test/device-test'] =
            const DeviceLocationMigration(
              migrationId: 'migration-test',
              deviceId: 'device-test',
              sourceLocationId: 'frankfurt-01',
              targetLocationId: 'frankfurt-02',
              status: LocationMigrationStatus.draining,
            );
        harness.api.migrationResult = harness.store.migrations.values.single;
        harness.api.enrolledLocation = _frankfurt;
        harness.tunnel.initialState = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.openVpn,
          locationId: 'frankfurt-01',
          locationName: 'Frankfurt 01',
        );

        await harness.controller.initialize();
        await tester.pump();
        await harness.controller.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: harness.controller, autoInitialize: false),
        );

        expect(harness.tunnel.disconnectCalls, 0);
        expect(
          find.widgetWithText(FilledButton, 'Se déconnecter'),
          findsOneWidget,
        );
        await _scrollTo(
          tester,
          find.text('Reprendre le changement'),
          settle: false,
        );
        expect(find.text('Changement d’emplacement'), findsOneWidget);
        expect(find.text('Frankfurt 01 → Frankfurt 02'), findsOneWidget);
        expect(harness.tunnel.disconnectCalls, 0);

        await tester.tap(find.text('Reprendre le changement'));
        await tester.pump();
        await tester.pump();
        expect(harness.tunnel.disconnectCalls, 1);
        expect(harness.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(harness.controller.isConnecting, isFalse);
      },
    );

    // VM campaign of 11/12/2026: with the app closed, the tile replayed the
    // old OpenVPN profile during the change and the server refused it.
    // Native code released its engine and keeps its VPN host without a
    // tunnel (Android 10+). Nothing runs: on opening, the change goes on by
    // itself instead of « Changement d’emplacement… » spinning, disabled.
    testWidgets(
      'poursuit le changement à l ouverture après un échec de la tuile qui '
      'garde le service VPN sans tunnel',
      (WidgetTester tester) async {
        final _UiHarness harness = _UiHarness(
          migrationMaxPollAttempts: 1,
          withTunnel: _UiProtectedTunnel()..completeConnections = true,
        );
        addTearDown(harness.close);
        harness.store.session = _session;
        harness.store._deviceIds['user-test'] = 'device-test';
        harness.store.migrations['user-test/device-test'] =
            const DeviceLocationMigration(
              migrationId: 'migration-test',
              deviceId: 'device-test',
              sourceLocationId: 'frankfurt-01',
              targetLocationId: 'frankfurt-02',
              status: LocationMigrationStatus.draining,
            );
        harness.api.migrationResult = const DeviceLocationMigration(
          migrationId: 'migration-test',
          deviceId: 'device-test',
          sourceLocationId: 'frankfurt-01',
          targetLocationId: 'frankfurt-02',
          status: LocationMigrationStatus.ready,
        );
        harness.api.enrolledLocation = _frankfurt02;
        harness.tunnel.initialState =
            VpnRuntimeState.fromWire(const <Object?, Object?>{
              'status': 'error',
              'protocol': 'openvpn',
              'message_code': 'openvpn_auth_failed',
              'host_without_tunnel': true,
            });

        await harness.controller.initialize();
        await tester.pump();
        await harness.controller.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: harness.controller, autoInitialize: false),
        );
        await tester.pump();

        // Nothing waits any more: no disabled main button, no change card
        // with its « Reprendre le changement », and « Se connecter » answers.
        expect(find.text('Changement d’emplacement…'), findsNothing);
        expect(find.text('Reprendre le changement'), findsNothing);
        expect(harness.controller.showsLocationChangeProgress, isFalse);
        final Finder connect = find.widgetWithText(
          FilledButton,
          'Se connecter',
        );
        await tester.ensureVisible(connect);
        await tester.pump();
        expect(connect.hitTestable(), findsOneWidget);
        expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
        expect(harness.controller.canSelectProtocol, isTrue);
        // Its stop (A09-01) cut nothing; the server answered ready.
        expect(harness.tunnel.disconnectCalls, 1);
        expect(harness.tunnel.lifecycle, <String>['disconnect']);
        expect(harness.controller.locationMigration, isNull);
        expect(harness.store.migrations, isEmpty);
        expect(harness.controller.currentDevice?.location?.id, 'frankfurt-02');
        expect(harness.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(harness.controller.isConnecting, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    // The tile's tunnel ran at opening and held the change (B1). Once the
    // user's « Se déconnecter » stopped it, the change goes on by itself:
    // the main button no longer stays on « Changement d’emplacement… »,
    // disabled, and nothing connects.
    testWidgets(
      'poursuit le changement retenu par le tunnel de la tuile une fois ce '
      'tunnel arrêté par « Se déconnecter »',
      (WidgetTester tester) async {
        final _UiHarness harness = _UiHarness(
          migrationMaxPollAttempts: 1,
          withTunnel: _UiTunnel()..completeConnections = true,
        );
        addTearDown(harness.close);
        harness.store.session = _session;
        harness.store._deviceIds['user-test'] = 'device-test';
        harness.store.migrations['user-test/device-test'] =
            const DeviceLocationMigration(
              migrationId: 'migration-test',
              deviceId: 'device-test',
              sourceLocationId: 'frankfurt-01',
              targetLocationId: 'frankfurt-02',
              status: LocationMigrationStatus.draining,
            );
        harness.api.migrationResult = const DeviceLocationMigration(
          migrationId: 'migration-test',
          deviceId: 'device-test',
          sourceLocationId: 'frankfurt-01',
          targetLocationId: 'frankfurt-02',
          status: LocationMigrationStatus.ready,
        );
        harness.api.enrolledLocation = _frankfurt;
        harness.tunnel.initialState = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.openVpn,
          locationId: 'frankfurt-01',
          locationName: 'Frankfurt 01',
        );

        await harness.controller.initialize();
        await tester.pump();
        await harness.controller.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          FuzeVpnApp(controller: harness.controller, autoInitialize: false),
        );
        await tester.pump();
        expect(harness.tunnel.disconnectCalls, 0);
        expect(harness.controller.isLocationMigrationPending, isTrue);

        harness.api.enrolledLocation = _frankfurt02;
        final Finder stop = find.widgetWithText(FilledButton, 'Se déconnecter');
        await tester.ensureVisible(stop);
        await tester.pump();
        await tester.tap(stop);
        for (int i = 0; i < 5; i++) {
          await tester.pump();
        }

        expect(find.text('Changement d’emplacement…'), findsNothing);
        expect(find.text('Reprendre le changement'), findsNothing);
        expect(harness.controller.showsLocationChangeProgress, isFalse);
        final Finder connect = find.widgetWithText(
          FilledButton,
          'Se connecter',
        );
        await tester.ensureVisible(connect);
        await tester.pump();
        expect(connect.hitTestable(), findsOneWidget);
        expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
        // The user's stop only; the change it let go on connected nothing.
        expect(harness.tunnel.disconnectCalls, 1);
        expect(harness.tunnel.lifecycle, <String>['disconnect']);
        expect(harness.controller.locationMigration, isNull);
        expect(harness.store.migrations, isEmpty);
        expect(harness.controller.currentDevice?.location?.id, 'frankfurt-02');
        expect(harness.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(harness.controller.isConnecting, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('garde l’action VPN visible à 360 × 640', (
      WidgetTester tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final _UiHarness harness = _UiHarness();
      addTearDown(harness.close);
      harness.store.session = _session;
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('fr'));

      await tester.pumpWidget(
        FuzeVpnApp(controller: harness.controller, autoInitialize: false),
      );

      final Finder connectButton = find.widgetWithText(
        FilledButton,
        'Se connecter',
      );
      expect(connectButton, findsOneWidget);
      expect(tester.getBottomRight(connectButton).dy, lessThan(560));
      expect(tester.takeException(), isNull);
    });

    for (final double width in <double>[720, 840]) {
      testWidgets('utilise une navigation latérale à ${width.toInt()} dp', (
        WidgetTester tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 960);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final _UiHarness harness = _UiHarness();
        addTearDown(harness.close);
        harness.store.session = _session;
        await harness.controller.initialize();
        await harness.controller.setLocale(const Locale('fr'));

        await tester.pumpWidget(
          FuzeVpnApp(controller: harness.controller, autoInitialize: false),
        );

        expect(find.byType(NavigationRail), findsOneWidget);
        expect(find.byType(NavigationBar), findsNothing);
        expect(find.text('Connexion'), findsOneWidget);
        expect(find.text('Emplacements'), findsOneWidget);
        expect(find.text('Compte'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('reste sans débordement sur la matrice responsive complète', (
      WidgetTester tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1;

      const List<Size> sizes = <Size>[
        Size(320, 640),
        Size(360, 640),
        Size(412, 915),
        Size(600, 960),
        Size(840, 1200),
      ];
      for (final Size size in sizes) {
        for (final String theme in <String>['light', 'dark']) {
          for (final double textScale in <double>[1, 1.3, 2]) {
            tester.view.physicalSize = size;
            tester.platformDispatcher.textScaleFactorTestValue = textScale;
            final _UiHarness harness = _UiHarness();
            harness.store.session = _session;
            harness.preferences.themeMode = theme;
            await harness.controller.initialize();
            await harness.controller.setLocale(const Locale('fr'));

            await tester.pumpWidget(
              FuzeVpnApp(controller: harness.controller, autoInitialize: false),
            );
            await tester.pump();

            expect(
              tester.takeException(),
              isNull,
              reason:
                  '${size.width.toInt()}×${size.height.toInt()}, '
                  '$theme, texte ${(textScale * 100).round()} %',
            );
            expect(find.text('FuzeVPN'), findsOneWidget);

            await tester.pumpWidget(const SizedBox.shrink());
            await harness.close();
          }
        }
      }
    });

    testWidgets('golden authentification', (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final _UiHarness harness = _UiHarness();
      addTearDown(harness.close);
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('fr'));

      await tester.pumpWidget(_legacyAuthentication(harness.controller));
      await tester.pumpAndSettle();

      // Wait for both the emblem and Google icon on a cold image cache.
      // pumpAndSettle alone does not await asset decoding.
      await _settleImages(tester);
      final decodedImages = tester.widgetList<RawImage>(find.byType(RawImage));
      expect(decodedImages.length, 2);
      expect(decodedImages.every((image) => image.image != null), isTrue);

      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('authentication.png')),
      );
    }, tags: 'golden');

    testWidgets('la carte annonce la préparation dès que Annuler apparaît', (
      tester,
    ) async {
      final harness = _UiHarness();
      addTearDown(harness.close);
      harness.store.session = _session;
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      expect(find.text('Déconnecté'), findsOneWidget);
      // The attempt waits on its first API read: native code has not
      // reported a phase yet.
      final release = Completer<void>();
      harness.api.locationsRelease = release;
      unawaited(harness.controller.connect());
      await tester.pump();
      expect(harness.controller.isConnecting, isTrue);
      expect(harness.controller.tunnelState.phase, VpnRuntimePhase.idle);
      final cancel = find.widgetWithText(FilledButton, 'Annuler');
      expect(cancel, findsOneWidget);
      expect(find.text('Préparation'), findsOneWidget);
      expect(find.text('Déconnecté'), findsNothing);
      await tester.tap(cancel);
      await tester.pump();
      expect(harness.controller.isConnecting, isFalse);
      // The cancelled attempt's catalogue read may now end: nothing restarts.
      release.complete();
      await tester.pumpAndSettle();
      expect(find.text('Déconnecté'), findsOneWidget);
      expect(find.text('Préparation'), findsNothing);
      expect(harness.controller.tunnelState.phase, VpnRuntimePhase.idle);
    });

    testWidgets('golden connexion initiale annulable', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final harness = _UiHarness();
      addTearDown(harness.close);
      harness.store.session = _session;
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('fr'));
      await harness.controller.selectProtocol(VpnProtocol.openVpn);
      harness.controller.isConnecting = true;
      harness.controller.tunnelState = const VpnRuntimeState(
        phase: VpnRuntimePhase.preparing,
        protocol: VpnProtocol.openVpn,
      );
      await tester.pumpWidget(
        FuzeVpnApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await _settleImages(tester);
      final cancel = find.widgetWithText(FilledButton, 'Annuler');
      expect(cancel.hitTestable(), findsOneWidget);
      expect(tester.widget<FilledButton>(cancel).onPressed, isNotNull);
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('connection_preparing_cancel.png')),
      );
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(harness.controller.isConnecting, isFalse);
      expect(harness.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(harness.tunnel.disconnectCalls, 1);
      expect(tester.takeException(), isNull);
    }, tags: 'golden');

    for (final width in [320.0, 360.0, 800.0]) {
      for (final dark in [false, true]) {
        final name = '${width.toInt()}-${dark ? 'dark' : 'light'}';
        testWidgets('disconnected status keeps its word $name at linear 200%', (
          tester,
        ) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, width == 800 ? 1280 : 800);
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final harness = _UiHarness();
          addTearDown(harness.close);
          harness.store.session = _session;
          harness.preferences.themeMode = dark ? 'dark' : 'light';
          await harness.controller.initialize();
          await harness.controller.setLocale(const Locale('fr'));
          const capture = ValueKey('status-app-capture');
          await tester.pumpWidget(
            RepaintBoundary(
              key: capture,
              child: FuzeVpnApp(
                controller: harness.controller,
                autoInitialize: false,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await _settleImages(tester);
          final status = find.text('Déconnecté');
          final paragraph = tester.renderObject<RenderParagraph>(status);
          if (const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')) {
            // Ahem is a synthetic square font. The mandatory font-review
            // run checks geometry with the actual bundled display font.
            expect(
              paragraph.getBoxesForSelection(
                const TextSelection(baseOffset: 0, extentOffset: 10),
              ),
              hasLength(1),
            );
          }
          expect(MediaQuery.textScalerOf(tester.element(status)).scale(16), 32);
          expect(
            find.ancestor(
              of: status,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics && widget.properties.liveRegion == true,
              ),
            ),
            findsOneWidget,
          );
          if (width == 800 &&
              const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')) {
            expect(tester.widget<Text>(status).style!.fontSize, 28);
          }
          await Scrollable.ensureVisible(
            tester.element(status),
            alignment: 0.4,
          );
          await tester.pumpAndSettle();
          if (const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')) {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(capture),
            );
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              image.dispose();
              final file = File(
                'build/reports/74016-ui/app-fr-$name-linear200.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
            });
          }
          final action = find.widgetWithText(FilledButton, 'Se connecter');
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          expect(action.hitTestable(), findsOneWidget);
          expect(tester.widget<FilledButton>(action).onPressed, isNotNull);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('goldens connexion déconnectée et connectée', (
      WidgetTester tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final _UiHarness harness = _UiHarness();
      addTearDown(harness.close);
      harness.store.session = _session;
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('fr'));

      await tester.pumpWidget(
        FuzeVpnApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await _settleImages(tester);
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('connection_disconnected.png')),
      );

      harness.preferences.themeMode = 'dark';
      await harness.controller.setThemeMode(ThemeMode.dark);
      harness.controller.tunnelState = const VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        locationId: 'frankfurt-01',
        locationName: 'Frankfurt 01',
      );
      harness.controller.notifyListeners();
      await tester.pumpAndSettle();
      await _settleImages(tester);
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('connection_connected_dark.png')),
      );
    }, tags: 'golden');

    testWidgets('goldens emplacements et compte', (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final _UiHarness harness = _UiHarness();
      harness.api.catalogue = _hierarchyCatalogue;
      addTearDown(harness.close);
      harness.store.session = _session;
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('fr'));

      await tester.pumpWidget(
        FuzeVpnApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.tap(find.text('Emplacements'));
      await tester.pumpAndSettle();
      await _settleImages(tester);
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('locations.png')),
      );

      await tester.tap(find.byKey(const ValueKey('browse-country-DE')));
      await tester.pumpAndSettle();
      await _settleImages(tester);
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('locations_cities.png')),
      );
      await _scrollTo(
        tester,
        find.byKey(const ValueKey('browse-city-DE-frankfurt')),
      );
      await tester.tap(find.byKey(const ValueKey('browse-city-DE-frankfurt')));
      await tester.pumpAndSettle();
      await _settleImages(tester);
      expect(
        find.byKey(const ValueKey('select-location-frankfurt-01')),
        findsOneWidget,
      );
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('locations_servers.png')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('locations-search')),
        'Frankfurt',
      );
      await tester.pumpAndSettle();
      await _settleImages(tester);
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('locations_search.png')),
      );

      await tester.tap(find.text('Compte'));
      await tester.pumpAndSettle();
      await _settleImages(tester);
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile(_goldenPath('account.png')),
      );
    }, tags: 'golden');

    testWidgets('goldens confirmation et guide Android', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final harness = _UiHarness();
      addTearDown(harness.close);
      harness.store.session = _session;
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('fr'));
      harness.controller.tunnelState = const VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        locationId: 'frankfurt-01',
      );
      await tester.pumpWidget(
        FuzeVpnApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.tap(find.text('Emplacements'));
      await tester.pumpAndSettle();
      await _openFrankfurtServers(tester);
      await tester.tap(
        find.byKey(const ValueKey('select-location-frankfurt-02')),
      );
      await tester.pumpAndSettle();
      await _settleImages(tester);
      await expectLater(
        find.byType(FuzeVpnApp),
        matchesGoldenFile(_goldenPath('location_change_confirmation.png')),
      );
      await tester.tap(find.byKey(const ValueKey('location-change-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compte'));
      await tester.pumpAndSettle();
      final info = find.byKey(const ValueKey('protection-guide-info'));
      await _scrollTo(tester, info);
      await tester.tap(info);
      await tester.pumpAndSettle();
      await _settleImages(tester);
      await expectLater(
        find.byType(FuzeVpnApp),
        matchesGoldenFile(_goldenPath('android_protection_guide.png')),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('protection-guide-open-settings')),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(FuzeVpnApp),
        matchesGoldenFile(_goldenPath('android_protection_guide_steps.png')),
      );
      expect(tester.takeException(), isNull);
    }, tags: 'golden');

    testWidgets('goldens inscription complète et réinitialisation', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final h = _UiHarness();
      addTearDown(h.close);
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(_legacyAuthentication(h.controller));
      await tester.pumpAndSettle();
      await _reviewScrollTo(tester, find.text('Inscription'));
      await tester.tap(find.text('Inscription'));
      await tester.pumpAndSettle();
      expect(find.text('Compte'), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(2));
      await _reviewScrollTo(tester, find.byType(TabBar));
      await _captureReview(tester, 'registration_account.png');

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'client@example.test',
      );
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'mot-de-passe-solide',
      );
      await _reviewScrollTo(tester, find.text('Continuer'));
      await tester.tap(find.text('Continuer'));
      await tester.pumpAndSettle();
      expect(find.text('Identité'), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(3));
      await _reviewScrollTo(tester, find.byType(TabBar));
      await _captureReview(tester, 'registration_identity.png');

      await tester.enterText(find.byType(TextFormField).at(0), 'Camille');
      await tester.enterText(find.byType(TextFormField).at(1), 'Martin');
      await tester.enterText(find.byType(TextFormField).at(2), '+33612345678');
      await _reviewScrollTo(tester, find.text('Continuer'));
      await tester.tap(find.text('Continuer'));
      await tester.pumpAndSettle();
      expect(find.text('Adresse et accords'), findsOneWidget);
      await _reviewScrollTo(tester, find.byType(TabBar));
      await _captureReview(tester, 'registration_address.png');
      await _reviewScrollTo(
        tester,
        find.byKey(const ValueKey('registration-terms-consent')),
      );
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect(
        tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .every((checkbox) => checkbox.value == false),
        isTrue,
      );
      await _captureReview(tester, 'registration_agreements.png');

      await _reviewScrollTo(
        tester,
        find.descendant(
          of: find.byType(TabBar),
          matching: find.text('Connexion'),
        ),
      );
      await tester.tap(
        find.descendant(
          of: find.byType(TabBar),
          matching: find.text('Connexion'),
        ),
      );
      await tester.pumpAndSettle();
      await _reviewScrollTo(tester, find.text('Mot de passe oublié ?'));
      await tester.tap(find.text('Mot de passe oublié ?'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      await _captureReview(
        tester,
        'password_reset.png',
        wholeApplication: true,
      );
      h.api.passwordResetFailure = const ApiException(
        statusCode: 429,
        errorCode: 'rate_limited',
        retryAfterSeconds: 30,
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextFormField),
        ),
        'client@example.test',
      );
      await tester.ensureVisible(find.text('Envoyer le lien'));
      await tester.tap(find.text('Envoyer le lien'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(NoticeCard),
        ),
        findsOneWidget,
      );
      await _captureReview(
        tester,
        'password_reset_error.png',
        wholeApplication: true,
      );
      expect(h.api.loginEmails, isEmpty);
      expect(h.store.session, isNull);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
    }, tags: 'golden');

    testWidgets('goldens appareils réglages et diagnostics', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      h.api.enrolledLocation = _frankfurt;
      await h.store.writeCurrentDeviceId(
        userId: _profile.userId,
        deviceId: 'device-test',
      );
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      await _selectReviewDestination(tester, 'Compte');
      final devices = find.byKey(const ValueKey('account-devices'));
      await _reviewScrollTo(tester, devices);
      expect(devices.hitTestable(), findsOneWidget);
      await tester.tap(devices);
      await tester.pumpAndSettle();
      expect(find.text('Test Android'), findsOneWidget);
      await _reviewScrollTo(
        tester,
        find.byKey(const ValueKey('account-devices')),
      );
      await _captureReview(tester, 'account_devices.png');
      await _reviewScrollTo(
        tester,
        find.byKey(const ValueKey('appearance-settings')),
      );
      await _captureReview(tester, 'account_preferences.png');
      await tester.tap(find.byKey(const ValueKey('appearance-settings')));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-dark')), findsOneWidget);
      await _captureReview(
        tester,
        'appearance_sheet.png',
        wholeApplication: true,
      );
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      await _reviewScrollTo(
        tester,
        find.byKey(const ValueKey('open-diagnostics')),
      );
      await tester.tap(find.byKey(const ValueKey('open-diagnostics')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('diagnostics-page')), findsOneWidget);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('diagnostics-send-report')),
            )
            .value,
        isFalse,
      );
      await _captureReview(tester, 'diagnostics.png');
      await h.controller.setThemeMode(ThemeMode.dark);
      await tester.pumpAndSettle();
      await _captureReview(tester, 'diagnostics_dark.png');
      expect(h.tunnel.lifecycle, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      h.store.terminationResult = const SessionTerminationResult(
        tunnelStopped: false,
        sessionCleared: true,
        stopError: 'wireguard_stop_timeout',
      );
      await h.controller.signOut();
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(FilledButton, 'Réessayer l’arrêt'),
        findsOneWidget,
      );
      expect(find.byType(TextFormField), findsNothing);
      await _captureReview(tester, 'session_shutdown_retry.png');
    }, tags: 'golden');

    testWidgets('goldens tablette et connexion arabe agrandie', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1120, 960);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = _UiHarness();
      addTearDown(h.close);
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(_legacyAuthentication(h.controller));
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNWidgets(2));
      await _captureReview(tester, 'authentication_tablet.png');

      tester.view.physicalSize = const Size(412, 915);
      await h.controller.signIn(
        email: 'client@example.test',
        password: 'mot-de-passe-solide',
      );
      await h.controller.setLocale(const Locale('ar'));
      await h.controller.setThemeMode(ThemeMode.dark);
      h.controller.tunnelState = const VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        locationId: 'frankfurt-01',
        locationName: 'Frankfurt 01',
      );
      h.controller.notifyListeners();
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(Scaffold).first);
      expect(Directionality.of(context), TextDirection.rtl);
      final copy = AppLocalizations.of(context);
      expect(
        find.widgetWithText(FilledButton, copy.connection_disconnect),
        findsOneWidget,
      );
      await _captureReview(tester, 'connection_arabic_dark.png');
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      final disconnect = find.widgetWithText(
        FilledButton,
        copy.connection_disconnect,
      );
      await _reviewScrollTo(tester, disconnect);
      expect(disconnect.hitTestable(), findsOneWidget);
      await _captureReview(tester, 'connection_arabic_200.png');
    }, tags: 'golden');

    testWidgets(
      'parcours complets restent accessibles à 200 % en français et arabe',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final locale in [const Locale('fr'), const Locale('ar')]) {
          for (final size in [const Size(320, 640), const Size(840, 1200)]) {
            tester.view.physicalSize = size;
            final h = _UiHarness();
            try {
              h.store.session = _session;
              h.api.catalogue = _hierarchyCatalogue;
              h.api.enrolledLocation = _frankfurt;
              await h.controller.initialize();
              await h.controller.setLocale(locale);
              await tester.pumpWidget(
                FuzeVpnApp(controller: h.controller, autoInitialize: false),
              );
              await tester.pumpAndSettle();
              final copy = AppLocalizations.of(
                tester.element(find.byType(Scaffold).first),
              );
              final reads = h.api.catalogueReads;
              await _selectReviewDestination(tester, copy.nav_locations);
              final country = find.byKey(const ValueKey('browse-country-DE'));
              await _reviewScrollTo(tester, country);
              expect(country.hitTestable(), findsOneWidget);
              await tester.tap(country);
              await tester.pumpAndSettle();
              final city = find.byKey(
                const ValueKey('browse-city-DE-frankfurt'),
              );
              await _reviewScrollTo(tester, city);
              expect(city.hitTestable(), findsOneWidget);
              await tester.tap(city);
              await tester.pumpAndSettle();
              final favorite = find.byKey(
                const ValueKey('favorite-location-frankfurt-02'),
              );
              await _reviewScrollTo(tester, favorite);
              expect(favorite.hitTestable(), findsOneWidget);
              expect(tester.takeException(), isNull);

              await _selectReviewDestination(tester, copy.nav_account);
              final devices = find.text(copy.devices_manage);
              await _reviewScrollTo(tester, devices);
              expect(devices.hitTestable(), findsOneWidget);
              await tester.tap(devices);
              await tester.pumpAndSettle();
              await _reviewScrollTo(tester, find.text('Test Android'));
              expect(find.text('Test Android').hitTestable(), findsOneWidget);
              final language = find.byKey(const ValueKey('language-settings'));
              await _reviewScrollTo(tester, language);
              expect(language.hitTestable(), findsOneWidget);
              await tester.tap(language);
              await tester.pumpAndSettle();
              expect(find.byType(BottomSheet), findsOneWidget);
              await tester.binding.handlePopRoute();
              await tester.pumpAndSettle();
              final diagnostics = find.byKey(
                const ValueKey('open-diagnostics'),
              );
              await _reviewScrollTo(tester, diagnostics);
              expect(diagnostics.hitTestable(), findsOneWidget);
              await tester.tap(diagnostics);
              await tester.pumpAndSettle();
              final run = find.byKey(const ValueKey('run-diagnostics'));
              await _reviewScrollTo(tester, run);
              expect(run.hitTestable(), findsOneWidget);
              expect(tester.widget<FilledButton>(run).onPressed, isNotNull);
              expect(tester.takeException(), isNull);
              await tester.binding.handlePopRoute();
              await tester.pumpAndSettle();
              await _selectReviewDestination(tester, copy.nav_connection);
              final connect = find.widgetWithText(
                FilledButton,
                copy.connection_connect,
              );
              await _reviewScrollTo(tester, connect);
              expect(connect.hitTestable(), findsOneWidget);
              expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
              expect(h.api.catalogueReads, reads);
              expect(h.tunnel.lifecycle, isEmpty);
              expect(tester.takeException(), isNull);
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              await h.close();
            }
          }
        }
      },
    );

    for (final language in AppLanguages.all) {
      testWidgets('restores ${language.tag} and uses its writing direction', (
        tester,
      ) async {
        final h = _UiHarness();
        addTearDown(h.close);
        h.preferences.locale = language.tag;
        await h.controller.initialize();
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(Scaffold).first);
        expect(Localizations.localeOf(context), language.locale);
        expect(h.controller.locale, language.locale);
        expect(
          Directionality.of(context),
          {'ar', 'fa', 'ur', 'he', 'ps'}.contains(language.tag)
              ? TextDirection.rtl
              : TextDirection.ltr,
        );
        expect(
          find.text(AppLocalizations.of(context).action_login),
          findsAtLeastNWidgets(1),
        );
        expect(tester.takeException(), isNull);
        // Open the account too: device dates exercise Intl's locale fallback,
        // including script-specific Chinese tags, after Material initializes it.
        h.api.enrolledLocation = _frankfurt;
        await h.controller.signIn(
          email: 'test@example.invalid',
          password: 'password',
        );
        await tester.pumpAndSettle();
        final l = AppLocalizations.of(
          tester.element(find.byType(Scaffold).first),
        );
        await tester.tap(find.text(l.nav_account).last);
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.text(l.devices_manage));
        await tester.tap(find.text(l.devices_manage));
        await tester.pumpAndSettle();
        expect(find.text('Test Android'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await h.controller.setLocale(null);
        expect(h.preferences.locale, isNull);
      });
    }

    testWidgets(
      'language sheet sorts all 70 choices and preserves Chinese script',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final h = _UiHarness();
        addTearDown(h.close);
        await h.controller.initialize();
        await h.controller.signIn(
          email: 'test@example.com',
          password: 'password',
        );
        await h.controller.setLocale(const Locale('fr'));
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(
              tester.view,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: FuzeVpnApp(controller: h.controller, autoInitialize: false),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Compte').last);
        await tester.pumpAndSettle();
        await _scrollTo(
          tester,
          find.byKey(const ValueKey('language-settings')),
        );
        await tester.tap(find.byKey(const ValueKey('language-settings')));
        await tester.pumpAndSettle();
        final choices = tester
            .widgetList<ListTile>(find.byType(ListTile))
            .where(
              (tile) =>
                  tile.key is ValueKey<String> &&
                  (tile.key! as ValueKey<String>).value.startsWith(
                    'language-',
                  ) &&
                  tile.key != const ValueKey('language-settings'),
            )
            .toList();
        expect(choices.map((tile) => tile.key), [
          const ValueKey('language-system'),
          ...AppLanguages.sorted.map(
            (item) => ValueKey('language-${item.tag}'),
          ),
        ]);
        final traditional = find.byKey(const ValueKey('language-zh-Hant'));
        await tester.ensureVisible(traditional);
        await tester.pumpAndSettle();
        await tester.tap(traditional);
        await tester.pumpAndSettle();
        expect(h.preferences.locale, 'zh-Hant');
        expect(h.controller.locale?.scriptCode, 'Hant');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('change immédiatement entre anglais, espagnol et allemand', (
      WidgetTester tester,
    ) async {
      final _UiHarness harness = _UiHarness();
      addTearDown(harness.close);
      await harness.controller.initialize();
      await harness.controller.setLocale(const Locale('en'));

      await tester.pumpWidget(
        FuzeVpnApp(controller: harness.controller, autoInitialize: false),
      );
      expect(find.text('Sign in'), findsAtLeastNWidgets(1));
      expect(harness.preferences.locale, 'en');

      await harness.controller.setLocale(const Locale('es'));
      await tester.pump();
      expect(find.text('Iniciar sesión'), findsAtLeastNWidgets(1));

      await harness.controller.setLocale(const Locale('de'));
      await tester.pump();
      expect(find.text('Anmelden'), findsAtLeastNWidgets(1));
      expect(tester.takeException(), isNull);

      await harness.controller.setLocale(null);
      expect(harness.preferences.locale, isNull);
    });
  });

  group('télévision', () {
    Future<_UiHarness> showHome(
      WidgetTester tester,
      DeviceProfile device, {
      VpnRuntimeState? state,
    }) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final _UiHarness h = _UiHarness();
      addTearDown(h.close);
      h.store.session = _session;
      if (state != null) h.tunnel.initialState = state;
      await h.controller.initialize();
      await h.controller.setLocale(const Locale('fr'));
      await tester.pumpWidget(
        FuzeVpnApp(
          controller: h.controller,
          autoInitialize: false,
          device: device,
        ),
      );
      await tester.pumpAndSettle();
      return h;
    }

    Finder primaryAction() => find.ancestor(
      of: find.byIcon(Icons.power_settings_new),
      matching: find.byWidgetPredicate(
        (Widget widget) => widget is FilledButton,
      ),
    );

    bool primaryActionFocused() {
      final BuildContext? focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      return find
          .ancestor(
            of: find.byElementPredicate(
              (Element element) => element == focused,
            ),
            matching: primaryAction(),
          )
          .evaluate()
          .isNotEmpty;
    }

    testWidgets('la barre latérale reste accessible pendant une recherche '
        'à la télécommande', (tester) async {
      await showHome(tester, const DeviceProfile(television: true));
      final l = lookupAppLocalizations(const Locale('fr'));
      await _selectReviewDestination(tester, l.nav_locations);
      final rail = find.byType(NavigationRail);
      final search = find.byKey(const ValueKey('locations-search'));
      final field = tester.widget<TextField>(search);
      final initialHeight = tester.getSize(rail).height;

      // TelevisionRemote reserves half the height even with no system inset.
      field.focusNode!.requestFocus();
      await tester.pumpAndSettle();
      expect(field.focusNode!.hasFocus, isTrue);
      expect(tester.getSize(rail).height, lessThan(initialHeight));
      expect(tester.takeException(), isNull);
      await tester.enterText(search, 'Frank');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(field.focusNode!.hasFocus, isFalse);
      expect(tester.getSize(rail).height, initialHeight);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('l’action principale a le focus, dans les marges de la TV', (
      WidgetTester tester,
    ) async {
      await showHome(tester, const DeviceProfile(television: true));
      expect(primaryAction(), findsOneWidget);
      expect(primaryActionFocused(), isTrue);
      // 5 % of 960 x 540 dp stay empty around the app.
      expect(tester.getTopLeft(find.byType(HomeShell)), const Offset(48, 27));
      expect(
        tester.getBottomRight(find.byType(HomeShell)),
        const Offset(912, 513),
      );
      // The rail fits the TV's width.
      expect(find.byType(NavigationRail), findsOneWidget);

      // A remote has no touch to fall back on: the focus shows from the
      // start, before any key, and stays.
      expect(find.byKey(const ValueKey('remote-focus-ring')), findsOneWidget);
      final TestGesture touch = await tester.startGesture(
        Offset.zero,
        kind: PointerDeviceKind.touch,
      );
      await touch.cancel();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('remote-focus-ring')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('un téléphone garde son écran plein et sans focus', (
      WidgetTester tester,
    ) async {
      await showHome(tester, DeviceProfile.handheld);
      expect(primaryAction(), findsOneWidget);
      expect(primaryActionFocused(), isFalse);
      expect(tester.getTopLeft(find.byType(HomeShell)), Offset.zero);
      expect(tester.takeException(), isNull);
    });

    for (final bool television in <bool>[false, true]) {
      testWidgets('réglages VPN d’Android proposés (TV : $television)', (
        WidgetTester tester,
      ) async {
        await showHome(
          tester,
          television
              ? const DeviceProfile(television: true)
              : DeviceProfile.handheld,
        );
        await tester.tap(find.text('Compte').last);
        await tester.pumpAndSettle();
        // The protection card sits right above the ad blocker.
        await _scrollTo(
          tester,
          find.byKey(
            ValueKey(television ? 'ad-blocker' : 'protection-open-settings'),
          ),
        );
        // Google TV and Fire TV have no VPN settings screen to send to.
        expect(
          find.byKey(const ValueKey('protection-open-settings')),
          television ? findsNothing : findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('protection-guide-info')),
          television ? findsNothing : findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });

      // Audit of 9/12/2026, B10: the protection guide ends on Android's VPN
      // settings, which a TV lacks. A failure that leaves no tunnel still
      // says the traffic is not protected, without the guide.
      testWidgets('trafic non protégé, guide de protection (TV : '
          '$television)', (WidgetTester tester) async {
        await showHome(
          tester,
          television
              ? const DeviceProfile(television: true)
              : DeviceProfile.handheld,
          state: VpnRuntimeState.fromWire(const <Object?, Object?>{
            'status': 'error',
            'protocol': 'openvpn',
            'message_code': 'openvpn_profile_unavailable',
          }),
        );
        final l = lookupAppLocalizations(const Locale('fr'));
        expect(find.text(l.status_unprotectedDetail), findsOneWidget);
        expect(
          find.byKey(const ValueKey('tunnel-protection-guide')),
          television ? findsNothing : findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });

      // B10 as well: a session end that could not stop the tunnel keeps its
      // note, and offers Android's VPN settings only off a TV. The app opens
      // on that page: its own cleanup scope, not the home it replaces.
      testWidgets('fin de session bloquée, réglages VPN d’Android (TV : '
          '$television)', (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final _UiHarness h = _UiHarness();
        addTearDown(h.close);
        h.store.session = _session;
        await h.controller.initialize();
        await h.controller.setLocale(const Locale('fr'));
        h.store.terminationResult = const SessionTerminationResult(
          tunnelStopped: false,
          sessionCleared: true,
          stopError: 'openvpn_stop_timeout',
        );
        await h.controller.signOut();
        expect(h.controller.sessionTermination, isNotNull);
        await tester.pumpWidget(
          FuzeVpnApp(
            controller: h.controller,
            autoInitialize: false,
            device: television
                ? const DeviceProfile(television: true)
                : DeviceProfile.handheld,
          ),
        );
        await tester.pumpAndSettle();
        final l = lookupAppLocalizations(const Locale('fr'));
        expect(
          find.widgetWithText(FilledButton, l.session_retryStop),
          findsOneWidget,
        );
        expect(find.text(l.session_systemProtectionNote), findsOneWidget);
        expect(
          find.text(l.protection_openSettings),
          television ? findsNothing : findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}

Future<void> _openFrankfurtServers(WidgetTester tester) async {
  final country = find.byKey(const ValueKey('browse-country-DE'));
  await _scrollTo(tester, country);
  await tester.tap(country);
  await tester.pumpAndSettle();
  final city = find.byKey(const ValueKey('browse-city-DE-frankfurt'));
  await _scrollTo(tester, city);
  await tester.tap(city);
  await tester.pumpAndSettle();
}

Widget _legacyAuthentication(VpnAppController controller) => AnimatedBuilder(
  animation: controller,
  builder: (context, _) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: controller.locale,
    supportedLocales: AppLanguages.supportedLocales,
    localeListResolutionCallback: AppLanguages.resolve,
    localizationsDelegates: AppLocalizationDelegates.all,
    theme: FuzeVpnTheme.light(),
    darkTheme: FuzeVpnTheme.dark(),
    themeMode: controller.themeMode,
    home: controller.isSignedIn
        ? HomeShell(controller: controller)
        : AuthenticationPage(controller: controller),
  ),
);

String _goldenPath(String file) =>
    const bool.fromEnvironment('FUZEVPN_REVIEW_FONTS')
    ? '../../build/reports/ui-previews/$file'
    : 'goldens/$file';

Future<void> _reviewScrollTo(WidgetTester tester, Finder target) async {
  // Start from the top so a previous capture cannot hide a lazily built
  // control above the current viewport. Use the foreground route's list.
  FocusManager.instance.primaryFocus?.unfocus();
  final scrollable = find
      .descendant(
        of: find.byType(Scaffold).last,
        matching: find.byType(Scrollable),
      )
      .first;
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(target, 240, scrollable: scrollable);
  await tester.pumpAndSettle();
}

Future<void> _selectReviewDestination(WidgetTester tester, String label) async {
  final navigation = find.byWidgetPredicate(
    (widget) => widget is NavigationBar || widget is NavigationRail,
  );
  final destination = find.descendant(
    of: navigation,
    matching: find.text(label),
  );
  expect(destination.hitTestable(), findsOneWidget);
  await tester.tap(destination);
  await tester.pumpAndSettle();
}

Future<void> _captureReview(
  WidgetTester tester,
  String filename, {
  bool wholeApplication = false,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await _settleImages(tester);
  expect(tester.takeException(), isNull);
  await expectLater(
    wholeApplication
        ? (find.byType(FuzeVpnApp).evaluate().isEmpty
              ? find.byType(MaterialApp)
              : find.byType(FuzeVpnApp))
        : find.byType(Scaffold).last,
    matchesGoldenFile(_goldenPath(filename)),
  );
}

Future<void> _settleImages(WidgetTester tester) async {
  final images = tester.widgetList<Image>(find.byType(Image)).toList();
  final context = tester.element(find.byType(Scaffold).first);
  await tester.runAsync(() async {
    await Future.wait(
      images.map((image) => precacheImage(image.image, context)),
    );
  });
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(
  WidgetTester tester,
  Finder target, {
  double delta = 200,
  bool settle = true,
}) async {
  await tester.scrollUntilVisible(
    target,
    delta,
    scrollable: find.byType(Scrollable).first,
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // An indeterminate migration indicator intentionally never settles.
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _openConnectionDetails(WidgetTester tester) async {
  final details = find.byKey(
    const PageStorageKey<String>('connection-details'),
  );
  await _scrollTo(tester, details);
  final expansible = tester.widget<Expansible>(
    find.descendant(of: details, matching: find.byType(Expansible)),
  );
  if (!expansible.controller.isExpanded) {
    await tester.tap(
      find.descendant(of: details, matching: find.byType(ListTile)).first,
    );
    await tester.pumpAndSettle();
  }
}

class _UiHarness {
  _UiHarness({int migrationMaxPollAttempts = 45, _UiTunnel? withTunnel})
    : api = _UiApi(),
      store = _MemorySessionStore(),
      preferences = _MemoryPreferences(),
      tunnel = withTunnel ?? _UiTunnel() {
    controller = VpnAppController(
      api: api,
      sessionStore: store,
      preferences: preferences,
      tunnel: tunnel,
      migrationMaxPollAttempts: migrationMaxPollAttempts,
      migrationDelay: (_) => Future<void>.value(),
    );
  }

  final _UiApi api;
  final _MemorySessionStore store;
  final _MemoryPreferences preferences;
  final _UiTunnel tunnel;
  late final VpnAppController controller;

  Future<void> close() async {
    controller.dispose();
    await tunnel.close();
  }
}

class _UiApi implements VpnApiRepository, DnsFilterApiRepository {
  DnsFilterSettings dnsFilterResult = const DnsFilterSettings(
    adBlocking: false,
    available: true,
  );
  ApiFailure? dnsFilterFailure;
  ApiFailure? dnsFilterUpdateFailure;
  // The server applies the save, but its answer never arrives.
  bool dnsFilterUpdateLost = false;
  Completer<void>? dnsFilterUpdateRelease;
  final List<String> dnsFilterTokens = <String>[];
  final List<bool> dnsFilterUpdates = <bool>[];

  @override
  Future<DnsFilterSettings> dnsFilter(String token) async {
    dnsFilterTokens.add(token);
    if (dnsFilterFailure case final ApiFailure failure) throw failure;
    return dnsFilterResult;
  }

  @override
  Future<DnsFilterSettings> updateDnsFilter({
    required String token,
    required bool adBlocking,
  }) async {
    dnsFilterUpdates.add(adBlocking);
    await dnsFilterUpdateRelease?.future;
    if (dnsFilterUpdateFailure case final ApiFailure failure) throw failure;
    dnsFilterResult = DnsFilterSettings(
      adBlocking: adBlocking,
      available: dnsFilterResult.available,
    );
    if (dnsFilterUpdateLost) throw const ApiNetworkException();
    return dnsFilterResult;
  }

  final List<String> loginEmails = <String>[];
  ApiFailure? locationsFailure;
  ApiFailure? passwordResetFailure;
  Completer<void>? passwordResetRelease;
  DeviceLocationMigration? migrationResult;
  AuthSession loginSession = _session;
  UserProfile profileResult = _profile;
  Location? enrolledLocation;
  List<Location> catalogue = const [_frankfurt, _frankfurt02];
  int catalogueReads = 0;

  @override
  Future<void> confirmPasswordReset({
    required String token,
    required String password,
  }) async {}

  @override
  Future<OpenVpnActivation> createOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  }) async => OpenVpnActivation(
    deviceId: deviceId,
    protocol: 'openvpn',
    certificatePem: 'fixture-certificate',
    caCertificatePem: 'fixture-ca',
    tlsCryptV2ClientKey: 'fixture-key',
    endpoint: '198.51.100.10:1194',
    dns: const ['1.1.1.1'],
    address: '10.10.0.2/32',
    serverName: 'fixture.example.test',
    remoteCertTlsServer: true,
    ciphers: const ['AES-256-GCM'],
    notAfter: DateTime.utc(2099),
  );

  @override
  Future<DeviceProfiles> deviceProfiles({
    required String token,
    required String deviceId,
  }) async =>
      const DeviceProfiles(deviceId: 'device-test', profiles: <VpnProfile>[]);

  Completer<void>? locationsRelease;

  @override
  Future<List<Location>> locations() async {
    catalogueReads++;
    await locationsRelease?.future;
    if (locationsFailure case final ApiFailure failure) throw failure;
    return catalogue;
  }

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    loginEmails.add(email);
    return loginSession;
  }

  @override
  Future<void> logout(String token) async {}

  @override
  Future<DeviceList> listDevices(String token) async => DeviceList(
    limit: 2,
    devices: [
      if (enrolledLocation != null)
        VpnDevice(
          deviceId: 'device-test',
          name: 'Test Android',
          location: enrolledLocation,
          createdAt: DateTime.utc(2026),
        ),
    ],
  );

  @override
  Future<DeviceLocationMigration> startLocationMigration({
    required String token,
    required String deviceId,
    required String locationId,
  }) => throw UnimplementedError('Non utilisé par ce test de widget.');

  @override
  Future<DeviceLocationMigration> getLocationMigration({
    required String token,
    required String deviceId,
    required String migrationId,
  }) async => migrationResult!;

  @override
  Future<UserProfile> me(String token) async => profileResult;

  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) async {
    enrolledLocation = locationId == _frankfurt02.id
        ? _frankfurt02
        : _frankfurt;
    return const DeviceConfiguration(
      deviceId: 'device-test',
      address: '10.10.0.2/32',
      dns: ['1.1.1.1'],
      serverPublicKey: 'fixture-server-key',
      endpoint: '198.51.100.10:51820',
      allowedIps: ['0.0.0.0/0'],
    );
  }

  @override
  Future<RegistrationResult> register(RegisterAccountRequest request) async =>
      RegistrationResult(
        accessToken: _session.accessToken,
        expiresAt: _session.expiresAt,
        verificationEmailSent: true,
      );

  @override
  Future<OpenVpnActivation> renewOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  }) => throw UnimplementedError('Non utilisé par ce test de widget.');

  @override
  Future<void> requestPasswordReset(String email) async {
    if (passwordResetRelease case final Completer<void> release) {
      await release.future;
    }
    if (passwordResetFailure case final ApiFailure failure) throw failure;
  }

  @override
  Future<void> resendVerification(String token) async {}

  @override
  Future<void> revokeDevice({
    required String token,
    required String deviceId,
  }) async {}

  @override
  Future<void> revokeOpenVpnProfile({
    required String token,
    required String deviceId,
  }) async {}

  @override
  Future<UserProfile> updateMe({
    required String token,
    required UpdateProfileRequest request,
  }) async => _profile;

  @override
  Future<bool> verifyEmail(String token) async => true;
}

class _MemorySessionStore implements SecureSessionStore, GuestOnboardingStore {
  AuthSession? session;
  final admittedGuests = <String>{};
  @override
  Future<bool> readGuestOnboardingCompleted({required String userId}) async =>
      admittedGuests.contains(userId);
  @override
  Future<void> writeGuestOnboardingCompleted({required String userId}) async {
    admittedGuests.add(userId);
  }

  SessionTerminationResult terminationResult =
      const SessionTerminationResult.complete();
  Completer<void>? clearRelease;
  int clearCalls = 0;
  final Map<String, String> _deviceIds = <String, String>{};
  final Map<String, DeviceLocationMigration> migrations = {};

  @override
  Future<void> clearCurrentDeviceId({required String userId}) async {
    _deviceIds.remove(userId);
  }

  @override
  Future<void> clearLocationMigration({
    required String userId,
    required String deviceId,
  }) async {
    migrations.remove('$userId/$deviceId');
  }

  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) async {
    clearCalls++;
    if (clearRelease != null) await clearRelease!.future;
    session = null;
    return terminationResult;
  }

  @override
  Future<String?> readCurrentDeviceId({required String userId}) async =>
      _deviceIds[userId];

  @override
  Future<DeviceLocationMigration?> readLocationMigration({
    required String userId,
    required String deviceId,
  }) async => migrations['$userId/$deviceId'];

  @override
  Future<AuthSession?> readSession() async => session;

  @override
  Future<void> writeCurrentDeviceId({
    required String userId,
    required String deviceId,
  }) async {
    _deviceIds[userId] = deviceId;
  }

  @override
  Future<void> writeLocationMigration({
    required String userId,
    required DeviceLocationMigration migration,
  }) async {
    migrations['$userId/${migration.deviceId}'] = migration;
  }

  @override
  Future<void> writeSession(AuthSession value, {String? userId}) async {
    session = value;
  }
}

class _MemoryPreferences implements AppPreferenceStore {
  String? themeMode;
  String? locale;
  String? selectedProtocol;
  String? selectedLocation;
  final Map<String, bool> verificationNeeded = <String, bool>{};

  @override
  Future<String?> readLocale() async => locale;

  @override
  Future<String?> readSelectedLocation() async => selectedLocation;

  @override
  Future<String?> readSelectedProtocol() async => selectedProtocol;

  @override
  Future<String?> readThemeMode() async => themeMode;

  @override
  Future<bool?> readVerificationNeeded({required String userId}) async =>
      verificationNeeded[userId];

  @override
  Future<void> writeLocale(String? languageCode) async {
    locale = languageCode;
  }

  @override
  Future<void> writeSelectedLocation(String value) async {
    selectedLocation = value;
  }

  @override
  Future<void> writeSelectedProtocol(String value) async {
    selectedProtocol = value;
  }

  @override
  Future<void> writeThemeMode(String value) async {
    themeMode = value;
  }

  @override
  Future<void> writeVerificationNeeded({
    required String userId,
    required bool value,
  }) async {
    verificationNeeded[userId] = value;
  }
}

/// A protected tunnel that also keeps apps out of the VPN, as on Android.
class _UiSplitTunnel extends _UiProtectedTunnel implements SplitTunnelGateway {
  Set<String> saved = <String>{};
  final List<Set<String>> writes = <Set<String>>[];
  Object? appsFailure;

  @override
  Future<Set<String>> readExcludedApps() async => saved;

  @override
  Future<void> writeExcludedApps(Set<String> packageNames) async {
    writes.add(packageNames);
    saved = packageNames;
  }

  @override
  Future<List<InstalledApp>> launchableApps() async {
    final Object? failure = appsFailure;
    if (failure != null) throw failure;
    return const <InstalledApp>[
      InstalledApp(packageName: 'org.example.bank', label: 'Banque'),
      InstalledApp(packageName: 'com.example.game', label: 'Jeu'),
    ];
  }

  @override
  Future<Uint8List?> appIcon(String packageName, int sizePx) async => null;
}

/// A tunnel with Android's VPN settings (permanent VPN), as on Android.
class _UiProtectedTunnel extends _UiTunnel
    implements VpnSystemProtectionGateway {
  int openVpnSettingsCalls = 0;

  /// Android's preparation of a connection fails with it.
  NativeVpnException? prepareFailure;

  @override
  Future<SystemVpnProtection> getSystemVpnProtection() async =>
      const SystemVpnProtection();

  @override
  Future<void> openVpnSettings() async => openVpnSettingsCalls += 1;

  @override
  Future<void> disconnectByUser() async {}

  @override
  Future<void> prepareTunnelRequest({required String accountId}) async {
    final NativeVpnException? failure = prepareFailure;
    if (failure != null) throw failure;
  }
}

/// A device without Android's VPN settings (some Android TV builds): they
/// cannot open, and native code then stops the tunnel in the app.
class _UiSettingsMissingTunnel extends _UiProtectedTunnel {
  int disconnectByUserCalls = 0;

  @override
  Future<void> openVpnSettings() async {
    openVpnSettingsCalls += 1;
    throw const NativeVpnException('vpn_settings_unavailable');
  }

  @override
  Future<void> disconnectByUser() async {
    disconnectByUserCalls += 1;
    initialState = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
  }
}

/// A tunnel without a permanent VPN whose user stop is held: Android's answer
/// for the permanent VPN before that stop ([connected]) and once it began
/// ([duringStop]).
class _UiStoppingTunnel extends _UiProtectedTunnel {
  static const SystemVpnProtection connected = SystemVpnProtection(
    alwaysOn: false,
    lockdown: false,
  );
  SystemVpnProtection duringStop = connected;
  final Completer<void> release = Completer<void>();
  int disconnectByUserCalls = 0;

  @override
  Future<SystemVpnProtection> getSystemVpnProtection() async =>
      disconnectByUserCalls > 0 ? duringStop : connected;

  @override
  Future<void> disconnectByUser() async {
    disconnectByUserCalls += 1;
    await release.future;
    initialState = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
  }
}

class _UiTunnel implements VpnTunnelGateway {
  final List<String> lifecycle = [];
  bool completeConnections = false;
  OpenVpnRevocationResult? pendingRevocation;
  int cleanupCalls = 0;
  @override
  Future<OpenVpnRevocationResult?> getOpenVpnRevocation({
    required String accountId,
    required String deviceId,
  }) async => pendingRevocation;
  @override
  Future<OpenVpnRevocationResult> cleanRevokedOpenVpnIdentity({
    required String accountId,
    required String deviceId,
    required String csrSha256,
  }) async {
    cleanupCalls++;
    pendingRevocation = null;
    return OpenVpnRevocationResult(
      accountId: accountId,
      deviceId: deviceId,
      csrSha256: csrSha256,
      tunnelStopped: true,
      identityCleared: true,
      tileCleared: true,
      markerCleared: true,
    );
  }

  final StreamController<VpnRuntimeState> _states =
      StreamController<VpnRuntimeState>.broadcast();
  int disconnectCalls = 0;
  Completer<VpnRuntimeState>? pendingState;
  VpnRuntimeState initialState = const VpnRuntimeState(
    phase: VpnRuntimePhase.idle,
  );

  @override
  Stream<VpnRuntimeState> get states => _states.stream;

  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) async {}

  @override
  Future<String> markOpenVpnRelease({
    required String accountId,
    required String deviceId,
  }) async => 'test-release';

  @override
  Future<void> clearReleasedOpenVpnIdentity({
    required String accountId,
    required String deviceId,
    required String releaseId,
  }) async {}

  Future<void> close() => _states.close();

  @override
  Future<void> connectOpenVpn({
    required String accountId,
    required OpenVpnActivation activation,
    required Location location,
    bool preserveExistingCertificate = false,
    bool renewal = false,
  }) async => _connected(VpnProtocol.openVpn, location);

  @override
  Future<void> connectWireGuard({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
  }) async => _connected(VpnProtocol.wireGuard, location);

  void _connected(VpnProtocol protocol, Location location) {
    lifecycle.add('connect:${protocol.apiValue}:${location.id}');
    if (!completeConnections) return;
    initialState = VpnRuntimeState(
      phase: VpnRuntimePhase.connected,
      protocol: protocol,
      locationId: location.id,
      locationName: location.displayName,
    );
    _states.add(initialState);
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls += 1;
    lifecycle.add('disconnect');
    if (completeConnections) {
      initialState = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
      _states.add(initialState);
    }
  }

  @override
  Future<String> getOrCreateOpenVpnCsr({
    required String accountId,
    required String deviceId,
    bool renewal = false,
    bool replacePending = false,
  }) async => 'public-csr';

  @override
  Future<void> deferOpenVpnProfileRequests({
    required String accountId,
    required String deviceId,
    required int retryAfterSeconds,
  }) async {}

  @override
  Future<OpenVpnCertificateStatus> getOpenVpnCertificateStatus({
    required String accountId,
    required String deviceId,
  }) async => const OpenVpnCertificateStatus(
    phase: OpenVpnCertificatePhase.missing,
    renewalPending: false,
  );

  @override
  Future<String> getOrCreateWireGuardPublicKey({
    required String accountId,
  }) async => 'public-key';

  @override
  Future<VpnRuntimeState> getState() async =>
      pendingState == null ? initialState : await pendingState!.future;

  @override
  Future<bool> requestVpnPermission() async => true;
}

final AuthSession _session = AuthSession(
  accessToken: 'session-test',
  expiresAt: DateTime.utc(2099, 1, 1),
);
