part of '../app_controller_test.dart';

void audit10Picker() {
  final variant = TargetPlatformVariant.only(TargetPlatform.iOS);
  const target = Location(
    id: 'madrid-01',
    city: 'Madrid',
    countryCode: 'ES',
    displayName: 'Madrid 1',
    supportedProtocols: {VpnProtocol.wireGuard},
  );
  Finder key(String k) => find.byKey(ValueKey(k));
  Future<void> tap(WidgetTester t, String k) async {
    final item = key(k);
    await t.ensureVisible(item);
    await t.pumpAndSettle();
    expect(item.hitTestable(), findsOneWidget);
    await t.tap(item);
    await t.pumpAndSettle();
  }

  Future<void> mount(WidgetTester t, VpnAppController controller) async {
    t.view.physicalSize = const Size(393, 852);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        theme: FuzeVpnTheme.light(),
        localizationsDelegates: AppLocalizationDelegates.all,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: LocationsPage(
            controller: controller,
            onLocationSelected: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  for (final prepared in [false, true]) {
    for (final withdraw in [false, true]) {
      testWidgets(
        'audit10 picker availability withdrawn in dialog $withdraw prepared=$prepared',
        (t) async {
          final api =
              (prepared
                    ? (_PreparedApi()..profiles.add(VpnProtocol.wireGuard))
                    : _StealthApi())
                ..locationsResult = [_frankfurt, target]
                ..profilesByToken['session-a'] = _profile('user-a')
                ..deviceListResult = _devices('device-current')
                ..deviceConfiguration = _wireGuardConfigurationFor(
                  'device-current',
                )
                ..availabilityAnswer = _stealthOffered(
                  locations: [_frankfurt.id, target.id],
                );
          final tunnel = (prepared ? _PreparedTunnel() : _StealthTunnel())
            ..state = VpnRuntimeState(
              phase: VpnRuntimePhase.connected,
              protocol: VpnProtocol.wireGuard,
              locationId: _frankfurt.id,
              transport: VpnTransport.stealth,
            );
          final controller = _controller(
            api: api,
            store: _FakeSessionStore()
              ..storedSession = _session('session-a')
              ..deviceIds['user-a'] = 'device-current',
            preferences: _FakePreferences()
              ..selectedProtocol = 'stealth'
              ..selectedLocation = _frankfurt.id,
            tunnel: tunnel,
          );
          await controller.initialize();
          await mount(t, controller);
          expect(controller.isStealthLocation(target), isTrue);
          expect(controller.isConnected, isTrue);
          await tap(t, 'select-country-ES');
          expect(key('location-change-dialog'), findsOneWidget);
          controller.onAppPaused();
          if (withdraw) {
            api.availabilityAnswer = const StealthAvailability.unavailable();
          }
          await controller.onAppResumed();
          await t.pumpAndSettle();
          expect(controller.isStealthLocation(target), !withdraw);
          expect(controller.canChangeLocation, isTrue);
          if (key('location-change-confirm').evaluate().isNotEmpty) {
            await tap(t, 'location-change-confirm');
          }
          final observed = (
            tunnel.disconnectCalls,
            api.registerDeviceCalls.length,
            controller.selectedLocation?.id,
            tunnel.transportConnections.length,
            controller.tunnelState.messageCode,
          );
          debugPrint('audit10 picker withdraw=$withdraw $observed');
          await t.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          await tunnel.close();
          expect(observed.$1, withdraw ? 0 : 1, reason: '$observed');
          if (withdraw) expect(observed.$3, _frankfurt.id);
        },
        variant: variant,
      );
    }
  }
  for (final (stored, native) in const [
    ('wireguard', VpnProtocol.wireGuard),
    ('openvpn', VpnProtocol.wireGuard),
    ('wireguard', VpnProtocol.openVpn),
    ('openvpn', VpnProtocol.openVpn),
  ]) {
    testWidgets(
      'audit10 picker compatibility stored=$stored active=${native.name}',
      (t) async {
        final h = await _restoredHarness(
          events: [],
          preferences: _FakePreferences()
            ..selectedProtocol = stored
            ..selectedLocation = _frankfurt.id,
          prepare: (api, store, tunnel) {
            api.locationsResult = [_frankfurt, target];
            api.deviceListResult = _devices(
              'device-current',
              openVpn: native == VpnProtocol.openVpn,
            );
            tunnel.state = VpnRuntimeState(
              phase: VpnRuntimePhase.connected,
              protocol: native,
              locationId: _frankfurt.id,
            );
          },
        );
        await mount(t, h.controller);
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.protocolPreference.storageValue, stored);
        expect(h.controller.canChangeLocation, isTrue);
        final selectable =
            t.widget<InkWell>(key('select-country-ES')).onTap != null;
        if (selectable) {
          await tap(t, 'select-country-ES');
          await tap(t, 'location-change-confirm');
        }
        final observed = (
          selectable,
          h.tunnel.disconnectCalls,
          h.controller.notice?.arguments['code'],
          h.controller.selectedLocation?.id,
        );
        debugPrint('audit10 picker stored=$stored active=$native $observed');
        await t.pumpWidget(const SizedBox.shrink());
        await h.close();
        expect(selectable, stored == 'wireguard', reason: '$observed');
      },
      variant: variant,
    );
  }
  for (final redraw in [false, true]) {
    testWidgets('audit10 picker favorite stored before frame redraw=$redraw', (
      t,
    ) async {
      final p = _FavoritesPreferences();
      final h = await _signedInHarness(withPreferences: p);
      addTearDown(h.close);
      await mount(t, h.controller);
      await t.enterText(key('locations-search'), 'Frankfurt');
      await t.pumpAndSettle();
      final star = key('favorite-location-frankfurt-01');
      await t.ensureVisible(star);
      await t.pumpAndSettle();
      final first = t.widget<IconButton>(star).tooltip;
      await t.tap(star);
      expect(p.writes, hasLength(1));
      expect(h.controller.favoritesSaving, isFalse);
      if (redraw) await t.pump();
      expect(t.widget<IconButton>(star).tooltip == first, !redraw);
      await t.tap(star);
      await t.pumpAndSettle();
      expect((
        p.writes.length,
        p.saved.contains(_frankfurt.id),
      ), redraw ? (2, false) : (1, true));
      await t.pumpWidget(const SizedBox.shrink());
    }, variant: variant);
  }
}
