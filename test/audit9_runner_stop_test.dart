import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'support/interface_harness.dart';

void main() {
  setUpAll(loadAppFonts);
  for (final located in [true, false]) {
    testWidgets(
      'audit9 runner iOS unknown stop must allow retry, located=$located',
      (tester) async {
        usePhone(tester, phone15);
        final h = await InterfaceHarness.account();
        addTearDown(h.close);
        await h.showHome(tester);
        h.tunnel.emit(
          VpnRuntimeState.fromWire({
            'status': 'error',
            'message_code': 'wireguard_stop_timeout',
            'timestamp': DateTime.now().millisecondsSinceEpoch,
            'system_protection': {
              'always_on': false,
              'lockdown': false,
              'resume_state': 'unavailable',
            },
            if (located) ...{
              'location_id': 'paris',
              'location_name': 'Paris',
              'protocol': 'wireguard',
            },
          }),
        );
        await tester.pumpAndSettle();
        expect(h.controller.tunnelState.messageCode, 'wireguard_stop_timeout');
        expect(
          {
            'noTunnelLeft': h.controller.tunnelState.noTunnelLeft,
            'needsStopConfirmation': h.controller.needsStopConfirmation,
            'smartDnsThroughVpn': h.controller.smartDnsThroughVpn,
            'connect': find.text('Se connecter').evaluate().length,
            'retryStop': find.text('Réessayer l’arrêt').evaluate().length,
          },
          {
            'noTunnelLeft': false,
            'needsStopConfirmation': true,
            'smartDnsThroughVpn': true,
            'connect': 0,
            'retryStop': 1,
          },
        );
      },
      variant: iosOnly,
    );
  }
}
