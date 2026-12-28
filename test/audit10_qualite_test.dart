import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'audit9_contrats_test.dart' show claimedElsewhere, noDevices;
import 'session/support/session_harness.dart' show accountB, registeredDevice;
import 'support/interface_harness.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final account in [false, true]) {
    testWidgets('local device cleanup from account=$account', (tester) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      final c = h.controller;
      final device = registeredDevice.deviceId;
      final owner = accountB.userId;
      h.store.deviceIds[owner] = device;
      c.currentDeviceId = device;
      h.api.deviceRegistered = () => true;
      h.api.onRevoke = (_, _) async => h.api.deviceRegistered = () => false;
      await c.refreshDevices();
      expect(c.currentDevice?.deviceId, device);

      // A confirmed removal, followed by a single transient read failure.
      h.store.deviceReadFailure = const NativeVpnException(
        'secure_storage_unavailable',
      );
      expect(await c.revokeDevice(registeredDevice), isFalse);
      expect(h.api.revokedDevices, hasLength(1));
      expect(h.api.deviceRegistered(), isFalse);
      expect(c.deviceCleanupPending, isTrue);
      expect(c.notice?.messageKey, 'session.retryCleanup');
      expect(h.store.deviceIds[owner], device);
      expect(h.store.deviceReadFailure, isNull);
      await h.showHome(tester);

      if (account) {
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text(french.nav_account),
          ),
        );
        await tester.pumpAndSettle();
        final manage = find.text(french.devices_manage);
        await scrollToSee(tester, manage);
        await tester.tap(manage);
        await tester.pumpAndSettle();
      }
      final key = account
          ? 'retry-device-cleanup'
          : 'connection-error-device-cleanup';
      final retry = find.byKey(ValueKey(key));
      await scrollToSee(tester, retry);
      expect(retry.hitTestable(), findsOneWidget);
      expect(c.deviceCleanupPending, isTrue);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(h.api.revokedDevices, hasLength(1));
      expect(c.deviceCleanupPending, isFalse, reason: key);
      expect(h.store.deviceIds[owner], isNull);
      expect(c.currentDeviceId, isNull);
      expect(c.knownDeviceUsage, 0);
      expect(retry, findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: iosOnly);
  }
  for (final account in [false, true]) {
    testWidgets(
      'audit10 qualite restricted device sign-in reachable account=$account',
      (tester) async {
        usePhone(tester, phone15);
        final h = await claimedElsewhere();
        h.controller.currentDeviceId = 'device-a';
        h.api.onDevices = (_) async => noDevices;
        await h.controller.refreshDevices();
        await h.showHome(tester);
        final identity = h.controller.sessionIdentity;
        await h.controller.connect();
        await tester.pumpAndSettle();
        expect(h.controller.deviceSignInRequired, isTrue);
        expect(h.controller.notice?.messageKey, 'guest.profileUnavailable');
        if (account) {
          await tester.tap(
            find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text(french.nav_account),
            ),
          );
          await tester.pumpAndSettle();
        }
        final key = account
            ? 'redacted-sign-in'
            : 'connection-error-device-sign-in';
        final button = find.byKey(ValueKey(key));
        expect(button, findsOneWidget);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        expect(button.hitTestable(), findsOneWidget);
        await tester.tap(button);
        await tester.pumpAndSettle();
        final page = find.byType(AuthenticationPage);
        expect(page, findsOneWidget);
        expect(tester.widget<AuthenticationPage>(page).loginOnly, isTrue);
        expect(h.api.registered, isEmpty);
        expect(h.controller.isConnected, isFalse);
        // A network change and a back gesture must leave the account intact.
        h.api.onDevices = (_) async => throw const ApiNetworkException();
        await h.controller.refreshDevices();
        await tester.pumpAndSettle();
        expect(h.controller.deviceListMayBeOutdated, isTrue);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(page, findsNothing);
        expect(h.controller.sessionIdentity, same(identity));
        expect(h.controller.deviceSignInRequired, isTrue);
        expect(h.api.registered, isEmpty);
        expect(h.controller.isConnected, isFalse);
        expect(tester.takeException(), isNull);
      },
      variant: iosOnly,
    );
  }
}
