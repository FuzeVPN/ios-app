part of '../app_controller_test.dart';

class _Audit9BindingStore extends _HandsetStore {
  _Audit9BindingStore(super.handset, this.fail);
  final bool fail;
  int attempts = 0;

  @override
  Future<void> writeCurrentDeviceId({
    required String userId,
    required String deviceId,
  }) async {
    attempts++;
    if (fail && attempts == 1) {
      throw const NativeVpnException('secure_storage_write_failed');
    }
    await super.writeCurrentDeviceId(userId: userId, deviceId: deviceId);
  }
}

class _Audit9CacheTunnel extends _HandsetTunnel {
  _Audit9CacheTunnel(super.handset, super.cloud, this.fail);
  final bool fail;
  int cacheAttempts = 0;

  @override
  Future<void> cacheWireGuardProfile({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
    required String publicKey,
  }) async {
    cacheAttempts++;
    if (fail && cacheAttempts == 1) {
      throw const NativeVpnException('secure_storage_write_failed');
    }
    await super.cacheWireGuardProfile(
      accountId: accountId,
      configuration: configuration,
      location: location,
      publicKey: publicKey,
    );
  }
}

void audit9ConnexionTests() {
  group('audit9 connexion', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });

    for (final failure in ['none', 'binding', 'cache']) {
      test(
        'initial preparation joined by a tap, failed write = $failure',
        () async {
          final cloud = _Cloud();
          final handset = _Handset();
          final api = _CloudApi(cloud)
            ..profilesByToken['session-a'] = _profile('user-a')
            ..locationsResult = [_cloudLocation('frankfurt-01')];
          final tunnel = _Audit9CacheTunnel(handset, cloud, failure == 'cache');
          final store = _Audit9BindingStore(handset, failure == 'binding')
            ..storedSession = _session('session-a');
          final controller = _controller(
            api: api,
            store: store,
            preferences: _FakePreferences()
              ..selectedProtocol = ProtocolPreference.wireGuard.storageValue
              ..selectedLocation = 'frankfurt-01',
            tunnel: tunnel,
            migrationDelay: (_) async {},
          );
          addTearDown(() async {
            controller.dispose();
            await tunnel.close();
          });
          // The API has enrolled this key. No binding has reached the phone yet.
          final release = Completer<void>();
          cloud.afterRequest['register'] = () => release.future;
          await controller.initialize();
          await pumpEventQueue();
          expect(cloud.count('register'), 1);
          expect(handset.device, isNull);
          expect(controller.currentDeviceId, isNull);
          expect(controller.isSignedIn, isTrue);
          final tap = controller.connect();
          await pumpEventQueue();
          expect(controller.isConnecting, isTrue);
          expect(cloud.count('register'), 1);
          release.complete();
          await tap;
          await pumpEventQueue();
          expect(controller.isConnecting, isFalse);
          expect(cloud.devices, hasLength(1));
          final first = (
            persisted: handset.device,
            local: controller.currentDeviceId,
            started: tunnel.starts.length,
            phase: controller.tunnelState.phase,
            notice: controller.notice?.messageKey,
            writes: store.attempts,
            cached: tunnel.cacheAttempts,
          );
          if (failure == 'none') {
            expect(first.persisted, cloud.only.id);
            expect(first.local, cloud.only.id);
            expect(controller.isConnected, isTrue);
            expect(first.started, 1);
            expect(first.notice, isNull);
            return;
          }
          // A temporary storage error does not prevent the next ordinary tap.
          if (!controller.isConnected) {
            await controller.connect();
            await pumpEventQueue();
          }
          expect(controller.isConnected, isTrue, reason: 'first tap: $first');
          expect(handset.device, cloud.only.id);
          expect(cloud.devices, hasLength(1));
          expect(
            first.started > 0 ||
                first.notice != null ||
                first.phase == VpnRuntimePhase.error,
            isTrue,
            reason:
                'The original tap was not cancelled. No silent loss: $first',
          );
        },
      );
    }

    for (final delay in <int?>[null, 60]) {
      for (final tap in [false, true]) {
        test(
          'registration refused with 429 delay=$delay while waiting, joined tap = $tap',
          () async {
            final response = Completer<void>();
            final h = await _preparedHarness(
              preference: ProtocolPreference.wireGuard,
              prepare: (api, _) {
                api.hooks['registerDevice'] = () => response.future;
                api.registerDeviceFailure = ApiException(
                  statusCode: 429,
                  errorCode: 'rate_limited',
                  retryAfterSeconds: delay,
                );
              },
            );
            final pending = tap ? h.controller.connect() : Future<void>.value();
            await pumpEventQueue();
            expect(h.controller.isConnecting, tap);
            expect(h.api.registerDeviceCalls, isEmpty);
            final clock = Stopwatch()..start();
            response.complete();
            await pending;
            await pumpEventQueue();
            await h.controller.refreshDevices();
            await pumpEventQueue();
            expect(clock.elapsed, lessThan(const Duration(seconds: 60)));
            expect(h.tunnel.starts, isEmpty);
            expect(
              h.api.registerDeviceCalls,
              hasLength(1),
              reason: 'One logical enrolment, held for 60 seconds',
            );
            // A second explicit tap during that delay must not restart the
            // registration, even if a new request would now be accepted.
            if (tap) {
              expect(h.controller.notice, isNotNull);
              h.api.registerDeviceFailure = null;
              await h.controller.connect();
              await pumpEventQueue();
              expect(h.api.registerDeviceCalls, hasLength(1));
              expect(h.tunnel.starts, isEmpty);
              expect(h.controller.notice, isNotNull);
            }
          },
        );
      }
    }

    for (final delayedApply in [false, true]) {
      test('initial A processed after change to B = $delayedApply', () async {
        final first = Completer<void>();
        final pending = Completer<void>();
        Future<void> waitFirst() {
          pending.complete();
          return first.future;
        }

        final app = await _cloudApp(
          ProtocolPreference.wireGuard,
          prepare: (app) {
            (delayedApply
                    ? app.cloud.beforeRequest
                    : app.cloud.afterRequest)['register'] =
                waitFirst;
          },
        );
        expect(pending.isCompleted, isTrue);
        expect(app.handset.device, isNull);
        app.api.locationsResult = const [_frankfurt, _frankfurt02];
        await app.controller.refreshLocations();
        await app.settle();
        final toB = app.controller.changeLocationAndConnect(
          app.location('frankfurt-02'),
        );
        await app.settle();
        final snapshot = (
          local: app.controller.currentDevice?.location?.id,
          connected: app.controller.isConnected,
          remote: app.cloud.devices.values.firstOrNull?.location,
          api: app.cloud.requests.join(','),
        );
        first.complete();
        await toB;
        await app.settle();
        expect(app.cloud.devices, hasLength(1));
        expect(
          app.controller.isConnected,
          isTrue,
          reason: 'before release $snapshot, after ${app.cloud.requests}',
        );
        expect(app.controller.tunnelState.locationId, 'frankfurt-02');
        final serverAfter = app.cloud.only.location;
        final localAfter = app.controller.currentDevice?.location?.id;
        await app.stop();
        await app.tap();
        expect(
          (serverAfter, app.controller.isConnected),
          ('frankfurt-02', true),
          reason:
              'before release $snapshot, after local=$localAfter, after reconnect remote=${app.cloud.only.location}, ${app.cloud.requests}',
        );
      });
    }

    for (final beforeEvent in [false, true]) {
      testWidgets(
        'restoration screen stop after RPC, before preparing = $beforeEvent',
        (tester) async {
          final tunnel = _Audit9PendingOffline(beforeEvent);
          final h = await _restoredHarness(
            events: [],
            withTunnel: tunnel,
            withStore: _OfflineStore(),
            preferences: _FakePreferences()..selectedLocation = 'frankfurt-01',
            prepare: (api, _, _) {
              api.hooks['me'] = () async =>
                  throw const ApiNetworkException(stage: 'dns');
            },
          );
          try {
            expect(h.controller.offlinePreparedTarget, isNotNull);
            await tester.pumpWidget(
              FuzeVpnApp(controller: h.controller, autoInitialize: false),
            );
            await tester.pumpAndSettle();
            Future<void> tap(String key) async {
              final button = find.byKey(ValueKey(key));
              await tester.ensureVisible(button);
              await tester.pumpAndSettle();
              await tester.tap(button);
              await tester.pumpAndSettle();
            }

            await tap('restoration-connect-vpn');
            expect(tunnel.starts, hasLength(1));
            expect(h.controller.isConnecting, isTrue);
            expect(
              h.controller.presentedTunnelPhase,
              VpnRuntimePhase.preparing,
            );
            expect(
              h.controller.tunnelState.phase,
              beforeEvent ? VpnRuntimePhase.idle : VpnRuntimePhase.preparing,
            );
            await tap('restoration-disconnect-vpn');
            expect(h.controller.isConnecting, isFalse);
            tunnel.release.complete();
            await tester.pumpAndSettle();
            expect(
              (tunnel.disconnectCalls, h.controller.tunnelState.phase),
              (1, VpnRuntimePhase.idle),
              reason:
                  'Disconnect must supersede the native command already accepted.',
            );
          } finally {
            if (!tunnel.release.isCompleted) tunnel.release.complete();
            await tester.pumpWidget(const SizedBox.shrink());
            await h.close();
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }
  });
}

/// Models the gap in TunnelConnection.swift between commands.supersede()
/// and publish("preparing"). A native disconnect supersedes the pending call.
class _Audit9PendingOffline extends _OfflineTunnel {
  _Audit9PendingOffline(this.beforeEvent);
  final bool beforeEvent;
  final release = Completer<void>();
  @override
  Future<void> connectPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required ProtocolPreference preference,
  }) async {
    starts.add((accountId, deviceId, locationId, preference));
    const preparing = VpnRuntimeState(
      phase: VpnRuntimePhase.preparing,
      protocol: VpnProtocol.wireGuard,
    );
    if (!beforeEvent) emitState(preparing);
    await release.future;
    if (disconnectCalls != 0) {
      throw const NativeVpnException('session_operation_cancelled');
    }
    if (beforeEvent) emitState(preparing);
    emitState(
      VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        locationId: locationId,
      ),
    );
  }
}
