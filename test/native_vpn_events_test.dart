// SPDX-License-Identifier: MPL-2.0
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = EventChannel('test.vpn.states');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late NativeVpnBridge bridge;
  late MockStreamHandlerEventSink native;
  late List<String> commands;
  late String phase;

  setUp(() {
    bridge = NativeVpnBridge(events: channel);
    commands = [];
    phase = 'idle';
    messenger.setMockStreamHandler(
      channel,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          commands.add('listen');
          native = sink;
          sink.success({'status': phase});
        },
        onCancel: (_) => commands.add('cancel'),
      ),
    );
  });
  tearDown(() => messenger.setMockStreamHandler(channel, null));

  group('VPN state channel', () {
    test('an immediate replacement gets a fresh snapshot every time', () async {
      expect(bridge.states.isBroadcast, isTrue);
      expect(commands, isEmpty);
      final seen = <String>[];
      final stops = <Future<void>>[];
      for (final state in ['idle', 'connecting', 'connected', 'idle']) {
        phase = state;
        final listener = bridge.states.listen((s) => seen.add(s.phase.name));
        await pumpEventQueue();
        // A controller's synchronous dispose cannot await cancellation.
        stops.add(listener.cancel());
      }
      await Future.wait(stops);
      await pumpEventQueue();
      expect(seen, ['idle', 'connecting', 'connected', 'idle']);
      expect(commands, [
        for (var i = 0; i < 4; i++) ...['listen', 'cancel'],
      ]);
    });

    test('a paused subscriber retains errors and the next sample', () async {
      final a = <VpnRuntimeState>[];
      final b = <VpnRuntimeState>[];
      final first = bridge.states.listen(a.add);
      await pumpEventQueue();
      final second = bridge.states.listen(b.add)..pause();
      native.error(code: 'transient');
      native.success({'status': 'connected'});
      await pumpEventQueue();
      expect(a.map((s) => s.phase), [
        VpnRuntimePhase.idle,
        VpnRuntimePhase.error,
        VpnRuntimePhase.connected,
      ]);
      expect(a[1].messageCode, 'native_bridge_unavailable');
      expect(b, isEmpty);
      await first.cancel();
      expect(commands, ['listen']);
      second.resume();
      await pumpEventQueue();
      expect(b.map((s) => s.phase), [
        VpnRuntimePhase.error,
        VpnRuntimePhase.connected,
      ]);
      expect(b.first.messageCode, 'native_bridge_unavailable');
      await second.cancel();
      await second.cancel();
      await pumpEventQueue();
      expect(commands, ['listen', 'cancel']);
    });
  });
}
