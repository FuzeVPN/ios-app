part of '../app_controller_test.dart';

// Each registration reaches the production /v1/devices HTTP client.
// HeldHttpRefusal supplies the same 429 and Retry-After: 300 to both calls.
class _Connexion10Api extends _CloudApi {
  _Connexion10Api(super.cloud, this.firstHeld);

  final bool firstHeld;
  final release = Completer<void>();
  final closed = Completer<void>();
  final events = <(String, String)>[];

  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) async {
    final held = HeldHttpRefusal(429);
    final client = ApiClient(
      transport: held.transport,
      baseUri: Uri.parse('https://fixture.invalid/'),
    );
    final response = client.registerDevice(
      token: token,
      name: name,
      publicKey: publicKey,
      locationId: locationId,
      requestIpv6: requestIpv6,
    );
    final Future<void> reading = () async {
      await pumpEventQueue();
      expect(held.requestsClosed, 1);
      expect(held.reading, isTrue);
      events.add((locationId, publicKey));
      if (!closed.isCompleted) closed.complete();
      if (firstHeld && events.length == 1) await release.future;
      await held.release();
    }();
    try {
      return await response;
    } on ApiFailure catch (error) {
      expect(error.statusCode, 429);
      expect(error.retryAfterSeconds, 300);
      rethrow;
    } finally {
      await reading;
    }
  }
}

class _Connexion10Disclosure extends _OfflineTunnel {
  _Connexion10Disclosure(this.bridge);
  final NativeVpnBridge bridge;
  @override
  Future<bool> requestVpnPermission() => bridge.requestVpnPermission();
  @override
  Future<void> disconnect() => bridge.disconnect();
}

void audit10Connexion() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('audit10 connexion', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });
    for (final disclosed in [true, false]) {
      for (final stop in [false, true]) {
        test('permission disclosed=$disclosed cancelled=$stop', () async {
          const channel = MethodChannel('test/audit10/connexion');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          final calls = <String>[];
          final status = Completer<void>();
          final allowStatus = Completer<void>();
          final stopping = Completer<void>();
          final allowStop = Completer<void>();
          messenger.setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            switch (call.method) {
              case 'getVpnDisclosureStatus':
                status.complete();
                await allowStatus.future;
                return {'accepted': disclosed, 'android_permission': false};
              case 'requestVpnPermission':
                return true;
              case 'disconnect':
                stopping.complete();
                await allowStop.future;
                return null;
              default:
                throw StateError(call.method);
            }
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          var dialogs = 0;
          final tunnel = _Connexion10Disclosure(
            NativeVpnBridge(
              channel: channel,
              confirmVpnUse: () async {
                dialogs++;
                return false;
              },
            ),
          );
          final h = await _restoredHarness(
            events: [],
            withTunnel: tunnel,
            withStore: _OfflineStore(),
            preferences: _FakePreferences()..selectedLocation = 'frankfurt-01',
            prepare: (api, _, _) {
              api.hooks['me'] = () async =>
                  throw const ApiNetworkException(stage: 'dns');
            },
          );
          addTearDown(h.close);
          expect(h.controller.offlinePreparedTarget, isNotNull);
          final attempt = h.controller.connectOfflinePrepared();
          await status.future.timeout(const Duration(seconds: 5));
          expect(h.controller.isConnecting, isTrue);
          expect(h.controller.presentedTunnelPhase, VpnRuntimePhase.preparing);
          // The Swift queue handles disclosure first. The stop advances
          // commands.current when received, before its work or reply.
          final cancelled = stop
              ? h.controller.requestUserDisconnect()
              : Future<void>.value();
          if (stop) {
            await stopping.future.timeout(const Duration(seconds: 5));
            expect(h.controller.isConnecting, isFalse);
            expect(h.controller.isDisconnecting, isTrue);
          }
          allowStatus.complete();
          await pumpEventQueue();
          allowStop.complete();
          await cancelled;
          await attempt;
          await pumpEventQueue();
          expect(tunnel.starts.length, !stop && disclosed ? 1 : 0);
          expect(
            (calls.join(','), dialogs),
            (
              [
                'getVpnDisclosureStatus',
                if (stop) 'disconnect',
                if (!stop && disclosed) 'requestVpnPermission',
              ].join(','),
              !stop && !disclosed ? 1 : 0,
            ),
            reason:
                'A cancelled action must neither request permission nor open a modal.',
          );
        });
      }
    }
    for (final arrangement in ['stay', 'after', 'during', 'foreground']) {
      test('429 initial order=$arrangement', () async {
        final app = _CloudApp(ProtocolPreference.wireGuard);
        final cloud = app.cloud;
        final api = _Connexion10Api(cloud, arrangement == 'during')
          ..profilesByToken['session-a'] = _profile('user-a')
          ..locationsResult = [_frankfurt, _frankfurt02];
        app.tunnel = _HandsetTunnel(app.handset, cloud);
        if (arrangement == 'foreground') {
          // Another device occupies the last slot at initial listing.
          cloud.create(_frankfurt.id).wireGuardKey = 'other-handset';
        }
        final controller = _controller(
          api: api,
          store: _HandsetStore(app.handset)
            ..storedSession = _session('session-a'),
          tunnel: app.tunnel,
          preferences: app.preferences,
        );
        app.controller = controller;
        addTearDown(() async {
          if (!api.release.isCompleted) api.release.complete();
          controller.dispose();
          await app.tunnel.close();
        });
        await controller.initialize();
        await app.settle();
        if (arrangement == 'foreground') {
          expect(api.events, isEmpty);
          cloud.removeElsewhere();
          await app.tap();
        }
        await api.closed.future.timeout(const Duration(seconds: 3));
        await app.settle();
        expect(api.events, hasLength(1));
        final elapsed = Stopwatch()..start();
        if (arrangement == 'stay' || arrangement == 'foreground') {
          await app.tap();
        } else {
          final change = controller.changeLocationAndConnect(_frankfurt02);
          await app.settle();
          if (arrangement == 'during') {
            expect(api.events, hasLength(1));
            api.release.complete();
          }
          await change;
          await app.settle();
        }
        expect(api.events.map((pair) => pair.$2).toSet(), hasLength(1));
        expect(app.tunnel.starts, isEmpty);
        expect(elapsed.elapsed, lessThan(const Duration(seconds: 300)));
        expect(
          api.events.map((pair) => pair.$1).toList(),
          [_frankfurt.id],
          reason:
              'One enrolment per account until the 300s deadline, same key, elapsed=${elapsed.elapsed}, notice=${controller.notice?.arguments}',
        );
      });
    }
  });
}
