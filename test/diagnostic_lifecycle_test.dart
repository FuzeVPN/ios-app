import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

// Each read freezes its answer before the next event is delivered.
class _Tunnel extends InterfaceTunnel {
  Completer<void>? read;
  Completer<void>? metadata;
  Completer<void>? stop;
  int metadataReads = 0;

  @override
  Future<void> disconnect() async {
    await stop?.future;
    await super.disconnect();
  }

  @override
  Future<VpnRuntimeState> getState() async {
    snapshots++;
    final snapshot = state.copyWith();
    await read?.future;
    return snapshot;
  }

  @override
  Future<Map<String, Object?>> diagnosticMetadata() async {
    metadataReads++;
    await metadata?.future;
    return super.diagnosticMetadata();
  }
}

class _Offline extends ApiHttpTransport {
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) =>
      throw StateError('unexpected transport');
}

VpnAppController _controller(
  _Tunnel tunnel,
  SessionApi api, {
  bool guest = false,
}) {
  final id = guest ? guestA.userId : accountB.userId;
  final store = SessionStore(tunnel, nativeModel: true)
    ..activeUser = id
    ..accountSessions[id] = session(guest ? 'token-a' : 'token-b')
    ..autoResume = guest;
  if (guest) store.credential = guestCredential;
  final controller = VpnAppController(
    api: api,
    sessionStore: store,
    preferences: SessionPreferences(),
    tunnel: tunnel,
    diagnostics: DiagnosticService(
      transport: _Offline(),
      baseUri: Uri.parse('https://fixture.invalid'),
      scheduleRetries: false,
    ),
  );
  addTearDown(() async {
    controller.dispose();
    await tunnel.close();
  });
  return controller;
}

const _end = VpnRuntimeState(
  phase: VpnRuntimePhase.error,
  protocol: VpnProtocol.wireGuard,
  messageCode: 'tunnel_disconnected',
);

void main() {
  setUpAll(loadAppFonts);

  for (final step in ['during read', 'after read', 'replaced', 'sign out']) {
    testWidgets('startup terminal notice behind device failure, $step', (
      tester,
    ) async {
      final tunnel = _Tunnel();
      if (step == 'during read') tunnel.read = Completer<void>();
      final devices = Completer<void>();
      final api = SessionApi()
        ..onDevices = (_) async {
          await devices.future;
          throw const ApiException(statusCode: 500, errorCode: 'server_error');
        };
      final controller = _controller(tunnel, api);
      final startup = controller.initialize();
      await tester.pump();
      expect(tunnel.snapshots, 1);
      expect(api.deviceTokens.isEmpty, step == 'during read');
      tunnel.emit(_end);
      await tester.pump();
      expect(controller.isInitializing, isTrue);
      tunnel.read?.complete();
      devices.complete();
      await startup;
      expect(controller.tunnelState.messageCode, _end.messageCode);
      expect(controller.notice?.titleKey, 'notice.api.title');
      if (step == 'replaced') {
        tunnel.emit(connectedAt(paris));
        await tester.pump();
        controller.onAppPaused();
      }
      if (step == 'sign out') await controller.signOut();
      controller.clearNotice();
      if (step == 'replaced' || step == 'sign out') {
        expect(controller.notice, isNull);
        return;
      }
      expect(controller.notice?.arguments['code'], _end.messageCode);
      controller.clearNotice();
      tunnel.emit(_end);
      await tester.pump();
      expect(controller.notice, isNull);
    }, variant: iosOnly);
  }

  testWidgets(
    'a replacement before startup completes retires the unseen notice',
    (tester) async {
      final tunnel = _Tunnel();
      final catalogue = Completer<void>();
      final controller = _controller(
        tunnel,
        SessionApi()..onLocations = () => catalogue.future,
      );
      final startup = controller.initialize();
      await tester.pump();
      tunnel.emit(_end);
      await tester.pump();
      expect(controller.notice?.arguments['code'], _end.messageCode);
      tunnel.emit(connectedAt(paris));
      await tester.pump();
      catalogue.complete();
      await startup;
      controller.onAppPaused();
      expect(controller.isConnected, isTrue);
      expect(controller.notice, isNull);
    },
    variant: iosOnly,
  );

  for (final (event, expected, result) in [
    ('wireguard_recovering', 'recovering', 'skipped'),
    ('tunnel_status_unknown', 'unknown', 'unknown'),
    ('counter', 'connected', 'passed'),
    ('stale', 'unknown', 'unknown'),
    ('end', 'error', 'failed'),
    ('pending stop', 'unknown', 'unknown'),
  ]) {
    testWidgets('diagnostic event during the snapshot, $event', (tester) async {
      final tunnel = _Tunnel();
      final h = await InterfaceHarness.account(withTunnel: tunnel);
      addTearDown(h.close);
      final now = DateTime.now();
      VpnRuntimeState sample(int bytes, {bool stale = false}) =>
          VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.wireGuard,
            observedAt: stale ? now.subtract(const Duration(seconds: 9)) : now,
            receivedBytes: bytes,
            ipFamilies: const ['ipv4'],
          );
      tunnel.emit(sample(11));
      await tester.pump();
      tunnel.read = Completer<void>();
      final before = tunnel.snapshots;
      final run = h.controller.runDiagnostics(sendReport: false);
      await tester.pump();
      expect(tunnel.snapshots, before + 1);
      Future<void>? stopping;
      if (event == 'pending stop') {
        tunnel.stop = Completer<void>();
        stopping = h.controller.disconnect(userRequested: true);
      } else {
        tunnel.emit(switch (event) {
          'counter' || 'stale' => sample(22, stale: event == 'stale'),
          'end' => _end,
          _ => VpnRuntimeState(
            phase: VpnRuntimePhase.connecting,
            protocol: VpnProtocol.wireGuard,
            messageCode: event,
            receivedBytes: 11,
          ),
        });
      }
      await tester.pump();
      if (stopping != null) {
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.disconnecting);
      }
      tunnel.read!.complete();
      await run;
      final body = h.controller.diagnosticReport!.toJson();
      final snapshot = body['snapshot'] as Map<String, Object?>;
      final checks = body['checks'] as List<Object?>;
      final check = checks.cast<Map<String, Object?>>().singleWhere(
        (c) => c['id'] == 'tunnel_connection',
      );
      expect(body['state'], expected);
      expect(check['result'], result);
      expect(snapshot['bytes_received'], event == 'counter' ? 22 : null);
      expect(snapshot.containsKey('ip_families'), event == 'counter');
      expect(tunnel.disconnectCalls, 0);
      // Recovery keeps polling even in the background. End that observation
      // and check that later events leave the prepared report unchanged.
      if (stopping != null) {
        tunnel.stop!.complete();
        await stopping;
        expect(tunnel.disconnectCalls, 1);
      } else {
        tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      }
      await tester.pump();
      expect(h.controller.diagnosticReport!.toJson(), body);
    }, variant: iosOnly);
  }

  testWidgets(
    'a failed metadata read after guest renewal still reports the failure',
    (tester) async {
      final api = SessionApi();
      final tunnel = _Tunnel();
      final controller = _controller(tunnel, api, guest: true);
      await controller.initialize();
      final first = controller.token!;
      tunnel.metadata = Completer<void>();
      final run = controller.runDiagnostics(sendReport: false);
      api.meScript[first] = [unauthorized];
      await controller.refreshGuestAccount();
      expect(controller.token, isNot(first));
      tunnel.metadata!.completeError(StateError('metadata unavailable'));
      await run;
      expect(controller.diagnosticsBusy, isFalse);
      expect(controller.diagnosticsPreparationFailed, isTrue);
      expect(controller.diagnosticReport, isNull);
    },
    variant: iosOnly,
  );

  testWidgets('a new local report can be prepared after signing out', (
    tester,
  ) async {
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await h.controller.signOut();
    expect(h.controller.isSignedIn, isFalse);
    await h.controller.runDiagnostics(sendReport: false);
    expect(h.controller.diagnosticReport, isNotNull);
    expect(h.controller.diagnosticsBusy, isFalse);
  }, variant: iosOnly);

  testWidgets('a second admission of the same account discards a late report', (
    tester,
  ) async {
    final tunnel = _Tunnel();
    final h = await InterfaceHarness.account(withTunnel: tunnel);
    addTearDown(h.close);
    final controller = h.controller;
    final first = controller.profile!.userId;
    tunnel.metadata = Completer<void>();
    final run = controller.runDiagnostics(sendReport: false);
    await controller.signOut();
    expect(
      await controller.signIn(email: 'b@example.test', password: 'fixture'),
      isTrue,
    );
    expect(controller.profile?.userId, first);
    tunnel.metadata!.complete();
    await run;
    expect(controller.diagnosticsBusy, isFalse);
    expect(controller.diagnosticsPreparationFailed, isFalse);
    expect(controller.diagnosticReport, isNull);
  }, variant: iosOnly);

  for (final step in [
    'tab',
    'return',
    'route',
    'logout',
    'reentry',
    'timeout',
  ]) {
    testWidgets('pending license page, $step', (tester) async {
      usePhone(tester, phone15);
      final tunnel = _Tunnel();
      final h = await InterfaceHarness.account(withTunnel: tunnel);
      addTearDown(h.close);
      await h.showHome(tester);
      await tester.tap(find.text(french.nav_account));
      await tester.pumpAndSettle();
      final tile = find.byKey(const ValueKey('account-licenses'));
      await scrollToSee(tester, tile);
      tunnel.metadata = Completer<void>();
      final before = tunnel.metadataReads;
      await tester.tap(tile);
      await tester.tap(tile);
      await tester.pump();
      expect(tunnel.metadataReads, before + 1);
      final navigator = Navigator.of(tester.element(tile));
      if (step == 'tab' || step == 'return') {
        await tester.tap(find.text(french.nav_connection));
        if (step == 'return') {
          await tester.pumpAndSettle();
          await tester.tap(find.text(french.nav_account));
          await tester.pumpAndSettle();
        }
      } else if (step == 'route') {
        unawaited(
          navigator.push<void>(
            MaterialPageRoute<void>(builder: (_) => const Scaffold()),
          ),
        );
        await tester.pumpAndSettle();
      } else if (step == 'logout' || step == 'reentry') {
        await h.controller.signOut();
        if (step == 'reentry') {
          expect(
            await h.controller.signIn(
              email: 'b@example.test',
              password: 'fixture',
            ),
            isTrue,
          );
        }
      } else {
        await tester.pump(const Duration(seconds: 3));
      }
      tunnel.metadata!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final page = find.byType(LicensePage);
      if (step != 'timeout') {
        expect(page, findsNothing);
        return;
      }
      expect(tester.widget<LicensePage>(page).applicationVersion, isNull);
      navigator.pop();
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.widget<LicensePage>(page).applicationVersion, '1.0.0 (1)');
      expect(tunnel.metadataReads, before + 2);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(page, findsNothing);
    }, variant: iosOnly);
  }
}
