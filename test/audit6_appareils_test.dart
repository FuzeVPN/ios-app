// The devices of an account and its page: what the list says once a device is
// gone, what a removal and a refresh answer, and what a guest is told.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/platform_features.dart';
import 'package:fuzevpn_ios/features/auth/guest_claim_page.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

const _networkCut = ApiNetworkException();
const _notFound = ApiException(statusCode: 404, errorCode: 'not_found');
const _limit = ApiException(statusCode: 409, errorCode: 'device_limit');

VpnDevice _device(
  String id, {
  String name = 'FuzeVPN — iPhone',
  Location? location = frankfurt,
}) => VpnDevice(
  deviceId: id,
  name: name,
  location: location,
  createdAt: DateTime.utc(2026, 12, 20, 12),
  profiles: const [
    VpnProfile(protocol: VpnProtocol.wireGuard, status: 'active'),
  ],
);

/// The guest's account once it is created.
const _claimed = UserProfile(
  userId: 'guest-a',
  email: 'new@example.test',
  emailVerified: true,
  canUseVpn: true,
);

Future<DeviceList> Function(String) _listing(List<VpnDevice> devices) =>
    (_) async => DeviceList(limit: 5, devices: devices);

final _failure = find.byKey(const ValueKey('remove-device-failure'));
final _refreshFailure = find.byKey(const ValueKey('refresh-devices-failure'));
final _refresh = find.byKey(const ValueKey('refresh-devices'));
final _createAccount = find.byKey(
  const ValueKey('connection-error-create-account'),
);

/// The account page, with its list of devices open.
Future<void> _openDevices(WidgetTester tester, InterfaceHarness h) async {
  await h.showHome(tester);
  await _showDevices(tester);
}

Future<void> _showDevices(WidgetTester tester) async {
  await tester.tap(find.text(french.nav_account));
  await tester.pumpAndSettle();
  final manage = find.text(french.devices_manage);
  await scrollToSee(tester, manage);
  await tester.tap(manage);
  await tester.pumpAndSettle();
}

Finder _removeButton([int row = 0]) => find.descendant(
  of: find.byType(DeviceRow).at(row),
  matching: find.byType(TextButton),
);

Future<void> _askRemoval(WidgetTester tester, [int row = 0]) async {
  await scrollToSee(tester, _removeButton(row));
  await tester.tap(_removeButton(row));
  await tester.pumpAndSettle();
}

Future<void> _confirmRemoval(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, french.action_remove));
  await tester.pumpAndSettle();
}

/// Stops the VPN, whose measures run on a timer.
Future<void> _stop(WidgetTester tester, InterfaceHarness h) async {
  await h.controller.disconnect();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  group('a device removed from elsewhere', () {
    testWidgets('is told once, and a connection registers it again', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = _listing([_device('device-a')]);
      h.controller.currentDeviceId = 'device-a';
      await h.controller.refreshDevices();
      expect(h.controller.notice, isNull);
      await h.showHome(tester);

      h.api.onDevices = _listing([]);
      await h.controller.refreshDevices();
      await tester.pumpAndSettle();
      expect(find.text(french.devices_removed), findsOneWidget);
      // It is no success: nobody asked for it on this phone.
      expect(find.byIcon(Icons.check_circle_outline), findsNothing);

      h.controller.clearNotice();
      await h.controller.refreshDevices();
      expect(h.controller.notice, isNull);

      await h.controller.connect();
      await tester.pumpAndSettle();
      expect(h.api.registered, hasLength(1));
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
      await _stop(tester, h);
    }, variant: iosOnly);

    test('is told of a VPN that runs, which is not stopped', () async {
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.controller.currentDeviceId = 'device-a';
      h.tunnel.emit(connectedAt(frankfurt));
      await pumpEventQueue();
      await h.controller.refreshDevices();
      expect(h.controller.notice?.messageKey, 'devices.removedVpnOn');
      expect(h.controller.isConnected, isTrue);
      expect(h.tunnel.disconnectCalls, 0);
    });

    test('waits for the notice already shown', () async {
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onRegister = (_, _) async => throw _notFound;
      await h.controller.connect();
      final shown = h.controller.notice!.messageKey;
      h.controller.currentDeviceId = 'device-a';
      await h.controller.refreshDevices();
      expect(h.controller.notice?.messageKey, shown);
      h.controller.clearNotice();
      await h.controller.refreshDevices();
      expect(h.controller.notice?.messageKey, 'devices.removed');
    });

    test('says nothing when the list could not be read', () async {
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.controller.currentDeviceId = 'device-a';
      h.api.onDevices = (_) async => throw _networkCut;
      await h.controller.refreshDevices();
      expect(h.controller.notice?.titleKey, 'notice.api.title');
    });
  });

  group('a removal the API accepted', () {
    testWidgets('leaves the list even when it cannot be read again', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = _listing([_device('device-b'), _device('device-c')]);
      await h.controller.refreshDevices();
      await _openDevices(tester, h);
      expect(find.text(french.devices_outdated), findsNothing);

      h.api.onRevoke = (_, _) async =>
          h.api.onDevices = (_) async => throw _networkCut;
      await _askRemoval(tester);
      await _confirmRemoval(tester);
      expect(h.controller.notice?.arguments['code'], 'device_revoked');
      expect(h.controller.deviceList.devices.single.deviceId, 'device-c');
      expect(find.byType(DeviceRow), findsOneWidget);
      expect(find.text(french.devices_outdated), findsOneWidget);

      h.api.onDevices = _listing([_device('device-c')]);
      await h.controller.refreshDevices();
      await tester.pumpAndSettle();
      expect(find.byType(DeviceRow), findsOneWidget);
      expect(find.text(french.devices_outdated), findsNothing);
    }, variant: iosOnly);

    test('leaves it for this device as well', () async {
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = _listing([_device('device-a'), _device('device-b')]);
      h.controller.currentDeviceId = 'device-a';
      await h.controller.refreshDevices();
      h.api.onRevoke = (_, _) async =>
          h.api.onDevices = (_) async => throw _networkCut;
      expect(
        await h.controller.revokeDevice(h.controller.currentDevice!),
        isTrue,
      );
      expect(h.controller.currentDeviceId, isNull);
      expect(h.controller.deviceList.devices.single.deviceId, 'device-b');
      expect(h.controller.deviceListMayBeOutdated, isTrue);
      expect(h.controller.notice?.arguments['code'], 'device_revoked');
    });

    test('an unsent removal keeps the device and its count', () async {
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = _listing([_device('device-b')]);
      await h.controller.refreshDevices();
      h.api.onRevoke = (_, _) async =>
          throw const ApiNetworkException(definitelyNotSent: true);
      expect(
        await h.controller.revokeDevice(h.controller.deviceList.devices.single),
        isFalse,
      );
      expect(h.controller.deviceList.devices, hasLength(1));
      expect(h.controller.deviceListMayBeOutdated, isFalse);
      expect(h.controller.knownDeviceUsage, 1);
    });
  });

  for (final phone in phones) {
    testWidgets('$phone: a list that cannot be read says so where it was '
        'asked for', (tester) async {
      usePhone(tester, phone);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = _listing([_device('device-b')]);
      await h.controller.refreshDevices();
      await _openDevices(tester, h);
      await scrollToSee(tester, _refresh);
      h.api.onDevices = (_) async => throw _networkCut;
      await tester.tap(_refresh);
      await tester.pumpAndSettle();
      final message = find.descendant(
        of: _refreshFailure,
        matching: find.text(french.notice_api_message('network_unavailable')),
      );
      expect(fullySeen(tester, message), isTrue);

      // Again without a network, then with one.
      final int reads = h.api.deviceTokens.length;
      await tester.tap(find.widgetWithText(FilledButton, french.action_retry));
      await tester.pumpAndSettle();
      expect(h.api.deviceTokens, hasLength(reads + 1));
      expect(_refreshFailure, findsOneWidget);
      h.api.onDevices = _listing([_device('device-b')]);
      await tester.tap(find.widgetWithText(FilledButton, french.action_retry));
      await tester.pumpAndSettle();
      expect(_refreshFailure, findsNothing);
      expect(h.controller.notice, isNull);
      expect(tester.takeException(), isNull);
    }, variant: iosOnly);
  }

  testWidgets('a list that tells a removal is no failure', (tester) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    h.api.onDevices = _listing([_device('device-a')]);
    h.controller.currentDeviceId = 'device-a';
    await h.controller.refreshDevices();
    await _openDevices(tester, h);
    await scrollToSee(tester, _refresh);
    h.api.onDevices = _listing([]);
    await tester.tap(_refresh);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(h.controller.notice?.messageKey, 'devices.removed');
  }, variant: iosOnly);

  for (final elsewhere in ['tab', 'page']) {
    testWidgets('a list that fails once another $elsewhere is open stays '
        'quiet there', (tester) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = _listing([_device('device-b')]);
      await h.controller.refreshDevices();
      await _openDevices(tester, h);
      await scrollToSee(tester, _refresh);
      final answer = Completer<DeviceList>();
      h.api.onDevices = (_) => answer.future;
      await tester.tap(_refresh);
      await tester.pump(const Duration(milliseconds: 100));
      if (elsewhere == 'tab') {
        await tester.tap(find.text(french.nav_connection));
      } else {
        unawaited(
          Navigator.of(
            tester.element(find.byType(HomeShell)),
          ).push(MaterialPageRoute<void>(builder: (_) => const Scaffold())),
        );
      }
      await tester.pump(const Duration(milliseconds: 600));
      answer.completeError(_networkCut);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(h.controller.notice?.titleKey, 'notice.api.title');
      expect(h.controller.deviceListMayBeOutdated, isTrue);
    }, variant: iosOnly);
  }

  testWidgets('a session ended while the list was read opens no box', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    h.api.onDevices = _listing([_device('device-b')]);
    await h.controller.refreshDevices();
    await _openDevices(tester, h);
    await scrollToSee(tester, _refresh);
    final answer = Completer<DeviceList>();
    h.api.onDevices = (_) => answer.future;
    await tester.tap(_refresh);
    await tester.pump(const Duration(milliseconds: 100));
    await h.controller.signOut();
    answer.completeError(_networkCut);
    await tester.pumpAndSettle();
    expect(_refreshFailure, findsNothing);
  }, variant: iosOnly);

  group('a removal confirmed while a connection runs', () {
    Future<(InterfaceHarness, Completer<DeviceConfiguration>)> connecting(
      WidgetTester tester,
    ) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = _listing([_device('device-b')]);
      await h.controller.refreshDevices();
      await _openDevices(tester, h);
      await _askRemoval(tester);
      final gate = Completer<DeviceConfiguration>();
      h.api.onRegister = (_, _) => gate.future;
      unawaited(h.controller.connect());
      await tester.pump(const Duration(milliseconds: 300));
      expect(h.controller.isConnecting, isTrue);
      await tester.tap(find.widgetWithText(FilledButton, french.action_remove));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      return (h, gate);
    }

    testWidgets('says why nothing was sent, then removes the device', (
      tester,
    ) async {
      final (h, gate) = await connecting(tester);
      expect(h.api.revokedDevices, isEmpty);
      expect(
        fullySeen(
          tester,
          find.descendant(
            of: _failure,
            matching: find.text(french.status_connecting),
          ),
        ),
        isTrue,
      );
      // The home page keeps no trace of it.
      expect(h.controller.notice, isNull);

      gate.complete(deviceConfiguration);
      await tester.pumpAndSettle();
      expect(h.controller.isConnected, isTrue);
      h.api.onDevices = _listing([_device('device-a')]);
      await tester.tap(find.widgetWithText(FilledButton, french.action_retry));
      await tester.pumpAndSettle();
      expect(h.api.revokedDevices.map((sent) => sent.$2), ['device-b']);
      expect(_failure, findsNothing);
      await _stop(tester, h);
    }, variant: iosOnly);

    testWidgets('sends nothing once closed', (tester) async {
      final (h, gate) = await connecting(tester);
      await tester.tap(
        find.descendant(of: _failure, matching: find.text(french.action_close)),
      );
      gate.complete(deviceConfiguration);
      await tester.pumpAndSettle();
      expect(_failure, findsNothing);
      expect(h.api.revokedDevices, isEmpty);
      await _stop(tester, h);
    }, variant: iosOnly);
  });

  group('devices that share a name', () {
    testWidgets('are told apart in the list and before a removal', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = _listing([
        _device('device-b'),
        _device('device-c', location: paris),
        _device('device-d', location: null),
      ]);
      await h.controller.refreshDevices();
      await _openDevices(tester, h);
      expect(
        find.text('Frankfurt, Allemagne', skipOffstage: false),
        findsOneWidget,
      );
      await scrollToSee(tester, find.text('Paris, France'));
      await _askRemoval(tester, 1);
      final box = find.byType(AlertDialog);
      expect(
        find.descendant(of: box, matching: find.text('Paris, France')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: box,
          matching: find.text(french.devices_added('20/12/2026')),
        ),
        findsOneWidget,
      );
    }, variant: iosOnly);

    testWidgets('an iPhone and an iPad register their own', (tester) async {
      const channel = MethodChannel('com.fuzevpn/device');
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        PlatformFeatures.isIpad = null;
      });
      Object? ipad;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'television': false, 'amazon': false, 'ipad': ?ipad},
      );
      ipad = false;
      await DeviceProfile.load();
      expect(PlatformFeatures.deviceName, 'FuzeVPN — iPhone');
      ipad = true;
      await DeviceProfile.load();
      expect(PlatformFeatures.deviceName, 'FuzeVPN — iPad');
      // An answer without the model keeps the name of the system.
      ipad = null;
      await DeviceProfile.load();
      expect(PlatformFeatures.deviceName, 'FuzeVPN — iOS');
    }, variant: iosOnly);

    test('native code tells one from the other', () {
      final bridge = File(
        'ios/Runner/Platform/DeviceBridge.swift',
      ).readAsStringSync();
      expect(
        bridge,
        contains('"ipad": UIDevice.current.userInterfaceIdiom == .pad'),
      );
    });
  });

  group('a guest', () {
    Future<InterfaceHarness> registered(
      WidgetTester tester,
      Phone phone,
    ) async {
      usePhone(tester, phone);
      final h = await InterfaceHarness.guest();
      addTearDown(h.close);
      h.api.onDevices = _listing([_device('device-a')]);
      h.controller.currentDeviceId = 'device-a';
      await h.controller.refreshDevices();
      return h;
    }

    for (final phone in phones) {
      testWidgets('$phone: is warned before removing its only device', (
        tester,
      ) async {
        final h = await registered(tester, phone);
        await _openDevices(tester, h);
        await _askRemoval(tester);
        // On the smallest phone the box scrolls, its buttons stay in place.
        await scrollToSee(tester, find.text(french.guest_removeDeviceWarning));
        final create = find.byKey(
          const ValueKey('remove-device-create-account'),
        );
        expect(fullySeen(tester, create), isTrue);
        await tester.tap(create);
        await tester.pumpAndSettle();
        expect(find.byType(GuestClaimPage), findsOneWidget);
        expect(h.api.revokedDevices, isEmpty);
        expect(tester.takeException(), isNull);
      }, variant: iosOnly);

      testWidgets('$phone: whose device was removed is led to an account', (
        tester,
      ) async {
        final h = await registered(tester, phone);
        await h.controller.revokeDevice(h.controller.currentDevice!);
        h.api.onDevices = _listing([]);
        h.api.onRegister = (_, _) async => throw _notFound;
        await h.showHome(tester);
        await h.controller.connect();
        await tester.pumpAndSettle();
        expect(find.text(french.guest_deviceRemoved), findsOneWidget);
        await scrollToSee(tester, _createAccount);
        await tester.tap(_createAccount);
        await tester.pumpAndSettle();
        expect(find.byType(GuestClaimPage), findsOneWidget);

        // Once the account exists, the refusal no longer holds.
        h.api.guestAccount = _claimed;
        await h.controller.refreshGuestAccount();
        await tester.pumpAndSettle();
        expect(h.controller.notice?.messageKey, 'guest.claimSuccess');
        expect(h.controller.guestDeviceRefusal, isNull);
        expect(h.api.registered, hasLength(1));
        h.api.onRegister = null;
        await h.controller.connect();
        await tester.pumpAndSettle();
        expect(h.controller.isConnected, isTrue);
        await _stop(tester, h);
      }, variant: iosOnly);

      testWidgets('$phone: at the limit is led to an account', (tester) async {
        usePhone(tester, phone);
        final h = await InterfaceHarness.guest();
        addTearDown(h.close);
        h.api.onDevices = _listing([]);
        h.api.onRegister = (_, _) async => throw _limit;
        await h.showHome(tester);
        await h.controller.connect();
        await tester.pumpAndSettle();
        expect(find.text(french.guest_deviceLimit('5')), findsOneWidget);
        await scrollToSee(tester, _createAccount);
        await tester.tap(_createAccount);
        await tester.pumpAndSettle();
        expect(find.byType(GuestClaimPage), findsOneWidget);

        // The account sees the devices that held every place.
        h.api
          ..guestAccount = _claimed
          ..onDevices = _listing([_device('device-b'), _device('device-c')]);
        await h.controller.refreshGuestAccount();
        await tester.pumpAndSettle();
        expect(h.controller.notice?.messageKey, 'guest.claimSuccess');
        expect(h.controller.deviceList.devices, hasLength(2));
      }, variant: iosOnly);
    }

    test('whose account is only read again keeps its list', () async {
      final h = await InterfaceHarness.guest();
      addTearDown(h.close);
      final int reads = h.api.deviceTokens.length;
      await h.controller.refreshGuestAccount();
      await pumpEventQueue();
      expect(h.api.deviceTokens, hasLength(reads));
      h.api.guestAccount = _claimed;
      await h.controller.refreshGuestAccount();
      await pumpEventQueue();
      expect(h.api.deviceTokens, hasLength(reads + 1));
      await h.controller.refreshGuestAccount();
      await pumpEventQueue();
      expect(h.api.deviceTokens, hasLength(reads + 1));
    });

    testWidgets('reads no count of devices, nor a promise it cannot keep', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.guest();
      addTearDown(h.close);
      h.api.onDevices = _listing([]);
      await h.controller.refreshDevices();
      await _openDevices(tester, h);
      expect(find.textContaining(RegExp(r'\d / \d')), findsNothing);
      final promise = find.text(french.devices_firstConnection);
      expect(promise, findsOneWidget);
      h.api.onRegister = (_, _) async => throw _limit;
      await h.controller.connect();
      await tester.pumpAndSettle();
      final card = find.byType(EmptyDevicesCard);
      await scrollToSee(
        tester,
        find.descendant(
          of: card,
          matching: find.text(french.guest_deviceLimit('5')),
        ),
      );
      expect(promise, findsNothing);
    }, variant: iosOnly);

    test('whose device was removed elsewhere is told the way out', () async {
      final h = await InterfaceHarness.guest();
      addTearDown(h.close);
      h.controller.currentDeviceId = 'device-a';
      h.api.onDevices = _listing([]);
      await h.controller.refreshDevices();
      expect(h.controller.notice?.messageKey, 'guest.deviceRemoved');
      expect(h.controller.guestDeviceRefusal, 'guest.deviceRemoved');
    });
  });

  testWidgets('an account verifies a conflicting limit and keeps removal', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    h.api.onDevices = _listing([_device('device-b')]);
    await h.controller.refreshDevices();
    h.api.onRegister = (_, _) async => throw _limit;
    await h.controller.connect();
    expect(h.controller.notice?.messageKey, 'notice.api.message');
    await h.showHome(tester);
    expect(_createAccount, findsNothing);
    await _showDevices(tester);
    // The full-account list had free slots, but registration just proved
    // that stale. Only a fresh inventory can establish the count again.
    expect(find.text(french.devices_used('1', '5')), findsNothing);
    expect(find.text(french.devices_outdated), findsOneWidget);
    await h.controller.refreshDevices();
    await tester.pumpAndSettle();
    expect(find.text(french.devices_used('1', '5')), findsOneWidget);
    expect(find.text(french.devices_outdated), findsNothing);
    await _askRemoval(tester);
    expect(find.text(french.guest_removeDeviceWarning), findsNothing);
    expect(
      find.byKey(const ValueKey('remove-device-create-account')),
      findsNothing,
    );
  }, variant: iosOnly);

  group('the support address', () {
    Future<List<String>> openSupport(
      WidgetTester tester, {
      required bool mail,
      bool guest = false,
    }) async {
      usePhone(tester, phoneSe1);
      final h = guest
          ? await InterfaceHarness.guest()
          : await InterfaceHarness.account();
      addTearDown(h.close);
      final opened = <String>[];
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(launcher, (call) async {
        if (call.method != 'launch') return null;
        opened.add((call.arguments as Map)['url'] as String);
        return mail;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
      await h.showHome(tester);
      await tester.tap(find.text(french.nav_account));
      await tester.pumpAndSettle();
      final row = find.text(french.settings_contactSupport);
      await scrollToSee(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      return opened;
    }

    for (final guest in [false, true]) {
      testWidgets('opens the mail app (guest=$guest)', (tester) async {
        expect(await openSupport(tester, mail: true, guest: guest), [
          'mailto:contact@fuzevpn.com',
        ]);
        expect(find.byType(AlertDialog), findsNothing);
      }, variant: iosOnly);
    }

    testWidgets('is there to copy without one', (tester) async {
      await openSupport(tester, mail: false);
      final box = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: box,
          matching: find.widgetWithText(SelectableText, 'contact@fuzevpn.com'),
        ),
        findsOneWidget,
      );
      // Nothing about a browser, nor a code that would open a page.
      expect(find.byKey(const ValueKey('external-link-qr')), findsNothing);
      expect(find.text(french.externalLink_failed), findsNothing);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.widgetWithText(FilledButton, french.action_copy));
      await tester.pumpAndSettle();
      expect(copied, 'contact@fuzevpn.com');
      expect(find.text(french.action_copied), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: iosOnly);
  });

  for (final phone in phones) {
    testWidgets('$phone: coming back to the account page keeps its place', (
      tester,
    ) async {
      usePhone(tester, phone);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      await h.showHome(tester);
      await tester.tap(find.text(french.nav_account));
      await tester.pumpAndSettle();
      final entry = find.byKey(const ValueKey('open-diagnostics'));
      await scrollToSee(tester, entry);
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).hitTestable().first)
          .position;
      final before = page.pixels;
      expect(before, greaterThan(0));
      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      for (var t = 0; t < 336; t += 16) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      // iOS may take that touch for a tap on the status bar as well.
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.statusBar.name,
        SystemChannels.statusBar.codec.encodeMethodCall(
          const MethodCall('handleScrollToTop'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(page.pixels, before);
    }, variant: iosOnly);
  }
}
