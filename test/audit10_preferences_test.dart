import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

class _ReadFailure extends SessionPreferences {
  _ReadFailure(this.failure);
  final String failure;
  var protocolReads = 0;
  var locationReads = 0;

  @override
  Future<String?> readSelectedProtocol() async {
    if (++protocolReads == 1 && failure == 'protocol') {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    return super.readSelectedProtocol();
  }

  @override
  Future<String?> readSelectedLocation() async {
    if (++locationReads == 1 && failure == 'location') {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    return super.readSelectedLocation();
  }
}

void main() {
  setUpAll(loadAppFonts);
  for (final failure in ['none', 'noneWG', 'location', 'protocol']) {
    testWidgets(
      'audit10 preferences visible choices match request failure=$failure',
      (tester) async {
        usePhone(tester, phoneMax);
        final prefs = _ReadFailure(failure)
          ..location = frankfurt.id
          ..protocol = (failure == 'location' || failure == 'noneWG')
              ? 'wireguard'
              : 'openvpn';
        final tunnel = SessionTunnel();
        final store = SessionStore(tunnel, nativeModel: true)
          ..activeUser = 'registered-b'
          ..accountSessions['registered-b'] = session('token-b');
        final api = InterfaceApi()..catalogue = const [paris, frankfurt];
        api.onDevices = (_) async => DeviceList(
          limit: 2,
          devices: [if (api.registered.isNotEmpty) registeredDevice],
        );
        final c = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: prefs,
          tunnel: tunnel,
        );
        var closed = false;
        addTearDown(() async {
          if (!closed) c.dispose();
          await tunnel.close();
        });
        await c.initialize();
        await tester.pumpWidget(
          interfaceApp(c, home: () => HomeShell(controller: c)),
        );
        await tester.pumpAndSettle();
        final city = c.selectedLocation!;
        final mode = c.protocolPreference;
        final modeLabel = switch (mode) {
          ProtocolPreference.automatic => french.connection_protocolAutomatic,
          ProtocolPreference.openVpn => 'OpenVPN',
          _ => 'WireGuard',
        };
        final action = find.text(french.connection_connect);
        expect(fullySeen(tester, action), isTrue);
        expect(fullySeen(tester, find.text(city.city).first), isTrue);
        expect(fullySeen(tester, find.textContaining(modeLabel).first), isTrue);
        expect(c.notice, isNull);
        await tester.tap(action);
        await tester.pumpAndSettle();
        final sent = api.registered.map((entry) => entry.$2).toList();
        debugPrint(
          'audit10 preferences failure=$failure visible=${city.city} $modeLabel registered=$sent WireGuard=${tunnel.connections} OpenVPN=${tunnel.openVpnConnections} notice=${c.notice?.arguments}',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        c.dispose();
        closed = true;
        await tester.pumpAndSettle();
        // Never enrol at a provisional city. If the restored choice differs
        // from the visible one, this tap should reveal it for confirmation.
        final savedMode = prefs.protocol == 'openvpn'
            ? ProtocolPreference.openVpn
            : ProtocolPreference.wireGuard;
        if (city.id != prefs.location || mode != savedMode) {
          expect(
            [sent, tunnel.connections, tunnel.openVpnConnections],
            [<String>[], <String>[], 0],
          );
          return;
        }
        expect(
          [sent, tunnel.openVpnConnections],
          [
            [city.id],
            mode == ProtocolPreference.openVpn ? 1 : 0,
          ],
        );
      },
      variant: iosOnly,
    );
  }
}
