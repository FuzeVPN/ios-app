part of '../app_controller_test.dart';

/// The API's rules for a device that leaves `frankfurt-02` for
/// `frankfurt-01`: a profile of its own holds it at its node, an OpenVPN one
/// moves only with a certificate that lasts and with the old node's answer.
class _MoveApi extends _AmneziaApi {
  _MoveApi({this.openVpnExpiresAt, this.sourceAnswers = true});

  String location = _frankfurt02.id;
  DateTime? openVpnExpiresAt;
  bool sourceAnswers;
  final registrationFailures = <ApiException>[];

  /// The next answers to a release, thrown once the API carried it out.
  final lostReleases = <ApiFailure>[];

  /// The next answers to a move, thrown once the API began it.
  final lostMoves = <ApiFailure>[];
  final revokedCsrs = <String>{};
  String? _csr;

  static const _refused = ApiException(
    statusCode: 409,
    errorCode: 'device_location_locked',
  );
  static const unavailable = ApiException(
    statusCode: 503,
    errorCode: 'target_unavailable',
  );

  @override
  void updateDevices() {
    deviceListResult = DeviceList(
      limit: 2,
      devices: [
        if (profiles.isNotEmpty)
          VpnDevice(
            deviceId: 'device-current',
            name: 'FuzeVPN',
            location: location == _frankfurt.id ? _frankfurt : _frankfurt02,
            createdAt: null,
            profiles: [
              for (final protocol in profiles)
                VpnProfile(
                  protocol: protocol,
                  status: 'active',
                  expiresAt: protocol == VpnProtocol.openVpn
                      ? openVpnExpiresAt
                      : null,
                ),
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
    if (locationId != location &&
        (profiles.contains(VpnProtocol.openVpn) ||
            profiles.contains(VpnProtocol.amneziaWg))) {
      throw _refused;
    }
    if (registrationFailures.isNotEmpty) {
      throw registrationFailures.removeAt(0);
    }
    location = locationId;
    return super.registerDevice(
      token: token,
      name: name,
      publicKey: publicKey,
      locationId: locationId,
      requestIpv6: requestIpv6,
    );
  }

  @override
  Future<DeviceLocationMigration> startLocationMigration({
    required String token,
    required String deviceId,
    required String locationId,
  }) async {
    final migration = await super.startLocationMigration(
      token: token,
      deviceId: deviceId,
      locationId: locationId,
    );
    if (profiles.contains(VpnProtocol.amneziaWg)) throw _refused;
    final expiresAt = openVpnExpiresAt;
    if (profiles.contains(VpnProtocol.openVpn) &&
        expiresAt != null &&
        expiresAt.isBefore(DateTime.now().add(const Duration(minutes: 5)))) {
      throw const ApiException(
        statusCode: 409,
        errorCode: 'location_migration_blocked',
      );
    }
    if (!sourceAnswers) throw unavailable;
    location = locationId;
    updateDevices();
    if (lostMoves.isNotEmpty) throw lostMoves.removeAt(0);
    return migration;
  }

  @override
  Future<void> revokeOpenVpnProfile({
    required String token,
    required String deviceId,
  }) async {
    await super.revokeOpenVpnProfile(token: token, deviceId: deviceId);
    if (profiles.remove(VpnProtocol.openVpn)) revokedCsrs.addAll([?_csr]);
    updateDevices();
    if (lostReleases.isNotEmpty) throw lostReleases.removeAt(0);
  }

  @override
  Future<OpenVpnActivation> createOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  }) async {
    final activation = await super.createOpenVpnProfile(
      token: token,
      deviceId: deviceId,
      csrPem: csrPem,
      requestIpv6: requestIpv6,
    );
    // The signer returns the certificate it already issued for that key.
    if (revokedCsrs.contains(csrPem)) {
      throw const ApiException(
        statusCode: 503,
        errorCode: 'openvpn_signer_invalid_response',
      );
    }
    _csr = csrPem;
    profiles.add(VpnProtocol.openVpn);
    openVpnExpiresAt = DateTime.now().add(const Duration(days: 90));
    updateDevices();
    return activation;
  }

  @override
  Future<OpenVpnActivation> renewOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  }) async {
    final activation = await super.renewOpenVpnProfile(
      token: token,
      deviceId: deviceId,
      csrPem: csrPem,
      requestIpv6: requestIpv6,
    );
    if (!profiles.contains(VpnProtocol.openVpn)) {
      throw const ApiException(statusCode: 404, errorCode: 'not_found');
    }
    return activation;
  }
}

/// Native code's OpenVPN identity: one key per device, erased with its
/// certificate.
class _MoveTunnel extends _AmneziaTunnel {
  int _keys = 0;

  @override
  Future<void> clearOpenVpnIdentity({
    required String accountId,
    required String deviceId,
  }) async {
    await super.clearOpenVpnIdentity(accountId: accountId, deviceId: deviceId);
    openVpnCsr = 'openvpn-csr-${++_keys}';
    openVpnCertificateStatus = _noCertificate;
  }
}

typedef _MoveHarness = ({
  VpnAppController controller,
  _MoveApi api,
  _MoveTunnel tunnel,
  _FakeSessionStore store,
});

/// The device is at `frankfurt-02` and `frankfurt-01` is selected.
Future<_MoveHarness> _moveHarness(
  _MoveApi api, {
  required Set<VpnProtocol> profiles,
  required ProtocolPreference preference,
  bool sourceListed = true,
  bool targetHasWireGuard = true,
  _FakeSessionStore? withStore,
  Future<void> Function() settle = pumpEventQueue,
}) async {
  final target = _amneziaLocation(wireGuard: targetHasWireGuard);
  api
    ..profilesByToken['session-a'] = _profile('user-a')
    ..deviceConfiguration = _wireGuardConfigurationFor('device-current')
    ..openVpnActivation = _openVpnActivation('device-current')
    ..locationsResult = [target, if (sourceListed) _frankfurt02]
    ..migrationStartResult = _moveMigration(LocationMigrationStatus.ready)
    ..profiles.addAll(profiles)
    ..updateDevices();
  final store = (withStore ?? _FakeSessionStore())
    ..storedSession ??= _session('session-a')
    ..deviceIds['user-a'] = 'device-current';
  final tunnel = _MoveTunnel();
  if (profiles.contains(VpnProtocol.openVpn)) {
    tunnel.openVpnCertificateStatus = _certificate(
      OpenVpnCertificatePhase.valid,
      DateTime.utc(2099),
    );
  }
  final controller = _controller(
    api: api,
    store: store,
    preferences: _FakePreferences()
      ..selectedLocation = target.id
      ..selectedProtocol = preference.storageValue,
    tunnel: tunnel,
    migrationDelay: (_) => Future<void>.value(),
  );
  addTearDown(() async {
    controller.dispose();
    await tunnel.close();
  });
  await controller.initialize();
  await settle();
  return (controller: controller, api: api, tunnel: tunnel, store: store);
}

DeviceLocationMigration _moveMigration(LocationMigrationStatus status) =>
    DeviceLocationMigration(
      migrationId: 'migration-test',
      deviceId: 'device-current',
      sourceLocationId: _frankfurt02.id,
      targetLocationId: _frankfurt.id,
      status: status,
    );

class _RenewableSessionStore extends _HeldRenewalSessionStore {
  @override
  Future<SessionRenewal> upgradeSession({required String userId}) async =>
      SessionRenewal(renewable: true, session: storedSession!);
}

/// The service already removed the old profile, but its DELETE reply is late.
class _DelayedReleaseApi extends _MoveApi {
  _DelayedReleaseApi({super.openVpnExpiresAt});
  final removed = Completer<void>();
  final reply = Completer<void>();

  @override
  Future<void> revokeOpenVpnProfile({
    required String token,
    required String deviceId,
  }) async {
    await super.revokeOpenVpnProfile(token: token, deviceId: deviceId);
    removed.complete();
    await reply.future;
  }
}

void audit6OpenVpnLieuxTests() => group('OpenVPN and location moves', () {
  const openVpn = VpnProtocol.openVpn;
  const wireGuard = VpnProtocol.wireGuard;
  const amneziaWg = VpnProtocol.amneziaWg;
  const timeout = ApiNetworkException(code: 'network_timeout', stage: 'http');

  int connections(_MoveHarness h, ProtocolPreference preference) =>
      preference == ProtocolPreference.amneziaWg
      ? h.tunnel.amneziaConnections.length
      : h.tunnel.openVpnConnections.length;

  test(
    'audit7 late DELETE cannot erase a newly activated OpenVPN key',
    () async {
      final api = _DelayedReleaseApi();
      final h = await _moveHarness(
        api,
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.wireGuard,
      );
      final c = h.controller;
      final oldKey = h.tunnel.openVpnCsr;
      final cancelled = c.connect();
      await api.removed.future.timeout(const Duration(seconds: 5));
      await c.cancelConnectionAttempt();
      await c.selectProtocolPreference(ProtocolPreference.openVpn);
      await c.changeLocationAndConnect(_frankfurt02);
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(api.profiles, contains(openVpn));
      final newKey = h.tunnel.openVpnCsr;
      expect(newKey, isNot(oldKey));
      expect(api._csr, newKey);
      api.reply.complete();
      await cancelled;
      await pumpEventQueue();
      expect(h.tunnel.openVpnCsr, newKey);
      expect(h.tunnel.clearedOpenVpnIdentities, hasLength(1));
    },
  );

  test(
    'audit7 cancelled expiring certificate move still clears obsolete key',
    () async {
      final api = _DelayedReleaseApi(
        openVpnExpiresAt: DateTime.now().add(const Duration(minutes: 8)),
      );
      final h = await _moveHarness(
        api,
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.openVpn,
      );
      final cancelled = h.controller.connect();
      await api.removed.future.timeout(const Duration(seconds: 5));
      await h.controller.cancelConnectionAttempt();
      api.reply.complete();
      await cancelled;
      await pumpEventQueue();
      expect(api.profiles, isNot(contains(openVpn)));
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.tunnel.clearedOpenVpnIdentities, ['user-a/device-current']);
    },
  );

  group('a certificate too old for a move', () {
    for (final preference in [
      ProtocolPreference.openVpn,
      ProtocolPreference.amneziaWg,
    ]) {
      final profiles = {
        wireGuard,
        openVpn,
        if (preference == ProtocolPreference.amneziaWg) amneziaWg,
      };
      for (final (label, left) in const [
        ('expired', Duration(days: -30)),
        ('expiring within the margin of the API', Duration(minutes: 3)),
        ('expiring during the move', Duration(minutes: 8)),
      ]) {
        test('$label is released first (${preference.name})', () async {
          final h = await _moveHarness(
            _MoveApi(openVpnExpiresAt: DateTime.now().add(left)),
            profiles: profiles,
            preference: preference,
          );
          h.tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expired,
            DateTime.now().add(left),
          );
          await h.controller.connect();
          expect(h.controller.notice, isNull);
          expect(connections(h, preference), 1);
          expect(h.api.revokeOpenVpnProfileIds, ['device-current']);
          expect(h.tunnel.clearedOpenVpnIdentities, ['user-a/device-current']);
          expect(h.api.startMigrationCalls, isEmpty);
          expect(h.api.registerDeviceCalls.single.locationId, _frankfurt.id);
          if (preference == ProtocolPreference.openVpn) {
            final connection = h.tunnel.openVpnConnections.single;
            expect(connection.renewal, isFalse);
            expect(connection.preserveExistingCertificate, isFalse);
            expect(h.api.createOpenVpnCalls.single.csrPem, 'openvpn-csr-1');
          }
        });
      }

      test(
        'one that lasts moves with its device (${preference.name})',
        () async {
          final h = await _moveHarness(
            _MoveApi(
              openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)),
            ),
            profiles: profiles,
            preference: preference,
          );
          await h.controller.connect();
          expect(connections(h, preference), 1);
          expect(h.api.startMigrationCalls, hasLength(1));
          expect(h.api.revokeOpenVpnProfileIds, isEmpty);
          expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
        },
      );
    }

    test('is dated by the server when the phone clock is late', () async {
      final h = await _moveHarness(
        _MoveApi(
          openVpnExpiresAt: DateTime.now().add(const Duration(minutes: 30)),
        ),
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.openVpn,
        withStore: _FakeSessionStore()
          ..storedSession = AuthSession(
            accessToken: 'session-a',
            expiresAt: DateTime.utc(2099),
            serverClock: () => DateTime.now().add(const Duration(hours: 1)),
          ),
      );
      await h.controller.connect();
      expect(h.api.revokeOpenVpnProfileIds, hasLength(1));
      expect(h.api.startMigrationCalls, isEmpty);
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });
  });

  group('leaving a node that no longer answers', () {
    for (final profiles in [
      {wireGuard, amneziaWg},
      {wireGuard},
    ]) {
      test('AmneziaWG registers its device at the new location '
          '(${profiles.map((p) => p.name).join(', ')})', () async {
        final h = await _moveHarness(
          _MoveApi(sourceAnswers: false),
          profiles: profiles,
          preference: ProtocolPreference.amneziaWg,
        );
        await h.controller.connect();
        expect(h.controller.notice, isNull);
        expect(h.api.startMigrationCalls, isEmpty);
        expect(h.api.registerDeviceCalls.single.locationId, _frankfurt.id);
        expect(h.api.attachedAmnezia.map((call) => call.$2), [
          'device-current',
        ]);
        expect(h.api.createdAmnezia, isEmpty);
        expect(h.tunnel.amneziaConnections.single.$3, _frankfurt.id);
        expect(h.controller.isLocationMigrationLocked, isFalse);
      });
    }

    test('a location without WireGuard still needs a migration', () async {
      final h = await _moveHarness(
        _MoveApi(),
        profiles: {wireGuard, amneziaWg},
        preference: ProtocolPreference.amneziaWg,
        targetHasWireGuard: false,
      );
      await h.controller.connect();
      expect(h.api.startMigrationCalls, hasLength(1));
      expect(h.api.registerDeviceCalls, isEmpty);
      expect(h.tunnel.amneziaConnections, hasLength(1));
    });

    for (final preference in [
      ProtocolPreference.openVpn,
      ProtocolPreference.amneziaWg,
    ]) {
      final profiles = {
        wireGuard,
        openVpn,
        if (preference == ProtocolPreference.amneziaWg) amneziaWg,
      };
      _MoveApi stranded() => _MoveApi(
        openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)),
        sourceAnswers: false,
      );

      test('once out of the catalogue, its OpenVPN profile no longer holds '
          'the device (${preference.name})', () async {
        final h = await _moveHarness(
          stranded(),
          profiles: profiles,
          preference: preference,
          sourceListed: false,
        );
        await h.controller.connect();
        expect(h.controller.notice, isNull);
        expect(h.api.startMigrationCalls, hasLength(1));
        expect(h.api.revokeOpenVpnProfileIds, hasLength(1));
        expect(h.api.registerDeviceCalls.single.locationId, _frankfurt.id);
        expect(connections(h, preference), 1);
      });

      test(
        'still offered, it keeps the profile (${preference.name})',
        () async {
          final h = await _moveHarness(
            stranded(),
            profiles: profiles,
            preference: preference,
          );
          await h.controller.connect();
          expect(h.controller.notice?.arguments['code'], 'target_unavailable');
          expect(h.api.revokeOpenVpnProfileIds, isEmpty);
          expect(h.api.registerDeviceCalls, isEmpty);
          expect(connections(h, preference), 0);
        },
      );
    }

    test('a registration refused after the release is made by the next '
        'attempt', () async {
      final h = await _moveHarness(
        _MoveApi(
          openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)),
          sourceAnswers: false,
        )..registrationFailures.add(_MoveApi.unavailable),
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.openVpn,
        sourceListed: false,
      );
      await h.controller.connect();
      expect(h.controller.notice?.arguments['code'], 'target_unavailable');
      expect(h.tunnel.openVpnConnections, isEmpty);
      await h.controller.connect();
      expect(h.api.revokeOpenVpnProfileIds, hasLength(1));
      expect(h.api.registerDeviceCalls, hasLength(1));
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    test('a move cancelled before its refusal releases nothing', () async {
      final h = await _moveHarness(
        _MoveApi(
          openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)),
          sourceAnswers: false,
        ),
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.openVpn,
        sourceListed: false,
      );
      final entered = Completer<void>(), release = Completer<void>();
      h.api.hooks['startLocationMigration'] = () async {
        entered.complete();
        await release.future;
      };
      final attempt = h.controller.connect();
      await entered.future;
      await h.controller.cancelConnectionAttempt();
      release.complete();
      await attempt;
      await pumpEventQueue();
      expect(h.api.revokeOpenVpnProfileIds, isEmpty);
      expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
      expect(h.api.registerDeviceCalls, isEmpty);
      expect(h.controller.notice, isNull);
    });
  });

  group('a request refused with 401', () {
    const refusal = ApiException(statusCode: 401, errorCode: 'unauthorized');
    for (final action in ['migration', 'release', 'create', 'renew']) {
      for (final cancelled in [true, false]) {
        test('$action is ${cancelled ? 'not ' : ''}sent again '
            '${cancelled ? 'once cancelled' : 'with the new token'}', () async {
          final store = _RenewableSessionStore()
            ..storedSession = _session('session-a');
          final api = _MoveApi(
            openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)),
          )..profilesByToken['rotated'] = _profile('user-a');
          if (action == 'create' || action == 'renew') {
            api.location = _frankfurt.id;
          }
          final h = await _moveHarness(
            api,
            profiles: {wireGuard, openVpn},
            preference: action == 'release'
                ? ProtocolPreference.wireGuard
                : ProtocolPreference.openVpn,
            withStore: store,
          );
          if (action == 'renew') {
            h.tunnel.openVpnCertificateStatus = _certificate(
              OpenVpnCertificatePhase.expiring,
              DateTime.now().add(const Duration(days: 3)),
            );
          }
          int sent() => switch (action) {
            'migration' => api.startMigrationCalls.length,
            'release' => api.revokeOpenVpnProfileIds.length,
            'create' => api.createOpenVpnCalls.length,
            _ => api.renewOpenVpnCalls,
          };
          api
            ..startMigrationFailure = refusal
            ..revokeOpenVpnProfileFailure = refusal
            ..createOpenVpnFailure = refusal
            ..renewOpenVpnFailure = refusal;
          final command = h.controller.connect();
          await pumpEventQueue();
          expect(sent(), 1);
          expect(store.refreshing, isTrue);
          if (cancelled) await h.controller.cancelConnectionAttempt();
          api
            ..startMigrationFailure = null
            ..revokeOpenVpnProfileFailure = null
            ..createOpenVpnFailure = null
            ..renewOpenVpnFailure = null;
          store.release.complete();
          await command;
          await pumpEventQueue();
          expect(sent(), cancelled ? 1 : 2);
          final started =
              h.tunnel.openVpnConnections.length +
              h.tunnel.wireGuardConnections.length;
          expect(started, cancelled ? 0 : 1);
          if (cancelled) {
            expect(h.controller.isLocationMigrationLocked, isFalse);
            expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
          }
        });
      }
    }
  });

  group('an OpenVPN release whose answer is lost', () {
    Future<_MoveHarness> released(List<ApiFailure> lost) async {
      final h = await _moveHarness(
        _MoveApi(openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)))
          ..lostReleases.addAll(lost)
          ..revokedCsrs.add('public-p256-csr-only'),
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.wireGuard,
      );
      await h.controller.connect();
      return h;
    }

    for (final (label, failure) in const [
      ('network', ApiNetworkException()),
      ('gateway', ApiException(statusCode: 502, errorCode: 'api_error')),
    ]) {
      test('is sent again, and its key erased ($label)', () async {
        final h = await released([failure]);
        expect(h.api.revokeOpenVpnProfileIds, hasLength(2));
        expect(h.tunnel.clearedOpenVpnIdentities, ['user-a/device-current']);
        expect(h.tunnel.wireGuardConnections, hasLength(1));
        expect(h.controller.notice, isNull);
      });
    }

    test('is not sent again after a refusal', () async {
      final h = await released(const [
        ApiException(statusCode: 503, errorCode: 'openvpn_signer_unavailable'),
      ]);
      expect(h.api.revokeOpenVpnProfileIds, hasLength(1));
      expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
    });

    for (final (label, status) in [
      (
        'valid',
        _certificate(OpenVpnCertificatePhase.valid, DateTime.utc(2099)),
      ),
      (
        'expiring',
        _certificate(OpenVpnCertificatePhase.expiring, DateTime.utc(2099)),
      ),
      (
        'renewal pending',
        _certificate(
          OpenVpnCertificatePhase.valid,
          DateTime.utc(2099),
          renewalPending: true,
        ),
      ),
    ]) {
      test('leaves no refused key to a later OpenVPN connection '
          '($label)', () async {
        final h = await released(const [timeout]);
        expect(h.api.revokeOpenVpnProfileIds, hasLength(1));
        expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
        await h.controller.connect();
        expect(h.tunnel.wireGuardConnections, hasLength(1));
        await h.controller.disconnect();
        await h.controller.selectProtocol(openVpn);
        h.tunnel.openVpnCertificateStatus = status;
        await h.controller.connect();
        expect(h.controller.notice, isNull);
        expect(h.tunnel.clearedOpenVpnIdentities, ['user-a/device-current']);
        expect(h.api.renewOpenVpnCalls, 0);
        expect(h.api.createOpenVpnCalls.single.csrPem, 'openvpn-csr-1');
        final connection = h.tunnel.openVpnConnections.single;
        expect(connection.renewal, isFalse);
      });
    }

    test(
      'audit7 missing certificate after an unacknowledged revocation',
      () async {
        final h = await released(const [timeout]);
        expect(h.api.revokeOpenVpnProfileIds, hasLength(1));
        expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
        await h.controller.connect();
        expect(h.tunnel.wireGuardConnections, hasLength(1));
        await h.controller.disconnect();
        await h.controller.selectProtocol(openVpn);
        h.tunnel.openVpnCertificateStatus = _noCertificate;
        await h.controller.connect();
        expect(h.controller.notice, isNull);
        expect(h.tunnel.clearedOpenVpnIdentities, ['user-a/device-current']);
        expect(h.api.createOpenVpnCalls.single.csrPem, 'openvpn-csr-1');
        expect(h.tunnel.openVpnConnections.single.renewal, isFalse);
      },
    );

    test('the key of a listed profile stays', () async {
      final api = _MoveApi(
        openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)),
      )..location = _frankfurt.id;
      final h = await _moveHarness(
        api,
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.openVpn,
      );
      await h.controller.connect();
      expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    test('a key without a certificate stays, as its creation may be under '
        'way', () async {
      final api = _MoveApi()..location = _frankfurt.id;
      final h = await _moveHarness(
        api,
        profiles: {wireGuard},
        preference: ProtocolPreference.openVpn,
      );
      await h.controller.connect();
      expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
      expect(h.api.createOpenVpnCalls.single.csrPem, 'public-p256-csr-only');
    });
  });

  group('a move request whose answer is lost', () {
    const gateway = ApiException(statusCode: 503, errorCode: 'api_error');

    /// Changes location from a running tunnel, as the person confirms it.
    Future<_MoveHarness> moving(
      List<ApiFailure> lost, {
      ProtocolPreference preference = ProtocolPreference.openVpn,
      Future<void> Function(_MoveHarness)? during,
    }) async {
      final h = await _moveHarness(
        _MoveApi(openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)))
          ..lostMoves.addAll(lost),
        profiles: {
          wireGuard,
          openVpn,
          if (preference == ProtocolPreference.amneziaWg) amneziaWg,
        },
        preference: preference,
      );
      h.tunnel.emitState(
        VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: preference.engine,
          locationId: _frankfurt02.id,
        ),
      );
      await pumpEventQueue();
      expect(h.controller.isConnected, isTrue);
      await during?.call(h);
      await h.controller.changeLocationAndConnect(h.controller.locations.first);
      await pumpEventQueue();
      return h;
    }

    for (final (label, failure) in const [
      ('network', ApiNetworkException(stage: 'http')),
      ('unreadable', ApiProtocolException()),
      ('502', ApiException(statusCode: 502, errorCode: 'api_error')),
      ('503', gateway),
      ('504', ApiException(statusCode: 504, errorCode: 'api_error')),
    ]) {
      for (final preference in [
        ProtocolPreference.openVpn,
        ProtocolPreference.amneziaWg,
      ]) {
        test('is sent again, and the change goes on '
            '($label, ${preference.name})', () async {
          final h = await moving([failure], preference: preference);
          expect(h.tunnel.disconnectCalls, 1);
          expect(h.api.startMigrationCalls, hasLength(2));
          expect(connections(h, preference), 1);
          expect(h.controller.notice, isNull);
          expect(h.controller.isLocationMigrationLocked, isFalse);
          expect(h.store.migrations, isEmpty);
        });
      }
    }

    test('is sent three times at most', () async {
      final h = await moving(List.filled(4, gateway, growable: true));
      expect(h.api.startMigrationCalls, hasLength(3));
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.notice, isNotNull);
      expect(h.controller.isConnecting, isFalse);
    });

    test('a timeout is not waited for twice', () async {
      final h = await moving([timeout]);
      expect(h.api.startMigrationCalls, hasLength(1));
      expect(h.tunnel.openVpnConnections, isEmpty);
    });

    test('is not sent again once cancelled', () async {
      Future<void>? cancelling;
      final h = await moving(
        [],
        during: (h) async {
          h.api.hooks['startLocationMigration'] = () async {
            cancelling ??= h.controller.cancelConnectionAttempt();
            throw const ApiNetworkException(stage: 'http');
          };
        },
      );
      await cancelling;
      await pumpEventQueue();
      expect(cancelling, isNotNull);
      expect(h.api.startMigrationCalls, isEmpty);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isStartingLocationMigration, isFalse);
      expect(h.controller.notice, isNull);
    });
  });

  group('a change whose progress read fails', () {
    Future<_MoveHarness> changing(
      List<ApiFailure> failures, {
      bool hidden = false,
      String read = 'getLocationMigration',
      Future<void> Function() settle = pumpEventQueue,
    }) async {
      final h = await _moveHarness(
        _MoveApi(
          openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)),
        ),
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.openVpn,
        settle: settle,
      );
      h.api
        ..migrationStartResult = _moveMigration(
          LocationMigrationStatus.draining,
        )
        ..migrationPollResults.add(
          _moveMigration(LocationMigrationStatus.ready),
        );
      h.api.hooks['startLocationMigration'] = () async {
        if (hidden) h.controller.onAppPaused();
        h.api.hooks[read] = () async {
          if (failures.isNotEmpty) throw failures.removeAt(0);
        };
      };
      await h.controller.connect();
      if (hidden) await h.controller.onAppResumed();
      await settle();
      return h;
    }

    void finished(_MoveHarness h) {
      expect(h.tunnel.openVpnConnections.single.location.id, _frankfurt.id);
      expect(h.controller.notice, isNull);
      expect(h.controller.locationMigration, isNull);
      expect(h.store.migrations, isEmpty);
      expect(h.api.startMigrationCalls, hasLength(1));
    }

    for (final (label, failure) in const [
      ('network', ApiNetworkException()),
      ('503', ApiException(statusCode: 503, errorCode: 'server_error')),
      (
        '429',
        ApiException(
          statusCode: 429,
          errorCode: 'rate_limited',
          retryAfterSeconds: 5,
        ),
      ),
    ]) {
      for (final hidden in [false, true]) {
        test('goes on by itself ($label, '
            '${hidden ? 'hidden' : 'visible'})', () async {
          finished(await changing([failure], hidden: hidden));
        });
      }
      test('goes on when the final device list fails ($label)', () async {
        finished(await changing([failure], read: 'listDevices'));
      });
    }

    test('three failures in a row are waited for', () async {
      finished(
        await changing(
          List.filled(3, const ApiNetworkException(), growable: true),
        ),
      );
    });

    test('a refusal ends it at once', () async {
      final h = await changing([
        const ApiException(statusCode: 403, errorCode: 'forbidden'),
      ]);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.canResumeLocationMigration, isTrue);
    });

    test('a long delay asked by the API is shown, not waited for', () async {
      final h = await changing([
        const ApiException(
          statusCode: 429,
          errorCode: 'rate_limited',
          retryAfterSeconds: 600,
        ),
      ]);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.notice, isNotNull);
      expect(h.controller.canResumeLocationMigration, isTrue);
    });

    test('Cancel ends the wait before the next read', () async {
      final h = await _moveHarness(
        _MoveApi(
          openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)),
        ),
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.openVpn,
      );
      h.api.migrationStartResult = _moveMigration(
        LocationMigrationStatus.draining,
      );
      var reads = 0;
      Future<void>? cancelling;
      h.api.hooks['getLocationMigration'] = () async {
        reads++;
        cancelling = h.controller.cancelConnectionAttempt();
        throw const ApiNetworkException();
      };
      await h.controller.connect();
      await cancelling;
      await pumpEventQueue();
      expect(reads, 1);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isLocationMigrationPending, isTrue);
    });

    test('an AmneziaWG activation goes on by itself', () async {
      final api = _MoveApi()
        ..location = _frankfurt.id
        ..enrolmentResult = _amneziaProfile(activating: true);
      final h = await _moveHarness(
        api,
        profiles: {wireGuard},
        preference: ProtocolPreference.amneziaWg,
      );
      final failures = [
        const ApiNetworkException(),
        const ApiException(statusCode: 503, errorCode: 'server_error'),
      ];
      api.hooks['getAmneziaProfile'] = () async {
        if (failures.isNotEmpty) throw failures.removeAt(0);
      };
      await h.controller.connect();
      expect(h.controller.notice, isNull);
      expect(h.tunnel.amneziaConnections, hasLength(1));
    });

    Future<void> showPage(WidgetTester tester, VpnAppController controller) =>
        tester.pumpWidget(
          MaterialApp(
            theme: FuzeVpnTheme.light(),
            locale: const Locale('fr'),
            localizationsDelegates: AppLocalizationDelegates.all,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => SingleChildScrollView(
                  child: Column(
                    children: [
                      PrimaryVpnAction(controller: controller),
                      LocationMigrationBanner(controller: controller),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

    testWidgets('a fourth failure leaves its resumption to the main button', (
      tester,
    ) async {
      final h = await changing(
        List.filled(4, const ApiNetworkException(), growable: true),
        settle: tester.pump,
      );
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.notice, isNotNull);
      expect(h.store.migrations, hasLength(1));
      expect(h.controller.canResumeLocationMigration, isTrue);
      await showPage(tester, h.controller);
      expect(find.text('Changement d’emplacement…'), findsNothing);
      // Offered once, by the main button.
      expect(find.text('Reprendre le changement'), findsOneWidget);
      final resume = find.widgetWithText(
        FilledButton,
        'Reprendre le changement',
      );
      await tester.tap(resume);
      await tester.pumpAndSettle();
      expect(h.controller.locationMigration, isNull);
      expect(h.store.migrations, isEmpty);
      expect(h.tunnel.openVpnConnections, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
      await tester.pumpAndSettle();
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    testWidgets('a running tunnel keeps the main button, and the card its '
        'own', (tester) async {
      final h = await changing(
        List.filled(4, const ApiNetworkException(), growable: true),
        settle: tester.pump,
      );
      h.tunnel.emitConnected(openVpn);
      await tester.pump();
      expect(h.controller.canResumeLocationMigration, isFalse);
      await showPage(tester, h.controller);
      expect(
        find.widgetWithText(FilledButton, 'Se déconnecter'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(OutlinedButton, 'Reprendre le changement'),
        findsOneWidget,
      );
      // Stops the counters.
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await tester.pump();
      expect(h.controller.canResumeLocationMigration, isTrue);
    });
  });

  test('iOS is told of the whole connection work', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final h = await _moveHarness(
        _MoveApi(
          openVpnExpiresAt: DateTime.now().add(const Duration(days: 30)),
        ),
        profiles: {wireGuard, openVpn},
        preference: ProtocolPreference.openVpn,
      );
      final told = <String, List<bool>>{};
      for (final step in ['startLocationMigration', 'getLocationMigration']) {
        h.api.hooks[step] = () async =>
            told[step] = List.of(h.tunnel.appRequests);
      }
      h.api
        ..migrationStartResult = _moveMigration(
          LocationMigrationStatus.draining,
        )
        ..migrationPollResults.add(
          _moveMigration(LocationMigrationStatus.ready),
        );
      await h.controller.connect();
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(told, {
        'startLocationMigration': [true],
        'getLocationMigration': [true],
      });
      expect(h.tunnel.appRequests, [true, false]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
});
