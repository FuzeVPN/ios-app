part of '../app_controller_test.dart';

class _Lieux9Api extends _PlacesApi {
  _Lieux9Api(super.cloud, super.places);

  final gate = DelayedHttpOpening();

  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) async {
    await gate.sendWith((client) async {
      await client.registerDevice(
        token: token,
        name: name,
        publicKey: publicKey,
        locationId: locationId,
      );
    });
    throw StateError('The HTTP request was expected to be aborted');
  }
}

void audit9LieuxTests() {
  group('audit9 lieux', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });

    const target = Location(
      id: 'frankfurt-01',
      city: 'Frankfurt',
      countryCode: 'DE',
      displayName: 'Frankfurt 1',
      supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.openVpn},
      p2pAllowed: true,
    );
    const wireGuardOnly = Location(
      id: 'frankfurt-01',
      city: 'Frankfurt',
      countryCode: 'DE',
      displayName: 'Frankfurt 1',
      supportedProtocols: {VpnProtocol.wireGuard},
      p2pAllowed: true,
    );

    for (final concurrent in [false, true]) {
      test(
        'P2P withdrawn in capabilities, concurrent failed refresh=$concurrent',
        () async {
          final h = await _moveHarness(
            _MoveApi(),
            profiles: {VpnProtocol.wireGuard, VpnProtocol.amneziaWg},
            preference: ProtocolPreference.wireGuard,
          );
          await h.controller.selectLocation(_frankfurt02);
          h.api.locationsResult = [target, _frankfurt02];
          await h.controller.refreshLocations();
          final reading = Completer<void>();
          final finish = Completer<void>();
          h.api.hooks['locations'] = () async {
            h.api.hooks.remove('locations');
            reading.complete();
            await finish.future;
          };
          final moving = h.controller.changeLocationAndConnect(
            target,
            requireP2p: true,
          );
          await reading.future.timeout(const Duration(seconds: 5));
          if (concurrent) {
            h.api.locationsFailure = const ApiNetworkException(stage: 'http');
            await h.controller.refreshLocations();
            h.api.locationsFailure = null;
          }
          // The only successful reply since the user confirmed now says false.
          h.api.locationsResult = [_frankfurt, _frankfurt02];
          finish.complete();
          await moving;
          expect(
            (
              h.api.revokedAmnezia.length,
              h.api.registerDeviceCalls.length,
              h.tunnel.wireGuardConnections.length,
            ),
            (0, 0, 0),
          );
          expect(h.controller.notice?.titleKey, 'locations.filterP2p');
        },
      );
    }

    for (final offered in [true, false]) {
      test('OpenVPN offered at capability refresh=$offered', () async {
        final api = _MoveApi(
          openVpnExpiresAt: DateTime.now().add(const Duration(minutes: 2)),
        );
        final h = await _moveHarness(
          api,
          profiles: {
            VpnProtocol.wireGuard,
            VpnProtocol.amneziaWg,
            VpnProtocol.openVpn,
          },
          preference: ProtocolPreference.openVpn,
        );
        await h.controller.selectLocation(_frankfurt02);
        api.locationsResult = [target, _frankfurt02];
        await h.controller.refreshLocations();
        api.locationsResult = [offered ? target : wireGuardOnly, _frankfurt02];
        if (!offered) {
          api.createOpenVpnFailure = const ApiException(
            statusCode: 503,
            errorCode: 'node_unavailable',
          );
        }
        await h.controller.changeLocationAndConnect(target);
        expect(
          h.controller.locations.first.supports(VpnProtocol.openVpn),
          offered,
        );
        final mutations = (
          api.revokedAmnezia.length,
          api.revokeOpenVpnProfileIds.length,
          api.registerDeviceCalls.length,
          api.createOpenVpnCalls.length,
        );
        expect(
          (mutations, api.location, h.tunnel.openVpnConnections.length),
          offered
              ? ((1, 1, 1, 1), target.id, 1)
              : ((0, 0, 0, 0), _frankfurt02.id, 0),
        );
      });
    }

    for (final early in [true, false]) {
      test(
        'P2P lost before any registration write, early=$early, then relaunch',
        () async {
          const source = 'frankfurt-01';
          const destination = 'frankfurt-02';
          final app = _PlacesApp(ProtocolPreference.wireGuard);
          addTearDown(app.close);
          app.cloud.limit = 2;
          app.cloud.afterRequest['register'] = () async =>
              throw const ApiNetworkException(stage: 'http');
          await app.open();
          expect(app.cloud.only.location, source);
          expect(app.handset.device, isNull);
          expect(app.handset.firstRegistrations['user-a']?.$2.id, source);
          app.close();
          app.hide(source);
          const choice = Location(
            id: destination,
            city: 'Frankfurt',
            countryCode: 'DE',
            displayName: 'Frankfurt 2',
            supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.openVpn},
            p2pAllowed: true,
          );
          final api = _Lieux9Api(app.cloud, app.places)
            ..profilesByToken['session-a'] = _profile('user-a')
            ..locationsResult = [_frankfurt, choice];
          final tunnel = _HandsetTunnel(app.handset, app.cloud);
          final mid = _controller(
            api: api,
            store: _HandsetStore(app.handset)
              ..storedSession = _session('session-a'),
            preferences: app.preferences,
            tunnel: tunnel,
          );
          await mid.initialize();
          await app.settle();
          expect(mid.selectedLocation?.id, source);
          expect(mid.locations.single.p2pAllowed, isTrue);
          void withdraw() => api.locationsResult = [_frankfurt, _frankfurt02];
          if (early) withdraw();
          final changing = mid.changeLocationAndConnect(
            choice,
            requireP2p: true,
          );
          if (!early) {
            await api.gate.opening.future.timeout(const Duration(seconds: 5));
            withdraw();
            await mid.refreshLocations();
            api.gate.opened.complete();
          }
          await changing;
          expect(mid.notice?.titleKey, 'locations.filterP2p');
          expect(api.gate.bytes, 0);
          expect(api.gate.requestsClosed, 0);
          expect(app.cloud.only.location, source);
          final pending = app.handset.firstRegistrations['user-a']?.$2.id;
          mid.dispose();
          await tunnel.close();
          // No new user choice, permission request or tap.
          await app.open();
          expect(app.controller.locations.single.p2pAllowed, isFalse);
          expect(
            (pending, app.cloud.only.location, app.cloud.count('register')),
            (source, source, 1),
          );
        },
      );
    }

    for (final listed in [true, false]) {
      test(
        'migration confirmed after startup, target listed=$listed',
        () async {
          final release = Completer<void>();
          final h = await _restoredHarness(
            events: [],
            migrationDelay: (_) => release.future,
            preferences: _FakePreferences()
              ..selectedLocation = _frankfurt02.id
              ..selectedProtocol = 'openvpn',
            prepare: (api, store, tunnel) {
              store.migrations['user-a/device-current'] = _locationMigration(
                status: LocationMigrationStatus.draining,
              );
              api.locationsResult = [_frankfurt, if (listed) _frankfurt02];
              api.listDeviceResults.add(
                _devices('device-current', openVpn: true),
              );
              api.deviceListResult = _devices(
                'device-current',
                location: _frankfurt02,
                openVpn: true,
              );
              api.migrationPollResults.add(
                _locationMigration(status: LocationMigrationStatus.ready),
              );
            },
          );
          addTearDown(h.close);
          expect(h.controller.isLocationMigrationPending, isTrue);
          release.complete();
          await pumpEventQueue();
          expect(h.controller.locationMigration, isNull);
          expect(h.controller.activeDeviceLocation?.id, _frankfurt02.id);
          expect(
            (
              h.controller.selectedLocation?.id,
              h.controller.selectedLocationUnlisted,
            ),
            (_frankfurt02.id, !listed),
          );
        },
      );
    }
  });
  for (final redraw in [true, false]) {
    testWidgets('audit9 lieux favorite double tap, redraw=$redraw', (
      tester,
    ) async {
      final preferences = _FavoritesPreferences();
      final h = await _signedInHarness(withPreferences: preferences);
      addTearDown(h.close);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          theme: FuzeVpnTheme.light(),
          localizationsDelegates: AppLocalizationDelegates.all,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LocationsPage(
              controller: h.controller,
              onLocationSelected: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('locations-search')),
        'Frankfurt',
      );
      await tester.pumpAndSettle();
      final star = find.byKey(const ValueKey('favorite-location-frankfurt-01'));
      await tester.ensureVisible(star);
      await tester.pumpAndSettle();
      preferences.writeGate = Completer<void>();
      await tester.tap(star);
      expect(h.controller.favoritesSaving, isTrue);
      if (redraw) await tester.pump();
      await tester.tap(star);
      preferences.writeGate!.complete();
      await tester.pumpAndSettle();
      expect(h.controller.favoritesSaving, isFalse);
      expect(
        (preferences.writes.length, preferences.saved.contains(_frankfurt.id)),
        (1, true),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}
