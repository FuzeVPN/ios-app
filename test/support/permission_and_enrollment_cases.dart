part of '../app_controller_test.dart';

class _DisclosureTunnel extends _FakeTunnel {
  _DisclosureTunnel(this.bridge);
  final NativeVpnBridge bridge;

  @override
  Future<bool> requestVpnPermission() => bridge.requestVpnPermission();
}

class _DuringRegistrationMark extends _HandsetTunnel {
  _DuringRegistrationMark(super.handset, super.cloud);
  Future<void> Function()? afterMark;

  @override
  Future<void> rememberWireGuardRegistration({
    required String accountId,
    required String publicKey,
    required Location location,
  }) async {
    await super.rememberWireGuardRegistration(
      accountId: accountId,
      publicKey: publicKey,
      location: location,
    );
    final pending = afterMark;
    afterMark = null;
    await pending?.call();
  }
}

void permissionAndEnrollmentTests() {
  group('Permission and enrolment', () {
    const channel = MethodChannel('test/permission-and-enrollment');
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
    });

    for (final accepted in [false, true]) {
      test(
        'sign-out retires a disclosure before native stop ($accepted)',
        () async {
          final status = Completer<void>();
          final calls = <String>[];
          messenger.setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'getVpnDisclosureStatus') {
              await status.future;
              return {'accepted': accepted, 'android_permission': false};
            }
            return true;
          });
          final bridge = NativeVpnBridge(
            channel: channel,
            confirmVpnUse: () async {
              calls.add('dialog');
              return true;
            },
          );
          final h = await _signedInHarness(
            withTunnel: _DisclosureTunnel(bridge),
          );
          addTearDown(h.close);
          h.store.clearEntered = Completer<void>();
          h.store.clearRelease = Completer<void>();
          final connection = h.controller.connect();
          await pumpEventQueue();
          expect(calls, ['getVpnDisclosureStatus']);
          final ending = h.controller.signOut();
          await h.store.clearEntered!.future;
          status.complete();
          await connection;
          h.store.clearRelease!.complete();
          await ending;
          expect(calls, ['getVpnDisclosureStatus']);
          expect(h.tunnel.wireGuardConnections, isEmpty);
        },
      );
    }

    test(
      'late dialog acceptance cannot authorize or clear a new tap',
      () async {
        final oldDialog = Completer<bool>();
        final newStatus = Completer<void>();
        var reads = 0;
        var prompts = 0;
        final permissions = <Object?>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getVpnDisclosureStatus':
              reads++;
              if (reads > 1) await newStatus.future;
              return {'accepted': reads > 1, 'android_permission': false};
            case 'disconnectByUser':
              return null;
            case 'requestVpnPermission':
              permissions.add(call.arguments);
              return true;
            default:
              throw StateError(call.method);
          }
        });
        final bridge = NativeVpnBridge(
          channel: channel,
          confirmVpnUse: () {
            prompts++;
            return oldDialog.future;
          },
        );
        final old = expectLater(
          bridge.requestVpnPermission(),
          throwsA(isA<VpnDisclosureCancelled>()),
        );
        await pumpEventQueue();
        expect(prompts, 1);
        await bridge.disconnectByUser();
        final next = bridge.requestVpnPermission();
        await pumpEventQueue();
        expect(reads, 2);
        oldDialog.complete(true);
        await old;
        expect(permissions, isEmpty);
        expect(bridge.requestVpnPermission(), same(next));
        newStatus.complete();
        expect(await next, isTrue);
        expect(prompts, 1);
        expect(permissions, [null]);
      },
    );

    test(
      'a local 503 after marking restores the last unanswered node',
      () async {
        final cloud = _Cloud()..limit = 2;
        final handset = _Handset();
        final tunnel = _DuringRegistrationMark(handset, cloud);
        final api = _CloudApi(cloud)
          ..profilesByToken['session-a'] = _profile('user-a')
          ..locationsResult = [_frankfurt, _frankfurt02];
        final controller = _controller(
          api: api,
          store: _HandsetStore(handset)..storedSession = _session('session-a'),
          preferences: _FakePreferences()
            ..selectedLocation = _frankfurt02.id
            ..selectedProtocol = ProtocolPreference.wireGuard.storageValue,
          tunnel: tunnel,
        );
        final first = Completer<void>();
        addTearDown(() async {
          if (!first.isCompleted) first.complete();
          controller.dispose();
          await tunnel.close();
        });
        cloud.beforeRequest['register'] = () async {
          await first.future;
          throw const ApiException(
            statusCode: 503,
            errorCode: 'api_error',
            retryAfterSeconds: 60,
          );
        };
        await controller.initialize();
        await pumpEventQueue();
        String? marker() => handset.firstRegistrations['user-a']?.$2.id;
        expect(marker(), _frankfurt02.id);

        // Replacement identity while the old key still awaits its response.
        // The new key has its own queue. Its first POST to A loses the reply.
        handset.wireGuardKey = handset.newKey('wireguard');
        cloud.afterRequest['register'] = () async =>
            throw const ApiNetworkException(stage: 'http');
        await controller.changeLocationAndConnect(_frankfurt);
        expect(marker(), _frankfurt.id);
        expect(cloud.only.location, _frankfurt.id);

        // B's old 503 arrives between the new mark and the actual HTTP call.
        var marked = false;
        tunnel.afterMark = () async {
          marked = true;
          expect(marker(), _frankfurt02.id);
          first.complete();
          await pumpEventQueue();
        };
        await controller.changeLocationAndConnect(_frankfurt02);
        expect(marked, isTrue);
        expect(marker(), _frankfurt.id);
        expect(cloud.count('register'), 1);
        expect(cloud.only.location, _frankfurt.id);
        expect(tunnel.starts, isEmpty);
      },
    );

    const limited = ApiException(statusCode: 429, errorCode: 'rate_limited');
    test('a valid prepared profile needs no enrolment during a 429', () async {
      final h = await _preparedHarness(
        preference: ProtocolPreference.wireGuard,
        prepare: (api, _) => api.enrolmentFailure = limited,
      );
      expect(h.api.attachedAmnezia, hasLength(1));
      expect(h.api.registerDeviceCalls, hasLength(1));
      await h.controller.connect();
      expect(h.tunnel.starts.single.$4, ProtocolPreference.wireGuard);
      expect(h.api.registerDeviceCalls, hasLength(1));
      expect(h.api.attachedAmnezia, hasLength(1));
    });

    for (final (status, target, minutes) in [
      (429, ProtocolPreference.wireGuard, 8),
      (429, ProtocolPreference.openVpn, 8),
      (429, ProtocolPreference.openVpn, 60),
      (429, ProtocolPreference.amneziaWg, 60),
      (503, ProtocolPreference.openVpn, 8),
    ]) {
      test(
        'profile move under $status for ${target.name}, $minutes min',
        () async {
          final h = await _moveHarness(
            _MoveApi(
              openVpnExpiresAt: DateTime.now().add(Duration(minutes: minutes)),
            ),
            profiles: VpnProtocol.values.toSet(),
            preference: ProtocolPreference.wireGuard,
          );
          final api = h.api;
          final controller = h.controller;
          await controller.selectLocation(_frankfurt02);
          api.attachWireGuardFailures.add(
            ApiException(
              statusCode: status,
              errorCode: status == 429 ? 'rate_limited' : 'node_unavailable',
              retryAfterSeconds: 120,
            ),
          );
          await controller.connect();
          expect(api.attachedWireGuard, hasLength(1));
          expect(api.profiles, VpnProtocol.values.toSet());
          expect(api.revokedAmnezia, isEmpty);
          expect(api.revokeOpenVpnProfileIds, isEmpty);
          expect(h.tunnel.wireGuardConnections, isEmpty);

          // A short-lived certificate would be revoked before enrolment.
          // A longer one would cause a migration of the existing device.
          await controller.selectProtocolPreference(target);
          await controller.changeLocationAndConnect(_frankfurt);
          if (status == 503) {
            expect(api.location, _frankfurt.id);
            expect(h.tunnel.openVpnConnections, hasLength(1));
            return;
          }
          expect(controller.notice?.arguments['code'], 'rate_limited');
          expect(api.registerDeviceCalls, isEmpty);
          expect(api.startMigrationCalls, isEmpty);
          expect(api.location, _frankfurt02.id);
          expect(h.tunnel.wireGuardConnections, isEmpty);
          expect(h.tunnel.openVpnConnections, isEmpty);
          expect(h.tunnel.amneziaConnections, isEmpty);
          expect(api.revokedAmnezia, isEmpty);
          expect(api.revokeOpenVpnProfileIds, isEmpty);
          expect(api.profiles, VpnProtocol.values.toSet());
        },
      );
    }

    test('a 429 without a delay follows the account across sign-ins', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.api.registerDeviceFailures.add(limited);
      await h.controller.connect();
      expect(h.api.registerDeviceCalls, hasLength(1));
      await h.controller.signOut();
      h.api.loginResult = _session('new-token');
      h.api.profilesByToken['new-token'] = _profile('user-a');
      h.tunnel.wireGuardPublicKey = 'another-public-key';
      expect(
        await h.controller.signIn(email: 'a@example.test', password: 'fixture'),
        isTrue,
      );
      await h.controller.connect();
      expect(h.api.registerDeviceCalls, hasLength(1));
      expect(h.controller.notice?.messageKey, 'notice.tryAgainLater');
      expect(h.tunnel.wireGuardConnections, isEmpty);
      await h.controller.signOut();
      h.api.loginResult = _session('session-b');
      h.api.profilesByToken['session-b'] = _profile('user-b');
      expect(
        await h.controller.signIn(email: 'b@example.test', password: 'fixture'),
        isTrue,
      );
      await h.controller.connect();
      expect(h.api.registerDeviceCalls.map((call) => call.token), [
        'session-a',
        'session-b',
      ]);
      expect(h.tunnel.wireGuardConnections.single.accountId, 'user-b');
    });

    test(
      'an early tap shows the remaining delay without prolonging it',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.api.registerDeviceFailures.add(
          const ApiException(
            statusCode: 429,
            errorCode: 'rate_limited',
            retryAfterSeconds: 2,
          ),
        );
        await h.controller.connect();
        expect(h.controller.notice?.arguments['seconds'], 2);
        await Future<void>.delayed(const Duration(milliseconds: 1050));
        await h.controller.connect();
        expect(h.api.registerDeviceCalls, hasLength(1));
        expect(h.controller.notice?.arguments['seconds'], 1);
        await Future<void>.delayed(const Duration(seconds: 1));
        await h.controller.connect();
        expect(h.api.registerDeviceCalls, hasLength(2));
        expect(h.tunnel.wireGuardConnections, hasLength(1));
      },
    );

    test('AmneziaWG and WireGuard share the device enrolment quota', () async {
      final h = await _amneziaHarness(profiles: {VpnProtocol.wireGuard});
      h.api.enrolmentFailure = limited;
      await h.controller.connect();
      expect(h.api.attachedAmnezia, hasLength(1));
      await h.controller.selectProtocol(VpnProtocol.wireGuard);
      await h.controller.connect();
      expect(h.controller.notice?.messageKey, 'notice.tryAgainLater');
      expect(h.api.attachedWireGuard, isEmpty);
      expect(h.api.registerDeviceCalls, isEmpty);
      expect(h.tunnel.wireGuardConnections, isEmpty);
    });
  });
}
