import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/google_auth.dart';
import 'package:fuzevpn_ios/core/google_credentials.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/google_auth_page.dart';
import 'package:fuzevpn_ios/google_auth_controller.dart';

import 'support/interface_harness.dart';
import 'support/welcome_ui_fixture.dart';

final _issued = DateTime.utc(2026, 12, 27);
final _expiry = _issued.add(const Duration(minutes: 15));

class _Bridge extends Fake
    implements GooglePendingAuthStore, GoogleCredentialGateway {
  String? saved = jsonEncode({
    'version': 1,
    'request_id': 'request-fixture-0010',
    'purpose': 'authenticate',
    'stage': 'continuation',
    'ticket': 'stored-continuation-ticket',
    'context': 'browser-fixture',
    'expires_at': _expiry.toIso8601String(),
    'generation': 1,
  });
  @override
  Future<String?> readPendingAuthentication() async => saved;
  @override
  Future<void> writePendingAuthentication(String payload) async {
    saved = payload;
  }

  @override
  Future<void> clearPendingAuthentication() async {
    saved = null;
  }

  @override
  Future<void> cancelSignIn({required String requestId}) async {}
}

class _Api extends Fake implements GoogleAuthApiRepository {
  int sent = 0, cancels = 0, confirmed = 0, contexts = 0;
  bool cancelFails = false;
  Completer<void>? send, response;
  @override
  Future<GoogleAuthContext> getGoogleContext({
    required GoogleBrowserContext browserContext,
    required String contextToken,
  }) async {
    contexts++;
    return GoogleAuthContext(
      status: 'link_required',
      purpose: 'authenticate',
      expiresAt: _expiry,
      email: 'account@example.test',
    );
  }

  @override
  Future<void> requestGoogleLinkEmail({
    required GoogleBrowserContext browserContext,
    required String contextToken,
  }) async {
    sent++;
    if (send != null) await send!.future;
  }

  @override
  Future<void> cancelGoogleAuth({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    String? challengeId,
  }) async {
    cancels++;
    if (cancelFails) throw const ApiNetworkException();
  }

  @override
  Future<GoogleAuthenticatedResult> confirmGoogleLinkEmail({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    required String code,
  }) async {
    confirmed++;
    if (response != null) await response!.future;
    throw const ApiException(
      statusCode: 401,
      errorCode: 'google_invalid_email_code',
    );
  }
}

class _Harness {
  final store = _Bridge();
  final api = _Api();
  var now = _issued;
  late final auth = GoogleAuthController(
    api: api,
    gateway: store,
    pendingStore: store,
    now: () => now,
  );
  Future<void> open(WidgetTester t, {bool login = false}) async {
    final app = WelcomeUiController(googleAuth: auth);
    addTearDown(app.dispose);
    final page = login
        ? AuthenticationPage(controller: app, loginOnly: true)
        : GoogleAuthenticationPage(
            controller: app,
            purpose: GoogleAuthPurpose.authenticate,
          );
    await t.pumpWidget(
      DeviceProfileScope(
        profile: const DeviceProfile(googleAuthConfigured: true),
        child: welcomeUiTestApp(app, page),
      ),
    );
    await t.pumpAndSettle();
    if (!login) expect(auth.state.step, GoogleAuthStep.linkRequired);
  }

  Future<void> tick(WidgetTester t, Duration time) async {
    now = now.add(time);
    await t.pump(time);
    await t.pumpAndSettle();
  }
}

Finder _find(String key) => find.byKey(ValueKey(key));
Future<void> _reach(WidgetTester t, Finder f) async {
  await t.scrollUntilVisible(f, 140, scrollable: find.byType(Scrollable).first);
  await t.pumpAndSettle();
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  expect(f.hitTestable(), findsOneWidget);
}

Future<void> _press(WidgetTester t, String key) async {
  final f = _find(key);
  await _reach(t, f);
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);
  for (final raced in [false, true]) {
    testWidgets('audit10 google confirmed resend raced by back=$raced', (
      t,
    ) async {
      usePhone(t, phone15);
      final h = _Harness();
      await h.open(t);
      await _press(t, 'google-email-request');
      await h.tick(t, const Duration(seconds: 61));
      final field = _find('google-email-code');
      await t.enterText(field, 'FORMER-FIXTURE');
      final resend = _find('google-email-request');
      await _reach(t, resend);
      h.api.send = Completer<void>();
      h.api.cancelFails = true;
      await t.tap(resend);
      await t.pump();
      expect(h.api.sent, 2);
      if (!raced) {
        h.api.send!.complete();
        await t.pumpAndSettle();
      }
      await t.tap(find.byType(BackButton));
      await t.pump();
      if (raced) h.api.send!.complete();
      await t.pumpAndSettle();
      expect(h.api.cancels, 1);
      expect(h.auth.state.messageKey, 'google.cancelFailed');
      await _press(t, 'google-resume');
      expect(h.api.contexts, 2);
      final code = t.widget<TextFormField>(field).controller!.text;
      final enabled = t.widget<OutlinedButton>(resend).onPressed != null;
      final remaining = h.auth.state.emailRetryAfter
          ?.difference(h.now)
          .inSeconds;
      debugPrint(
        'audit10 resend codeLength=${code.length} enabled=$enabled remaining=$remaining',
      );
      await t.pumpWidget(const SizedBox.shrink());
      expect((code.isEmpty, enabled, remaining), (true, false, 60));
    }, variant: iosOnly);
  }

  for (final scale in [1.0, 2.35, 3.12]) {
    testWidgets('audit10 google invalid code visible at $scale', (t) async {
      usePhone(t, phoneSe, textScale: scale);
      final h = _Harness();
      await h.open(t);
      await _press(t, 'google-email-request');
      final field = _find('google-email-code');
      await _reach(t, field);
      await t.enterText(field, 'FIXTURE');
      final confirm = _find('google-email-confirm');
      await _reach(t, confirm);
      h.api.response = Completer<void>();
      await t.tap(confirm);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      h.api.response!.complete();
      await t.pumpAndSettle();
      expect(h.api.confirmed, 1);
      expect(h.auth.state.messageKey, 'google.invalidCode');
      final message = find.text(french.google_invalidCode);
      debugPrint(
        'audit10 scale=$scale message=${message.evaluate().isEmpty ? "absent" : t.getRect(message)} live=${announced(t)}',
      );
      final visible = message
          .hitTestable(at: const Alignment(0, -0.95))
          .evaluate()
          .isNotEmpty;
      final live = announced(
        t,
      ).any((m) => m.contains(french.google_invalidCode));
      await t.pumpWidget(const SizedBox.shrink());
      expect((visible, live), (true, true));
    }, variant: iosOnly);
  }

  for (final taps in [1, 2]) {
    testWidgets('audit10 google navigation taps=$taps', (t) async {
      usePhone(t, phone15);
      final h = _Harness();
      await h.open(t, login: true);
      final button = _find('auth-google');
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      // A second touch lands at the original coordinates. The new route
      // can already be in front of the button before the next frame.
      final position = t.getCenter(button);
      for (int i = 0; i < taps; i++) {
        await t.tapAt(position);
      }
      await t.pumpAndSettle();
      expect(h.auth.state.step, GoogleAuthStep.linkRequired);
      final count = find
          .byType(GoogleAuthenticationPage, skipOffstage: false)
          .evaluate()
          .length;
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(h.api.cancels, 1);
      final left = find.byType(GoogleAuthenticationPage).evaluate().length;
      debugPrint('audit10 google taps=$taps routes=$count left=$left');
      expect((count, left), (1, 0));
    }, variant: iosOnly);
  }
}
