part of '../app_controller_test.dart';

/// The API as it decides for one device: the catalogue leaves a location out
/// while it is full or its node silent, a profile the device already has
/// there still answers, and a device keeps its IP families unless a request
/// names them.
class _PlacesApi extends _CloudApi implements Ipv4EnrollmentRepository {
  _PlacesApi(super.cloud, this.places);

  final _Places places;

  @override
  Future<List<Location>> locations() async {
    await places.catalogueGate?.future;
    return [
      if (places.catalogueCut) throw const ApiNetworkException(stage: 'http'),
      for (final location in await super.locations())
        if (!places.unlisted.contains(location.id)) location,
    ];
  }

  /// The device list names a location without its protocols.
  @override
  Future<DeviceList> listDevices(String token) async {
    final list = await super.listDevices(token);
    return DeviceList(
      limit: list.limit,
      devices: [
        for (final device in list.devices)
          VpnDevice(
            deviceId: device.deviceId,
            name: device.name,
            createdAt: null,
            location: _listed(device.location!),
            profiles: [
              ...device.profiles,
              if (places.openVpn)
                const VpnProfile(
                  protocol: VpnProtocol.openVpn,
                  status: 'active',
                ),
            ],
          ),
      ],
    );
  }

  @override
  bool get amneziaDualStack => places.amneziaDualStack;

  @override
  Future<AmneziaProfile> attachAmneziaProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  }) {
    places.amneziaIpv6Asked.add(requestIpv6);
    return super.attachAmneziaProfile(
      token: token,
      deviceId: deviceId,
      publicKey: publicKey,
    );
  }

  Future<T> _enrol<T>(
    List<String>? families,
    String? locationId,
    Future<T> Function() process,
  ) {
    final device = cloud.devices.values.firstOrNull;
    final target = locationId ?? device!.location;
    places.families.add('$target: ${families?.join('+') ?? 'omitted'}');
    final moved = device != null && device.location != target;
    if ((device == null || moved) && places.unlisted.contains(target)) {
      _Cloud._refuse(409, 'server_full');
    }
    final ipv6 = families?.contains('ipv6') ?? places.ipv6;
    if (ipv6 &&
        (moved || !places.ipv6) &&
        places.withoutIpv6.contains(target)) {
      _Cloud._refuse(503, 'ipv6_unavailable');
    }
    places.ipv6 = ipv6;
    return process();
  }

  static List<String>? _asked(bool ipv6) => ipv6 ? ['ipv4', 'ipv6'] : null;

  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) async => _enrol(
    _asked(requestIpv6),
    locationId,
    () => super.registerDevice(
      token: token,
      name: name,
      publicKey: publicKey,
      locationId: locationId,
    ),
  );

  @override
  Future<DeviceConfiguration> registerIpv4Device({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
  }) async => _enrol(
    ['ipv4'],
    locationId,
    () => super.registerDevice(
      token: token,
      name: name,
      publicKey: publicKey,
      locationId: locationId,
    ),
  );

  @override
  Future<DeviceConfiguration> attachWireGuardProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  }) async => _enrol(
    _asked(requestIpv6),
    null,
    () => super.attachWireGuardProfile(
      token: token,
      deviceId: deviceId,
      publicKey: publicKey,
    ),
  );

  @override
  Future<DeviceConfiguration> attachIpv4WireGuardProfile({
    required String token,
    required String deviceId,
    required String publicKey,
  }) async => _enrol(
    ['ipv4'],
    null,
    () => super.attachWireGuardProfile(
      token: token,
      deviceId: deviceId,
      publicKey: publicKey,
    ),
  );
}

/// What the API knows of the nodes and of this device's families.
class _Places {
  final unlisted = <String>{};
  final withoutIpv6 = <String>{};
  bool ipv6 = false;
  bool openVpn = false;
  bool amneziaDualStack = false;
  bool catalogueCut = false;

  /// Holds the catalogues asked for.
  Completer<void>? catalogueGate;

  /// Whether each AmneziaWG attachment received asked for IPv6.
  final amneziaIpv6Asked = <bool>[];

  /// The WireGuard enrolments received, with the families they named.
  final families = <String>[];
}

class _PlacesApp extends _CloudApp {
  _PlacesApp(super.preference);

  final places = _Places();

  @override
  Future<void> open({bool third = false}) async {
    api = _PlacesApi(cloud, places)
      ..profilesByToken['session-a'] = _profile('user-a')
      ..openVpnActivation = _openVpnActivation('device-1')
      ..locationsResult = [
        _cloudLocation('frankfurt-01'),
        _cloudLocation('frankfurt-02'),
        if (third) _cloudLocation('frankfurt-03'),
      ];
    _offerStealth();
    tunnel = _HandsetTunnel(handset, cloud);
    tunnel.hooks['connectOpenVpn'] = () async =>
        tunnel.emitConnected(VpnProtocol.openVpn);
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

  /// The stealth mode leaves out the same locations.
  void _offerStealth() => api.availabilityAnswer = _stealthOffered(
    locations: [
      for (final location in api.locationsResult)
        if (!places.unlisted.contains(location.id)) location.id,
    ],
  );

  void hide(String id) {
    places.unlisted.add(id);
    _offerStealth();
  }

  /// The next [count] reads of the device list are lost.
  void loseLists(int count) {
    Future<void> lose() async {
      if (--count > 0) cloud.beforeRequest['list'] = lose;
      throw const ApiNetworkException(stage: 'http');
    }

    cloud.beforeRequest['list'] = lose;
  }

  /// A third location, for a device that is not at the first of the list.
  Future<void> listThree() async {
    api.locationsResult = [
      for (final id in ['frankfurt-01', 'frankfurt-02', 'frankfurt-03'])
        _cloudLocation(id),
    ];
    _offerStealth();
    await controller.refreshLocations();
  }

  Future<void> comeBack() async {
    controller.onAppPaused();
    await controller.onAppResumed();
    await settle();
  }

  void expectKept(String id) {
    expect(controller.locations.map((l) => l.id), isNot(contains(id)));
    expect(controller.selectedLocation?.id, id);
    expect(controller.selectedLocationUnlisted, isTrue);
  }
}

Future<_PlacesApp> _placesApp(
  ProtocolPreference preference, {
  void Function(_PlacesApp)? prepare,
}) async {
  final app = _PlacesApp(preference);
  prepare?.call(app);
  addTearDown(app.close);
  await app.open();
  return app;
}

void audit6LieuxTests() {
  const here = 'frankfurt-01';
  const there = 'frankfurt-02';
  const automatic = ProtocolPreference.automatic;
  const wireGuard = ProtocolPreference.wireGuard;
  const amneziaWg = ProtocolPreference.amneziaWg;
  const openVpn = ProtocolPreference.openVpn;
  const stealth = ProtocolPreference.stealth;

  for (final limit in [1, 2]) {
    test(
      'audit7 missing registration reply, unlisted node, limit $limit',
      () async {
        final app = _PlacesApp(wireGuard);
        addTearDown(app.close);
        app.cloud.limit = limit;
        app.cloud.afterRequest['register'] = () async =>
            throw const ApiNetworkException(stage: 'http');
        await app.open();
        expect(app.cloud.only.location, here);
        expect(app.handset.device, isNull);
        expect(app.handset.wireGuardKey, app.cloud.only.wireGuardKey);
        app.close();
        app.hide(here);
        await app.open();
        if (limit == 1) await app.tap();
        expect(app.cloud.only.location, here);
      },
    );
  }

  group('Unanswered first registration', () {
    Future<_PlacesApp> unanswered({int limit = 2}) async {
      final app = _PlacesApp(wireGuard);
      addTearDown(app.close);
      app.cloud.limit = limit;
      app.cloud.afterRequest['register'] = () async =>
          throw const ApiNetworkException(stage: 'http');
      await app.open();
      expect(app.cloud.only.location, here);
      expect(app.handset.device, isNull);
      expect(app.handset.firstRegistrations['user-a']?.$2.id, here);
      app.close();
      app.hide(here);
      return app;
    }

    for (final limit in [1, 2]) {
      test('recovers the exact device and binds it at quota $limit', () async {
        final app = await unanswered(limit: limit);
        final firstId = app.cloud.only.id;
        // A global UI preference is not proof of a new choice for this key.
        app.preferences.selectedLocation = there;
        await app.open();
        app.expectKept(here);
        expect(app.controller.currentDeviceId, isNull);
        expect(app.cloud.count('register'), 1);
        await app.tap();
        app.expectConnected(here, VpnProtocol.wireGuard);
        expect(app.handset.device, firstId);
        expect(app.handset.firstRegistrations, isEmpty);
      });

      test('honours an explicit move at quota $limit', () async {
        final app = await unanswered(limit: limit);
        final firstId = app.cloud.only.id;
        await app.open();
        await app.controller.changeLocationAndConnect(app.location(there));
        await app.settle();
        app.expectConnected(there, VpnProtocol.wireGuard);
        expect(app.handset.device, firstId);
        expect(app.handset.firstRegistrations, isEmpty);
      });
    }

    for (final others in [3, 4]) {
      test('limit five with $others other devices at the same node', () async {
        final app = _PlacesApp(wireGuard);
        addTearDown(app.close);
        app.cloud.limit = 5;
        for (var i = 0; i < others; i++) {
          app.cloud.create(here).wireGuardKey = 'other-$i';
        }
        app.cloud.afterRequest['register'] = () async =>
            throw const ApiNetworkException(stage: 'http');
        await app.open();
        final ours = app.cloud.devices.values.last;
        expect(ours.wireGuardKey, app.handset.wireGuardKey);
        expect(app.handset.device, isNull);
        app.close();
        app.hide(here);
        await app.open();
        app.expectKept(here);
        expect(app.cloud.count('register'), 1);
        expect(app.controller.currentDeviceId, isNull);
        await app.tap();
        expect(app.controller.isConnected, isTrue);
        expect(app.handset.device, ours.id);
        expect(app.cloud.devices, hasLength(others + 1));
        expect(ours.location, here);
      });
    }

    test('a fresh list after two lost reads prevents a move', () async {
      final app = await unanswered();
      app.loseLists(2);
      await app.open();
      app.expectKept(here);
      await app.tap();
      expect(app.cloud.only.location, here);
      app.expectKept(here);
      app.expectConnected(here, VpnProtocol.wireGuard);
    });

    test('a different key cannot inherit an old pending location', () async {
      final app = await unanswered();
      app.handset.wireGuardKey = app.handset.newKey('replacement');
      await app.open();
      expect(app.controller.selectedLocation?.id, there);
      expect(app.cloud.devices, hasLength(2));
      expect(app.cloud.devices['device-1']?.location, here);
      expect(app.cloud.devices['device-2']?.location, there);
    });

    test('a failed local commit sends no registration', () async {
      final app = await _placesApp(
        wireGuard,
        prepare: (app) => app.handset.failRegistrationWrite = true,
      );
      await app.tap();
      expect(app.cloud.count('register'), 0);
      app.handset.failRegistrationWrite = false;
      await app.tap();
      app.expectConnected(here, VpnProtocol.wireGuard);
    });
  });

  group('A location the catalogue leaves out', () {
    for (final preference in ProtocolPreference.values) {
      test('$preference: this device reconnects where it is '
          'registered', () async {
        final app = await _placesApp(preference);
        await app.tap();
        expect(app.controller.isConnected, isTrue);
        app.places.openVpn = preference == ProtocolPreference.openVpn;
        await app.controller.refreshDevices();

        void expectReconnected() {
          expect(app.controller.notice?.arguments, isNull);
          expect(app.controller.isConnected, isTrue);
          expect(app.cloud.only.location, here);
          expect(
            preference == ProtocolPreference.openVpn
                ? app.tunnel.openVpnConnections.last.location.id
                : app.controller.tunnelState.locationId,
            here,
          );
        }

        app.hide(here);
        await app.controller.refreshLocations();
        app.expectKept(here);
        await app.stop();
        app.expectKept(here);
        await app.tap();
        expectReconnected();
        await app.stop();

        // The next launch, with the profiles prepared, then without any.
        app.close();
        await app.open();
        app.expectKept(here);
        await app.tap();
        expectReconnected();
        await app.stop();
        app.handset.prepared.clear();
        await app.tap();
        expectReconnected();
      });
    }

    test('an empty catalogue leaves it selected too', () async {
      final app = await _placesApp(wireGuard);
      app
        ..hide(here)
        ..hide(there);
      app.close();
      await app.open();
      app.expectKept(here);
      await app.tap();
      app.expectConnected(here);
    });

    test('without a saved choice, this device stays where it is', () async {
      final app = await _placesApp(wireGuard);
      app
        ..close()
        ..places.unlisted.add(here)
        ..preferences.selectedLocation = null;
      await app.open();
      app.expectKept(here);
    });

    test('it is a row like the others once listed again', () async {
      final app = await _placesApp(wireGuard);
      app.hide(here);
      await app.controller.refreshLocations();
      app.expectKept(here);
      app.places.unlisted.clear();
      await app.comeBack();
      expect(app.controller.selectedLocationUnlisted, isFalse);
      expect(
        app.controller.selectedLocation,
        same(app.controller.locations.first),
      );
    });

    test('another choice is not undone', () async {
      final app = await _placesApp(automatic);
      app.hide(here);
      await app.controller.refreshLocations();
      await app.choose(there);
      await app.controller.refreshLocations();
      await app.controller.refreshDevices();
      await app.settle();
      expect(app.controller.selectedLocation?.id, there);
      expect(app.controller.selectedLocationUnlisted, isFalse);
      await app.tap();
      app.expectConnected(there);
    });

    test('a device removed since no longer holds it', () async {
      final app = await _placesApp(wireGuard);
      app.hide(here);
      await app.controller.refreshLocations();
      app.expectKept(here);
      app.cloud.removeElsewhere();
      await app.controller.refreshDevices();
      await app.settle();
      expect(app.controller.selectedLocation?.id, there);
      expect(app.controller.selectedLocationUnlisted, isFalse);
    });

    test('nor does one without an active profile', () async {
      final h = await _restoredHarness(
        events: [],
        preferences: _FakePreferences()..selectedLocation = _frankfurt.id,
        prepare: (api, store, tunnel) => api
          ..locationsResult = const [_frankfurt02]
          ..deviceListResult = DeviceList(
            limit: 2,
            devices: [
              VpnDevice(
                deviceId: 'device-current',
                name: 'FuzeVPN',
                location: _listed(_frankfurt),
                createdAt: null,
                profiles: const [
                  VpnProfile(
                    protocol: VpnProtocol.wireGuard,
                    status: 'revoked',
                  ),
                ],
              ),
            ],
          ),
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      expect(h.controller.selectedLocationUnlisted, isFalse);
    });
  });

  group('A device list lost at launch', () {
    /// The device is registered [here], which left the catalogue. The next
    /// launch loses its first [lost] reads of the device list.
    Future<_PlacesApp> relaunched(
      ProtocolPreference preference, {
      required int lost,
      String? choice = here,
    }) async {
      final app = await _placesApp(preference);
      await app.tap();
      expect(app.controller.isConnected, isTrue);
      await app.stop();
      app.places.openVpn = preference == openVpn;
      app
        ..close()
        ..hide(here)
        ..preferences.selectedLocation = choice
        ..loseLists(lost);
      await app.open();
      return app;
    }

    void expectConnectedAt(_PlacesApp app, String id) {
      expect(app.controller.notice?.arguments, isNull);
      expect(app.controller.isConnected, isTrue);
      expect(app.cloud.only.location, id);
      expect(
        app.controller.tunnelState.protocol == VpnProtocol.openVpn
            ? app.tunnel.openVpnConnections.last.location.id
            : app.controller.tunnelState.locationId,
        id,
      );
    }

    for (final preference in ProtocolPreference.values) {
      test('$preference: it is read again, and this device keeps its '
          'location', () async {
        final app = await relaunched(preference, lost: 1);
        expect(app.controller.notice, isNull);
        app.expectKept(here);
        await app.tap();
        expectConnectedAt(app, here);
      });

      test('$preference: lost again, the next connection does not move the '
          'device', () async {
        final app = await relaunched(preference, lost: 2);
        expect(app.controller.selectedLocation?.id, there);
        expect(app.controller.deviceListFailure, isNotNull);
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        expect(app.controller.isConnecting, isFalse);
        expect(app.cloud.only.location, here);
        // The connection page says so itself.
        expect(app.controller.notice, isNull);
        app.expectKept(here);
        await app.tap();
        expectConnectedAt(app, here);
      });
    }

    test('without a saved choice, the device does not move either', () async {
      final app = await relaunched(wireGuard, lost: 2, choice: null);
      await app.tap();
      expect(app.controller.isConnected, isFalse);
      expect(app.cloud.only.location, here);
      app.expectKept(here);
    });

    test('its location is connected to at once when offered again', () async {
      for (final preference in [automatic, openVpn, amneziaWg]) {
        final app = await relaunched(preference, lost: 2);
        app.places.unlisted.clear();
        await app.tap();
        expectConnectedAt(app, here);
        expect(app.controller.selectedLocationUnlisted, isFalse);
      }
    });

    test('a location chosen meanwhile is still moved to', () async {
      final app = await relaunched(automatic, lost: 2);
      await app.choose(there);
      await app.tap();
      expectConnectedAt(app, there);
    });
  });

  group('A prepared profile without an answer, at a location the catalogue '
      'leaves out,', () {
    for (final preference in [automatic, wireGuard, stealth, amneziaWg]) {
      test('$preference: is asked for again by the next tap', () async {
        final app = await _placesApp(preference);
        app.hide(here);
        await app.controller.refreshLocations();
        app.expectKept(here);
        app.cloud.node = '198.51.100.20';
        app.cloud.requests.clear();
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        app.expectKept(here);
        // Once: no loop follows a failure.
        expect(app.cloud.count('list'), 1);
        await app.tap();
        app.expectConnected(here);
      });

      test('$preference: tells that the device was removed', () async {
        final app = await _placesApp(preference);
        app.hide(here);
        await app.controller.refreshLocations();
        app.cloud.removeElsewhere();
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        expect(app.controller.notice?.messageKey, 'devices.removed');
        expect(app.controller.selectedLocation?.id, there);
      });
    }

    // A short outage: the prepared profile was good. The API that failed to
    // answer since, or whose node sent no report, does not take it away.
    for (final preference in [automatic, wireGuard, stealth, amneziaWg]) {
      test('$preference: serves the next tap when only the API is cut '
          'since', () async {
        final app = await _placesApp(preference);
        app.hide(here);
        await app.controller.refreshLocations();
        app.cloud.beforeRequest['register'] = () async =>
            throw const ApiNetworkException(stage: 'http');
        app.cloud.nodesCut = true;
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        app.cloud
          ..nodesCut = false
          ..reachable = false;
        await app.tap();
        app.expectConnected(here);
      });
    }

    test('serves the next tap while its AmneziaWG node is silent to the '
        'API', () async {
      final app = await _placesApp(amneziaWg);
      app.hide(here);
      await app.controller.refreshLocations();
      app.cloud
        ..amneziaPending = true
        ..nodesCut = true
        ..requests.clear();
      await app.tap();
      expect(app.controller.isConnected, isFalse);
      expect(app.cloud.count('read amneziawg'), greaterThan(0));
      app.cloud.nodesCut = false;
      await app.tap();
      app.expectConnected(here);
    });

    // The tap itself reads the list: nothing follows it in the background.
    for (final preference in [automatic, wireGuard, stealth, amneziaWg]) {
      test('$preference: a removal the tap finds out registers the device '
          'elsewhere', () async {
        final app = await _placesApp(preference);
        app.hide(here);
        await app.controller.refreshLocations();
        app.cloud
          ..reachable = false
          ..removeElsewhere();
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        app.cloud.reachable = true;
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        expect(app.controller.selectedLocation?.id, there);
        // The API said that this location takes no new device.
        expect(app.controller.notice?.arguments['code'], 'server_full');
        await app.tap();
        if (preference != amneziaWg) return app.expectConnected(there);
        expect(app.controller.amneziaRenewalRequired, isTrue);
        await app.controller.confirmAmneziaRenewal();
        await app.settle();
        app.expectConnected(there, VpnProtocol.amneziaWg);
      });

      test('$preference: a location that left the catalogue during a '
          'connection is kept too', () async {
        final app = await _placesApp(openVpn);
        app.hide(here);
        await app.tap();
        expect(app.controller.isConnected, isTrue);
        app.expectKept(here);
        await app.stop();
        await app.prefer(preference);
        app.cloud.node = '198.51.100.20';
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        app.expectKept(here);
        await app.tap();
        app.expectConnected(here);
        await app.stop();
        app.places.unlisted.clear();
        await app.comeBack();
        expect(app.controller.selectedLocationUnlisted, isFalse);
      });
    }

    test('a first OpenVPN connection there can be made again', () async {
      final app = await _placesApp(openVpn);
      app.hide(here);
      await app.tap();
      expect(app.controller.isConnected, isTrue);
      app.expectKept(here);
      expect(app.controller.amneziaProposable, isTrue);
      for (var i = 0; i < 2; i++) {
        await app.stop();
        await app.comeBack();
        await app.tap();
        expect(app.controller.isConnected, isTrue);
        app.expectKept(here);
      }
    });

    test('the stealth mode is offered again to a device removed '
        'elsewhere', () async {
      final app = await _placesApp(stealth);
      bool offered() => app.controller.isStealthLocation(app.location(here));
      app.cloud.removeElsewhere();
      await app.tap();
      expect(app.controller.notice?.messageKey, 'devices.removed');
      expect(offered(), isTrue);
      await app.comeBack();
      expect(offered(), isTrue);
      await app.tap();
      app.expectConnected(here);
    });

    test('a removal repeated while the AmneziaWG key is to be renewed '
        'registers the device again', () async {
      final app = await _placesApp(amneziaWg);
      app.cloud.removeElsewhere();
      await app.tap();
      await app.tap();
      expect(app.controller.amneziaRenewalRequired, isTrue);
      await app.prefer(automatic);
      await app.tap();
      app.expectConnected(here);
      await app.stop();
      app.cloud.removeElsewhere();
      await app.tap();
      await app.tap();
      app.expectConnected(here);
    });

    test('the choice of another one that leaves the catalogue does not move '
        'the device', () async {
      final app = await _placesApp(automatic);
      await app.listThree();
      await app.choose('frankfurt-03');
      await app.tap();
      app.expectConnected('frankfurt-03');
      await app.stop();
      await app.choose(here);
      app.hide(here);
      await app.controller.refreshLocations();
      expect(app.controller.selectedLocation?.id, 'frankfurt-03');
      await app.tap();
      app.expectConnected('frankfurt-03');
    });

    test(
      'a tap without any catalogue asks for it, and says what fails',
      () async {
        final app = await _placesApp(openVpn);
        app.close();
        app.places.catalogueCut = true;
        await app.open();
        expect(app.controller.selectedLocation, isNull);
        app.controller.clearNotice();
        await app.tap();
        expect(app.controller.notice?.titleKey, 'notice.api.title');
        app.places.catalogueCut = false;
        await app.tap();
        expect(app.controller.isConnected, isTrue);
      },
    );

    test('nor does a device list lost at the launch', () async {
      final app = await _placesApp(automatic);
      await app.listThree();
      await app.choose('frankfurt-03');
      await app.tap();
      app.expectConnected('frankfurt-03');
      await app.stop();
      await app.choose(here);
      app
        ..hide(here)
        ..close()
        ..loseLists(1);
      await app.open(third: true);
      expect(app.controller.selectedLocation?.id, 'frankfurt-03');
      await app.tap();
      app.expectConnected('frankfurt-03');
    });

    test('the stealth mode is still offered after a removal and a '
        'registration refused for want of room', () async {
      final app = await _placesApp(stealth);
      app.cloud.removeElsewhere();
      await app.tap();
      app.cloud.beforeRequest['register'] = () async =>
          throw const ApiException(
            statusCode: 503,
            errorCode: 'capacity_unavailable',
          );
      await app.tap();
      expect(app.controller.notice?.arguments['code'], 'capacity_unavailable');
      expect(app.controller.stealthRefused, isFalse);
      expect(app.controller.isStealthLocation(app.location(there)), isTrue);
      await app.tap();
      app.expectConnected(here);
    });

    test('a device brought back there after another choice still asks the '
        'server for each protocol', () async {
      final app = await _placesApp(amneziaWg);
      app
        ..hide(here)
        ..hide(there);
      await app.choose(there);
      final key = app.cloud.only.amneziaKey;
      final registrations = app.cloud.count('register');
      await app.tap();
      // The target disappeared. Asking it for a new registration would
      // first revoke the profile at the current, also unlisted, node.
      expect(app.controller.notice?.titleKey, 'notice.targetUnavailable.title');
      expect(app.cloud.count('release amneziawg'), 0);
      expect(app.cloud.count('register'), registrations);
      expect(app.cloud.only.amneziaKey, key);
      expect(app.cloud.only.location, here);
      await app.controller.refreshLocations();
      app.expectKept(here);
      expect(app.controller.amneziaProposable, isTrue);
      expect(
        app.controller.selectedLocation?.supports(VpnProtocol.openVpn),
        isTrue,
      );
    });

    /// A launch that read no catalogue.
    Future<_PlacesApp> withoutCatalogue({bool newDevice = false}) async {
      final app = await _placesApp(automatic);
      app.close();
      if (newDevice) {
        app.cloud.removeElsewhere();
        app.preferences.selectedLocation = null;
      }
      app.places.catalogueCut = true;
      await app.open();
      expect(app.controller.selectedLocation, isNull);
      app.places.catalogueCut = false;
      return app;
    }

    test('a tap that waits for the catalogue shows it, and connects', () async {
      final app = await withoutCatalogue();
      final gate = app.places.catalogueGate = Completer<void>();
      // One is already being read, then another replaces that of the tap.
      final returned = app.comeBack();
      await app.settle();
      final tap = app.controller.connect();
      await app.settle();
      expect(app.controller.isConnecting, isTrue);
      expect(app.controller.notice, isNull);
      final refresh = app.controller.refreshLocations();
      gate.complete();
      await Future.wait([returned, tap, refresh]);
      await app.settle();
      app.expectConnected(here);
    });

    test('a list read by hand during that wait selects a location, kept '
        'once cancelled', () async {
      final app = await withoutCatalogue(newDevice: true);
      final slow = app.places.catalogueGate = Completer<void>();
      final tap = app.controller.connect();
      await app.settle();
      app.places.catalogueGate = null;
      await app.controller.refreshLocations();
      expect(app.controller.selectedLocation?.id, here);
      await app.controller.cancelConnectionAttempt();
      slow.complete();
      await tap;
      await app.settle();
      expect(app.controller.selectedLocation?.id, here);
      expect(app.controller.isConnected, isFalse);
    });

    test('that wait can be cancelled', () async {
      final app = await withoutCatalogue();
      final gate = app.places.catalogueGate = Completer<void>();
      final tap = app.controller.connect();
      await app.settle();
      await app.controller.cancelConnectionAttempt();
      expect(app.controller.isConnecting, isFalse);
      gate.complete();
      await tap;
      await app.settle();
      expect(app.controller.isConnected, isFalse);
      expect(app.controller.notice, isNull);
      expect(app.controller.selectedLocation?.id, here);
    });

    test('a tap while nothing is listed says so', () async {
      final app = await _placesApp(automatic);
      app
        ..cloud.removeElsewhere()
        ..hide(here)
        ..hide(there)
        ..close();
      await app.open();
      expect(app.controller.selectedLocation, isNull);
      await app.tap();
      expect(app.controller.isConnecting, isFalse);
      expect(app.controller.notice?.titleKey, 'locations.emptyTitle');
      app.places.unlisted.clear();
      await app.tap();
      app.expectConnected(here);
    });

    // The server answers at each tap, whatever the protocol.
    for (final preference in [wireGuard, amneziaWg, openVpn]) {
      test('$preference: a removal and an omission found by the taps leave '
          'the choice to the user', () async {
        final app = await _placesApp(preference);
        app.handset.prepared.clear();
        app.hide(here);
        app.cloud.removeElsewhere();
        for (var i = 0; i < 3; i++) {
          app.places.families.clear();
          await app.tap();
          expect(app.controller.isConnected, isFalse);
          expect(app.places.families, isNotEmpty);
          expect(app.controller.notice?.arguments['code'], 'server_full');
          expect(app.controller.selectedLocation?.id, here);
          expect(app.controller.selectedLocationUnlisted, isTrue);
        }
        app.places.unlisted.clear();
        await app.tap();
        expect(app.cloud.only.location, here);
      });
    }

    for (final preference in [automatic, wireGuard, stealth, amneziaWg]) {
      test('$preference: a location that refused OpenVPN for want of room is '
          'kept as another', () async {
        final app = await _placesApp(openVpn);
        app.api.ipFailures['createOpenVpnProfile'] = [
          const ApiException(
            statusCode: 503,
            errorCode: 'capacity_unavailable',
          ),
        ];
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        app.expectKept(here);
        await app.prefer(preference);
        app.cloud.node = '198.51.100.20';
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        await app.tap();
        app.expectConnected(here);
        await app.stop();
        expect(app.controller.selectedLocationUnlisted, isFalse);
      });
    }

    for (final (name, failure) in <(String, ApiFailure)>[
      ('a cut', const ApiNetworkException(stage: 'http')),
      (
        'a silent node',
        const ApiException(statusCode: 503, errorCode: 'node_unavailable'),
      ),
      (
        'too many requests',
        const ApiException(statusCode: 429, errorCode: 'rate_limited'),
      ),
    ]) {
      test('a first OpenVPN profile refused by $name is asked for again there, '
          'after a return to the app too', () async {
        final app = await _placesApp(openVpn);
        app.hide(here);
        app.api.ipFailures['createOpenVpnProfile'] = [failure];
        await app.tap();
        expect(app.controller.isConnected, isFalse);
        app.expectKept(here);
        await app.comeBack();
        app.expectKept(here);
        await app.tap();
        expect(app.controller.isConnected, isTrue);
      });
    }

    test('OpenVPN can be tried where another protocol met no answer', () async {
      final app = await _placesApp(automatic);
      app.cloud.node = '198.51.100.20';
      app.hide(here);
      await app.controller.refreshLocations();
      app.expectKept(here);
      await app.tap();
      expect(app.controller.isConnected, isFalse);
      await app.prefer(openVpn);
      await app.tap();
      expect(app.controller.isConnected, isTrue);
    });

    for (final preference in [automatic, wireGuard, stealth, amneziaWg]) {
      test('$preference: a location that left the catalogue during a silent '
          'attempt is kept, and its profile asked for again', () async {
        final app = await _placesApp(preference);
        app.cloud.node = '198.51.100.20';
        final permission = Completer<void>();
        app.tunnel.hooks['requestVpnPermission'] = () => permission.future;
        final connecting = app.controller.connect();
        await app.settle();
        app.hide(here);
        await app.controller.refreshLocations();
        permission.complete();
        await connecting;
        await app.settle();
        app.tunnel.hooks.remove('requestVpnPermission');
        expect(app.controller.isConnected, isFalse);
        app.expectKept(here);
        await app.tap();
        app.expectConnected(here);
      });
    }

    test('a removal read during an attempt then cancelled is told by the next '
        'tap', () async {
      final app = await _placesApp(amneziaWg);
      app.hide(here);
      await app.controller.refreshLocations();
      // Native code holds the prepared start: no request puts the device in
      // doubt again once the list is read.
      final permission = Completer<void>();
      app.tunnel.hooks['requestVpnPermission'] = () => permission.future;
      final connecting = app.controller.connect();
      await app.settle();
      expect(app.controller.isConnecting, isTrue);
      app.cloud.removeElsewhere();
      await app.controller.refreshDevices();
      app.expectKept(here);
      await app.controller.cancelConnectionAttempt();
      app.controller.clearNotice();
      permission.complete();
      await connecting;
      await app.settle();
      app.tunnel.hooks.remove('requestVpnPermission');
      await app.tap();
      expect(app.controller.isConnected, isFalse);
      expect(app.controller.selectedLocation?.id, there);
      await app.tap();
      expect(app.controller.amneziaRenewalRequired, isTrue);
    });

    test('stays usable while the API cannot be reached', () async {
      final app = await _placesApp(automatic);
      app.hide(here);
      await app.controller.refreshLocations();
      // Another network blocks both the node and the API.
      app.cloud
        ..node = '198.51.100.20'
        ..reachable = false;
      await app.tap();
      expect(app.controller.isConnected, isFalse);
      app.cloud.node = '198.51.100.10';
      await app.tap();
      app.expectConnected(here);
    });

    test('nothing is read there for a device that is not in doubt', () async {
      final app = await _placesApp(automatic);
      app.hide(here);
      await app.controller.refreshLocations();
      app.cloud.requests.clear();
      await app.comeBack();
      expect(app.cloud.requests, isEmpty);
    });
  });

  group('The IP families of a device', () {
    Future<_PlacesApp> dualDevice(ProtocolPreference preference) async {
      final app = await _placesApp(preference);
      await app.tap();
      expect(app.controller.isConnected, isTrue);
      await app.stop();
      app.places
        ..ipv6 = true
        ..families.clear();
      return app;
    }

    for (final preference in [automatic, wireGuard, stealth, amneziaWg]) {
      test('$preference: a location whose IPv6 is down is reached over '
          'IPv4', () async {
        final app = await dualDevice(preference);
        app.places.withoutIpv6.add(there);
        await app.choose(there);
        await app.tap();
        expect(app.controller.isConnected, isTrue);
        expect(app.cloud.only.location, there);
        expect(app.places.families.take(2), [
          '$there: omitted',
          '$there: ipv4',
        ]);
        expect(
          app.places.families.where((sent) => !sent.endsWith('omitted')),
          hasLength(1),
        );
        expect(app.places.ipv6, isFalse);
        expect(app.controller.notice?.messageKey, 'network.ipv4Fallback');
      });
    }

    for (final dualStack in [false, true]) {
      test('AmneziaWG does not ask for the IPv6 its location just refused, '
          'and ${dualStack ? 'says nothing of a tunnel that has it' : 'tells '
                    'the fallback'}', () async {
        final app = await dualDevice(amneziaWg);
        app.api.locationsResult = [
          _cloudLocation(here),
          const Location(
            id: there,
            city: 'Frankfurt',
            countryCode: 'DE',
            displayName: there,
            supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.amneziaWg},
            supportsIpv6: true,
            supportsAmneziaIpv6: true,
          ),
        ];
        app.places
          ..withoutIpv6.add(there)
          ..amneziaDualStack = dualStack;
        await app.controller.refreshLocations();
        await app.choose(there);
        app.places
          ..families.clear()
          ..amneziaIpv6Asked.clear();
        await app.tap();
        expect(app.controller.isConnected, isTrue);
        expect(app.cloud.only.location, there);
        expect(app.places.families, ['$there: ipv4+ipv6', '$there: ipv4']);
        expect(app.places.amneziaIpv6Asked, [false]);
        expect(
          app.controller.notice?.messageKey,
          dualStack ? isNull : 'network.ipv4Fallback',
        );
      });
    }

    test('a catalogue that still announces IPv6 there costs one more request '
        'only', () async {
      final app = await dualDevice(wireGuard);
      app.api.locationsResult = [
        _cloudLocation(here),
        Location(
          id: there,
          city: 'Frankfurt',
          countryCode: 'DE',
          displayName: there,
          supportedProtocols: const {VpnProtocol.wireGuard},
          supportsIpv6: true,
        ),
      ];
      app.places.withoutIpv6.add(there);
      await app.controller.refreshLocations();
      await app.choose(there);
      app.places.families.clear();
      await app.tap();
      expect(app.controller.isConnected, isTrue);
      expect(app.places.families.take(2), [
        '$there: ipv4+ipv6',
        '$there: ipv4',
      ]);
      expect(app.controller.notice?.messageKey, 'network.ipv4Fallback');
    });

    test('a device that stays where it is keeps its IPv6', () async {
      final app = await dualDevice(ProtocolPreference.openVpn);
      app.places.withoutIpv6.add(here);
      // The catalogue cannot be read as the connection starts.
      app.api.locationsFailure = const ApiNetworkException(stage: 'http');
      await app.tap();
      expect(app.controller.isConnected, isTrue);
      expect(app.places.families.toSet(), {'$here: omitted'});
      expect(app.places.ipv6, isTrue);

      // Nor does the preparation of the next launch take it away.
      app.api.locationsFailure = null;
      app.close();
      app.handset.prepared.clear();
      app.places.families.clear();
      await app.open();
      expect(app.places.families, ['$here: omitted']);
      expect(app.places.ipv6, isTrue);
    });
  });
}
