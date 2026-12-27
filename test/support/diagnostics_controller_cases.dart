part of '../app_controller_test.dart';

void diagnosticsControllerTests() {
  test('audit7 iOS diagnostics wait for fresh evidence after resume', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final h = await _diagnosticHarness();
    addTearDown(h.close);
    VpnRuntimeState sample(DateTime? at) => VpnRuntimeState.fromWire({
      'status': 'connected',
      'protocol': 'wireguard',
      if (at != null) 'observed_at': at.millisecondsSinceEpoch,
      'received_bytes': 444,
      'ip_families': ['ipv4'],
    });
    Future<Map<String, Object?>> report(String expected) async {
      await h.controller.runDiagnostics(sendReport: false);
      final body = h.controller.diagnosticReport!.toJson();
      final check = (body['checks'] as List<Object?>)
          .cast<Map<String, Object?>>()
          .singleWhere((item) => item['id'] == 'tunnel_connection');
      expect(check['result'], expected);
      final snapshot = body['snapshot'] as Map<String, Object?>;
      if (expected == 'unknown') {
        expect(body['state'], 'unknown');
        expect(snapshot['phase'], 'unknown');
        expect(snapshot.containsKey('bytes_received'), isFalse);
        expect(snapshot.containsKey('ip_families'), isFalse);
      }
      return snapshot;
    }

    h.tunnel.state = sample(
      DateTime.now().subtract(const Duration(seconds: 8)),
    );
    final old = await report('unknown');
    expect(old['freshness_ms'], greaterThanOrEqualTo(8000));
    final cached = sample(DateTime.now().subtract(const Duration(seconds: 1)));
    h.tunnel.emitState(cached);
    await pumpEventQueue();
    h.controller.onAppPaused();
    final gate = h.tunnel.resumeGate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final returning = h.controller.onAppResumed();
    await pumpEventQueue();
    await report('unknown');
    expect(h.tunnel.getStateCalls, 2);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    h.tunnel.state = sample(DateTime.now());
    await report('unknown');
    h.tunnel.state = cached;
    // getState itself can time out and return the pre-resume cache.
    gate.complete();
    await returning;
    await report('unknown');
    h.tunnel.state = sample(null);
    await report('unknown');
    h.tunnel.state = sample(DateTime.now().add(const Duration(minutes: 1)));
    await report('unknown');
    h.tunnel.state = const VpnRuntimeState(
      phase: VpnRuntimePhase.connecting,
      messageCode: 'tunnel_status_unknown',
    );
    await report('unknown');
    h.tunnel.state = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
    await report('skipped');
    h.tunnel.state = VpnRuntimeState.fromWire({
      'status': 'error',
      'message_code': 'wireguard_stop_timeout',
      'protocol': 'wireguard',
      'sent_bytes': 555,
      'received_bytes': 444,
      'latest_handshake': cached.observedAt!.millisecondsSinceEpoch,
      'ip_families': ['ipv4'],
    });
    final failed = await report('failed');
    expect(failed.containsKey('bytes_sent'), isFalse);
    expect(failed.containsKey('bytes_received'), isFalse);
    expect(failed.containsKey('handshake_age_ms'), isFalse);
    expect(failed.containsKey('ip_families'), isFalse);
    h.tunnel.state = sample(DateTime.now());
    final fresh = await report('passed');
    expect(fresh['bytes_received'], 444);
    expect(fresh['freshness_ms'], inInclusiveRange(0, 3000));
    expect(h.tunnel.getStateCalls, 2);
    expect(h.transport.requests, isEmpty);
    expect(h.tunnel.disconnectCalls, 0);
  });

  group('Android diagnostics integration', () {
    test('late consent writes cannot re-enable after revocation', () async {
      final h = await _diagnosticHarness();
      addTearDown(h.close);
      final gate = Completer<void>();
      // The sign-in of the harness already withdrew the consent once.
      h.preferences.writes = 0;
      h.preferences.firstWriteGate = gate;
      final enable = h.controller.setAutomaticDiagnostics(true);
      await Future<void>.delayed(Duration.zero);
      final disable = h.controller.setAutomaticDiagnostics(false);
      expect(h.controller.automaticDiagnostics, isFalse);
      gate.complete();
      await Future.wait([enable, disable]);
      expect(h.preferences.enabled, isFalse);
      expect(h.controller.automaticDiagnostics, isFalse);
    });

    test(
      'late timing events from the previous account are not retained',
      () async {
        final h = await _diagnosticHarness();
        addTearDown(h.close);
        final gate = Completer<void>();
        final old = ConnectionTiming.run('http.open', () async {
          await gate.future;
          ConnectionTiming.event('http.response', status: 599);
        }, sink: (_) {});
        await h.controller.signOut();
        h.api.loginResult = _session('session-b');
        h.api.profilesByToken['session-b'] = _profile('user-b');
        expect(
          await h.controller.signIn(
            email: 'b@example.test',
            password: 'secret',
          ),
          isTrue,
        );
        gate.complete();
        await old;
        await h.controller.runDiagnostics(sendReport: false);
        final events =
            h.controller.diagnosticReport!.toJson()['events'] as List? ?? [];
        expect(
          events.where((dynamic event) => event['http_status'] == 599),
          isEmpty,
        );
      },
    );
    test(
      'manual local snapshot excludes identity and keeps unknown distinct',
      () async {
        final h = await _diagnosticHarness();
        addTearDown(h.close);
        h.tunnel.state = VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          locationId: 'private-location',
          locationName: 'private-name',
          connectedAt: DateTime.now().subtract(const Duration(seconds: 10)),
          sentBytes: 0,
          receivedBytes: 0,
        );
        h.tunnel.systemProtection = const SystemVpnProtection(lockdown: false);
        await h.controller.runDiagnostics(sendReport: false);
        expect(h.controller.diagnosticsPreparationFailed, isFalse);
        final report = h.controller.diagnosticReport!;
        final body = report.toJson();
        final snapshot = body['snapshot'] as Map;
        expect(snapshot.containsKey('always_on'), isFalse);
        expect(snapshot['lockdown'], false);
        expect(snapshot['bytes_sent'], 0);
        expect(snapshot.containsKey('kill_switch_verified'), isFalse);
        expect(body['app_version'], '2.3.4');
        expect(body['app_build'], 46002);
        for (final secret in [
          'private-location',
          'private-name',
          'session-a',
          'user-a',
          'client@example.test',
        ]) {
          expect(report.json, isNot(contains(secret)));
        }
        expect(h.transport.requests, isEmpty);
        expect(h.tunnel.disconnectCalls, 0);
        expect(h.api.ipRequests, isEmpty);
        await h.controller.exportDiagnosticReport();
        expect(h.tunnel.exported, report.json);
      },
    );

    test(
      'AmneziaWG handshake reports use the engine error and v1 protocol fallback',
      () async {
        final h = await _diagnosticHarness();
        addTearDown(h.close);
        await h.controller.setAutomaticDiagnostics(true);
        h.tunnel.emitState(
          const VpnRuntimeState(
            phase: VpnRuntimePhase.error,
            protocol: VpnProtocol.amneziaWg,
            messageCode: 'wireguard_handshake_timeout',
            locationId: 'private-location',
            excludedApps: ['private-app'],
          ),
        );
        await pumpEventQueue();
        await h.controller.runDiagnostics(sendReport: false);
        for (final json in [
          h.transport.requests.single.body!,
          h.controller.diagnosticReport!.json,
        ]) {
          final body = jsonDecode(json) as Map;
          expect(body['protocol'], 'unknown');
          expect(body['error']['code'], 'wireguard_handshake_timeout');
          expect(body['error']['stage'], 'handshake');
          expect(json, isNot(contains('private-')));
        }
      },
    );

    test(
      'diagnostic unauthorized does not invalidate the VPN session',
      () async {
        final h = await _diagnosticHarness();
        addTearDown(h.close);
        h.transport.status = 401;
        h.tunnel.state = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        );
        h.controller.tunnelState = h.tunnel.state;
        await h.controller.runDiagnostics(sendReport: true);
        expect(h.transport.requests, hasLength(1));
        expect(h.controller.isSignedIn, isTrue);
        expect(h.controller.token, 'session-a');
        expect(h.controller.isConnected, isTrue);
        expect(h.store.clearSessionCalls, 0);
        expect(h.tunnel.disconnectCalls, 0);
        expect(
          h.controller.diagnosticStatus,
          DiagnosticStatus.authenticationRequired,
        );
      },
    );

    test(
      'logout during collection discards the prepared account report',
      () async {
        final h = await _diagnosticHarness();
        addTearDown(h.close);
        final gate = Completer<void>();
        h.tunnel.metadataGate = gate;
        final pending = h.controller.runDiagnostics(sendReport: true);
        await Future<void>.delayed(Duration.zero);
        await h.controller.signOut();
        gate.complete();
        await pending;
        expect(h.controller.diagnosticReport, isNull);
        expect(h.transport.requests, isEmpty);
        expect(h.controller.diagnosticsBusy, isFalse);
      },
    );

    test('signed-out collection is local and cannot upload', () async {
      final h = await _diagnosticHarness(signedIn: false);
      addTearDown(h.close);
      await h.controller.runDiagnostics(sendReport: true);
      expect(h.controller.diagnosticReport, isNotNull);
      expect(h.transport.requests, isEmpty);
      expect(
        h.controller.diagnosticStatus,
        DiagnosticStatus.authenticationRequired,
      );
    });

    test(
      'automatic consent is off by default and persistently revocable',
      () async {
        final h = await _diagnosticHarness();
        addTearDown(h.close);
        expect(h.controller.automaticDiagnostics, isFalse);
        await h.controller.setAutomaticDiagnostics(true);
        expect(h.controller.automaticDiagnostics, isTrue);
        expect(h.preferences.enabled, isTrue);
        h.preferences.failWrite = true;
        await h.controller.setAutomaticDiagnostics(false);
        expect(h.controller.automaticDiagnostics, isFalse);
        expect(h.controller.diagnosticsPreferenceFailed, isTrue);
        expect(h.transport.requests, isEmpty);
      },
    );

    test('a new sign-in starts without the automatic consent of the previous '
        'one', () async {
      final h = await _diagnosticHarness();
      addTearDown(h.close);
      const VpnRuntimeState failure = VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        messageCode: 'vpn_host_destroyed',
      );
      await h.controller.setAutomaticDiagnostics(true);
      h.tunnel.emitState(failure);
      await pumpEventQueue();
      // Witness: the consenting account sends its important error.
      expect(h.transport.requests, hasLength(1));

      await h.controller.signOut();
      h.api.loginResult = _session('session-b');
      h.api.profilesByToken['session-b'] = _profile('user-b');
      expect(
        await h.controller.signIn(email: 'b@example.test', password: 'secret'),
        isTrue,
      );
      await pumpEventQueue();
      expect(h.controller.automaticDiagnostics, isFalse);
      expect(h.preferences.enabled, isFalse);
      h.tunnel.emitState(failure);
      await pumpEventQueue();
      expect(h.transport.requests, hasLength(1));

      // The new account gives its own consent.
      await h.controller.setAutomaticDiagnostics(true);
      expect(h.controller.automaticDiagnostics, isTrue);
      expect(h.preferences.enabled, isTrue);
    });

    test('a late enable of the previous session cannot outlive a new '
        'sign-in', () async {
      final h = await _diagnosticHarness();
      addTearDown(h.close);
      final gate = Completer<void>();
      h.preferences
        ..writes = 0
        ..firstWriteGate = gate;
      final enable = h.controller.setAutomaticDiagnostics(true);
      await Future<void>.delayed(Duration.zero);
      await h.controller.signOut();
      h.api.loginResult = _session('session-b');
      h.api.profilesByToken['session-b'] = _profile('user-b');
      expect(
        await h.controller.signIn(email: 'b@example.test', password: 'secret'),
        isTrue,
      );
      gate.complete();
      await enable;
      await pumpEventQueue();
      expect(h.controller.automaticDiagnostics, isFalse);
      expect(h.controller.diagnosticsBusy, isFalse);
      expect(h.preferences.enabled, isFalse);
    });

    Future<(VpnAppController, _DiagnosticTunnel)> reopen(
      _DiagnosticsHarness h,
    ) async {
      await h.close();
      final tunnel = _DiagnosticTunnel();
      h.store.tunnel = tunnel;
      final controller = VpnAppController(
        api: h.api,
        sessionStore: h.store,
        preferences: h.preferences,
        tunnel: tunnel,
        diagnostics: DiagnosticService(
          transport: h.transport,
          baseUri: Uri.parse('https://synthetic.invalid/'),
          scheduleRetries: false,
        ),
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel._stateEvents.close();
      });
      await controller.initialize();
      await pumpEventQueue();
      return (controller, tunnel);
    }

    test('a session restored at launch keeps its automatic consent', () async {
      final h = await _diagnosticHarness();
      await h.controller.setAutomaticDiagnostics(true);
      final (controller, _) = await reopen(h);
      expect(controller.profile?.userId, 'user-a');
      expect(controller.automaticDiagnostics, isTrue);
      expect(h.preferences.enabled, isTrue);
    });

    test('a failed reset and restart cannot transfer automatic reporting '
        'to another account', () async {
      final h = await _diagnosticHarness();
      await h.controller.setAutomaticDiagnostics(true);
      expect(h.preferences.owner, 'user-a');
      await h.controller.signOut();
      h.preferences.failWrite = true;
      h.api.loginResult = _session('session-b');
      h.api.profilesByToken['session-b'] = _profile('user-b');
      expect(
        await h.controller.signIn(
          email: 'b@example.test',
          password: 'synthetic',
        ),
        isTrue,
      );
      await pumpEventQueue();
      expect(h.controller.automaticDiagnostics, isFalse);
      expect(h.preferences.owner, 'user-a');
      h.preferences.failWrite = false;
      final (controller, tunnel) = await reopen(h);
      expect(controller.profile?.userId, 'user-b');
      expect(controller.automaticDiagnostics, isFalse);
      const failure = VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        messageCode: 'vpn_host_destroyed',
      );
      tunnel.emitState(failure);
      await pumpEventQueue();
      expect(h.transport.requests, isEmpty);

      // Only a successful explicit opt-in by B can authorize these reports.
      h.preferences.failWrite = true;
      await controller.setAutomaticDiagnostics(true);
      expect(controller.diagnosticsPreferenceFailed, isTrue);
      expect(controller.automaticDiagnostics, isFalse);
      h.preferences.failWrite = false;
      await controller.setAutomaticDiagnostics(true);
      expect(h.preferences.owner, 'user-b');
      expect(controller.automaticDiagnostics, isTrue);
      tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      tunnel.emitState(failure);
      await pumpEventQueue();
      expect(h.transport.requests, hasLength(1));
    });

    test('a delayed consent read cannot undo a manual refusal', () async {
      final h = await _diagnosticHarness();
      await h.controller.setAutomaticDiagnostics(true);
      final gate = Completer<void>();
      h.preferences.readGate = gate;
      final (controller, _) = await reopen(h);
      expect(controller.automaticDiagnostics, isFalse);
      await controller.setAutomaticDiagnostics(false);
      gate.complete();
      await pumpEventQueue();
      expect(controller.automaticDiagnostics, isFalse);
      expect(h.preferences.owner, isNull);
    });

    test('an admission skips the previous consent and still loads '
        'the diagnostic metadata', () async {
      final readGate = Completer<void>();
      final h = await _diagnosticHarness(
        signedIn: false,
        withPreferences: _DiagnosticPreferences()
          ..owner = 'user-a'
          ..readGate = readGate,
      );
      addTearDown(h.close);
      expect(
        await h.controller.signIn(
          email: 'client@example.test',
          password: 'secret',
        ),
        isTrue,
      );
      readGate.complete();
      await pumpEventQueue();
      // An explicit admission never loads the old consent, even for A.
      expect(h.controller.automaticDiagnostics, isFalse);
      expect(h.preferences.enabled, isFalse);

      await h.controller.setAutomaticDiagnostics(true);
      h.tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.error,
          messageCode: 'vpn_host_destroyed',
        ),
      );
      await pumpEventQueue();
      expect(h.transport.requests, hasLength(1));
    });

    // A stealth recovery without usable entries: native code keeps the
    // tunnel and publishes a recovery (stealth_recovery_stalled), never an
    // error. The app says why with the notice of the entries it lacks, once
    // per recovery, and records no error: nothing failed, the tunnel stays.
    test('a stalled stealth recovery is noticed once per recovery, records no '
        'error, and its notice leaves with the recovery', () async {
      final h = await _diagnosticHarness();
      addTearDown(h.close);
      await h.controller.setAutomaticDiagnostics(true);
      VpnRuntimeState recovery(String code) => VpnRuntimeState(
        phase: VpnRuntimePhase.connecting,
        protocol: VpnProtocol.wireGuard,
        transport: VpnTransport.stealth,
        messageCode: code,
      );
      const VpnRuntimeState connected = VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        transport: VpnTransport.stealth,
      );
      Future<void> publish(VpnRuntimeState state) async {
        h.tunnel.emitState(state);
        await pumpEventQueue();
      }

      await publish(connected);
      await publish(recovery('wireguard_recovering'));
      expect(h.controller.notice, isNull);

      await publish(recovery('stealth_recovery_stalled'));
      expect(h.controller.tunnelState.isStealthRecoveryStalled, isTrue);
      expect(h.controller.tunnelState.isReconnecting, isTrue);
      expect(h.controller.tunnelState.isWaitingForNetwork, isFalse);
      expect(h.controller.isTunnelActive, isTrue);
      final AppNotice shown = h.controller.notice!;
      expect(shown.titleKey, 'notice.native.title');
      expect(shown.messageKey, 'notice.native.message');
      expect(shown.arguments['code'], 'stealth_entries_unavailable');

      // Dismissed: neither the next sample, nor a wait for a network within
      // the same recovery, nor entries tried again bring it back.
      h.controller.clearNotice();
      await publish(recovery('stealth_recovery_stalled'));
      expect(h.controller.notice, isNull);
      await publish(recovery('wireguard_waiting_network'));
      await publish(recovery('stealth_recovery_stalled'));
      expect(h.controller.notice, isNull);
      await publish(recovery('wireguard_recovering'));
      await publish(recovery('stealth_recovery_stalled'));
      expect(h.controller.notice, isNull);

      // Nothing failed: no error recorded, no event carrying a code, no
      // automatic report.
      await h.controller.runDiagnostics(sendReport: false);
      final Map<String, Object?> body = h.controller.diagnosticReport!.toJson();
      expect(body.containsKey('error'), isFalse);
      expect(body['state'], 'recovering');
      final List<dynamic> events = body['events'] as List? ?? <dynamic>[];
      expect(
        events.where(
          (dynamic e) => e['source'] == 'native' && e['code'] != null,
        ),
        isEmpty,
      );
      expect(events.where((dynamic e) => e['event'] == 'error'), isEmpty);
      expect(h.transport.requests, isEmpty);

      // The tunnel proven again, then a second recovery: noticed again, and
      // the notice still shown leaves once the tunnel is back.
      await publish(connected);
      expect(h.controller.notice, isNull);
      await publish(recovery('wireguard_recovering'));
      await publish(recovery('stealth_recovery_stalled'));
      final AppNotice again = h.controller.notice!;
      expect(again.arguments['code'], 'stealth_entries_unavailable');
      // Still shown through a wait for a network of the same recovery.
      await publish(recovery('wireguard_waiting_network'));
      expect(h.controller.notice, same(again));
      await publish(connected);
      expect(h.controller.notice, isNull);
      expect(h.transport.requests, isEmpty);
    });

    // The stalled recovery's notice never hides what follows it: an error
    // takes its place, and a stop by the user leaves nothing shown.
    test('the notice of a stalled stealth recovery gives way to the error '
        'or the stop that ends it', () async {
      final h = await _diagnosticHarness();
      addTearDown(h.close);
      const VpnRuntimeState stalled = VpnRuntimeState(
        phase: VpnRuntimePhase.connecting,
        protocol: VpnProtocol.wireGuard,
        transport: VpnTransport.stealth,
        messageCode: 'stealth_recovery_stalled',
      );
      h.tunnel.emitState(stalled);
      await pumpEventQueue();
      expect(
        h.controller.notice?.arguments['code'],
        'stealth_entries_unavailable',
      );
      h.tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.error,
          protocol: VpnProtocol.wireGuard,
          messageCode: 'tunnel_disconnected',
        ),
      );
      await pumpEventQueue();
      expect(h.controller.notice?.arguments['code'], 'tunnel_disconnected');

      h.controller.clearNotice();
      h.tunnel.emitState(stalled);
      await pumpEventQueue();
      expect(
        h.controller.notice?.arguments['code'],
        'stealth_entries_unavailable',
      );
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(h.controller.notice, isNull);
    });

    test(
      'an unobserved state never produces successful checks from cached data',
      () async {
        final h = await _diagnosticHarness();
        addTearDown(h.close);
        h.controller.tunnelState = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          sentBytes: 12,
          receivedBytes: 15,
        );
        h.tunnel.failState = true;
        await h.controller.runDiagnostics(sendReport: false);
        final body = h.controller.diagnosticReport!.toJson();
        expect(body['state'], 'unknown');
        final snapshot = body['snapshot'] as Map;
        expect(snapshot.containsKey('bytes_sent'), isFalse);
        expect(snapshot.containsKey('freshness_ms'), isFalse);
        expect(
          (body['checks'] as List).where(
            (dynamic c) => c['result'] == 'passed',
          ),
          isEmpty,
        );
      },
    );
  });
}

Future<_DiagnosticsHarness> _diagnosticHarness({
  bool signedIn = true,
  _DiagnosticPreferences? withPreferences,
}) async {
  final api = _FakeApi()
    ..loginResult = _session('session-a')
    ..profilesByToken['session-a'] = _profile('user-a')
    ..deviceListResult = const DeviceList(limit: 2, devices: [])
    ..deviceConfiguration = _wireGuardConfiguration;
  final tunnel = _DiagnosticTunnel();
  final store = _FakeSessionStore()..tunnel = tunnel;
  final preferences = withPreferences ?? _DiagnosticPreferences();
  final transport = _DiagnosticTransport();
  final service = DiagnosticService(
    transport: transport,
    baseUri: Uri.parse('https://synthetic.invalid/'),
    scheduleRetries: false,
  );
  final controller = VpnAppController(
    api: api,
    sessionStore: store,
    preferences: preferences,
    tunnel: tunnel,
    diagnostics: service,
  );
  await controller.initialize();
  if (signedIn) {
    expect(
      await controller.signIn(email: 'client@example.test', password: 'secret'),
      isTrue,
    );
  }
  return _DiagnosticsHarness(
    api,
    tunnel,
    store,
    preferences,
    transport,
    controller,
  );
}

class _DiagnosticsHarness {
  _DiagnosticsHarness(
    this.api,
    this.tunnel,
    this.store,
    this.preferences,
    this.transport,
    this.controller,
  );
  final _FakeApi api;
  final _DiagnosticTunnel tunnel;
  final _FakeSessionStore store;
  final _DiagnosticPreferences preferences;
  final _DiagnosticTransport transport;
  final VpnAppController controller;
  Future<void> close() async {
    controller.dispose();
    await tunnel._stateEvents.close();
  }
}

class _DiagnosticPreferences extends _FakePreferences
    implements DiagnosticPreferenceStore {
  String? owner;
  bool get enabled => owner != null;
  bool failWrite = false;
  Completer<void>? firstWriteGate;

  /// Holds a read, which answers with the value stored when it began.
  Completer<void>? readGate;
  int writes = 0;
  @override
  Future<bool> readAutomaticDiagnostics({required String userId}) async {
    final bool value = owner == userId;
    await readGate?.future;
    return value;
  }

  @override
  Future<void> writeAutomaticDiagnostics(String? userId) async {
    if (++writes == 1) await firstWriteGate?.future;
    if (failWrite) throw StateError('storage');
    owner = userId;
  }
}

class _DiagnosticTunnel extends _FakeTunnel
    implements DiagnosticPlatformGateway {
  String? exported;
  Completer<void>? metadataGate;
  Completer<void>? resumeGate;
  bool failState = false;
  @override
  Future<VpnRuntimeState> diagnosticSnapshot() async {
    if (failState) throw StateError('unavailable');
    return state;
  }

  @override
  Future<VpnRuntimeState> getState() async {
    getStateCalls++;
    await resumeGate?.future;
    if (failState) throw StateError('unavailable');
    return state;
  }

  @override
  Future<Map<String, Object?>> diagnosticMetadata() async {
    await metadataGate?.future;
    return {
      'app_version': '2.3.4',
      'app_build': 46002,
      'environment': {
        'os_family': 'android',
        'android_sdk': 35,
        'build_mode': 'release',
      },
    };
  }

  @override
  Future<bool> exportDiagnosticReport(String json) async {
    exported = json;
    return true;
  }
}

class _DiagnosticTransport extends ApiHttpTransport {
  int status = 201;
  final requests = <ApiHttpRequest>[];
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    final body = jsonDecode(request.body!) as Map;
    final now = DateTime.now().toUtc();
    return ApiHttpResponse(
      statusCode: status,
      headers: {},
      body: jsonEncode(
        status == 201
            ? {
                'status': 'received',
                'duplicate': false,
                'report_id': '11111111-1111-4111-8111-111111111111',
                'client_report_id': body['report_id'],
                'received_at': now.toIso8601String(),
                'expires_at': now
                    .add(const Duration(days: 30))
                    .toIso8601String(),
              }
            : {'error': 'unauthorized'},
      ),
    );
  }
}
