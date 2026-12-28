part of '../app_controller_test.dart';

void audit10Lieux() {
  group('audit10 lieux', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });
    const first = 'frankfurt-01';
    const second = 'frankfurt-02';
    const firstWg = Location(
      id: first,
      city: 'Frankfurt',
      countryCode: 'DE',
      displayName: 'Frankfurt 1',
      supportedProtocols: {VpnProtocol.wireGuard},
    );
    const choice = Location(
      id: second,
      city: 'Frankfurt',
      countryCode: 'DE',
      displayName: 'Frankfurt 2',
      supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.openVpn},
      p2pAllowed: true,
    );
    for (final offered in [true, false]) {
      test(
        'saved target, ordinary Connect, OpenVPN offered=$offered',
        () async {
          final api = _MoveApi(
            openVpnExpiresAt: DateTime.now().add(const Duration(minutes: 2)),
          );
          final h = await _moveHarness(
            api,
            profiles: VpnProtocol.values.toSet(),
            preference: ProtocolPreference.openVpn,
          );
          expect(h.controller.selectedLocation?.id, first);
          expect(h.controller.activeDeviceLocation?.id, second);
          api.locationsResult = [offered ? _frankfurt : firstWg, _frankfurt02];
          if (!offered) {
            api.createOpenVpnFailure = const ApiException(
              statusCode: 503,
              errorCode: 'node_unavailable',
            );
          }
          await h.controller.connect();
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
          expect((
            mutations,
            api.location,
            h.tunnel.openVpnConnections.length,
          ), offered ? ((1, 1, 1, 1), first, 1) : ((0, 0, 0, 0), second, 0));
        },
      );
    }
    Future<_PlacesApp> unanswered() async {
      final app = _PlacesApp(ProtocolPreference.wireGuard);
      addTearDown(app.close);
      app.cloud.limit = 2;
      app.cloud.afterRequest['register'] = () async =>
          throw const ApiNetworkException(stage: 'http');
      await app.open();
      expect(app.cloud.only.location, first);
      expect(app.handset.device, isNull);
      expect(app.handset.firstRegistrations['user-a']?.$2.id, first);
      app.close();
      app.hide(first);
      await app.open();
      return app;
    }

    for (final refresh in [true, false]) {
      test(
        'withdrawn P2P before marker, refresh without a tap=$refresh',
        () async {
          final app = await unanswered();
          app.api.locationsResult = [_frankfurt, choice];
          await app.controller.refreshLocations();
          expect(app.controller.locations.single.p2pAllowed, isTrue);
          app.api.locationsResult = [_frankfurt, _frankfurt02];
          await app.controller.changeLocationAndConnect(
            choice,
            requireP2p: true,
          );
          expect(app.controller.notice?.titleKey, 'locations.filterP2p');
          expect(app.handset.firstRegistrations['user-a']?.$2.id, first);
          expect(app.cloud.only.location, first);
          if (refresh) {
            await app.controller.refreshLocations();
            await app.settle();
          }
          expect(
            (app.cloud.only.location, app.cloud.count('register')),
            (first, 1),
          );
        },
      );
    }
    for (final cancel in [true, false]) {
      test(
        'cancel before any device change, cancel=$cancel, app resume',
        () async {
          final app = await unanswered();
          app.places.catalogueGate = Completer<void>();
          final attempt = app.controller.changeLocationAndConnect(
            app.location(second),
          );
          await app.settle();
          expect(app.controller.canCancelConnectionAttempt, isTrue);
          expect(app.cloud.count('register'), 1);
          if (cancel) await app.controller.cancelConnectionAttempt();
          app.places.catalogueGate!.complete();
          await attempt;
          await app.settle();
          final before = (app.cloud.only.location, app.cloud.count('register'));
          await app.comeBack();
          final calls = (app.cloud.only.location, app.cloud.count('register'));
          if (cancel) {
            expect(
              (before, calls, app.tunnel.starts.length),
              ((first, 1), (first, 1), 0),
            );
          } else {
            expect(app.cloud.only.location, second);
            expect(app.controller.isConnected, isTrue);
          }
        },
      );
    }
    for (final mode in ['success', 'empty', 'prior']) {
      test(
        'migration finished on restart, catalogue or preference=$mode',
        () async {
          final release = Completer<void>();
          final h = await _restoredHarness(
            events: [],
            migrationDelay: (_) => release.future,
            preferences: _FakePreferences()
              ..selectedLocation = mode == 'prior' ? first : second
              ..selectedProtocol = 'openvpn',
            prepare: (api, store, tunnel) {
              store.migrations['user-a/device-current'] = _locationMigration(
                status: LocationMigrationStatus.draining,
              );
              api.locationsResult = [if (mode != 'empty') _frankfurt];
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
          expect(h.controller.activeDeviceLocation?.id, second);
          expect(
            (
              h.controller.selectedLocation?.id,
              h.controller.selectedLocationUnlisted,
            ),
            (second, true),
          );
        },
      );
    }
    for (final byPoll in [false, true]) {
      test(
        'ready by poll=$byPoll before process loss keeps its state at next startup',
        () async {
          final h = await _restoredHarness(
            events: [],
            migrationDelay: (_) async {},
            prepare: (api, store, tunnel) {
              api.locationsResult = [_frankfurt, _frankfurt02];
              api.deviceListResult = _devices('device-current', openVpn: true);
              api.migrationStartResult = _locationMigration(
                status: byPoll
                    ? LocationMigrationStatus.draining
                    : LocationMigrationStatus.ready,
              );
              api.migrationPollResults.add(
                _locationMigration(status: LocationMigrationStatus.ready),
              );
            },
          );
          final verify = Completer<void>();
          var lists = 0;
          h.api.hooks['listDevices'] = () async {
            lists++;
            if (lists == 2) await verify.future;
          };
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          final move = h.controller.changeLocationAndConnect(_frankfurt02);
          await pumpEventQueue(times: 150);
          expect(h.api.startMigrationCalls, hasLength(1));
          expect(h.api.migrationPollCalls.length, byPoll ? 1 : 0);
          expect(lists, 2);
          final saved = h.store.migrations['user-a/device-current']?.status;
          await h.close();
          verify.complete();
          await move;
          final next = await _restoredHarness(
            events: [],
            withStore: h.store,
            migrationDelay: (_) async {},
            preferences: _FakePreferences()..selectedLocation = second,
            prepare: (api, store, tunnel) {
              api.locationsResult = [_frankfurt, _frankfurt02];
              api.deviceListResult = _devices(
                'device-current',
                location: _frankfurt02,
                openVpn: true,
              );
              api.getMigrationFailure = const ApiException(
                statusCode: 503,
                errorCode: 'server_error',
              );
            },
          );
          addTearDown(next.close);
          await pumpEventQueue(times: 150);
          expect(next.controller.activeDeviceLocation?.id, second);
          expect(
            (
              saved,
              next.controller.isLocationMigrationLocked,
              next.api.migrationPollCalls.length,
            ),
            (LocationMigrationStatus.ready, false, 0),
          );
        },
      );
    }
    for (final onResume in [false, true]) {
      test(
        'one transient migration read after stop, onResume=$onResume',
        () async {
          final waits = <Duration>[];
          var gets = 0;
          final h = await _restoredHarness(
            events: [],
            migrationDelay: (d) async => waits.add(d),
            prepare: (api, store, tunnel) {
              if (onResume) {
                tunnel.state = const VpnRuntimeState(
                  phase: VpnRuntimePhase.connected,
                  protocol: VpnProtocol.openVpn,
                );
              }
              store.migrations['user-a/device-current'] = _locationMigration(
                status: LocationMigrationStatus.draining,
              );
              api.listDeviceResults.add(
                _devices('device-current', openVpn: true),
              );
              api.deviceListResult = _devices(
                'device-current',
                location: _frankfurt02,
                openVpn: true,
              );
              api.hooks['getLocationMigration'] = () async {
                api.getMigrationFailure = (++gets == 1)
                    ? const ApiException(
                        statusCode: 503,
                        errorCode: 'server_error',
                        retryAfterSeconds: 3,
                      )
                    : null;
              };
              api.migrationPollResults.add(
                _locationMigration(status: LocationMigrationStatus.ready),
              );
            },
          );
          addTearDown(h.close);
          if (onResume) await h.controller.resumeLocationMigration();
          await pumpEventQueue(times: 150);
          expect(h.tunnel.disconnectCalls, onResume ? 1 : 0);
          expect(
            (
              gets,
              waits.contains(const Duration(seconds: 3)),
              h.controller.isLocationMigrationLocked,
            ),
            (2, true, false),
          );
        },
      );
    }
  });
}
