part of '../app_controller_test.dart';

/// The native and API capabilities ship together in the Android build.
/// Use one logical device, with a quota of one, for both enrolment directions.
class _PreparedApi extends _StealthApi with _AmneziaApiSupport {
  final entriesRequestedWithActiveWireGuard = <bool>[];

  @override
  Future<StealthEntries> stealthEntries({
    required String token,
    required String deviceId,
    required List<String> transports,
    required StealthEngineVersion engineVersion,
  }) {
    entriesRequestedWithActiveWireGuard.add(
      deviceId == 'device-current' && profiles.contains(VpnProtocol.wireGuard),
    );
    return super.stealthEntries(
      token: token,
      deviceId: deviceId,
      transports: transports,
      engineVersion: engineVersion,
    );
  }
}

class _PreparedTunnel extends _StealthTunnel
    with _AmneziaTunnelSupport
    implements PreparedVpnGateway {
  final cachedKeys = <(String, String, String, VpnProtocol), String>{};
  final starts = <(String, String, String, ProtocolPreference)>[];

  @override
  Future<void> cacheWireGuardProfile({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
    required String publicKey,
  }) async {
    cachedKeys[(
          accountId,
          configuration.deviceId,
          location.id,
          VpnProtocol.wireGuard,
        )] =
        publicKey;
  }

  @override
  Future<void> cacheAmneziaProfile({
    required String accountId,
    required AmneziaProfile profile,
    required Location location,
    required String publicKey,
  }) async {
    if (hooks.containsKey('cacheAmneziaProfile')) {
      await pause('cacheAmneziaProfile');
    }
    cachedKeys[(
          accountId,
          profile.deviceId,
          location.id,
          VpnProtocol.amneziaWg,
        )] =
        publicKey;
  }

  @override
  Future<bool> hasCachedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  }) async =>
      cachedKeys[(
        accountId,
        deviceId,
        locationId,
        amnezia ? VpnProtocol.amneziaWg : VpnProtocol.wireGuard,
      )] ==
      (amnezia ? amneziaKey : wireGuardPublicKey);

  @override
  Future<void> discardPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  }) async {
    cachedKeys.remove((
      accountId,
      deviceId,
      locationId,
      amnezia ? VpnProtocol.amneziaWg : VpnProtocol.wireGuard,
    ));
  }

  @override
  Future<void> connectPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required ProtocolPreference preference,
  }) async {
    starts.add((accountId, deviceId, locationId, preference));
    if (preference == ProtocolPreference.stealth &&
        (cacheDevice != deviceId || cache?.locationId != locationId)) {
      throw const NativeVpnException('stealth_entries_unavailable');
    }
    await _answerStart(cachedFailure);
  }
}

typedef _PreparedHarness = ({
  VpnAppController controller,
  _PreparedApi api,
  _PreparedTunnel tunnel,
  _FakeSessionStore store,
});

Future<_PreparedHarness> _preparedHarness({
  Set<VpnProtocol> profiles = const {},
  ProtocolPreference? preference,
  UserProfile? profile,
  bool signIn = false,
  NativeVpnException? readFailure,
  void Function(_PreparedApi, _PreparedTunnel)? prepare,
}) async {
  final api = _PreparedApi()
    ..profilesByToken['session-a'] = profile ?? _profile('user-a')
    ..locationsResult = [_amneziaLocation(), _frankfurt02]
    ..deviceConfiguration = _wireGuardConfigurationFor('device-current')
    ..profiles.addAll(profiles)
    ..updateDevices();
  final store = _FakeSessionStore()..readFailure = readFailure;
  if (!signIn) store.storedSession = _session('session-a');
  if (profiles.isNotEmpty) store.deviceIds['user-a'] = 'device-current';
  final tunnel = _PreparedTunnel();
  prepare?.call(api, tunnel);
  final controller = _controller(
    api: api,
    store: store,
    preferences: _FakePreferences()
      ..selectedLocation = _frankfurt.id
      ..selectedProtocol = preference?.storageValue,
    tunnel: tunnel,
    migrationDelay: (_) async {},
  );
  addTearDown(() async {
    controller.dispose();
    await tunnel.close();
  });
  await controller.initialize();
  if (signIn) {
    expect(
      await controller.signIn(email: 'client@example.test', password: 'secret'),
      isTrue,
    );
  }
  await pumpEventQueue();
  return (controller: controller, api: api, tunnel: tunnel, store: store);
}

void preparedProfilesControllerTests() {
  const wg = VpnProtocol.wireGuard;
  const awg = VpnProtocol.amneziaWg;
  const device = 'device-current';
  const account = 'user-a';
  const target = 'frankfurt-01';

  void expectProvisioned(_PreparedHarness h) {
    expect(h.store.deviceIds[account], device);
    expect(h.controller.currentDeviceId, device);
    expect(h.controller.selectedLocation?.id, target);
    expect(h.api.profiles, {wg, awg});
    expect(h.api.deviceListResult.devices.single.deviceId, device);
    expect(h.api.createdAmnezia, isEmpty);
    expect(h.api.createOpenVpnCalls, isEmpty);
    expect(h.api.startMigrationCalls, isEmpty);
    expect(h.api.revokeDeviceIds, isEmpty);
    expect(h.tunnel.cachedKeys, {
      (account, device, target, wg): h.tunnel.wireGuardPublicKey,
      (account, device, target, awg): h.tunnel.amneziaKey,
    });
    expect(h.tunnel.amneziaKey, isNot(h.tunnel.wireGuardPublicKey));
    expect(h.api.entriesRequests, [device]);
    expect(h.api.entriesRequestedWithActiveWireGuard, [true]);
    expect(h.tunnel.imports, ['$device/$target/198.51.100.10:51820']);
  }

  void expectNoTunnel(_PreparedHarness h) {
    expect(h.tunnel.permissionCalls, 0);
    expect(h.tunnel.preparedTunnelRequests, isEmpty);
    expect(h.tunnel.starts, isEmpty);
    expect(h.tunnel.cachedConnections, isEmpty);
    expect(h.tunnel.transportConnections, isEmpty);
    expect(h.tunnel.wireGuardConnections, isEmpty);
    expect(h.tunnel.amneziaConnections, isEmpty);
    expect(h.tunnel.openVpnConnections, isEmpty);
  }

  group('Prepared profiles', () {
    for (final leave in [false, true]) {
      test(
        'session retry prepares only a current admission (leave=$leave)',
        () async {
          final h = await _preparedHarness(
            profiles: {wg},
            readFailure: const NativeVpnException('secure_storage_read_failed'),
          );
          await h.controller.retryAccountRestoration();
          expect(h.controller.hasPendingAccountRestoration, isTrue);
          final reading = Completer<void>();
          final release = Completer<void>();
          h.store.readFailure = null;
          h.store.hooks['readSession'] = () {
            reading.complete();
            return release.future;
          };
          final retry = h.controller.retryAccountRestoration();
          await reading.future;
          await h.controller.retryAccountRestoration();
          expect(h.api.availabilityCalls, 0);
          expect(h.tunnel.cachedKeys, isEmpty);
          if (leave) await h.controller.signOut();
          release.complete();
          await retry;
          await pumpEventQueue();
          expect(h.controller.isSignedIn, !leave);
          expect(h.api.availabilityCalls, leave ? 0 : 1);
          if (leave) {
            expect(h.tunnel.cachedKeys, isEmpty);
          } else {
            expectProvisioned(h);
          }
          expectNoTunnel(h);
        },
      );
    }

    for (final signIn in [false, true]) {
      test(
        'prepares on account activation before a tap (signIn=$signIn)',
        () async {
          final h = await _preparedHarness(signIn: signIn);
          expect(h.controller.protocolPreference, ProtocolPreference.automatic);
          final creation = h.api.registerDeviceCalls.single;
          expect(creation.locationId, target);
          expect(creation.publicKey, h.tunnel.wireGuardPublicKey);
          expect(h.api.attachedAmnezia, [
            ('session-a', device, h.tunnel.amneziaKey, false),
          ]);
          expectProvisioned(h);
          expectNoTunnel(h);
        },
      );
    }

    for (final initial in [
      {wg},
      {awg},
      {wg, awg},
    ]) {
      test('a guest at quota reuses the device holding $initial', () async {
        final h = await _preparedHarness(
          profiles: initial,
          profile: const UserProfile(userId: account, identityKind: 'guest'),
        );
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.api.attachedWireGuard, [
          ('session-a', device, h.tunnel.wireGuardPublicKey, true),
        ]);
        expectProvisioned(h);
        expectNoTunnel(h);
      });
    }

    test('an ineligible account creates neither keys nor profiles', () async {
      final h = await _preparedHarness(
        profile: const UserProfile(userId: account, canUseVpn: false),
      );
      expect(h.api.registerDeviceCalls, isEmpty);
      expect(h.api.createdAmnezia, isEmpty);
      expect(h.api.entriesRequests, isEmpty);
      expect(h.tunnel.cachedKeys, isEmpty);
      expect(h.tunnel.wireGuardKeyAccounts, isEmpty);
      expect(h.tunnel.amneziaKeyAccounts, isEmpty);
      expectNoTunnel(h);
    });

    test(
      'a missing local device at quota never adopts a different one',
      () async {
        final h = await _preparedHarness(
          prepare: (api, _) {
            api.deviceListResult = DeviceList(
              limit: 1,
              devices: _devices('another-device').devices,
            );
          },
        );
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.api.attachedWireGuard, isEmpty);
        expect(h.api.attachedAmnezia, isEmpty);
        expect(h.api.entriesRequests, isEmpty);
        expect(h.tunnel.cachedKeys, isEmpty);
        expect(h.controller.currentDeviceId, isNull);
        expectNoTunnel(h);
      },
    );

    test(
      'a failed attachment never replaces the device or asks for entries',
      () async {
        final h = await _preparedHarness(
          profiles: {awg},
          prepare: (api, _) => api.attachWireGuardFailures.add(
            const ApiException(
              statusCode: 409,
              errorCode: 'wireguard_profile_exists',
            ),
          ),
        );
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.api.createdAmnezia, isEmpty);
        expect(h.api.revokeDeviceIds, isEmpty);
        expect(h.api.entriesRequests, isEmpty);
        expect(h.store.deviceIds[account], device);
        expect(
          h.tunnel.cachedKeys.containsKey((account, device, target, wg)),
          isFalse,
        );
        expectNoTunnel(h);
      },
    );

    test(
      'a new API response completes a previously interrupted preparation',
      () async {
        final h = await _preparedHarness(
          prepare: (api, _) =>
              api.registerDeviceFailure = const ApiNetworkException(),
        );
        expect(h.api.registerDeviceCalls, hasLength(1));
        expect(h.api.entriesRequests, isEmpty);
        expect(h.tunnel.cachedKeys, isEmpty);
        expect(h.controller.notice, isNull);
        h.api.registerDeviceFailure = null;
        await h.controller.refreshDevices();
        await pumpEventQueue();
        expectProvisioned(h);
        expectNoTunnel(h);
      },
    );

    test('an enrolment in flight is shared with refreshes and a tap', () async {
      final reply = Completer<void>();
      final h = await _preparedHarness(
        prepare: (api, _) => api.hooks['registerDevice'] = () => reply.future,
      );
      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.isConnecting, isFalse);
      expect(h.tunnel.wireGuardKeyAccounts, [account]);
      await h.controller.refreshDevices();
      final connecting = h.controller.connect();
      await pumpEventQueue();
      reply.complete();
      await connecting;
      await pumpEventQueue();
      expect(h.api.registerDeviceCalls, hasLength(1));
      expect(h.api.attachedAmnezia, hasLength(1));
      expectProvisioned(h);
      expect(h.tunnel.starts, [
        (account, device, target, ProtocolPreference.automatic),
      ]);
    });

    test(
      'a late registration after logout cannot bind or cache anything',
      () async {
        final reply = Completer<void>();
        final h = await _preparedHarness(
          prepare: (api, _) => api.hooks['registerDevice'] = () => reply.future,
        );
        expect(h.tunnel.wireGuardKeyAccounts, [account]);
        await h.controller.signOut();
        reply.complete();
        await pumpEventQueue();
        expect(h.api.entriesRequests, isEmpty);
        expect(h.api.attachedAmnezia, isEmpty);
        expect(h.tunnel.cachedKeys, isEmpty);
        expect(h.store.deviceIds[account], isNull);
        expect(h.controller.isSignedIn, isFalse);
        expectNoTunnel(h);
      },
    );

    test(
      'a removed device invalidates both cached profiles without replacing it',
      () async {
        final h = await _preparedHarness(profiles: {wg, awg});
        expectProvisioned(h);
        h.api
          ..profiles.clear()
          ..updateDevices();
        await h.controller.refreshDevices();
        await pumpEventQueue();
        expect(h.tunnel.cachedKeys, isEmpty);
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.api.createdAmnezia, isEmpty);
        expect(h.api.entriesRequests, [device]);
        expectNoTunnel(h);
      },
    );

    test(
      'a node without a common AmneziaWG version retains WG and Stealth',
      () async {
        final h = await _preparedHarness(
          prepare: (api, _) =>
              api.locationsResult = [_amneziaLocation(compatible: false)],
        );
        expect(h.api.attachedAmnezia, isEmpty);
        expect(h.api.createdAmnezia, isEmpty);
        expect(h.tunnel.amneziaKeyAccounts, isEmpty);
        expect(h.tunnel.cachedKeys, {
          (account, device, target, wg): h.tunnel.wireGuardPublicKey,
        });
        expect(h.tunnel.imports, ['$device/$target/198.51.100.10:51820']);
        await h.controller.connect();
        expect(h.tunnel.starts, [
          (account, device, target, ProtocolPreference.automatic),
        ]);
        expect(h.tunnel.openVpnConnections, isEmpty);
      },
    );

    test(
      'a 202 profile is cached only after activation, without blocking Stealth',
      () async {
        final reply = Completer<void>();
        final h = await _preparedHarness(
          prepare: (api, _) {
            api.enrolmentResult = _amneziaProfile(activating: true);
            api.hooks['getAmneziaProfile'] = () => reply.future;
          },
        );
        expect(h.api.readAmnezia, [('session-a', device)]);
        expect(h.tunnel.cachedKeys.keys, [(account, device, target, wg)]);
        expect(h.api.entriesRequests, [device]);
        expectNoTunnel(h);
        reply.complete();
        await pumpEventQueue();
        expectProvisioned(h);
      },
    );

    test('a late AmneziaWG GET cannot reintroduce a removed device', () async {
      final reply = Completer<void>();
      final h = await _preparedHarness(
        profiles: {wg},
        prepare: (api, _) {
          api.enrolmentResult = _amneziaProfile(activating: true);
          api.hooks['getAmneziaProfile'] = () => reply.future;
        },
      );
      expect(h.api.readAmnezia, [('session-a', device)]);
      expect(h.tunnel.cachedKeys.keys, [(account, device, target, wg)]);
      h.api
        ..profiles.clear()
        ..updateDevices();
      await h.controller.refreshDevices();
      reply.complete();
      await pumpEventQueue();
      expect(h.controller.deviceList.devices, isEmpty);
      expect(h.tunnel.cachedKeys, isEmpty);
      expect(h.api.attachedAmnezia, hasLength(1));
      expect(h.api.registerDeviceCalls, isEmpty);
      expect(h.api.createdAmnezia, isEmpty);
      expectNoTunnel(h);
    });

    test(
      'a profile returned for another device is never cached or selected',
      () async {
        final h = await _preparedHarness(
          profiles: {wg},
          prepare: (api, _) =>
              api.enrolmentResult = _amneziaProfile(deviceId: 'another-device'),
        );
        expect(h.tunnel.cachedKeys.keys, [(account, device, target, wg)]);
        expect(h.controller.currentDeviceId, device);
        expect(h.controller.selectedLocation?.id, target);
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.api.createdAmnezia, isEmpty);
        expect(h.api.entriesRequests, [device]);
        expectNoTunnel(h);
      },
    );

    for (final (preference, existing) in [
      (ProtocolPreference.automatic, {wg, awg}),
      (ProtocolPreference.automatic, {wg}),
      (ProtocolPreference.automatic, {awg}),
      (ProtocolPreference.stealth, {wg}),
      (ProtocolPreference.wireGuard, {wg}),
      (ProtocolPreference.amneziaWg, {awg}),
    ]) {
      test(
        '$preference uses cached $existing during a blocked refresh',
        () async {
          final reply = Completer<void>();
          final h = await _preparedHarness(
            profiles: existing,
            preference: preference,
            prepare: (api, tunnel) {
              if (existing.contains(wg)) {
                tunnel
                  ..keepEntries(device)
                  ..cachedKeys[(account, device, target, wg)] =
                      tunnel.wireGuardPublicKey;
              }
              if (existing.contains(awg)) {
                tunnel.cachedKeys[(account, device, target, awg)] =
                    tunnel.amneziaKey;
              }
              for (final method in [
                'registerDevice',
                'attachWireGuardProfile',
                'attachAmneziaProfile',
              ]) {
                api.hooks[method] = () => reply.future;
              }
            },
          );
          final connecting = h.controller.connect();
          await pumpEventQueue();
          final launched = h.tunnel.starts.toList();
          final initialRequests = h.api.entriesRequests.toList();
          reply.complete();
          await connecting;
          expect(launched, [(account, device, target, preference)]);
          expect(initialRequests, isEmpty);
          expect(h.tunnel.openVpnConnections, isEmpty);
        },
      );
    }

    test(
      'a timeout reported after a proven connection refreshes entries once',
      () async {
        final h = await _preparedHarness(
          preference: ProtocolPreference.stealth,
        );
        expectProvisioned(h);
        await h.controller.connect();
        h.tunnel.emitState(
          const VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: wg,
            transport: VpnTransport.stealth,
            locationId: target,
          ),
        );
        await pumpEventQueue();
        expect(h.controller.isConnected, isTrue);
        for (var event = 0; event < 2; event++) {
          h.tunnel.emitState(
            const VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: wg,
              transport: VpnTransport.stealth,
              locationId: target,
              messageCode: 'stealth_handshake_timeout',
            ),
          );
          await pumpEventQueue();
          expect(h.api.entriesRequests, [device, device]);
        }
        expect(h.tunnel.starts, [
          (account, device, target, ProtocolPreference.stealth),
        ]);
        expect(h.tunnel.wireGuardConnections, isEmpty);
      },
    );

    for (final fromGet in [true, false]) {
      test(
        'an unsupported engine invalidates only the Stealth entries (GET=$fromGet)',
        () async {
          final h = await _preparedHarness(
            profiles: {wg, awg},
            prepare: (api, tunnel) {
              tunnel.keepEntries(
                device,
                refreshAfter: DateTime.now().toUtc().subtract(
                  const Duration(minutes: 5),
                ),
              );
              if (fromGet) {
                api.availabilityAnswer = _stealthOffered(minimum: '26.12.0');
              } else {
                api.entriesAnswers.add(
                  const ApiException(
                    statusCode: 409,
                    errorCode: 'stealth_engine_outdated',
                  ),
                );
              }
            },
          );
          expect(h.controller.stealthUpdateRequired, isTrue);
          expect(h.tunnel.cache, isNull);
          expect(h.tunnel.cachedKeys, hasLength(2));
          expect(h.api.entriesRequests, fromGet ? isEmpty : [device]);
          await h.controller.connect();
          expect(h.tunnel.starts, [
            (account, device, target, ProtocolPreference.automatic),
          ]);
          expect(h.tunnel.openVpnConnections, isEmpty);
        },
      );
    }

    for (final preference in ProtocolPreference.values) {
      test('API unreachable after preparation with $preference', () async {
        final h = await _preparedHarness(preference: preference);
        expectProvisioned(h);
        expectNoTunnel(h);
        h.api
          ..listDevicesFailure = const ApiNetworkException()
          ..locationsFailure = const ApiNetworkException()
          ..registerDeviceFailure = const ApiNetworkException();
        await h.controller.connect();
        expect(h.tunnel.openVpnConnections, isEmpty);
        if (preference == ProtocolPreference.openVpn) {
          expect(h.tunnel.starts, isEmpty);
          expect(h.controller.notice, isNotNull);
        } else {
          expect(h.tunnel.starts, [(account, device, target, preference)]);
          expect(h.tunnel.permissionCalls, 1);
          expect(h.controller.notice, isNull);
        }
        expect(h.tunnel.amneziaConnections, isEmpty);
        expect(h.tunnel.wireGuardConnections, isEmpty);
        expect(h.tunnel.transportConnections, isEmpty);
        expect(h.tunnel.cachedConnections, isEmpty);
      });
    }

    test(
      'Automatic still tries both prepared profiles without entries',
      () async {
        final h = await _preparedHarness(
          prepare: (api, _) =>
              api.availabilityAnswer = const StealthAvailability.unavailable(),
        );
        expect(h.api.entriesRequests, isEmpty);
        expect(h.tunnel.cachedKeys, hasLength(2));
        await h.controller.connect();
        expect(h.tunnel.starts, [
          (account, device, target, ProtocolPreference.automatic),
        ]);
        expect(h.tunnel.openVpnConnections, isEmpty);
        h.tunnel.emitConnected(awg);
        await pumpEventQueue();
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.tunnelState.protocol, awg);
        expect(h.controller.protocolPreference, ProtocolPreference.automatic);
        expect(h.controller.selectedLocation?.id, target);
      },
    );

    test('unavailable Stealth never becomes a prepared direct start', () async {
      final h = await _preparedHarness(
        preference: ProtocolPreference.stealth,
        prepare: (api, _) =>
            api.availabilityAnswer = const StealthAvailability.unavailable(),
      );
      await h.controller.connect();
      expect(
        h.controller.effectiveProtocolPreference,
        ProtocolPreference.stealth,
      );
      expect(h.controller.notice, isNotNull);
      expect(
        h.tunnel.starts.map((start) => start.$4),
        everyElement(ProtocolPreference.stealth),
      );
      expect(h.tunnel.transportConnections, isEmpty);
      expect(h.tunnel.wireGuardConnections, isEmpty);
      expect(h.tunnel.amneziaConnections, isEmpty);
      expect(h.tunnel.openVpnConnections, isEmpty);
    });
  });
}
