import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';

String _source(String path) => File(path).readAsStringSync();

String _methods(String file) {
  final swift = _source('ios/Runner/$file.swift');
  final start = swift.indexOf('var methods: [String: VpnMethodHandler]');
  expect(start, greaterThanOrEqualTo(0), reason: file);
  return swift.substring(start, swift.indexOf('\n    }', start));
}

class _NoRequests extends ApiHttpTransport {
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) =>
      throw StateError('No automatic diagnostic consent');
}

void main() {
  test('the iOS billing bridge handles every Flutter store request', () {
    final calls = RegExp(r"_invoke\(\s*'(\w+)'")
        .allMatches(_source('lib/play_billing_bridge.dart'))
        .map((m) => m[1]!)
        .toSet();
    expect(calls, contains('queryUnfinishedPurchases'));
    final bridge = _source('ios/Runner/Billing/BillingBridge.swift');
    for (final name in calls) {
      expect(bridge, contains('"$name"'));
    }
    expect(bridge, contains('try await StoreReceipt.unfinished()'));
  });

  test('every VPN method called from Dart has exactly one iOS handler', () {
    final calls = RegExp(
      r"_(?:invoke(?:Session|Guest)?(?:<[^>]+>)?|(?:read|write)GuestCredential)\(\s*'(\w+)'",
    ).allMatches(_source('lib/native_vpn_bridge.dart')).map((m) => m[1]!).toSet();
    expect(calls, hasLength(94));
    expect(
      calls,
      containsAll([
        'storageReadStartupPreferences',
        'storageReadEnrollmentState',
        'storageWriteEnrollmentState',
      ]),
    );
    expect(calls, contains('markOpenVpnRelease'));
    final handlers = <String>[];
    for (final module in [
      'Session/SessionModule',
      'Storage/StorageModule',
      'Tunnel/TunnelModule',
      'Tunnel/Profiles/WireProfiles',
      'Tunnel/OpenVPN/OpenVpnProfiles',
      'Platform/PlatformModule',
    ]) {
      handlers.addAll(
        RegExp(
          module == 'Platform/PlatformModule'
              ? r'"([a-z][a-zA-Z0-9]+)"'
              : r'"([a-z][a-zA-Z0-9]+)"\s*:',
        ).allMatches(_methods(module)).map((match) => match[1]!),
      );
    }
    expect(handlers, unorderedEquals(calls));
    final registrar = _source('ios/Runner/Bridge/BridgeRegistrar.swift');
    expect(
      registrar,
      contains('modules: [session, storage, tunnel, platform]'),
    );
    expect(registrar, contains('session.tunnel = tunnel'));
    final tunnel = _methods('Tunnel/TunnelModule');
    expect(tunnel, contains('wireProfiles as VpnMethodModule'));
    expect(tunnel, contains('openvpn as VpnMethodModule'));
  });

  test('the disclosure status waits for no VPN preferences', () {
    final tunnel = _source('ios/Runner/Tunnel/TunnelModule.swift');
    final start = tunnel.indexOf('private func disclosureStatus(');
    final body = tunnel.substring(
      start,
      tunnel.indexOf('private func requestPermission(', start),
    );
    expect(body, contains('"android_permission": self.manager.authorized'));
    expect(body, isNot(contains('manager.load')));
  });

  test('a change of device keeps the AmneziaWG key it enrolled', () {
    final storage = _source('ios/Runner/Storage/StorageModule.swift');
    expect(storage, contains('call.optionalString("amnezia_public_key")'));
    expect(
      storage,
      contains(
        'transaction.removeAmneziaKey(account, unlessEnrolled: enrolled)',
      ),
    );
    // Elsewhere the key and the mark of its release always go together.
    for (final file in [
      'Storage/StorageModule',
      'Tunnel/Profiles/WireProfiles',
    ]) {
      expect(
        _source('ios/Runner/$file.swift'),
        isNot(contains('remove(StoreKeys.amneziaPrivateKey')),
        reason: file,
      );
    }
  });

  test('the implicit engine registers each platform channel', () {
    final app = _source('ios/Runner/AppDelegate.swift');
    expect(
      app,
      contains('BridgeRegistrar.register(with: engineBridge.pluginRegistry)'),
    );
    final registrar = _source('ios/Runner/Bridge/BridgeRegistrar.swift');
    for (final entry in {
      'Bridge/VpnBridge': ['android_vpn', 'android_vpn/events'],
      'Platform/DeviceBridge': ['device'],
      'Platform/GoogleAuthBridge': ['google_auth'],
      'Platform/AppleAuthBridge': ['apple_auth'],
      'Platform/SecurityChallengeBridge': ['security_challenge'],
      'Billing/BillingBridge': ['billing', 'billing/events'],
    }.entries) {
      final path = entry.key;
      final bridge = path.split('/').last;
      final code = _source('ios/Runner/$path.swift');
      expect(registrar, contains('$bridge(messenger:'));
      for (final channel in entry.value) {
        expect(code, contains('"com.fuzevpn/$channel"'));
      }
    }
  });

  test(
    'only public preparation metadata reaches the saved VPN configuration',
    () {
      final manager = _source('ios/Runner/Tunnel/TunnelManager.swift');
      final configuration = RegExp(
        r'providerConfiguration\s*=\s*\[([^\]]*)\]',
      ).allMatches(manager).map((match) => match[1]).toList();
      expect(configuration, [
        'TunnelIPC.configurationVersionKey: TunnelIPC.version',
      ]);
      final start = manager.indexOf('.startVPNTunnel(');
      final check = manager.indexOf('guard request.isSafeStart');
      final ipc = _source('ios/Shared/TunnelIPC.swift');
      expect(ipc, contains('guard secret == nil, UUID(uuidString: id) != nil'));
      expect(
        _source('ios/PacketTunnel/Core/PacketTunnelProvider.swift'),
        contains('request.isSafeStart'),
      );
      expect(check, greaterThanOrEqualTo(0));
      expect(start, greaterThan(check));
    },
  );

  test(
    'iOS diagnostics are labelled accurately and exclude Android SDK and secrets',
    () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final service = DiagnosticService(
        transport: _NoRequests(),
        baseUri: Uri.parse('https://synthetic.invalid/'),
        scheduleRetries: false,
      );
      addTearDown(service.dispose);
      service.setMetadata({
        'app_version': '1.4.0',
        'app_build': 80400,
        'environment': {'os_family': 'ios', 'os_major': 16, 'android_sdk': 36},
      });
      final report = service.prepareFull(
        state: 'connected',
        protocol: 'wireguard',
        checks: const [],
        snapshot: const {'access_token': 'fixture_secret', 'bytes_sent': 42},
      );
      expect(report.toJson()['platform'], 'ios');
      expect(report.toJson()['environment'], {
        'os_family': 'ios',
        'os_major': 16,
      });
      expect(report.toJson()['snapshot'], {'bytes_sent': 42});
      expect(report.json, isNot(contains('fixture_secret')));
    },
  );
}
