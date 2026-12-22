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

/// Every fragment of [parts] appears in [source], one after the other.
void _inOrder(String source, List<String> parts) {
  var from = 0;
  for (final part in parts) {
    final index = source.indexOf(part, from);
    expect(index, greaterThanOrEqualTo(0), reason: part);
    from = index + part.length;
  }
}

void main() {
  const extension = 'ios/PacketTunnel';
  const tunnel = 'ios/Runner/Tunnel';

  test('the generated OpenVPN profile accepts replies without their scope', () {
    final contract = _source('$extension/OpenVPN/FZActivationContract.hpp');
    expect(
      _body(contract, 'inline std::string TransportDirectives(', end: '\n}\n'),
      contains(
        r'return "proto udp\nremote " + endpoint + " 1194\nfloat\nnobind\n";',
      ),
    );
    final profile = _source('$extension/OpenVPN/FZOpenVPNProfile.hpp');
    expect(
      profile,
      contains(r'"client\ndev tun\n" + TransportDirectives(a.endpoint) +'),
    );
    expect(profile, isNot(contains(r'proto udp\n')));
  });

  test('a network change during the OpenVPN negotiation reconnects', () {
    final controller = _source('$extension/OpenVPN/OpenVpnController.swift');
    _inOrder(
      _body(controller, 'private func transportInterfaceIndex() -> UInt32 {'),
      ['let path = currentPath', 'transportPath = path', 'path.interfaceIndex'],
    );
    // Compared under the lock that commits the session, asked after it.
    _inOrder(controller, [
      'committedGeneration = generation',
      'let path = currentPath',
      'moved = path.requiresReconnect(socketPath: transportPath)',
      'observedPath = path',
      'lock.unlock()',
      'return cleanUpFailedConnect(OpenVpnReply.error(code))',
      'if moved { scheduleTransportReconnect() }',
      'startDomainRefresh(arguments, generation: generation)',
    ]);
  });

  test('a stop during a start is told as a cancellation', () {
    final messages = _source(
      '$extension/Core/PacketTunnelProvider+Messages.swift',
    );
    expect(
      messages,
      contains('let reply = route(request).answered(stopping: isStopping)'),
    );
    expect(
      messages,
      contains('TunnelError("broker_busy")).answered(stopping: ending)'),
    );
    final connection = _source('$tunnel/TunnelConnection.swift');
    // Whether the provider had left is read before this process stops it.
    _inOrder(_body(connection, '            } catch {\n'), [
      'let lost = TunnelState.lostProvider(',
      'try self.stop(interrupt: true)',
      'stoppedOutside = lost && self.manager.lastDisconnectCause() == .none',
      // Another VPN ends the attempt the same way, and is told.
      'try? self.manager.load(cancelled: cancelled)',
      'if cancelled() {',
      'TunnelState.startFailure(',
      'authorized: !started || self.manager.authorized)',
      'self.publish("error", failure.code, owner: owner)',
      'reply.failure(failure)',
    ]);
    expect(
      _source('$tunnel/TunnelManager.swift'),
      contains('throw lastDisconnectCause().startError(begun: begun)'),
    );
  });

  test('a relaunch reads why the tunnel ended before forgetting it', () {
    final monitoring = _source('$tunnel/TunnelMonitoring.swift');
    expect(
      monitoring,
      contains(
        '} else if initial || reload {\n                reportUnseenEnd()',
      ),
    );
    _inOrder(_body(monitoring, 'private func reportUnseenEnd() {'), [
      'accountStillBound(record)',
      'let cause = manager.lastDisconnectCause()',
      'clearActive()',
      'TunnelState.unseenEnd(',
      'session.lifecycle.current(ticket)',
      'publish("error", code, owner: record.owner)',
    ]);
    expect(
      _body(
        _source('$tunnel/TunnelManager.swift'),
        'func lastDisconnectCause() -> TunnelDisconnectCause {',
      ),
      contains('(try? response.wait(seconds: 0.5)) ?? .unanswered'),
    );
  });

  test('every code that can end an OpenVPN session has its own number', () {
    final table = _body(
      _source('ios/Shared/TunnelIPC.swift'),
      'static let numericCodes: [String: Int] = [',
      end: '\n    ]\n',
    );
    final entries = RegExp(r'"([a-z0-9_]+)": (\d+),').allMatches(table);
    final codes = {for (final entry in entries) entry[1]!: entry[2]!};
    expect(codes, hasLength(entries.length));
    expect(codes.values.toSet(), hasLength(codes.length));
    expect(codes['openvpn_certificate_expired'], '28');
    expect(codes['openvpn_core_stalled'], '38');
  });

  test('an Automatic tunnel rebuilt as WireGuard proves its attempt', () {
    final state = _source('$tunnel/TunnelState.swift');
    final completed = _body(
      state,
      'func completedOwner(_ sample: TunnelSessionStatus) -> TunnelOwner? {',
    );
    expect(completed, contains('record.follow(sample)'));
    expect(completed, contains('sample.completesConnect(for: owner)'));
    final adopted = _body(
      state,
      'func adopted(by sample: TunnelSessionStatus?',
    );
    expect(adopted, contains('completedOwner(sample) != nil'));
    expect(adopted, contains('record.follow(sample)'));

    // The late reply saves the direct stage of the same plan.
    _inOrder(_source('$tunnel/TunnelConnection.swift'), [
      'marker.completedOwner(sample) != nil',
      'let proven = marker.provenStage(stage, of: stages, by: proof)',
      'observe(proof, owner: proven.owner)',
      'wireProfiles.didConnect(proven, call: call)',
      'var record = ActiveTunnel(proven)',
      'record.persist(in: store)',
    ]);
  });
}
