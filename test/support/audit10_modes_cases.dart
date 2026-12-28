part of '../app_controller_test.dart';

void audit10Modes() {
  const wg = VpnProtocol.wireGuard;
  const awg = VpnProtocol.amneziaWg;
  const device = 'device-current';
  const account = 'user-a';
  const target = 'frankfurt-01';
  group('audit10 modes', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });
    for (final hold in [false, true]) {
      test('AmneziaWG prêt pendant attente Furtif $hold', () async {
        final gate = Completer<void>();
        final entries = Completer<Object>();
        final h = await _preparedHarness(
          preference: ProtocolPreference.amneziaWg,
          prepare: (api, tunnel) {
            api.hooks['attachAmneziaProfile'] = () => gate.future;
            if (hold) api.entriesAnswers.add(entries.future);
          },
        );
        expect(h.api.attachedAmnezia, hasLength(1));
        expect(h.api.entriesRequests, hasLength(1));
        final tap = h.controller.connect();
        await pumpEventQueue();
        expect(h.controller.isConnecting, true);
        gate.complete();
        await pumpEventQueue(times: 60);
        final cached = h.tunnel.cachedKeys.containsKey((
          account,
          device,
          target,
          awg,
        ));
        final before = h.tunnel.starts.toList();
        entries.complete(_stealthEntriesFor(device));
        await tap;
        expect(cached, true);
        expect(h.tunnel.starts, [
          (account, device, target, ProtocolPreference.amneziaWg),
        ]);
        expect(before, h.tunnel.starts);
      });
      test('Furtif prêt pendant activation AmneziaWG $hold', () async {
        final gate = Completer<void>();
        final entries = Completer<Object>();
        final h = await _preparedHarness(
          preference: ProtocolPreference.stealth,
          prepare: (api, tunnel) {
            if (hold) api.hooks['attachAmneziaProfile'] = () => gate.future;
            api.entriesAnswers.add(entries.future);
          },
        );
        expect(h.api.attachedAmnezia, hasLength(1));
        expect(h.api.entriesRequests, hasLength(1));
        final tap = h.controller.connect();
        await pumpEventQueue();
        expect(h.controller.isConnecting, true);
        entries.complete(_stealthEntriesFor(device));
        await pumpEventQueue(times: 60);
        final cached = h.tunnel.cache;
        final before = h.tunnel.starts.toList();
        gate.complete();
        await tap;
        expect(cached, isNotNull);
        expect(h.tunnel.starts, [
          (account, device, target, ProtocolPreference.stealth),
        ]);
        expect(before, h.tunnel.starts);
      });
    }
    for (final stale in [
      'same',
      'removed',
      'expired',
      'withdrawn',
      'awg-removed',
      'moved',
    ]) {
      test('AmneziaWG 202 puis état $stale', () async {
        final h = await _preparedHarness(
          profile: const UserProfile(userId: account, identityKind: 'guest'),
          preference: ProtocolPreference.amneziaWg,
          prepare: (api, tunnel) {
            api.enrolmentFailure = const ApiException(
              statusCode: 500,
              errorCode: 'server_error',
            );
          },
        );
        expect(
          h.tunnel.cachedKeys.containsKey((account, device, target, wg)),
          true,
        );
        expect(
          h.tunnel.cachedKeys.containsKey((account, device, target, awg)),
          false,
        );
        expect(h.api.attachedAmnezia, hasLength(1));
        final gate = Completer<void>();
        h.api.enrolmentFailure = null;
        h.api.enrolmentResult = _amneziaProfile(activating: true);
        h.api.hooks['getAmneziaProfile'] = () => gate.future;
        final tap = h.controller.connect();
        await pumpEventQueue(times: 50);
        expect(h.api.readAmnezia, hasLength(1));
        // The server has issued the 200 before the later refresh.
        h.api.readResult = _amneziaProfile();
        if (stale == 'moved') {
          h.api.profiles.remove(awg);
          h.api.locationsResult = [_frankfurt02, _amneziaLocation()];
          h.api.updateDevices();
          await h.controller.refreshDevices();
          expect(h.controller.currentDevice?.location?.id, _frankfurt02.id);
        } else if (stale == 'awg-removed') {
          h.api.profiles.remove(awg);
          h.api.updateDevices();
          await h.controller.refreshDevices();
          expect(h.controller.currentDeviceId, device);
          expect(h.controller.hasAmneziaProfile, false);
        } else if (stale == 'removed') {
          h.api.profiles.clear();
          h.api.updateDevices();
          await h.controller.refreshDevices();
          expect(h.controller.currentDevice, isNull);
        } else if (stale == 'expired') {
          h.api.profilesByToken['session-a'] = const UserProfile(
            userId: account,
            identityKind: 'guest',
            canUseVpn: false,
          );
          h.controller.onAppPaused();
          await h.controller.onAppResumed();
          expect(h.controller.profile?.canUseVpn, false);
        } else if (stale == 'withdrawn') {
          h.api.locationsResult = [
            _amneziaLocation(compatible: false),
            _frankfurt02,
          ];
          await h.controller.refreshLocations();
          expect(h.controller.amneziaProposable, false);
        }
        gate.complete();
        await tap;
        await pumpEventQueue();
        expect((
          h.tunnel.cachedKeys.containsKey((account, device, target, awg)),
          h.tunnel.amneziaConnections.length,
        ), stale == 'same' ? (true, 1) : (false, 0));
      });
    }
  });
}
