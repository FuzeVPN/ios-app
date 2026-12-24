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

void _inOrder(String source, List<String> steps) {
  var from = 0;
  for (final step in steps) {
    final index = source.indexOf(step, from);
    expect(index, greaterThanOrEqualTo(0), reason: step);
    from = index + step.length;
  }
}

// The behaviour itself is tested by ios/engine/session_test.go and by
// tools/tests/{PacketTunnel,Tunnel,WireProfiles}Tests.swift. These checks keep
// both sides wired together on hosts without Xcode.
void main() {
  const extension = 'ios/PacketTunnel';
  const runner = 'ios/Runner/Tunnel';

  test('a wake renews keys aged by the wall clock before any traffic', () {
    final engine = _source('ios/engine/tunnel.go');
    expect(engine, contains('time.Now().Round(0)'));
    _inOrder(_body(engine, 'func (t *tunnel) solicit() {', end: '\n}\n'), [
      't.renewStaleSession(expiryInterval)',
      'solicit(t.ifIndex, t.addresses, t.resolvers)',
    ]);
    _inOrder(_body(engine, 'func (t *tunnel) pathChanged() {', end: '\n}\n'), [
      't.dev.BindUpdate() == nil',
      't.renewStaleSession(0)',
      't.dev.SendKeepalivesToPeersWithCurrentKeypair()',
    ]);
    // A handshake lost with the closed sockets is replaced, once the server
    // accepts another initiation. The wait holds no lock of the wake.
    final renew = _body(
      engine,
      'func (t *tunnel) renewStaleSession(',
      end: '\n}\n',
    );
    _inOrder(renew, [
      'wait := t.expireStaleSession(interval)',
      'time.Sleep(wait)',
    ]);
    expect(renew, isNot(contains('.Lock()')));
    _inOrder(
      _body(engine, 'func (t *tunnel) sessionStale() bool {', end: '\n}\n'),
      ['wallNow().Sub(', 'age >= device.RekeyAfterTime'],
    );
    _inOrder(
      _body(engine, 'func (t *tunnel) expireStaleSession(', end: '\n}\n'),
      [
        '!t.sessionStale()',
        'since < interval',
        'initiationInterval - time.Since(*last)',
        'peer.ExpireCurrentKeypairs()',
        't.data.initiation.Store(&started)',
      ],
    );
  });

  test('the engine tells data apart from handshakes', () {
    final header = _source('ios/engine/include/fuzeengine.h');
    final bridge = _source('$extension/Core/EngineFFI.swift');
    for (final field in ['rx_data_messages', 'tx_data_packets']) {
      expect(header, contains('uint64_t $field;'));
      expect(bridge, contains('raw.$field'));
    }
    final health = _source('$extension/WireGuard/WireGuardPeerHealth.swift');
    final watch = _body(health, 'struct WireGuardInitialWatch {', end: '\n}\n');
    expect(watch, contains('static let probeIntervalMs: UInt64 = 5_000'));
    expect(watch, contains('static let freezeMs: UInt64 = 15_000'));
    expect(watch, contains('static let stableReceiveMs: UInt64 = 4_000'));
    final tests = _source('tools/tests/PacketTunnelTests.swift');
    expect(tests, contains('        initialWatch()\n'));
    expect(tests, contains('        try frozenSuccession()\n'));
  });

  test('every WireGuard-family tunnel is watched right after its proof', () {
    final connect = _source('$extension/WireGuard/WireGuardConnect.swift');
    expect('watchInitialTrafficLocked('.allMatches(connect).length, 2);
    expect('startRuntime()'.allMatches(connect).length, 2);
    _inOrder(connect, [
      'watchInitialTrafficLocked(resolvers: effectiveDns, nowMs: now)',
      'startRuntime()',
      'watchInitialTrafficLocked(resolvers: configuration.dns, nowMs: now)',
      'startRuntime()',
    ]);

    final controller = _source(
      '$extension/WireGuard/WireGuardController.swift',
    );
    final tick = _body(controller, 'private func runtimeTick() {');
    _inOrder(tick, [
      'initialWatch?.observe(sent: sample.txDataPackets, received: sample.rxDataMessages,',
      'if initial == .stable || initial == .frozen { endInitialWatchLocked() }',
      'lock.unlock()',
      'services.recoverFrozen(expected)',
    ]);
    // Another network, a stop or a rebind ends the watch without a verdict.
    expect(
      _body(controller, 'func pathDidChange(wake: Bool) -> Bool {'),
      contains('if moved || !path.satisfied { endInitialWatchLocked() }'),
    );
    expect(
      _body(controller, 'private func takeEnginesLocked()'),
      contains('endInitialWatchLocked()'),
    );
    final provider = _source('$extension/Core/PacketTunnelProvider.swift');
    _inOrder(_body(provider, 'private func recoverFrozen('), [
      'workQueue.async',
      'self.wireGuard.isRunning(generation: generation)',
      'self.recovery.frozen(self)',
    ]);
  });

  test('a frozen tunnel gives way inside the extension', () {
    final recovery = _source('$extension/WireGuard/WireGuardRecovery.swift');
    final frozen = _body(recovery, 'func frozen(');
    expect(frozen, contains('!provider.isRecovering'));
    // The protocol left is blocked once another one connects (retry).
    expect(frozen, isNot(contains('blockOwner')));
    expect(frozen, contains('leaving = owner != .stealth && next.count > 1'));
    // The handshakes still pass on such a network: they end no recovery.
    final observe = _body(recovery, 'private func observe(');
    expect(observe, contains('needsData ? "receivedMessages" : "received"'));
    expect(observe, contains('if rx > previous || (renewed && !needsData) {'));
    expect(observe, contains('if (owner == .stealth || leaving) &&'));
    // The first engine is named before the new one shows.
    _inOrder(_body(recovery, 'private func retry('), [
      'provider.replaceOwner(owner)',
      'keep(attempt.request, provider: provider)',
      'finishObservation(provider)',
    ]);
    // Only data clears a protocol that froze: on the tunnel left waiting, or
    // in the first seconds of a later return to it.
    _inOrder(observe, [
      'if rx > previous || (renewed && !needsData) {',
      'if needsData { provider.unblockOwner(owner) }',
      'finishObservation(provider)',
    ]);
    expect(
      _body(recovery, 'private func retry('),
      isNot(contains('unblockOwner')),
    );
    _inOrder(
      _body(
        _source('$extension/WireGuard/WireGuardController.swift'),
        'private func runtimeTick() {',
      ),
      [
        'let answered = initial == .stable && initialWatch?.answered == true',
        'endInitialWatchLocked() }',
        'lock.unlock()',
        'if answered { services.unblockOwner(kind) }',
      ],
    );
    // A blockage never outlives its network, even behind a busy work queue.
    final provider = _source('$extension/Core/PacketTunnelProvider.swift');
    _inOrder(_body(provider, 'private func recoverPath() {'), [
      'forgetBlockedOwners()',
      'workQueue.async',
    ]);
  });

  test('the app hands over the next stages, follows and remembers', () {
    final connection = _source('$runner/TunnelConnection.swift');
    expect(
      connection,
      contains(
        'automatic ? stage.connect.handingOver(pending.map { \$0.connect }) : stage.connect',
      ),
    );
    // The stage compared after the proof stays the one of the plan.
    expect(
      connection,
      contains('try wireProfiles.didConnect(proven, call: call)'),
    );

    final ipc = _source('ios/Shared/TunnelIPC.swift');
    final handOver = _body(ipc, 'func handingOver(');
    expect(handOver, contains('request.secret = .object(fields)'));
    expect(handOver, isNot(contains('request.args')));

    final monitoring = _source('$runner/TunnelMonitoring.swift');
    _inOrder(monitoring, [
      'let before = paths.current',
      'manager.client?.status(timeout: 0.8)',
      'if let status, active.follow(status) {',
      'if active.automatic == true, let status {',
      'routes.follow(status, accountId: active.accountId',
      'before: before, after: paths.current)',
      'guard let observation = observe(status, owner: active.owner) else {',
    ]);
    expect(
      _body(_source('$runner/TunnelState.swift'), 'mutating func follow('),
      contains('automatic == true, sample.replacedOwner != nil'),
    );
  });
}
