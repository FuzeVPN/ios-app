import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final raw in [true, false]) {
    test('audit10 pont listeners release and reattach (raw=$raw)', () async {
      final channel = EventChannel('audit10.pont.events.$raw');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      String phase = 'idle';
      late MockStreamHandlerEventSink stream;
      messenger.setMockStreamHandler(
        channel,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            calls.add('listen');
            stream = sink;
            sink.success({'status': phase});
          },
          onCancel: (_) => calls.add('cancel'),
        ),
      );
      addTearDown(() => messenger.setMockStreamHandler(channel, null));
      final states = raw
          ? channel.receiveBroadcastStream().map(
              (data) => VpnRuntimeState.fromWire(
                (data as Map).cast<Object?, Object?>(),
              ),
            )
          : NativeVpnBridge(events: channel).states;
      final values = <String>[];
      final a = states.listen((s) => values.add('a/${s.phase.name}'));
      await pumpEventQueue();
      expect(values, ['a/idle']);
      final b = states.listen((s) => values.add('b/${s.phase.name}'));
      await a.cancel();
      await pumpEventQueue();
      expect(calls, ['listen']);
      phase = 'preparing';
      stream.success({'status': phase});
      await pumpEventQueue();
      expect(values, ['a/idle', 'b/preparing']);
      await b.cancel();
      await pumpEventQueue();
      phase = 'connected';
      final c = states.listen((s) => values.add('c/${s.phase.name}'));
      await pumpEventQueue();
      await c.cancel();
      await pumpEventQueue();
      expect(
        [calls, values],
        [
          ['listen', 'cancel', 'listen', 'cancel'],
          ['a/idle', 'b/preparing', 'c/connected'],
        ],
      );
    });
  }
}
