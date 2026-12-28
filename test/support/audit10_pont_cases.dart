part of '../app_controller_test.dart';

// The real controller and permission bridge share one method channel. The
// native queue receives a stop while it waits on loadAllFromPreferences.
// It replies to getVpnDisclosureStatus before processing the stop.
class _Pont10Tunnel extends _FakeTunnel {
  _Pont10Tunnel(this.bridge);
  final NativeVpnBridge bridge;

  @override
  Future<void> prepareTunnelRequest({required String accountId}) =>
      bridge.prepareTunnelRequest(accountId: accountId);

  @override
  Future<bool> requestVpnPermission() => bridge.requestVpnPermission();

  @override
  Future<void> disconnect() => bridge.disconnect();
}

void audit10Pont() {
  group('audit10 pont', () {
    for (final cancel in [false, true]) {
      for (final accepted in [false, true]) {
        test(
          'disclosure accepted=$accepted, stop while loading=$cancel',
          () async {
            TestWidgetsFlutterBinding.ensureInitialized();
            debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
            addTearDown(() => debugDefaultTargetPlatformOverride = null);
            const channel = MethodChannel('audit10.pont.permission');
            final methods = <String>[];
            final status = Completer<void>();
            final stop = Completer<void>();
            final messenger = TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger;
            messenger.setMockMethodCallHandler(channel, (call) async {
              methods.add(call.method);
              switch (call.method) {
                case 'prepareTunnelRequest':
                  return null;
                case 'getVpnDisclosureStatus':
                  await status.future;
                  return {'accepted': accepted, 'android_permission': false};
                case 'requestVpnPermission':
                  if (cancel) await stop.future;
                  return true;
                case 'disconnect':
                  await stop.future;
                  return null;
                default:
                  throw StateError(call.method);
              }
            });
            addTearDown(
              () => messenger.setMockMethodCallHandler(channel, null),
            );
            final bridge = NativeVpnBridge(
              channel: channel,
              confirmVpnUse: () async {
                methods.add('dialog');
                return false;
              },
            );
            final h = await _restoredHarness(
              events: [],
              withTunnel: _Pont10Tunnel(bridge),
            );
            addTearDown(h.close);
            h.api.deviceConfiguration = _wireGuardConfigurationFor(
              'device-current',
            );
            final connect = h.controller.connect();
            await pumpEventQueue();
            expect(methods, ['prepareTunnelRequest', 'getVpnDisclosureStatus']);
            expect(h.controller.canCancelConnectionAttempt, isTrue);
            final cancelled = cancel
                ? h.controller.cancelConnectionAttempt()
                : null;
            await pumpEventQueue();
            if (cancel) expect(methods.last, 'disconnect');
            status.complete();
            await pumpEventQueue();
            stop.complete();
            await cancelled;
            await connect;
            await pumpEventQueue();
            expect(h.controller.isConnecting, isFalse);
            expect(
              h.tunnel.wireGuardConnections.length,
              accepted && !cancel ? 1 : 0,
            );
            expect(methods, [
              'prepareTunnelRequest',
              'getVpnDisclosureStatus',
              if (cancel)
                'disconnect'
              else if (!accepted)
                'dialog'
              else
                'requestVpnPermission',
            ]);
          },
        );
      }
    }
  });
}
