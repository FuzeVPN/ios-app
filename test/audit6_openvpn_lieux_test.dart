import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The cases of the controller are in support/audit6_openvpn_lieux_cases.dart.
void main() {
  test('iOS keeps the application running between a stop and the next '
      'connection', () {
    final source = File(
      'ios/Runner/Platform/PlatformModule.swift',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final start = source.indexOf('case "setAppRequest":');
    expect(start, greaterThan(0));
    final handler = source.substring(
      start,
      source.indexOf('case "', start + 6),
    );
    final previous = handler.indexOf('appRequest?.end()');
    final next = handler.indexOf(
      'appRequest = pending ? TunnelBackgroundActivity(',
    );
    expect(handler, contains('let pending = try call.bool("pending")'));
    expect(previous, greaterThan(0));
    // The previous period is given back, whatever the new one is.
    expect(next, greaterThan(previous));
    expect(handler, contains(': nil'));
    expect(
      source,
      contains('private var appRequest: TunnelBackgroundActivity?'),
    );
    // Every call reaches it on the main queue.
    expect(
      source,
      contains(
        'private func handle(_ call: BridgeCall, _ reply: BridgeReply) {\n'
        '        DispatchQueue.main.async { [self] in',
      ),
    );
  });
}
