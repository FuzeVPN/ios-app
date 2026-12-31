part of '../app_controller_test.dart';

class _OfflineStore extends _FakeSessionStore implements PendingAdmissionStore {
  bool pending = false;

  @override
  Future<bool> readStoredSessionIsPendingAdmission() async => pending;
}

class _OfflineRetryPreferences extends _FakePreferences {
  bool failLocation = false;
  bool failProtocol = true;
  int locationReads = 0;
  int protocolReads = 0;
  Completer<void>? gate;

  @override
  Future<String?> readSelectedProtocol() async {
    protocolReads++;
    await gate?.future;
    if (failProtocol) {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    return selectedProtocol;
  }

  @override
  Future<String?> readSelectedLocation() async {
    locationReads++;
    if (failLocation) throw TimeoutException('location');
    return selectedLocation;
  }
}

/// The bridge of a renewable session: [failure] answers its renewals.
class _RenewableOfflineStore extends _OfflineStore
    implements SessionRenewalStore {
  SessionRenewalError failure = SessionRenewalError.unavailable;
  int asked = 0;
  AuthSession? replay;

  /// Held until completed, like a request on a silent network.
  Completer<void>? gate;

  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async {
    asked++;
    if (force && refusedAccessToken == 'session-a' && replay != null) {
      storedSession = replay;
      return SessionRenewal(renewable: true, session: storedSession!);
    }
    await gate?.future;
    throw SessionRenewalFailure(failure);
  }

  @override
  Future<SessionRenewal> upgradeSession({required String userId}) async =>
      SessionRenewal(renewable: true, session: storedSession!);

  @override
  Future<bool> logoutSession({
    String? userId,
    String? accessToken,
    SessionEndCause? deletion,
  }) async => true;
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
    _OfflineStore? store,
    _FakePreferences? preferences,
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
    final offlineStore = store ?? _OfflineStore();
    final h = await _restoredHarness(
      events: [],
      withTunnel: tunnel,
      withStore: offlineStore,
      preferences:
          preferences ??
          (_FakePreferences()
            ..selectedLocation = selected
            ..selectedProtocol = preference?.storageValue),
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
    for (final mode in ['immediate', 'delayed', 'retry', 'manual']) {
      test('a recovered choice waits for its catalogue, $mode', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final preferences = _OfflineRetryPreferences()
          ..selectedLocation = _frankfurt02.id
          ..selectedProtocol = 'wireguard'
          ..failProtocol = false
          ..failLocation = true;
        final h = await _restoredHarness(
          events: [],
          preferences: preferences,
          prepare: (api, store, _) {
            store.deviceIds.clear();
            api.deviceListResult = const DeviceList(limit: 2, devices: []);
            api.locationsResult = [_frankfurt, _frankfurt02];
            api.locationsFailure = offline;
          },
        );
        addTearDown(h.close);
        await pumpEventQueue();
        expect(h.controller.selectedLocation, isNull);
        preferences.failLocation = false;
        if (mode != 'immediate') {
          await h.controller.connect();
          expect(h.controller.selectedLocation, isNull);
          expect(h.api.registerDeviceCalls, isEmpty);
          expect(h.controller.waitingForChoiceCatalogue, isTrue);
        }
        h.api.locationsFailure = null;
        if (mode == 'manual') {
          await h.controller.selectLocation(_frankfurt);
          await h.controller.refreshLocations();
        } else if (mode == 'retry') {
          await h.controller.retryConnectionChoices();
        } else {
          await h.controller.connect();
        }
        final expected = mode == 'manual' ? _frankfurt.id : _frankfurt02.id;
        expect(h.controller.selectedLocation?.id, expected);
        expect(h.controller.waitingForChoiceCatalogue, isFalse);
        expect(preferences.locationReads, 2);
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.tunnel.wireGuardConnections, isEmpty);
        await h.controller.connect();
        expect(h.api.registerDeviceCalls.single.locationId, expected);
        expect(h.tunnel.wireGuardConnections, hasLength(1));
      });
    }

    for (final status in [401, 403]) {
      test(
        'a $status on the renewed access still forbids offline use',
        () async {
          final tunnel = _OfflineTunnel()..keepEntries(device);
          final store = _RenewableOfflineStore()
            ..replay = AuthSession(
              accessToken: 'rotated',
              expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
            );
          int sent = 0;
          final h = await _restoredHarness(
            events: [],
            withTunnel: tunnel,
            withStore: store,
            preferences: _FakePreferences()..selectedLocation = location,
            prepare: (api, _, _) {
              api.locationsFailure = offline;
              api.hooks['me'] = () async {
                if (++sent == 1) {
                  throw const ApiException(
                    statusCode: 401,
                    errorCode: 'unauthorized',
                  );
                }
                if (sent == 2) {
                  throw ApiException(statusCode: status, errorCode: 'refused');
                }
                throw offline;
              };
            },
          );
          addTearDown(h.close);
          expect(sent, 2);
          expect(store.asked, 1);
          expect(h.controller.offlinePreparedTarget, isNull);
          await h.controller.retryAccountRestoration();
          expect(h.controller.offlinePreparedTarget, isNull);
          await h.controller.connectOfflinePrepared();
          expect(tunnel.starts, isEmpty);
        },
      );
    }

    test(
      'audit7 offline profile after 401, conversion replay and 503',
      () async {
        final tunnel = _OfflineTunnel()..keepEntries(device);
        final store = _RenewableOfflineStore()
          ..replay = AuthSession(
            accessToken: 'rotated',
            expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
          );
        var sent = 0;
        final h = await _restoredHarness(
          events: [],
          withTunnel: tunnel,
          withStore: store,
          preferences: _FakePreferences()..selectedLocation = location,
          prepare: (api, _, _) {
            api.locationsFailure = offline;
            api.hooks['me'] = () async {
              if (++sent == 1) {
                throw const ApiException(
                  statusCode: 401,
                  errorCode: 'unauthorized',
                );
              }
              throw const ApiException(
                statusCode: 503,
                errorCode: 'unavailable',
              );
            };
          },
        );
        addTearDown(h.close);
        expect(sent, 2);
        expect(store.asked, 1);
        expect(h.controller.token, 'rotated');
        expect(h.controller.hasPendingAccountRestoration, isTrue);
        final offered = h.controller.offlinePreparedTarget != null;
        await h.controller.retryAccountRestoration();
        expect(sent, 3);
        expect(h.controller.token, 'rotated');
        expect(h.controller.hasPendingAccountRestoration, isTrue);
        expect(
          [offered, h.controller.offlinePreparedTarget != null],
          [true, true],
        );
      },
    );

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

    // The access lasts an hour; the right to renew it, a year.
    void expire(_OfflineStore store) => store.storedSession = AuthSession(
      accessToken: 'session-a',
      expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 30)),
    );

    test(
      'a renewable session recovers only missing choices before starting',
      () async {
        final tunnel = _OfflineTunnel();
        final preferences = _OfflineRetryPreferences()
          ..selectedLocation = location
          ..selectedProtocol = 'wireguard'
          ..failLocation = true;
        final h = await restore(
          tunnel,
          store: _RenewableOfflineStore(),
          prepare: expire,
          preference: ProtocolPreference.wireGuard,
          preferences: preferences,
        );
        preferences.failLocation = false;
        await h.controller.retryAccountRestoration();
        expect(tunnel.reads, isEmpty);
        expect(h.controller.offlinePreparedTarget, isNull);
        preferences.failProtocol = false;
        await h.controller.retryAccountRestoration();
        expect(preferences.locationReads, 2);
        expect(preferences.protocolReads, 3);
        expect(tunnel.reads, [(ProtocolPreference.wireGuard, location)]);
        await h.controller.connectOfflinePrepared();
        expect(tunnel.starts, [
          (account, device, location, ProtocolPreference.wireGuard),
        ]);
        expect(h.controller.isSignedIn, isFalse);
        expect(h.api.meTokens, isEmpty);
      },
    );

    for (final reason in [
      'refusal',
      'migration',
      'OpenVPN',
      'pending',
      'replacement',
    ]) {
      test('recovering storage cannot bypass $reason', () async {
        final tunnel = _OfflineTunnel();
        final store = _OfflineStore();
        final preferences = _OfflineRetryPreferences()
          ..selectedLocation = location
          ..selectedProtocol = reason == 'OpenVPN' ? 'openvpn' : 'wireguard';
        final h = await restore(
          tunnel,
          store: store,
          preferences: preferences,
          failure: reason == 'refusal'
              ? const ApiException(statusCode: 403, errorCode: 'forbidden')
              : offline,
        );
        expect(tunnel.reads, isEmpty);
        h.api.hooks['me'] = () async => throw offline;
        if (reason == 'migration') {
          store.migrations['$account/$device'] = _locationMigration(
            status: LocationMigrationStatus.draining,
          );
        }
        if (reason == 'pending') store.pending = true;
        if (reason == 'replacement') {
          store.storedSession = _session('session-b');
        }
        preferences.failProtocol = false;
        await h.controller.retryAccountRestoration();
        await h.controller.retryAccountRestoration();
        if (reason == 'OpenVPN' || reason == 'refusal') {
          expect(tunnel.reads, isEmpty);
        }
        expect(h.controller.offlinePreparedTarget, isNull);
        await h.controller.connectOfflinePrepared();
        expect(tunnel.starts, isEmpty);
      });
    }

    test(
      'sign-out cancels a held choice retry and a second tap cannot race it',
      () async {
        final tunnel = _OfflineTunnel();
        final preferences = _OfflineRetryPreferences()
          ..selectedLocation = location;
        final h = await restore(tunnel, preferences: preferences);
        preferences
          ..failProtocol = false
          ..gate = Completer<void>();
        final retry = h.controller.retryAccountRestoration();
        await pumpEventQueue();
        expect(h.controller.isRestoringAccount, isTrue);
        await h.controller.retryAccountRestoration();
        expect(preferences.protocolReads, 2);
        final leaving = h.controller.signOut();
        preferences.gate!.complete();
        await Future.wait([retry, leaving]);
        expect(tunnel.reads, isEmpty);
        expect(h.controller.hasPendingAccountRestoration, isFalse);
        expect(h.controller.offlinePreparedTarget, isNull);
      },
    );

    test('a failed device read keeps the account confirmed by /me', () async {
      final tunnel = _OfflineTunnel()..keepEntries(device);
      final h = await _restoredHarness(
        events: [],
        withTunnel: tunnel,
        withStore: _OfflineStore(),
        prepare: (api, store, _) {
          store.hooks['readCurrentDevice'] = () async =>
              throw TimeoutException('device');
        },
      );
      addTearDown(h.close);
      h.store.hooks.remove('readCurrentDevice');
      h.api.hooks['me'] = () async => throw offline;
      final original = tunnel.target;
      h.store.deviceIds['user-b'] = device;
      tunnel.target = const PreparedTarget(
        accountId: 'user-b',
        deviceId: device,
        locationId: location,
        locationName: 'Frankfurt 1',
      );
      await h.controller.retryAccountRestoration();
      expect(h.controller.offlinePreparedTarget, isNull);
      tunnel.target = original;
      await h.controller.retryAccountRestoration();
      expect(h.controller.offlinePreparedTarget?.accountId, account);
    });

    test('an access expired while the API is out of reach still offers the '
        'prepared node, at launch and after each retry', () async {
      final tunnel = _OfflineTunnel();
      final store = _RenewableOfflineStore();
      final h = await restore(tunnel, store: store, prepare: expire);
      expect(h.controller.offlinePreparedTarget?.locationName, 'Frankfurt 1');
      expect(h.controller.notice, isNotNull);
      tunnel.target = null;
      await h.controller.retryAccountRestoration();
      expect(h.controller.offlinePreparedTarget, isNull);
      tunnel.target = const PreparedTarget(
        accountId: account,
        deviceId: device,
        locationId: location,
        locationName: 'Frankfurt 1',
      );
      await h.controller.retryAccountRestoration();
      expect(store.asked, 3);
      expect(h.controller.offlinePreparedTarget?.locationName, 'Frankfurt 1');
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      await h.controller.connectOfflinePrepared();
      expect(tunnel.starts, [
        (account, device, location, ProtocolPreference.automatic),
      ]);
      expect(h.controller.isConnected, isTrue);
      // Never signed in by that connection: /me alone admits the account.
      expect(h.controller.isSignedIn, isFalse);
      expect(h.api.meTokens, isEmpty);
    });

    for (final refusal in [
      SessionRenewalError.unauthorized,
      SessionRenewalError.refreshExpired,
    ]) {
      test('a renewal refused (${refusal.name}) ends the session and offers '
          'nothing', () async {
        final tunnel = _OfflineTunnel();
        final store = _RenewableOfflineStore();
        final h = await restore(tunnel, store: store, prepare: expire);
        expect(h.controller.offlinePreparedTarget, isNotNull);
        store.failure = refusal;
        await h.controller.retryAccountRestoration();
        expect(h.controller.offlinePreparedTarget, isNull);
        expect(h.controller.sessionIdentity, isNull);
        await h.controller.connectOfflinePrepared();
        expect(tunnel.starts, isEmpty);
      });
    }

    test('an access being renewed shows the retry under way, and neither '
        'another retry nor a connection starts meanwhile', () async {
      final tunnel = _OfflineTunnel();
      final store = _RenewableOfflineStore();
      final h = await restore(tunnel, store: store, prepare: expire);
      store.gate = Completer<void>();
      final retry = h.controller.retryAccountRestoration();
      await pumpEventQueue();
      expect(h.controller.isRestoringAccount, isTrue);
      expect(h.controller.offlinePreparedTarget, isNull);
      await h.controller.retryAccountRestoration();
      await h.controller.connectOfflinePrepared();
      expect(store.asked, 2);
      expect(tunnel.starts, isEmpty);
      store.gate!.complete();
      await retry;
      expect(h.controller.isRestoringAccount, isFalse);
      expect(h.controller.offlinePreparedTarget, isNotNull);
    });

    test('signing out while the access is being renewed offers nothing '
        'afterwards', () async {
      final tunnel = _OfflineTunnel();
      final store = _RenewableOfflineStore();
      final h = await restore(tunnel, store: store, prepare: expire);
      store.gate = Completer<void>();
      final retry = h.controller.retryAccountRestoration();
      await pumpEventQueue();
      final leaving = h.controller.signOut();
      store.gate!.complete();
      await Future.wait([retry, leaving]);
      expect(h.controller.offlinePreparedTarget, isNull);
      expect(h.controller.hasPendingAccountRestoration, isFalse);
      expect(h.controller.isRestoringAccount, isFalse);
      expect(h.controller.notice, isNull);
    });

    for (final (name, failure, offered) in <(String, ApiFailure, bool)>[
      ('429', const ApiException(statusCode: 429, errorCode: 'rate'), true),
      ('500', const ApiException(statusCode: 500, errorCode: 'server'), true),
      ('503', const ApiException(statusCode: 503, errorCode: 'proxy'), true),
      (
        'an unreadable answer',
        const ApiProtocolException(statusCode: 200),
        true,
      ),
      (
        '401',
        const ApiException(statusCode: 401, errorCode: 'unauthorized'),
        false,
      ),
      (
        '403',
        const ApiException(statusCode: 403, errorCode: 'forbidden'),
        false,
      ),
    ]) {
      test('a launch answered by $name '
          '${offered ? 'offers' : 'withdraws'} the prepared node', () async {
        final tunnel = _OfflineTunnel();
        final h = await restore(tunnel, failure: failure);
        expect(h.controller.offlinePreparedTarget != null, offered);
        await h.controller.connectOfflinePrepared();
        expect(tunnel.starts, hasLength(offered ? 1 : 0));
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
      expect(find.text('Frankfurt 1 · Automatic'), findsOneWidget);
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
