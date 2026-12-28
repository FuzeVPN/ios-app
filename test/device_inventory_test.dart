import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

const _empty = DeviceList(limit: 5, devices: []);
const _one = DeviceList(limit: 5, devices: [registeredDevice]);
const _writeFailed = NativeVpnException('secure_storage_write_failed');

class _BindingStore extends SessionStore {
  _BindingStore(super.tunnel) : super(nativeModel: true);

  bool loseWriteReply = true;
  bool loseClearReply = false;
  bool failClear = false;
  int clearsAttempted = 0;

  @override
  Future<void> writeCurrentDeviceId({
    required String userId,
    required String deviceId,
  }) async {
    await super.writeCurrentDeviceId(userId: userId, deviceId: deviceId);
    if (loseWriteReply) throw _writeFailed;
  }

  @override
  Future<void> clearCurrentDeviceId({required String userId}) async {
    clearsAttempted++;
    if (failClear) throw _writeFailed;
    await super.clearCurrentDeviceId(userId: userId);
    if (loseClearReply) throw _writeFailed;
  }
}

class _BindingTunnel extends SessionTunnel {
  late _BindingStore store;
  final expectedBindings = <String?>[];

  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) async {
    expectedBindings.add(expectedDeviceId);
    if (expectedDeviceId != store.deviceIds[accountId]) {
      throw const NativeVpnException('session_operation_cancelled');
    }
  }
}

void main() {
  setUpAll(loadAppFonts);

  for (final failure in ['read', 'replacement', 'clear', 'clear response']) {
    test('device inventory lost binding reply then $failure', () async {
      final tunnel = _BindingTunnel();
      final store = _BindingStore(tunnel)
        ..activeUser = accountB.userId
        ..accountSessions[accountB.userId] = session('token-b');
      tunnel.store = store;
      var registered = false;
      final api = SessionApi();
      api.onDevices = (_) async => registered ? _one : _empty;
      api.onRegister = (_, _) async {
        registered = true;
        return deviceConfiguration;
      };
      api.onRevoke = (_, _) async => registered = false;
      final controller = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: SessionPreferences(),
        tunnel: tunnel,
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });
      await controller.initialize();
      await controller.refreshDevices();
      await controller.connect();
      expect(tunnel.connections, isEmpty);
      expect(controller.knownDeviceUsage, 1);
      expect(controller.currentDevice?.deviceId, registeredDevice.deviceId);
      expect(store.deviceIds[accountB.userId], registeredDevice.deviceId);
      store.loseWriteReply = false;
      if (failure == 'read') store.deviceReadFailure = _writeFailed;
      if (failure == 'replacement') store.deviceIds[accountB.userId] = 'new';
      store.failClear = failure == 'clear';
      store.loseClearReply = failure == 'clear response';
      expect(await controller.revokeDevice(registeredDevice), isFalse);
      expect(controller.deviceCleanupPending, isTrue);
      expect(controller.notice?.messageKey, 'session.retryCleanup');
      expect(registered, isFalse);
      expect(controller.knownDeviceUsage, 0);
      if (failure == 'read' || failure == 'replacement') {
        expect(tunnel.expectedBindings, isEmpty);
        expect(store.clearsAttempted, 0);
      }
      if (failure == 'clear' || failure == 'replacement') {
        // A replacement may also arrive between two cleanup attempts.
        store.failClear = false;
        store.deviceIds[accountB.userId] = 'new';
        await controller.retryDeviceCleanup();
        expect(controller.deviceCleanupPending, isTrue);
        expect(store.deviceIds[accountB.userId], 'new');
        expect(store.clearsAttempted, failure == 'clear' ? 1 : 0);
        store.deviceIds[accountB.userId] = registeredDevice.deviceId;
      }
      await controller.retryDeviceCleanup();
      expect(tunnel.expectedBindings, [registeredDevice.deviceId]);
      expect(store.clearsAttempted, failure == 'clear' ? 2 : 1);
      expect(store.deviceIds[accountB.userId], isNull);
      expect(controller.currentDeviceId, isNull);
      expect(controller.deviceCleanupPending, isFalse);
      await controller.connect();
      await pumpEventQueue();
      expect(controller.isConnected, isTrue);
      expect(api.revokedDevices, [('token-b', registeredDevice.deviceId)]);
    });
  }

  for (final current in [false, true]) {
    for (final failure in const [
      ApiNetworkException(),
      ApiProtocolException(statusCode: 204),
      ApiException(statusCode: 404, errorCode: 'not_found'),
      ApiException(statusCode: 408, errorCode: 'timeout'),
      ApiException(statusCode: 504, errorCode: 'api_error'),
    ]) {
      test(
        'device inventory uncertain ${failure.code} current=$current',
        () async {
          final h = await InterfaceHarness.account();
          addTearDown(h.close);
          final c = h.controller;
          if (current) {
            h.store.deviceIds[accountB.userId] = registeredDevice.deviceId;
            c.currentDeviceId = registeredDevice.deviceId;
          }
          h.api.onDevices = (_) async => _one;
          await c.refreshDevices();
          final old = Completer<DeviceList>();
          h.api.onDevices = (_) => old.future;
          final pending = c.refreshDevices();
          await pumpEventQueue();
          h.api.onRevoke = (_, _) async => throw failure;
          expect(await c.revokeDevice(registeredDevice), isFalse);
          old.complete(_one);
          await pending;
          expect(c.deviceListMayBeOutdated, isTrue);
          expect(c.isLoadingDevices, isFalse);
          expect(c.knownDeviceLimit, isNull);
          expect(c.knownDeviceUsage, isNull);
          expect(c.deviceCleanupPending, isFalse);
          expect(c.deviceList.devices.single, registeredDevice);
          if (current) {
            expect(
              h.store.deviceIds[accountB.userId],
              registeredDevice.deviceId,
            );
          }
          h.api.onDevices = (_) async => throw const ApiNetworkException();
          await c.refreshDevices();
          expect(c.deviceListMayBeOutdated, isTrue);
          expect(c.knownDeviceUsage, isNull);
          h.api.onDevices = (_) async => _one;
          await c.refreshDevices();
          expect(c.knownDeviceUsage, 1);
          expect(h.api.revokedDevices, hasLength(1));
        },
      );
    }
  }

  test('device inventory guest conversion waits for full inventory', () async {
    final h = await InterfaceHarness.guest();
    addTearDown(h.close);
    h.api.onDevices = (_) async => _empty;
    await h.controller.refreshDevices();
    final list = Completer<DeviceList>();
    h.api.onDevices = (_) => list.future;
    h.api.guestAccount = const UserProfile(
      userId: 'guest-a',
      email: 'claimed@example.test',
      emailVerified: true,
    );
    expect(await h.controller.refreshGuestAccount(), isTrue);
    expect(h.controller.profile?.canManageAccount, isTrue);
    expect(h.controller.knownDeviceUsage, isNull);
    list.complete(_one);
    await pumpEventQueue();
    expect(h.controller.knownDeviceUsage, 1);
  });

  for (final phase in ['restricted', 'removed', 'first connection']) {
    testWidgets('device inventory partial view $phase', (tester) async {
      usePhone(tester, phoneSe);
      final h = await InterfaceHarness.guest();
      addTearDown(h.close);
      if (phase == 'restricted') {
        h.api.guestAccount = const UserProfile(
          userId: 'guest-a',
          profileRedacted: true,
          canManageAccount: false,
        );
        expect(await h.controller.refreshGuestAccount(), isTrue);
      }
      h.api.onDevices = (_) async => _empty;
      await h.controller.refreshDevices();
      if (phase == 'removed') {
        h.api.onRegister = (_, _) async =>
            throw const ApiException(statusCode: 404, errorCode: 'not_found');
        await h.controller.connect();
      }
      await h.showHome(tester);
      await tester.tap(find.text(french.nav_account));
      await tester.pumpAndSettle();
      final manage = find.text(french.devices_manage);
      await scrollToSee(tester, manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      final card = find.byType(EmptyDevicesCard);
      expect(find.text(french.devices_empty), findsNothing);
      expect(find.text(french.devices_thisDevice), findsOneWidget);
      final advice = switch (phase) {
        'restricted' => french.guest_profileUnavailable,
        'removed' => french.guest_deviceRemoved,
        _ => french.devices_firstConnection,
      };
      final message = find.descendant(of: card, matching: find.text(advice));
      await scrollToSee(tester, message);
      if (phase == 'first connection') {
        await h.controller.connect();
        await tester.pumpAndSettle();
        expect(h.controller.isConnected, isTrue);
        expect(card, findsNothing);
        expect(find.byType(DeviceRow), findsOneWidget);
        expect(h.controller.knownDeviceUsage, isNull);
        await h.controller.disconnect();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    }, variant: iosOnly);
  }
}
