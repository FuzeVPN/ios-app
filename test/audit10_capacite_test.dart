import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

Future<void> _open(WidgetTester tester, InterfaceHarness h) async {
  await h.showHome(tester);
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

void main() {
  setUpAll(loadAppFonts);

  for (final guest in [false, true]) {
    testWidgets('audit10 capacite empty heading proof guest=$guest', (
      tester,
    ) async {
      usePhone(tester, phoneMax);
      final h = guest
          ? await InterfaceHarness.guest()
          : await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = (_) async => const DeviceList(limit: 5, devices: []);
      await h.controller.refreshDevices();
      if (guest) {
        h.api.onRegister = (_, _) async => throw const ApiException(
          statusCode: 409,
          errorCode: 'device_limit',
        );
        await h.controller.connect();
        expect(h.controller.guestDeviceRefusal, 'guest.deviceLimit');
      }
      await _open(tester, h);
      final card = find.byType(EmptyDevicesCard);
      final title = find.descendant(
        of: card,
        matching: find.text(french.devices_empty),
      );
      if (guest) {
        final full = find.descendant(
          of: card,
          matching: find.text(french.guest_deviceLimit('5')),
        );
        expect(full, findsOneWidget);
        await scrollToSee(tester, full);
        expect(
          fullySeen(tester, title) && fullySeen(tester, full),
          isFalse,
          reason: '${french.devices_empty} / ${french.guest_deviceLimit("5")}',
        );
      } else {
        expect(title, findsOneWidget);
        expect(find.text(french.devices_used('0', '5')), findsOneWidget);
      }
    }, variant: iosOnly);
  }

  for (final lost in ['none', 'before', 'after']) {
    testWidgets('audit10 capacite DELETE response loss=$lost', (tester) async {
      usePhone(tester, phoneMax);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      bool registered = true;
      h.api.onDevices = (_) async =>
          DeviceList(limit: 5, devices: [if (registered) registeredDevice]);
      await h.controller.refreshDevices();
      expect(h.controller.currentDeviceId, isNull);
      h.api.onRevoke = (_, _) async {
        if (lost == 'before') {
          throw const ApiNetworkException(definitelyNotSent: true);
        }
        registered = false;
        if (lost == 'after') throw const ApiNetworkException(stage: 'http');
      };
      await _open(tester, h);
      final remove = find.descendant(
        of: find.byType(DeviceRow),
        matching: find.byType(TextButton),
      );
      await scrollToSee(tester, remove);
      final readsBefore = h.api.deviceTokens.length;
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, french.action_remove));
      await tester.pumpAndSettle();
      if (find
          .byKey(const ValueKey('remove-device-failure'))
          .evaluate()
          .isNotEmpty) {
        await tester.tap(find.widgetWithText(TextButton, french.action_close));
        await tester.pumpAndSettle();
      }
      expect(h.api.revokedDevices, hasLength(1));
      expect(registered, lost == 'before');
      final count = find.text(french.devices_used('1', '5')).evaluate().length;
      final row = find.byType(DeviceRow).evaluate().length;
      final stale = find.text(french.devices_outdated).evaluate().length;
      final delta = h.api.deviceTokens.length - readsBefore;
      await h.controller.refreshDevices();
      await tester.pumpAndSettle();
      expect(h.controller.knownDeviceUsage, registered ? 1 : 0);
      if (lost == 'after') {
        expect(
          (count, row, stale),
          isNot((1, 1, 0)),
          reason:
              'Account after lost reply, $delta verification GETs. After manual refresh, ${h.controller.knownDeviceUsage}/5',
        );
      } else {
        expect((count, row, stale), registered ? (1, 1, 0) : (0, 0, 0));
      }
    }, variant: iosOnly);
  }
}
