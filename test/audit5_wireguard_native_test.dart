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
      'if t.lifetime.Err() == nil',
      't.renewStaleSession(expiryInterval)',
      'solicit(t.lifetime, t.ifIndex, t.addresses, t.resolvers)',
    ]);
    _inOrder(_source('ios/engine/solicit.go'), [
      'context.WithTimeout(parent, time.Second)',
      'if ctx.Err() != nil',
      'dialer.DialContext(ctx, network,',
      'if ctx.Err() == nil',
      'conn.Write(solicitationQuery)',
    ]);
    expect(engine, contains('go t.watchPaths(resolved)'));
    expect(
      _body(engine, 'func (t *tunnel) pathChanged() {', end: '\n}\n'),
      contains('t.pathWake <-'),
    );
    final paths = _body(
      engine,
      'func (t *tunnel) watchPaths(resolved bool) {',
      end: '\n}\n',
    );
    _inOrder(paths, [
      'case <-t.pathWake:',
      'needsBind = true',
      'case <-retry:',
      'resolved = t.refreshEndpoint()',
      't.dev.BindUpdate() == nil',
      't.renewStaleSession(0)',
      't.dev.SendKeepalivesToPeersWithCurrentKeypair()',
      'needsBind = false',
      'if needsBind || !resolved {',
      'bindRetryDelay(failures)',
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
      'case <-t.lifetime.Done():',
      'return',
      'case <-time.After(wait):',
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

  test('failed writes reach peer health and a local rebind in recovery', () {
    final controller = _source(
      '$extension/WireGuard/WireGuardController.swift',
    );
    expect(
      _body(controller, 'init(_ status: EngineStatus)'),
      contains('sentPackets: status.txDataPackets'),
    );
    final recovery = _source('$extension/WireGuard/WireGuardRecovery.swift');
    _inOrder(_body(recovery, 'func silent('), [
      'guard !provider.isRecovering',
      'restart(provider, silent: true)',
    ]);
    // The local rebind also has to work while an earlier freeze is already
    // recovering. The runtime alone consumes it for the sampled handle.
    _inOrder(_body(controller, 'private func runtimeTick() {'), [
      'guard generation == expected, activePeer.isActive',
      'activePeer.observe(stats, nowMs: now)',
      'activePeer.needsRebind',
      'let path = services.currentPath()',
      'path.satisfied && pathFilter.observed?.sameAttachment(as: path) == true',
      'activePeer.takeRebind()',
      'if localRebind { wakeCheck.cancel() }',
      'lock.unlock()',
      'if localRebind { FuzeEngine.pathChanged(handle) }',
      'host.updatePeerHealth(healthy)',
    ]);
    expect(
      _body(controller, 'func observePeerHealth()'),
      isNot(contains('takeRebind()')),
    );
    expect(
      _source('tools/tests/PacketTunnelTests.swift'),
      contains('        localRebindEpisodes()\n'),
    );
  });

  test('a stopped engine cannot prove a connection or a status refresh', () {
    final controller = _source(
      '$extension/WireGuard/WireGuardController.swift',
    );
    expect(
      _body(controller, 'init(_ status: EngineStatus)'),
      contains('stoppedCode: status.stoppedCode'),
    );
    final connect = _source('$extension/WireGuard/WireGuardConnect.swift');
    expect(
      _body(connect, 'private func waitForTraffic('),
      contains('observation.stats.receivedTraffic(since: first)'),
    );
    _inOrder(_body(controller, 'func observePeerHealth()'), [
      'error.code == FuzeCode.engineStats',
      'return (peerHealthy, nil)',
      'sample.stoppedCode == FuzeCode.ok else',
      'activePeer.stopped()',
      'return nil',
      'activePeer.observe(',
    ]);
    final messages = _source(
      '$extension/Core/PacketTunnelProvider+Messages.swift',
    );
    final status = _body(messages, 'func sessionStatusValue()');
    _inOrder(status, [
      'wireGuard.observePeerHealth()',
      'wireSample = observed.sample',
      'running = false',
      'peerHealthy: running ? healthy : nil',
    ]);
    expect(status, isNot(contains('wireGuard.trafficStatistics()')));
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
      'services.recoverFrozen(expected, sample.rxDataMessages, path)',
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
      'self.pathObserver.current.sameAttachment(as: path)',
      'self.recovery.frozen(self, generation: generation, received: received, path: path)',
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
    final resumed = _body(recovery, 'private func resumed(');
    expect(resumed, contains('needsData ? "receivedMessages" : "received"'));
    _inOrder(frozen, [
      'frozenGeneration = engine',
      '"receivedMessages": .int(Int64(clamping: received))',
      'if resumed(provider, counters: provider.wireGuard.trafficStatistics())',
    ]);
    final observe = _body(recovery, 'private func observe(');
    expect(observe, contains('if resumed(provider, counters: counters)'));
    expect(observe, contains('if (owner == .stealth || leaving) &&'));
    // The first engine is named before the new one shows.
    _inOrder(_body(recovery, 'private func retry('), [
      'let latest = needsData ? provider.wireGuard.trafficStatistics() : nil',
      'observationIsCurrent(provider, path: path)',
      'guard provider.pathObserver.current == path else',
      'if resumed(provider, counters: latest)',
      'provider.route(attempt.request)',
      'provider.replaceOwner(owner)',
      'keep(attempt.request, provider: provider)',
      'finishObservation(provider)',
    ]);
    // Only data clears a protocol that froze: on the tunnel left waiting, or
    // in the first seconds of a later return to it.
    _inOrder(resumed, [
      'if rx > previous || (renewed && !needsData) {',
      'if needsData {',
      'provider.unblockOwner(owner)',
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
    _inOrder(_body(provider, 'private func countNetworkChange() {'), [
      'stateLock.lock()',
      'blockages.networkChanged()',
      'stateLock.unlock()',
      'workQueue.async',
    ]);
    final host = _source('$extension/Core/TunnelHost.swift');
    _inOrder(_body(host, 'mutating func networkChanged() {'), [
      'changes &+= 1',
      'clear()',
    ]);
    expect(host, contains('mutating func clear() { entries.removeAll() }'));
    // This also runs after an unanswered wake on the same attachment.
    final path = _body(provider, 'private func recoverPath() {');
    expect(path, contains('self.recovery.pathChanged(self)'));
    expect(path, isNot(contains('forgetBlockedOwners(')));
    expect(path, isNot(contains('forgetAutomaticMoves(')));
    expect(path, isNot(contains('blockedOwners')));
    expect(path, isNot(contains('blockedSince')));
    expect(path, isNot(contains('blockages')));
    expect(
      _source('tools/tests/PacketTunnelTests.swift'),
      contains('        wakeKeepsBlockedOwner()\n'),
    );
  });

  test('the app hands over the next stages, follows and remembers', () {
    final connection = _source('$runner/TunnelConnection.swift');
    _inOrder(connection, [
      'try manager.prepare(stage.prepare, cancelled: cancelled)',
      'stage.request(automatic: automatic, pending: pending, plan: stages)',
      'request.hasRoamingStage, paths.current.generation != before.generation',
      'let moved = request.afterRoaming()',
      'request = moved',
      'try client.send(request, timeout: 80, cancelled: cancelled)',
    ]);
    _inOrder(_source('$runner/Profiles/TunnelStage.swift'), [
      'guard automatic, owner.isWireGuardFamily',
      'let other = plan.first',
      '!pending.contains(where: { \$0.owner == stage.owner })',
      'if owner == .stealth { return connect.reservingAmnezia(other?.connect) }',
      'connect.handingOver(pending.map { \$0.connect }, onRoaming: other?.connect)',
    ]);
    final provider = _source('$extension/Core/PacketTunnelProvider.swift');
    expect(
      _body(provider, 'private func countNetworkChange() {'),
      contains('self?.recovery.networkChanged()'),
    );
    final recovery = _source('$extension/WireGuard/WireGuardRecovery.swift');
    expect(
      _body(recovery, 'private func keep('),
      contains('request.hasRoamingStage'),
    );
    _inOrder(_body(recovery, 'func networkChanged()'), [
      'if owner == .none { movedInStandby = true }',
      'replay?.networkChanged()',
    ]);
    // An attachment change can be delivered before the direct connect.
    _inOrder(_body(recovery, 'func finished('), [
      'let moved = movedInStandby',
      'reset(provider)',
      'guard reply.ok',
      'let plan = moved ? request.afterRoaming() ?? request : request',
      'keep(plan, provider: provider)',
    ]);
    expect(_body(recovery, 'func reset('), contains('movedInStandby = false'));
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
      'if let status, active.owner == status.owner, active.owner.isWireGuardFamily {',
      'routes.follow(status, accountId: active.accountId',
      'before: before, after: paths.current,',
      'automatic: active.automatic == true)',
      'guard let observation = observe(status, owner: active.owner) else {',
    ]);
    expect(
      _body(_source('$runner/TunnelState.swift'), 'mutating func follow('),
      contains('automatic == true, sample.replacedOwner != nil'),
    );
  });
}
