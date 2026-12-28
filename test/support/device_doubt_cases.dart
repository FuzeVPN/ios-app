part of '../app_controller_test.dart';

/// One device of the account, as the API keeps it.
class _CloudDevice {
  _CloudDevice(this.id, this.location);

  final String id;
  String location;
  String? wireGuardKey;
  String? amneziaKey;
}

/// The API's own state, which the app only learns from its answers.
class _Cloud {
  int limit = 1;
  final devices = <String, _CloudDevice>{};
  final revokedKeys = <String>{};
  // The address the nodes serve now: a profile naming another one is silent.
  String node = '198.51.100.10';
  bool reachable = true;

  /// The network lets nothing through to the nodes.
  bool nodesCut = false;

  /// The node of an AmneziaWG profile sent no recent report.
  bool amneziaPending = false;
  final requests = <String>[];

  /// Run once as the named request arrives, then once it is processed. A
  /// throw loses the request, or its answer only.
  final beforeRequest = <String, Future<void> Function()>{};
  final afterRequest = <String, Future<void> Function()>{};
  int _created = 0;

  _CloudDevice get only => devices.values.single;

  Future<T> answer<T>(String request, T Function() process) async {
    if (!reachable) throw const ApiNetworkException();
    await beforeRequest.remove(request)?.call();
    requests.add(request);
    final result = process();
    await afterRequest.remove(request)?.call();
    return result;
  }

  int count(String request) => requests.where((r) => r == request).length;

  _CloudDevice create(String location) {
    if (devices.length >= limit) _refuse(409, 'device_limit');
    final device = _CloudDevice('device-${++_created}', location);
    return devices[device.id] = device;
  }

  _CloudDevice device(String id) => devices[id] ?? _refuse(404, 'not_found');

  void checkKey(String key) {
    if (revokedKeys.contains(key)) _refuse(409, 'device_identity_revoked');
  }

  /// Another phone of the account, or the server, removes this device.
  void removeElsewhere() {
    for (final device in devices.values) {
      revokedKeys.addAll([?device.wireGuardKey, ?device.amneziaKey]);
    }
    devices.clear();
  }

  static Never _refuse(int status, String code) =>
      throw ApiException(statusCode: status, errorCode: code);
}

class _CloudApi extends _StealthApi implements AmneziaApiRepository {
  _CloudApi(this.cloud);

  final _Cloud cloud;

  @override
  Future<DeviceList> listDevices(String token) => cloud.answer(
    'list',
    () => DeviceList(
      limit: cloud.limit,
      devices: [
        for (final device in cloud.devices.values)
          VpnDevice(
            deviceId: device.id,
            name: 'FuzeVPN',
            createdAt: null,
            location: locationsResult.firstWhere(
              (location) => location.id == device.location,
            ),
            profiles: [
              if (device.wireGuardKey != null)
                const VpnProfile(
                  protocol: VpnProtocol.wireGuard,
                  status: 'active',
                ),
              if (device.amneziaKey != null)
                const VpnProfile(
                  protocol: VpnProtocol.amneziaWg,
                  status: 'active',
                ),
            ],
          ),
      ],
    ),
  );

  DeviceConfiguration _wireGuard(_CloudDevice device) => DeviceConfiguration(
    deviceId: device.id,
    address: '10.10.0.2/32',
    dns: const <String>['1.1.1.1', '1.0.0.1'],
    serverPublicKey: 'server-public-key-only',
    endpoint: '${cloud.node}:51820',
    allowedIps: const <String>['0.0.0.0/0'],
  );

  bool get amneziaDualStack => false;

  AmneziaProfile _amnezia(_CloudDevice device) => AmneziaProfile.fromJson({
    'schema_version': 1,
    'protocol': 'amneziawg',
    'protocol_version': '3.1',
    'device_id': device.id,
    'location_id': device.location,
    'state': cloud.amneziaPending ? 'activating' : 'ready',
    if (!cloud.amneziaPending) ..._amneziaTunnel(device),
  });

  Map<String, Object?> _amneziaTunnel(_CloudDevice device) => {
    'endpoint': '${cloud.node}:51821',
    'server_public_key': '3p7bfXt9wbTTW2HC7OQ1Nz+DQ8hbeGdNrfx+FG+IK08=',
    'ip_families': ['ipv4', if (amneziaDualStack) 'ipv6'],
    'addresses': [
      '10.240.0.2/32',
      if (amneziaDualStack) 'fd0d:295d:995b:1234::2/128',
    ],
    'allowed_ips': ['0.0.0.0/0', if (amneziaDualStack) '::/0'],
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
  };

  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) => cloud.answer('register', () {
    cloud.checkKey(publicKey);
    final device =
        cloud.devices.values
            .where((device) => device.wireGuardKey == publicKey)
            .firstOrNull ??
        (cloud.create(locationId)..wireGuardKey = publicKey);
    if (device.location != locationId && device.amneziaKey != null) {
      _Cloud._refuse(409, 'device_location_locked');
    }
    device.location = locationId;
    return _wireGuard(device);
  });

  @override
  Future<DeviceConfiguration> attachWireGuardProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  }) => cloud.answer('attach wireguard', () {
    final device = cloud.device(deviceId);
    cloud.checkKey(publicKey);
    device.wireGuardKey = publicKey;
    return _wireGuard(device);
  });

  @override
  Future<AmneziaProfile> createAmneziaDevice({
    required String token,
    required String name,
    required String locationId,
    required String publicKey,
    bool requestIpv6 = false,
  }) => cloud.answer('create amneziawg', () {
    cloud.checkKey(publicKey);
    return _amnezia(
      cloud.devices.values
              .where((device) => device.amneziaKey == publicKey)
              .firstOrNull ??
          (cloud.create(locationId)..amneziaKey = publicKey),
    );
  });

  @override
  Future<AmneziaProfile> attachAmneziaProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  }) => cloud.answer('attach amneziawg', () {
    final device = cloud.device(deviceId);
    cloud.checkKey(publicKey);
    device.amneziaKey = publicKey;
    return _amnezia(device);
  });

  @override
  Future<AmneziaProfile> getAmneziaProfile({
    required String token,
    required String deviceId,
  }) => cloud.answer('read amneziawg', () => _amnezia(cloud.device(deviceId)));

  @override
  Future<void> revokeAmneziaProfile({
    required String token,
    required String deviceId,
  }) => cloud.answer('release amneziawg', () {
    final device = cloud.device(deviceId);
    final key = device.amneziaKey;
    if (key == null) _Cloud._refuse(404, 'not_found');
    cloud.revokedKeys.add(key);
    device.amneziaKey = null;
    if (device.wireGuardKey == null) cloud.devices.remove(device.id);
  });

  @override
  Future<StealthEntries> stealthEntries({
    required String token,
    required String deviceId,
    required List<String> transports,
    required StealthEngineVersion engineVersion,
  }) async {
    await cloud.answer('stealth', () => cloud.device(deviceId));
    return super.stealthEntries(
      token: token,
      deviceId: deviceId,
      transports: transports,
      engineVersion: engineVersion,
    );
  }
}

/// What native code keeps across launches: keys, prepared profiles, the
/// current device and the mark of an AmneziaWG release.
class _Handset {
  String? device;
  String? wireGuardKey;
  String? amneziaKey;
  bool releasePending = false;
  final firstRegistrations = <String, (String, Location)>{};
  bool failRegistrationWrite = false;
  // Delays the end of the write of the current device.
  Future<void>? binding;
  // Device, location, key and node of each prepared profile.
  final prepared = <VpnProtocol, (String, String, String, String)>{};
  int _keys = 0;

  String newKey(String kind) => '$kind-key-${++_keys}';

  void eraseAmneziaKey() {
    amneziaKey = null;
    releasePending = false;
  }

  /// StorageModule.commitDevice.
  void bind(String? next, {String? enrolled}) {
    if (next != null && next == device) return;
    firstRegistrations.removeWhere((_, record) => record.$1 == wireGuardKey);
    prepared.clear();
    if ((device != null || next == null) &&
        (enrolled == null || enrolled != amneziaKey)) {
      eraseAmneziaKey();
    }
    device = next;
  }
}

class _HandsetStore extends _FakeSessionStore implements AmneziaIdentityStore {
  _HandsetStore(this.handset);

  final _Handset handset;

  @override
  Future<String?> readCurrentDeviceId({required String userId}) async =>
      handset.device;

  @override
  Future<void> writeCurrentDeviceId({
    required String userId,
    required String deviceId,
  }) async {
    handset.bind(deviceId);
    await handset.binding;
  }

  @override
  Future<void> writeAmneziaDeviceId({
    required String userId,
    required String deviceId,
    required String publicKey,
  }) async => handset.bind(deviceId, enrolled: publicKey);

  @override
  Future<void> clearCurrentDeviceId({required String userId}) async =>
      handset.bind(null);

  @override
  Future<bool> readAmneziaRelease({required String userId}) async =>
      handset.releasePending;

  @override
  Future<void> writeAmneziaRelease({
    required String userId,
    required bool pending,
  }) async => handset.releasePending = pending;
}

class _HandsetTunnel extends _StealthTunnel
    implements
        PreparedVpnGateway,
        AmneziaNativeGateway,
        WireGuardRegistrationGateway {
  _HandsetTunnel(this.handset, this.cloud);

  final _Handset handset;
  final _Cloud cloud;
  final starts = <ProtocolPreference>[];

  void _requireDevice(String? device) {
    if (handset.device != device) {
      throw const NativeVpnException('session_operation_cancelled');
    }
  }

  @override
  Future<String> getOrCreateWireGuardPublicKey({
    required String accountId,
  }) async => handset.wireGuardKey ??= handset.newKey('wireguard');

  @override
  Future<Location?> readWireGuardRegistration({
    required String accountId,
  }) async {
    final pending = handset.firstRegistrations[accountId];
    if (pending == null || pending.$1 != handset.wireGuardKey) return null;
    return pending.$2;
  }

  @override
  Future<void> rememberWireGuardRegistration({
    required String accountId,
    required String publicKey,
    required Location location,
  }) async {
    _requireDevice(null);
    if (handset.failRegistrationWrite) {
      throw const NativeVpnException('secure_storage_write_failed');
    }
    expect(publicKey, handset.wireGuardKey);
    handset.firstRegistrations[accountId] = (
      publicKey,
      Location(
        id: location.id,
        city: location.city,
        countryCode: location.countryCode,
        displayName: location.displayName,
        supportedProtocols: const {VpnProtocol.wireGuard},
      ),
    );
  }

  @override
  Future<String> getOrCreateAmneziaPublicKey({
    required String accountId,
  }) async => handset.amneziaKey ??= handset.newKey('amneziawg');

  @override
  Future<String> renewRevokedWireGuardKey({
    required String accountId,
    required String deviceId,
    required String publicKey,
  }) async {
    _requireDevice(deviceId);
    expect(handset.wireGuardKey, publicKey);
    handset.prepared.remove(VpnProtocol.wireGuard);
    return handset.wireGuardKey = handset.newKey('wireguard');
  }

  @override
  Future<void> clearAmneziaIdentity({
    required String accountId,
    required String? deviceId,
  }) async {
    _requireDevice(deviceId);
    handset
      ..eraseAmneziaKey()
      ..prepared.remove(VpnProtocol.amneziaWg);
  }

  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) async {
    _requireDevice(expectedDeviceId);
    handset
      ..eraseAmneziaKey()
      ..wireGuardKey = null
      ..prepared.clear();
  }

  @override
  Future<void> cacheWireGuardProfile({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
    required String publicKey,
  }) async {
    _requireDevice(configuration.deviceId);
    handset.prepared[VpnProtocol.wireGuard] = (
      configuration.deviceId,
      location.id,
      publicKey,
      configuration.endpoint.split(':').first,
    );
  }

  @override
  Future<void> cacheAmneziaProfile({
    required String accountId,
    required AmneziaProfile profile,
    required Location location,
    required String publicKey,
  }) async {
    _requireDevice(profile.deviceId);
    handset.prepared[VpnProtocol.amneziaWg] = (
      profile.deviceId,
      location.id,
      publicKey,
      cloud.node,
    );
  }

  bool _usable(VpnProtocol protocol, String deviceId, String locationId) {
    final profile = handset.prepared[protocol];
    return profile != null &&
        profile.$1 == deviceId &&
        profile.$2 == locationId &&
        profile.$3 ==
            (protocol == VpnProtocol.wireGuard
                ? handset.wireGuardKey
                : handset.amneziaKey);
  }

  @override
  Future<bool> hasCachedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  }) async => _usable(
    amnezia ? VpnProtocol.amneziaWg : VpnProtocol.wireGuard,
    deviceId,
    locationId,
  );

  @override
  Future<void> discardPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  }) async => handset.prepared.remove(
    amnezia ? VpnProtocol.amneziaWg : VpnProtocol.wireGuard,
  );

  /// A peer answers only the key, location and address the API has now.
  bool _answers(VpnProtocol protocol) {
    final (deviceId, location, key, node) = handset.prepared[protocol]!;
    final device = cloud.devices[deviceId];
    return !cloud.nodesCut &&
        device != null &&
        device.location == location &&
        node == cloud.node &&
        key ==
            (protocol == VpnProtocol.wireGuard
                ? device.wireGuardKey
                : device.amneziaKey);
  }

  @override
  Future<void> connectPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required ProtocolPreference preference,
  }) async {
    starts.add(preference);
    final usable = [
      for (final protocol in switch (preference) {
        ProtocolPreference.amneziaWg => [VpnProtocol.amneziaWg],
        ProtocolPreference.automatic => [
          VpnProtocol.wireGuard,
          VpnProtocol.amneziaWg,
        ],
        _ => [VpnProtocol.wireGuard],
      })
        if (_usable(protocol, deviceId, locationId)) protocol,
    ];
    if (usable.isEmpty) {
      throw const NativeVpnException('cached_profile_unavailable');
    }
    final answering = usable.where(_answers).firstOrNull;
    if (answering == null) {
      throw NativeVpnException(
        preference == ProtocolPreference.stealth
            ? 'stealth_handshake_timeout'
            : 'wireguard_handshake_timeout',
      );
    }
    emitState(
      VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: answering,
        locationId: locationId,
      ),
    );
  }

  @override
  Future<void> connectAmneziaWg({
    required String accountId,
    required AmneziaProfile profile,
    required Location location,
  }) => connectPreparedProfile(
    accountId: accountId,
    deviceId: profile.deviceId,
    locationId: location.id,
    preference: ProtocolPreference.amneziaWg,
  );
}

Location _cloudLocation(String id, {bool wireGuard = true}) =>
    Location.fromJson({
      'id': id,
      'city': 'Frankfurt',
      'country_code': 'DE',
      'display_name': id,
      'supported_protocols': [
        if (wireGuard) ...['wireguard', 'openvpn'],
        'amneziawg',
      ],
      'supported_ip_families': ['ipv4'],
      'protocol_capabilities': {
        'amneziawg': {
          'protocol_versions': ['3.1'],
          'supported_ip_families': ['ipv4'],
        },
      },
    });

/// The app on one handset, which can be closed at any point and opened again.
class _CloudApp {
  _CloudApp(ProtocolPreference preference)
    : preferences = _FakePreferences()
        ..selectedLocation = 'frankfurt-01'
        ..selectedProtocol = preference.storageValue;

  final _FakePreferences preferences;
  final cloud = _Cloud();
  final handset = _Handset();
  late VpnAppController controller;
  late _CloudApi api;
  late _HandsetTunnel tunnel;
  bool _closed = true;

  Future<void> open() async {
    api = _CloudApi(cloud)
      ..profilesByToken['session-a'] = _profile('user-a')
      ..locationsResult = [
        _cloudLocation('frankfurt-01'),
        _cloudLocation('frankfurt-02'),
        _cloudLocation('frankfurt-03', wireGuard: false),
      ];
    tunnel = _HandsetTunnel(handset, cloud);
    controller = _controller(
      api: api,
      store: _HandsetStore(handset)..storedSession = _session('session-a'),
      preferences: preferences,
      tunnel: tunnel,
      migrationDelay: (_) async {},
    );
    _closed = false;
    await controller.initialize();
    await settle();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    controller.dispose();
  }

  /// iOS ends the app here: nothing after this point runs any more.
  Future<Never> killedHere() {
    close();
    return Completer<Never>().future;
  }

  Future<void> settle() => pumpEventQueue(times: 60);

  Location location(String id) =>
      controller.locations.firstWhere((location) => location.id == id);

  Future<void> choose(String id) async {
    await controller.selectLocation(location(id));
    await settle();
  }

  Future<void> prefer(ProtocolPreference preference) async {
    await controller.selectProtocolPreference(preference);
    await settle();
  }

  Future<void> tap() async {
    await controller.connect();
    await settle();
  }

  Future<void> stop() async {
    await controller.disconnect();
    tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
    await settle();
  }

  void expectConnected(String location, [VpnProtocol? protocol]) {
    expect(controller.notice?.arguments, isNull);
    expect(controller.isConnected, isTrue);
    expect(controller.tunnelState.locationId, location);
    if (protocol != null) expect(controller.tunnelState.protocol, protocol);
    expect(cloud.only.id, handset.device);
    expect(cloud.only.location, location);
  }

  /// Every profile the app relies on is one the API still knows.
  void expectBothProfilesReady() {
    expect(cloud.only.wireGuardKey, handset.wireGuardKey);
    expect(cloud.only.amneziaKey, handset.amneziaKey);
    expect(handset.wireGuardKey, isNotNull);
    expect(handset.amneziaKey, isNotNull);
    expect(handset.prepared.keys, hasLength(2));
    expect(handset.releasePending, isFalse);
  }
}

Future<_CloudApp> _cloudApp(
  ProtocolPreference preference, {
  void Function(_CloudApp)? prepare,
}) async {
  final app = _CloudApp(preference);
  prepare?.call(app);
  addTearDown(app.close);
  await app.open();
  return app;
}

void deviceDoubtTests() {
  const lost = ApiNetworkException(stage: 'http', family: 'ipv4');
  const automatic = ProtocolPreference.automatic;
  const wireGuard = ProtocolPreference.wireGuard;
  const amnezia = ProtocolPreference.amneziaWg;
  const stealth = ProtocolPreference.stealth;

  group('a device moved without the app knowing', () {
    for (final preference in [automatic, wireGuard]) {
      test('$preference: a lost registration answer does not block the return '
          'to the previous location', () async {
        final app = await _cloudApp(preference);
        await app.tap();
        app.expectConnected('frankfurt-01');
        await app.stop();
        app.cloud.afterRequest['register'] = () async => throw lost;
        await app.choose('frankfurt-02');
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        expect(app.cloud.only.location, 'frankfurt-02');
        await app.choose('frankfurt-01');
        await app.tap();
        app.expectConnected('frankfurt-01');
      });
    }

    test('a registration processed after its cancellation, and after a list '
        'that did not show it, does not either', () async {
      final app = await _cloudApp(wireGuard);
      final arrival = Completer<void>();
      app.cloud.beforeRequest['register'] = () => arrival.future;
      await app.choose('frankfurt-02');
      final connecting = app.controller.connect();
      await app.settle();
      await app.controller.cancelConnectionAttempt();
      await app.choose('frankfurt-01');
      expect(app.cloud.requests.last, isNot('register'));
      expect(app.controller.currentDevice?.location?.id, 'frankfurt-01');
      // Nothing holds the device at its node any more.
      app.cloud.only.amneziaKey = null;
      arrival.complete();
      await connecting;
      await app.settle();
      expect(app.cloud.only.location, 'frankfurt-02');
      expect(app.tunnel.starts, isEmpty);
      await app.tap();
      app.expectConnected('frankfurt-01');
    });

    test('an unreachable API leaves the prepared profile usable', () async {
      final app = await _cloudApp(automatic);
      app.cloud.beforeRequest['register'] = () async => throw lost;
      await app.choose('frankfurt-02');
      await app.tap();
      expect(app.controller.isConnected, isFalse);
      app.cloud.reachable = false;
      await app.choose('frankfurt-01');
      await app.tap();
      app.expectConnected('frankfurt-01', VpnProtocol.wireGuard);
    });

    testWidgets('a silent API delays the prepared start by four seconds at '
        'most', (tester) async {
      late final _CloudApp app;
      final silence = Completer<void>();
      await tester.runAsync(() async {
        app = await _cloudApp(wireGuard);
        // From the lost registration on, no list is answered any more.
        Future<void> hold() {
          app.cloud.beforeRequest['list'] = hold;
          return silence.future;
        }

        app.cloud.beforeRequest['register'] = () async {
          app.cloud.beforeRequest['list'] = hold;
          throw lost;
        };
        await app.choose('frankfurt-02');
        await app.tap();
        await app.choose('frankfurt-01');
      });
      final connecting = app.controller.connect();
      await tester.pump(const Duration(milliseconds: 3900));
      expect(app.tunnel.starts, isEmpty);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(app.tunnel.starts, [wireGuard]);
      await connecting;
      expect(app.controller.isConnected, isTrue);
    });
  });

  group('a prepared profile without an answer', () {
    for (final preference in [automatic, wireGuard, stealth, amnezia]) {
      test('$preference: a node whose address changed is asked for again after '
          'one failure', () async {
        final app = await _cloudApp(preference);
        app.cloud.node = '198.51.100.20';
        app.cloud.requests.clear();
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        // Each once: no loop follows a failure.
        expect(app.cloud.count('list'), 1);
        expect(app.cloud.count('attach wireguard'), 1);
        expect(app.cloud.count('attach amneziawg'), 1);
        expect(app.cloud.count('register'), 0);
        await app.tap();
        app.expectConnected('frankfurt-01');
        expect(app.cloud.count('list'), 1);
        expect(app.tunnel.starts, [preference, preference]);
      });

      test(
        '$preference: it stays usable while the API cannot be reached',
        () async {
          final app = await _cloudApp(preference);
          final kept = Map.of(app.handset.prepared);
          // Another network blocks both the node and the API.
          app.cloud
            ..node = '198.51.100.20'
            ..reachable = false;
          await app.tap();
          expect(app.controller.isConnected, isFalse);
          expect(app.handset.prepared, kept);
          app.cloud.node = '198.51.100.10';
          await app.tap();
          app.expectConnected('frankfurt-01');
        },
      );
    }

    test('a node that changed is asked for again at a location offering '
        'AmneziaWG alone', () async {
      final app = _CloudApp(amnezia)
        ..preferences.selectedLocation = 'frankfurt-03';
      addTearDown(app.close);
      await app.open();
      await app.tap();
      app.expectConnected('frankfurt-03', VpnProtocol.amneziaWg);
      await app.stop();
      app.cloud.node = '198.51.100.20';
      await app.tap();
      expect(app.controller.isConnected, isFalse);
      app.cloud.requests.clear();
      await app.tap();
      app.expectConnected('frankfurt-03', VpnProtocol.amneziaWg);
      expect(app.cloud.count('attach amneziawg'), 1);
      // The profile received is prepared in its turn.
      await app.stop();
      app.cloud.requests.clear();
      await app.tap();
      app.expectConnected('frankfurt-03', VpnProtocol.amneziaWg);
      expect(app.cloud.requests, isEmpty);
    });

    test('nor is it lost there while the API cannot be reached', () async {
      final app = _CloudApp(amnezia)
        ..preferences.selectedLocation = 'frankfurt-03';
      addTearDown(app.close);
      await app.open();
      await app.tap();
      await app.stop();
      // Another network blocks both the node and the API.
      app.cloud
        ..node = '198.51.100.20'
        ..reachable = false;
      await app.tap();
      expect(app.controller.isConnected, isFalse);
      app.cloud.node = '198.51.100.10';
      await app.tap();
      app.expectConnected('frankfurt-03', VpnProtocol.amneziaWg);
    });

    test('the next tap asks for it when the first failure could not', () async {
      final app = await _cloudApp(automatic);
      app.cloud
        ..node = '198.51.100.20'
        ..reachable = false;
      await app.tap();
      expect(app.controller.isConnected, isFalse);
      app.cloud.reachable = true;
      await app.tap();
      app.expectConnected('frankfurt-01');
      expect(app.tunnel.starts, [automatic, automatic]);
    });
  });

  group('a device removed from another phone', () {
    for (final preference in [automatic, wireGuard, stealth]) {
      test('$preference: the tap after a failure registers it again', () async {
        final app = await _cloudApp(preference);
        app.cloud.removeElsewhere();
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        expect(app.controller.currentDevice, isNull);
        expect(app.handset.prepared, isEmpty);
        await app.tap();
        app.expectConnected('frankfurt-01');
        app.expectBothProfilesReady();
      });
    }

    for (final preference in [automatic, wireGuard, stealth, amnezia]) {
      test('$preference: the failure it explains gives way to it', () async {
        final app = await _cloudApp(preference);
        app.cloud.removeElsewhere();
        final told = <String?>[];
        app.controller.addListener(
          () => told.add(app.controller.notice?.titleKey),
        );
        await app.tap();
        expect(told, contains('notice.native.title'));
        final notice = app.controller.notice!;
        expect(notice.messageKey, 'devices.removed');
        expect(notice.titleKey, 'notice.controller.title');
        expect(notice.arguments['code'], 'device_revoked');
      });
    }

    test('it is told at the launch that finds it gone', () async {
      final app = await _cloudApp(automatic);
      app.cloud.removeElsewhere();
      app.close();
      await app.open();
      expect(app.controller.notice?.messageKey, 'devices.removed');
      await app.tap();
      app.expectConnected('frankfurt-01');
    });

    test('a list asked for before the first registration does not tell a '
        'removal', () async {
      final app = _CloudApp(automatic);
      addTearDown(app.close);
      app.cloud.beforeRequest['register'] = () async => throw lost;
      await app.open();
      expect(app.controller.currentDeviceId, isNull);
      final registering = Completer<void>(), list = Completer<void>();
      app.cloud.beforeRequest['register'] = () => registering.future;
      await app.controller.refreshDevices();
      await app.settle();
      // The API reads it before the device exists; its answer comes while the
      // new device is being written down.
      app.cloud.afterRequest['list'] = () => list.future;
      final reading = app.controller.refreshDevices();
      await app.settle();
      final written = Completer<void>();
      app.handset.binding = written.future;
      registering.complete();
      await app.settle();
      expect(app.controller.currentDeviceId, isNotNull);
      list.complete();
      await reading;
      expect(app.controller.notice, isNull);
      written.complete();
      await app.settle();
      expect(app.controller.notice, isNull);
      expect(app.controller.currentDevice, isNotNull);
    });

    test('AmneziaWG asks to renew its key once, and only that', () async {
      final app = await _cloudApp(amnezia);
      app.cloud.removeElsewhere();
      await app.tap();
      await app.tap();
      expect(app.controller.amneziaRenewalRequired, isTrue);
      await app.controller.confirmAmneziaRenewal();
      await app.settle();
      app.expectConnected('frankfurt-01', VpnProtocol.amneziaWg);
      app.expectBothProfilesReady();
    });

    for (final after in [automatic, wireGuard, stealth]) {
      test('a renewal of its AmneziaWG key left unanswered ends at the next '
          'launch, in $after', () async {
        final app = await _cloudApp(amnezia);
        final refused = app.handset.amneziaKey;
        app.cloud.removeElsewhere();
        app.close();
        await app.open();
        await app.tap();
        expect(app.controller.amneziaRenewalRequired, isTrue);
        // Kept as long as the question is asked.
        await app.tap();
        expect(app.handset.amneziaKey, refused);
        await app.prefer(after);
        await app.tap();
        app.expectConnected('frankfurt-01');
        await app.stop();

        app.close();
        await app.open();
        app.expectBothProfilesReady();
        await app.tap();
        app.expectConnected('frankfurt-01');
      });
    }

    // The device is registered again, but that connection never hears that
    // its AmneziaWG key is revoked: the preparation alone does.
    test('a revoked AmneziaWG key refused in the background is replaced at the '
        'next launch', () async {
      final app = await _cloudApp(amnezia);
      app.cloud.removeElsewhere();
      app.close();
      await app.open();
      app.cloud.beforeRequest['attach amneziawg'] = () async => throw lost;
      await app.tap();
      expect(app.controller.amneziaRenewalRequired, isFalse);
      expect(app.controller.isConnected, isFalse);
      await app.prefer(automatic);
      await app.tap();
      app.expectConnected('frankfurt-01', VpnProtocol.wireGuard);
      await app.stop();

      app.close();
      await app.open();
      app.expectBothProfilesReady();
    });

    test('and so is the one of an app closed before that refusal', () async {
      final app = await _cloudApp(amnezia);
      app.cloud.removeElsewhere();
      app.close();
      await app.open();
      app.cloud.beforeRequest['attach amneziawg'] = app.killedHere;
      unawaited(app.controller.connect());
      await app.settle();
      await app.open();
      // This launch hears the refusal, and still asks.
      final refused = app.handset.amneziaKey;
      expect(app.cloud.revokedKeys, contains(refused));
      expect(app.controller.amneziaRenewalRequired, isTrue);

      app.close();
      await app.open();
      app.expectBothProfilesReady();
      expect(app.handset.amneziaKey, isNot(refused));
      expect(app.controller.amneziaRenewalRequired, isFalse);
    });

    test('a full account says so instead of a silent failure', () async {
      final app = await _cloudApp(wireGuard);
      app.cloud.removeElsewhere();
      app.cloud.create('frankfurt-02').wireGuardKey = 'other-phone';
      await app.tap();
      await app.tap();
      expect(
        app.controller.notice?.arguments['code'],
        'revoked_identity_device_limit',
      );
    });

    test(
      'an unknown device told by the stealth entries is checked at once',
      () async {
        final app = await _cloudApp(stealth);
        app.cloud.removeElsewhere();
        // Entries due for a refresh ask for new ones at the next occasion.
        app.tunnel.keepEntries(
          app.handset.device!,
          refreshAfter: DateTime.now().toUtc(),
        );
        app.cloud.requests.clear();
        await app.controller.onAppResumed();
        await app.settle();
        expect(app.cloud.requests, contains('stealth'));
        expect(app.cloud.count('list'), 1);
        expect(app.controller.currentDevice, isNull);
        expect(app.handset.prepared, isEmpty);
        await app.tap();
        app.expectConnected('frankfurt-01');
      },
    );
  });

  group('an AmneziaWG release interrupted before its key was erased', () {
    test(
      'an app closed at that point offers AmneziaWG again after the move',
      () async {
        final app = await _cloudApp(automatic);
        final revoked = app.handset.amneziaKey;
        app.cloud.afterRequest['release amneziawg'] = app.killedHere;
        await app.choose('frankfurt-02');
        unawaited(app.controller.connect());
        await app.settle();
        expect(app.handset.releasePending, isTrue);
        expect(app.handset.amneziaKey, revoked);
        expect(app.cloud.revokedKeys, {revoked});

        await app.open();
        await app.tap();
        app.expectConnected('frankfurt-02');
        app.expectBothProfilesReady();
        await app.prefer(amnezia);
        expect(app.controller.amneziaRenewalRequired, isFalse);
      },
    );

    test(
      'an app closed as the user removed the profile does as well',
      () async {
        final app = await _cloudApp(automatic);
        app.cloud.afterRequest['release amneziawg'] = app.killedHere;
        unawaited(app.controller.revokeAmneziaProfile());
        await app.settle();
        expect(app.handset.releasePending, isTrue);
        await app.open();
        app.expectBothProfilesReady();
        expect(app.cloud.revokedKeys, isNot(contains(app.handset.amneziaKey)));
      },
    );

    test('a release that never arrived keeps the key of the profile', () async {
      final app = await _cloudApp(amnezia);
      final key = app.handset.amneziaKey;
      app.cloud.beforeRequest['release amneziawg'] = app.killedHere;
      await app.choose('frankfurt-02');
      unawaited(app.controller.connect());
      await app.settle();
      expect(app.handset.releasePending, isTrue);
      await app.open();
      await app.choose('frankfurt-01');
      app.handset.prepared.clear();
      await app.tap();
      app.expectConnected('frankfurt-01', VpnProtocol.amneziaWg);
      expect(app.handset.amneziaKey, key);
      expect(app.handset.releasePending, isFalse);
      expect(app.cloud.revokedKeys, isEmpty);
    });
  });

  group('AmneziaWG identities', () {
    test('a first registration without an answer is recognised: no second '
        'device, even in a full account', () async {
      final app = _CloudApp(automatic);
      addTearDown(app.close);
      app.cloud.afterRequest['register'] = () async => throw lost;
      await app.open();
      expect(app.cloud.devices, hasLength(1));
      expect(app.controller.currentDeviceId, isNull);
      await app.prefer(amnezia);
      await app.tap();
      app.expectConnected('frankfurt-01', VpnProtocol.amneziaWg);
      expect(app.cloud.count('create amneziawg'), 0);
      app.expectBothProfilesReady();
    });

    test('a device whose WireGuard key alone was revoked is registered again '
        'without a confirmation', () async {
      final app = await _cloudApp(wireGuard);
      // Its AmneziaWG key was never presented to the API.
      app.cloud.removeElsewhere();
      app.handset
        ..eraseAmneziaKey()
        ..prepared.clear();
      await app.controller.refreshDevices();
      await app.prefer(amnezia);
      await app.tap();
      expect(app.controller.amneziaRenewalRequired, isFalse);
      app.expectConnected('frankfurt-01', VpnProtocol.amneziaWg);
      app.expectBothProfilesReady();
      expect(app.cloud.count('register'), 3);
    });

    test('a revoked WireGuard key without a stored device asks once, then '
        'replaces every key', () async {
      final app = _CloudApp(amnezia);
      addTearDown(app.close);
      app.handset.wireGuardKey = 'burnt';
      app.cloud.revokedKeys.add('burnt');
      await app.open();
      await app.tap();
      expect(app.controller.amneziaRenewalRequired, isTrue);
      await app.controller.confirmAmneziaRenewal();
      await app.settle();
      app.expectConnected('frankfurt-01', VpnProtocol.amneziaWg);
      expect(app.controller.amneziaRenewalRequired, isFalse);
    });

    test('the key just enrolled outlives the device it replaces', () async {
      final app = _CloudApp(amnezia)
        ..preferences.selectedLocation = 'frankfurt-03';
      addTearDown(app.close);
      // A device removed elsewhere, that never had an AmneziaWG profile.
      app.handset
        ..device = 'device-0'
        ..wireGuardKey = 'burnt';
      app.cloud.revokedKeys.add('burnt');
      await app.open();
      await app.tap();
      app.expectConnected('frankfurt-03', VpnProtocol.amneziaWg);
      expect(app.handset.amneziaKey, app.cloud.only.amneziaKey);
      await app.stop();
      await app.tap();
      app.expectConnected('frankfurt-03', VpnProtocol.amneziaWg);
    });

    test('a device removed before its key was renewed leaves no revoked '
        'WireGuard key behind', () async {
      final app = await _cloudApp(wireGuard);
      app.cloud.revokedKeys.add(app.handset.amneziaKey!);
      app.handset.prepared.remove(VpnProtocol.amneziaWg);
      await app.prefer(amnezia);
      await app.tap();
      expect(app.controller.amneziaRenewalRequired, isTrue);
      app.cloud.removeElsewhere();
      await app.controller.confirmAmneziaRenewal();
      await app.settle();
      app.expectConnected('frankfurt-01', VpnProtocol.amneziaWg);
      app.expectBothProfilesReady();

      await app.stop();
      await app.prefer(automatic);
      await app.tap();
      app.expectConnected('frankfurt-01', VpnProtocol.wireGuard);
    });

    test('nor does it at a location offering AmneziaWG alone', () async {
      final app = await _cloudApp(amnezia);
      await app.choose('frankfurt-03');
      app.cloud.removeElsewhere();
      await app.tap();
      expect(app.controller.amneziaRenewalRequired, isTrue);
      await app.controller.confirmAmneziaRenewal();
      await app.settle();
      app.expectConnected('frankfurt-03', VpnProtocol.amneziaWg);
      expect(app.cloud.revokedKeys, isNot(contains(app.handset.wireGuardKey)));
    });
  });

  group('a migration without its device', () {
    // What the API may still answer about the migration of a removed device.
    final answers = <String, Object>{
      '404': const ApiException(statusCode: 404, errorCode: 'not_found'),
      '410': const ApiException(statusCode: 410, errorCode: 'gone'),
      '403': const ApiException(statusCode: 403, errorCode: 'forbidden'),
      '409': const ApiException(
        statusCode: 409,
        errorCode: 'location_migration_conflict',
      ),
      'draining': LocationMigrationStatus.draining,
      'blocked': LocationMigrationStatus.blocked,
      'ready': LocationMigrationStatus.ready,
    };

    Future<_RestoredHarness> interrupted(
      LocationMigrationStatus saved, {
      Object? answer,
      bool present = false,
      VpnRuntimeState tunnel = const VpnRuntimeState(
        phase: VpnRuntimePhase.idle,
      ),
    }) async {
      final h = await _restoredHarness(
        events: [],
        migrationDelay: (_) async {},
        preferences: _FakePreferences()
          ..selectedLocation = _frankfurt02.id
          ..selectedProtocol = VpnProtocol.openVpn.apiValue,
        prepare: (api, store, native) {
          native.state = tunnel;
          api
            ..locationsResult = const [_frankfurt, _frankfurt02]
            ..deviceConfiguration = _wireGuardConfigurationFor('device-new')
            ..openVpnActivation = _openVpnActivation('device-new');
          if (!present) {
            api.deviceListResult = const DeviceList(limit: 2, devices: []);
          }
          if (answer is ApiFailure) api.getMigrationFailure = answer;
          if (answer is LocationMigrationStatus) {
            api.migrationStartResult = _locationMigration(
              status: answer,
              retryAfterSeconds: 0,
            );
          }
          store.migrations['user-a/device-current'] = _locationMigration(
            status: saved,
            retryAfterSeconds: 0,
          );
        },
      );
      addTearDown(h.close);
      await pumpEventQueue();
      return h;
    }

    Future<void> expectRegisteredAgain(_RestoredHarness h) async {
      expect(h.store.migrations, isEmpty);
      expect(h.controller.isLocationMigrationLocked, isFalse);
      await h.controller.connect();
      expect(h.api.registerDeviceCalls, hasLength(1));
      expect(h.api.registerDeviceCalls.single.locationId, _frankfurt02.id);
      expect(h.api.startMigrationCalls, isEmpty);
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(h.controller.currentDeviceId, 'device-new');
    }

    for (final MapEntry(key: name, value: answer) in answers.entries) {
      test('$name: the follow after a restart frees both selectors', () async {
        final h = await interrupted(
          LocationMigrationStatus.draining,
          answer: answer,
        );
        expect(
          h.controller.notice?.arguments['code'],
          'location_migration_conflict',
        );
        await expectRegisteredAgain(h);
      });

      test('$name: so does the resume asked for', () async {
        final h = await interrupted(
          LocationMigrationStatus.blocked,
          answer: answer,
        );
        expect(h.controller.isLocationMigrationLocked, isTrue);
        await h.controller.resumeLocationMigration();
        await expectRegisteredAgain(h);
      });

      test('$name: a connection registers the device again', () async {
        for (final saved in [
          LocationMigrationStatus.blocked,
          LocationMigrationStatus.ready,
        ]) {
          final h = await interrupted(saved, answer: answer);
          expect(h.store.migrations, hasLength(1));
          await h.controller.connect();
          expect(h.store.migrations, isEmpty);
          expect(h.api.registerDeviceCalls, hasLength(1));
          expect(h.tunnel.openVpnConnections, hasLength(1));
          expect(h.controller.isLocationMigrationLocked, isFalse);
        }
      });
    }

    test(
      'the follow held by a tunnel frees them once that tunnel stopped',
      () async {
        final h = await interrupted(
          LocationMigrationStatus.draining,
          tunnel: const VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.wireGuard,
          ),
        );
        expect(h.store.migrations, hasLength(1));
        expect(h.tunnel.disconnectCalls, 0);
        h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await pumpEventQueue();
        expect(h.store.migrations, isEmpty);
        expect(h.controller.isLocationMigrationLocked, isFalse);
      },
    );

    for (final (name, failure) in const [
      ('network', ApiNetworkException()),
      ('429', ApiException(statusCode: 429, errorCode: 'rate_limited')),
      ('500', ApiException(statusCode: 500, errorCode: 'internal_error')),
      ('503', ApiException(statusCode: 503, errorCode: 'node_unavailable')),
    ]) {
      test('$name keeps the record of a device not proven absent', () async {
        final h = await interrupted(
          LocationMigrationStatus.blocked,
          answer: failure,
          present: true,
        );
        await h.controller.resumeLocationMigration();
        expect(h.store.migrations, hasLength(1));
        h.api
          ..deviceListResult = const DeviceList(limit: 2, devices: [])
          ..listDevicesFailure = failure;
        await h.controller.resumeLocationMigration();
        await h.controller.connect();
        expect(h.store.migrations, hasLength(1));
        expect(h.store.clearedMigrations, isEmpty);
        expect(h.api.registerDeviceCalls, isEmpty);
      });
    }

    for (final status in [404, 410]) {
      test('$status for a device still there: its location decides', () async {
        final gone = ApiException(statusCode: status, errorCode: 'not_found');
        final h = await interrupted(
          LocationMigrationStatus.blocked,
          answer: gone,
          present: true,
        );
        h.api.deviceListResult = _devices(
          'device-current',
          location: _frankfurt02,
        );
        await h.controller.resumeLocationMigration();
        expect(h.controller.notice, isNull);
        expect(h.store.migrations, isEmpty);
        expect(h.controller.currentDevice?.location?.id, _frankfurt02.id);

        final source = await interrupted(
          LocationMigrationStatus.blocked,
          answer: gone,
          present: true,
        );
        await source.controller.resumeLocationMigration();
        expect(
          source.controller.notice?.arguments['code'],
          'location_migration_conflict',
        );
        expect(source.store.migrations, isEmpty);
        expect(source.controller.isLocationMigrationLocked, isFalse);
        expect(source.api.registerDeviceCalls, isEmpty);
      });
    }
  });
}
