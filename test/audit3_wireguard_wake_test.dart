import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _source(String path) => File(path).readAsStringSync();

void main() {
  test('the WireGuard family rebinds on wake after a change of network or an unanswered solicitation', () {
    final provider = _source(
      'ios/PacketTunnel/Core/PacketTunnelProvider.swift',
    );
    final start = provider.indexOf('override func wake()');
    expect(start, greaterThanOrEqualTo(0));
    final wake = provider.substring(start, provider.indexOf('\n    }\n', start));
    expect(
      wake,
      contains('if wireGuard.pathDidChange(wake: true) { recoverPath() }'),
    );
    expect(wake, isNot(contains('for controller in controllers')));
    expect(
      provider,
      contains(
        'if self.wireGuard.pathDidChange(wake: false) { self.recoverPath() }',
      ),
    );
    final controller = _source(
      'ios/PacketTunnel/WireGuard/WireGuardController.swift',
    );
    final decisionStart = controller.indexOf('func pathDidChange(wake: Bool)');
    expect(decisionStart, greaterThanOrEqualTo(0));
    final decision = controller.substring(
      decisionStart,
      controller.indexOf('\n    }\n', decisionStart),
    );
    // The path is read under the lock, then the filter decides.
    final locked = decision.indexOf('lock.lock()');
    final read = decision.indexOf('let path = services.currentPath()');
    final decided = decision.indexOf(
      'let moved = pathFilter.shouldRebind(path, wake: wake)',
    );
    final unlocked = decision.indexOf('lock.unlock()');
    expect(locked, greaterThanOrEqualTo(0));
    expect(read, greaterThan(locked));
    expect(decided, greaterThan(read));
    expect(unlocked, greaterThan(decided));
    expect(decision, contains('FuzeEngine.pathChanged(handle)'));
    // A same-network wake solicits tunnel traffic without a rebind, and
    // starts the wake check under the same lock.
    final event = decision.indexOf(
      'wakeCheck.pathEvent(wake: wake, moved: moved, satisfied: path.satisfied)',
    );
    expect(event, greaterThan(decided));
    expect(unlocked, greaterThan(event));
    expect(decision, contains('} else if let token = token {'));
    expect(
      decision,
      contains(
        'self?.solicitAfterWake(handle, generation: expected, token: token)',
      ),
    );
    expect(controller, isNot(contains('shows in the peer counters soon')));
    // The counters are read before the solicitation leaves; the window
    // opens once it was sent, and never during a recovery in progress.
    final solicitStart = controller.indexOf('private func solicitAfterWake(');
    expect(solicitStart, greaterThanOrEqualTo(0));
    final solicitation = controller.substring(
      solicitStart,
      controller.indexOf('\n    }\n', solicitStart),
    );
    final recovering = solicitation.indexOf('!services.isRecovering()');
    final sampled = solicitation.indexOf('FuzeEngine.status(handle)');
    final sent = solicitation.indexOf('FuzeEngine.solicit(handle)');
    final armed = solicitation.indexOf('wakeCheck.arm(token');
    expect(recovering, greaterThanOrEqualTo(0));
    expect(sampled, greaterThan(recovering));
    expect(sent, greaterThan(sampled));
    expect(armed, greaterThan(sent));
    expect(solicitation, contains('activePeer.isActive'));
    expect(
      _source('ios/PacketTunnel/WireGuard/WireGuardPeerHealth.swift'),
      contains('static let windowMs: UInt64 = 6_000'),
    );
    // Counters left still for the whole window rebind and restart the
    // recovery; sleep and every stop cancel the window.
    final tickStart = controller.indexOf('private func runtimeTick()');
    expect(tickStart, greaterThanOrEqualTo(0));
    final tick = controller.substring(
      tickStart,
      controller.indexOf('\n    }\n', tickStart),
    );
    expect(
      tick,
      contains('if wakeCheck.observe(stats, nowMs: now) == .unanswered {'),
    );
    expect(tick, contains('if rebind && !services.isRecovering() {'));
    expect(tick, contains('FuzeEngine.pathChanged(handle)'));
    expect(tick, contains('services.recoverPath()'));
    final sleepStart = controller.indexOf('func systemWillSleep(');
    final sleep = controller.substring(
      sleepStart,
      controller.indexOf('\n    }\n', sleepStart),
    );
    expect(sleep, contains('wakeCheck.cancel()'));
    final takeStart = controller.indexOf('private func takeEnginesLocked()');
    final take = controller.substring(
      takeStart,
      controller.indexOf('\n    }\n', takeStart),
    );
    expect(take, contains('wakeCheck.cancel()'));
    expect(
      provider,
      contains('recoverPath: { [unowned self] in self.recoverPath() }'),
    );
    expect(
      provider,
      contains('isRecovering: { [unowned self] in self.isRecovering }'),
    );
    expect(provider, contains('return recoveringOwner != nil'));
    final connect = _source(
      'ios/PacketTunnel/WireGuard/WireGuardConnect.swift',
    );
    expect('pathFilter.reset(startPath)'.allMatches(connect).length, 2);
    final tests = _source('tools/tests/PacketTunnelTests.swift');
    expect(tests, contains('engineRebind()'));
    expect(tests, contains('wakeCheck()'));
    expect(
      _source('tools/tests/packet-tunnel.sh'),
      contains('WireGuardPeerHealth}.swift'),
    );
  });

  test('the AmneziaWG check of the Go engine ends with the startup window', () {
    final tunnel = _source('ios/engine/tunnel.go');
    expect(tunnel, contains('var probeWindow = 25 * time.Second'));
    final probe = tunnel.substring(
      tunnel.indexOf('if config.kind == kindAmneziaWG {'),
      tunnel.indexOf('go t.watchPaths(resolved)'),
    );
    expect(probe, contains('context.WithTimeout(lifetime, probeWindow)'));
    expect(probe, contains('defer cancel()'));
    expect(probe, contains('runProbe(ctx, ifIndex, addresses, resolvers)'));
    expect(probe, isNot(contains('context.WithCancel(')));
  });
}
