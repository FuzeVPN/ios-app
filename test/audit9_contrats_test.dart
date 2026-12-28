import 'package:flutter/material.dart' show NavigationBar;
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

// This is the projection for a session created before the conversion on
// another device. Only the session which performed the conversion gets
// account permissions. The same guest-a user ID and VPN right remain.
Future<InterfaceHarness> claimedElsewhere() async {
  final h = await InterfaceHarness.guest();
  addTearDown(h.close);
  h.api.guestAccount = UserProfile.fromJson({
    'user_id': 'guest-a',
    'identity_kind': 'registered',
    'profile_redacted': true,
    'can_claim_account': false,
    'can_manage_account': false,
    'can_use_vpn': true,
  });
  await h.controller.refreshGuestAccount();
  expect(h.controller.profile?.isGuest, isFalse);
  expect(h.controller.profile?.profileRedacted, isTrue);
  expect(h.controller.canSubmitGuestClaim, isFalse);
  return h;
}

const noDevices = DeviceList(limit: 5, devices: []);
const removed = ApiException(statusCode: 404, errorCode: 'not_found');
const full = ApiException(statusCode: 409, errorCode: 'device_limit');

Future<void> showAccount(WidgetTester tester, InterfaceHarness h) async {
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

  testWidgets(
    'audit9 contrats restricted profile and device removed elsewhere',
    (tester) async {
      usePhone(tester, phone15);
      final h = await claimedElsewhere();
      h.controller.currentDeviceId = 'device-a';
      h.api.onDevices = (_) async => noDevices;
      await h.controller.refreshDevices();
      await h.showHome(tester);
      // A known removal requires signing in again. Do not retry enrollment
      // with an identity the service has already retired.
      expect(find.text(french.devices_removed), findsNothing);
      await h.controller.connect();
      await tester.pumpAndSettle();
      expect(h.controller.isConnected, isFalse);
      expect(h.api.registered, isEmpty);
      expect(h.controller.deviceSignInRequired, isTrue);
      expect(h.controller.notice?.messageKey, 'guest.profileUnavailable');
      expect(find.text(french.devices_removed), findsNothing);
    },
    variant: iosOnly,
  );

  for (final refusal in [removed, full]) {
    testWidgets(
      'audit9 contrats restricted profile must not promise an enrollment after ${refusal.code}',
      (tester) async {
        usePhone(tester, phone15);
        final h = await claimedElsewhere();
        if (refusal == removed) {
          h.controller.currentDeviceId = 'device-a';
          h.api.onDevices = (_) async =>
              const DeviceList(limit: 5, devices: [registeredDevice]);
          await h.controller.refreshDevices();
          h.api.onRevoke = (_, _) async {
            h.api.onDevices = (_) async => noDevices;
          };
          expect(await h.controller.revokeDevice(registeredDevice), isTrue);
        } else {
          h.api.onDevices = (_) async => noDevices;
        }
        h.api.onRegister = (_, _) async => throw refusal;
        await h.controller.connect();
        expect(h.controller.isConnected, isFalse);
        await showAccount(tester, h);
        expect(
          find.text(french.devices_firstConnection),
          findsNothing,
          reason: 'Sign in to manage devices before trying again',
        );
      },
      variant: iosOnly,
    );
  }

  testWidgets('audit9 contrats control guest gets a claim path after removal', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.guest();
    addTearDown(h.close);
    h.controller.currentDeviceId = 'device-a';
    h.api.onDevices = (_) async => noDevices;
    await h.controller.refreshDevices();
    await h.showHome(tester);
    expect(find.text(french.guest_deviceRemoved), findsOneWidget);
    expect(h.controller.canSubmitGuestClaim, isTrue);
  }, variant: iosOnly);

  testWidgets('audit9 contrats control full personal profile may re-enroll', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    h.controller.currentDeviceId = 'device-a';
    h.api.onDevices = (_) async => noDevices;
    await h.controller.refreshDevices();
    await h.showHome(tester);
    expect(find.text(french.devices_removed), findsOneWidget);
    await h.controller.connect();
    await tester.pumpAndSettle();
    expect(h.controller.isConnected, isTrue);
    await h.controller.disconnect();
    await tester.pumpAndSettle();
  }, variant: iosOnly);
}
