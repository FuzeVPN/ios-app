import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fuzevpn.openvpn.release.test');
  final bridge = NativeVpnBridge(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final release = 'a' * 64;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('a missing certificate still carries the release marker', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'markOpenVpnRelease' => release,
        'getOpenVpnCertificateStatus' => {
          'status': 'missing',
          'renewal_pending': false,
          'pending_release': release,
        },
        'clearOpenVpnIdentity' => null,
        _ => fail('Unexpected call'),
      };
    });
    final id = await bridge.markOpenVpnRelease(
      accountId: 'acc',
      deviceId: 'dev',
    );
    expect(id, release);
    final status = await bridge.getOpenVpnCertificateStatus(
      accountId: 'acc',
      deviceId: 'dev',
    );
    expect(status.pendingRelease, release);
    await bridge.clearReleasedOpenVpnIdentity(
      accountId: 'acc',
      deviceId: 'dev',
      releaseId: id,
    );
    expect(calls.last.arguments, {
      'account_id': 'acc',
      'device_id': 'dev',
      'release_id': release,
    });
  });

  test('a missing or malformed marker cannot authorize a DELETE', () async {
    for (final bad in [null, 1, 'a', 'Z' * 64, '$release\n']) {
      messenger.setMockMethodCallHandler(channel, (call) async => bad);
      await expectLater(
        bridge.markOpenVpnRelease(accountId: 'acc', deviceId: 'dev'),
        throwsA(isA<NativeVpnException>()),
      );
    }
  });

  test('native code checks the marker before stop and at the commit', () {
    const root = 'ios/Runner/Tunnel';
    final flow = File('$root/TunnelIdentities.swift').readAsStringSync();
    final admission = flow.indexOf('self.openvpn.permitsRelease(');
    expect(admission, greaterThan(0));
    expect(flow.indexOf('self.refresh()'), greaterThan(admission));
    expect(flow.indexOf('try self.releaseIdentity('), greaterThan(admission));
    final profiles = File(
      '$root/OpenVPN/OpenVpnProfiles.swift',
    ).readAsStringSync();
    final commit = profiles.indexOf('guard try identity.permitsRelease(');
    expect(commit, greaterThan(0));
    expect(profiles.indexOf('try Self.clearIdentity('), greaterThan(commit));
  });
}
