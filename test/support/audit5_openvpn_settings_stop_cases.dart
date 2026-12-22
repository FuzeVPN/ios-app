part of '../app_controller_test.dart';

const _settingsStopCode = NativeVpnException('session_operation_cancelled');

/// What the native side publishes when the VPN is stopped from the system
/// settings while a start runs: the attempt, then its stop.
Future<void> _publishSettingsStop(
  _FakeTunnel tunnel,
  VpnProtocol protocol,
) async {
  for (final state in [
    VpnRuntimeState(phase: VpnRuntimePhase.connecting, protocol: protocol),
    VpnRuntimeState(phase: VpnRuntimePhase.disconnecting, protocol: protocol),
    const VpnRuntimeState(phase: VpnRuntimePhase.idle),
  ]) {
    tunnel.emitState(state);
    await Future<void>(() {});
  }
}

/// The same, then the answer to the start.
Future<void> _stopFromSettings(_FakeTunnel tunnel, VpnProtocol protocol) async {
  await _publishSettingsStop(tunnel, protocol);
  throw _settingsStopCode;
}

/// Offline and prepared starts, stopped the same way.
class _SettingsStopTunnel extends _OfflineTunnel {
  @override
  Future<void> connectPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required ProtocolPreference preference,
  }) async {
    starts.add((accountId, deviceId, locationId, preference));
    await _stopFromSettings(this, VpnProtocol.wireGuard);
  }
}

void openVpnSettingsStopTests() {
  void expectStopped(VpnAppController controller) {
    expect(controller.tunnelState.phase, VpnRuntimePhase.idle);
    expect(controller.tunnelState.messageCode, isNull);
    expect(controller.notice, isNull);
    expect(controller.isConnecting, isFalse);
  }

  void expectRefused(VpnAppController controller) {
    expect(controller.tunnelState.phase, VpnRuntimePhase.error);
    expect(controller.tunnelState.messageCode, 'session_operation_cancelled');
    expect(controller.notice, isNotNull);
  }

  group('Stop from the system settings during a start', () {
    for (final protocol in [VpnProtocol.wireGuard, VpnProtocol.openVpn]) {
      test('is no error with ${protocol.name}', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        await h.controller.selectProtocol(protocol);
        for (final method in ['connectWireGuard', 'connectOpenVpn']) {
          h.tunnel.hooks[method] = () => _stopFromSettings(h.tunnel, protocol);
        }
        await h.controller.connect();
        await pumpEventQueue();
        expect(
          h.tunnel.wireGuardConnections.length +
              h.tunnel.openVpnConnections.length,
          1,
        );
        expectStopped(h.controller);
      });
    }

    test('is no error with a prepared profile', () async {
      final h = await _preparedHarness(
        profiles: {VpnProtocol.wireGuard, VpnProtocol.amneziaWg},
      );
      // Published once the permission is given, before the start answers.
      h.tunnel
        ..cachedFailure = _settingsStopCode
        ..hooks['requestVpnPermission'] = () =>
            _publishSettingsStop(h.tunnel, VpnProtocol.wireGuard);
      await h.controller.connect();
      await pumpEventQueue();
      expect(h.tunnel.starts, hasLength(1));
      expectStopped(h.controller);
    });

    test('is no error with a cached profile', () async {
      final h = await _stealthHarness(
        prepare: (_, tunnel) => tunnel.keepEntries('device-current'),
      );
      addTearDown(h.close);
      h.api.listDevicesFailure = const ApiNetworkException(stage: 'dns');
      h.tunnel
        ..cachedFailure = _settingsStopCode
        ..hooks['requestVpnPermission'] = () =>
            _publishSettingsStop(h.tunnel, VpnProtocol.wireGuard);
      await h.controller.connect();
      await pumpEventQueue();
      expect(h.tunnel.cachedConnections, hasLength(1));
      expectStopped(h.controller);
    });

    test('is no error without the API', () async {
      const offline = ApiNetworkException(stage: 'dns');
      final tunnel = _SettingsStopTunnel()..keepEntries('device-current');
      final h = await _restoredHarness(
        events: [],
        withTunnel: tunnel,
        withStore: _OfflineStore(),
        preferences: _FakePreferences()..selectedLocation = _frankfurt.id,
        prepare: (api, _, _) {
          api.hooks['me'] = () async => throw offline;
          api.locationsFailure = offline;
        },
      );
      addTearDown(h.close);
      await h.controller.connectOfflinePrepared();
      await pumpEventQueue();
      expect(tunnel.starts, hasLength(1));
      expectStopped(h.controller);
    });

    test('leaves the next start usable', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.hooks['connectWireGuard'] = () =>
          _stopFromSettings(h.tunnel, VpnProtocol.wireGuard);
      await h.controller.connect();
      expectStopped(h.controller);
      h.tunnel.hooks['connectWireGuard'] = () async =>
          h.tunnel.emitConnected(VpnProtocol.wireGuard);
      await h.controller.connect();
      await pumpEventQueue();
      expect(h.controller.isConnected, isTrue);
    });

    test('hides neither a refusal nor a failure', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      // The same code before any start began is a refusal.
      h.tunnel.hooks['connectWireGuard'] = () async => throw _settingsStopCode;
      await h.controller.connect();
      await pumpEventQueue();
      expectRefused(h.controller);

      // The previous tunnel's own stop is no start either.
      h.tunnel.emitConnected(VpnProtocol.wireGuard);
      await pumpEventQueue();
      h.tunnel.hooks['disconnect'] = () async {
        h.tunnel.emitState(
          const VpnRuntimeState(
            phase: VpnRuntimePhase.disconnecting,
            protocol: VpnProtocol.wireGuard,
          ),
        );
        await Future<void>(() {});
        h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await Future<void>(() {});
      };
      final stops = h.tunnel.disconnectCalls;
      await h.controller.connect();
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, greaterThan(stops));
      expectRefused(h.controller);
      h.tunnel.hooks.remove('disconnect');

      // Another code after the same steps is a failure of the start.
      h.tunnel.hooks['connectWireGuard'] = () async {
        await _publishSettingsStop(h.tunnel, VpnProtocol.wireGuard);
        throw const NativeVpnException('wireguard_handshake_timeout');
      };
      await h.controller.connect();
      await pumpEventQueue();
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(
        h.controller.tunnelState.messageCode,
        'wireguard_handshake_timeout',
      );
      expect(h.controller.notice, isNotNull);
    });
  });

  test('an end told by native code at launch is shown', () async {
    final tunnel = _FakeTunnel()
      ..state = const VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        protocol: VpnProtocol.openVpn,
        messageCode: 'openvpn_certificate_expired',
        noTunnelLeft: true,
      );
    final h = await _restoredHarness(events: [], withTunnel: tunnel);
    addTearDown(h.close);
    await pumpEventQueue();
    expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
    expect(h.controller.tunnelState.messageCode, 'openvpn_certificate_expired');
  });
}
