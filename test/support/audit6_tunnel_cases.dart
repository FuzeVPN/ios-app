part of '../app_controller_test.dart';

/// The commands and the serial queue of ios/Runner/Tunnel: a newer command
/// retires the start under way, every other call waits for its turn. Whether
/// clearOpenVpnIdentity is such a command is read from TunnelIdentities.swift.
class _QueuedTunnel extends _PreparedTunnel {
  static final bool _clearSupersedes = File(
    'ios/Runner/Tunnel/TunnelIdentities.swift',
  ).readAsStringSync().contains('commands.supersede()');

  final started = Completer<void>();
  Completer<bool>? proof;
  Future<void> _queue = Future<void>.value();

  void _supersede() {
    if (proof?.isCompleted == false) proof!.complete(false);
  }

  @override
  Future<void> connectPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required ProtocolPreference preference,
  }) {
    starts.add((accountId, deviceId, locationId, preference));
    _supersede();
    final Completer<bool> mine = proof = Completer<bool>();
    final Future<void> start = _queue.then((_) async {
      emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.wireGuard,
        ),
      );
      started.complete();
      if (!await mine.future) {
        emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await Future<void>(() {});
        throw const NativeVpnException('session_operation_cancelled');
      }
      emitConnected(VpnProtocol.wireGuard);
      await Future<void>(() {});
    });
    _queue = start.catchError((Object _) {});
    return start;
  }

  @override
  Future<void> disconnect() async {
    _supersede();
    await _queue;
    await super.disconnect();
  }

  @override
  Future<void> clearOpenVpnIdentity({
    required String accountId,
    required String deviceId,
  }) async {
    if (_clearSupersedes) _supersede();
    await _queue;
    await super.clearOpenVpnIdentity(accountId: accountId, deviceId: deviceId);
  }
}

void audit6TunnelTests() {
  const VpnRuntimeState refused = VpnRuntimeState(
    phase: VpnRuntimePhase.idle,
    messageCode: 'start_requires_app',
  );

  void expectNotice(VpnAppController controller) {
    expect(controller.tunnelState.phase, VpnRuntimePhase.idle);
    expect(controller.notice?.titleKey, 'notice.native.title');
    expect(controller.notice?.messageKey, 'notice.native.message');
    expect(controller.notice?.arguments['code'], 'start_requires_app');
  }

  group('VPN turned on from the iOS settings', () {
    test('stays off and says once to start it from the app', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.wireGuard);
      await pumpEventQueue();
      expect(h.controller.notice, isNull);

      h.tunnel.emitState(refused);
      await pumpEventQueue();
      expectNotice(h.controller);

      h.controller.clearNotice();
      h.tunnel.emitState(refused);
      await pumpEventQueue();
      expect(h.controller.notice, isNull);

      // A later refusal is another one.
      h.tunnel.emitConnected(VpnProtocol.wireGuard);
      h.tunnel.emitState(refused);
      await pumpEventQueue();
      expectNotice(h.controller);
    });

    test('is told when the app was closed meanwhile', () async {
      final h = await _restoredHarness(
        events: [],
        prepare: (_, _, tunnel) => tunnel.state = refused,
      );
      addTearDown(h.close);
      expectNotice(h.controller);
    });

    test('leaves a plain stop silent', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.wireGuard);
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice, isNull);
    });
  });

  test('audit7 old DELETE cannot erase a CSR waiting for signing', () async {
    final api = _MoveApi();
    final h = await _moveHarness(
      api,
      profiles: {VpnProtocol.wireGuard, VpnProtocol.openVpn},
      preference: ProtocolPreference.wireGuard,
    );
    final removed = Completer<void>();
    final reply = Completer<void>();
    api.hooks['revokeOpenVpnProfile'] = () async {
      api.profiles.remove(VpnProtocol.openVpn);
      api.updateDevices();
      removed.complete();
      await reply.future;
    };
    final c = h.controller;
    final oldKey = h.tunnel.openVpnCsr;
    final cancelled = c.connect();
    await removed.future.timeout(const Duration(seconds: 5));
    await c.cancelConnectionAttempt();
    await c.selectProtocolPreference(ProtocolPreference.openVpn);
    final signing = Completer<void>();
    final signed = Completer<void>();
    api.hooks['createOpenVpnProfile'] = () async {
      signing.complete();
      await signed.future;
    };
    final resuming = c.changeLocationAndConnect(_frankfurt02);
    await signing.future.timeout(const Duration(seconds: 5));
    final newKey = h.tunnel.openVpnCsr;
    expect(newKey, isNot(oldKey));
    expect(h.tunnel.openVpnConnections, isEmpty);
    reply.complete();
    await cancelled;
    await pumpEventQueue();
    final retainedWhileSigning = h.tunnel.openVpnCsr;
    signed.complete();
    await resuming;
    expect(api._csr, newKey);
    expect(retainedWhileSigning, newKey);
    expect(h.tunnel.openVpnCsr, newKey);
  });

  test(
    'a late answer to the OpenVPN removal leaves the next connection alone',
    () async {
      const wireGuard = VpnProtocol.wireGuard;
      final api = _PreparedApi()
        ..profilesByToken['session-a'] = _profile('user-a')
        ..locationsResult = [_amneziaLocation(compatible: false), _frankfurt02]
        ..deviceConfiguration = _wireGuardConfigurationFor('device-current')
        ..profiles.addAll([wireGuard, VpnProtocol.openVpn])
        ..updateDevices();
      final store = _FakeSessionStore()
        ..storedSession = _session('session-a')
        ..deviceIds['user-a'] = 'device-current';
      final tunnel = _QueuedTunnel();
      tunnel.cachedKeys[(
            'user-a',
            'device-current',
            _frankfurt.id,
            wireGuard,
          )] =
          tunnel.wireGuardPublicKey;
      final c = _controller(
        api: api,
        store: store,
        preferences: _FakePreferences()
          ..selectedLocation = _frankfurt.id
          ..selectedProtocol = ProtocolPreference.wireGuard.storageValue,
        tunnel: tunnel,
        migrationDelay: (_) async {},
      );
      addTearDown(() async {
        c.dispose();
        await tunnel.close();
      });
      await c.initialize();
      await pumpEventQueue();

      // Another location: its server locks OpenVPN, whose removal is slow.
      await c.selectLocation(_frankfurt02);
      await pumpEventQueue();
      api.registerDeviceFailures.add(
        const ApiException(
          statusCode: 409,
          errorCode: 'device_location_locked',
        ),
      );
      final arrived = Completer<void>();
      final answer = Completer<void>();
      api.hooks['revokeOpenVpnProfile'] = () async {
        arrived.complete();
        await answer.future;
      };
      final cancelled = c.connect();
      await arrived.future.timeout(const Duration(seconds: 5));

      // Cancel, and connect again to the first location.
      await c.cancelConnectionAttempt();
      await c.selectLocation(c.locations.first);
      final connection = c.connect();
      await tunnel.started.future.timeout(const Duration(seconds: 5));

      answer.complete();
      await pumpEventQueue();
      expect(c.tunnelState.phase, VpnRuntimePhase.connecting);
      tunnel.proof!.complete(true);
      await connection;
      await cancelled;
      await pumpEventQueue();
      expect(c.tunnelState.phase, VpnRuntimePhase.connected);
      expect(c.notice, isNull);
      // The key the server revoked is erased all the same.
      expect(tunnel.clearedOpenVpnIdentities, ['user-a/device-current']);
    },
  );
}
