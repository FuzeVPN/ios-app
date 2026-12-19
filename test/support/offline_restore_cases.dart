part of '../app_controller_test.dart';

class _OfflineStore extends _FakeSessionStore implements PendingAdmissionStore {
  bool pending = false;

  @override
  Future<bool> readStoredSessionIsPendingAdmission() async => pending;
}

class _OfflineTunnel extends _PreparedTunnel implements OfflinePreparedGateway {
  PreparedTarget? target = const PreparedTarget(
    accountId: 'user-a',
    deviceId: 'device-current',
    locationId: 'frankfurt-01',
    locationName: 'Frankfurt 1',
  );
  final reads = <(ProtocolPreference, String?)>[];

  @override
  Future<PreparedTarget?> readPreparedTarget({
    required ProtocolPreference preference,
    String? locationId,
  }) async {
    reads.add((preference, locationId));
    await pause('readPreparedTarget');
    return target;
  }
}

void offlineRestoreTests() {
  const account = 'user-a';
  const device = 'device-current';
  const location = 'frankfurt-01';
  const offline = ApiNetworkException(stage: 'dns');

  Future<_RestoredHarness> restore(
    _OfflineTunnel tunnel, {
    ProtocolPreference? preference,
    String? selected = location,
    ApiFailure failure = offline,
    void Function(_OfflineStore)? prepare,
  }) async {
    tunnel
      ..keepEntries(device)
      ..stateDuringStart = VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: preference?.engine ?? VpnProtocol.amneziaWg,
        transport: preference == ProtocolPreference.stealth
            ? VpnTransport.stealth
            : VpnTransport.direct,
        locationId: location,
        locationName: 'Frankfurt 1',
      );
    final offlineStore = _OfflineStore();
    final h = await _restoredHarness(
      events: [],
      withTunnel: tunnel,
      withStore: offlineStore,
      preferences: _FakePreferences()
        ..selectedLocation = selected
        ..selectedProtocol = preference?.storageValue,
      prepare: (api, _, _) {
        api.hooks['me'] = () async => throw failure;
        api.locationsFailure = offline;
        prepare?.call(offlineStore);
      },
    );
    addTearDown(h.close);
    return h;
  }

  group('Cold offline restoration', () {
    for (final preference in [
      ProtocolPreference.automatic,
      ProtocolPreference.wireGuard,
      ProtocolPreference.amneziaWg,
      ProtocolPreference.stealth,
    ]) {
      test(
        'keeps ${preference.name} and retries /me only after proof',
        () async {
          final tunnel = _OfflineTunnel();
          final h = await restore(
            tunnel,
            preference: preference == ProtocolPreference.automatic
                ? null
                : preference,
          );
          expect(h.controller.isSignedIn, isFalse);
          expect(h.controller.profile, isNull);
          expect(h.controller.hasPendingAccountRestoration, isTrue);
          expect(
            h.controller.offlinePreparedTarget?.locationName,
            'Frankfurt 1',
          );
          expect(tunnel.reads.first, (preference, location));
          expect(tunnel.starts, isEmpty);
          expect(tunnel.permissionCalls, 0);
          h.api.hooks['me'] = () async {
            expect(tunnel.starts, [(account, device, location, preference)]);
            expect(h.controller.isSignedIn, isFalse);
          };
          h.api.locationsFailure = null;
          await h.controller.connectOfflinePrepared();
          await pumpEventQueue();
          expect(tunnel.permissionCalls, 1);
          expect(h.api.meTokens, ['session-a']);
          expect(h.controller.isSignedIn, isTrue);
          expect(h.controller.currentDeviceId, device);
          expect(h.controller.isConnected, isTrue);
          expect(h.controller.offlinePreparedTarget, isNull);
          expect(h.api.registerDeviceCalls, isEmpty);
          expect(h.api.startMigrationCalls, isEmpty);
          expect(h.api.createOpenVpnCalls, isEmpty);
          expect(tunnel.wireGuardConnections, isEmpty);
          expect(tunnel.amneziaConnections, isEmpty);
          expect(tunnel.openVpnConnections, isEmpty);
        },
      );
    }

    test(
      'a second API failure keeps the live tunnel and pending account',
      () async {
        final tunnel = _OfflineTunnel();
        final h = await restore(tunnel, selected: null);
        expect(tunnel.reads.first, (ProtocolPreference.automatic, null));
        await h.controller.connectOfflinePrepared();
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.hasPendingAccountRestoration, isTrue);
        expect(h.controller.profile, isNull);
        await h.controller.connectOfflinePrepared();
        expect(tunnel.starts, hasLength(1));
        expect(tunnel.disconnectCalls, 0);
      },
    );

    test('a failed handshake never retries /me or changes protocol', () async {
      final tunnel = _OfflineTunnel()
        ..publishRefusals = true
        ..cachedFailure = const NativeVpnException('stealth_handshake_timeout');
      final h = await restore(tunnel, preference: ProtocolPreference.stealth);
      h.api.hooks.remove('me');
      await h.controller.connectOfflinePrepared();
      expect(tunnel.starts, [
        (account, device, location, ProtocolPreference.stealth),
      ]);
      expect(h.api.meTokens, isEmpty);
      expect(h.controller.isConnected, isFalse);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(tunnel.openVpnConnections, isEmpty);
      expect(tunnel.wireGuardConnections, isEmpty);
    });

    test('a subsequent account refusal withdraws the local action', () async {
      final tunnel = _OfflineTunnel();
      final h = await restore(tunnel);
      expect(h.controller.offlinePreparedTarget, isNotNull);
      h.api.hooks['me'] = () async => throw const ApiException(
        statusCode: 403,
        errorCode: 'subscription_required',
      );
      await h.controller.retryAccountRestoration();
      expect(h.controller.offlinePreparedTarget, isNull);
      await h.controller.connectOfflinePrepared();
      expect(tunnel.starts, isEmpty);
    });

    for (final reason in [
      'OpenVPN',
      'unbound session',
      'expired',
      'subscription refused',
      'missing',
      'wrong location',
      'other device',
      'migration',
      'revocation',
    ]) {
      test('does not start a prepared profile for $reason', () async {
        final tunnel = _OfflineTunnel();
        if (reason == 'missing') tunnel.target = null;
        if (reason == 'revocation') {
          tunnel.pendingRevocation = OpenVpnRevocationResult(
            accountId: account,
            deviceId: device,
            csrSha256: sha256
                .convert(utf8.encode(tunnel.openVpnCsr))
                .toString(),
          );
        }
        final h = await restore(
          tunnel,
          selected: reason == 'wrong location' ? 'frankfurt-02' : location,
          preference: reason == 'OpenVPN' ? ProtocolPreference.openVpn : null,
          failure: reason == 'subscription refused'
              ? const ApiException(
                  statusCode: 403,
                  errorCode: 'subscription_required',
                )
              : offline,
          prepare: (store) {
            if (reason == 'unbound session') store.pending = true;
            if (reason == 'expired') {
              store.storedSession = AuthSession(
                accessToken: 'session-a',
                expiresAt: DateTime.utc(2000),
              );
            }
            if (reason == 'other device') {
              store.deviceIds[account] = 'replacement';
            }
            if (reason == 'migration') {
              store.migrations['$account/$device'] = _locationMigration(
                status: LocationMigrationStatus.draining,
              );
            }
          },
        );
        expect(h.controller.offlinePreparedTarget, isNull);
        await h.controller.connectOfflinePrepared();
        expect(tunnel.preparedTunnelRequests, isEmpty);
        expect(tunnel.permissionCalls, 0);
        expect(tunnel.starts, isEmpty);
        expect(tunnel.openVpnConnections, isEmpty);
      });
    }

    for (final reason in [
      'permission',
      'disclosure',
      'different session',
      'removed profile',
    ]) {
      test('checks $reason again before starting', () async {
        final tunnel = _OfflineTunnel();
        final h = await restore(tunnel);
        expect(h.controller.offlinePreparedTarget, isNotNull);
        tunnel.hooks['requestVpnPermission'] = () async {
          if (reason == 'permission') tunnel.permissionGranted = false;
          if (reason == 'disclosure') throw const VpnDisclosureCancelled();
          if (reason == 'different session') {
            h.store.storedSession = _session('session-b');
          }
          if (reason == 'removed profile') tunnel.target = null;
        };
        await h.controller.connectOfflinePrepared();
        expect(h.controller.isConnecting, isFalse);
        expect(h.controller.isSignedIn, isFalse);
        expect(tunnel.starts, isEmpty);
        expect(h.api.meTokens, isEmpty);
      });
    }

    for (final logout in [false, true]) {
      test('cancels a pending permission (logout=$logout)', () async {
        final tunnel = _OfflineTunnel();
        final h = await restore(tunnel);
        expect(h.controller.offlinePreparedTarget, isNotNull);
        final entered = Completer<void>();
        final release = Completer<void>();
        tunnel.hooks['requestVpnPermission'] = () {
          entered.complete();
          return release.future;
        };
        final connecting = h.controller.connectOfflinePrepared();
        await entered.future.timeout(const Duration(seconds: 3));
        await h.controller.connectOfflinePrepared();
        h.api.hooks.remove('me');
        await h.controller.retryAccountRestoration();
        expect(h.api.meTokens, isEmpty);
        if (logout) {
          await h.controller.signOut();
        } else {
          await h.controller.requestUserDisconnect();
        }
        release.complete();
        await connecting;
        expect(tunnel.starts, isEmpty);
        expect(h.controller.isConnecting, isFalse);
        expect(h.controller.isSignedIn, isFalse);
        if (logout) expect(h.controller.offlinePreparedTarget, isNull);
      });
    }

    testWidgets('offers the prepared node on the restoration page', (
      tester,
    ) async {
      final tunnel = _OfflineTunnel();
      final h = await tester.runAsync(() => restore(tunnel));
      await tester.pumpWidget(
        FuzeVpnApp(controller: h!.controller, autoInitialize: false),
      );
      await tester.pumpAndSettle();
      final connect = find.byKey(const ValueKey('restoration-connect-vpn'));
      expect(connect, findsOneWidget);
      expect(find.textContaining('Frankfurt 1'), findsOneWidget);
      await tester.ensureVisible(connect);
      await tester.tap(connect);
      await tester.pumpAndSettle();
      expect(tunnel.starts, [
        (account, device, location, ProtocolPreference.automatic),
      ]);
      expect(
        find.byKey(const ValueKey('restoration-disconnect-vpn')),
        findsOneWidget,
      );
      expect(connect, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
