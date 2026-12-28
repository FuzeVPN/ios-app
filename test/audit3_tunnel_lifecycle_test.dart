import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _source(String path) => File(path).readAsStringSync();

String _body(String source, String start, {String end = '\n    }\n'}) {
  final index = source.indexOf(start);
  expect(index, greaterThanOrEqualTo(0), reason: start);
  final stop = source.indexOf(end, index);
  expect(stop, greaterThan(index), reason: start);
  return source.substring(index, stop);
}

void main() {
  const tunnel = 'ios/Runner/Tunnel';

  test('connect, preparation and stop keep running in the background', () {
    final module = _source('$tunnel/TunnelModule.swift');
    expect(
      module,
      contains('UIApplication.shared.beginBackgroundTask(withName: name)'),
    );
    expect(module, contains('UIApplication.shared.endBackgroundTask(task)'));
    final stop = _body(module, 'func stop(interrupt: Bool = false) throws {');
    expect(stop, contains('TunnelBackgroundActivity("FuzeVPN tunnel stop")'));
    expect(stop, contains('defer { activity.end() }'));
    final prepare = _body(module, 'private func prepareRequest(');
    expect(
      prepare,
      contains('TunnelBackgroundActivity("FuzeVPN tunnel preparation")'),
    );
    expect(prepare, contains('defer { activity.end() }'));
    final connect = _body(
      _source('$tunnel/TunnelConnection.swift'),
      'func connect(_ call: BridgeCall, _ reply: BridgeReply) {',
    );
    expect(
      connect,
      contains('TunnelBackgroundActivity("FuzeVPN tunnel connection")'),
    );
    expect(connect, contains('defer { activity.end() }'));
  });

  test('a reply received after the deadline is read once more', () {
    final client = _source('$tunnel/ProviderClient.swift');
    final wait = _body(client, 'func wait(seconds: TimeInterval?');
    final loop = wait.indexOf('} while ');
    final reread = wait.indexOf(
      'if let result = resolved { return try result.get() }',
    );
    expect(loop, greaterThan(0));
    expect(reread, greaterThan(loop));
    expect(
      wait.indexOf('throw TunnelError("broker_response_timeout")'),
      greaterThan(reread),
    );
  });

  test('a connect timeout asks the extension before stopping anything', () {
    final connection = _source('$tunnel/TunnelConnection.swift');
    final timeout = _body(
      connection,
      'catch let error as TunnelError where error.code == "broker_response_timeout" {\n'
      '                // A suspended process',
      end: '} catch let error as TunnelError {',
    );
    expect(timeout, contains('try? readProof()'));
    final readProof = _body(
      connection,
      'func readProof() throws',
      end: '\n            }',
    );
    expect(readProof, contains('sampledAt = TunnelState.now'));
    expect(readProof, contains('client.status(timeout: 1.5)'));
    expect(
      readProof.indexOf('sampledAt = TunnelState.now'),
      lessThan(readProof.indexOf('client.status(timeout: 1.5)')),
    );
    // The same evidence as a relaunch: a completed connect of this attempt.
    expect(timeout, contains('marker.completedOwner(sample) != nil'));
    expect(timeout, contains('late = sample'));
    // The marker precedes the provider start and the connect request.
    final marker = connection.indexOf('try marker.persistPending(in: store)');
    expect(marker, greaterThan(0));
    expect(
      connection.indexOf('try manager.prepare(stage.prepare'),
      greaterThan(marker),
    );
    final proof = connection.indexOf('try record.persist(in: store)');
    expect(proof, greaterThan(connection.indexOf('try manager.prepare(')));
    final state = _source('$tunnel/TunnelState.swift');
    final commit = _body(state, 'func persist(in store: SecureStore)');
    expect(commit, contains('try store.commit'));
    expect(commit, contains('transaction.remove(StoreKeys.pendingTunnel)'));
    final start = _body(state, 'func persistPending(in store: SecureStore');
    expect(start, contains('try store.commit'));
    expect(start, contains('transaction.remove(StoreKeys.activeTunnel)'));
  });

  test('a relaunch adopts only a completed connect with its own marker', () {
    final monitoring = _source('$tunnel/TunnelMonitoring.swift');
    expect(
      monitoring,
      contains(
        'ActiveTunnel.read(from: store) ?? adoptPending(ticket: ticket)',
      ),
    );
    final adopt = _body(monitoring, 'private func adoptPending(');
    expect(adopt, contains('guard try accountStillBound(marker)'));
    final bound = _body(monitoring, 'private func accountStillBound(');
    expect(bound, contains('try transaction.checkRestoration()'));
    expect(bound, contains('record.bound(activeUser: transaction.read('));
    expect(bound, contains('StoreKeys.currentDevice(record.accountId)'));
    expect(adopt, contains('systemConnected: system == .connected'));
    expect(adopt, contains('marker.adoption(by: sample'));
    expect(adopt, contains('session.lifecycle.current(ticket)'));
    expect(
      adopt,
      contains(
        'if record.owner == .openvpn { try? store.remove(StoreKeys.quickTileProfile) }',
      ),
    );
    // A connection still settling waits for the next observation: refresh
    // stops the provider only on a BridgeError or a rejected marker.
    expect(
      adopt,
      contains(
        'case .wait:\n            throw PendingTunnelUnsettled(marker: marker)',
      ),
    );
    expect(adopt, contains('case .reject:\n            return nil'));
    expect(
      monitoring,
      contains('private struct PendingTunnelUnsettled: Error {'),
    );
    final state = _source('$tunnel/TunnelState.swift');
    final adoption = _body(
      state,
      'func adoption(by sample: TunnelSessionStatus?',
    );
    expect(adoption, contains('now - since < Self.pendingGrace'));
    expect(state, contains('marker.pendingSince = time'));
    final module = _source('$tunnel/TunnelModule.swift');
    final clear = _body(module, 'func clearActive() -> Bool {');
    expect(clear, contains('return state.clearTunnel(in: store)'));
    final cleared = _body(
      state,
      'mutating func clearTunnel(in store: SecureStore) -> Bool {',
    );
    expect(cleared, contains('store.commit'));
    expect(cleared, contains('transaction.remove(StoreKeys.pendingTunnel)'));
    expect(cleared, contains('transaction.remove(StoreKeys.activeTunnel)'));
    final keys = _source('ios/Runner/Storage/StoreKeys.swift');
    expect(
      keys,
      contains(
        'static let pendingTunnel = global("fuzevpn.vpn.pending_tunnel")',
      ),
    );
    expect(
      _body(keys, 'static let sessionKeys = [', end: ']'),
      contains('pendingTunnel.key'),
    );
  });

  test('the VPN authorization alert has no deadline of its own', () {
    final manager = _source('$tunnel/TunnelManager.swift');
    expect(manager, isNot(contains('seconds: 120')));
    final authorize = _body(manager, 'func authorize(cancelled: () -> Bool)');
    expect(authorize, contains('Self.saveTimeout(existing: manager != nil)'));
    expect(
      authorize,
      contains('saved.wait(seconds: timeout, cancelled: cancelled)'),
    );
    expect(
      authorize.indexOf('let timeout'),
      lessThan(authorize.indexOf('try configure(target)')),
    );
  });
}
