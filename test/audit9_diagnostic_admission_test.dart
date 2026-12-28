import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

class _MetadataWait extends InterfaceTunnel {
  Completer<void>? hold;
  @override
  Future<Map<String, Object?>> diagnosticMetadata() async {
    await hold?.future;
    return super.diagnosticMetadata();
  }
}

class _LocalOnly extends ApiHttpTransport {
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) =>
      throw StateError('unexpected transport');
}

void main() {
  setUpAll(loadAppFonts);
  for (final timeout in [false, true]) {
    testWidgets(
      'audit9 guest diagnostic status after separate personal sign-in, metadata timeout = $timeout',
      (tester) async {
        usePhone(tester, phone15);
        final tunnel = _MetadataWait();
        final store = SessionStore(tunnel, nativeModel: true);
        store.activeUser = 'guest-a';
        store.accountSessions['guest-a'] = session('token-a');
        store.credential = guestCredential;
        store.autoResume = true;
        final c = VpnAppController(
          api: InterfaceApi(),
          sessionStore: store,
          preferences: SessionPreferences(),
          tunnel: tunnel,
          billingGateway: InterfaceShop(),
          billingApi: InterfaceBilling(),
          diagnostics: DiagnosticService(
            transport: _LocalOnly(),
            baseUri: Uri.parse('https://fixture.invalid'),
            scheduleRetries: false,
          ),
        );
        addTearDown(() async {
          c.dispose();
          await tunnel.close();
        });
        await c.initialize();
        expect(c.profile?.userId, 'guest-a');
        if (timeout) tunnel.hold = Completer<void>();
        final result = c.runDiagnostics(sendReport: false);
        await tester.pump(const Duration(seconds: 4));
        await result;
        expect(c.diagnosticsPreparationFailed, timeout);
        expect(c.diagnosticReport != null, !timeout);
        tunnel.hold?.complete();
        await tester.pump();
        await c.signOut();
        expect(c.isSignedIn, isFalse);
        expect(
          await c.signIn(email: 'b@example.test', password: 'fixture'),
          isTrue,
        );
        expect(c.profile?.userId, 'registered-b');
        expect(c.diagnosticReport, isNull);
        expect(c.diagnosticStatus, DiagnosticStatus.idle);
        await tester.pumpWidget(
          interfaceApp(c, home: () => DiagnosticsPage(controller: c)),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(french.diagnostics_preparationFailed),
          findsNothing,
          reason: 'the new account has not attempted any diagnostics',
        );
        expect(c.diagnosticsPreparationFailed, isFalse);
      },
      variant: iosOnly,
    );
  }
}
