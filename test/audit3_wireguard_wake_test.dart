import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _source(String path) => File(path).readAsStringSync();

void main() {
  test('the WireGuard family rebinds on wake only after a change of network', () {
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
    // A same-network wake solicits tunnel traffic without a rebind.
    expect(decision, contains('} else if wake && path.satisfied {'));
    expect(
      decision,
      contains('runtimeQueue.async { FuzeEngine.solicit(handle) }'),
    );
    final connect = _source(
      'ios/PacketTunnel/WireGuard/WireGuardConnect.swift',
    );
    expect('pathFilter.reset(startPath)'.allMatches(connect).length, 2);
    expect(
      _source('tools/tests/PacketTunnelTests.swift'),
      contains('engineRebind()'),
    );
  });

  test('the AmneziaWG check of the Go engine ends with the startup window', () {
    final tunnel = _source('ios/engine/tunnel.go');
    expect(tunnel, contains('var probeWindow = 25 * time.Second'));
    expect(
      tunnel,
      contains('context.WithTimeout(context.Background(), probeWindow)'),
    );
    expect(tunnel, isNot(contains('context.WithCancel(context.Background())')));
  });
}
