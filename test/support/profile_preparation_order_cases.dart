part of '../app_controller_test.dart';

void profilePreparationOrderTests() {
  const account = 'user-a';
  const device = 'device-current';
  const node = 'frankfurt-01';
  const amnezia = ProtocolPreference.amneziaWg;
  const stealth = ProtocolPreference.stealth;
  const awgSlot = (account, device, node, VpnProtocol.amneziaWg);
  const wgSlot = (account, device, node, VpnProtocol.wireGuard);
  const timeout = ApiNetworkException(code: 'network_timeout', stage: 'http');

  group('Preparation isolation', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });

    for (final change in ['removed', 'incompatible', 'omitted', 'offline']) {
      test('AmneziaWG cache write overlaps a refresh ($change)', () async {
        final h = await _preparedHarness(
          preference: amnezia,
          prepare: (api, _) => api.enrolmentFailure = const ApiException(
            statusCode: 500,
            errorCode: 'server_error',
          ),
        );
        final write = Completer<void>();
        final entered = Completer<void>();
        h.tunnel.hooks['cacheAmneziaProfile'] = () {
          entered.complete();
          return write.future;
        };
        h.api
          ..enrolmentFailure = null
          ..enrolmentResult = _amneziaProfile(activating: true);
        final tap = h.controller.connect();
        await pumpEventQueue();
        expect(entered.isCompleted, isTrue);
        expect(h.api.readAmnezia, hasLength(1));
        expect(h.tunnel.cachedKeys.containsKey(awgSlot), isFalse);
        switch (change) {
          case 'removed':
            h.api.profiles.remove(VpnProtocol.amneziaWg);
            h.api.updateDevices();
            await h.controller.refreshDevices();
          case 'incompatible':
            h.api.locationsResult = [_amneziaLocation(compatible: false)];
            await h.controller.refreshLocations();
          case 'omitted':
            h.api.locationsResult = [_frankfurt02];
            await h.controller.refreshLocations();
          case 'offline':
            h.api.listDevicesFailure = timeout;
            await h.controller.refreshDevices();
        }
        write.complete();
        await tap;
        final valid = change == 'omitted' || change == 'offline';
        expect(h.tunnel.cachedKeys.containsKey(awgSlot), valid);
        expect(h.tunnel.cachedKeys.containsKey(wgSlot), isTrue);
        expect(h.tunnel.amneziaConnections, hasLength(valid ? 1 : 0));
        expect(h.tunnel.starts, isEmpty);
        if (!valid) expect(h.controller.notice, isNotNull);
      });
    }

    test('a removed profile cannot be reattached after permission', () async {
      final h = await _amneziaHarness(
        profiles: {VpnProtocol.wireGuard, VpnProtocol.amneziaWg},
      );
      final grant = Completer<void>();
      h.tunnel.hooks['requestVpnPermission'] = () => grant.future;
      final tap = h.controller.connect();
      await pumpEventQueue();
      expect(h.controller.hasAmneziaProfile, isTrue);
      h.api.profiles.remove(VpnProtocol.amneziaWg);
      h.api.updateDevices();
      await h.controller.refreshDevices();
      grant.complete();
      await tap;
      expect(h.tunnel.permissionCalls, 1);
      expect(h.api.attachedAmnezia, isEmpty);
      expect(h.tunnel.amneziaConnections, isEmpty);
      expect(h.controller.hasAmneziaProfile, isFalse);
      expect(h.controller.notice, isNotNull);
    });

    for (final removeDevice in [false, true]) {
      test(
        'a waiting tap explains a withdrawn 202 (device=$removeDevice)',
        () async {
          final gate = Completer<void>();
          final h = await _preparedHarness(
            preference: amnezia,
            prepare: (api, _) {
              api.enrolmentResult = _amneziaProfile(activating: true);
              api.hooks['getAmneziaProfile'] = () => gate.future;
            },
          );
          final tap = h.controller.connect();
          await pumpEventQueue();
          expect(h.api.readAmnezia, hasLength(1));
          if (removeDevice) {
            h.api.profiles.clear();
          } else {
            h.api.profiles.remove(VpnProtocol.amneziaWg);
          }
          h.api.updateDevices();
          await h.controller.refreshDevices();
          gate.complete();
          await tap;
          await pumpEventQueue();
          expect(h.controller.notice, isNotNull);
          expect(h.tunnel.cachedKeys.containsKey(awgSlot), isFalse);
          expect(h.tunnel.starts, isEmpty);
          expect(h.tunnel.amneziaConnections, isEmpty);
          expect(h.api.attachedAmnezia, hasLength(1));
        },
      );
    }

    for (final mode in [stealth, amnezia]) {
      test(
        'cancelling $mode releases the tap and preserves both jobs',
        () async {
          final gate = Completer<void>();
          final entries = Completer<Object>();
          final h = await _preparedHarness(
            preference: mode,
            prepare: (api, _) {
              api.hooks['attachAmneziaProfile'] = () => gate.future;
              api.entriesAnswers.add(entries.future);
            },
          );
          var ended = false;
          final tap = h.controller.connect().whenComplete(() => ended = true);
          await pumpEventQueue();
          expect(h.controller.isConnecting, isTrue);
          await h.controller.cancelConnectionAttempt();
          await pumpEventQueue();
          final cancelledBeforeReply = ended;
          gate.complete();
          entries.complete(_stealthEntriesFor(device));
          await tap;
          await pumpEventQueue();
          expect(cancelledBeforeReply, isTrue);
          expect(h.tunnel.starts, isEmpty);
          expect(h.tunnel.amneziaConnections, isEmpty);
          expect(h.tunnel.permissionCalls, 0);
          await h.controller.connect();
          expect(h.tunnel.starts, [(account, device, node, mode)]);
          expect(h.api.attachedAmnezia, hasLength(1));
          expect(h.api.entriesRequests, [device]);
          expect(h.api.registerDeviceCalls, hasLength(1));
        },
      );

      for (final automatic in [false, true]) {
        final preference = automatic ? ProtocolPreference.automatic : mode;
        test(
          '$preference when $mode is first and the other times out',
          () async {
            final gate = Completer<void>();
            final entries = Completer<Object>();
            final h = await _preparedHarness(
              preference: preference,
              prepare: (api, _) {
                api.hooks['attachAmneziaProfile'] = () async {
                  await gate.future;
                  if (mode == stealth) throw timeout;
                };
                api.entriesAnswers.add(entries.future);
              },
            );
            final tap = h.controller.connect();
            await pumpEventQueue();
            if (mode == stealth) {
              entries.complete(_stealthEntriesFor(device));
            } else {
              gate.complete();
            }
            await pumpEventQueue();
            final early = h.tunnel.starts.toList();
            if (mode == stealth) {
              gate.complete();
            } else {
              entries.complete(timeout);
            }
            await tap;
            await pumpEventQueue();
            expect(h.tunnel.starts, [(account, device, node, preference)]);
            expect(early, automatic ? isEmpty : h.tunnel.starts);
            expect(h.controller.notice, isNull);
          },
        );
      }
    }

    test('a refused attachment releases the tap before Stealth ends', () async {
      final gate = Completer<void>();
      final entries = Completer<Object>();
      final h = await _preparedHarness(
        preference: amnezia,
        prepare: (api, _) {
          api.enrolmentFailure = const ApiException(
            statusCode: 429,
            errorCode: 'rate_limited',
            retryAfterSeconds: 30,
          );
          api.hooks['attachAmneziaProfile'] = () => gate.future;
          api.entriesAnswers.add(entries.future);
        },
      );
      final tap = h.controller.connect();
      await pumpEventQueue();
      gate.complete();
      await pumpEventQueue();
      final shown = h.controller.notice;
      final waiting = h.controller.isConnecting;
      entries.complete(_stealthEntriesFor(device));
      await tap;
      expect(waiting, isFalse);
      expect(shown, isNotNull);
      expect(h.api.attachedAmnezia, hasLength(1));
      expect(h.tunnel.starts, isEmpty);
      expect(h.tunnel.amneziaConnections, isEmpty);
    });
  });
}
