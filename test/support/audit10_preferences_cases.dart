part of '../app_controller_test.dart';

class _P10Read extends _FakePreferences {
  _P10Read(this.failure);
  final String failure;
  var protocolReads = 0;
  var locationReads = 0;

  @override
  Future<String?> readSelectedProtocol() async {
    if (++protocolReads == 1 && failure == 'protocol') {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    return super.readSelectedProtocol();
  }

  @override
  Future<String?> readSelectedLocation() async {
    if (++locationReads == 1 && failure == 'location') {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    return super.readSelectedLocation();
  }
}

void audit10Preferences() {
  for (final failure in ['none', 'protocol', 'location', 'openvpn']) {
    test('audit10 preferences offline retry failure=$failure', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const offline = ApiNetworkException(stage: 'dns');
      final preferences = _P10Read(failure)
        ..selectedLocation = 'frankfurt-01'
        ..selectedProtocol = failure == 'openvpn' ? 'openvpn' : 'wireguard';
      final tunnel = _OfflineTunnel()..keepEntries('device-current');
      int me = 0;
      final h = await _restoredHarness(
        events: [],
        withTunnel: tunnel,
        withStore: _OfflineStore(),
        preferences: preferences,
        prepare: (api, _, _) {
          api.hooks['me'] = () async {
            me++;
            throw offline;
          };
          api.locationsFailure = offline;
        },
      );
      addTearDown(h.close);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      if (failure != 'none') {
        expect(h.controller.offlinePreparedTarget, isNull);
      }
      await h.controller.retryAccountRestoration();
      await h.controller.retryAccountRestoration();
      expect(me, 3);
      final offered = h.controller.offlinePreparedTarget?.locationId;
      debugPrint(
        'audit10 preferences failure=$failure /me=$me reads protocol=${preferences.protocolReads} location=${preferences.locationReads} prepared=${tunnel.reads} offered=$offered',
      );
      expect(offered, failure == 'openvpn' ? isNull : 'frankfurt-01');
    });
  }
  for (final withdraw in ['none', 'engine', 'location']) {
    test(
      'audit10 preferences stealth changed during confirmation reason=$withdraw',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const destinations = ['frankfurt-01', 'frankfurt-02'];
        final h = await _preparedHarness(
          profiles: {VpnProtocol.wireGuard, VpnProtocol.amneziaWg},
          preference: ProtocolPreference.stealth,
          prepare: (api, tunnel) {
            api.availabilityAnswer = _stealthOffered(locations: destinations);
          },
        );
        final c = h.controller;
        h.tunnel.emitState(
          VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.wireGuard,
            transport: VpnTransport.stealth,
            locationId: _frankfurt.id,
            locationName: _frankfurt.displayName,
            connectedAt: DateTime.now().toUtc(),
          ),
        );
        await pumpEventQueue();
        expect(c.isConnected, isTrue);
        expect(c.canChangeLocation, isTrue);
        expect(c.isStealthLocation(_frankfurt02), isTrue);
        final identity = c.sessionIdentity;
        final session = c.locationChangeSessionIdentity;
        final selected = c.selectedLocation;
        final currentDevice = c.currentDeviceId;
        final calls = h.api.registerDeviceCalls.length;
        final revoked = h.api.revokedAmnezia.length;
        final stops = h.tunnel.disconnectCalls;
        c.onAppPaused();
        if (withdraw == 'engine') {
          h.api.availabilityAnswer = _stealthOffered(
            locations: destinations,
            minimum: '26.12.0',
          );
        }
        if (withdraw == 'location') {
          h.api.availabilityAnswer = _stealthOffered();
          h.api.entriesAnswers.add(
            const ApiException(
              statusCode: 409,
              errorCode: 'stealth_unavailable',
            ),
          );
        }
        await c.onAppResumed();
        await pumpEventQueue();
        expect(c.isConnected, isTrue);
        expect(c.isStealthLocation(_frankfurt02), withdraw == 'none');
        expect(c.sessionIdentity, same(identity));
        expect(c.locationChangeSessionIdentity, same(session));
        expect(c.selectedLocation?.id, selected?.id);
        expect(c.currentDeviceId, currentDevice);
        expect(c.protocolPreference, ProtocolPreference.stealth);
        expect(c.canChangeLocation, isTrue);
        final confirmed = c.validateLocationChoice(
          _frankfurt02,
          requireP2p: false,
        );
        expect(confirmed, isNotNull);
        await c.changeLocationAndConnect(confirmed!);
        await pumpEventQueue();
        final observed = (
          h.tunnel.disconnectCalls - stops,
          h.api.revokedAmnezia.length - revoked,
          h.api.registerDeviceCalls
              .skip(calls)
              .map((x) => x.locationId)
              .join('/'),
        );
        debugPrint(
          'audit10 preferences reason=$withdraw stop/revokeAmnezia/registration=$observed notice=${c.notice?.arguments} starts=${h.tunnel.starts}',
        );
        expect(
          observed,
          withdraw == 'none' ? (1, 1, 'frankfurt-02') : (0, 0, ''),
        );
      },
    );
  }
}
