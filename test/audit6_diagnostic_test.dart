// Reports the server refuses, the reference and the wait an error announces,
// the notice of a stop that ends late, and the purchase waiting for an e-mail.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';
import 'package:fuzevpn_ios/core/google_credentials.dart';
import 'package:fuzevpn_ios/core/platform_features.dart';
import 'package:fuzevpn_ios/features/auth/google_auth_page.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/google_auth_controller.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';
import 'package:fuzevpn_ios/widgets/notice_card.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';
import 'support/welcome_ui_fixture.dart';

const _registered = 'registered-b';
const _guest = 'guest-a';
const _failedTunnel = VpnRuntimeState(
  phase: VpnRuntimePhase.error,
  messageCode: 'vpn_host_destroyed',
);
const _platforms = TargetPlatformVariant(<TargetPlatform>{
  TargetPlatform.iOS,
  TargetPlatform.android,
});

void main() {
  setUpAll(loadAppFonts);

  group('Diagnostic reports', _reportTests);
  group('Error notices', _noticeTests);
  group('Purchase waiting for its e-mail', _pendingClaimTests);
}

void _reportTests() {
  testWidgets('both platforms send consented reports with native fields', (
    tester,
  ) async {
    final android = defaultTargetPlatform == TargetPlatform.android;
    expect(PlatformFeatures.supportsDiagnosticUpload, isTrue);
    final h = await _ReportHarness.open(tester, _registered);
    addTearDown(h.close);
    // The consent was stored by a version that offered it.
    expect(h.controller.automaticDiagnostics, isTrue);
    h.tunnel.emit(_failedTunnel);
    await tester.pumpAndSettle();
    final automatic = jsonDecode(h.server.requests.single.body!) as Map;
    expect(automatic['platform'], android ? 'android' : 'ios');
    expect(automatic['report_type'], 'simple');
    expect(automatic['consent'], {
      'mode': 'automatic_opt_in',
      'notice_version': 1,
    });
    expect(automatic.keys, isNot(contains('events')));

    await h.controller.runDiagnostics(sendReport: true);
    expect(h.server.requests, hasLength(2));
    await h.controller.retryDiagnosticReport();
    await h.controller.onAppResumed();
    expect(h.server.requests, hasLength(2));
    expect(h.preferences.owner, _registered);

    // The report itself is still prepared, for its file.
    final report = h.controller.diagnosticReport!.toJson();
    expect(report, jsonDecode(h.server.requests.last.body!));
    expect(report['platform'], android ? 'android' : 'ios');
    expect(report['report_type'], 'full');
    expect(report['consent'], {'mode': 'manual', 'notice_version': 1});
    final snapshot = report['snapshot'] as Map;
    expect(snapshot.containsKey('always_on'), android);
    expect(snapshot.containsKey('lockdown'), android);
    await h.controller.exportDiagnosticReport();
    expect(h.tunnel.exported, h.controller.diagnosticReport!.json);

    await h.controller.setAutomaticDiagnostics(false);
    expect(h.controller.automaticDiagnostics, isFalse);
    expect(h.preferences.owner, isNull);
  }, variant: _platforms);

  testWidgets('iOS ignores another account’s automatic consent', (
    tester,
  ) async {
    final h = _ReportHarness._(_registered);
    addTearDown(h.close);
    h.preferences.owner = 'previous-account';
    await h.controller.initialize();
    await tester.pump();
    expect(h.controller.automaticDiagnostics, isFalse);
    h.tunnel.emit(_failedTunnel);
    await tester.pumpAndSettle();
    expect(h.server.requests, isEmpty);
    await h.controller.setAutomaticDiagnostics(true);
    expect(h.preferences.owner, _registered);
    expect(h.controller.automaticDiagnostics, isTrue);
    expect(h.server.requests, isEmpty);
  }, variant: iosOnly);

  testWidgets('iOS sends only the manual report without automatic consent', (
    tester,
  ) async {
    final server = _ReportServer();
    final service = _service(server);
    addTearDown(service.dispose);
    service.setMetadata(const <String, Object?>{
      'app_version': '1.0.0',
      'environment': {
        'os_family': 'ios',
        'android_sdk': 34,
        'build_mode': 'profile',
      },
    });
    service.setSession(accountId: _registered, token: 'token-b');
    service.recordError('wireguard_handshake_timeout', domain: 'tunnel');
    await tester.pump();
    expect(server.requests, isEmpty);
    final report = service.prepareFull(
      snapshot: const <String, Object?>{
        'always_on': true,
        'lockdown': true,
        'traffic_blocked': false,
      },
      checks: const <Map<String, Object?>>[],
      state: 'error',
      protocol: 'wireguard',
    );
    await service.sendManual(report);
    await service.retryManual();
    await service.retryPending();
    final request = server.requests.single;
    expect(request.method, 'POST');
    expect(request.uri.path, '/v1/diagnostics');
    expect(request.headers['Authorization'], 'Bearer token-b');
    expect(request.body, report.json);
    expect(report.toJson()['environment'], {
      'os_family': 'ios',
      'build_mode': 'unknown',
    });
    expect(report.toJson()['snapshot'], {'traffic_blocked': false});
    expect(service.lastReceipt?.clientReportId, report.reportId);
    expect(service.pendingCount, 0);
    expect(service.canRetry, isFalse);
  }, variant: iosOnly);

  testWidgets('on iOS export stays local unless manual sending is chosen', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final h = await _ReportHarness.open(tester, _registered);
    addTearDown(h.close);
    await tester.pumpWidget(
      interfaceApp(
        h.controller,
        home: () => HomeShell(controller: h.controller),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(french.nav_account));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('open-diagnostics'));
    await scrollToSee(tester, open);
    expect(
      find.byKey(const ValueKey('automatic-diagnostics-toggle')),
      findsOneWidget,
    );
    expect(find.text(french.diagnostics_privacy), findsOneWidget);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byType(DiagnosticsPage), findsOneWidget);
    final box = tester.widget<CheckboxListTile>(
      find.byKey(const ValueKey('diagnostics-send-report')),
    );
    expect(box.value, isFalse);
    expect(box.onChanged, isNotNull);
    expect(find.text(french.diagnostics_privacy), findsOneWidget);
    expect(find.text(french.diagnostics_signedOut), findsNothing);

    await tapKey(tester, 'run-diagnostics');
    expect(find.text(french.diagnostics_prepared), findsOneWidget);
    expect(find.byKey(const ValueKey('retry-diagnostic-report')), findsNothing);
    final save = find.byKey(const ValueKey('export-diagnostic-report'));
    await scrollToSee(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(h.tunnel.exported, isNotNull);
    expect(h.server.requests, isEmpty);
    await scrollToSee(
      tester,
      find.byKey(const ValueKey('diagnostics-send-report')),
      up: true,
    );
    await tapKey(tester, 'diagnostics-send-report');
    expect(h.server.requests, isEmpty);
    await scrollToSee(tester, find.byKey(const ValueKey('run-diagnostics')));
    await tapKey(tester, 'run-diagnostics');
    expect(h.server.requests.single.body, h.controller.diagnosticReport!.json);
    expect(tester.takeException(), isNull);
  }, variant: iosOnly);

  // The server still refuses the reports of a guest.
  testWidgets('a guest is not offered the sending of a report', (tester) async {
    final h = await _ReportHarness.open(tester, _guest);
    addTearDown(h.close);
    expect(h.controller.isSignedIn, isTrue);
    expect(h.controller.automaticDiagnostics, isFalse);
    await h.controller.setAutomaticDiagnostics(true);
    expect(h.controller.automaticDiagnostics, isFalse);
    h.tunnel.emit(_failedTunnel);
    await tester.pumpAndSettle();
    usePhone(tester, phone15);
    await tester.pumpWidget(
      interfaceApp(
        h.controller,
        home: () => HomeShell(controller: h.controller),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(french.nav_account));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('open-diagnostics'));
    await scrollToSee(tester, open);
    final toggle = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('automatic-diagnostics-toggle')),
    );
    expect(toggle.onChanged, isNull);
    expect(toggle.value, isFalse);
    expect(find.text(french.diagnostics_signedOut), findsOneWidget);
    await tester.tap(open);
    await tester.pumpAndSettle();
    final box = tester.widget<CheckboxListTile>(
      find.byKey(const ValueKey('diagnostics-send-report')),
    );
    expect(box.onChanged, isNull);
    expect(box.value, isFalse);
    expect(find.text(french.diagnostics_signedOut), findsOneWidget);

    await h.controller.runDiagnostics(sendReport: true);
    expect(h.controller.diagnosticReport, isNotNull);
    expect(h.server.requests, isEmpty);
  }, variant: _platforms);

  // No Swift compiler here: the source is read.
  test('a file sheet swiped down answers the export', () {
    final source = File(
      'ios/Runner/Platform/DiagnosticExporter.swift',
    ).readAsStringSync();
    expect(source, contains('UIAdaptivePresentationControllerDelegate'));
    expect(
      source.indexOf('picker.presentationController?.delegate = self'),
      inExclusiveRange(
        source.indexOf('let picker = UIDocumentPickerViewController('),
        source.indexOf('.present(picker'),
      ),
    );
    final dismissal = source.split('func presentationControllerDidDismiss(');
    expect(dismissal, hasLength(2));
    expect(
      dismissal.last.split('\n    }').first,
      contains('finish(picker, saved: false)'),
    );
  });
}

void _noticeTests() {
  for (final path in <String>['locations', 'connection']) {
    testWidgets('the reference of a server error is shown and copied: $path', (
      tester,
    ) async {
      const reference = 'K7Q2MZ4XW9ABCDEFGHJKLMNPQR';
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      final failure = _serverError(reference);
      if (path == 'locations') {
        h.api.locationsFailure = failure;
        await h.controller.refreshLocations();
      } else {
        h.api.onRegister = (_, _) async => throw failure;
        await h.controller.refreshLocations();
        await h.controller.connect();
      }
      final copied = await _copyShownReference(tester, h.controller);
      expect(copied, 'API-HTTP-500 · server_error · $reference');

      // Without one, the reference of the app stands alone.
      h.controller.clearNotice();
      h.api.locationsFailure = const ApiException(
        statusCode: 500,
        errorCode: 'server_error',
      );
      await h.controller.refreshLocations();
      expect(
        await _copyShownReference(tester, h.controller),
        'API-HTTP-500 · server_error',
      );
    }, variant: iosOnly);
  }

  testWidgets('the longest reference fits a small screen with large text', (
    tester,
  ) async {
    usePhone(tester, const Phone(320, 1600, 20, 0), textScale: 2);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    final reference = 'A' * 128;
    h.api.locationsFailure = _serverError(reference);
    await h.controller.refreshLocations();
    await _copyShownReference(tester, h.controller);
    expect(tester.takeException(), isNull);
    final shown = find.textContaining(reference);
    expect(shown, findsOneWidget);
    expect(tester.getRect(shown).right, lessThanOrEqualTo(320));
  }, variant: iosOnly);

  test('a limit without a delay does not promise a short wait', () {
    for (final code in <String>[
      'rate_limited',
      'verification_email_cooldown',
    ]) {
      final unknown = ApiErrorMessages.fromFailure(
        ApiException(statusCode: 429, errorCode: code),
      );
      expect(unknown.messageKey, 'notice.tryAgainLater');
      final known = ApiErrorMessages.fromFailure(
        ApiException(statusCode: 429, errorCode: code, retryAfterSeconds: 780),
      );
      expect(known.messageKey, 'notice.retryAfter');
      expect(known.arguments['seconds'], 780);
    }
  });

  testWidgets('a refused sign-in announces a wait of unknown length', (
    tester,
  ) async {
    final h = await InterfaceHarness.signedOut();
    addTearDown(h.close);
    h.api.loginFailure = const ApiException(
      statusCode: 429,
      errorCode: 'rate_limited',
    );
    expect(
      await h.controller.signIn(email: 'b@example.test', password: 'x'),
      isFalse,
    );
    await _showNotice(tester, h.controller);
    expect(find.text(french.notice_tryAgainLater), findsOneWidget);
    expect(find.text(french.notice_retryLater), findsNothing);
  }, variant: iosOnly);

  for (final code in <String>[
    'wireguard_stop_timeout',
    'openvpn_stop_timeout',
    'tunnel_stop_timeout',
  ]) {
    testWidgets('$code goes away once the tunnel has stopped', (tester) async {
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.tunnel.emit(connectedAt(frankfurt));
      await tester.pumpAndSettle();
      h.tunnel.emit(
        VpnRuntimeState(phase: VpnRuntimePhase.error, messageCode: code),
      );
      await tester.pumpAndSettle();
      expect(h.controller.notice, isNotNull);

      h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await tester.pumpAndSettle();
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice, isNull);
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await tester.pumpAndSettle();
      expect(h.controller.notice, isNull);
    }, variant: iosOnly);
  }

  testWidgets('the other notices stay once the tunnel has stopped', (
    tester,
  ) async {
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    h.tunnel.emit(_failedTunnel);
    await tester.pumpAndSettle();
    final failure = h.controller.notice;
    expect(failure, isNotNull);
    h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
    await tester.pumpAndSettle();
    expect(h.controller.notice, same(failure));
  }, variant: iosOnly);
}

void _pendingClaimTests() {
  final message = french.notice_api_message('guest_claim_pending');

  testWidgets('Google registration explains how to finish a web purchase', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final server = _GoogleServer();
    final phone = _GooglePhone();
    final auth = GoogleAuthController(
      api: ApiClient(transport: server),
      gateway: phone,
      pendingStore: phone,
      admitSession: (_, _, _) async => false,
    );
    final app = WelcomeUiController(googleAuth: auth);
    addTearDown(app.dispose);
    await tester.pumpWidget(
      welcomeUiTestApp(
        app,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              openGoogleAuthentication(
                context,
                app,
                GoogleAuthPurpose.authenticate,
              ),
            ),
            child: const Text('Google'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Google'));
    await tester.pumpAndSettle();
    expect(auth.state.step, GoogleAuthStep.registrationRequired);

    Future<void> register() => auth.completeProfile(
      countryCode: 'FR',
      termsAccepted: true,
      privacyAccepted: true,
    );
    await register();
    await tester.pumpAndSettle();
    expect(server.registrations, 1);
    expect(find.text(message), findsOneWidget);
    expect(find.text(french.google_error), findsNothing);
    // The form stays so the customer can try again after resolving the order.
    expect(auth.state.step, GoogleAuthStep.registrationRequired);
    expect(find.byKey(const ValueKey('google-profile-submit')), findsOneWidget);
    await register();
    await tester.pumpAndSettle();
    expect(server.registrations, 2);
    expect(find.text(message), findsOneWidget);
    server.paymentError = 'guest_checkout_pending';
    await register();
    await tester.pumpAndSettle();
    expect(server.registrations, 3);
    expect(find.text(message), findsNothing);
    expect(
      find.text(french.notice_api_message('guest_checkout_pending')),
      findsOneWidget,
    );
    expect(auth.state.step, GoogleAuthStep.registrationRequired);
    expect(tester.takeException(), isNull);
  }, variant: iosOnly);

  testWidgets('e-mail registration says it too', (tester) async {
    final failure = ApiException.fromResponse(
      statusCode: 409,
      body: '{"error":"guest_claim_pending"}',
    );
    final shown = ApiErrorMessages.fromFailure(failure);
    await tester.pumpWidget(
      welcomeUiTestApp(
        WelcomeUiController(),
        Scaffold(
          body: NoticeCard(
            notice: AppNotice(
              titleKey: shown.titleKey,
              messageKey: shown.messageKey,
              arguments: shown.arguments,
              diagnosticCode: shown.diagnosticCode,
            ),
            onDismiss: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(message), findsOneWidget);
    expect(message, isNot(french.notice_api_message('unknown_code')));
  }, variant: iosOnly);
}

ApiException _serverError(String reference) => ApiException.fromResponse(
  statusCode: 500,
  body: jsonEncode(<String, Object?>{
    'error': 'server_error',
    'request_id': reference,
  }),
);

Future<void> _showNotice(
  WidgetTester tester,
  VpnAppController controller,
) async {
  await tester.pumpWidget(
    interfaceApp(
      controller,
      home: () => Scaffold(
        body: SingleChildScrollView(
          child: NoticeCard(notice: controller.notice, onDismiss: () {}),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The reference the button copies, which must be the one on screen.
Future<String?> _copyShownReference(
  WidgetTester tester,
  VpnAppController controller,
) async {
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
  await _showNotice(tester, controller);
  await tapKey(tester, 'notice-copy-reference');
  expect(
    tester.widget<SelectableText>(find.byType(SelectableText)).data,
    french.notice_diagnosticCode(copied!),
  );
  return copied;
}

DiagnosticService _service(ApiHttpTransport transport) => DiagnosticService(
  transport: transport,
  baseUri: Uri.parse('https://fixture.invalid'),
  scheduleRetries: false,
  monotonicMilliseconds: () => 0,
);

class _ReportServer extends ApiHttpTransport {
  final requests = <ApiHttpRequest>[];

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    final body = jsonDecode(request.body!) as Map<String, dynamic>;
    final now = DateTime.now().toUtc();
    return ApiHttpResponse(
      statusCode: 201,
      headers: const <String, String>{},
      body: jsonEncode(<String, Object?>{
        'report_id': '00000000-0000-4000-8000-000000000001',
        'client_report_id': body['report_id'],
        'received_at': now.toIso8601String(),
        'expires_at': now.add(const Duration(days: 30)).toIso8601String(),
        'duplicate': false,
        'status': 'received',
      }),
    );
  }
}

class _ConsentPreferences extends SessionPreferences
    implements DiagnosticPreferenceStore {
  _ConsentPreferences(this.owner);
  String? owner;

  @override
  Future<bool> readAutomaticDiagnostics({required String userId}) async =>
      userId == owner;
  @override
  Future<void> writeAutomaticDiagnostics(String? userId) async =>
      owner = userId;
}

class _ReportTunnel extends InterfaceTunnel
    implements VpnSystemProtectionGateway {
  String? exported;

  // The bridge of iOS answers these two.
  @override
  Future<SystemVpnProtection> getSystemVpnProtection() async =>
      const SystemVpnProtection(alwaysOn: false, lockdown: false);
  @override
  Future<void> disconnectByUser() => disconnect();
  @override
  Future<void> prepareTunnelRequest({required String accountId}) async {}
  @override
  Future<void> openVpnSettings() async {}
  @override
  Future<bool> exportDiagnosticReport(String json) async {
    exported = json;
    return true;
  }
}

/// A restored session whose account once agreed to the automatic reports.
class _ReportHarness {
  _ReportHarness._(String account)
    : preferences = _ConsentPreferences(account) {
    final store = SessionStore(tunnel, nativeModel: true)
      ..activeUser = account
      ..accountSessions[account] = session(
        account == _guest ? 'token-a' : 'token-b',
      )
      ..deviceIds[account] = 'device-a';
    if (account == _guest) {
      store
        ..credential = guestCredential
        ..autoResume = true;
    }
    controller = VpnAppController(
      api: InterfaceApi(),
      sessionStore: store,
      preferences: preferences,
      tunnel: tunnel,
      diagnostics: _service(server),
    );
  }

  final _ConsentPreferences preferences;
  final server = _ReportServer();
  final tunnel = _ReportTunnel();
  late final VpnAppController controller;

  static Future<_ReportHarness> open(
    WidgetTester tester,
    String account,
  ) async {
    final h = _ReportHarness._(account);
    await h.controller.initialize();
    // The stored consent is read behind the restored session.
    await tester.pump();
    expect(h.controller.profile?.userId, account);
    return h;
  }

  Future<void> close() async {
    controller.dispose();
    await tunnel.close();
  }
}

/// The Google routes for an address with a purchase waiting for its e-mail.
class _GoogleServer extends ApiHttpTransport {
  int registrations = 0;
  String paymentError = 'guest_claim_pending';

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    const expiry = '2099-01-01T00:00:00Z';
    final (int status, Map<String, Object?> body) = switch (request.uri.path) {
      '/v1/auth/browser/context' => (
        200,
        {
          'browser_context_token': 'browser-fixture',
          'auth_generation': 1,
          'expires_at': expiry,
        },
      ),
      '/v1/auth/google/challenge' => (
        201,
        {
          'challenge_id': 'challenge-fixture',
          'nonce': 'nonce-fixture',
          'context_token': 'ticket-1',
          'expires_at': expiry,
        },
      ),
      '/v1/auth/google/verify' => (
        200,
        {
          'status': 'registration_required',
          'context_token': 'ticket-2',
          'expires_at': expiry,
        },
      ),
      '/v1/auth/google/context' => (
        200,
        {
          'status': 'registration_required',
          'purpose': 'authenticate',
          'email': 'client@example.test',
          'expires_at': expiry,
        },
      ),
      '/v1/auth/google/register' => (409, {'error': paymentError}),
      final path => throw StateError(path),
    };
    if (request.uri.path.endsWith('/register')) registrations++;
    return ApiHttpResponse(
      statusCode: status,
      headers: const <String, String>{'cache-control': 'no-store'},
      body: jsonEncode(body),
    );
  }
}

class _GooglePhone implements GoogleCredentialGateway, GooglePendingAuthStore {
  String? pending;

  @override
  Future<GoogleCredentialCapabilities> getCapabilities() async =>
      const GoogleCredentialCapabilities(supported: true);
  @override
  Future<GoogleCredentialResult> signIn({
    required String requestId,
    required String serverClientId,
    required String nonce,
  }) async => GoogleCredentialResult(requestId: requestId, idToken: 'jwt');
  @override
  Future<void> cancelSignIn({required String requestId}) async {}
  @override
  Future<void> clearCredentialState() async {}
  @override
  Future<String?> readPendingAuthentication() async => pending;
  @override
  Future<void> writePendingAuthentication(String payload) async =>
      pending = payload;
  @override
  Future<void> clearPendingAuthentication() async => pending = null;
}
