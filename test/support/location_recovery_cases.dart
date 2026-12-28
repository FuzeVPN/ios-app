part of '../app_controller_test.dart';

class _DelayedLocationReleaseApi extends _MoveApi {
  final request = DelayedHttpOpening();

  @override
  Future<void> revokeAmneziaProfile({
    required String token,
    required String deviceId,
  }) => request.sendWith(
    (api) => api.revokeAmneziaProfile(token: token, deviceId: deviceId),
  );
}

void locationRecoveryTests() {
  group('location recovery', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });

    const wireGuardOnly = Location(
      id: 'frankfurt-01',
      city: 'Frankfurt',
      countryCode: 'DE',
      displayName: 'Frankfurt 1',
      supportedProtocols: {VpnProtocol.wireGuard},
    );
    test(
      'a withdrawal during DELETE opening also blocks a second tap',
      () async {
        final api = _DelayedLocationReleaseApi();
        final h = await _moveHarness(
          api,
          profiles: VpnProtocol.values.toSet(),
          preference: ProtocolPreference.openVpn,
        );
        final connecting = h.controller.connect();
        await api.request.opening.future.timeout(const Duration(seconds: 5));
        api.locationsResult = [wireGuardOnly, _frankfurt02];
        await h.controller.refreshLocations();
        api.request.opened.complete();
        await connecting;
        await h.controller.connect();
        expect(api.request.requestsClosed, 0);
        expect(api.request.aborts, 1);
        expect(api.location, _frankfurt02.id);
        expect(api.profiles, VpnProtocol.values.toSet());
        expect(api.startMigrationCalls, isEmpty);
        expect(api.registerDeviceCalls, isEmpty);
        expect(h.tunnel.openVpnConnections, isEmpty);
        expect(
          h.controller.notice?.arguments['code'],
          'protocol_unavailable_at_location',
        );
      },
    );

    test(
      'a later failed refresh cannot mask the capability withdrawal',
      () async {
        final h = await _moveHarness(
          _MoveApi(),
          profiles: VpnProtocol.values.toSet(),
          preference: ProtocolPreference.openVpn,
        );
        final reading = Completer<void>();
        final release = Completer<void>();
        h.api.hooks['locations'] = () async {
          h.api.hooks.remove('locations');
          reading.complete();
          await release.future;
        };
        final attempt = h.controller.connect();
        await reading.future.timeout(const Duration(seconds: 5));
        h.api.locationsFailure = const ApiNetworkException(stage: 'http');
        await h.controller.refreshLocations();
        h.api.locationsFailure = null;
        h.api.locationsResult = [wireGuardOnly, _frankfurt02];
        release.complete();
        await attempt;
        expect(h.controller.selectedLocation, same(wireGuardOnly));
        expect(h.api.revokedAmnezia, isEmpty);
        expect(h.api.startMigrationCalls, isEmpty);
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.tunnel.openVpnConnections, isEmpty);
      },
    );

    test(
      'a cancelled destination needs a new explicit choice after refreshes',
      () async {
        final app = _PlacesApp(ProtocolPreference.wireGuard);
        addTearDown(app.close);
        app.cloud.limit = 2;
        app.cloud.afterRequest['register'] = () async =>
            throw const ApiNetworkException(stage: 'http');
        await app.open();
        final original = app.cloud.only.id;
        app.close();
        app.hide(_frankfurt.id);
        await app.open();
        final gate = app.places.catalogueGate = Completer<void>();
        final attempt = app.controller.changeLocationAndConnect(
          app.location(_frankfurt02.id),
        );
        await app.settle();
        await app.controller.cancelConnectionAttempt();
        gate.complete();
        await attempt;
        await app.controller.refreshDevices();
        await app.controller.refreshLocations();
        await app.comeBack();
        app.expectKept(_frankfurt.id);
        expect(app.cloud.count('register'), 1);
        expect(app.handset.device, isNull);
        expect(app.tunnel.starts, isEmpty);
        await app.controller.changeLocationAndConnect(
          app.location(_frankfurt02.id),
        );
        await app.settle();
        app.expectConnected(_frankfurt02.id, VpnProtocol.wireGuard);
        expect(app.handset.device, original);
        expect(app.cloud.only.location, _frankfurt02.id);
      },
    );

    for (final listed in [true, false]) {
      test(
        'ready at launch repairs the saved choice, listed=$listed',
        () async {
          final preferences = _FavoritesPreferences()
            ..selectedLocation = _frankfurt.id
            ..selectedProtocol = 'openvpn';
          final h = await _restoredHarness(
            events: [],
            preferences: preferences,
            prepare: (api, store, tunnel) {
              api.locationsResult = [_frankfurt, if (listed) _frankfurt02];
              api.deviceListResult = _devices(
                'device-current',
                location: _frankfurt02,
                openVpn: true,
              );
              api.deviceConfiguration = _wireGuardConfigurationFor(
                'device-current',
              );
              api.openVpnActivation = _openVpnActivation('device-current');
              store.migrations['user-a/device-current'] = _locationMigration(
                status: LocationMigrationStatus.ready,
              );
            },
          );
          addTearDown(h.close);
          expect(preferences.selectedLocation, _frankfurt02.id);
          expect(h.controller.selectedLocation?.id, _frankfurt02.id);
          expect(h.controller.selectedLocationUnlisted, !listed);
          expect(h.controller.isLocationMigrationLocked, isFalse);
          await h.controller.connect();
          expect(h.api.migrationPollCalls, isEmpty);
          expect(h.api.startMigrationCalls, isEmpty);
          expect(
            h.tunnel.openVpnConnections.single.location.id,
            _frankfurt02.id,
          );
        },
      );
    }

    test(
      'confirmation retries the preference that failed before the move',
      () async {
        final preferences = _FavoritesPreferences()
          ..selectedLocation = _frankfurt.id
          ..selectedProtocol = 'openvpn'
          ..failedChoices.add('location');
        final h = await _restoredHarness(
          events: [],
          preferences: preferences,
          migrationDelay: (_) async {},
          prepare: (api, store, tunnel) {
            api.locationsResult = [_frankfurt, _frankfurt02];
            api.deviceListResult = _devices('device-current', openVpn: true);
            api.deviceConfiguration = _wireGuardConfigurationFor(
              'device-current',
            );
            api.openVpnActivation = _openVpnActivation('device-current');
            api.migrationStartResult = _locationMigration(
              status: LocationMigrationStatus.draining,
            );
            api.migrationPollResults.add(
              _locationMigration(status: LocationMigrationStatus.ready),
            );
            api.hooks['getLocationMigration'] = () async {
              expect(preferences.selectedLocation, _frankfurt.id);
              preferences.failedChoices.clear();
              api.deviceListResult = _devices(
                'device-current',
                location: _frankfurt02,
                openVpn: true,
              );
            };
          },
        );
        addTearDown(h.close);
        await h.controller.changeLocationAndConnect(_frankfurt02);
        expect(preferences.choiceWrites, ['location', 'location']);
        expect(preferences.selectedLocation, _frankfurt02.id);
        expect(h.controller.selectedLocation?.id, _frankfurt02.id);
        expect(h.controller.notice, isNull);
        expect(h.controller.isLocationMigrationLocked, isFalse);
        expect(h.tunnel.openVpnConnections.single.location.id, _frankfurt02.id);
      },
    );

    test(
      'a temporary preference failure keeps a ready record to retry',
      () async {
        final preferences = _FavoritesPreferences()
          ..selectedLocation = _frankfurt.id
          ..failedChoices.add('location');
        final h = await _restoredHarness(
          events: [],
          preferences: preferences,
          migrationDelay: (_) async {},
          prepare: (api, store, tunnel) {
            api.locationsResult = [_frankfurt, _frankfurt02];
            api.deviceListResult = _devices(
              'device-current',
              location: _frankfurt02,
              openVpn: true,
            );
            store.migrations['user-a/device-current'] = _locationMigration(
              status: LocationMigrationStatus.ready,
            );
          },
        );
        addTearDown(h.close);
        expect(h.controller.selectedLocation?.id, _frankfurt02.id);
        expect(preferences.selectedLocation, _frankfurt.id);
        expect(h.store.migrations, hasLength(1));
        preferences.failedChoices.clear();
        await h.controller.resumeLocationMigration();
        expect(preferences.selectedLocation, _frankfurt02.id);
        expect(h.store.migrations, isEmpty);
        expect(h.controller.isLocationMigrationLocked, isFalse);
        expect(h.api.migrationPollCalls, isEmpty);
        expect(h.api.startMigrationCalls, isEmpty);
        expect(h.tunnel.disconnectCalls, 0);
      },
    );

    test(
      'a contradictory list after ready keeps only the final check',
      () async {
        final h = await _blockedMigrationHarness(migrationDelay: (_) async {});
        addTearDown(h.close);
        h.api.migrationPollResults.add(
          _locationMigration(status: LocationMigrationStatus.ready),
        );
        await h.controller.resumeLocationMigration();
        expect(h.controller.isLocationMigrationLocked, isTrue);
        expect(
          h.controller.locationMigration?.status,
          LocationMigrationStatus.ready,
        );
        expect(
          h.store.migrations.values.single.status,
          LocationMigrationStatus.ready,
        );
        expect(h.controller.selectedLocation?.id, _frankfurt.id);
        await h.controller.connect();
        expect(
          h.controller.notice?.arguments['code'],
          'location_migration_pending',
        );
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.tunnel.wireGuardConnections, isEmpty);
        h.api.deviceListResult = _devices(
          'device-current',
          location: _frankfurt02,
        );
        await h.controller.resumeLocationMigration();
        expect(h.controller.selectedLocation?.id, _frankfurt02.id);
        expect(h.controller.isLocationMigrationLocked, isFalse);
        expect(h.api.migrationPollCalls, hasLength(1));
        expect(h.api.startMigrationCalls, isEmpty);
      },
    );

    for (final confirms in [true, false]) {
      test(
        'a superseded final device list yields to the newer one, confirmed=$confirms',
        () async {
          final preferences = _FakePreferences()
            ..selectedLocation = _frankfurt.id;
          final entered = Completer<void>();
          final release = Completer<void>();
          final h = await _restoredHarness(
            events: [],
            preferences: preferences,
            migrationDelay: (_) async {},
            prepare: (api, store, _) {
              api.locationsResult = [_frankfurt, _frankfurt02];
              store.migrations['user-a/device-current'] = _locationMigration(
                status: LocationMigrationStatus.blocked,
              );
              api.migrationPollResults.add(
                _locationMigration(status: LocationMigrationStatus.ready),
              );
              api.hooks['getLocationMigration'] = () async {
                api.hooks['listDevices'] = () async {
                  api.hooks.remove('listDevices');
                  entered.complete();
                  await release.future;
                  api.listDeviceResults.add(
                    _devices(
                      'device-current',
                      location: confirms ? _frankfurt : _frankfurt02,
                    ),
                  );
                };
              };
            },
          );
          addTearDown(h.close);
          final resume = h.controller.resumeLocationMigration();
          await entered.future.timeout(const Duration(seconds: 5));
          final latest = confirms ? _frankfurt02 : _frankfurt;
          h.api.deviceListResult = _devices('device-current', location: latest);
          await h.controller.refreshDevices();
          expect(h.controller.currentDevice?.location?.id, latest.id);
          release.complete();
          await resume;
          expect(h.controller.currentDevice?.location?.id, latest.id);
          expect(preferences.selectedLocation, latest.id);
          expect(h.controller.selectedLocation?.id, latest.id);
          final expected = confirms ? null : LocationMigrationStatus.ready;
          expect(h.controller.locationMigration?.status, expected);
          expect(h.store.migrations['user-a/device-current']?.status, expected);
          expect(h.api.registerDeviceCalls, isEmpty);
        },
      );
    }

    test('a newer list can also supersede a queued preference write', () async {
      final preferences = _FavoritesPreferences()
        ..selectedLocation = _frankfurt.id;
      final h = await _restoredHarness(
        events: [],
        preferences: preferences,
        migrationDelay: (_) async {},
        prepare: (api, store, _) {
          api.locationsResult = [_frankfurt, _frankfurt02];
          store.migrations['user-a/device-current'] = _locationMigration(
            status: LocationMigrationStatus.blocked,
          );
          api.migrationPollResults.add(
            _locationMigration(status: LocationMigrationStatus.ready),
          );
        },
      );
      addTearDown(h.close);
      final gate = preferences.choiceGate = Completer<void>();
      final theme = h.controller.setThemeMode(ThemeMode.dark);
      h.api.deviceListResult = _devices(
        'device-current',
        location: _frankfurt02,
      );
      final resume = h.controller.resumeLocationMigration();
      await pumpEventQueue();
      expect(h.controller.currentDevice?.location?.id, _frankfurt02.id);
      expect(h.controller.isConnecting, isTrue);
      h.api.deviceListResult = _devices('device-current');
      await h.controller.refreshDevices();
      gate.complete();
      await Future.wait([theme, resume]);
      expect(preferences.choiceWrites, ['theme']);
      expect(preferences.selectedLocation, _frankfurt.id);
      expect(h.controller.selectedLocation?.id, _frankfurt.id);
      expect(
        h.controller.locationMigration?.status,
        LocationMigrationStatus.ready,
      );
      expect(h.store.migrations, hasLength(1));
    });

    for (final code in [
      'capacity_unavailable',
      'target_unavailable',
      'node_unavailable',
      'ipv6_unavailable',
    ]) {
      test('a 503 $code refuses the move without a repeated read', () async {
        final waits = <Duration>[];
        final h = await _blockedMigrationHarness(
          migrationDelay: (value) async => waits.add(value),
        );
        addTearDown(h.close);
        h.api.getMigrationFailure = ApiException(
          statusCode: 503,
          errorCode: code,
          retryAfterSeconds: 1,
        );
        await h.controller.resumeLocationMigration();
        expect(waits, isEmpty);
        expect(h.api.migrationPollCalls, hasLength(1));
        expect(h.controller.notice?.diagnosticCode, 'API-HTTP-503 · $code');
        expect(h.controller.isLocationMigrationLocked, isTrue);
        expect(h.api.startMigrationCalls, isEmpty);
        expect(h.tunnel.disconnectCalls, 0);
      });
    }

    for (final seconds in [30, 31]) {
      test('resuming a blocked move honours a retry of $seconds s', () async {
        final waits = <Duration>[];
        final h = await _blockedMigrationHarness(
          migrationDelay: (value) async => waits.add(value),
        );
        addTearDown(h.close);
        h.api.deviceListResult = _devices(
          'device-current',
          location: _frankfurt02,
        );
        h.api.hooks['getLocationMigration'] = () async {
          h.api.getMigrationFailure = waits.isEmpty
              ? ApiException(
                  statusCode: 429,
                  errorCode: 'rate_limited',
                  retryAfterSeconds: seconds,
                )
              : null;
        };
        h.api.migrationPollResults.add(
          _locationMigration(status: LocationMigrationStatus.ready),
        );
        await h.controller.resumeLocationMigration();
        expect(waits, seconds == 30 ? [const Duration(seconds: 30)] : isEmpty);
        expect(h.api.migrationPollCalls, hasLength(seconds == 30 ? 2 : 1));
        expect(h.controller.isLocationMigrationLocked, seconds > 30);
        expect(h.api.startMigrationCalls, isEmpty);
        expect(h.tunnel.disconnectCalls, 0);
        expect(h.tunnel.openVpnConnections, isEmpty);
        expect(h.tunnel.wireGuardConnections, isEmpty);
      });
    }
  });
}
