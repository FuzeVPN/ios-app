import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart';

const _account = 'registered-b';
const _device = 'device-a';

class _Api extends SessionApi {
  Completer<UserProfile>? response;

  @override
  Future<UserProfile> me(String token) => response?.future ?? super.me(token);
}

class _Handset extends SessionTunnel implements PreparedVpnGateway {
  late _Store store;
  final permission = Completer<bool>();
  int prompts = 0;
  final starts = <String>[];
  final clearAttempts = <(String?, String?)>[];
  bool failClear = false;

  @override
  Future<bool> requestVpnPermission() async {
    prompts++;
    return permission.future;
  }

  @override
  Future<bool> hasCachedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  }) async =>
      !amnezia &&
      store.deviceIds[accountId] == deviceId &&
      locationId == frankfurt.id;

  @override
  Future<void> connectPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required ProtocolPreference preference,
  }) async {
    starts.add(deviceId);
    // Observe the command only. Do not assume a handshake or successful tunnel.
  }

  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) async {
    final actual = store.deviceIds[accountId];
    clearAttempts.add((expectedDeviceId, actual));
    // WireProfiles.validateClear / requireDevice.
    if (expectedDeviceId != actual) {
      throw const NativeVpnException('session_operation_cancelled');
    }
    if (failClear) {
      throw const NativeVpnException('secure_storage_write_failed');
    }
  }
}

class _Store extends SessionStore {
  _Store(super.tunnel) : super(nativeModel: true);
  bool failMigrationOnce = false;
  bool failBindingOnce = false;
  int migrationAttempts = 0;

  @override
  Future<void> clearCurrentDeviceId({required String userId}) async {
    if (failBindingOnce) {
      failBindingOnce = false;
      throw const NativeVpnException('secure_storage_unavailable');
    }
    await super.clearCurrentDeviceId(userId: userId);
  }

  @override
  Future<void> clearLocationMigration({
    required String userId,
    required String deviceId,
  }) async {
    migrationAttempts++;
    if (failMigrationOnce) {
      failMigrationOnce = false;
      throw const NativeVpnException('secure_storage_unavailable');
    }
  }
}

Future<({VpnAppController c, _Handset tunnel, _Store store, _Api api})>
_setup() async {
  final old = debugDefaultTargetPlatformOverride;
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = old);
  final tunnel = _Handset();
  final store = _Store(tunnel)
    ..activeUser = _account
    ..accountSessions[_account] = session('token-b')
    ..deviceIds[_account] = _device;
  tunnel.store = store;
  final api = _Api()..deviceRegistered = () => true;
  final c = VpnAppController(
    api: api,
    sessionStore: store,
    preferences: SessionPreferences(),
    tunnel: tunnel,
  );
  addTearDown(() async {
    c.dispose();
    await tunnel.close();
  });
  await c.initialize();
  await pumpEventQueue();
  expect(c.currentDevice?.deviceId, _device);
  expect(c.profile?.canUseVpn, true);
  expect(c.selectedLocation?.id, frankfurt.id);
  return (c: c, tunnel: tunnel, store: store, api: api);
}

void main() {
  for (final change in ['same', 'removed', 'no access']) {
    test('audit9 devices prepared permission then $change', () async {
      final h = await _setup();
      // The refresh was requested before the permission sheet became modal.
      final list = Completer<DeviceList>();
      h.api.onDevices = (_) => list.future;
      final refresh = h.c.refreshDevices();
      final me = Completer<UserProfile>();
      h.api.response = me;
      final profileRefresh = h.c.refreshGuestAccount();
      await pumpEventQueue();
      expect(h.c.isLoadingDevices, true);
      final pending = h.c.connect();
      await pumpEventQueue();
      expect(h.tunnel.prompts, 1);
      expect(h.c.isConnecting, true);
      expect(h.tunnel.starts, isEmpty);
      list.complete(
        DeviceList(
          limit: 5,
          devices: [if (change != 'removed') registeredDevice],
        ),
      );
      await refresh;
      me.complete(
        UserProfile(
          userId: _account,
          email: 'b@example.test',
          emailVerified: true,
          canUseVpn: change != 'no access',
        ),
      );
      expect(await profileRefresh, isTrue);
      expect(h.c.profile?.canUseVpn, change != 'no access');
      if (change == 'removed') {
        expect(h.c.currentDevice, isNull);
      } else {
        expect(h.c.currentDevice?.deviceId, _device);
      }
      h.tunnel.permission.complete(true);
      await pending;
      expect(
        h.tunnel.starts,
        change == 'same' ? [_device] : <String>[],
        reason: 'Only use the old prepared profile if still applicable.',
      );
    });
  }

  for (final failure in ['none', 'identity', 'migration', 'binding']) {
    test('audit9 devices accepted DELETE local failure $failure', () async {
      final h = await _setup();
      final selected = h.c.currentDevice!;
      h.api.onRevoke = (_, _) async => h.api.deviceRegistered = () => false;
      h.tunnel.failClear = failure == 'identity';
      h.store.failMigrationOnce = failure == 'migration';
      h.store.failBindingOnce = failure == 'binding';
      final migrationsBefore = h.store.migrationAttempts;
      final first = await h.c.revokeDevice(selected);
      expect(h.api.revokedDevices, [('token-b', _device)]);
      expect(h.api.deviceRegistered(), isFalse);
      expect(h.c.deviceList.devices, isEmpty);
      if (failure == 'none') {
        expect(first, isTrue);
        expect(h.c.currentDeviceId, isNull);
        expect(h.store.deviceIds[_account], isNull);
        return;
      }
      expect(first, isFalse);
      expect(h.c.notice?.arguments['code'], 'device_revoked');
      expect(h.c.notice?.messageKey, 'session.retryCleanup');
      expect(h.c.deviceCleanupPending, isTrue);
      expect(h.c.currentDeviceId, _device);
      expect(h.store.deviceIds[_account], _device);
      h.tunnel.failClear = false;
      await h.c.retryDeviceCleanup();
      expect(h.c.deviceCleanupPending, isFalse);
      expect(h.api.revokedDevices, hasLength(1));
      expect(h.tunnel.clearAttempts, hasLength(failure == 'identity' ? 2 : 1));
      expect(
        h.store.migrationAttempts - migrationsBefore,
        failure == 'migration' ? 2 : 1,
      );
      expect(h.store.deviceIds[_account], isNull);
      expect(h.c.currentDeviceId, isNull);
    });
  }
}
