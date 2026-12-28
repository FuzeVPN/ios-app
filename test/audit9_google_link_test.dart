import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/google_auth.dart';
import 'package:fuzevpn_ios/core/google_credentials.dart';
import 'package:fuzevpn_ios/features/auth/google_auth_page.dart';
import 'package:fuzevpn_ios/google_auth_controller.dart';

import 'support/interface_harness.dart';
import 'support/welcome_ui_fixture.dart';

final _expiry = DateTime.utc(2099);
const _emailField = ValueKey('google-email-code');
const _password = ValueKey('google-fuze-password');
const _request = ValueKey('google-email-request');
const _resume = ValueKey('google-resume');
const _cancel = ValueKey('google-cancel');

class _Store extends Fake implements GooglePendingAuthStore {
  String? saved = jsonEncode({
    'version': 1,
    'request_id': 'request-fixture-0001',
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
}

class _Gateway extends Fake implements GoogleCredentialGateway {
  @override
  Future<void> cancelSignIn({required String requestId}) async {}
}

class _Api extends Fake implements GoogleAuthApiRepository {
  int sent = 0;
  bool lost = false;
  bool cancelSucceeds = false;
  Completer<void>? sending;
  final confirmations = <String>[];
  final contexts = <String>[];
  @override
  Future<GoogleAuthContext> getGoogleContext({
    required GoogleBrowserContext browserContext,
    required String contextToken,
  }) async {
    contexts.add(contextToken);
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
    if (sending != null) await sending!.future;
    if (lost) throw const ApiNetworkException();
  }

  @override
  Future<GoogleAuthenticatedResult> confirmGoogleLinkEmail({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    required String code,
  }) async {
    confirmations.add(code);
    throw const ApiException(
      statusCode: 401,
      errorCode: 'google_invalid_email_code',
    );
  }

  @override
  Future<void> cancelGoogleAuth({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    String? challengeId,
  }) async {
    if (!cancelSucceeds) throw const ApiNetworkException();
  }
}

class _Harness {
  final store = _Store();
  final api = _Api();
  late GoogleAuthController auth;
  var now = DateTime.utc(2026, 12, 27);
  Future<void> open(WidgetTester t) async {
    auth = GoogleAuthController(
      api: api,
      gateway: _Gateway(),
      pendingStore: store,
      now: () => now,
    );
    final app = WelcomeUiController(googleAuth: auth);
    addTearDown(app.dispose);
    await t.pumpWidget(
      welcomeUiTestApp(
        app,
        GoogleAuthenticationPage(
          controller: app,
          purpose: GoogleAuthPurpose.authenticate,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(auth.state.step, GoogleAuthStep.linkRequired);
  }
}

Future<void> _press(WidgetTester t, Key key) async {
  final target = find.byKey(key);
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);
  testWidgets('Google repeated refusal above the keyboard keeps the entry', (
    t,
  ) async {
    usePhone(t, phoneSe1, textScale: 3.12);
    final h = _Harness();
    await h.open(t);
    await _press(t, _request);
    final deadline = h.auth.state.emailRetryAfter;
    final field = find.byKey(_emailField);
    t.view.viewInsets = const FakeViewPadding(bottom: 220);
    var previousRegions = <int>{};
    for (final entry in ['FIRST', 'SECOND']) {
      await t.ensureVisible(field);
      await t.pumpAndSettle();
      await t.enterText(field, entry);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(h.auth.state.messageKey, 'google.invalidCode');
      final text = find.text(french.google_invalidCode);
      expect(text.hitTestable(at: const Alignment(0, -0.95)), findsOneWidget);
      expect(announced(t).join(), contains(french.google_invalidCode));
      final regions = liveRegions(t);
      expect(regions.difference(previousRegions), isNotEmpty);
      previousRegions = regions;
      expect(t.widget<TextFormField>(field).controller!.text, entry);
      expect(h.auth.state.emailRetryAfter, deadline);
      expect(t.widget<OutlinedButton>(find.byKey(_request)).onPressed, isNull);
    }
    expect(h.api.confirmations, ['FIRST', 'SECOND']);
    expect(h.api.sent, 1);
    await t.pumpWidget(const SizedBox.shrink());
  }, variant: iosOnly);

  for (final cancelled in [false, true]) {
    testWidgets('Google resend followed by confirmed exit=$cancelled', (
      t,
    ) async {
      usePhone(t, phone15);
      final h = _Harness();
      await h.open(t);
      await _press(t, _request);
      final deadline = h.auth.state.emailRetryAfter;
      const delay = Duration(seconds: 61);
      h.now = h.now.add(delay);
      await t.pump(delay);
      await t.pumpAndSettle();
      final field = find.byKey(_emailField);
      await t.enterText(field, 'ENTRY');
      h.api.sending = Completer<void>();
      h.api.cancelSucceeds = cancelled;
      final send = h.auth.requestEmailLink();
      expect(h.api.sent, 2);
      final back = h.auth.cancel();
      if (cancelled) {
        h.api.sending!.complete();
      } else {
        h.api.sending!.completeError(
          const ApiException(
            statusCode: 429,
            errorCode: 'rate_limited',
            retryAfterSeconds: 30,
          ),
        );
      }
      await send;
      expect(await back, cancelled);
      await t.pumpAndSettle();
      if (cancelled) {
        expect(h.store.saved, isNull);
        h.store.saved = _Store().saved!.replaceFirst(
          'request-fixture-0001',
          'request-fixture-0002',
        );
        await h.auth.begin(GoogleAuthPurpose.authenticate);
        expect(h.auth.state.emailRetryAfter, isNull);
        expect(h.auth.state.emailRequested, isFalse);
      } else {
        await h.auth.resume();
        expect(h.auth.state.emailRetryAfter, deadline);
        expect(h.auth.state.retryAfter, h.now.add(const Duration(seconds: 30)));
      }
      await t.pumpAndSettle();
      expect(
        t.widget<TextFormField>(field).controller!.text,
        cancelled ? '' : 'ENTRY',
      );
      expect(
        t.widget<OutlinedButton>(find.byKey(_request)).onPressed != null,
        cancelled,
      );
      expect(h.api.sent, 2);
      await t.pumpWidget(const SizedBox.shrink());
    }, variant: iosOnly);
  }

  for (final mode in ['immediate', 'restart', 'lost', 'failed cancel']) {
    testWidgets('audit9 Google link code available after $mode', (t) async {
      usePhone(t, phone15);
      final h = _Harness();
      await h.open(t);
      h.api.lost = mode == 'lost';
      await _press(t, _request);
      if (!h.api.lost) expect(find.byKey(_emailField), findsOneWidget);
      if (mode == 'restart') {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await h.open(t);
      } else if (mode == 'failed cancel') {
        await _press(t, _cancel);
        await _press(t, _resume);
      } else if (mode == 'lost') {
        await _press(t, _resume);
      }
      expect(h.api.sent, 1);
      expect(
        h.api.contexts,
        List.filled(mode == 'immediate' ? 1 : 2, 'stored-continuation-ticket'),
      );
      debugPrint(
        'audit9 mode=$mode sends=${h.api.sent} code=${find.byKey(_emailField).evaluate().length} password=${find.byKey(_password).evaluate().length} resendEnabled=${t.widget<OutlinedButton>(find.byKey(_request)).onPressed != null}',
      );
      expect(find.byKey(_emailField), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    }, variant: iosOnly);
  }

  for (final resend in [false, true]) {
    testWidgets('audit9 Google link entry after 61s resend=$resend', (t) async {
      usePhone(t, phone15);
      final h = _Harness();
      await h.open(t);
      await _press(t, _request);
      final field = find.byKey(_emailField);
      await t.enterText(field, 'previous entry');
      expect(t.widget<OutlinedButton>(find.byKey(_request)).onPressed, isNull);
      const delay = Duration(seconds: 61);
      h.now = h.now.add(delay);
      await t.pump(delay);
      await t.pumpAndSettle();
      expect(
        t.widget<OutlinedButton>(find.byKey(_request)).onPressed,
        isNotNull,
      );
      if (resend) await _press(t, _request);
      expect(h.api.sent, resend ? 2 : 1);
      expect(
        t.widget<TextFormField>(field).controller!.text,
        resend ? '' : 'previous entry',
      );
      await t.pumpWidget(const SizedBox.shrink());
    }, variant: iosOnly);
  }
}
