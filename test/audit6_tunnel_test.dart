import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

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

// The decisions themselves are tested by
// tools/tests/{PacketTunnel,Tunnel,WireProfiles}Tests.swift. These checks keep
// them wired to the tunnel on hosts without Xcode.
void main() {
  const extension = 'ios/PacketTunnel';
  const runner = 'ios/Runner/Tunnel';
  final recovery = _source('$extension/WireGuard/WireGuardRecovery.swift');
  final controller = _source('$extension/WireGuard/WireGuardController.swift');
  final provider = _source('$extension/Core/PacketTunnelProvider.swift');

  test('the Swift decisions behind these checks are tested', () {
    final packetTunnel = _source('tools/tests/PacketTunnelTests.swift');
    for (final name in ['silentHandshakes()', 'recoveryWindow()']) {
      expect(packetTunnel, contains('        $name\n'));
    }
    final profiles = _source('tools/tests/WireProfilesTests.swift');
    expect(profiles, contains('        physicalNetwork()\n'));
    expect(profiles, contains('        try changesDuringConnect('));
    expect(profiles, contains('        recoveredFallback(plan)\n'));
    expect(profiles, contains('down.forget(plan[2])'));
    expect(
      profiles,
      contains('precondition(reopened(changes: 2) == .wireguard)'),
    );
    expect(
      _source('tools/tests/TunnelTests.swift'),
      contains(
        'result.status == "idle" && result.message == "start_requires_app"',
      ),
    );
  });

  test('only a missing Stealth access stalls a recovery', () {
    expect('stalled:'.allMatches(recovery), hasLength(1));
    _inOrder(_body(recovery, 'private func retry('), [
      'guard let attempt = replay?.request(at: candidate, ipv6: path.supportsIPv6) else {',
      'provider.setRecovery(owner: owner, stalled: true)',
      'return',
      'provider.route(attempt.request)',
      'provider.setRecovery(owner: owner)\n',
    ]);
  });

  test('Automatic leaves a direct protocol the new network silences', () {
    final restart = _body(recovery, 'private func restart(');
    expect(restart, contains('window = WireGuardRecoveryWindow(nowMs: now)'));
    // The direct engine has its chance first.
    expect(restart, contains('if running { leaving = false }'));
    final leave = _body(recovery, 'private func leaveIfUnanswered(');
    _inOrder(leave, [
      'owner != .stealth, !leaving, let sent = counters["sentPackets"]?.intValue',
      'window?.expired(sent: sent, nowMs: MonotonicClock.nowMs()) == true',
      // Nothing follows a protocol the user chose.
      'let next = replay?.following(ipv6: ipv6), next.count > 1 else { return }',
      'leaving = true',
      'candidate = .afterCurrent',
      'nextAttempt = 0',
    ]);
    _inOrder(_body(recovery, 'private func observe('), [
      'if resumed(provider, counters: counters) { return }',
      'leaveIfUnanswered(counters, ipv6: path.supportsIPv6)',
      'if (owner == .stealth || leaving) &&',
      'retry(provider)',
    ]);
    expect(
      _body(controller, 'func trafficStatistics() -> JSONValue {'),
      contains('"sentPackets": .int(Int64(clamping: sample.txDataPackets))'),
    );
    // A captive portal or a short outage does not wait a minute.
    expect(
      _body(recovery, 'private func pause('),
      contains('leaving ? min(delay, Self.leavingPause) : delay'),
    );
  });

  test('another network first tries the direct protocol already left', () {
    // Its engine is stopped: nothing else brings the tunnel back to it. The
    // other branch, a wake on the same network, only goes on sooner.
    _inOrder(_body(recovery, 'private func restart('), [
      'if running || network?.sameAttachment(as: path) != true {',
      'candidate = silent ? .afterCurrent : .first',
      'if running { leaving = false }',
      'nextAttempt = now + 5_000',
      'if leaving {',
      'candidate = .last\n',
      'nextAttempt = now\n',
      '} else {',
      'nextAttempt = min(nextAttempt, now + 5_000)',
    ]);
    // The rotation then goes on from the stage that follows it, whatever the
    // number of attempts: IPv6 may come up after the network.
    final replay = _source('$extension/WireGuard/StealthReplay.swift');
    expect(replay, contains('static let last = -1\n'));
    _inOrder(_body(replay, 'func request(index:'), [
      'guard index >= StealthReplay.last, !attempts.isEmpty else { return nil }',
      'attempts[(index + attempts.count) % attempts.count]',
    ]);
    expect(
      _body(recovery, 'private func retry('),
      contains('candidate = .following(attempt.request)'),
    );
    _inOrder(_body(replay, 'func request(at cursor:'), [
      'case .last: return request(index: StealthReplay.last, ipv6: ipv6)',
      'case .afterCurrent: previous = open()',
      'case .afterFailure(let saved): previous = saved.open()',
      'let attempts = self.attempts(ipv6: ipv6)',
      'successor(of: previous, in: attempts)',
    ]);
  });

  test('a protocol is blocked once another one connects where it froze', () {
    // A silence after a change of network may be a short outage: Automatic
    // leaves the protocol, but only a freeze right after the proof blocks it.
    expect(_body(recovery, 'func frozen('), contains('suspect = leaving\n'));
    expect('suspect = leaving'.allMatches(recovery), hasLength(1));
    expect(recovery, isNot(contains('suspect = true')));
    expect('provider.blockOwner('.allMatches(recovery), hasLength(1));
    _inOrder(_body(recovery, 'private func retry('), [
      'let path = provider.pathObserver.current',
      'provider.route(attempt.request)',
      'if reply.ok && provider.currentPhase == .tunnel {',
      'provider.replaceOwner(owner)',
      'if suspect && provider.pathObserver.current.sameAttachment(as: path) '
          '{ provider.blockOwner(owner) }',
      'keep(attempt.request, provider: provider)',
      // Everything failed: the network or the server was down.
      'if failures >= attempt.count {',
      'suspect = false',
    ]);
  });

  test('data is watched again after a recovery and early handshakes', () {
    _inOrder(_body(recovery, 'private func resumed('), [
      'if rx > previous || (renewed && !needsData) {',
      // A freeze is ignored while a recovery is in progress.
      'finishObservation(provider)',
      'provider.wireGuard.watchTrafficAgain()',
    ]);
    _inOrder(_body(controller, 'func watchTrafficAgain() {'), [
      'lock.lock()',
      'tunnelHandle >= 0, activePeer.isActive',
      'services.currentPath().satisfied',
      'watchInitialTrafficLocked(',
    ]);
    _inOrder(_body(controller, 'private func runtimeTick() {'), [
      'silentHandshakes.observe(handshake: stats.handshake, received: sample.rxDataMessages) &&',
      // A running watch never starts over, or it would never end.
      'initialWatch == nil',
      'initialWatch?.observe(',
      'lock.unlock()',
      '} else if silent && !services.isRecovering() {',
      'watchTrafficAgain()',
    ]);
    expect(
      _body(controller, 'private func takeEnginesLocked()'),
      contains('silentHandshakes = WireGuardSilentHandshakes()'),
    );
  });

  test('a silent Stealth entry gives way to the next one', () {
    expect(
      _body(provider, 'func updatePeerHealth('),
      contains('if stalled { recoverSilence() }'),
    );
    _inOrder(_body(provider, 'private func recoverSilence() {'), [
      'workQueue.async',
      'self.isPeerSilent',
      'self.recovery.silent(self)',
    ]);
    _inOrder(_body(recovery, 'func silent('), [
      'guard !provider.isRecovering else { return }',
      'restart(provider, silent: true)',
    ]);
    // Another network starts again from the first entry.
    expect(
      _body(recovery, 'func pathChanged('),
      contains('restart(provider, silent: false)'),
    );
    expect(
      _body(recovery, 'private func restart('),
      contains('candidate = silent ? .afterCurrent : .first'),
    );
    // Restarting on the same network preserves prior freezes and their age.
    final restart = _body(recovery, 'private func restart(');
    expect(restart, isNot(contains('provider.forget')));
    expect(restart, isNot(contains('provider.unblockOwner')));
  });

  test('a general failure leaves no protocol skipped', () {
    final attempt = _body(
      _source('$runner/TunnelConnection.swift'),
      'private func attempt(',
    );
    expect('success: false'.allMatches(attempt), hasLength(1));
    _inOrder(attempt, [
      'if automatic, stage.owner != .stealth {',
      'failures.append((stage, before))',
      'guard !pending.isEmpty else {',
      'if automatic { routes.forget(stage) }',
      'throw error',
      'if observation == .connected {',
      'routes.observe(failure.stage, success: false, before: failure.path, after: after)',
      'routes.observe(proven, success: true, before: before, after: after)',
      '} else if automatic {',
      'routes.awaitFallback(for: failure.stage, before: failure.path, after: after)',
    ]);
  });

  test('an IPv6 change keeps the selected mode and past attempts', () {
    final attempt = _body(
      _source('$runner/TunnelConnection.swift'),
      'private func attempt(',
    );
    _inOrder(attempt, [
      'guard relayIPv6 != path.ipv6',
      'stages = try wireProfiles.stages(for: call, ipv6: relayIPv6)',
      'pending += attempts.remainingRelays(stages)',
      'try manager.prepare(stage.prepare, cancelled: cancelled)',
      'if stage.owner == .stealth, try refreshRelays(on: paths.current)',
      'attempts.sent(stage)',
      'issued = true',
      'try client.send(request',
      'automatic && stage.owner == .stealth && error.code == "stealth_entries_unavailable"',
      'status.phase == .standby, !status.connectInFlight',
      'status.recovering != true',
      'pending = attempts.remainingDirect(stages)',
      '} else if issued {',
      'try refreshRelays(on: after)',
      'guard !pending.isEmpty else {',
    ]);
  });

  test('the app tells two Wi-Fi networks apart by their gateways', () {
    final paths = _body(
      _source('$runner/AutomaticRoutes.swift'),
      'final class TunnelPaths {',
      end: '\n}\n',
    );
    _inOrder(paths, [
      'path.usesInterfaceType(.other) ? [] : NetworkGateways.signature(path.gateways)',
      'if self.network.update(online: online, indices: indices, preferred: preferred, gateways: gateways) {',
      'self.snapshot.generation &+= 1',
    ]);
    // One definition for both processes, compiled into both targets.
    expect(
      _body(
        _source('$extension/Core/PathObserver.swift'),
        'static func gatewaySignature(',
      ),
      contains('NetworkGateways.signature(gateways)'),
    );
    expect(
      'NetworkGateways.swift in Sources */,'.allMatches(
        _source('ios/Runner.xcodeproj/project.pbxproj'),
      ),
      hasLength(2),
    );
    for (final script in ['packet-tunnel', 'wireprofiles']) {
      expect(
        _source('tools/tests/$script.sh'),
        contains('ios/Shared/{TunnelIPC,NetworkGateways}.swift'),
      );
    }
  });

  test('the extension counts the networks a suspended app does not see', () {
    _inOrder(_body(provider, 'override func startTunnel('), [
      'pathObserver.start { [weak self] previous, path in',
      'if !previous.sameAttachment(as: path) { self.countNetworkChange() }',
      'if self.wireGuard.pathDidChange(wake: false) { self.recoverPath() }',
    ]);
    // The new count never goes with the blockages of the previous network.
    _inOrder(_body(provider, 'private func countNetworkChange() {'), [
      'stateLock.lock()',
      'blockages.networkChanged()',
      'stateLock.unlock()',
    ]);
    final host = _source('$extension/Core/TunnelHost.swift');
    _inOrder(_body(host, 'mutating func networkChanged() {'), [
      'changes &+= 1',
      'clear()',
    ]);
    expect(host, contains('mutating func clear() { entries.removeAll() }'));
    expect(
      _source('tools/tests/PacketTunnelTests.swift'),
      contains('        networkBlockages()\n'),
    );
    _inOrder(
      _body(
        _source('$extension/Core/PacketTunnelProvider+Messages.swift'),
        'func sessionStatusValue() -> JSONValue {',
      ),
      [
        'stateLock.lock()',
        'let blocked = blockages',
        'stateLock.unlock()',
        'blocked.report(to: &status)',
      ],
    );
    // Zero too: the app has to tell it from an extension without a count.
    _inOrder(_body(host, 'func report(to status: inout TunnelSessionStatus'), [
      '\n        status.networkChanges = changes\n',
      'status.blockedOwners = entries.isEmpty ? nil',
      'status.blockedAgeSeconds = entries.isEmpty ? nil',
    ]);
    // An extension started before an update of the app does not send it.
    expect(
      _source('ios/Shared/TunnelIPC.swift'),
      contains('var networkChanges: Int? = nil'),
    );
    // The proof sets the count, for a manual protocol too; every later sample
    // is compared with it before its blockages are kept.
    _inOrder(
      _body(_source('$runner/TunnelConnection.swift'), 'private func attempt('),
      [
        'routes.beginAttempt()',
        'status.phase == .standby, !status.connectInFlight',
        'let providerMoved = routes.countNetworks(status)',
        'if providerMoved || before.generation != after.generation { failures.removeAll() }',
        'if automatic, attempts.restartIfMoved(before: before, after: after, providerMoved: providerMoved)',
        'pending = routes.plan(stages, path: after)',
        'guard !pending.isEmpty else {',
        'if routes.countNetworks(proof) { failures.removeAll() }',
        'routes.begin(proof, manual: automatic ? nil : proven)',
        'if observation == .connected {',
        'routes.follow(proof, accountId: proven.accountId',
      ],
    );
    _inOrder(_source('$runner/TunnelMonitoring.swift'), [
      'manager.client?.status(timeout: 0.8)',
      '\n        if let status { routes.countNetworks(status) }\n',
      'routes.follow(status, accountId: active.accountId',
    ]);
    _inOrder(
      _body(
        _source('$runner/AutomaticRoutes.swift'),
        'mutating func countNetworks(',
      ),
      [
        'guard let count = sample.networkChanges else { return false }',
        'let changed = networkChanges.map { \$0 != count } ?? false',
        'if changed {',
        'blocked.removeAll()',
        'reportedFrozen = nil',
        'networkChanges = count',
      ],
    );
  });

  test('a start from the iOS settings ends as a stop, with its own code', () {
    _inOrder(_body(provider, 'override func startTunnel('), [
      'guard let text = startOptions?[TunnelIPC.startOptionKey] as? String else {',
      'completionHandler(TunnelError("start_requires_app").nsError)',
      'return',
      'request.isSafeStart else {',
      'completionHandler(TunnelError.stage("invalid_request", "start_options").nsError)',
    ]);
    // The number is what the system gives back to the app.
    expect(
      _source('ios/Shared/TunnelIPC.swift'),
      contains('"start_requires_app": 14,'),
    );
    expect(
      _body(
        _source('$runner/TunnelState.swift'),
        'static func unrequestedEnd(',
      ),
      contains(
        'where error.code == "start_requires_app": return ("idle", error.code)',
      ),
    );
    // TunnelMonitoringTests.startFromSettings checks both native paths,
    // the absence of an owner, and exactly one notice across relaunches.
    final state = VpnRuntimeState.fromWire(const {
      'status': 'idle',
      'message_code': 'start_requires_app',
    });
    expect(state.isStartLeftToApp, isTrue);
    expect(state.protocol, isNull);
    expect(state.isReconnecting, isFalse);
    expect(
      const VpnRuntimeState(phase: VpnRuntimePhase.idle).isStartLeftToApp,
      isFalse,
    );
    expect(
      const VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        messageCode: 'start_requires_app',
      ).isStartLeftToApp,
      isFalse,
    );
  });

  // ios/engine/xray_patched_test.go fills a queue of its own: it tests the
  // option, not that the relay uses it.
  test('the Stealth relay bounds the buffers of its upload queue', () {
    final patch = _source('ios/engine/xray-ios.patch');
    final worker = _body(
      patch,
      '+++ b/app/proxyman/inbound/worker.go\n',
      end: '\n--- a/',
    );
    final queues = worker
        .split('\n')
        .where((line) => line.startsWith('+') && line.contains('pipe.New('));
    expect(queues, hasLength(1));
    expect(queues.single, contains('pipe.WithBufferLimit(256)'));
  });

  test('erasing an identity waits for its turn behind a connection', () {
    final call = _body(
      _source('$runner/TunnelIdentities.swift'),
      'func performProfileCall(',
    );
    expect(call, isNot(contains('supersede')));
    expect(call, contains('queue.async {'));
  });
}
