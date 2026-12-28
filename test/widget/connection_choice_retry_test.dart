import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import '../session/support/session_harness.dart';
import '../support/interface_harness.dart';

class _DelayedProtocol extends SessionPreferences {
  bool unavailable = true;
  final gate = Completer<void>();

  @override
  Future<String?> readSelectedProtocol() async {
    if (unavailable) {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    final saved = protocol;
    await gate.future;
    return saved;
  }
}

void main() {
  setUpAll(loadAppFonts);
  for (final action in ['retry', 'manual', 'same frame', 'unchanged']) {
    testWidgets('connection choices retry, $action', (tester) async {
      usePhone(tester, phoneMax);
      final unchanged = action == 'unchanged';
      final preferences = _DelayedProtocol()
        ..protocol = unchanged ? 'automatic' : 'openvpn';
      final tunnel = SessionTunnel();
      final store = SessionStore(tunnel, nativeModel: true)
        ..activeUser = accountB.userId
        ..accountSessions[accountB.userId] = session('token-b');
      final api = InterfaceApi()..catalogue = const [frankfurt];
      api.deviceRegistered = () => api.registered.isNotEmpty;
      final controller = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: preferences,
        tunnel: tunnel,
      );
      var disposed = false;
      addTearDown(() async {
        if (!disposed) controller.dispose();
        await tunnel.close();
      });
      await controller.initialize();
      await tester.pumpWidget(
        interfaceApp(controller, home: () => HomeShell(controller: controller)),
      );
      await tester.pumpAndSettle();
      final retry = find.byKey(const ValueKey('retry-connection-choices'));
      final connect = find.text(french.connection_connect);
      expect(retry, findsOneWidget);
      if (action == 'retry') {
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(
          controller.notice?.arguments['code'],
          'secure_storage_read_failed',
        );
        expect(api.registered, isEmpty);
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
      }
      preferences.unavailable = false;
      await tester.tap(action == 'retry' ? retry : connect);
      if (action == 'manual') {
        await controller.selectProtocol(VpnProtocol.wireGuard);
      }
      preferences.gate.complete();
      if (action == 'same frame') {
        await tester.idle();
        expect(controller.protocolPreference, ProtocolPreference.openVpn);
        await tester.tap(connect);
      }
      await tester.pumpAndSettle();
      expect(controller.notice, isNull);
      expect(retry, findsNothing);
      final manual = action == 'manual';
      if (!unchanged) {
        expect(api.registered, isEmpty);
        expect(tunnel.connections, isEmpty);
        expect(tunnel.openVpnConnections, 0);
        expect(
          find.textContaining(manual ? 'WireGuard' : 'OpenVPN'),
          findsWidgets,
        );
        await tester.ensureVisible(connect);
        await tester.pumpAndSettle();
        await tester.tap(connect);
        await tester.pumpAndSettle();
      }
      expect(api.registered.map((entry) => entry.$2), [frankfurt.id]);
      expect(tunnel.connections, [if (manual || unchanged) frankfurt.id]);
      expect(tunnel.openVpnConnections, manual || unchanged ? 0 : 1);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      disposed = true;
      await tester.pumpAndSettle();
    }, variant: iosOnly);
  }
}
