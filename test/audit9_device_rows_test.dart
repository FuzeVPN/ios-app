import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

VpnDevice _iphone(String id, int hour, Location node) => VpnDevice(
  deviceId: id,
  name: 'FuzeVPN — iPhone',
  location: node,
  createdAt: DateTime(2026, 12, 12, hour),
  profiles: const [
    VpnProfile(protocol: VpnProtocol.wireGuard, status: 'active'),
  ],
);

void main() {
  setUpAll(loadAppFonts);
  for (final secondCity in [paris, frankfurt]) {
    testWidgets('audit9 devices same day same name second ${secondCity.city}', (
      tester,
    ) async {
      usePhone(tester, phoneMax);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = (_) async => DeviceList(
        limit: 5,
        devices: [
          _iphone('device-b', 9, frankfurt),
          _iphone('device-c', 16, secondCity),
        ],
      );
      await h.controller.refreshDevices();
      expect(h.controller.currentDeviceId, isNull);
      await h.showHome(tester);
      await tester.tap(find.text(french.nav_account));
      await tester.pumpAndSettle();
      final manage = find.text(french.devices_manage);
      await scrollToSee(tester, manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      String labels(Finder where) => tester
          .widgetList<Text>(
            find.descendant(of: where, matching: find.byType(Text)),
          )
          .map((t) => t.data ?? t.textSpan?.toPlainText())
          .join(' | ');
      final rows = <String>[];
      final dialogs = <String>[];
      for (final index in [0, 1]) {
        final row = find.byType(DeviceRow).at(index);
        final remove = find.descendant(
          of: row,
          matching: find.byType(TextButton),
        );
        await scrollToSee(tester, remove);
        rows.add(labels(row));
        await tester.tap(remove);
        await tester.pumpAndSettle();
        final box = find.byType(AlertDialog);
        expect(box, findsOneWidget);
        dialogs.add(labels(box));
        await tester.tap(find.widgetWithText(TextButton, french.action_cancel));
        await tester.pumpAndSettle();
      }
      expect(h.api.revokedDevices, isEmpty);
      expect(
        (rows.toSet().length, dialogs.toSet().length),
        (2, 2),
        reason: 'rows=$rows dialogs=$dialogs',
      );
    }, variant: iosOnly);
  }
  for (final mode in ['available', 'missing', 'restricted']) {
    testWidgets('audit9 devices real quota when list $mode', (tester) async {
      usePhone(tester, phoneMax);
      final h = mode == 'restricted'
          ? await InterfaceHarness.guest()
          : await InterfaceHarness.signedOut();
      addTearDown(h.close);
      h.api.onDevices = (_) async {
        if (mode == 'missing') throw const ApiNetworkException();
        return const DeviceList(limit: 5, devices: [registeredDevice]);
      };
      if (mode == 'restricted') {
        // Conversion initiated on another phone. This session only receives
        // its own device, independently of other occupied slots.
        h.api.guestAccount = const UserProfile(
          userId: 'guest-a',
          identityKind: 'registered',
          profileRedacted: true,
          canManageAccount: false,
          canClaimAccount: false,
          canUseVpn: true,
        );
        expect(await h.controller.refreshGuestAccount(), isTrue);
        await h.controller.refreshDevices();
        expect(h.controller.profile?.canManageAccount, false);
        expect(h.controller.profile?.isGuest, false);
      } else {
        h.store.deviceIds['registered-b'] = 'device-a';
        expect(
          await h.controller.signIn(
            email: 'b@example.test',
            password: 'fixture',
          ),
          isTrue,
        );
        expect(h.controller.currentDeviceId, 'device-a');
      }
      await h.showHome(tester);
      await tester.tap(find.text(french.nav_account));
      await tester.pumpAndSettle();
      final manage = find.text(french.devices_manage);
      await scrollToSee(tester, manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      if (mode == 'missing') {
        expect(h.controller.deviceListMayBeOutdated, isTrue);
        expect(
          (
            find.text(french.devices_used('0', '2')).evaluate().length,
            find.text(french.devices_empty).evaluate().length,
            find.text(french.devices_firstConnection).evaluate().length,
          ),
          (0, 0, 0),
          reason: 'Existing local binding, first device list failed.',
        );
      } else {
        expect(
          find.text(french.devices_used('1', '5')),
          mode == 'available' ? findsOneWidget : findsNothing,
          reason: 'Only a complete list permits counting account slots.',
        );
        if (mode == 'restricted') {
          expect(find.text(french.devices_used('—', '5')), findsOneWidget);
        }
      }
    }, variant: iosOnly);
  }
}
