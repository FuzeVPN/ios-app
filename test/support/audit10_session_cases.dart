part of '../app_controller_test.dart';

class _Audit10SessionPrefs extends _FakePreferences {
  bool failLocation = false;
  bool failProtocol = false;
  int locationReads = 0;
  int protocolReads = 0;
  @override
  Future<String?> readSelectedLocation() async {
    locationReads++;
    if (failLocation) {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    return super.readSelectedLocation();
  }

  @override
  Future<String?> readSelectedProtocol() async {
    protocolReads++;
    if (failProtocol) {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    return super.readSelectedProtocol();
  }
}

void audit10Session() {
  group('audit10 session profils', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final transient in [false, true]) {
      test(
        'admission et préparation, lecture initiale en panne=$transient',
        () async {
          final api = _PreparedApi()
            ..profilesByToken['session-a'] = _profile('user-a')
            ..locationsResult = [_amneziaLocation(), _frankfurt02]
            ..deviceConfiguration = _wireGuardConfigurationFor('device-current')
            ..profiles.add(VpnProtocol.wireGuard)
            ..updateDevices();
          final store = _FakeSessionStore()
            ..storedSession = _session('session-a')
            ..deviceIds['user-a'] = 'device-current';
          if (transient) {
            store.readFailure = const NativeVpnException(
              'secure_storage_read_failed',
            );
          }
          final tunnel = _PreparedTunnel();
          final c = _controller(
            api: api,
            store: store,
            preferences: _FakePreferences()..selectedLocation = _frankfurt.id,
            tunnel: tunnel,
          );
          addTearDown(() async {
            c.dispose();
            await tunnel.close();
          });
          await c.initialize();
          if (transient) {
            expect(c.hasPendingAccountRestoration, isTrue);
            store.readFailure = null;
            await c.retryAccountRestoration();
          }
          await pumpEventQueue();
          expect(c.isSignedIn, isTrue);
          expect(c.currentDeviceId, 'device-current');
          expect(c.selectedLocation?.id, _frankfurt.id);
          final observed = (
            api.availabilityCalls,
            tunnel.cachedKeys.length,
            c.stealthProposable,
          );
          if (transient) {
            await c.onAppResumed();
            await pumpEventQueue();
            expect(tunnel.cachedKeys, hasLength(2));
            expect(c.stealthProposable, isTrue);
          }
          expect(observed, (1, 2, true));
        },
      );
    }
    for (final mode in [
      'aucune',
      'session+lieu',
      'lieu',
      'protocole',
      'appareil',
    ]) {
      test('relecture des choix hors ligne, panne=$mode', () async {
        final prefs = _Audit10SessionPrefs()
          ..selectedLocation = _frankfurt.id
          ..selectedProtocol = 'wireguard'
          ..failLocation = mode.contains('lieu')
          ..failProtocol = mode == 'protocole';
        const offline = ApiNetworkException(stage: 'dns');
        final tunnel = _OfflineTunnel()..keepEntries('device-current');
        final h = await _restoredHarness(
          events: [],
          withTunnel: tunnel,
          preferences: prefs,
          prepare: (api, store, _) {
            if (mode == 'appareil') {
              store.hooks['readCurrentDevice'] = () async =>
                  throw const NativeVpnException('secure_storage_read_failed');
            } else {
              api.hooks['me'] = () async => throw offline;
            }
            api.locationsFailure = offline;
            if (mode.contains('session')) {
              store.readFailure = const NativeVpnException(
                'secure_storage_read_failed',
              );
            }
          },
        );
        addTearDown(h.close);
        expect(h.controller.hasPendingAccountRestoration, isTrue);
        if (mode != 'aucune') {
          expect(h.controller.offlinePreparedTarget, isNull);
        }
        h.store.hooks.remove('readCurrentDevice');
        h.api.hooks['me'] = () async => throw offline;
        h.store.readFailure = null;
        prefs
          ..failLocation = false
          ..failProtocol = false;
        await h.controller.retryAccountRestoration();
        await h.controller.retryAccountRestoration();
        expect(h.controller.hasPendingAccountRestoration, isTrue);
        expect(
          h.controller.offlinePreparedTarget?.locationId,
          _frankfurt.id,
          reason:
              'reads=${prefs.locationReads}/${prefs.protocolReads}, cible=${tunnel.reads.length}',
        );
      });
    }
  });
}
