import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart'
    show ApiHttpTransport, ApiHttpRequest, ApiHttpResponse;
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/widgets/notice_card.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

final _terminal = VpnRuntimeState.fromWire({
  'status': 'error',
  'protocol': 'wireguard',
  'message_code': 'tunnel_disconnected',
});

class _Direct extends InterfaceTunnel implements VpnSystemProtectionGateway {
  @override
  Future<VpnRuntimeState> getState() async {
    snapshots++;
    return state.copyWith();
  }

  @override
  Future<VpnRuntimeState> diagnosticSnapshot() async => state.copyWith();
  final protection = Completer<void>();
  int calls = 0;
  @override
  Future<SystemVpnProtection> getSystemVpnProtection() async {
    calls++;
    await protection.future;
    return const SystemVpnProtection();
  }

  final metadata = Completer<void>();
  bool hold = false;
  @override
  Future<Map<String, Object?>> diagnosticMetadata() async {
    if (hold) await metadata.future;
    return super.diagnosticMetadata();
  }
}

class _Local extends ApiHttpTransport {
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) =>
      throw UnimplementedError();
}

class _Pref extends SessionPreferences {
  final boot = Completer<void>();
  @override
  Future<String?> readThemeMode() async {
    await boot.future;
    return null;
  }
}

void main() {
  setUpAll(loadAppFonts);
  for (final fail in [true, false]) {
    testWidgets(
      'audit10 diagnostic native end received on splash, device list fails=$fail',
      (tester) async {
        usePhone(tester, phone15);
        final preferences = _Pref();
        final api = SessionApi();
        if (fail) {
          api.onDevices = (_) async => throw const ApiException(
            statusCode: 500,
            errorCode: 'server_error',
          );
        }
        final tunnel = _Direct();
        final store = SessionStore(tunnel, nativeModel: true)
          ..activeUser = accountB.userId
          ..accountSessions[accountB.userId] = session('token-b');
        final c = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: preferences,
          tunnel: tunnel,
        );
        addTearDown(() async {
          c.dispose();
          await tunnel.close();
        });
        await tester.pumpWidget(FuzeVpnApp(controller: c));
        tunnel.emit(_terminal);
        await tester.pump();
        expect(c.isInitializing, isTrue);
        expect(c.notice?.arguments['code'], 'tunnel_disconnected');
        expect(find.byType(NoticeCard), findsNothing);
        preferences.boot.complete();
        await tester.pumpAndSettle();
        expect(c.isSignedIn, isTrue);
        expect(c.isInitializing, isFalse);
        expect(c.tunnelState.messageCode, 'tunnel_disconnected');
        if (fail) {
          expect(c.notice?.titleKey, 'notice.api.title');
          c.clearNotice();
          await tester.pumpAndSettle();
          await c.onAppResumed();
          await tester.pumpAndSettle();
        }
        expect(
          c.notice?.arguments['code'],
          'tunnel_disconnected',
          reason: 'splash never rendered a NoticeCard before the list answer',
        );
        expect(find.byType(NoticeCard), findsWidgets);
        c.clearNotice();
        await c.onAppResumed();
        await tester.pumpAndSettle();
        expect(c.notice, isNull);
      },
      variant: iosOnly,
    );
  }

  for (final ends in [false, true]) {
    testWidgets(
      'audit10 diagnostic event between snapshot and composition, end=$ends',
      (tester) async {
        final tunnel = _Direct();
        final h = await InterfaceHarness.account(withTunnel: tunnel);
        addTearDown(h.close);
        final now = DateTime.now();
        tunnel.emit(
          VpnRuntimeState.fromWire({
            'status': 'connected',
            'protocol': 'wireguard',
            'observed_at': now.millisecondsSinceEpoch,
            'received_bytes': 444,
            'ip_families': ['ipv4'],
          }),
        );
        await tester.pump();
        final action = h.controller.runDiagnostics(sendReport: false);
        await tester.pump();
        expect(tunnel.calls, 1);
        if (ends) {
          tunnel.emit(_terminal);
          await tester.pump();
          expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
        }
        tunnel.protection.complete();
        await action;
        final report = h.controller.diagnosticReport!.toJson();
        final snap = report['snapshot'] as Map;
        final check = (report['checks'] as List)
            .cast<Map<String, Object?>>()
            .singleWhere((r) => r['id'] == 'tunnel_connection');
        h.controller.onAppPaused();
        expect(tunnel.disconnectCalls, 0);
        if (ends) {
          expect((report['error'] as Map)['code'], 'tunnel_failure');
          expect(
            check['result'],
            isNot('passed'),
            reason:
                'state=${report['state']} phase=${snap['phase']} bytes=${snap['bytes_received']} error=${report['error']}',
          );
          expect(snap.containsKey('bytes_received'), isFalse);
        } else {
          expect(check['result'], 'passed');
          expect(snap['bytes_received'], 444);
        }
      },
      variant: iosOnly,
    );
  }

  for (final renew in [false, true]) {
    testWidgets('audit10 diagnostic same guest survives a renewal=$renew', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final tunnel = _Direct();
      tunnel.protection.complete();
      final api = SessionApi();
      final store = SessionStore(tunnel, nativeModel: true)
        ..activeUser = guestA.userId
        ..accountSessions[guestA.userId] = session('token-a')
        ..credential = guestCredential
        ..autoResume = true;
      final c = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: SessionPreferences(),
        tunnel: tunnel,
        diagnostics: DiagnosticService(
          transport: _Local(),
          baseUri: Uri.parse('https://fixture.invalid'),
          scheduleRetries: false,
        ),
      );
      addTearDown(() async {
        c.dispose();
        await tunnel.close();
      });
      await c.initialize();
      expect(c.profile?.userId, guestA.userId);
      await tester.pumpWidget(
        interfaceApp(c, home: () => DiagnosticsPage(controller: c)),
      );
      await tester.pumpAndSettle();
      final before = c.token;
      tunnel.hold = true;
      await tester.tap(find.byKey(const ValueKey('run-diagnostics')));
      await tester.pump();
      expect(c.diagnosticsBusy, isTrue);
      if (renew) {
        api.meScript[before!] = [unauthorized];
        await c.refreshGuestAccount();
        await tester.pump();
        expect(c.token, isNot(before));
      }
      expect(c.profile?.userId, guestA.userId);
      tunnel.metadata.complete();
      await tester.pumpAndSettle();
      expect(c.diagnosticsBusy, isFalse);
      expect(c.diagnosticsPreparationFailed, isFalse);
      expect(
        c.diagnosticReport,
        isNotNull,
        reason:
            'no error displayed, empty=${find.text(french.diagnostics_empty).evaluate().length}',
      );
    }, variant: iosOnly);
  }
  for (final twice in [false, true]) {
    testWidgets(
      'audit10 diagnostic version metadata delayed while opening licences, two taps=$twice',
      (tester) async {
        usePhone(tester, phone15);
        final tunnel = _Direct();
        final h = await InterfaceHarness.account(withTunnel: tunnel);
        addTearDown(h.close);
        await h.showHome(tester);
        await tester.tap(find.text(french.nav_account));
        await tester.pumpAndSettle();
        final row = find.byKey(const ValueKey('account-licenses'));
        await scrollToSee(tester, row);
        tunnel.hold = true;
        await tester.tap(row);
        await tester.pump(const Duration(milliseconds: 90));
        if (twice) await tester.tap(row);
        tunnel.metadata.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(find.byType(LicensePage), findsOneWidget);
        Navigator.of(tester.element(find.byType(LicensePage))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(
          find.byType(LicensePage),
          findsNothing,
          reason: 'one Back should return to Account',
        );
        expect(find.byType(HomeShell), findsOneWidget);
      },
      variant: iosOnly,
    );
  }
}
