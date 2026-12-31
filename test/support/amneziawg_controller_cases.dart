part of '../app_controller_test.dart';

AmneziaProfile _amneziaProfile({
  bool dualStack = false,
  bool activating = false,
  int? retryAfterSeconds,
  String deviceId = 'device-current',
}) => AmneziaProfile.fromJson({
  'schema_version': 1,
  'protocol': 'amneziawg',
  'protocol_version': '3.1',
  'device_id': deviceId,
  'location_id': _frankfurt.id,
  'state': activating ? 'activating' : 'ready',
  if (!activating) ...{
    'endpoint': '192.0.2.10:51821',
    'server_public_key': '3p7bfXt9wbTTW2HC7OQ1Nz+DQ8hbeGdNrfx+FG+IK08=',
    'ip_families': ['ipv4', if (dualStack) 'ipv6'],
    'addresses': ['10.240.0.2/32', if (dualStack) 'fd0d:295d:995b:1234::2/128'],
    'allowed_ips': ['0.0.0.0/0', if (dualStack) '::/0'],
    'dns': ['10.240.0.1'],
    'mtu': 1280,
    'persistent_keepalive_seconds': 25,
    'parameters': {
      for (var i = 1; i <= 4; i++) 'S$i': 16,
      for (var i = 1; i <= 4; i++) 'H$i': '$i',
      'HeaderProtectionKey': base64Encode(List<int>.filled(32, 7)),
      'RandomTrailers': true,
      'DisableCookies': false,
    },
  },
}, retryAfterSeconds: retryAfterSeconds);

class _AmneziaApi extends _FakeApi with _AmneziaApiSupport {}

mixin _AmneziaApiSupport on _FakeApi implements AmneziaApiRepository {
  final profiles = <VpnProtocol>{};
  final createdAmnezia = <(String, String, String, bool)>[];
  final attachedAmnezia = <(String, String, String, bool)>[];
  final attachedWireGuard = <(String, String, String, bool)>[];
  final attachWireGuardFailures = <ApiException>[];
  final readAmnezia = <(String, String)>[];
  final revokedAmnezia = <(String, String)>[];
  ApiException? enrolmentFailure;
  ApiException? revokeFailure;
  // Thrown one per call before anything else, as a request the network or a
  // gateway dropped on its way.
  final revokeNetworkFailures = <ApiFailure>[];
  // The next release reaches the API, whose answer is lost.
  bool revokeAnswerLost = false;
  AmneziaProfile? enrolmentResult;
  AmneziaProfile? readResult;

  // The quota is full as soon as the first profile is created.
  void updateDevices() {
    deviceListResult = DeviceList(
      limit: 1,
      devices: [
        if (profiles.isNotEmpty)
          VpnDevice(
            deviceId: 'device-current',
            name: 'FuzeVPN Android',
            location: locationsResult.first,
            createdAt: null,
            profiles: [
              for (final protocol in profiles)
                VpnProfile(protocol: protocol, status: 'active'),
            ],
          ),
      ],
    );
  }

  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) async {
    final configuration = await super.registerDevice(
      token: token,
      name: name,
      publicKey: publicKey,
      locationId: locationId,
      requestIpv6: requestIpv6,
    );
    profiles.add(VpnProtocol.wireGuard);
    updateDevices();
    return configuration;
  }

  AmneziaProfile _enrol(bool requestIpv6) {
    _throwIf(enrolmentFailure);
    profiles.add(VpnProtocol.amneziaWg);
    updateDevices();
    return enrolmentResult ?? _amneziaProfile(dualStack: requestIpv6);
  }

  @override
  Future<AmneziaProfile> createAmneziaDevice({
    required String token,
    required String name,
    required String locationId,
    required String publicKey,
    bool requestIpv6 = false,
  }) async {
    createdAmnezia.add((token, locationId, publicKey, requestIpv6));
    await pause('createAmneziaDevice');
    return _enrol(requestIpv6);
  }

  @override
  Future<AmneziaProfile> attachAmneziaProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  }) async {
    attachedAmnezia.add((token, deviceId, publicKey, requestIpv6));
    await pause('attachAmneziaProfile');
    return _enrol(requestIpv6);
  }

  @override
  Future<AmneziaProfile> getAmneziaProfile({
    required String token,
    required String deviceId,
  }) async {
    readAmnezia.add((token, deviceId));
    await pause('getAmneziaProfile');
    return readResult ?? _amneziaProfile();
  }

  @override
  Future<DeviceConfiguration> attachWireGuardProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  }) async {
    attachedWireGuard.add((token, deviceId, publicKey, requestIpv6));
    await pause('attachWireGuardProfile');
    if (attachWireGuardFailures.isNotEmpty) {
      throw attachWireGuardFailures.removeAt(0);
    }
    profiles.add(VpnProtocol.wireGuard);
    updateDevices();
    return _wireGuardConfigurationFor(deviceId);
  }

  @override
  Future<void> revokeAmneziaProfile({
    required String token,
    required String deviceId,
  }) async {
    revokedAmnezia.add((token, deviceId));
    if (revokeNetworkFailures.isNotEmpty) {
      throw revokeNetworkFailures.removeAt(0);
    }
    _throwIf(revokeFailure);
    if (!profiles.remove(VpnProtocol.amneziaWg)) {
      throw const ApiException(statusCode: 404, errorCode: 'not_found');
    }
    updateDevices();
    if (revokeAnswerLost) {
      revokeAnswerLost = false;
      throw const ApiNetworkException(stage: 'http', family: 'ipv4');
    }
  }
}

class _AmneziaTunnel extends _FakeTunnel
    with _AmneziaTunnelSupport
    implements VpnAppRequestGateway {
  final appRequests = <bool>[];

  @override
  Future<void> setAppRequest({required bool pending}) async {
    appRequests.add(pending);
  }
}

mixin _AmneziaTunnelSupport on _FakeTunnel implements AmneziaNativeGateway {
  final amneziaKeyAccounts = <String>[];
  final renewedWireGuard = <(String, String, String)>[];

  @override
  Future<String> renewRevokedWireGuardKey({
    required String accountId,
    required String deviceId,
    required String publicKey,
  }) async {
    renewedWireGuard.add((accountId, deviceId, publicKey));
    await pause('renewRevokedWireGuardKey');
    wireGuardPublicKey = 'renewed-wireguard-public-key-only';
    return wireGuardPublicKey;
  }

  final amneziaConnections = <(String, AmneziaProfile, String)>[];
  final clearedAmnezia = <(String, String?)>[];
  String amneziaKey = base64Encode(List<int>.filled(32, 9));

  @override
  Future<String> getOrCreateAmneziaPublicKey({
    required String accountId,
  }) async {
    amneziaKeyAccounts.add(accountId);
    await pause('getOrCreateAmneziaPublicKey');
    return amneziaKey;
  }

  @override
  Future<void> connectAmneziaWg({
    required String accountId,
    required AmneziaProfile profile,
    required Location location,
  }) async {
    amneziaConnections.add((accountId, profile, location.id));
    await pause('connectAmneziaWg');
  }

  @override
  Future<void> clearAmneziaIdentity({
    required String accountId,
    required String? deviceId,
  }) async {
    clearedAmnezia.add((accountId, deviceId));
    amneziaKey = base64Encode(List<int>.filled(32, 11));
  }

  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) async {
    await super.clearAccountIdentity(
      accountId: accountId,
      expectedDeviceId: expectedDeviceId,
    );
    wireGuardPublicKey = 'replaced-wireguard-public-key-only';
    amneziaKey = base64Encode(List<int>.filled(32, 12));
  }
}

typedef _AmneziaHarness = ({
  VpnAppController controller,
  _AmneziaApi api,
  _AmneziaTunnel tunnel,
  _FakeSessionStore store,
  _FakePreferences preferences,
});

Location _amneziaLocation({
  bool dualStack = false,
  bool compatible = true,
  bool wireGuard = true,
}) {
  // Advertise opposite IP families to detect accidental use of the legacy
  // location capability when asking for an AmneziaWG profile.
  return Location.fromJson({
    'id': _frankfurt.id,
    'city': _frankfurt.city,
    'country_code': _frankfurt.countryCode,
    'display_name': _frankfurt.displayName,
    'supported_protocols': [
      if (wireGuard) ...['wireguard', 'openvpn'],
      'amneziawg',
    ],
    'supported_ip_families': ['ipv4', if (!dualStack) 'ipv6'],
    'protocol_capabilities': {
      'amneziawg': {
        'protocol_versions': [compatible ? '3.1' : '2.0'],
        'supported_ip_families': ['ipv4', if (dualStack) 'ipv6'],
      },
    },
  });
}

Future<_AmneziaHarness> _amneziaHarness({
  Set<VpnProtocol> profiles = const {},
  ProtocolPreference preference = ProtocolPreference.amneziaWg,
  bool dualStack = false,
  bool compatible = true,
  bool wireGuard = true,
  bool guest = false,
  Future<void> Function(Duration)? delay,
}) async {
  final location = _amneziaLocation(
    dualStack: dualStack,
    compatible: compatible,
    wireGuard: wireGuard,
  );
  final api = _AmneziaApi()
    ..profilesByToken['session-a'] = guest
        ? const UserProfile(userId: 'user-a', identityKind: 'guest')
        : _profile('user-a')
    ..deviceConfiguration = _wireGuardConfigurationFor('device-current')
    ..locationsResult = [location, _frankfurt02]
    ..profiles.addAll(profiles)
    ..updateDevices();
  final store = _FakeSessionStore()..storedSession = _session('session-a');
  if (profiles.isNotEmpty) store.deviceIds['user-a'] = 'device-current';
  final preferences = _FakePreferences()
    ..selectedLocation = location.id
    ..selectedProtocol = preference.storageValue;
  final tunnel = _AmneziaTunnel();
  final controller = _controller(
    api: api,
    store: store,
    preferences: preferences,
    tunnel: tunnel,
    migrationDelay: delay,
  );
  addTearDown(() async {
    controller.dispose();
    await tunnel.close();
  });
  await controller.initialize();
  return (
    controller: controller,
    api: api,
    tunnel: tunnel,
    store: store,
    preferences: preferences,
  );
}

void amneziaControllerTests() {
  const awg = VpnProtocol.amneziaWg;
  const wg = VpnProtocol.wireGuard;
  const binding = ('session-a', 'device-current');

  group('AmneziaWG controller', () {
    test(
      'Automatic can start on a gateway without profile preparation',
      () async {
        final h = await _amneziaHarness(
          preference: ProtocolPreference.automatic,
        );
        expect(h.controller.amneziaProposable, isTrue);
        await h.controller.connect();
        expect(h.tunnel.wireGuardConnections, hasLength(1));
        expect(h.tunnel.amneziaKeyAccounts, isEmpty);
        expect(h.api.createdAmnezia, isEmpty);
      },
    );

    test('a saved choice on an incompatible node never falls back', () async {
      final h = await _amneziaHarness(compatible: false);
      expect(h.controller.amneziaProposable, isFalse);
      await h.controller.connect();
      expect(h.controller.notice, isNotNull);
      expect(h.preferences.selectedProtocol, 'amneziawg');
      expect(h.tunnel.amneziaKeyAccounts, isEmpty);
      expect(h.tunnel.wireGuardConnections, isEmpty);
      expect(h.tunnel.openVpnConnections, isEmpty);
    });

    test('a node withdrawn at connection time cannot be enrolled', () async {
      final h = await _amneziaHarness();
      expect(h.controller.amneziaProposable, isTrue);
      h.api.locationsResult = [_frankfurt];
      await h.controller.connect();
      expect(h.controller.notice, isNotNull);
      expect(h.api.createdAmnezia, isEmpty);
      expect(h.tunnel.amneziaConnections, isEmpty);
      expect(h.tunnel.wireGuardConnections, isEmpty);
    });

    test('a location without WireGuard creates a first dual-stack device '
        'directly', () async {
      final h = await _amneziaHarness(
        preference: ProtocolPreference.automatic,
        dualStack: true,
        wireGuard: false,
      );
      await h.controller.selectProtocolPreference(ProtocolPreference.amneziaWg);
      expect(h.preferences.selectedProtocol, 'amneziawg');
      await h.controller.connect();
      expect(h.tunnel.amneziaKeyAccounts, ['user-a']);
      expect(h.tunnel.wireGuardKeyAccounts, isEmpty);
      expect(h.api.createdAmnezia, [
        ('session-a', _frankfurt.id, h.tunnel.amneziaKey, true),
      ]);
      expect(h.api.attachedAmnezia, isEmpty);
      expect(h.api.registerDeviceCalls, isEmpty);
      expect(h.store.deviceIds['user-a'], 'device-current');
      final (account, profile, location) = h.tunnel.amneziaConnections.single;
      expect(account, 'user-a');
      expect(profile.dualStack, isTrue);
      expect(location, _frankfurt.id);
      expect(h.controller.isConnected, isFalse);
      h.tunnel.emitConnected(awg);
      await pumpEventQueue();
      expect(h.controller.isConnected, isTrue);
    });

    test('explicit selection registers a first device with its WireGuard key '
        'and attaches a dual-stack profile to it', () async {
      final h = await _amneziaHarness(
        preference: ProtocolPreference.automatic,
        dualStack: true,
      );
      await h.controller.selectProtocolPreference(ProtocolPreference.amneziaWg);
      await h.controller.connect();
      expect(
        h.api.registerDeviceCalls.single.publicKey,
        h.tunnel.wireGuardPublicKey,
      );
      // Each protocol asks for the IP families of its own capability.
      expect(h.api.ipRequests, [('registerDevice', false)]);
      expect(h.api.attachedAmnezia, [
        ('session-a', 'device-current', h.tunnel.amneziaKey, true),
      ]);
      expect(h.api.createdAmnezia, isEmpty);
      expect(h.store.deviceIds['user-a'], 'device-current');
      expect(h.tunnel.amneziaConnections.single.$2.dualStack, isTrue);
      expect(h.tunnel.wireGuardConnections, isEmpty);
    });

    for (final guest in [false, true]) {
      test(
        'attaches IPv4 at quota on the same device (guest=$guest)',
        () async {
          final h = await _amneziaHarness(profiles: {wg}, guest: guest);
          expect(h.controller.profile?.isGuest, guest);
          await h.controller.connect();
          expect(h.api.attachedAmnezia, [
            ('session-a', 'device-current', h.tunnel.amneziaKey, false),
          ]);
          expect(h.api.createdAmnezia, isEmpty);
          expect(h.api.registerDeviceCalls, isEmpty);
          expect(h.tunnel.amneziaConnections.single.$2.dualStack, isFalse);
          expect(h.controller.currentDeviceId, 'device-current');
          expect(h.api.revokeDeviceIds, isEmpty);
        },
      );
    }

    test(
      'a removed guest device reuses its key until explicit renewal',
      () async {
        final h = await _amneziaHarness(profiles: {awg}, guest: true);
        final previousKey = h.tunnel.amneziaKey;
        h.api.profiles.clear();
        h.api.updateDevices();
        h.api.enrolmentFailure = const ApiException(
          statusCode: 409,
          errorCode: 'device_identity_revoked',
        );
        await h.controller.connect();
        expect(h.api.registerDeviceCalls, hasLength(1));
        expect(h.api.attachedAmnezia.single.$3, previousKey);
        expect(h.controller.amneziaRenewalRequired, isTrue);
        expect(h.store.deviceIds['user-a'], 'device-current');
        expect(h.tunnel.clearedAmnezia, isEmpty);
        expect(h.tunnel.clearedAccountIds, isEmpty);
        h.api.enrolmentFailure = null;
        await h.controller.confirmAmneziaRenewal();
        expect(h.api.registerDeviceCalls, hasLength(1));
        expect(h.api.createdAmnezia, isEmpty);
        expect(h.api.attachedAmnezia, hasLength(2));
        expect(h.api.attachedAmnezia.last.$3, isNot(previousKey));
        expect(h.api.revokedAmnezia, isEmpty);
        expect(h.api.revokeDeviceIds, isEmpty);
        expect(h.tunnel.amneziaConnections, hasLength(1));
        expect(h.controller.deviceList.devices, hasLength(1));
      },
    );

    test('a failed device listing can never trigger a replacement', () async {
      final h = await _amneziaHarness(profiles: {awg});
      h.api.hooks['listDevices'] = () async {
        throw const ApiException(
          statusCode: 503,
          errorCode: 'node_unavailable',
        );
      };
      await h.controller.connect();
      expect(h.api.createdAmnezia, isEmpty);
      expect(h.api.attachedAmnezia, isEmpty);
      expect(h.tunnel.amneziaKeyAccounts, isEmpty);
      expect(h.store.deviceIds['user-a'], 'device-current');
    });

    for (final cancel in [false, true]) {
      test('202 binds before polling and honors Cancel ($cancel)', () async {
        final release = Completer<void>();
        final waits = <Duration>[];
        final h = await _amneziaHarness(
          delay: (duration) {
            waits.add(duration);
            return release.future;
          },
        );
        h.api.enrolmentResult = _amneziaProfile(
          activating: true,
          retryAfterSeconds: 3,
        );
        final connecting = h.controller.connect();
        await pumpEventQueue();
        expect(waits, [const Duration(seconds: 3)]);
        expect(h.store.deviceIds['user-a'], 'device-current');
        expect(h.api.readAmnezia, isEmpty);
        expect(h.tunnel.amneziaConnections, isEmpty);
        if (cancel) await h.controller.cancelConnectionAttempt();
        release.complete();
        await connecting;
        expect(h.api.registerDeviceCalls, hasLength(1));
        expect(h.api.attachedAmnezia, hasLength(1));
        expect(h.api.readAmnezia, [if (!cancel) binding]);
        expect(h.tunnel.amneziaConnections, hasLength(cancel ? 0 : 1));
        if (!cancel) {
          expect(h.tunnel.amneziaConnections.single.$2.isReady, isTrue);
        }
        expect(h.controller.currentDeviceId, 'device-current');
        expect(h.api.revokedAmnezia, isEmpty);
        expect(h.tunnel.clearedAmnezia, isEmpty);
      });
    }

    test(
      'activation timeout keeps the slot and the next tap reuses it',
      () async {
        final waits = <Duration>[];
        final h = await _amneziaHarness(
          delay: (duration) async {
            waits.add(duration);
            if (waits.length > 100) {
              throw StateError('Unbounded activation wait');
            }
          },
        );
        final pending = _amneziaProfile(activating: true);
        h.api.enrolmentResult = pending;
        h.api.readResult = pending;
        await h.controller.connect();
        expect(waits, isNotEmpty);
        expect(waits, everyElement(const Duration(seconds: 2)));
        expect(h.api.readAmnezia, hasLength(waits.length));
        expect(h.controller.notice?.messageKey, 'connection.amneziaActivating');
        expect(h.controller.hasAmneziaProfile, isTrue);
        expect(h.tunnel.amneziaConnections, isEmpty);
        h.api.enrolmentResult = null;
        await h.controller.connect();
        expect(h.api.registerDeviceCalls, hasLength(1));
        expect(h.api.attachedAmnezia, [
          for (var tap = 0; tap < 2; tap++)
            ('session-a', 'device-current', h.tunnel.amneziaKey, false),
        ]);
        expect(h.tunnel.amneziaConnections, hasLength(1));
      },
    );

    test('a ready GET arriving after sign-out cannot start a tunnel', () async {
      final h = await _amneziaHarness(profiles: {awg}, delay: (_) async {});
      final release = Completer<void>();
      h.api.enrolmentResult = _amneziaProfile(activating: true);
      h.api.hooks['getAmneziaProfile'] = () => release.future;
      final connecting = h.controller.connect();
      await pumpEventQueue();
      expect(h.api.readAmnezia, [binding]);
      await h.controller.signOut();
      release.complete();
      await connecting;
      expect(h.controller.currentDeviceId, isNull);
      expect(h.tunnel.amneziaConnections, isEmpty);
    });

    test('a mismatched device on GET is never sent to Android', () async {
      final h = await _amneziaHarness(profiles: {awg}, delay: (_) async {});
      h.api.enrolmentResult = _amneziaProfile(activating: true);
      h.api.readResult = _amneziaProfile(deviceId: 'other-device');
      await h.controller.connect();
      expect(h.api.readAmnezia, [binding]);
      expect(h.tunnel.amneziaConnections, isEmpty);
      expect(h.store.deviceIds['user-a'], 'device-current');
      expect(h.controller.notice, isNotNull);
    });

    test(
      'an expired session cannot start a tunnel or change the device',
      () async {
        final h = await _amneziaHarness(profiles: {wg});
        h.api.enrolmentFailure = const ApiException(
          statusCode: 401,
          errorCode: 'unauthorized',
        );
        await h.controller.connect();
        expect(h.controller.isSignedIn, isFalse);
        expect(h.store.storedSession, isNull);
        expect(h.tunnel.amneziaConnections, isEmpty);
        expect(h.api.revokedAmnezia, isEmpty);
        expect(h.api.revokeDeviceIds, isEmpty);
      },
    );

    for (final dualStack in [true, false]) {
      test(
        'IPv6 lock requires a dual-stack GET (dualStack=$dualStack)',
        () async {
          final h = await _amneziaHarness(profiles: {awg});
          h.api.enrolmentFailure = const ApiException(
            statusCode: 409,
            errorCode: 'amneziawg_ipv6_profile_locked',
          );
          h.api.readResult = _amneziaProfile(dualStack: dualStack);
          await h.controller.connect();
          expect(h.api.readAmnezia, [binding]);
          if (dualStack) {
            expect(h.tunnel.amneziaConnections.single.$2.dualStack, isTrue);
          } else {
            expect(h.tunnel.amneziaConnections, isEmpty);
            expect(h.controller.notice, isNotNull);
          }
          expect(h.tunnel.wireGuardConnections, isEmpty);
        },
      );
    }

    for (final (status, code) in [
      (429, 'rate_limited'),
      (503, 'node_unavailable'),
    ]) {
      test(
        '$status Retry-After blocks an early tap and keeps the key',
        () async {
          final h = await _amneziaHarness(profiles: {wg});
          h.api.enrolmentFailure = ApiException(
            statusCode: status,
            errorCode: code,
            retryAfterSeconds: 60,
          );
          await h.controller.connect();
          h.api.enrolmentFailure = null;
          await h.controller.connect();
          expect(h.api.attachedAmnezia, hasLength(1));
          expect(h.tunnel.amneziaConnections, isEmpty);
          expect(h.tunnel.wireGuardConnections, isEmpty);
          expect(h.tunnel.clearedAmnezia, isEmpty);
          expect(h.tunnel.clearedAccountIds, isEmpty);
          expect(h.store.deviceIds['user-a'], 'device-current');
        },
      );
    }

    test(
      'a revoked key needs confirmation before retrying attachment',
      () async {
        final h = await _amneziaHarness(profiles: {wg});
        final oldKey = h.tunnel.amneziaKey;
        h.api.enrolmentFailure = const ApiException(
          statusCode: 409,
          errorCode: 'device_identity_revoked',
        );
        await h.controller.connect();
        expect(h.controller.amneziaRenewalRequired, isTrue);
        h.api.enrolmentFailure = null;
        await h.controller.connect();
        expect(h.controller.amneziaRenewalRequired, isTrue);
        expect(h.api.attachedAmnezia, hasLength(1));
        expect(h.tunnel.amneziaKeyAccounts, hasLength(1));
        expect(h.tunnel.clearedAmnezia, isEmpty);
        expect(h.tunnel.amneziaConnections, isEmpty);
        await h.controller.confirmAmneziaRenewal();
        expect(h.controller.amneziaRenewalRequired, isFalse);
        expect(h.tunnel.clearedAmnezia, [('user-a', 'device-current')]);
        expect(h.tunnel.clearedAccountIds, isEmpty);
        expect(h.tunnel.amneziaKey, isNot(oldKey));
        expect(h.api.attachedAmnezia.last.$3, h.tunnel.amneziaKey);
        expect(h.tunnel.amneziaConnections, hasLength(1));
        expect(h.api.revokedAmnezia, isEmpty);
        expect(h.api.revokeDeviceIds, isEmpty);
      },
    );

    test(
      'a refused slot uses the account quota, not a local default',
      () async {
        final h = await _amneziaHarness();
        h.api.profiles.add(wg);
        h.api.updateDevices();
        h.api.enrolmentFailure = const ApiException(
          statusCode: 409,
          errorCode: 'device_limit',
        );
        await h.controller.connect();
        expect(h.controller.notice?.titleKey, 'devices.used');
        expect(h.controller.notice?.arguments['count'], 1);
        expect(h.controller.notice?.arguments['limit'], 1);
        expect(h.tunnel.clearedAmnezia, isEmpty);
      },
    );

    test('server reference stays separate from the diagnostic code', () async {
      final h = await _amneziaHarness();
      h.api.enrolmentFailure = const ApiException(
        statusCode: 500,
        errorCode: 'server_error',
        requestId: 'req-test-01',
      );
      await h.controller.connect();
      expect(h.controller.notice?.requestId, 'req-test-01');
      expect(
        h.controller.notice?.diagnosticCode,
        isNot(contains('req-test-01')),
      );
      expect(h.tunnel.amneziaConnections, isEmpty);
    });

    test('WireGuard attaches to an AmneziaWG-only device at quota', () async {
      final h = await _amneziaHarness(profiles: {awg}, dualStack: true);
      expect(h.controller.amneziaOnlyProfile, isTrue);
      await h.controller.selectProtocol(wg);
      await h.controller.connect();
      expect(h.api.registerDeviceCalls, isEmpty);
      expect(h.api.attachedWireGuard, [
        ('session-a', 'device-current', h.tunnel.wireGuardPublicKey, false),
      ]);
      expect(
        h.tunnel.wireGuardConnections.single.configuration.deviceId,
        'device-current',
      );
      expect(h.api.revokedAmnezia, isEmpty);
      expect(h.tunnel.clearedAccountIds, isEmpty);
    });

    const revokedWireGuard = ApiException(
      statusCode: 409,
      errorCode: 'device_identity_revoked',
    );

    for (final secondRefusal in [false, true]) {
      test(
        'renews only the rejected WG attachment once (refused twice=$secondRefusal)',
        () async {
          final h = await _amneziaHarness(
            profiles: {awg},
            preference: ProtocolPreference.wireGuard,
            guest: true,
            dualStack: true,
          );
          final original = h.tunnel.wireGuardPublicKey;
          final preserved = h.tunnel.amneziaKey;
          h.api.attachWireGuardFailures.addAll([
            revokedWireGuard,
            if (secondRefusal) revokedWireGuard,
          ]);
          await h.controller.connect();
          expect(h.tunnel.renewedWireGuard, [
            ('user-a', 'device-current', original),
          ]);
          expect(h.api.attachedWireGuard, [
            ('session-a', 'device-current', original, false),
            ('session-a', 'device-current', h.tunnel.wireGuardPublicKey, false),
          ]);
          expect(h.tunnel.wireGuardPublicKey, isNot(original));
          expect(
            h.tunnel.wireGuardConnections,
            hasLength(secondRefusal ? 0 : 1),
          );
          expect(h.api.registerDeviceCalls, isEmpty);
          expect(h.api.revokeDeviceIds, isEmpty);
          expect(h.api.revokedAmnezia, isEmpty);
          expect(h.tunnel.clearedAmnezia, isEmpty);
          expect(h.tunnel.clearedAccountIds, isEmpty);
          expect(h.tunnel.amneziaKey, preserved);
          expect(h.controller.amneziaOnlyProfile, secondRefusal);
          expect(h.controller.currentDeviceId, 'device-current');
          expect(h.store.deviceIds['user-a'], 'device-current');
        },
      );
    }

    test(
      'a WireGuard attachment conflict cannot trigger key replacement',
      () async {
        final h = await _amneziaHarness(
          profiles: {awg},
          preference: ProtocolPreference.wireGuard,
        );
        h.api.attachWireGuardFailures.add(
          const ApiException(
            statusCode: 409,
            errorCode: 'wireguard_profile_exists',
          ),
        );
        await h.controller.connect();
        expect(h.tunnel.renewedWireGuard, isEmpty);
        expect(h.api.attachedWireGuard, hasLength(1));
        expect(h.tunnel.clearedAccountIds, isEmpty);
        expect(h.controller.amneziaOnlyProfile, isTrue);
      },
    );

    for (final beforeRenewal in [false, true]) {
      test(
        'a cancelled WG attachment never retries (before renewal=$beforeRenewal)',
        () async {
          final h = await _amneziaHarness(
            profiles: {awg},
            preference: ProtocolPreference.wireGuard,
          );
          final entered = Completer<void>();
          final release = Completer<void>();
          Future<void> wait() {
            entered.complete();
            return release.future;
          }

          if (beforeRenewal) {
            h.api.hooks['attachWireGuardProfile'] = wait;
          } else {
            h.tunnel.hooks['renewRevokedWireGuardKey'] = wait;
          }
          h.api.attachWireGuardFailures.add(revokedWireGuard);
          final connecting = h.controller.connect();
          await entered.future;
          if (beforeRenewal) {
            await h.controller.cancelConnectionAttempt();
          } else {
            await h.controller.signOut();
          }
          release.complete();
          await connecting;
          expect(h.tunnel.renewedWireGuard, hasLength(beforeRenewal ? 0 : 1));
          expect(h.api.attachedWireGuard, hasLength(1));
          expect(h.api.registerDeviceCalls, isEmpty);
          expect(h.tunnel.wireGuardConnections, isEmpty);
          expect(h.api.revokedAmnezia, isEmpty);
          expect(h.api.revokeDeviceIds, isEmpty);
        },
      );
    }

    test('a location change releases AmneziaWG itself and keeps the other '
        'profiles', () async {
      final h = await _amneziaHarness(
        profiles: {awg, wg, VpnProtocol.openVpn},
        preference: ProtocolPreference.wireGuard,
      );
      expect(h.controller.canChangeLocation, isTrue);
      await h.controller.changeLocationAndConnect(_frankfurt02);
      expect(h.api.revokedAmnezia, [binding]);
      expect(h.tunnel.clearedAmnezia, [('user-a', 'device-current')]);
      expect(h.api.revokeOpenVpnProfileIds, isEmpty);
      expect(h.api.revokeDeviceIds, isEmpty);
      expect(h.tunnel.clearedAccountIds, isEmpty);
      expect(h.controller.hasAmneziaProfile, isFalse);
      expect(h.controller.notice, isNull);
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      expect(h.tunnel.wireGuardConnections, hasLength(1));
      // The quick tile is told of this work, and of its end (A7).
      expect(h.tunnel.appRequests, [true, false]);
    });

    // VM campaign of 14/12, D3: Android destroys the sockets of the VPN's
    // network as the tunnel stops, and the release that follows died with
    // them, which left the user disconnected.
    test('a release the network dropped as the tunnel stopped is sent '
        'again', () async {
      final pauses = <Duration>[];
      final h = await _amneziaHarness(
        profiles: {awg, wg, VpnProtocol.openVpn},
        preference: ProtocolPreference.wireGuard,
        delay: (pause) async => pauses.add(pause),
      );
      h.api.revokeNetworkFailures.add(
        const ApiNetworkException(stage: 'http', family: 'ipv4'),
      );
      await h.controller.changeLocationAndConnect(_frankfurt02);
      expect(h.api.revokedAmnezia, [binding, binding]);
      expect(pauses.first, const Duration(milliseconds: 400));
      expect(h.controller.notice, isNull);
      expect(h.controller.hasAmneziaProfile, isFalse);
      expect(h.tunnel.clearedAmnezia, [('user-a', 'device-current')]);
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      expect(h.tunnel.wireGuardConnections, hasLength(1));
    });

    test('the catalogue read lost as the tunnel stopped is read again: an '
        'AmneziaWG change of location goes on', () async {
      final pauses = <Duration>[];
      final h = await _amneziaHarness(
        profiles: {awg, wg, VpnProtocol.openVpn},
        delay: (pause) async => pauses.add(pause),
      );
      final second = Location.fromJson({
        'id': _frankfurt02.id,
        'city': _frankfurt02.city,
        'country_code': _frankfurt02.countryCode,
        'display_name': _frankfurt02.displayName,
        'supported_protocols': ['wireguard', 'openvpn', 'amneziawg'],
        'supported_ip_families': ['ipv4'],
        'protocol_capabilities': {
          'amneziawg': {
            'protocol_versions': ['3.1'],
            'supported_ip_families': ['ipv4'],
          },
        },
      });
      h.api.locationsResult = [h.api.locationsResult.first, second];
      await h.controller.refreshLocations();
      await h.controller.connect();
      h.tunnel.emitConnected(awg);
      await pumpEventQueue();
      expect(h.controller.isConnected, isTrue);
      var reads = 0;
      h.api.hooks['locations'] = () async {
        if (reads++ == 0) {
          throw const ApiNetworkException(stage: 'http', family: 'ipv4');
        }
      };
      // The tile is told of the change before its tunnel stops (A7).
      h.tunnel.appRequests.clear();
      List<bool>? toldAtStop;
      h.tunnel.hooks['disconnect'] = () async {
        toldAtStop ??= List.of(h.tunnel.appRequests);
      };
      await h.controller.changeLocationAndConnect(second);
      expect(toldAtStop, [true]);
      expect(h.tunnel.appRequests, [true, false]);
      expect(reads, greaterThan(1));
      expect(pauses.first, const Duration(milliseconds: 400));
      expect(h.controller.notice?.messageKey, isNot(contains('network')));
      expect(h.api.revokedAmnezia, [binding]);
      expect(h.controller.selectedLocation?.id, second.id);
    });

    test('with no tunnel just stopped, a catalogue the network refuses is '
        'read once', () async {
      final pauses = <Duration>[];
      final h = await _amneziaHarness(
        profiles: {awg, wg},
        delay: (pause) async => pauses.add(pause),
      );
      var reads = 0;
      h.api.hooks['locations'] = () async {
        reads++;
        throw const ApiNetworkException(stage: 'connect', family: 'ipv4');
      };
      await h.controller.connect();
      expect(reads, 1);
      expect(pauses, isEmpty);
      expect(h.controller.isConnected, isFalse);
    });

    test('a release whose answer was lost finds the profile gone and the '
        'move goes on', () async {
      final h = await _amneziaHarness(
        profiles: {awg, wg, VpnProtocol.openVpn},
        preference: ProtocolPreference.wireGuard,
        delay: (_) async {},
      );
      h.api.revokeAnswerLost = true;
      await h.controller.changeLocationAndConnect(_frankfurt02);
      expect(h.api.revokedAmnezia, [binding, binding]);
      expect(h.controller.notice, isNull);
      expect(h.controller.hasAmneziaProfile, isFalse);
      expect(h.tunnel.clearedAmnezia, [('user-a', 'device-current')]);
      expect(h.tunnel.wireGuardConnections, hasLength(1));
    });

    test('a release answered by a gateway in place of the API is sent '
        'again', () async {
      final h = await _amneziaHarness(
        profiles: {awg, wg, VpnProtocol.openVpn},
        preference: ProtocolPreference.wireGuard,
        delay: (_) async {},
      );
      h.api.revokeNetworkFailures.add(
        const ApiException(statusCode: 502, errorCode: 'api_error'),
      );
      await h.controller.changeLocationAndConnect(_frankfurt02);
      expect(h.api.revokedAmnezia, [binding, binding]);
      expect(h.controller.notice, isNull);
      expect(h.tunnel.clearedAmnezia, [('user-a', 'device-current')]);
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      expect(h.tunnel.wireGuardConnections, hasLength(1));
    });

    test('a cancellation between two sends of a release ends the move at '
        'once', () async {
      final pause = Completer<void>();
      final h = await _amneziaHarness(
        profiles: {awg, wg},
        preference: ProtocolPreference.wireGuard,
        delay: (_) => pause.future,
      );
      h.api.revokeNetworkFailures.add(const ApiNetworkException());
      final moving = h.controller.changeLocationAndConnect(_frankfurt02);
      await pumpEventQueue();
      expect(h.api.revokedAmnezia, [binding]);
      await h.controller.cancelConnectionAttempt();
      await pumpEventQueue();
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.isChangingLocation, isFalse);
      pause.complete();
      await moving;
      expect(h.api.revokedAmnezia, [binding]);
      expect(h.tunnel.clearedAmnezia, isEmpty);
      expect(h.tunnel.wireGuardConnections, isEmpty);
    });

    test('a release the network keeps dropping is given up after three '
        'sends, and one that timed out is not sent again', () async {
      final h = await _amneziaHarness(
        profiles: {awg, wg},
        preference: ProtocolPreference.wireGuard,
        delay: (_) async {},
      );
      h.api.revokeNetworkFailures.addAll(const [
        ApiNetworkException(stage: 'http', family: 'ipv4'),
        ApiNetworkException(stage: 'connect', family: 'ipv4'),
        ApiNetworkException(),
      ]);
      await h.controller.changeLocationAndConnect(_frankfurt02);
      expect(h.api.revokedAmnezia, [binding, binding, binding]);
      expect(h.controller.notice, isNotNull);
      expect(h.controller.hasAmneziaProfile, isTrue);
      expect(h.tunnel.clearedAmnezia, isEmpty);
      expect(h.tunnel.wireGuardConnections, isEmpty);
      expect(h.tunnel.appRequests.last, isFalse);

      h.api.revokedAmnezia.clear();
      h.api.revokeNetworkFailures.add(
        const ApiNetworkException(code: 'network_timeout'),
      );
      await h.controller.changeLocationAndConnect(_frankfurt02);
      expect(h.api.revokedAmnezia, [binding]);
      expect(h.controller.hasAmneziaProfile, isTrue);
    });

    test('a profile attached after the choice of a location is released at '
        'the connection', () async {
      final h = await _amneziaHarness(
        profiles: {wg, VpnProtocol.openVpn},
        preference: ProtocolPreference.wireGuard,
      );
      await h.controller.selectLocation(_frankfurt02);
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      h.api.profiles.add(awg);
      h.api.updateDevices();
      await h.controller.connect();
      expect(h.controller.notice, isNull);
      expect(h.api.revokedAmnezia, [binding]);
      expect(h.api.revokeOpenVpnProfileIds, isEmpty);
      expect(h.api.revokeDeviceIds, isEmpty);
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      expect(h.preferences.selectedLocation, _frankfurt02.id);
      expect(h.tunnel.wireGuardConnections, hasLength(1));
    });

    test('a device whose only profile is AmneziaWG is registered again at '
        'the new location', () async {
      final h = await _amneziaHarness(
        profiles: {awg},
        preference: ProtocolPreference.wireGuard,
      );
      await h.controller.changeLocationAndConnect(_frankfurt02);
      expect(h.api.revokedAmnezia, [binding]);
      // The API removes the device with its last profile: no DELETE of the
      // device, and the local identity that named it is replaced.
      expect(h.api.revokeDeviceIds, isEmpty);
      expect(h.tunnel.clearedAccountIds, ['user-a']);
      expect(h.controller.notice, isNull);
      expect(h.api.registerDeviceCalls, hasLength(1));
      expect(h.tunnel.wireGuardConnections, hasLength(1));
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
    });

    test(
      'a release the API refuses moves nothing and keeps the profile',
      () async {
        final h = await _amneziaHarness(
          profiles: {awg, wg},
          preference: ProtocolPreference.wireGuard,
        );
        h.api.revokeFailure = const ApiException(
          statusCode: 503,
          errorCode: 'node_unavailable',
        );
        await h.controller.changeLocationAndConnect(_frankfurt02);
        expect(h.api.revokedAmnezia, [binding]);
        expect(h.controller.notice, isNotNull);
        expect(h.controller.hasAmneziaProfile, isTrue);
        expect(h.tunnel.clearedAmnezia, isEmpty);
        expect(h.tunnel.clearedAccountIds, isEmpty);
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.api.startMigrationCalls, isEmpty);
        expect(h.tunnel.wireGuardConnections, isEmpty);
      },
    );

    test('an attachment racing the move never costs OpenVPN, and the next '
        'attempt releases it', () async {
      final h = await _amneziaHarness(
        profiles: {wg, VpnProtocol.openVpn},
        preference: ProtocolPreference.wireGuard,
      );
      await h.controller.selectLocation(_frankfurt02);
      h.api.hooks['registerDevice'] = () async {
        h.api.hooks.remove('registerDevice');
        h.api.profiles.add(awg);
        h.api.updateDevices();
        throw const ApiException(
          statusCode: 409,
          errorCode: 'device_location_locked',
        );
      };
      await h.controller.connect();
      expect(h.controller.notice, isNotNull);
      expect(h.api.revokeOpenVpnProfileIds, isEmpty);
      expect(h.api.revokedAmnezia, isEmpty);
      expect(h.api.revokeDeviceIds, isEmpty);
      expect(h.tunnel.wireGuardConnections, isEmpty);
      await h.controller.connect();
      expect(h.api.revokedAmnezia, [binding]);
      expect(h.api.revokeOpenVpnProfileIds, isEmpty);
      expect(h.api.revokeDeviceIds, isEmpty);
      expect(h.tunnel.wireGuardConnections, hasLength(1));
    });

    test('profile removal is refused until the tunnel has stopped', () async {
      final h = await _amneziaHarness(profiles: {awg});
      h.tunnel.emitConnected(awg);
      await pumpEventQueue();
      expect(h.controller.canRevokeAmneziaProfile, isFalse);
      expect(await h.controller.revokeAmneziaProfile(), isFalse);
      expect(h.api.revokedAmnezia, isEmpty);
      expect(h.tunnel.clearedAccountIds, isEmpty);
      expect(h.controller.isConnected, isTrue);
    });

    for (final last in [false, true]) {
      test(
        'explicit profile removal (last=$last) cleans only its scope',
        () async {
          final h = await _amneziaHarness(profiles: {awg, if (!last) wg});
          expect(h.controller.hasAmneziaProfile, isTrue);
          expect(h.controller.canRevokeAmneziaProfile, isTrue);
          expect(h.controller.amneziaOnlyProfile, last);
          expect(await h.controller.revokeAmneziaProfile(), isTrue);
          expect(h.api.revokedAmnezia, [binding]);
          expect(h.api.revokeDeviceIds, isEmpty);
          expect(h.controller.hasAmneziaProfile, isFalse);
          expect(h.tunnel.clearedAmnezia, [
            if (!last) ('user-a', 'device-current'),
          ]);
          expect(h.tunnel.clearedAccountIds, [if (last) 'user-a']);
          expect(h.tunnel.clearedExpectedDeviceIds, [
            if (last) 'device-current',
          ]);
          expect(h.controller.currentDeviceId, last ? null : 'device-current');
          expect(h.store.deviceIds['user-a'], last ? null : 'device-current');
        },
      );
    }

    test('a changed removal scope requires another confirmation', () async {
      final h = await _amneziaHarness(profiles: {awg, wg});
      expect(h.controller.amneziaOnlyProfile, isFalse);
      h.api.profiles.remove(wg);
      h.api.updateDevices();
      expect(await h.controller.revokeAmneziaProfile(), isFalse);
      expect(h.controller.amneziaOnlyProfile, isTrue);
      expect(h.api.revokedAmnezia, isEmpty);
      expect(h.tunnel.clearedAmnezia, isEmpty);
      expect(h.tunnel.clearedAccountIds, isEmpty);
    });

    test('failed removal keeps the binding and native identity', () async {
      final h = await _amneziaHarness(profiles: {awg});
      h.api.revokeFailure = const ApiException(
        statusCode: 503,
        errorCode: 'node_unavailable',
      );
      expect(await h.controller.revokeAmneziaProfile(), isFalse);
      expect(h.controller.hasAmneziaProfile, isTrue);
      expect(h.tunnel.clearedAmnezia, isEmpty);
      expect(h.tunnel.clearedAccountIds, isEmpty);
      expect(h.store.deviceIds['user-a'], 'device-current');
    });
  });
}
