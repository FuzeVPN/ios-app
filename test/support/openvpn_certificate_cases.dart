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
}) => _restoredHarness(
  events: [],
  prepare: (api, store, tunnel) {
    api.deviceListResult = _devices(
      'device-current',
      location: _listed(_frankfurt),
    );
    prepare?.call(api, store, tunnel);
  },
);

/// OpenVPN certificates last 90 days. Connections and the native reconnections
/// renew one that is due: the connection options name no certificate and ask
/// nothing of the user.
void openVpnCertificateTests() {
  // Midday UTC: the same calendar day in every time zone of a test machine.
  final DateTime soon = DateTime.utc(2026, 11, 15, 12);
  final DateTime renewed = DateTime.utc(2027, 2, 13, 12);

  group('OpenVPN certificate lifetime', () {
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
