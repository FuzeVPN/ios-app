part of '../app_controller_test.dart';

OpenVpnCertificateStatus _certificate(
  OpenVpnCertificatePhase phase,
  DateTime notAfter, {
  bool renewalPending = false,
}) => OpenVpnCertificateStatus(
  phase: phase,
  notAfter: notAfter,
  renewalPending: renewalPending,
);

const OpenVpnCertificateStatus _noCertificate = OpenVpnCertificateStatus(
  phase: OpenVpnCertificatePhase.missing,
  renewalPending: false,
);

/// A device's location as the account-device list sends it: identity and
/// label, never the protocol list, which only a catalogue row carries.
Location _listed(Location location) => Location(
  id: location.id,
  city: location.city,
  countryCode: location.countryCode,
  displayName: location.displayName,
);

/// A restored account whose device list names this device, as the API does
/// from the first refresh after its registration.
Future<_RestoredHarness> _certificateHarness({
  void Function(_FakeApi, _FakeSessionStore, _FakeTunnel)? prepare,
  Future<void> Function(Duration)? migrationDelay,
  _FakeTunnel? withTunnel,
}) => _restoredHarness(
  events: [],
  withTunnel: withTunnel,
  migrationDelay: migrationDelay,
  prepare: (api, store, tunnel) {
    api.deviceListResult = _devices(
      'device-current',
      location: _listed(_frankfurt),
    );
    prepare?.call(api, store, tunnel);
  },
);

Future<_RestoredHarness> _renewalHarness({
  required Future<void> Function(Duration) delay,
  bool connected = true,
  bool creation = false,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final h = await _certificateHarness(
    migrationDelay: delay,
    prepare: (api, store, tunnel) {
      api.deviceConfiguration = _wireGuardConfigurationFor('device-current');
      api.deviceListResult = _devices(
        'device-current',
        location: _listed(_frankfurt),
        openVpn: !creation,
      );
      api.openVpnActivation = _openVpnActivation('device-current');
      tunnel.openVpnCertificateStatus = creation
          ? _noCertificate
          : _certificate(
              OpenVpnCertificatePhase.expiring,
              DateTime.now().toUtc().add(const Duration(hours: 2)),
            );
    },
  );
  addTearDown(h.close);
  await h.controller.selectProtocol(VpnProtocol.openVpn);
  if (connected) h.tunnel.emitConnected(VpnProtocol.openVpn);
  await pumpEventQueue();
  expect(h.controller.selectedProtocol, VpnProtocol.openVpn);
  expect(h.controller.isConnected, connected);
  h.tunnel.hooks['connectOpenVpn'] = () async {
    h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
    h.tunnel.openVpnCertificateStatus = _certificate(
      OpenVpnCertificatePhase.valid,
      DateTime.now().toUtc().add(const Duration(days: 90)),
    );
    h.tunnel.emitConnected(VpnProtocol.openVpn);
  };
  return h;
}

Future<void> _resumeRenewal(_RestoredHarness h) async {
  h.controller.onAppPaused();
  await h.controller.onAppResumed();
  await pumpEventQueue();
  for (var i = 0; i < 200 && h.controller.isConnecting; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  await pumpEventQueue();
  expect(h.controller.isConnecting, isFalse);
}

/// OpenVPN certificates last 90 days. Connections and the native reconnections
/// renew one that is due: the connection options name no certificate and ask
/// nothing of the user.
void openVpnCertificateTests() {
  // Midday UTC: the same calendar day in every time zone of a test machine.
  final DateTime soon = DateTime.utc(2026, 11, 15, 12);
  final DateTime renewed = DateTime.utc(2027, 2, 13, 12);

  group('OpenVPN certificate lifetime', () {
    for (final matchingCsr in [true, false]) {
      test(
        matchingCsr
            ? 'audit7 first issuance lost until the server certificate expires'
            : 'audit7 first issuance cannot replace an unrelated profile',
        () async {
          final h = await _certificateHarness();
          addTearDown(h.close);
          h.api.deviceConfiguration = _wireGuardConfigurationFor(
            'device-current',
          );
          h.api.openVpnActivation = _openVpnActivation('device-current');
          h.tunnel.openVpnCertificateStatus = _noCertificate;
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          // The first creation was committed, but its response never arrived.
          // The original CSR still exists, with no pending renewal on this phone.
          h.api.createOpenVpnFailure = const ApiNetworkException(stage: 'http');
          await h.controller.connect();
          expect(h.api.createOpenVpnCalls, isNotEmpty);
          expect(h.tunnel.openVpnConnections, isEmpty);
          final original = h.api.createOpenVpnCalls.first.csrPem;
          h.api.csrRequests.clear();
          // The next connection after expiry still sees an active profile.
          // Its date alone does not establish that it belongs to our CSR.
          h.api.deviceListResult = DeviceList(
            limit: 2,
            devices: [
              VpnDevice(
                deviceId: 'device-current',
                name: 'FuzeVPN',
                location: _listed(_frankfurt),
                createdAt: null,
                profiles: [
                  const VpnProfile(
                    protocol: VpnProtocol.wireGuard,
                    status: 'active',
                  ),
                  VpnProfile(
                    protocol: VpnProtocol.openVpn,
                    status: 'active',
                    expiresAt: DateTime.now().toUtc().subtract(
                      const Duration(days: 1),
                    ),
                  ),
                ],
              ),
            ],
          );
          // The server can request a new CSR only after matching the stored
          // issuance and verifying expiry against the certificate itself.
          h.api.createOpenVpnFailure = ApiException(
            statusCode: 409,
            errorCode: matchingCsr
                ? 'openvpn_renewal_expired'
                : 'openvpn_profile_exists',
          );
          await h.controller.connect();
          if (!matchingCsr) {
            expect(h.api.csrRequests, [('createOpenVpnProfile', original)]);
            expect(h.tunnel.openVpnConnections, isEmpty);
            expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
            expect(h.tunnel.openVpnCsr, original);
            return;
          }
          expect(h.api.csrRequests, [
            ('createOpenVpnProfile', original),
            ('renewOpenVpnProfile', 'new-key-1-csr'),
          ]);
          expect(h.tunnel.openVpnCsrCalls.last.replacePending, isTrue);
          expect(h.tunnel.openVpnConnections, hasLength(1));
          expect(h.tunnel.openVpnConnections.single.renewal, isTrue);
        },
      );
    }

    test('a restored account publishes its stored certificate, and nothing '
        'without one', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) => tunnel.openVpnCertificateStatus =
            _certificate(OpenVpnCertificatePhase.valid, renewed),
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.openVpnCertificate?.notAfter, renewed);
      expect(h.controller.openVpnCertificate?.requiresRenewal, isFalse);
      expect(
        h.tunnel.certificateStatusReads,
        contains('user-a/device-current'),
      );

      final none = await _certificateHarness();
      addTearDown(none.close);
      await pumpEventQueue();
      expect(none.controller.openVpnCertificate, isNull);
      expect(none.controller.canRenewOpenVpnCertificate, isFalse);
    });

    test('a reconnection that renewed the certificate without the application '
        'is read again from the tunnel state', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) => tunnel.openVpnCertificateStatus =
            _certificate(OpenVpnCertificatePhase.expiring, soon),
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.openVpnCertificate?.requiresRenewal, isTrue);
      var notifications = 0;
      h.controller.addListener(() => notifications++);

      // What a recovery, a tile click or a system restore leaves behind.
      h.tunnel.openVpnCertificateStatus = _certificate(
        OpenVpnCertificatePhase.valid,
        renewed,
      );
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      expect(h.controller.openVpnCertificate?.notAfter, renewed);
      expect(h.controller.openVpnCertificate?.requiresRenewal, isFalse);
      expect(notifications, greaterThanOrEqualTo(2));

      // Counter samples of the same connected tunnel read nothing.
      final reads = h.tunnel.certificateStatusReads.length;
      h.tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.openVpn,
          receivedBytes: 4096,
          sentBytes: 512,
        ),
      );
      await pumpEventQueue();
      expect(h.tunnel.certificateStatusReads, hasLength(reads));
    });

    test('a failed read shows nothing and a late answer for another device is '
        'dropped', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) => tunnel.openVpnCertificateStatus =
            _certificate(OpenVpnCertificatePhase.valid, renewed),
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.openVpnCertificate, isNotNull);

      h.tunnel.hooks['getOpenVpnCertificateStatus'] = () async =>
          throw const NativeVpnException('secure_storage_read_failed');
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(h.controller.openVpnCertificate, isNull);
      expect(h.controller.notice, isNull);

      final answer = Completer<void>();
      h.tunnel.hooks['getOpenVpnCertificateStatus'] = () => answer.future;
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      h.controller.currentDeviceId = 'device-other';
      answer.complete();
      await pumpEventQueue();
      expect(h.controller.openVpnCertificate, isNull);
    });

    test('renewal is offered from a settled state only', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) => tunnel.openVpnCertificateStatus =
            _certificate(OpenVpnCertificatePhase.valid, renewed),
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.canRenewOpenVpnCertificate, isTrue);

      h.tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.openVpn,
        ),
      );
      await pumpEventQueue();
      expect(h.controller.canRenewOpenVpnCertificate, isFalse);

      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      expect(h.controller.canRenewOpenVpnCertificate, isTrue);

      h.tunnel.openVpnCertificateStatus = _noCertificate;
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(h.controller.openVpnCertificate, isNull);
      expect(h.controller.canRenewOpenVpnCertificate, isFalse);
    });

    test('a renewal uses the device location after a failed startup read, '
        'even when a different selection survived a restart', () async {
      final h = await _restoredHarness(
        events: [],
        preferences: _FakePreferences()
          ..selectedProtocol = 'openvpn'
          ..selectedLocation = _frankfurt02.id,
        prepare: (api, store, tunnel) {
          api.locationsResult = [_frankfurt, _frankfurt02];
          api.deviceListResult = _devices(
            'device-current',
            location: _listed(_frankfurt),
          );
          api.listDevicesFailure = const ApiNetworkException();
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.valid,
            renewed,
          );
        },
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      expect(h.controller.activeDeviceLocation, isNull);
      expect(h.controller.canRenewOpenVpnCertificate, isTrue);

      h.api.listDevicesFailure = null;
      await h.controller.renewOpenVpnProfile();
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.api.startMigrationCalls, isEmpty);
      expect(h.api.registerDeviceCalls, isEmpty);
      final sent = h.tunnel.openVpnConnections.single;
      expect(
        sent.activation.serverName,
        'frankfurt-01.openvpn.fuzevpn.internal',
      );
      expect(sent.location.id, _frankfurt.id);
      expect(sent.location.displayName, _frankfurt.displayName);
      expect(h.controller.activeDeviceLocation?.id, _frankfurt.id);
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
    });

    for (final cause in ['offline', 'missing', 'unsupported']) {
      test('a renewal keeps a live tunnel when the new device check '
          'fails ($cause)', () async {
        final h = await _certificateHarness(
          prepare: (api, store, tunnel) => tunnel.openVpnCertificateStatus =
              _certificate(OpenVpnCertificatePhase.valid, renewed),
        );
        addTearDown(h.close);
        h.tunnel.emitConnected(VpnProtocol.openVpn);
        await pumpEventQueue();
        expect(h.controller.canRenewOpenVpnCertificate, isTrue);
        if (cause == 'offline') {
          h.api.listDevicesFailure = const ApiNetworkException();
        } else if (cause == 'missing') {
          h.api.deviceListResult = _devices('another-device');
        } else {
          h.api.locationsResult = const [
            Location(
              id: 'frankfurt-01',
              city: 'Frankfurt',
              countryCode: 'DE',
              displayName: 'Frankfurt 1',
              supportedProtocols: {VpnProtocol.wireGuard},
            ),
          ];
        }

        await h.controller.renewOpenVpnProfile();
        expect(h.controller.notice, isNotNull);
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.isConnecting, isFalse);
        expect(h.tunnel.disconnectCalls, 0);
        expect(h.tunnel.openVpnCsrCalls, isEmpty);
        expect(h.api.renewOpenVpnCalls, 0);
        expect(h.tunnel.openVpnConnections, isEmpty);
      });
    }

    // The device list names the location without its protocols: reading them
    // there disabled the button as soon as the list included this device
    // (found on the Android 14 VM, 11/11/2026).
    test(
      'renewal stays offered once the device list names this device',
      () async {
        final h = await _certificateHarness(
          prepare: (api, store, tunnel) => tunnel.openVpnCertificateStatus =
              _certificate(OpenVpnCertificatePhase.valid, renewed),
        );
        addTearDown(h.close);
        await pumpEventQueue();
        expect(h.controller.activeDeviceLocation?.id, 'frankfurt-01');
        expect(h.controller.activeDeviceLocation?.supportedProtocols, isEmpty);
        expect(h.controller.canRenewOpenVpnCertificate, isTrue);
      },
    );

    test('renewal is not offered where the catalogue has no OpenVPN', () async {
      const wireGuardOnly = Location(
        id: 'paris-01',
        city: 'Paris',
        countryCode: 'FR',
        displayName: 'Paris 1',
        supportedProtocols: <VpnProtocol>{VpnProtocol.wireGuard},
      );
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.locationsResult = const <Location>[wireGuardOnly];
          api.deviceListResult = _devices(
            'device-current',
            location: _listed(wireGuardOnly),
          );
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.valid,
            renewed,
          );
        },
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.openVpnCertificate, isNotNull);
      expect(h.controller.canRenewOpenVpnCertificate, isFalse);
    });

    test('a device location the catalogue does not list leaves the renewal to '
        'the server', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.locationsResult = const <Location>[_frankfurt02];
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.valid,
            renewed,
          );
        },
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.activeDeviceLocation?.id, 'frankfurt-01');
      expect(h.controller.canRenewOpenVpnCertificate, isTrue);
    });

    // Native code keeps the request it prepared when the API cannot be
    // reached. No tunnel state follows a refusal before any tunnel started.
    test('a renewal the network refused shows its pending request at '
        'once', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.renewOpenVpnFailure = const ApiNetworkException();
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.valid,
            renewed,
          );
        },
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.openVpnCertificate?.requiresRenewal, isFalse);
      h.tunnel.hooks['getOrCreateOpenVpnCsr'] = () async {
        h.tunnel.openVpnCertificateStatus = _certificate(
          OpenVpnCertificatePhase.valid,
          renewed,
          renewalPending: true,
        );
      };

      await h.controller.renewOpenVpnProfile();
      await pumpEventQueue();
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.notice, isNotNull);
      expect(h.controller.openVpnCertificate?.renewalPending, isTrue);
      expect(h.controller.openVpnCertificate?.requiresRenewal, isTrue);
    });

    // The device check comes before the key, and it fails first without a
    // network: the pending request went missing with it, and nothing renewed
    // the certificate at the next connection (found on the Android 14 VM,
    // 13/12/2026).
    test('a renewal asked for offline, without a tunnel, leaves its request '
        'pending', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) => tunnel.openVpnCertificateStatus =
            _certificate(OpenVpnCertificatePhase.valid, renewed),
      );
      addTearDown(h.close);
      await pumpEventQueue();
      expect(h.controller.canRenewOpenVpnCertificate, isTrue);
      expect(h.controller.openVpnCertificate?.requiresRenewal, isFalse);
      h.api.listDevicesFailure = const ApiNetworkException();
      h.tunnel.hooks['getOrCreateOpenVpnCsr'] = () async {
        h.tunnel.openVpnCertificateStatus = _certificate(
          OpenVpnCertificatePhase.valid,
          renewed,
          renewalPending: true,
        );
      };

      await h.controller.renewOpenVpnProfile();
      await pumpEventQueue();
      expect(h.tunnel.openVpnCsrCalls.single.renewal, isTrue);
      expect(h.tunnel.openVpnCsrCalls.single.replacePending, isFalse);
      expect(h.api.renewOpenVpnCalls, 0);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.notice?.diagnosticCode, startsWith('API-NETWORK'));
      expect(h.controller.openVpnCertificate?.renewalPending, isTrue);
      expect(h.controller.openVpnCertificate?.requiresRenewal, isTrue);
    });

    test('a request that cannot be prepared offline still reports the '
        'network', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) => tunnel.openVpnCertificateStatus =
            _certificate(OpenVpnCertificatePhase.valid, renewed),
      );
      addTearDown(h.close);
      await pumpEventQueue();
      h.api.listDevicesFailure = const ApiNetworkException();
      h.tunnel.hooks['getOrCreateOpenVpnCsr'] = () async =>
          throw const NativeVpnException('openvpn_identity_in_use');

      await h.controller.renewOpenVpnProfile();
      await pumpEventQueue();
      expect(h.api.renewOpenVpnCalls, 0);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.notice?.diagnosticCode, startsWith('API-NETWORK'));
      expect(h.controller.openVpnCertificate?.requiresRenewal, isFalse);
    });

    // The extension has neither the session nor the API, so
    // nothing renews a certificate during a session; the server refuses it
    // once expired and the tunnel ends. The app renews it, then reconnects
    // at the device's location, when it finds such a tunnel at startup or
    // back in the foreground.
    Future<void> settle(_RestoredHarness h) async {
      await pumpEventQueue();
      for (var wait = 0; wait < 200 && h.controller.isConnecting; wait++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await pumpEventQueue();
    }

    // The native connection stops the previous tunnel itself.
    void renewsLikeNativeCode(_FakeTunnel tunnel) {
      tunnel.hooks['connectOpenVpn'] = () async {
        tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        tunnel.openVpnCertificateStatus = _certificate(
          OpenVpnCertificatePhase.valid,
          renewed,
        );
        tunnel.emitConnected(VpnProtocol.openVpn);
      };
    }

    void expectRenewedAtItsLocation(_RestoredHarness h) {
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.tunnel.openVpnCsrCalls.single.renewal, isTrue);
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.api.createOpenVpnCalls, isEmpty);
      final sent = h.tunnel.openVpnConnections.single;
      expect(sent.renewal, isTrue);
      expect(sent.location.id, _frankfurt.id);
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
      expect(h.controller.openVpnCertificate?.notAfter, renewed);
    }

    for (final phase in [
      OpenVpnCertificatePhase.expiring,
      OpenVpnCertificatePhase.expired,
    ]) {
      test('a connected tunnel whose certificate is ${phase.name} is renewed '
          'and reconnected back in the foreground', () async {
        final h = await _certificateHarness(
          prepare: (api, store, tunnel) {
            api.openVpnActivation = _openVpnActivation('device-current');
            tunnel.openVpnCertificateStatus = _certificate(
              OpenVpnCertificatePhase.valid,
              renewed,
            );
          },
        );
        addTearDown(h.close);
        h.tunnel.emitConnected(VpnProtocol.openVpn);
        await pumpEventQueue();
        await h.controller.onAppResumed();
        await settle(h);
        expect(h.api.renewOpenVpnCalls, 0);
        expect(h.tunnel.disconnectCalls, 0);

        // Days later, with the app in the background, it became due.
        h.tunnel.openVpnCertificateStatus = _certificate(phase, soon);
        renewsLikeNativeCode(h.tunnel);
        h.controller.onAppPaused();
        await h.controller.onAppResumed();
        await settle(h);
        expectRenewedAtItsLocation(h);

        // Renewed: the next return changes nothing.
        await h.controller.onAppResumed();
        await settle(h);
        expect(h.api.renewOpenVpnCalls, 1);
        expect(h.tunnel.openVpnConnections, hasLength(1));
      });
    }

    test('a tunnel found at startup with its certificate due is renewed and '
        'reconnected', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            soon,
          );
          tunnel.state = const VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.openVpn,
          );
          renewsLikeNativeCode(tunnel);
        },
      );
      addTearDown(h.close);
      await settle(h);
      expectRenewedAtItsLocation(h);
    });

    test('nothing is renewed for another engine, a certificate still valid or '
        'a tunnel not connected', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            soon,
          );
        },
      );
      addTearDown(h.close);
      for (final state in [
        const VpnRuntimeState(phase: VpnRuntimePhase.idle),
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        ),
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.openVpn,
        ),
      ]) {
        h.tunnel.emitState(state);
        await pumpEventQueue();
        await h.controller.onAppResumed();
        await settle(h);
      }
      h.tunnel.openVpnCertificateStatus = _certificate(
        OpenVpnCertificatePhase.valid,
        renewed,
      );
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      await h.controller.onAppResumed();
      await settle(h);
      expect(h.api.renewOpenVpnCalls, 0);
      expect(h.tunnel.openVpnCsrCalls, isEmpty);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.tunnel.openVpnConnections, isEmpty);
    });

    test('a renewal refused before its request keeps the tunnel, and is not '
        'repeated at each return', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            soon,
          );
        },
      );
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      h.api.listDevicesFailure = const ApiNetworkException();
      // Device checks of a renewal, not of a refresh in the background.
      var checks = 0;
      h.api.hooks['listDevices'] = () async {
        if (h.controller.isConnecting) checks++;
      };
      await h.controller.onAppResumed();
      await settle(h);
      expect(checks, 1);
      expect(h.controller.notice, isNotNull);
      expect(h.controller.isConnected, isTrue);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.tunnel.openVpnCsrCalls, isEmpty);
      expect(h.api.renewOpenVpnCalls, 0);

      h.controller.clearNotice();
      await h.controller.onAppResumed();
      await settle(h);
      expect(checks, 1);
      expect(h.controller.isConnected, isTrue);
      expect(h.tunnel.disconnectCalls, 0);
    });

    test('a Retry-After of the API is waited for without a notice', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expired,
            soon,
          );
        },
      );
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      h.tunnel.openVpnRetryAfterSeconds = 1200;
      await h.controller.onAppResumed();
      await settle(h);
      expect(h.controller.notice, isNull);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.api.renewOpenVpnCalls, 0);
    });

    test('a stop during the renewal cancels its reconnection', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            soon,
          );
        },
      );
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      final devices = Completer<void>();
      h.api.hooks['listDevices'] = () =>
          h.controller.isConnecting ? devices.future : Future<void>.value();
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(h.controller.isConnecting, isTrue);
      expect(h.controller.canRenewOpenVpnCertificate, isFalse);

      await h.controller.cancelConnectionAttempt();
      devices.complete();
      await settle(h);
      expect(h.controller.isConnecting, isFalse);
      expect(h.tunnel.openVpnCsrCalls, isEmpty);
      expect(h.api.renewOpenVpnCalls, 0);
      expect(h.tunnel.openVpnConnections, isEmpty);
    });

    test('an activation refused leaves the tunnel running, with its '
        'notice', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            soon,
          );
        },
      );
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      h.api.renewOpenVpnFailure = const ApiException(
        statusCode: 503,
        errorCode: 'unavailable',
      );
      await h.controller.onAppResumed();
      await settle(h);
      expect(h.tunnel.openVpnCsrCalls.single.renewal, isTrue);
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNotNull);
    });

    test('an app hidden before the request leaves the tunnel running, and the '
        'next return renews', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            soon,
          );
        },
      );
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      var hide = true;
      h.api.hooks['listDevices'] = () async {
        if (hide && h.controller.isConnecting) {
          hide = false;
          h.controller.onAppPaused();
        }
      };
      await h.controller.onAppResumed();
      await settle(h);
      expect(hide, isFalse);
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.tunnel.openVpnCsrCalls, isEmpty);
      expect(h.api.renewOpenVpnCalls, 0);

      renewsLikeNativeCode(h.tunnel);
      await h.controller.onAppResumed();
      await settle(h);
      expectRenewedAtItsLocation(h);
    });

    test('an automatic renewal keeps the notice it finds', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            soon,
          );
        },
      );
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      renewsLikeNativeCode(h.tunnel);
      const earlier = AppNotice(
        titleKey: 'notice.earlier.title',
        messageKey: 'notice.earlier.message',
      );
      h.controller.notice = earlier;
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await settle(h);
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, same(earlier));
    });

    test('a short certificate obtained by an automatic renewal is not renewed '
        'again at each return', () async {
      final h = await _certificateHarness(
        prepare: (api, store, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            soon,
          );
        },
      );
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      // Two hours: due from its issue.
      final DateTime shortLived = DateTime.now().toUtc().add(
        const Duration(hours: 2),
      );
      h.tunnel.hooks['connectOpenVpn'] = () async {
        h.tunnel.openVpnCertificateStatus = _certificate(
          OpenVpnCertificatePhase.expiring,
          shortLived,
        );
        h.tunnel.emitConnected(VpnProtocol.openVpn);
      };
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await settle(h);
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.openVpnCertificate?.notAfter, shortLived);

      // Still expiring, within the first half of its lifetime.
      for (var resume = 0; resume < 2; resume++) {
        h.controller.onAppPaused();
        await h.controller.onAppResumed();
        await settle(h);
      }
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(h.controller.isConnected, isTrue);

      // Expired while the app was hidden: renewed again.
      h.tunnel.openVpnCertificateStatus = _certificate(
        OpenVpnCertificatePhase.expired,
        shortLived,
      );
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await settle(h);
      expect(h.api.renewOpenVpnCalls, 2);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.tunnel.openVpnConnections, hasLength(2));
      expect(h.controller.isConnected, isTrue);
    });

    Future<void> showOptions(
      WidgetTester tester,
      VpnAppController controller, {
      Locale locale = const Locale('fr'),
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: FuzeVpnTheme.light(),
          locale: locale,
          localizationsDelegates: AppLocalizationDelegates.all,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ProtocolOptions(controller: controller),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(ExpansionTile));
      await tester.pumpAndSettle();
    }

    for (final phase in [
      OpenVpnCertificatePhase.expiring,
      OpenVpnCertificatePhase.expired,
    ]) {
      testWidgets('the options name no certificate and offer no renewal '
          '(${phase.name})', (tester) async {
        final h = await _certificateHarness(
          prepare: (api, store, tunnel) =>
              tunnel.openVpnCertificateStatus = _certificate(phase, soon),
        );
        addTearDown(h.close);
        await h.controller.selectProtocol(VpnProtocol.openVpn);
        await tester.pump();
        await showOptions(tester, h.controller);
        expect(h.controller.openVpnCertificate?.requiresRenewal, isTrue);
        expect(find.textContaining('Certificat'), findsNothing);
        expect(find.textContaining('Renouvel'), findsNothing);
        expect(find.textContaining('novembre 2026'), findsNothing);
        expect(find.byType(TextButton), findsNothing);
        expect(find.byType(ProtocolOptionTile), findsNWidgets(5));
      });
    }

    for (final language in ['fr', 'de', 'si', 'ne', 'hi', 'km', 'ar', 'ja']) {
      testWidgets('the five choices fit 320dp at 200% text in $language', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final h = await _certificateHarness();
        addTearDown(h.close);
        await tester.pump();
        await showOptions(tester, h.controller, locale: Locale(language));
        expect(find.byType(ProtocolOptionTile), findsNWidgets(5));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
