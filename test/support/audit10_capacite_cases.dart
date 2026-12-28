part of '../app_controller_test.dart';

class _Capacite10Store extends _HandsetStore {
  _Capacite10Store(super.handset);
  bool refusesBinding = false;
  int refused = 0;
  @override
  Future<void> writeCurrentDeviceId({
    required String userId,
    required String deviceId,
  }) async {
    if (refusesBinding) {
      refused++;
      throw const NativeVpnException('secure_storage_write_failed');
    }
    await super.writeCurrentDeviceId(userId: userId, deviceId: deviceId);
  }
}

class _Capacite10Api extends _CloudApi {
  _Capacite10Api(super.cloud);
  @override
  Future<void> revokeDevice({
    required String token,
    required String deviceId,
  }) async {
    expect(cloud.only.id, deviceId);
    cloud.removeElsewhere();
    revokeDeviceIds.add(deviceId);
  }
}

class _Capacite10Tunnel extends _HandsetTunnel {
  _Capacite10Tunnel(super.handset, super.cloud);
  final clearBindings10 = <(String?, String?)>[];
  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) async {
    clearBindings10.add((expectedDeviceId, handset.device));
    await super.clearAccountIdentity(
      accountId: accountId,
      expectedDeviceId: expectedDeviceId,
    );
  }
}

void audit10Capacite() {
  for (final refusal in [false, true]) {
    test(
      'audit10 capacite DELETE after initial binding refused=$refusal',
      () async {
        final old = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = old);
        final handset = _Handset();
        final cloud = _Cloud()..limit = 5;
        final api = _Capacite10Api(cloud)
          ..profilesByToken['session-a'] = _profile('user-a')
          ..locationsResult = [_cloudLocation('frankfurt-01')];
        final tunnel = _Capacite10Tunnel(handset, cloud);
        final store = _Capacite10Store(handset)
          ..storedSession = _session('session-a')
          ..refusesBinding = refusal;
        final controller = _controller(
          api: api,
          store: store,
          preferences: _FakePreferences()
            ..selectedLocation = 'frankfurt-01'
            ..selectedProtocol = 'wireguard',
          tunnel: tunnel,
          migrationDelay: (_) async {},
        );
        addTearDown(controller.dispose);
        await controller.initialize();
        await pumpEventQueue(times: 60);
        final registered = cloud.only.id;
        expect(store.refused > 0, refusal);
        await controller.refreshDevices();
        await pumpEventQueue(times: 60);
        final row = controller.deviceList.devices.single;
        expect(row.deviceId, registered);
        store.refusesBinding = false;
        await controller.revokeDevice(row);
        expect(api.revokeDeviceIds, [registered]);
        expect(cloud.devices, isEmpty);
        for (var i = 0; i < 2; ++i) {
          if (controller.deviceCleanupPending) {
            await controller.retryDeviceCleanup();
          }
        }
        final pending = controller.deviceCleanupPending;
        final before = cloud.count('register');
        await controller.connect();
        await pumpEventQueue(times: 60);
        expect(api.revokeDeviceIds, [registered]);
        expect(
          (pending, cloud.devices.length, controller.isConnected),
          (false, 1, true),
          reason:
              'current=${controller.currentDeviceId}, native=${handset.device}, clearBindings10=${tunnel.clearBindings10}, registration requests after connect=${cloud.count("register") - before}, notice=${controller.notice?.messageKey}',
        );
      },
    );
  }
}
