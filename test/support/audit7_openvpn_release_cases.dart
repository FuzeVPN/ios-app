part of '../app_controller_test.dart';

class _MoveReleaseStore extends _HandsetStore {
  _MoveReleaseStore() : super(_Handset()..device = 'device-current');

  late Future<void> Function() onMark;

  @override
  Future<void> writeAmneziaRelease({
    required String userId,
    required bool pending,
  }) async {
    await super.writeAmneziaRelease(userId: userId, pending: pending);
    if (pending) await onMark();
  }
}

class _MoveOpeningApi extends _MoveApi {
  @override
  Future<void> revokeAmneziaProfile({
    required String token,
    required String deviceId,
  }) async {
    await pause('revokeAmneziaProfile');
    await super.revokeAmneziaProfile(token: token, deviceId: deviceId);
  }
}

void audit7OpenVpnReleaseTests() => group('OpenVPN release marker', () {
  const profiles = {VpnProtocol.wireGuard, VpnProtocol.openVpn};

  group('P2P eligibility during a move', () {
    final target = Location(
      id: _frankfurt.id,
      city: _frankfurt.city,
      countryCode: _frankfurt.countryCode,
      displayName: _frankfurt.displayName,
      supportedProtocols: {
        ..._frankfurt.supportedProtocols,
        VpnProtocol.amneziaWg,
      },
      p2pAllowed: true,
    );

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });

    Future<void> publish(_MoveHarness h, Location row) async {
      h.api.locationsResult = [row, _frankfurt02];
      await h.controller.refreshLocations();
      expect(h.controller.locations.first.p2pAllowed, row.p2pAllowed);
    }

    void expectRefused(_MoveHarness h) {
      expect(h.controller.notice?.titleKey, 'locations.filterP2p');
      expect(h.tunnel.wireGuardConnections, isEmpty);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
      expect(h.tunnel.clearedAmnezia, isEmpty);
      expect(h.tunnel.clearedAccountIds, isEmpty);
    }

    for (final action in [
      'registerDevice',
      'startLocationMigration',
      'attachAmneziaProfile',
      'revokeOpenVpnProfile',
      'revokeAmneziaProfile',
    ]) {
      for (final outcome in ['allowed', 'withdrawn', 'cancelled']) {
        test('$action with delayed HTTP opening and $outcome', () async {
          final api = _MoveOpeningApi();
          if (action == 'attachAmneziaProfile') api.location = target.id;
          final h = await _moveHarness(
            api,
            profiles: switch (action) {
              'registerDevice' ||
              'attachAmneziaProfile' => {VpnProtocol.wireGuard},
              'revokeAmneziaProfile' => {
                VpnProtocol.wireGuard,
                VpnProtocol.amneziaWg,
              },
              _ => profiles,
            },
            preference: switch (action) {
              'startLocationMigration' => ProtocolPreference.openVpn,
              'attachAmneziaProfile' => ProtocolPreference.amneziaWg,
              _ => ProtocolPreference.wireGuard,
            },
          );
          await publish(h, target);
          final opening = DelayedHttpOpening();
          api.hooks[action] = () => opening.sendWith((client) async {
            const id = 'device-current';
            const token = 'test';
            switch (action) {
              case 'registerDevice':
                await client.registerDevice(
                  token: token,
                  name: 'fixture',
                  publicKey: 'fixture',
                  locationId: target.id,
                );
              case 'startLocationMigration':
                await client.startLocationMigration(
                  token: token,
                  deviceId: id,
                  locationId: target.id,
                );
              case 'attachAmneziaProfile':
                await client.attachAmneziaProfile(
                  token: token,
                  deviceId: id,
                  publicKey: h.tunnel.amneziaKey,
                );
              case 'revokeOpenVpnProfile':
                await client.revokeOpenVpnProfile(token: token, deviceId: id);
              case 'revokeAmneziaProfile':
                await client.revokeAmneziaProfile(token: token, deviceId: id);
            }
          });
          final move = h.controller.changeLocationAndConnect(
            target,
            requireP2p: true,
          );
          await opening.opening.future.timeout(const Duration(seconds: 5));
          if (outcome == 'withdrawn') await publish(h, _amneziaLocation());
          if (outcome == 'cancelled') {
            await h.controller.cancelConnectionAttempt();
          }
          expect(opening.requestsClosed, 0);
          opening.opened.complete();
          await move;
          expect(opening.requestsClosed, outcome == 'allowed' ? 1 : 0);
          if (outcome == 'allowed' && !action.startsWith('revoke')) {
            expect(opening.bytes, greaterThan(0));
          } else {
            expect(opening.bytes, 0);
          }
          if (outcome == 'withdrawn') expectRefused(h);
          if (outcome != 'allowed') expect(opening.aborts, greaterThan(0));
        });
      }
    }

    for (final protocol in [VpnProtocol.openVpn, VpnProtocol.amneziaWg]) {
      test('no DELETE after P2P loss while marking $protocol', () async {
        final store = _MoveReleaseStore();
        final original = {...profiles, protocol};
        final h = await _moveHarness(
          _MoveApi(),
          profiles: original,
          preference: ProtocolPreference.wireGuard,
          withStore: store,
        );
        await publish(h, target);
        final marks = <VpnProtocol>[];
        Future<void> withdraw(VpnProtocol marked) async {
          marks.add(marked);
          await publish(h, _frankfurt);
        }

        store.onMark = () => withdraw(VpnProtocol.amneziaWg);
        h.tunnel.hooks['markOpenVpnRelease'] = () =>
            withdraw(VpnProtocol.openVpn);
        await h.controller.changeLocationAndConnect(target, requireP2p: true);
        expect(marks, [protocol]);
        expect(h.api.revokeOpenVpnProfileIds, isEmpty);
        expect(h.api.revokedAmnezia, isEmpty);
        expect(h.api.profiles, original);
        expectRefused(h);
      });
    }

    test('a 401 cannot retry DELETE after P2P loss during rotation', () async {
      final store = _RenewableSessionStore()
        ..storedSession = _session('session-a');
      final h = await _moveHarness(
        _MoveApi()..profilesByToken['rotated'] = _profile('user-a'),
        profiles: profiles,
        preference: ProtocolPreference.wireGuard,
        withStore: store,
      );
      await publish(h, target);
      h.api.revokeOpenVpnProfileFailure = const ApiException(
        statusCode: 401,
        errorCode: 'unauthorized',
      );
      final move = h.controller.changeLocationAndConnect(
        target,
        requireP2p: true,
      );
      await pumpEventQueue();
      expect(store.refreshing, isTrue);
      await publish(h, _frankfurt);
      h.api.revokeOpenVpnProfileFailure = null;
      store.release.complete();
      await move;
      expect(h.api.revokeOpenVpnProfileIds, hasLength(1));
      expect(h.api.profiles, profiles);
      expectRefused(h);
    });

    test('a lost request cannot retry DELETE after P2P loss', () async {
      final h = await _moveHarness(
        _MoveApi(),
        profiles: profiles,
        preference: ProtocolPreference.wireGuard,
      );
      await publish(h, target);
      var attempts = 0;
      h.api.hooks['revokeOpenVpnProfile'] = () async {
        attempts++;
        if (attempts == 1) {
          await publish(h, _frankfurt);
          throw const ApiNetworkException(stage: 'http');
        }
      };
      await h.controller.changeLocationAndConnect(target, requireP2p: true);
      expect(attempts, 1);
      expect(h.api.profiles, profiles);
      expectRefused(h);
    });

    test(
      'a confirmed DELETE retires the obsolete key after P2P loss',
      () async {
        final api = _DelayedReleaseApi();
        final h = await _moveHarness(
          api,
          profiles: profiles,
          preference: ProtocolPreference.wireGuard,
        );
        await publish(h, target);
        final move = h.controller.changeLocationAndConnect(
          target,
          requireP2p: true,
        );
        await api.removed.future.timeout(const Duration(seconds: 5));
        await publish(h, _frankfurt);
        api.reply.complete();
        await move;
        expect(h.controller.notice?.titleKey, 'locations.filterP2p');
        expect(api.revokeOpenVpnProfileIds, hasLength(1));
        expect(api.profiles, {VpnProtocol.wireGuard});
        expect(h.tunnel.clearedOpenVpnIdentities, ['user-a/device-current']);
        expect(h.tunnel.wireGuardConnections, isEmpty);
        expect(h.tunnel.clearedAmnezia, isEmpty);
        expect(h.tunnel.clearedAccountIds, isEmpty);
      },
    );

    for (final renewal in [false, true]) {
      test(
        'no POST after P2P loss during CSR creation (renewal $renewal)',
        () async {
          final h = await _moveHarness(
            _MoveApi()..location = _frankfurt.id,
            profiles: renewal ? profiles : {VpnProtocol.wireGuard},
            preference: ProtocolPreference.openVpn,
          );
          if (renewal) {
            h.tunnel.openVpnCertificateStatus = _certificate(
              OpenVpnCertificatePhase.expiring,
              DateTime.now().add(const Duration(days: 3)),
            );
          }
          await publish(h, target);
          h.tunnel.hooks['getOrCreateOpenVpnCsr'] = () =>
              publish(h, _frankfurt);
          await h.controller.changeLocationAndConnect(target, requireP2p: true);
          expect(h.tunnel.openVpnCsrCalls.single.renewal, renewal);
          expect(h.api.createOpenVpnCalls, isEmpty);
          expect(h.api.renewOpenVpnCalls, 0);
          expectRefused(h);
        },
      );
    }
  });

  test('a failed marker write prevents the remote DELETE', () async {
    final h = await _moveHarness(
      _MoveApi(),
      profiles: profiles,
      preference: ProtocolPreference.wireGuard,
    );
    h.tunnel.hooks['markOpenVpnRelease'] = () async {
      throw const NativeVpnException('openvpn_identity_store_failed');
    };
    await h.controller.connect();
    expect(h.api.revokeOpenVpnProfileIds, isEmpty);
    expect(h.api.profiles, contains(VpnProtocol.openVpn));
    expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
    expect(h.controller.notice, isNotNull);
  });

  test('a cancelled marker write sends no DELETE and keeps the key', () async {
    final h = await _moveHarness(
      _MoveApi(),
      profiles: profiles,
      preference: ProtocolPreference.wireGuard,
    );
    final entered = Completer<void>();
    final resume = Completer<void>();
    h.tunnel.hooks['markOpenVpnRelease'] = () async {
      entered.complete();
      await resume.future;
    };
    final command = h.controller.connect();
    await entered.future.timeout(const Duration(seconds: 5));
    await h.controller.cancelConnectionAttempt();
    resume.complete();
    await command;
    expect(h.api.revokeOpenVpnProfileIds, isEmpty);
    final previous = h.tunnel.openVpnCsr;
    await h.controller.selectProtocolPreference(ProtocolPreference.openVpn);
    await h.controller.changeLocationAndConnect(_frankfurt02);
    expect(h.tunnel.openVpnConnections, hasLength(1));
    expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
    expect(h.tunnel.openVpnCsr, previous);
  });

  test('missing certificate alone never rotates a first CSR', () async {
    final h = await _moveHarness(
      _MoveApi()..location = _frankfurt.id,
      profiles: {VpnProtocol.wireGuard},
      preference: ProtocolPreference.openVpn,
    );
    final previous = h.tunnel.openVpnCsr;
    await h.controller.connect();
    expect(h.tunnel.openVpnConnections, hasLength(1));
    expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
    expect(h.api.createOpenVpnCalls.single.csrPem, previous);
  });
});
