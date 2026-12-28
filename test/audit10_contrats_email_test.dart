import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/features/auth/guest_claim_page.dart';
import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

// No real request. Simulate validEmail and claimGuest in the local service.
// A syntactically valid claim receives a fixture refusal to keep the form open.
class _GuestAddressApi extends InterfaceApi {
  int claims = 0;
  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) async {
    claims++;
    if (utf8.encode(email.trim().toLowerCase()).length > 254) {
      throw const ApiException(
        statusCode: 400,
        errorCode: 'invalid_guest_claim',
      );
    }
    throw const ApiException(statusCode: 409, errorCode: 'email_exists');
  }
}

void main() {
  setUpAll(loadAppFonts);
  for (final (kind, bytes, local) in [
    ('ascii', 254, 'a' * 64),
    ('ascii', 255, 'a' * 64),
    ('unicode', 254, 'é' * 32),
    ('unicode', 255, 'é' * 32),
  ]) {
    testWidgets('audit10 contrats guest address $kind $bytes bytes', (t) async {
      final inside = bytes <= 254;
      final address =
          '$local@${'b' * 60}.${'c' * 60}.${'d' * (bytes - 192)}.test';
      expect(utf8.encode(address).length, bytes);
      usePhone(t, phone15);
      final api = _GuestAddressApi();
      final tunnel = InterfaceTunnel();
      final store = SessionStore(tunnel, nativeModel: true)
        ..activeUser = 'guest-a'
        ..accountSessions['guest-a'] = session('token-a')
        ..credential = guestCredential
        ..autoResume = true;
      final c = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: SessionPreferences(),
        tunnel: tunnel,
        billingGateway: InterfaceShop(),
        billingApi: InterfaceBilling(),
      );
      addTearDown(() async {
        c.dispose();
        await tunnel.close();
      });
      await c.initialize();
      expect(c.canSubmitGuestClaim, isTrue);
      await t.pumpWidget(
        interfaceApp(c, home: () => GuestClaimPage(controller: c)),
      );
      await t.pumpAndSettle();
      await t.enterText(
        find.byKey(const ValueKey('guest-claim-email')),
        address,
      );
      await t.enterText(
        find.byKey(const ValueKey('guest-claim-password')),
        'test-password',
      );
      final button = find.byKey(const ValueKey('guest-claim-submit'));
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
      final validation = find.text(french.validation_email).evaluate().length;
      final generic = find.text(french.guest_claimError).evaluate().length;
      debugPrint(
        'audit10 $kind $bytes claims=${api.claims} notice=${c.guestMessageKey} validation=$validation generic=$generic',
      );
      expect((
        api.claims,
        c.guestMessageKey,
        validation,
        generic,
      ), inside ? (1, 'guest.emailExists', 0, 0) : (0, null, 1, 0));
      if (!inside) {
        // Flutter delays the first validation announcement by one second on
        // iOS. The correction must still be visible after that announcement.
        await t.pump(const Duration(seconds: 1));
        expect(
          find.text(french.validation_email).hitTestable(),
          findsOneWidget,
        );
        expect(find.text(french.guest_claimError), findsNothing);
        expect(api.claims, 0);
        expect(c.guestMessageKey, isNull);
      }
    }, variant: iosOnly);
  }
}
