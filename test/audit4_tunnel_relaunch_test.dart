import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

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

void main() {
  const tunnel = 'ios/Runner/Tunnel';

  group('relaunch adoption (audit 4, point 03)', () {
    test('a completed connect is adopted even while its peer recovers', () {
      final state = _source('$tunnel/TunnelState.swift');
      final completes = _body(
        state,
        'func completesConnect(for expected: TunnelOwner) -> Bool {',
      );
      expect(completes, contains('owner == expected'));
      expect(
        completes,
        contains(
          'recovering == true || (phase == .tunnel && engineRunning && !connectInFlight)',
        ),
      );
      expect(completes, isNot(contains('peerHealthy')));
      expect(state, isNot(contains('provesConnection')));
      final adoption = _body(
        state,
        'func adoption(by sample: TunnelSessionStatus?',
      );
      // A missing reply waits before any deadline is read.
      expect(
        adoption.indexOf('guard let sample else { return .wait }'),
        lessThan(adoption.indexOf('Self.pendingGrace')),
      );
      expect(
        adoption.indexOf('adopted(by: sample, at: now)'),
        lessThan(adoption.indexOf('Self.pendingGrace')),
      );
    });

    test('the late reply path accepts the same evidence as a relaunch', () {
      final connection = _source('$tunnel/TunnelConnection.swift');
      final timeout = _body(
        connection,
        'catch let error as TunnelError where error.code == "broker_response_timeout" {\n'
        '                // A suspended process',
        end: '} catch let error as TunnelError {',
      );
      expect('reply = try? readProof()'.allMatches(timeout).length, 2);
      expect(
        _body(connection, 'func readProof() throws', end: '\n            }'),
        contains('return try client.status(timeout: 1.5)'),
      );
      expect(timeout, contains('publish(.checking, sample: nil)'));
      expect(timeout, contains('marker.completedOwner(sample) != nil'));
      // Check ownership before saving, then re-evaluate the system and
      // network state after the write before publishing the first success.
      const observation = 'observe(proof, owner: proven.owner)';
      final first = connection.indexOf('guard $observation != nil');
      final save = connection.indexOf('try record.persist(in: store)');
      final second = connection.indexOf('let observation = $observation');
      final emit = connection.indexOf('publish(observation, sample: proof');
      expect(first, greaterThan(0));
      expect(save, greaterThan(first));
      expect(second, greaterThan(save));
      expect(emit, greaterThan(second));
      expect(
        connection.substring(save, second),
        contains('guard manager.running, manager.status != .disconnecting'),
      );
    });
  });

  group('relaunch during a connection (audit 4, point 04)', () {
    test('the attempt waited for is published, never idle', () {
      final monitoring = _source('$tunnel/TunnelMonitoring.swift');
      final wait = _body(
        monitoring,
        '} catch let unsettled as PendingTunnelUnsettled {',
        end: '} catch let error as BridgeError {',
      );
      expect(wait, contains('session.lifecycle.current(ticket)'));
      expect(wait, contains('state.showPending(unsettled.marker)'));
      expect(
        wait,
        contains('publish(state.status, state.message, owner: state.owner)'),
      );
      expect(wait, isNot(contains('persist(')));
      // Adoption replaces it; an end of its provider is reported.
      expect(monitoring, contains('state.recover(record)'));
      expect(
        monitoring,
        contains('if let ended = state.active ?? state.pending {'),
      );

      final state = _source('$tunnel/TunnelState.swift');
      final show = _body(
        state,
        'mutating func showPending(_ marker: ActiveTunnel) -> Bool {',
      );
      expect(show, contains('let code = TunnelObservation.checking.rawValue'));
      expect(show, contains('status = "connecting"'));
      expect(show, contains('owner = marker.owner'));
      // Only adoption writes the active record.
      expect(show, isNot(contains('active = ')));
      expect(state, contains('} else if let pending {'));
      expect(state, contains('result["location_id"] = pending.locationId'));
      expect(
        _body(state, 'mutating func recover(_ record: ActiveTunnel) {'),
        contains('pending = nil'),
      );
    });

    test('an adoption while the system still connects is shown', () {
      final monitoring = _source('$tunnel/TunnelMonitoring.swift');
      final refresh = _body(
        monitoring,
        '    func refresh(reload: Bool = false) {',
        end: '\n    }\n\n',
      );
      final recovered = refresh.indexOf('recovered = true');
      expect(recovered, greaterThan(refresh.indexOf('state.recover(record)')));
      final settling = _body(
        refresh,
        'guard manager.status == .connected || manager.status == .reasserting else {',
        end: '            return\n        }',
      );
      expect(settling, contains('if recovered {'));
      expect(settling, contains('publish(.checking, sample: nil)'));
    });

    test('a stop withdraws the marker and stops that attempt', () {
      final module = _source('$tunnel/TunnelModule.swift');
      final stop = _body(module, 'func stop(interrupt: Bool = false) throws {');
      final withdraw = stop.indexOf('ActiveTunnel.clearPending(in: store)');
      expect(withdraw, greaterThan(0));
      expect(
        stop.indexOf('let owner = state.stopOwner'),
        greaterThan(withdraw),
      );
      expect(
        stop.indexOf('try manager.stop(owner: owner'),
        greaterThan(withdraw),
      );
      expect(
        _body(module, 'func clearActive() -> Bool {'),
        contains('return state.clearTunnel(in: store)'),
      );
      expect(module, contains('state.update(status, message, owner: owner)'));
      final state = _source('$tunnel/TunnelState.swift');
      expect(
        _body(
          state,
          'mutating func clearTunnel(in store: SecureStore) -> Bool {',
        ),
        contains('pending = nil'),
      );
      expect(
        _body(state, 'mutating func update(_ status: String'),
        contains(
          'self.owner = owner ?? active?.owner ?? pending?.owner ?? .none',
        ),
      );
      // A timed-out stop of the attempt is not repeated on every
      // observation, as for a proven record.
      final monitoring = _source('$tunnel/TunnelMonitoring.swift');
      final waits = monitoring.indexOf('if state.awaitsNextStop {');
      expect(waits, greaterThan(0));
      final restop = monitoring.indexOf(
        'try stop(interrupt: true)\n                    return',
      );
      expect(restop, greaterThan(waits));
      expect(monitoring, isNot(contains('state.message?.contains("stop_")')));
      expect(
        _body(state, 'var awaitsNextStop: Bool {'),
        contains('(active != nil || pending != nil)'),
      );
      final connect = _source('$tunnel/TunnelConnection.swift');
      expect(connect, contains('if self.needsStop { try self.stop() }'));
      expect(
        _body(module, 'var needsStop: Bool {'),
        contains(
          'manager.running || state.active != nil || state.pending != nil || state.stopUnconfirmed',
        ),
      );
    });

    test('identity calls settle the provider instead of tunnel_stop_failed', () {
      final identities = _source('$tunnel/TunnelIdentities.swift');
      final call = _body(identities, 'func performProfileCall(');
      final settle = call.indexOf('self.refresh()');
      final guard = call.indexOf(
        'guard !self.manager.running || self.state.active != nil || self.state.pending != nil else {',
      );
      expect(settle, greaterThan(0));
      expect(guard, greaterThan(settle));
      expect(
        call,
        isNot(
          contains(
            'guard !self.manager.running || self.state.active != nil else {',
          ),
        ),
      );
      final release = _body(identities, 'private func releaseIdentity(');
      expect(release, contains('state.active ?? state.pending'));
      expect(release, contains('case .stopFirst:\n            try stop()'));
      expect(release, contains('throw BridgeError("openvpn_identity_in_use")'));
      final clean = _body(identities, 'private func cleanRevokedIdentity(');
      expect(
        clean,
        contains('(state.active ?? state.pending)?.identityAction('),
      );
      // Another engine's attempt keeps its state, never an OpenVPN error.
      expect(clean, contains('if state.active == nil, state.pending == nil {'));
    });

    test('Flutter reads the attempt as a tunnel it can stop', () {
      // What TunnelState.map publishes for the attempt waited for.
      final waiting = VpnRuntimeState.fromWire(const {
        'status': 'connecting',
        'message_code': 'tunnel_status_unknown',
        'protocol': 'openvpn',
        'location_id': 'paris',
        'location_name': 'Paris',
      });
      expect(waiting.phase, VpnRuntimePhase.connecting);
      expect(waiting.protocol, VpnProtocol.openVpn);
      expect(waiting.locationId, 'paris');
      expect(waiting.locationName, 'Paris');
      expect(waiting.isTunnelStatusUnknown, isTrue);
      expect(waiting.isReconnecting, isTrue);
      expect(waiting.connectedIpFamilies, isEmpty);
      final stealth = VpnRuntimeState.fromWire(const {
        'status': 'connecting',
        'message_code': 'tunnel_status_unknown',
        'protocol': 'wireguard',
        'transport': 'stealth',
        'location_id': 'paris',
      });
      expect(stealth.transport, VpnTransport.stealth);
      // A failed stop keeps the location: a tunnel may be left.
      final failed = VpnRuntimeState.fromWire(const {
        'status': 'error',
        'message_code': 'openvpn_stop_timeout',
        'protocol': 'openvpn',
        'location_id': 'paris',
        'location_name': 'Paris',
      });
      expect(failed.noTunnelLeft, isFalse);

      // The stop control of that state reaches native code: Cancel calls
      // requestUserDisconnect for an existing tunnel being checked, and the
      // controller's disconnect returns early only from idle.
      final components = _source(
        'lib/features/home/connection_components.dart',
      );
      expect(
        components,
        contains(
          'onPressed: controller.tunnelState.isReconnecting\n'
          '              ? controller.requestUserDisconnect',
        ),
      );
      final controller = _source('lib/app_controller.dart');
      expect(
        _body(
          controller,
          '  bool get canCancelConnectionAttempt =>',
          end: ';\n',
        ),
        contains('tunnelState.phase == VpnRuntimePhase.connecting'),
      );
      final disconnect = _body(
        controller,
        '  Future<void> disconnect({',
        end: '  /// Cancels local preparation',
      );
      expect(
        disconnect,
        contains(
          'if (tunnelState.phase == VpnRuntimePhase.idle && !forceNativeStop) {',
        ),
      );
      expect(disconnect, contains('await _tunnel.disconnect()'));
    });
  });
}
