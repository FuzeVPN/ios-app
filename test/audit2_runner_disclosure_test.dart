// SPDX-License-Identifier: MPL-2.0
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

// Audit iOS 2, point 11 : iOS n'active qu'une configuration VPN à la fois.
// Après l'usage du VPN d'une autre app, la configuration de FuzeVPN n'est plus
// activée, mais l'information déjà acceptée reste valable : la connexion la
// réactive sans rouvrir la fenêtre. Android garde son comportement.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test.audit2_runner_disclosure');
  late List<MethodCall> calls;
  late Object? status;
  setUp(() {
    calls = [];
    status = {'accepted': true, 'android_permission': false};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'getVpnDisclosureStatus') return status;
          if (call.method == 'requestVpnPermission') return true;
          throw StateError('Unexpected native operation');
        });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'iOS enables the configuration again without a second disclosure',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final bridge = NativeVpnBridge(
        channel: channel,
        confirmVpnUse: () async => throw StateError('Should not prompt'),
      );
      expect(await bridge.requestVpnPermission(), isTrue);
      expect(calls.map((c) => c.method), [
        'getVpnDisclosureStatus',
        'requestVpnPermission',
      ]);
      expect(calls.last.arguments, isNull);
    },
  );

  for (final enabled in [false, true]) {
    test('iOS still discloses before a first acceptance ($enabled)', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      status = {'accepted': false, 'android_permission': enabled};
      var prompts = 0;
      final bridge = NativeVpnBridge(
        channel: channel,
        confirmVpnUse: () async {
          prompts++;
          return false;
        },
      );
      await expectLater(
        bridge.requestVpnPermission(),
        throwsA(isA<VpnDisclosureCancelled>()),
      );
      expect(prompts, 1);
      expect(calls.map((c) => c.method), ['getVpnDisclosureStatus']);
    });
  }

  test('iOS acceptance is sent once with the first request', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    status = {'accepted': false, 'android_permission': false};
    final bridge = NativeVpnBridge(
      channel: channel,
      confirmVpnUse: () async => true,
    );
    expect(await bridge.requestVpnPermission(), isTrue);
    expect(calls.last.arguments, {'disclosure_accepted': true});
  });

  test('Android revoked permission still asks again', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var prompts = 0;
    final bridge = NativeVpnBridge(
      channel: channel,
      confirmVpnUse: () async {
        prompts++;
        return true;
      },
    );
    expect(await bridge.requestVpnPermission(), isTrue);
    expect(prompts, 1);
    expect(calls.last.arguments, {'disclosure_accepted': true});
  });
}
