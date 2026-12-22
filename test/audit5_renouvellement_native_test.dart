// The native side of a renewal made while the OpenVPN tunnel runs. The Swift
// tests check the behaviour (TunnelTests, OpenVpnTests); these keep the calls
// that lead to it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Some sources are committed with CRLF, on every platform.
String _source(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

String _body(String source, String start, {String end = '\n    }\n'}) {
  final index = source.indexOf(start);
  expect(index, greaterThanOrEqualTo(0), reason: start);
  final stop = source.indexOf(end, index);
  expect(stop, greaterThan(index), reason: start);
  return source.substring(index, stop);
}

void _inOrder(String source, List<String> parts) {
  var from = 0;
  for (final part in parts) {
    final index = source.indexOf(part, from);
    expect(index, greaterThanOrEqualTo(0), reason: part);
    from = index + part.length;
  }
}

void main() {
  const tunnel = 'ios/Runner/Tunnel';

  test('only the CSR of a renewal is prepared beside a running engine', () {
    final action = _body(
      _source('$tunnel/TunnelState.swift'),
      'func identityAction(_ method: String',
    );
    expect(action, contains('renewal: Bool = false'));
    _inOrder(action, [
      'guard owner == .openvpn, self.accountId == accountId, self.deviceId == deviceId else {',
      'guard method == "getOrCreateOpenVpnCsr" else { return .stopFirst }',
      'return renewal ? .proceed : .openVpnIdentityInUse',
    ]);

    final identities = _source('$tunnel/TunnelIdentities.swift');
    _inOrder(identities, [
      'case "getOrCreateOpenVpnCsr", "clearOpenVpnIdentity":',
      'let renewal = try call.optionalBool("renewal") ?? false',
      'try self.releaseIdentity(call.method, accountId: account, deviceId: device,\n'
          '                                             renewal: renewal)',
    ]);
    expect(
      _body(identities, 'private func releaseIdentity('),
      contains(
        'tunnel.identityAction(method, accountId: accountId, deviceId: deviceId, renewal: renewal)',
      ),
    );
  });

  test('that CSR only writes the generation the engine does not use', () {
    final csr = _body(
      _source('$tunnel/OpenVPN/OpenVpnIdentity.swift'),
      'func csr(renewal: Bool, replace: Bool',
    );
    _inOrder(csr, [
      'let generation = renewal ? active.other : active',
      'let csrSlot = slot("csr", generation)',
      'let keySlot = slot("private", generation)',
    ]);
    expect(csr, isNot(contains('erase(active')));
    expect(csr, isNot(contains('active_generation')));
  });

  test('one background task covers the stop, the new identity and the '
      'reconnection', () {
    final connect = _body(
      _source('$tunnel/TunnelConnection.swift'),
      'func connect(_ call: BridgeCall, _ reply: BridgeReply) {',
    );
    _inOrder(connect, [
      'let activity = TunnelBackgroundActivity("FuzeVPN tunnel connection")',
      'defer { activity.end() }',
      'try self.stop()',
      'stages = [try self.openvpn.stage(for: call)]',
      'try self.attempt(stages: stages',
      'reply.success(nil)',
    ]);
  });
}
