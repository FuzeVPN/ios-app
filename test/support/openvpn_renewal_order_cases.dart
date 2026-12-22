part of '../app_controller_test.dart';

/// Counts what [ApiConnectionReuse] asks of the transport.
class _ReusingApi extends _FakeApi implements ApiConnectionReuse {
  _ReusingApi(List<String> events) : super(events: events);

  @override
  void dropIdleConnections() => _events.add('api.drop');
}

/// An automatic renewal obtains its certificate through the running OpenVPN
/// tunnel. Only then does the native connection stop that tunnel, in the call
/// which reconnects: a request lost or refused costs nobody the VPN.
void openVpnRenewalOrderTests() {
  final DateTime soon = DateTime.utc(2026, 11, 15, 12);
  final DateTime renewed = DateTime.utc(2027, 2, 13, 12);

  /// A tunnel connected with a certificate that is due, native calls and API
  /// requests in order in the returned log, and a native connection that
  /// stops the previous tunnel itself.
  Future<(_RestoredHarness, List<String>)> dueHarness() async {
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

  group('OpenVPN renewal through the running tunnel', () {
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

    for (final (String name, ApiNetworkException lost) in [
      ('at once', const ApiNetworkException(stage: 'http', family: 'ipv4')),
      ('after its timeout', const ApiNetworkException(code: 'network_timeout')),
    ]) {
      test('a request lost $name keeps the tunnel, and the next return sends '
          'the same CSR', () async {
        final (h, log) = await dueHarness();
        h.api.renewOpenVpnFailure = lost;
        await comeBack(h);
        expectStillProtected(h, log);
        expect(h.api.renewOpenVpnCalls, 1);
        expect(h.controller.notice?.diagnosticCode, startsWith('API-NETWORK'));

        // The server may have issued it already: the answer is asked again.
        h.api.renewOpenVpnFailure = null;
        h.controller.clearNotice();
        await comeBack(h);
        expect(h.api.renewOpenVpnCalls, 2);
        expect(h.api.csrRequests.map((call) => call.$2).toSet(), hasLength(1));
        expect(
          h.tunnel.openVpnCsrCalls.where((call) => call.replacePending),
          isEmpty,
        );
        expect(log, isNot(contains('native.disconnect')));
        expect(h.tunnel.openVpnConnections, hasLength(1));
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.notice, isNull);
      });
    }

    for (final (String name, ApiFailure lost) in [
      ('a 502', const ApiException(statusCode: 502, errorCode: 'api_error')),
      ('a 503', const ApiException(statusCode: 503, errorCode: 'api_error')),
      ('a 504', const ApiException(statusCode: 504, errorCode: 'api_error')),
      ('an unreadable 201', const ApiProtocolException(statusCode: 201)),
    ]) {
      test('$name in place of the answer is asked for again at the next '
          'return', () async {
        final (h, log) = await dueHarness();
        h.api.renewOpenVpnFailure = lost;
        await comeBack(h);
        expectStillProtected(h, log);
        expect(h.api.renewOpenVpnCalls, 1);
        expect(h.controller.notice, isNotNull);

        h.api.renewOpenVpnFailure = null;
        h.controller.clearNotice();
        await comeBack(h);
        expect(h.api.renewOpenVpnCalls, 2);
        expect(h.api.csrRequests.map((call) => call.$2).toSet(), hasLength(1));
        expect(h.tunnel.openVpnConnections, hasLength(1));
        expect(h.controller.notice, isNull);
      });
    }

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

    // iOS suspends the app: its request only fails once it runs again.
    const suspended = ApiNetworkException(code: 'network_timeout');

    test('a request lost while the app was hidden is sent again by the return '
        'that found it under way', () async {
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
      expect(
        log.where((call) => call == 'native.connectOpenVpn'),
        hasLength(1),
      );
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
    });

    test('that return sends it once, and tells a second failure', () async {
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
      expectStillProtected(h, log);
      expect(h.tunnel.openVpnCsrCalls, hasLength(2));
      expect(h.controller.notice?.diagnosticCode, startsWith('API-NETWORK'));
    });

    test('a request lost while the app is still hidden waits for the next '
        'return, without a notice', () async {
      final (h, log, answer) = await requestedHarness();
      h.controller.onAppPaused();
      answer.completeError(suspended);
      await settle(h);
      expectStillProtected(h, log);
      expect(h.tunnel.openVpnCsrCalls, hasLength(1));
      expect(h.controller.notice, isNull);

      h.api.hooks.remove('renewOpenVpnProfile');
      await comeBack(h);
      expect(h.tunnel.openVpnCsrCalls, hasLength(2));
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(h.controller.notice, isNull);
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

    test('an IPv4 fallback while the app was hidden is not shown', () async {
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
          const ApiException(statusCode: 503, errorCode: 'ipv6_unavailable'),
        ];
      h.api.hooks['renewOpenVpnProfile'] = () async =>
          h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await settle(h);
      expect(h.api.csrRequests, hasLength(2));
      expect(h.tunnel.openVpnConnections, hasLength(1));
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.notice, isNull);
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

    test('a stop from Settings during the reconnection is no failure', () async {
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
    });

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
