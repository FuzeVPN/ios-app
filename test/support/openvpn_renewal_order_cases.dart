part of '../app_controller_test.dart';

/// Stand-in for an opening where neither TCP connection ever succeeds.
/// No real socket is created and neither attempt yields an HttpClientRequest.
class _Audit7DelayedOpen extends HedgedHttpOpen {
  int starts = 0;
  bool pending = false;

  @override
  Future<T> open<T>({
    required Future<T> Function() primary,
    required Future<T> Function() alternate,
    required void Function(T value) abort,
    required Duration timeout,
    void Function()? cancelPrimary,
    void Function()? cancelAlternate,
    int Function(Object error)? errorRank,
  }) async {
    starts++;
    if (starts == 1) {
      pending = true;
      await Future<void>.delayed(const Duration(seconds: 11));
      pending = false;
    }
    throw const ApiNetworkException(stage: 'connect');
  }
}

/// Counts what [ApiConnectionReuse] asks of the transport.
class _ReusingApi extends _FakeApi implements ApiConnectionReuse {
  _ReusingApi(List<String> events) : super(events: events);

  @override
  void dropIdleConnections() => _events.add('api.drop');
}

/// An automatic renewal asks for its certificate through the running OpenVPN
/// tunnel. Only then does the native connection stop that tunnel, in the call
/// which reconnects: a request refused costs nobody the VPN. An answer lost,
/// the rule since the node drops that tunnel first, is asked for again with
/// the tunnel stopped.
void openVpnRenewalOrderTests() {
  final DateTime soon = DateTime.utc(2026, 11, 15, 12);
  final DateTime renewed = DateTime.utc(2027, 2, 13, 12);

  /// A tunnel connected with a certificate that is due, native calls and API
  /// requests in order in the returned log, and a native connection that
  /// stops the previous tunnel itself.
  final waits = <Duration>[];
  Future<(_RestoredHarness, List<String>)> dueHarness({
    _FakeTunnel? withTunnel,
    Future<void> Function(Duration)? delay,
  }) async {
    waits.clear();
    final h = await _certificateHarness(
      withTunnel: withTunnel,
      migrationDelay: delay ?? (wait) async => waits.add(wait),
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
    final log = <String>[];
    for (final call in ['locations', 'renewOpenVpnProfile']) {
      h.api.hooks[call] = () async => log.add('api.$call');
    }
    for (final call in [
      'disconnect',
      'getOrCreateOpenVpnCsr',
      'cleanRevokedOpenVpnIdentity',
    ]) {
      h.tunnel.hooks[call] = () async => log.add('native.$call');
    }
    h.tunnel.hooks['connectOpenVpn'] = () async {
      log.add('native.connectOpenVpn');
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      h.tunnel.openVpnCertificateStatus = _certificate(
        OpenVpnCertificatePhase.valid,
        renewed,
      );
      h.tunnel.emitConnected(VpnProtocol.openVpn);
    };
    return (h, log);
  }

  Future<void> settle(_RestoredHarness h) async {
    await pumpEventQueue();
    for (var wait = 0; wait < 200 && h.controller.isConnecting; wait++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await pumpEventQueue();
  }

  Future<void> comeBack(_RestoredHarness h) async {
    h.controller.onAppPaused();
    await h.controller.onAppResumed();
    await settle(h);
  }

  void expectStillProtected(_RestoredHarness h, List<String> log) {
    expect(log, isNot(contains('native.disconnect')));
    expect(h.tunnel.openVpnConnections, isEmpty);
    expect(h.controller.isConnecting, isFalse);
    expect(h.controller.isConnected, isTrue);
  }

  const renewal = [
    'api.locations',
    'native.getOrCreateOpenVpnCsr',
    'api.renewOpenVpnProfile',
    'native.connectOpenVpn',
  ];
  const resentRenewal = [
    'api.locations',
    'native.getOrCreateOpenVpnCsr',
    'api.renewOpenVpnProfile',
    'native.disconnect',
    'native.getOrCreateOpenVpnCsr',
    'api.renewOpenVpnProfile',
    'native.connectOpenVpn',
  ];

  // iOS suspends the app: its request only fails once it runs again.
  const suspended = ApiNetworkException(code: 'network_timeout');
  const pending = ApiException(
    statusCode: 409,
    errorCode: 'openvpn_operation_pending',
    retryAfterSeconds: 2,
  );
  const legacyQueuePauses = [
    Duration(seconds: 2),
    Duration(seconds: 2),
    Duration(seconds: 11),
  ];

  group('OpenVPN renewal through the running tunnel', () {
    for (final change in [
      'stop',
      'location',
      'timestamp',
      'missingTime',
      'systemStart',
    ]) {
      test('a recovery with $change cannot take the old activation', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final (h, _) = await dueHarness();
        final started = DateTime.utc(2026, 11, 12);
        VpnRuntimeState sample({bool recovering = false, bool newRun = false}) {
          return VpnRuntimeState(
            protocol: VpnProtocol.openVpn,
            phase: recovering
                ? VpnRuntimePhase.connecting
                : VpnRuntimePhase.connected,
            messageCode: !recovering
                ? null
                : change == 'systemStart'
                ? 'system_vpn_restoring'
                : 'tunnel_status_unknown',
            locationId: newRun && change == 'location'
                ? _frankfurt02.id
                : _frankfurt.id,
            connectedAt: change == 'missingTime'
                ? null
                : newRun && change == 'timestamp'
                ? started.add(const Duration(seconds: 1))
                : started,
          );
        }

        h.tunnel.emitState(sample());
        await pumpEventQueue();
        h.api.hooks['renewOpenVpnProfile'] = () async {
          if (change == 'stop') {
            h.tunnel.emitState(
              const VpnRuntimeState(phase: VpnRuntimePhase.idle),
            );
          }
          h.tunnel.emitState(sample(recovering: true));
          h.tunnel.emitState(sample(newRun: true));
          await pumpEventQueue();
        };
        await comeBack(h);
        expect(h.api.csrRequests, hasLength(1));
        expect(h.tunnel.openVpnConnections, isEmpty);
        expect(h.tunnel.disconnectCalls, 0);
      });
    }

    for (final changed in [false, true]) {
      test('a late 409 while HTTP opens, other device=$changed', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final (h, _) = await dueHarness();
        final inFlight = Completer<void>();
        final release = Completer<void>();
        h.api.hooks['renewOpenVpnProfile'] = () async {
          inFlight.complete();
          await release.future;
          throw pending;
        };
        await h.controller.onAppResumed();
        await inFlight.future;
        await h.controller.requestUserDisconnect();
        final device = changed ? 'device-next' : 'device-current';
        h.controller.currentDeviceId = device;
        h.api.deviceListResult = _devices(
          device,
          location: _listed(_frankfurt),
          openVpn: true,
        );
        h.api.deviceConfiguration = _wireGuardConfigurationFor(device);
        await h.controller.selectProtocol(VpnProtocol.openVpn);
        final opening = DelayedHttpOpening();
        h.api.hooks['renewOpenVpnProfile'] = () => opening.sendWith(
          (client) => client.renewOpenVpnProfile(
            token: 'test',
            deviceId: device,
            csrPem: 'test-csr',
          ),
        );
        final next = h.controller.connect();
        await opening.opening.future.timeout(const Duration(seconds: 3));
        release.complete();
        await pumpEventQueue();
        expect(h.tunnel.deferredOpenVpnRequests, ['user-a/device-current 2']);
        expect(opening.bytes, 0);
        opening.opened.complete();
        await next;
        expect(opening.requestsClosed, changed ? 1 : 0);
        expect(opening.bytes, changed ? greaterThan(0) : 0);
        expect(h.tunnel.deferredOpenVpnRequests, ['user-a/device-current 2']);
      });
    }

    testWidgets('audit7 no stop while renewal is still opening', (
      tester,
    ) async {
      late final (_RestoredHarness, List<String>) due;
      await tester.runAsync(() async => due = await dueHarness());
      final (h, _) = due;
      final opener = _Audit7DelayedOpen();
      final transport = IoApiHttpTransport(opener: opener);
      addTearDown(transport.close);
      final client = ApiClient(
        baseUri: Uri.parse('https://api.example.test/'),
        transport: transport,
      );
      h.api.hooks['renewOpenVpnProfile'] = () async {
        await client.renewOpenVpnProfile(
          token: 'test',
          deviceId: 'device-current',
          csrPem: 'test-csr',
        );
      };
      await h.controller.onAppResumed();
      await tester.pump(const Duration(milliseconds: 9900));
      expect(opener.starts, 1);
      expect(h.controller.isConnected, isTrue);
      await tester.pump(const Duration(milliseconds: 100));
      expect(opener.pending, isTrue);
      final stopsAtTen = h.tunnel.disconnectCalls;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(opener.pending, isFalse);
      expect(stopsAtTen, 0);
      expect(h.controller.isConnected, isTrue);
    });

    test('audit7 no renewal POST when hidden during CSR', () async {
      final (h, _) = await dueHarness();
      h.tunnel.hooks['getOrCreateOpenVpnCsr'] = () async {
        h.controller.onAppPaused();
      };
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 0);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isConnected, isTrue);
    });

    test('audit7 no renewal POST when Settings stops during CSR', () async {
      final (h, _) = await dueHarness();
      h.tunnel.hooks['getOrCreateOpenVpnCsr'] = () async {
        h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await pumpEventQueue();
      };
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 0);
      expect(h.tunnel.openVpnConnections, isEmpty);
    });

    test('audit7 at most three resends after immediate HTTP loss', () async {
      final (h, _) = await dueHarness();
      h.api.renewOpenVpnFailure = const ApiNetworkException(stage: 'http');
      await comeBack(h);
      expect(h.tunnel.disconnectCalls, 1);
      expect(h.api.renewOpenVpnCalls, 4);
    });

    test('audit7 short certificate retains half life after resend', () async {
      final (h, _) = await dueHarness();
      h.api.ipFailures['renewOpenVpnProfile'] = [suspended];
      h.tunnel.hooks['connectOpenVpn'] = () async {
        h.tunnel.openVpnCertificateStatus = _certificate(
          OpenVpnCertificatePhase.expiring,
          DateTime.now().toUtc().add(const Duration(hours: 2)),
        );
        h.tunnel.emitConnected(VpnProtocol.openVpn);
      };
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(2));
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(h.controller.isConnected, isTrue);
      await comeBack(h);
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    test('a renewal deferred during CSR is sent on the next return', () async {
      final (h, log) = await dueHarness();
      h.tunnel.hooks['getOrCreateOpenVpnCsr'] = () async {
        h.controller.onAppPaused();
      };
      await comeBack(h);
      expectStillProtected(h, log);
      expect(h.api.csrRequests, isEmpty);
      h.tunnel.hooks.remove('getOrCreateOpenVpnCsr');
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(1));
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    test('hiding during permission postpones CSR preparation', () async {
      final (h, log) = await dueHarness();
      h.tunnel.hooks['requestVpnPermission'] = () async {
        h.controller.onAppPaused();
      };
      await comeBack(h);
      expectStillProtected(h, log);
      expect(h.tunnel.openVpnCsrCalls, isEmpty);
      expect(h.api.csrRequests, isEmpty);
      h.tunnel.hooks.remove('requestVpnPermission');
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(1));
    });

    test('audit9 a definite 409 is not pending despite a delay', () async {
      final (h, log) = await dueHarness();
      h.api.renewOpenVpnFailure = ApiException.fromResponse(
        statusCode: 409,
        body: '{"error":"openvpn_profile_exists"}',
        retryAfterHeader: '2',
      );
      await comeBack(h);
      expectStillProtected(h, log);
      expect(h.api.csrRequests, hasLength(1));
      expect(h.tunnel.deferredOpenVpnRequests, isEmpty);
      expect(waits, isEmpty);
    });

    test('audit9 two failed certificate reads defer renewal safely', () async {
      final (h, log) = await dueHarness();
      var reads = 0;
      h.tunnel.hooks['getOpenVpnCertificateStatus'] = () async {
        reads++;
        throw const NativeVpnException('openvpn_identity_store_failed');
      };
      await comeBack(h);
      expect(reads, 2);
      expectStillProtected(h, log);
      expect(h.api.csrRequests, isEmpty);
      h.tunnel.hooks.remove('getOpenVpnCertificateStatus');
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(1));
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    test('a 429 header alone defers the next renewal', () async {
      final (h, log) = await dueHarness();
      h.api.renewOpenVpnFailure = ApiException.fromResponse(
        statusCode: 429,
        body: '',
        retryAfterHeader: '300',
      );
      await comeBack(h);
      expectStillProtected(h, log);
      expect(h.tunnel.deferredOpenVpnRequests, ['user-a/device-current 300']);
    });

    test('an IPv4 fallback counts towards the three resends', () async {
      final (h, _) = await dueHarness();
      h.api
        ..locationsResult = [
          Location(
            id: _frankfurt.id,
            city: _frankfurt.city,
            countryCode: _frankfurt.countryCode,
            displayName: _frankfurt.displayName,
            supportedProtocols: _frankfurt.supportedProtocols,
            supportsIpv6: true,
          ),
        ]
        ..ipFailures['renewOpenVpnProfile'] = [
          suspended,
          const ApiException(statusCode: 503, errorCode: 'ipv6_unavailable'),
        ]
        ..renewOpenVpnFailure = suspended;
      await comeBack(h);
      expect(
        h.api.ipRequests.where((call) => call.$1 == 'renewOpenVpnProfile'),
        [
          ('renewOpenVpnProfile', true),
          ('renewOpenVpnProfile', true),
          ('renewOpenVpnProfile', false),
          ('renewOpenVpnProfile', false),
        ],
      );
      expect(h.tunnel.disconnectCalls, 1);
      expect(h.tunnel.openVpnConnections, isEmpty);
    });

    test('the certificate comes first, and one native call stops and '
        'reconnects', () async {
      final (h, log) = await dueHarness();
      await comeBack(h);
      expect(log, renewal);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
      expect(h.controller.openVpnCertificate?.notAfter, renewed);
    });

    test('an explicit renewal follows the same order', () async {
      final (h, log) = await dueHarness();
      await h.controller.renewOpenVpnProfile();
      await settle(h);
      expect(log, renewal);
      expect(h.controller.isConnected, isTrue);
    });

    // A stop never confirmed may leave a tunnel that carries nothing.
    test('an OpenVPN error is stopped before the request', () async {
      final (h, log) = await dueHarness();
      h.tunnel.emitState(
        VpnRuntimeState.fromWire(const {
          'status': 'error',
          'protocol': 'openvpn',
          'message_code': 'openvpn_stop_timeout',
          'location_id': 'frankfurt-01',
        }),
      );
      await pumpEventQueue();
      await h.controller.renewOpenVpnProfile();
      await settle(h);
      expect(log, [renewal.first, 'native.disconnect', ...renewal.skip(1)]);
      expect(h.controller.isConnected, isTrue);
    });

    for (final (String name, ApiFailure lost) in [
      (
        'a connection cut',
        const ApiNetworkException(stage: 'http', family: 'ipv4'),
      ),
      ('a timeout', const ApiNetworkException(code: 'network_timeout')),
      ('a 502', const ApiException(statusCode: 502, errorCode: 'api_error')),
      ('a 503', const ApiException(statusCode: 503, errorCode: 'api_error')),
      ('a 504', const ApiException(statusCode: 504, errorCode: 'api_error')),
      ('an unreadable 201', const ApiProtocolException(statusCode: 201)),
      ('a node not done yet', pending),
    ]) {
      // The node ends the session of the replaced certificate before the API
      // answers: nothing crosses this tunnel any more.
      test('$name in place of the answer stops the tunnel, and the same CSR '
          'is sent again without it', () async {
        final (h, log) = await dueHarness();
        h.api.ipFailures['renewOpenVpnProfile'] = [lost];
        await comeBack(h);
        expect(log, resentRenewal);
        expect(h.api.csrRequests.map((call) => call.$2).toSet(), hasLength(1));
        expect(
          h.tunnel.openVpnCsrCalls.where((call) => call.replacePending),
          isEmpty,
        );
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.openVpnCertificate?.notAfter, renewed);
        expect(h.controller.notice, isNull);
        expect(waits, [if (lost == pending) const Duration(seconds: 2)]);

        await comeBack(h);
        expect(log, resentRenewal);
      });
    }

    for (final status in [429, 402]) {
      testWidgets('audit7 HTTP $status headers preserve the VPN while the '
          'error body is incomplete', (tester) async {
        late final (_RestoredHarness, List<String>) due;
        await tester.runAsync(() async => due = await dueHarness());
        final (h, _) = due;
        final refusal = HeldHttpRefusal(status);
        h.api.hooks['renewOpenVpnProfile'] = refusal.send;
        await h.controller.onAppResumed();
        await tester.pump(const Duration(milliseconds: 9900));
        expect(refusal.requestsClosed, 1);
        expect(refusal.reading, isTrue);
        expect(h.controller.isConnected, isTrue);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        await refusal.release();
        await tester.pumpAndSettle();
        expect(
          [
            refusal.requestsClosed,
            h.tunnel.disconnectCalls,
            h.controller.isConnected,
          ],
          [1, 0, true],
        );
      });
    }

    for (final scenario in ['visible', 'hidden', 'settings', 'cancel']) {
      test('HTTP opening during renewal when $scenario', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final (h, _) = await dueHarness();
        final api = DelayedHttpOpening();
        h.api.hooks['renewOpenVpnProfile'] = api.send;
        await h.controller.onAppResumed();
        await api.opening.future.timeout(const Duration(seconds: 3));
        if (scenario == 'hidden') h.controller.onAppPaused();
        if (scenario == 'settings') {
          h.tunnel.emitState(
            const VpnRuntimeState(phase: VpnRuntimePhase.idle),
          );
        }
        if (scenario == 'cancel') await h.controller.requestUserDisconnect();
        await pumpEventQueue();
        expect(api.requestsClosed, 0);
        api.opened.complete();
        await settle(h);
        expect(api.requestsClosed, scenario == 'visible' ? 1 : 0);
        if (scenario != 'visible') {
          expect(api.bytes, 0);
          expect(api.aborts, greaterThan(0));
          expect(h.tunnel.openVpnConnections, isEmpty);
        }
        if (scenario == 'hidden') {
          expect(h.controller.isConnected, isTrue);
          h.api.hooks.remove('renewOpenVpnProfile');
          await comeBack(h);
          expect(h.tunnel.openVpnConnections, hasLength(1));
        }
      });
    }

    test('a pending operation can extend the resend pause', () async {
      final (h, _) = await dueHarness();
      h.api.ipFailures['renewOpenVpnProfile'] = [
        suspended,
        const ApiException(
          statusCode: 409,
          errorCode: 'openvpn_operation_pending',
          retryAfterSeconds: 7,
        ),
      ];
      await comeBack(h);
      expect(waits, const [Duration(seconds: 7)]);
      expect(h.api.csrRequests, hasLength(3));
    });

    for (final seconds in [2, 6, 15, 30, 60]) {
      test('the server queue requests a $seconds second wait', () async {
        final (h, _) = await dueHarness();
        h.api.ipFailures['renewOpenVpnProfile'] = [
          ApiException(
            statusCode: 409,
            errorCode: 'openvpn_operation_pending',
            retryAfterSeconds: seconds,
          ),
        ];
        await comeBack(h);
        expect(h.tunnel.deferredOpenVpnRequests, [
          'user-a/device-current $seconds',
        ]);
        if (seconds > 30) {
          expect(waits, isEmpty);
          expect(h.controller.isConnecting, isFalse);
          await comeBack(h);
          expect(h.api.csrRequests, hasLength(1));
          expect(h.tunnel.openVpnConnections, isEmpty);
          h.tunnel.openVpnRetryAfterSeconds = null;
          await comeBack(h);
        } else {
          expect(waits, [Duration(seconds: seconds)]);
        }
        expect(h.api.csrRequests, hasLength(2));
        expect(h.api.csrRequests.map((call) => call.$2).toSet(), hasLength(1));
        expect(h.tunnel.openVpnConnections, hasLength(1));
        expect(h.controller.isConnected, isTrue);
      });
    }

    for (final action in ['stop', 'signOut', 'resume']) {
      test('$action during a queued thirty-second delay', () async {
        final waiting = Completer<Duration>();
        final release = Completer<void>();
        final (h, _) = await dueHarness(
          delay: (pause) {
            waiting.complete(pause);
            return release.future;
          },
        );
        h.api.ipFailures['renewOpenVpnProfile'] = [
          const ApiException(
            statusCode: 409,
            errorCode: 'openvpn_operation_pending',
            retryAfterSeconds: 30,
          ),
        ];
        await h.controller.onAppResumed();
        expect(await waiting.future, const Duration(seconds: 30));
        expect(h.controller.canCancelConnectionAttempt, isTrue);
        if (action == 'resume') {
          h.controller.onAppPaused();
          await h.controller.onAppResumed();
          await pumpEventQueue();
          expect(h.api.csrRequests, hasLength(1));
          expect(h.controller.isConnecting, isTrue);
          h.tunnel.openVpnRetryAfterSeconds = null;
          release.complete();
          await settle(h);
          await comeBack(h);
          expect(h.api.csrRequests, hasLength(2));
          expect(h.tunnel.openVpnConnections, hasLength(1));
          expect(h.controller.isConnected, isTrue);
          return;
        }
        if (action == 'stop') {
          await h.controller.cancelConnectionAttempt();
        } else {
          await h.controller.signOut();
        }
        expect(h.controller.isConnecting, isFalse);
        h.tunnel.openVpnRetryAfterSeconds = null;
        release.complete();
        await settle(h);
        await comeBack(h);
        expect(h.api.csrRequests, hasLength(1));
        expect(h.tunnel.openVpnConnections, isEmpty);
      });
    }

    test('network losses after a queue hint keep short retries', () async {
      final (h, _) = await dueHarness();
      h.api.ipFailures['renewOpenVpnProfile'] = [pending, suspended, suspended];
      await comeBack(h);
      expect(waits, List.filled(3, const Duration(seconds: 2)));
      expect(h.api.csrRequests, hasLength(4));
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    test('an unreadable initial 409 alone never confirms a rotation', () async {
      final (h, log) = await dueHarness();
      h.api.ipFailures['renewOpenVpnProfile'] = [
        ApiException.fromResponse(statusCode: 409, body: '{'),
      ];
      await comeBack(h);
      expectStillProtected(h, log);
      expect(waits, isEmpty);
      expect(h.api.csrRequests, hasLength(1));
    });

    test('the previous queue hint does not apply to a new CSR', () async {
      final (h, _) = await dueHarness();
      h.api.ipFailures['renewOpenVpnProfile'] = [
        pending,
        const ApiException(
          statusCode: 409,
          errorCode: 'openvpn_renewal_expired',
        ),
        ApiException.fromResponse(statusCode: 409, body: '{'),
      ];
      await comeBack(h);
      h.tunnel.openVpnRetryAfterSeconds = null;
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(3));
      expect(h.api.csrRequests[0].$2, h.api.csrRequests[1].$2);
      expect(h.api.csrRequests[2].$2, isNot(h.api.csrRequests[1].$2));
      expect(h.tunnel.openVpnConnections, isEmpty);
    });

    test('a definitive refusal after an acknowledged queue ends it', () async {
      final (h, _) = await dueHarness();
      h.api.ipFailures['renewOpenVpnProfile'] = [
        pending,
        const ApiException(
          statusCode: 409,
          errorCode: 'openvpn_profile_exists',
        ),
      ];
      await comeBack(h);
      h.tunnel.openVpnRetryAfterSeconds = null;
      await comeBack(h);
      expect(waits, [const Duration(seconds: 2)]);
      expect(h.api.csrRequests, hasLength(2));
      expect(h.tunnel.openVpnConnections, isEmpty);
    });

    test('a queued rotation survives a cut 409 on a later return', () async {
      final (h, _) = await dueHarness();
      h.api.ipFailures['renewOpenVpnProfile'] = [
        const ApiException(
          statusCode: 409,
          errorCode: 'openvpn_operation_pending',
          retryAfterSeconds: 60,
        ),
        ApiException.fromResponse(statusCode: 409, body: '{'),
      ];
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(1));
      h.tunnel.openVpnRetryAfterSeconds = null;
      await comeBack(h);
      expect(waits, [const Duration(seconds: 2)]);
      expect(h.api.csrRequests, hasLength(3));
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    test('a device change ends its deferred automatic rotation', () async {
      final (h, _) = await dueHarness();
      h.api.ipFailures['renewOpenVpnProfile'] = [
        const ApiException(
          statusCode: 409,
          errorCode: 'openvpn_operation_pending',
          retryAfterSeconds: 60,
        ),
      ];
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(1));
      h.tunnel.openVpnRetryAfterSeconds = null;
      h.controller.currentDeviceId = 'device-next';
      h.controller.currentDeviceId = 'device-current';
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(1));
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isConnecting, isFalse);
    });

    for (final (label, failures, seconds) in [
      (
        'a day-long gateway delay',
        const [
          ApiException(
            statusCode: 503,
            errorCode: 'api_error',
            retryAfterSeconds: 86400,
          ),
        ],
        86400,
      ),
      ('a delay on the last resend', [pending, pending, pending, pending], 2),
    ]) {
      test('$label releases controls and defers the next return', () async {
        final (h, _) = await dueHarness();
        h.api.ipFailures['renewOpenVpnProfile'] = List.of(failures);
        await comeBack(h);
        expect(h.controller.isConnecting, isFalse);
        expect(h.controller.isIdentityBusy, isFalse);
        expect(h.tunnel.openVpnConnections, isEmpty);
        // Cancellation can release the controls during any of these waits.
        // Each deadline must already be known by the device at that point.
        expect(
          h.tunnel.deferredOpenVpnRequests,
          List.filled(failures.length, 'user-a/device-current $seconds'),
        );
        expect(waits, failures.length == 1 ? isEmpty : legacyQueuePauses);
        await comeBack(h);
        expect(h.api.csrRequests, hasLength(failures.length));
        h.tunnel.openVpnRetryAfterSeconds = null;
        await comeBack(h);
        expect(h.api.csrRequests, hasLength(failures.length + 1));
        expect(h.tunnel.openVpnConnections, hasLength(1));
      });
    }

    test(
      'cancellation during the first Retry-After prevents a resend',
      () async {
        final waiting = Completer<Duration>();
        final release = Completer<void>();
        final (h, _) = await dueHarness(
          delay: (wait) {
            waiting.complete(wait);
            return release.future;
          },
        );
        h.api.ipFailures['renewOpenVpnProfile'] = [pending];
        await h.controller.onAppResumed();
        expect(await waiting.future, const Duration(seconds: 2));
        expect(h.api.csrRequests, hasLength(1));
        await h.controller.cancelConnectionAttempt();
        release.complete();
        await settle(h);
        await comeBack(h);
        expect(h.api.csrRequests, hasLength(1));
        expect(h.tunnel.openVpnConnections, isEmpty);
      },
    );

    test('a node still not done is asked again, two seconds apart', () async {
      final (h, log) = await dueHarness();
      h.api.ipFailures['renewOpenVpnProfile'] = [pending, pending, pending];
      await comeBack(h);
      // Repeated short hints from a legacy queue reserve the final resend
      // for its first possible retry, fifteen seconds after the first hint.
      expect(waits, legacyQueuePauses);
      expect(h.api.csrRequests, hasLength(4));
      expect(log.where((call) => call == 'native.disconnect'), hasLength(1));
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
    });

    for (final String stage in ['dns', 'connect', 'tls']) {
      test('a request that never left ($stage) keeps the tunnel, and the next '
          'return sends it', () async {
        final (h, log) = await dueHarness();
        h.api.ipFailures['renewOpenVpnProfile'] = [
          ApiNetworkException(stage: stage),
        ];
        await comeBack(h);
        expectStillProtected(h, log);
        expect(h.api.csrRequests, hasLength(1));
        expect(h.controller.notice?.diagnosticCode, startsWith('API-NETWORK'));

        h.controller.clearNotice();
        await comeBack(h);
        expect(h.api.csrRequests, hasLength(2));
        expect(log, isNot(contains('native.disconnect')));
        expect(h.tunnel.openVpnConnections, hasLength(1));
        expect(h.controller.notice, isNull);
      });
    }

    testWidgets('an answer that does not come is given up after ten '
        'seconds', (tester) async {
      late final (_RestoredHarness, List<String>) due;
      await tester.runAsync(() async => due = await dueHarness());
      final (h, log) = due;
      final silence = Completer<void>();
      h.api.hooks['renewOpenVpnProfile'] = () {
        log.add('api.renewOpenVpnProfile');
        h.api.hooks['renewOpenVpnProfile'] = () async =>
            log.add('api.renewOpenVpnProfile');
        return silence.future;
      };
      await h.controller.onAppResumed();
      await tester.pump(const Duration(milliseconds: 9900));
      expect(log.last, 'api.renewOpenVpnProfile');
      expect(h.controller.isConnected, isTrue);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(log, resentRenewal);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
      silence.complete();
      await tester.pumpAndSettle();
      expect(log, resentRenewal);
    });

    test('iOS is told of the whole renewal, the requests without the tunnel '
        'included', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final tunnel = _AmneziaTunnel();
      final (h, log) = await dueHarness(withTunnel: tunnel);
      tunnel.appRequests.clear();
      final told = <String, List<bool>>{};
      for (final step in ['disconnect', 'connectOpenVpn']) {
        final run = tunnel.hooks[step]!;
        tunnel.hooks[step] = () {
          told[step] = List.of(tunnel.appRequests);
          return run();
        };
      }
      h.api.ipFailures['renewOpenVpnProfile'] = [suspended];
      await comeBack(h);
      expect(log, resentRenewal);
      expect(told, {
        'disconnect': [true],
        'connectOpenVpn': [true],
      });
      expect(tunnel.appRequests, [true, false]);
    });

    /// Every answer lost, with the tunnel then without it.
    Future<(_RestoredHarness, List<String>)> interruptedHarness() async {
      final (h, log) = await dueHarness();
      h.api.renewOpenVpnFailure = suspended;
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 4);
      expect(log.last, 'api.renewOpenVpnProfile');
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice?.diagnosticCode, startsWith('API-NETWORK'));
      log.clear();
      return (h, log);
    }

    test('a renewal that could not end is taken up again at each '
        'return', () async {
      final (h, log) = await interruptedHarness();
      // Still no network: the device list is not even read.
      h.api.listDevicesFailure = const ApiNetworkException(stage: 'dns');
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 4);
      expect(h.controller.notice, isNotNull);

      h.api
        ..listDevicesFailure = null
        ..renewOpenVpnFailure = null;
      await comeBack(h);
      expect(log.last, 'native.connectOpenVpn');
      expect(log, isNot(contains('native.disconnect')));
      expect(h.api.renewOpenVpnCalls, 5);
      expect(h.api.csrRequests.map((call) => call.$2).toSet(), hasLength(1));
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
    });

    test('audit7 a protocol change and back cancels an interrupted '
        'renewal', () async {
      final (h, log) = await interruptedHarness();
      final initial = h.controller.protocolPreference;
      await h.controller.selectProtocol(VpnProtocol.wireGuard);
      expect(h.controller.protocolPreference, isNot(initial));
      await h.controller.selectProtocolPreference(initial);
      expect(h.controller.protocolPreference, initial);
      h.api.renewOpenVpnFailure = null;
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 4);
      expect(log, isNot(contains('native.connectOpenVpn')));
      expect(h.controller.isConnected, isFalse);
    });

    test('a location change and back cancels an interrupted renewal', () async {
      final (h, log) = await interruptedHarness();
      final initial = h.controller.selectedLocation!;
      await h.controller.selectLocation(_frankfurt02);
      expect(h.controller.selectedLocation?.id, isNot(initial.id));
      await h.controller.selectLocation(initial);
      h.api.renewOpenVpnFailure = null;
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 4);
      expect(log, isNot(contains('native.connectOpenVpn')));
    });

    test('saving the same protocol keeps an interrupted renewal', () async {
      final (h, log) = await interruptedHarness();
      final preference = h.controller.protocolPreference;
      await h.controller.selectProtocolPreference(preference);
      h.api.renewOpenVpnFailure = null;
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 5);
      expect(log, contains('native.connectOpenVpn'));
    });

    test('a refusal met without the tunnel ends the renewal', () async {
      final (h, log) = await interruptedHarness();
      h.api.renewOpenVpnFailure = const ApiException(
        statusCode: 402,
        errorCode: 'subscription_required',
      );
      h.api.profilesByToken['session-a'] = const UserProfile(
        userId: 'user-a',
        emailVerified: true,
        canUseVpn: false,
      );
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 5);
      expect(h.controller.notice?.messageKey, 'guest.premiumRequired');
      h.controller.clearNotice();
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 5);
      expect(log, isNot(contains('native.connectOpenVpn')));
      expect(h.controller.notice, isNull);
    });

    for (final (String name, Future<void> Function(VpnAppController) act) in [
      ('a stop', (c) => c.disconnect()),
      ('another location', (c) => c.selectLocation(_frankfurt02)),
      ('another protocol', (c) => c.selectProtocol(VpnProtocol.wireGuard)),
      (
        'a new session',
        (c) async {
          await c.signOut();
          await c.signIn(email: 'client@example.test', password: 'secret');
        },
      ),
    ]) {
      test('$name leaves the VPN off at the next return', () async {
        final (h, log) = await interruptedHarness();
        h.api.renewOpenVpnFailure = null;
        await act(h.controller);
        await pumpEventQueue();
        await comeBack(h);
        expect(h.api.renewOpenVpnCalls, 4);
        expect(log, isNot(contains('native.connectOpenVpn')));
        expect(h.controller.isConnected, isFalse);
      });
    }

    test('a tunnel started, then stopped, from Settings is not started '
        'again', () async {
      final (h, log) = await interruptedHarness();
      h.api.renewOpenVpnFailure = null;
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 4);
      expect(log, isNot(contains('native.connectOpenVpn')));
      expect(h.controller.isConnected, isFalse);
    });

    test('a cancellation while the tunnel is stopped sends and starts nothing '
        'more', () async {
      final (h, log) = await dueHarness();
      final answer = Completer<void>();
      h.api.ipFailures['renewOpenVpnProfile'] = [suspended];
      h.tunnel.hooks['disconnect'] = () async {
        log.add('native.disconnect');
        h.api.hooks['renewOpenVpnProfile'] = () => answer.future;
      };
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(h.controller.isConnecting, isTrue);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.canCancelConnectionAttempt, isTrue);
      await h.controller.cancelConnectionAttempt();
      answer.complete();
      await settle(h);
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(2));
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice, isNull);
    });

    test('a refusal of the API with a gateway status waits its hour', () async {
      final (h, log) = await dueHarness();
      h.api.renewOpenVpnFailure = const ApiException(
        statusCode: 503,
        errorCode: 'openvpn_signer_unavailable',
      );
      await comeBack(h);
      expectStillProtected(h, log);
      expect(h.controller.notice, isNotNull);
      h.controller.clearNotice();
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.controller.notice, isNull);
    });

    /// A renewal whose request has left, and the answer it waits for.
    Future<(_RestoredHarness, List<String>, Completer<void>)>
    requestedHarness() async {
      final (h, log) = await dueHarness();
      final answer = Completer<void>();
      h.api.hooks['renewOpenVpnProfile'] = () {
        log.add('api.renewOpenVpnProfile');
        return answer.future;
      };
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(log.last, 'api.renewOpenVpnProfile');
      return (h, log, answer);
    }

    test('a request lost while the app was hidden is sent again once, '
        'whatever returns found it under way', () async {
      final (h, log, answer) = await requestedHarness();
      // The second leave and return are answered by the same new request.
      for (var returns = 0; returns < 2; returns++) {
        h.controller.onAppPaused();
        await h.controller.onAppResumed();
        await pumpEventQueue();
      }
      expect(h.tunnel.openVpnCsrCalls, hasLength(1));
      h.api.hooks['renewOpenVpnProfile'] = () async =>
          log.add('api.renewOpenVpnProfile');
      answer.completeError(suspended);
      await settle(h);
      expect(h.tunnel.openVpnCsrCalls, hasLength(2));
      expect(
        h.tunnel.openVpnCsrCalls.where((call) => call.replacePending),
        isEmpty,
      );
      expect(log, resentRenewal);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
    });

    test('a return that found it under way takes it up again, and tells a '
        'second failure', () async {
      final (h, log, answer) = await requestedHarness();
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await pumpEventQueue();
      h.api
        ..hooks.remove('renewOpenVpnProfile')
        ..renewOpenVpnFailure = suspended;
      answer.completeError(suspended);
      await settle(h);
      await settle(h);
      expect(log.where((call) => call == 'native.disconnect'), hasLength(1));
      expect(h.tunnel.openVpnCsrCalls, hasLength(8));
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice?.diagnosticCode, startsWith('API-NETWORK'));
    });

    // iOS lets the work under way end ([VpnAppRequestGateway]).
    test('a request lost while the app is still hidden is sent again then, '
        'without a notice', () async {
      final (h, log, answer) = await requestedHarness();
      h.controller.onAppPaused();
      h.api.hooks['renewOpenVpnProfile'] = () async =>
          log.add('api.renewOpenVpnProfile');
      answer.completeError(suspended);
      await settle(h);
      expect(log, resentRenewal);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
      await comeBack(h);
      expect(log, resentRenewal);
    });

    test('a refusal received by a hidden app is neither shown nor '
        'repeated', () async {
      final (h, log, answer) = await requestedHarness();
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await pumpEventQueue();
      answer.completeError(
        const ApiException(
          statusCode: 403,
          errorCode: 'email_verification_required',
        ),
      );
      await settle(h);
      expectStillProtected(h, log);
      expect(h.tunnel.openVpnCsrCalls, hasLength(1));
      expect(h.controller.notice, isNull);
      // What it says of the account is kept.
      expect(h.controller.mayNeedEmailVerification, isTrue);
      await comeBack(h);
      expect(h.tunnel.openVpnCsrCalls, hasLength(1));
    });

    test('a tunnel stopped from Settings, and its request lost with it, show '
        'nothing', () async {
      final (h, log, answer) = await requestedHarness();
      h.controller.onAppPaused();
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      answer.completeError(suspended);
      await settle(h);
      await comeBack(h);
      expect(h.tunnel.openVpnCsrCalls, hasLength(1));
      expect(log, isNot(contains('native.connectOpenVpn')));
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice, isNull);
    });

    test('a reconnection failed while the app was hidden is still '
        'shown', () async {
      final (h, _, answer) = await requestedHarness();
      h.tunnel.hooks['connectOpenVpn'] = () async {
        h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await pumpEventQueue();
        throw const NativeVpnException('openvpn_connection_timeout');
      };
      h.controller.onAppPaused();
      answer.complete();
      await settle(h);
      await comeBack(h);
      expect(h.controller.isConnected, isFalse);
      expect(h.tunnel.openVpnCsrCalls, hasLength(1));
      expect(
        h.controller.notice?.arguments['code'],
        'openvpn_connection_timeout',
      );
    });

    void ipv6Unavailable(_RestoredHarness h) {
      h.api
        ..locationsResult = [
          Location(
            id: _frankfurt.id,
            city: _frankfurt.city,
            countryCode: _frankfurt.countryCode,
            displayName: _frankfurt.displayName,
            supportedProtocols: _frankfurt.supportedProtocols,
            supportsIpv6: true,
          ),
        ]
        ..ipFailures['renewOpenVpnProfile'] = [
          const ApiException(statusCode: 503, errorCode: 'ipv6_unavailable'),
        ];
    }

    test('an IPv4 fallback while the app was hidden is not shown', () async {
      final (h, _) = await dueHarness();
      ipv6Unavailable(h);
      // Hide while the second POST is already in flight. Its answer can
      // contain the replacement certificate and must still be applied.
      h.api.hooks['renewOpenVpnProfile'] = () async {
        if (h.api.csrRequests.length == 1) h.controller.onAppPaused();
      };
      await h.controller.onAppResumed();
      await settle(h);
      expect(h.api.csrRequests, hasLength(2));
      expect(h.api.ipRequests.where((e) => e.$1 == 'renewOpenVpnProfile'), [
        ('renewOpenVpnProfile', true),
        ('renewOpenVpnProfile', false),
      ]);
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
    });

    test('hiding before the IPv4 fallback defers it to the return', () async {
      final (h, log) = await dueHarness();
      ipv6Unavailable(h);
      h.api.hooks['renewOpenVpnProfile'] = () async =>
          h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await settle(h);
      expect(h.api.csrRequests, hasLength(1));
      expectStillProtected(h, log);
      expect(h.controller.notice, isNull);
      h.api.hooks.remove('renewOpenVpnProfile');
      ipv6Unavailable(h);
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(3));
      expect(h.api.csrRequests.map((e) => e.$2).toSet(), hasLength(1));
      expect(h.api.ipRequests.where((e) => e.$1 == 'renewOpenVpnProfile'), [
        ('renewOpenVpnProfile', true),
        ('renewOpenVpnProfile', true),
        ('renewOpenVpnProfile', false),
      ]);
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(h.controller.isConnected, isTrue);
    });

    test('hiding while IPv4 fallback opens prevents HTTP writes', () async {
      final (h, log) = await dueHarness();
      ipv6Unavailable(h);
      final second = DelayedHttpOpening();
      h.api.hooks['renewOpenVpnProfile'] = () async {
        if (h.api.csrRequests.length == 1) await second.send();
      };
      await h.controller.onAppResumed();
      await second.opening.future.timeout(const Duration(seconds: 5));
      h.controller.onAppPaused();
      second.opened.complete();
      await settle(h);
      expect(second.bytes, 0);
      expect(second.requestsClosed, 0);
      expect(h.api.csrRequests, hasLength(1));
      expectStillProtected(h, log);
      h.api.hooks.remove('renewOpenVpnProfile');
      await comeBack(h);
      expect(h.api.csrRequests, hasLength(2));
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    for (final bool back in [false, true]) {
      test('a device list lost by an app hidden before the request '
          '${back ? 'and back since ' : ''}costs neither a notice nor an '
          'hour', () async {
        final (h, log) = await dueHarness();
        final answer = Completer<void>();
        h.api.hooks['listDevices'] = () => answer.future;
        await h.controller.onAppResumed();
        await pumpEventQueue();
        expect(h.controller.isConnecting, isTrue);
        h.controller.onAppPaused();
        if (back) {
          await h.controller.onAppResumed();
          await pumpEventQueue();
        }
        h.api.hooks.remove('listDevices');
        answer.completeError(const ApiNetworkException());
        await settle(h);
        expect(h.controller.notice, isNull);
        if (!back) {
          expect(h.api.renewOpenVpnCalls, 0);
          await comeBack(h);
        }
        expect(log, renewal);
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.notice, isNull);
      });
    }

    test('a certificate issued but refused by native code before the stop is '
        'asked for again at the next return', () async {
      final (h, log) = await dueHarness();
      final connect = h.tunnel.hooks['connectOpenVpn']!;
      h.tunnel.hooks['connectOpenVpn'] = () async =>
          throw const NativeVpnException('vpn_permission_denied');
      await comeBack(h);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNotNull);
      expect(h.api.renewOpenVpnCalls, 1);

      h.tunnel.hooks['connectOpenVpn'] = connect;
      h.controller.clearNotice();
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 2);
      expect(h.api.csrRequests.map((call) => call.$2).toSet(), hasLength(1));
      expect(log.last, 'native.connectOpenVpn');
      expect(h.controller.openVpnCertificate?.notAfter, renewed);
      expect(h.controller.notice, isNull);
    });

    test('and at once by a return that came before that refusal', () async {
      final (h, log, answer) = await requestedHarness();
      final connect = h.tunnel.hooks['connectOpenVpn']!;
      h.tunnel.hooks['connectOpenVpn'] = () async {
        h.tunnel.hooks['connectOpenVpn'] = connect;
        throw const NativeVpnException('vpn_permission_denied');
      };
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await pumpEventQueue();
      answer.complete();
      await settle(h);
      expect(h.tunnel.openVpnCsrCalls, hasLength(2));
      expect(
        log.where((call) => call == 'native.connectOpenVpn'),
        hasLength(1),
      );
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
    });

    test('the device list a renewal reads retires the notice of its last '
        'failure', () async {
      final (h, log) = await dueHarness();
      h.api.listDevicesFailure = const ApiNetworkException();
      await h.controller.refreshDevices();
      await pumpEventQueue();
      expect(h.controller.notice, isNotNull);
      h.api.listDevicesFailure = null;
      await comeBack(h);
      expect(log, renewal);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
    });

    const earlier = AppNotice(
      titleKey: 'notice.earlier.title',
      messageKey: 'notice.earlier.message',
    );

    test('a notice closed while a renewal waits for its answer stays '
        'closed', () async {
      final (h, log) = await dueHarness();
      final answer = Completer<void>();
      h.api.hooks['renewOpenVpnProfile'] = () => answer.future;
      h.controller.notice = earlier;
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(h.controller.isConnecting, isTrue);
      expect(h.controller.notice, same(earlier));
      h.controller.clearNotice();
      answer.complete();
      await settle(h);
      expect(log.last, 'native.connectOpenVpn');
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
    });

    test('a definitive refusal keeps the tunnel and is not repeated at each '
        'return', () async {
      final (h, log) = await dueHarness();
      h.api.renewOpenVpnFailure = const ApiException(
        statusCode: 409,
        errorCode: 'openvpn_renewal_expired',
      );
      await comeBack(h);
      expectStillProtected(h, log);
      // One new key, for one more request.
      expect(h.api.renewOpenVpnCalls, 2);
      expect(h.tunnel.openVpnCsrCalls.last.replacePending, isTrue);
      expect(h.controller.notice?.arguments['code'], 'openvpn_renewal_expired');

      h.controller.clearNotice();
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 2);
      expect(h.controller.notice, isNull);
      expect(h.controller.isConnected, isTrue);
    });

    test(
      'a pending renewal that expired is replaced beside the tunnel',
      () async {
        final (h, log) = await dueHarness();
        h.api.ipFailures['renewOpenVpnProfile'] = [
          const ApiException(
            statusCode: 409,
            errorCode: 'openvpn_renewal_expired',
          ),
        ];
        await comeBack(h);
        expect(log, [
          'api.locations',
          'native.getOrCreateOpenVpnCsr',
          'api.renewOpenVpnProfile',
          'native.getOrCreateOpenVpnCsr',
          'api.renewOpenVpnProfile',
          'native.connectOpenVpn',
        ]);
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.notice, isNull);
      },
    );

    test('the hourly limit keeps the tunnel and is waited for', () async {
      final (h, log) = await dueHarness();
      h.api.renewOpenVpnFailure = const ApiException(
        statusCode: 429,
        errorCode: 'rate_limited',
        retryAfterSeconds: 1800,
      );
      await comeBack(h);
      expectStillProtected(h, log);
      expect(h.controller.notice?.messageKey, 'notice.retryAfter');
      expect(h.tunnel.deferredOpenVpnRequests, ['user-a/device-current 1800']);

      h.controller.clearNotice();
      await comeBack(h);
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.controller.notice, isNull);
      expect(h.controller.isConnected, isTrue);
    });

    test('a revoked profile is cleaned by native code, which stops its '
        'tunnel', () async {
      final (h, log) = await dueHarness();
      final String csr = h.tunnel.openVpnCsr;
      h.api.renewOpenVpnFailure = const ApiException(
        statusCode: 409,
        errorCode: 'openvpn_profile_revoked',
      );
      h.tunnel.hooks['cleanRevokedOpenVpnIdentity'] = () async {
        log.add('native.cleanRevokedOpenVpnIdentity');
        h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      };
      await comeBack(h);
      expect(log.last, 'native.cleanRevokedOpenVpnIdentity');
      expect(log, isNot(contains('native.disconnect')));
      expect(h.tunnel.revocationCleanupCalls, [
        'user-a/device-current/${sha256.convert(utf8.encode(csr))}',
      ]);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isConnected, isFalse);
      expect(h.controller.notice?.messageKey, 'openvpnCleanup.complete');
    });

    test('an app hidden during the request still has its tunnel, then '
        'reconnects once answered', () async {
      final (h, log) = await dueHarness();
      final answer = Completer<void>();
      h.api.hooks['renewOpenVpnProfile'] = () {
        log.add('api.renewOpenVpnProfile');
        return answer.future;
      };
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(log.last, 'api.renewOpenVpnProfile');
      h.controller.onAppPaused();
      await pumpEventQueue();
      expect(h.controller.isConnected, isTrue);
      expect(log, isNot(contains('native.disconnect')));

      // Answered in time: the certificate in use is revoked, and the native
      // call runs under a background task of its own.
      answer.complete();
      await settle(h);
      expect(log, renewal);
      expect(h.controller.isConnected, isTrue);
    });

    test('a stop during the request cancels the reconnection', () async {
      final (h, log) = await dueHarness();
      final answer = Completer<void>();
      h.api.hooks['renewOpenVpnProfile'] = () => answer.future;
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(h.controller.isConnecting, isTrue);
      await h.controller.cancelConnectionAttempt();
      answer.complete();
      await settle(h);
      expect(log.last, 'native.disconnect');
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice, isNull);
    });

    test('a tunnel stopped from Settings during the request stays '
        'stopped', () async {
      final (h, log) = await dueHarness();
      final answer = Completer<void>();
      h.api.hooks['renewOpenVpnProfile'] = () => answer.future;
      await h.controller.onAppResumed();
      await pumpEventQueue();
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      answer.complete();
      await settle(h);
      expect(log, isNot(contains('native.connectOpenVpn')));
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice, isNull);
    });

    test('a tunnel stopped from Settings before the request sends '
        'none', () async {
      final (h, log) = await dueHarness();
      h.api.hooks['locations'] = () async {
        h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await pumpEventQueue();
      };
      await comeBack(h);
      expect(log, isEmpty);
      expect(h.api.renewOpenVpnCalls, 0);
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.notice, isNull);
    });

    // The server may cut a tunnel whose certificate it refuses.
    test('a tunnel cut before the request is renewed and '
        'reconnected', () async {
      final (h, log) = await dueHarness();
      h.api.hooks['locations'] = () async {
        h.tunnel.emitState(
          VpnRuntimeState.fromWire(const {
            'status': 'error',
            'protocol': 'openvpn',
            'message_code': 'tunnel_disconnected',
          }),
        );
        await pumpEventQueue();
      };
      h.controller.notice = earlier;
      await comeBack(h);
      expect(log, ['native.disconnect', ...renewal.skip(1)]);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, same(earlier));
    });

    test('a failed reconnection keeps the native reason', () async {
      final (h, log) = await dueHarness();
      h.tunnel.hooks['connectOpenVpn'] = () async {
        log.add('native.connectOpenVpn');
        h.tunnel.emitState(
          VpnRuntimeState.fromWire(const {
            'status': 'error',
            'protocol': 'openvpn',
            'message_code': 'openvpn_connection_timeout',
          }),
        );
        await pumpEventQueue();
        throw const NativeVpnException('openvpn_connection_timeout');
      };
      await comeBack(h);
      expect(log, renewal);
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
      final notice = h.controller.notice;
      expect(notice?.titleKey, 'notice.native.title');
      expect(notice?.messageKey, 'notice.native.message');
      expect(notice?.arguments['code'], 'openvpn_connection_timeout');
      expect(notice?.diagnosticCode, contains('openvpn_connection_timeout'));
    });

    test(
      'a stop from Settings during the reconnection is no failure',
      () async {
        final (h, log) = await dueHarness();
        h.tunnel.hooks['connectOpenVpn'] = () {
          log.add('native.connectOpenVpn');
          return _stopFromSettings(h.tunnel, VpnProtocol.openVpn);
        };
        await comeBack(h);
        expect(log, renewal);
        expect(h.controller.isConnecting, isFalse);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(h.controller.notice, isNull);
      },
    );

    test('audit7 a 401 and a temporary session refresh failure keep OpenVPN '
        'running', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final store = _Audit7DelayedAccessStore();
      final h = await _restoredHarness(
        events: [],
        withStore: store,
        migrationDelay: (_) async {},
        prepare: (api, _, tunnel) {
          api.deviceListResult = _devices(
            'device-current',
            location: _listed(_frankfurt),
            openVpn: true,
          );
          api.renewOpenVpnFailure = const ApiException(
            statusCode: 401,
            errorCode: 'unauthorized',
          );
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            DateTime.now().toUtc().add(const Duration(days: 2)),
          );
        },
      );
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      expect(h.controller.isConnected, isTrue);
      final stops = h.tunnel.disconnectCalls;
      await comeBack(h);
      expect(store.forced, greaterThan(0));
      expect(h.controller.isSignedIn, isTrue);
      expect(
        (
          connected: h.controller.isConnected,
          stops: h.tunnel.disconnectCalls - stops,
          posts: h.api.renewOpenVpnCalls,
        ),
        (connected: true, stops: 0, posts: 1),
        reason: 'The service refused the certificate request explicitly.',
      );
    });

    Future<void> rotationAfterRefusal(
      WidgetTester tester, {
      bool hidden = false,
      VpnProtocol? replacement,
    }) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final store = _SlowForcedAccessStore();
      final h = await _restoredHarness(
        events: [],
        withStore: store,
        prepare: (api, _, tunnel) {
          api.deviceListResult = _devices(
            'device-current',
            location: _listed(_frankfurt),
            openVpn: true,
          );
          api.openVpnActivation = _openVpnActivation('device-current');
          api.ipFailures['renewOpenVpnProfile'] = [
            const ApiException(statusCode: 401, errorCode: 'unauthorized'),
          ];
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            soon,
          );
        },
      );
      try {
        h.tunnel.emitConnected(VpnProtocol.openVpn);
        await tester.pump();
        final tokens = <String?>[];
        h.api.hooks['renewOpenVpnProfile'] = () async {
          tokens.add(h.controller.token);
        };
        await h.controller.onAppResumed();
        await tester.pump(const Duration(seconds: 11));
        expect(store.refreshing, isTrue);
        expect(tokens, ['session-a']);
        expect(h.tunnel.disconnectCalls, 0);
        expect(h.controller.isConnected, isTrue);
        if (hidden) h.controller.onAppPaused();
        if (replacement != null) {
          h.tunnel.emitState(
            const VpnRuntimeState(phase: VpnRuntimePhase.idle),
          );
          await tester.pump();
          h.tunnel.emitConnected(replacement);
          await tester.pump();
        }
        store.release.complete();
        await tester.pumpAndSettle();
        if (hidden || replacement != null) {
          expect(tokens, ['session-a']);
          expect(h.tunnel.disconnectCalls, 0);
          expect(h.tunnel.openVpnConnections, isEmpty);
          expect(h.controller.isConnected, isTrue);
          if (replacement != null) return;
          await h.controller.onAppResumed();
          await tester.pumpAndSettle();
        }
        expect(tokens, ['session-a', 'rotated']);
        expect(h.tunnel.disconnectCalls, 0);
        expect(h.tunnel.openVpnConnections, hasLength(1));
      } finally {
        debugDefaultTargetPlatformOverride = null;
        await h.close();
      }
    }

    testWidgets(
      'a slow access rotation after 401 gets just one new POST',
      (tester) => rotationAfterRefusal(tester),
    );
    testWidgets(
      'hiding during rotation after 401 defers the POST to the next return',
      (tester) => rotationAfterRefusal(tester, hidden: true),
    );
    for (final protocol in [VpnProtocol.wireGuard, VpnProtocol.openVpn]) {
      testWidgets(
        'a replacement $protocol tunnel during rotation cancels renewal',
        (tester) => rotationAfterRefusal(tester, replacement: protocol),
      );
    }

    test('a native refusal before the request names itself and keeps the '
        'tunnel', () async {
      final (h, log) = await dueHarness();
      h.tunnel.hooks['getOrCreateOpenVpnCsr'] = () async =>
          throw const NativeVpnException('openvpn_identity_store_failed');
      await comeBack(h);
      expectStillProtected(h, log);
      expect(h.api.renewOpenVpnCalls, 0);
      expect(
        h.controller.notice?.arguments['code'],
        'openvpn_identity_store_failed',
      );
      // No certificate was issued: not repeated at each return.
      h.controller.clearNotice();
      await comeBack(h);
      expect(h.controller.notice, isNull);
    });
  });

  group('API connections kept from a stopped tunnel', () {
    Future<(VpnAppController, _FakeTunnel, _ReusingApi, List<String>)>
    connectedHarness(VpnProtocol protocol) async {
      final events = <String>[];
      final api = _ReusingApi(events)
        ..profilesByToken['session-a'] = _profile('user-a')
        ..deviceListResult = _devices('device-current')
        ..locationsResult = const [_frankfurt, _frankfurt02]
        ..deviceConfiguration = _wireGuardConfigurationFor('device-current');
      final store = _FakeSessionStore()
        ..storedSession = _session('session-a')
        ..deviceIds['user-a'] = 'device-current';
      final tunnel = _FakeTunnel(events: events);
      final controller = _controller(
        api: api,
        store: store,
        preferences: _FakePreferences()
          ..selectedProtocol = protocol.name.toLowerCase()
          ..selectedLocation = _frankfurt.id,
        tunnel: tunnel,
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });
      await controller.initialize();
      tunnel.emitConnected(protocol);
      await pumpEventQueue();
      for (final call in ['locations', 'listDevices']) {
        api.hooks[call] = () async => events.add('api.$call');
      }
      events.clear();
      return (controller, tunnel, api, events);
    }

    for (final protocol in [VpnProtocol.wireGuard, VpnProtocol.openVpn]) {
      test('a change of location drops them before its first request '
          '(${protocol.name})', () async {
        final (controller, _, _, events) = await connectedHarness(protocol);
        await controller.changeLocationAndConnect(_frankfurt02);
        await pumpEventQueue();
        final int stop = events.indexOf('tunnel.disconnect');
        expect(stop, greaterThanOrEqualTo(0));
        expect(
          events.skip(stop + 1).firstWhere((e) => e.startsWith('api.')),
          'api.drop',
        );
        expect(events, contains('api.locations'));
      });
    }

    test('iOS drops direct sockets before reporting a new tunnel', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final (controller, tunnel, _, events) = await connectedHarness(
        VpnProtocol.wireGuard,
      );
      tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      events.clear();
      controller.tunnelSamples.addListener(() => events.add('sample'));
      VpnRuntimeState sample(int minute, int bytes) => VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        connectedAt: DateTime.utc(2026, 12, 1, 0, minute),
        receivedBytes: bytes,
      );
      tunnel.emitState(sample(0, 0));
      tunnel.emitState(sample(0, 4096));
      // A stop and new activation happened while the app was suspended.
      tunnel.emitState(sample(1, 0));
      await pumpEventQueue();
      expect(events.where((e) => e == 'api.drop' || e == 'sample'), [
        'api.drop',
        'sample',
        'sample',
        'api.drop',
        'sample',
      ]);
    });

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      test(
        'leaving the screen drops them on iOS only (${platform.name})',
        () async {
          final (controller, _, _, events) = await connectedHarness(
            VpnProtocol.wireGuard,
          );
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          controller.onAppPaused(hidden: false);
          expect(events, isNot(contains('api.drop')));
          controller.onAppPaused();
          expect(
            events.where((e) => e == 'api.drop'),
            hasLength(platform == TargetPlatform.iOS ? 1 : 0),
          );
        },
      );
    }

    test('a stop native code announces drops them once', () async {
      final (_, tunnel, _, events) = await connectedHarness(
        VpnProtocol.wireGuard,
      );
      // Nothing while it runs, its counters and recoveries included.
      tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          receivedBytes: 4096,
        ),
      );
      tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.wireGuard,
          messageCode: 'wireguard_recovering',
        ),
      );
      await pumpEventQueue();
      expect(events, isNot(contains('api.drop')));

      tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(events.where((e) => e == 'api.drop'), hasLength(1));

      // A tunnel that ends on an error leaves none either.
      tunnel.emitConnected(VpnProtocol.wireGuard);
      await pumpEventQueue();
      tunnel.emitState(
        VpnRuntimeState.fromWire(const {
          'status': 'error',
          'protocol': 'wireguard',
          'message_code': 'tunnel_disconnected',
        }),
      );
      await pumpEventQueue();
      expect(events.where((e) => e == 'api.drop'), hasLength(2));
    });

    test('the end of a session drops them for the next account', () async {
      final (controller, _, _, events) = await connectedHarness(
        VpnProtocol.wireGuard,
      );
      await controller.signOut();
      expect(events, contains('api.drop'));
    });
  });
}

class _SlowForcedAccessStore extends _RenewableSessionStore {
  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async {
    if (!force) return SessionRenewal(renewable: true, session: storedSession!);
    return super.ensureFreshSession(
      userId: userId,
      force: force,
      refusedAccessToken: refusedAccessToken,
    );
  }
}

class _Audit7DelayedAccessStore extends _RenewableSessionStore {
  int forced = 0;

  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async {
    if (force) {
      forced++;
      throw const SessionRenewalFailure(
        SessionRenewalError.unavailable,
        retryAfterSeconds: 30,
      );
    }
    return SessionRenewal(renewable: true, session: storedSession!);
  }
}
