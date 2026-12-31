import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'support/interface_harness.dart';

/// Runner decodes a fresh map on every read even when the value is cached.
class _IosTunnel extends InterfaceTunnel {
  Completer<void>? readGate;
  Completer<void>? secondGate;
  int reads = 0;
  bool checking = false;

  @override
  Future<VpnRuntimeState> getState() async {
    snapshots++;
    return state.copyWith();
  }

  @override
  Future<VpnRuntimeState> diagnosticSnapshot() async => state.copyWith();

  @override
  Future<Map<String, Object?>> diagnosticMetadata() async {
    if (checking) {
      reads++;
      if (reads > 1) await secondGate?.future;
      await readGate!.future;
    }
    return super.diagnosticMetadata();
  }
}

VpnRuntimeState _connected(DateTime observed) => VpnRuntimeState.fromWire({
  'status': 'connected',
  'protocol': 'wireguard',
  'location_name': 'Frankfurt 1',
  'location_id': 'frankfurt-01',
  'observed_at': observed.millisecondsSinceEpoch,
  'connected_at': observed
      .subtract(const Duration(minutes: 5))
      .millisecondsSinceEpoch,
  'received_bytes': 444,
  'ip_families': ['ipv4'],
});

void main() {
  setUpAll(loadAppFonts);

  testWidgets('the samples Runner publishes are not read again', (
    tester,
  ) async {
    final tunnel = _IosTunnel();
    final h = await InterfaceHarness.account(withTunnel: tunnel);
    addTearDown(h.close);
    tunnel.emit(_connected(DateTime.now()));
    await tester.pump();
    final before = tunnel.snapshots;
    await tester.pump(const Duration(seconds: 3));
    expect(tunnel.snapshots, before);
    h.controller.onAppPaused();
    await h.controller.onAppResumed();
    expect(tunnel.snapshots, before + 1);
    h.controller.onAppPaused();
  }, variant: iosOnly);

  testWidgets('a sample Runner is late to publish is read', (tester) async {
    final tunnel = _IosTunnel();
    final h = await InterfaceHarness.account(withTunnel: tunnel);
    addTearDown(h.close);
    tunnel.emit(
      _connected(DateTime.now().subtract(const Duration(milliseconds: 2100))),
    );
    await tester.pump();
    final before = tunnel.snapshots;
    await tester.pump(const Duration(seconds: 1));
    expect(tunnel.snapshots, before + 1);
    h.controller.onAppPaused();
  }, variant: iosOnly);

  for (final stale in [false, true]) {
    testWidgets('audit9 home status after resume, cached connected = $stale', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final tunnel = _IosTunnel();
      final h = await InterfaceHarness.account(withTunnel: tunnel);
      addTearDown(h.close);
      final earlier = _connected(
        DateTime.now().subtract(const Duration(seconds: 8)),
      );
      tunnel.emit(earlier);
      await tester.pump();
      await h.showHome(tester);
      h.controller.onAppPaused();
      if (!stale) {
        tunnel.state = VpnRuntimeState.fromWire({
          'status': 'connecting',
          'message_code': 'tunnel_status_unknown',
          'protocol': 'wireguard',
        });
      }
      final before = tunnel.snapshots;
      await h.controller.onAppResumed();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(tunnel.snapshots, greaterThan(before));
      await h.controller.runDiagnostics(sendReport: false);
      await tester.pumpAndSettle();
      final body = h.controller.diagnosticReport!.toJson();
      final snapshot = body['snapshot'] as Map;
      expect(body['state'], 'unknown');
      expect(snapshot['phase'], 'unknown');
      expect(snapshot.containsKey('bytes_received'), isFalse);
      expect(tunnel.disconnectCalls, 0);
      expect(
        find.text(french.status_connectedDetail),
        findsNothing,
        reason: 'the same cached reading was rejected by the local report',
      );
      expect(find.text(french.status_connected), findsNothing);
      expect(find.byType(TunnelMetricsCard), findsNothing);
      h.controller.onAppPaused();
      expect(tester.takeException(), isNull);
    }, variant: iosOnly);
  }

  for (final resumed in [true, false]) {
    testWidgets(
      'audit9 terminal native notice after closing catalogue failure, resume = $resumed',
      (tester) async {
        final tunnel = _IosTunnel();
        final h = await InterfaceHarness.account(withTunnel: tunnel);
        addTearDown(h.close);
        tunnel.emit(_connected(DateTime.now()));
        await tester.pump();
        h.api.locationsFailure = const ApiException(
          statusCode: 500,
          errorCode: 'server_error',
        );
        await h.controller.refreshLocations();
        final previous = h.controller.notice;
        expect(previous?.titleKey, 'notice.api.title');
        tunnel.emit(
          VpnRuntimeState.fromWire({
            'status': 'error',
            'protocol': 'wireguard',
            'message_code': 'tunnel_disconnected',
          }),
        );
        await tester.pump();
        expect(h.controller.tunnelState.messageCode, 'tunnel_disconnected');
        expect(h.controller.notice, same(previous));
        h.api.locationsFailure = null;
        h.controller.clearNotice();
        final before = tunnel.snapshots;
        await tester.pump(const Duration(seconds: 15));
        expect(tunnel.snapshots, before);
        if (resumed) {
          h.controller.onAppPaused();
          await h.controller.onAppResumed();
          await tester.pump();
        }
        expect(
          h.controller.notice?.arguments['code'],
          'tunnel_disconnected',
          reason:
              'a terminal error stops polling, dismissal must not require leaving the app',
        );
        h.controller.clearNotice();
        await h.controller.onAppResumed();
        await tester.pump();
        expect(h.controller.notice, isNull);
      },
      variant: iosOnly,
    );
  }

  for (final sameFrame in [false, true]) {
    testWidgets(
      'audit9 diagnostic double tap before first metadata read, same frame = $sameFrame',
      (tester) async {
        usePhone(tester, phone15);
        final tunnel = _IosTunnel();
        final h = await InterfaceHarness.account(withTunnel: tunnel);
        addTearDown(h.close);
        await tester.pumpWidget(
          interfaceApp(
            h.controller,
            home: () => DiagnosticsPage(controller: h.controller),
          ),
        );
        await tester.pumpAndSettle();
        tunnel.readGate = Completer<void>();
        tunnel.secondGate = Completer<void>();
        tunnel.checking = true;
        final button = find.byKey(const ValueKey('run-diagnostics'));
        await tester.tap(button);
        if (!sameFrame) await tester.pump();
        await tester.tap(button);
        tunnel.readGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(seconds: 4));
        tunnel.secondGate?.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(h.controller.diagnosticsBusy, isFalse);
        expect(
          h.controller.diagnosticsPreparationFailed,
          isFalse,
          reason:
              'metadata reads = ${tunnel.reads}, first reading succeeded, second was delayed by 4 s',
        );
        expect(tunnel.reads, 1);
        expect(h.controller.diagnosticReport, isNotNull);
      },
      variant: iosOnly,
    );
  }
}
