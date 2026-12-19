part of '../app_controller_test.dart';

void amneziaInterfaceTests() {
  group('AmneziaWG interface', () {
    final remove = find.byKey(const ValueKey('amnezia-remove-profile'));
    final cancel = find.byKey(const ValueKey('amnezia-change-cancel'));
    final confirm = find.byKey(const ValueKey('amnezia-change-confirm'));
    final connect = find.widgetWithText(FilledButton, 'Se connecter');

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('a prepared device offers all five choices in order with '
        'Automatic selected by default', (tester) async {
      final h = await tester.runAsync(_preparedHarness);
      await _showProtocolOptions(tester, h!.controller);
      final options = tester.widgetList<ProtocolOptionTile>(
        find.byType(ProtocolOptionTile),
      );
      expect(options.map((tile) => tile.label), [
        'Automatique',
        'WireGuard',
        'OpenVPN',
        'AmneziaWG',
        'Furtif',
      ]);
      expect(options.singleWhere((tile) => tile.selected).label, 'Automatique');
      expect(options.map((tile) => tile.onSelected), everyElement(isNotNull));
      expect(h.tunnel.starts, isEmpty);
    });

    testWidgets('a 3.1 node offers a manual option and keeps Automatic', (
      tester,
    ) async {
      final h = await _amneziaHarness(preference: ProtocolPreference.automatic);
      await _showProtocolOptions(tester, h.controller);
      expect(_protocolOptionsShown(tester), [
        'automatic',
        'wireguard',
        'openvpn',
        'amneziawg',
        'stealth',
      ]);
      expect(_protocolTile(tester, 'automatic').selected, isTrue);
      expect(_protocolTile(tester, 'amneziawg').label, 'AmneziaWG');
      expect(
        find.text(
          'Pour les réseaux qui bloquent WireGuard. À choisir seulement si '
          'la connexion échoue autrement.',
        ),
        findsOneWidget,
      );
      await tap(tester, _protocolOption('amneziawg'));
      expect(h.preferences.selectedProtocol, 'amneziawg');
      expect(h.controller.selectedProtocol, VpnProtocol.amneziaWg);
      expect(_protocolTile(tester, 'amneziawg').selected, isTrue);
      expect(find.text('Protocole · AmneziaWG'), findsNWidgets(2));
      expect(remove, findsNothing);
      await tap(tester, _protocolOption('automatic'));
      expect(h.controller.selectedProtocol, VpnProtocol.wireGuard);
      expect(h.api.createdAmnezia, isEmpty);
      expect(h.tunnel.amneziaConnections, isEmpty);
    });

    testWidgets('no 3.1 capability shows the choice as unavailable and '
        'preserves an unavailable preference until an explicit change', (
      tester,
    ) async {
      final h = await _amneziaHarness(compatible: false);
      await _showProtocolOptions(tester, h.controller);
      final tile = _protocolTile(tester, 'amneziawg');
      expect(tile.selected, isTrue);
      expect(tile.onSelected, isNull);
      expect(tile.label, 'AmneziaWG indisponible');
      expect(find.text('Protocole · AmneziaWG indisponible'), findsNWidgets(2));
      expect(tester.widget<FilledButton>(connect).onPressed, isNull);
      expect(_protocolTile(tester, 'automatic').selected, isFalse);
      await tap(tester, _protocolOption('wireguard'));
      expect(_protocolTile(tester, 'amneziawg').selected, isFalse);
      expect(_protocolTile(tester, 'amneziawg').onSelected, isNull);
      expect(
        _protocolTile(tester, 'amneziawg').label,
        'AmneziaWG indisponible',
      );
      expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
      expect(h.controller.selectedProtocol, VpnProtocol.wireGuard);
    });

    testWidgets('a failed connection exposes alternatives without switching', (
      tester,
    ) async {
      final h = await _amneziaHarness();
      h.controller.tunnelState = const VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        protocol: VpnProtocol.amneziaWg,
        messageCode: 'amneziawg_handshake_timeout',
        noTunnelLeft: true,
      );
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: FuzeVpnTheme.light(),
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizationDelegates.all,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ConnectionPage(
              controller: h.controller,
              onBrowseLocations: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_protocolTile(tester, 'amneziawg').selected, isTrue);
      expect(_protocolTile(tester, 'openvpn').onSelected, isNotNull);
      expect(_protocolTile(tester, 'wireguard').onSelected, isNotNull);
      expect(h.preferences.selectedProtocol, 'amneziawg');
      expect(h.tunnel.wireGuardConnections, isEmpty);
      expect(h.tunnel.openVpnConnections, isEmpty);
    });

    testWidgets('the five options keep their order with a saved protocol', (
      tester,
    ) async {
      final h = await tester.runAsync(
        () => _stealthHarness(preference: 'amneziawg'),
      );
      addTearDown(() => tester.runAsync(h!.close));
      await _showProtocolOptions(tester, h!.controller);
      expect(_protocolOptionsShown(tester), [
        'automatic',
        'wireguard',
        'openvpn',
        'amneziawg',
        'stealth',
      ]);
      expect(_protocolTile(tester, 'amneziawg').selected, isTrue);
      expect(_protocolTile(tester, 'amneziawg').onSelected, isNull);
      expect(_protocolTile(tester, 'automatic').onSelected, isNotNull);
      await tap(tester, _protocolOption('stealth'));
      expect(h.controller.protocolPreference, ProtocolPreference.stealth);
      expect(_protocolTile(tester, 'stealth').selected, isTrue);
      expect(_protocolTile(tester, 'amneziawg').selected, isFalse);
      expect(_protocolTile(tester, 'amneziawg').onSelected, isNull);
    });

    testWidgets('an incompatible sibling server cannot be selected', (
      tester,
    ) async {
      final h = await _amneziaHarness();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizationDelegates.all,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LocationRow(
              location: _frankfurt02,
              controller: h.controller,
              onSelected: () => fail('Incompatible location selected'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final target = find.byKey(const ValueKey('select-location-frankfurt-02'));
      expect(h.controller.canChangeLocation, isTrue);
      expect(tester.widget<InkWell>(target).onTap, isNull);
    });

    testWidgets('Automatic stays selected while the active AmneziaWG '
        'tunnel and its handshake are shown', (tester) async {
      final h = await _amneziaHarness(
        preference: ProtocolPreference.automatic,
        compatible: false,
        profiles: {VpnProtocol.amneziaWg},
      );
      h.controller.tunnelState = VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.amneziaWg,
        latestHandshake: DateTime.now().toUtc(),
      );
      await _showProtocolOptions(tester, h.controller);
      expect(find.text('Protocole · AmneziaWG'), findsNWidgets(2));
      expect(_protocolTile(tester, 'automatic').selected, isTrue);
      expect(_protocolTile(tester, 'amneziawg').selected, isFalse);
      expect(_protocolTile(tester, 'amneziawg').onSelected, isNull);
      expect(h.preferences.selectedProtocol, 'automatic');
      expect(remove, findsNothing);
      await tap(tester, find.byKey(const PageStorageKey('connection-details')));
      expect(find.text('Dernier échange sécurisé'), findsOneWidget);
    });

    for (final television in [false, true]) {
      testWidgets('a device that carries AmneziaWG is never asked to remove '
          'it (television: $television)', (tester) async {
        final h = await _amneziaHarness(
          profiles: {VpnProtocol.amneziaWg, VpnProtocol.wireGuard},
        );
        await _showProtocolOptions(
          tester,
          h.controller,
          television: television,
        );
        expect(h.controller.hasAmneziaProfile, isTrue);
        expect(h.controller.canChangeLocation, isTrue);
        expect(remove, findsNothing);
        expect(find.textContaining('Retirer'), findsNothing);
        expect(find.textContaining('retirez'), findsNothing);
        expect(h.api.revokedAmnezia, isEmpty);
      });
    }

    testWidgets('after a revocation only explicit consent renews the key', (
      tester,
    ) async {
      final h = await _amneziaHarness();
      h.api.enrolmentFailure = const ApiException(
        statusCode: 409,
        errorCode: 'device_identity_revoked',
      );
      await h.controller.connect();
      h.api.enrolmentFailure = null;
      expect(h.controller.amneziaRenewalRequired, isTrue);
      await _showProtocolOptions(tester, h.controller);
      await tap(tester, connect);
      expect(find.text('Renouveler l’identité AmneziaWG ?'), findsOneWidget);
      await tap(tester, cancel);
      expect(h.tunnel.clearedAmnezia, isEmpty);
      expect(h.tunnel.amneziaConnections, isEmpty);
      await tap(tester, connect);
      await tester.tap(confirm);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(h.tunnel.amneziaConnections, hasLength(1));
      expect(h.tunnel.clearedAmnezia, hasLength(1));
    });

    testWidgets('the options fit large RTL text', (tester) async {
      final h = await _amneziaHarness(profiles: {VpnProtocol.amneziaWg});
      await _showProtocolOptions(
        tester,
        h.controller,
        locale: const Locale('ar'),
        textScale: 2,
        width: 320,
      );
      expect(_protocolTile(tester, 'amneziawg').selected, isTrue);
      expect(remove, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
