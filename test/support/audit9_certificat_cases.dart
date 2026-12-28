part of '../app_controller_test.dart';

void audit9CertificatCases() {
  const renewal = 'renewOpenVpnProfile';
  const pending = ApiException(
    statusCode: 409,
    errorCode: 'openvpn_operation_pending',
    retryAfterSeconds: 2,
  );
  const lost = ApiNetworkException(stage: 'http');

  group('audit9 certificat', () {
    for (final firstError in [false, true]) {
      test(
        'initial read error=$firstError followed by usable expiry',
        () async {
          final h = await _renewalHarness(delay: (_) async {});
          int reads = 0;
          bool confirmedDue = false;
          h.tunnel.hooks['getOpenVpnCertificateStatus'] = () async {
            reads++;
            if (reads == 1 && firstError) {
              throw const NativeVpnException('openvpn_identity_store_failed');
            }
            if (reads == 2) {
              confirmedDue =
                  h.tunnel.openVpnCertificateStatus.phase ==
                      OpenVpnCertificatePhase.expiring &&
                  h.tunnel.openVpnRetryAfterSeconds == null;
            }
          };
          await _resumeRenewal(h);
          expect(confirmedDue, isTrue);
          final firstCount = h.api.csrRequests.length;
          await _resumeRenewal(h);
          expect(h.api.csrRequests, hasLength(1));
          expect(
            firstCount,
            1,
            reason: 'second read succeeded on the first foreground',
          );
        },
      );
    }

    for (final cancel in [false, true]) {
      test('HTTP 429 received after cancellation=$cancel', () async {
        final h = await _renewalHarness(delay: (_) async {});
        final started = Completer<void>();
        final response = Completer<void>();
        h.api.hooks[renewal] = () {
          h.api.hooks.remove(renewal);
          started.complete();
          return response.future;
        };
        h.api.ipFailures[renewal] = [
          const ApiException(
            statusCode: 429,
            errorCode: 'rate_limited',
            retryAfterSeconds: 300,
          ),
        ];
        await h.controller.onAppResumed();
        await started.future.timeout(const Duration(seconds: 3));
        if (cancel) await h.controller.requestUserDisconnect();
        response.complete();
        await pumpEventQueue();
        expect(h.controller.isConnecting, isFalse);
        expect(h.api.csrRequests, hasLength(1));
        if (!cancel) await h.controller.requestUserDisconnect();
        expect(h.controller.isConnected, isFalse);
        await h.controller.connect();
        expect(
          h.api.csrRequests,
          hasLength(1),
          reason:
              'HTTP 429 belongs to the same account/device for five minutes',
        );
        expect(h.tunnel.deferredOpenVpnRequests, ['user-a/device-current 300']);
      });
    }

    for (final (label, status, body, retry) in [
      ('pending full body', 409, '{"error":"openvpn_operation_pending"}', true),
      ('pending cut body', 409, '{"error":"openvpn_oper', true),
      ('quota cut body', 429, '{"error":"rate_li', false),
    ]) {
      test('headers $label', () async {
        final waits = <Duration>[];
        final h = await _renewalHarness(delay: (d) async => waits.add(d));
        // Same input to the parser as a body interrupted after the headers.
        // The local service sends Retry-After: 2 on node acknowledgment delay.
        h.api.ipFailures[renewal] = [
          ApiException.fromResponse(
            statusCode: status,
            body: body,
            retryAfterHeader: '2',
          ),
        ];
        await _resumeRenewal(h);
        expect(h.api.csrRequests.first.$1, renewal);
        if (!retry) {
          expect(h.api.csrRequests, hasLength(1));
          expect(h.tunnel.disconnectCalls, 0);
          expect(h.tunnel.deferredOpenVpnRequests, ['user-a/device-current 2']);
          return;
        }
        // The node can revoke the previous certificate in the meantime.
        // A second foreground must allow recovery even if the body was lost.
        h.tunnel.openVpnRetryAfterSeconds = null;
        await _resumeRenewal(h);
        expect(h.api.csrRequests.map((e) => e.$2).toSet(), hasLength(1));
        expect(
          [h.api.csrRequests.length, h.tunnel.openVpnConnections.length],
          [2, 1],
          reason:
              '409 + Retry-After must not suppress a committed rotation for an hour',
        );
        expect(waits, [const Duration(seconds: 2)]);
      });
    }

    for (final creation in [false, true]) {
      for (final status in [409, 429]) {
        test(
          'connect creation=$creation HTTP $status respects delay across taps',
          () async {
            final h = await _renewalHarness(
              delay: (_) async {},
              connected: false,
              creation: creation,
            );
            final call = creation ? 'createOpenVpnProfile' : renewal;
            h.api.ipFailures[call] = [
              if (status == 409)
                pending
              else
                const ApiException(
                  statusCode: 429,
                  errorCode: 'rate_limited',
                  retryAfterSeconds: 2,
                ),
            ];
            final clock = Stopwatch()..start();
            await h.controller.connect();
            expect(h.api.csrRequests.single.$1, call);
            expect(h.tunnel.openVpnConnections, isEmpty);
            expect(h.controller.isConnecting, isFalse);
            h.controller.clearNotice();
            await h.controller.connect();
            expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
            expect(
              h.api.csrRequests,
              hasLength(1),
              reason: 'a second tap must not resubmit before Retry-After',
            );
            h.tunnel.openVpnRetryAfterSeconds = null;
            h.controller.clearNotice();
            await h.controller.connect();
            expect(h.api.csrRequests, hasLength(2));
            expect(h.tunnel.openVpnConnections, hasLength(1));
          },
        );
      }
    }

    test('cancel pending wait then immediately reconnect', () async {
      final entered = Completer<Duration>();
      final release = Completer<void>();
      final h = await _renewalHarness(
        delay: (d) {
          if (!entered.isCompleted) entered.complete(d);
          return release.future;
        },
      );
      h.api.ipFailures[renewal] = [pending];
      await h.controller.onAppResumed();
      expect(
        await entered.future.timeout(const Duration(seconds: 3)),
        const Duration(seconds: 2),
      );
      expect(h.controller.canCancelConnectionAttempt, isTrue);
      final clock = Stopwatch()..start();
      await h.controller.cancelConnectionAttempt();
      expect(h.controller.isConnecting, isFalse);
      expect(h.controller.isConnected, isFalse);
      try {
        await h.controller.connect();
      } finally {
        release.complete();
        await pumpEventQueue();
      }
      expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
      expect(
        h.api.csrRequests,
        hasLength(1),
        reason: 'cancellation releases the command, not the device deadline',
      );
    });

    for (final fallback in [false, true]) {
      test('interval between resends IPv4 fallback=$fallback', () async {
        final pauses = <Duration>[];
        final h = await _renewalHarness(delay: (d) async => pauses.add(d));
        h.api.locationsResult = [
          Location(
            id: _frankfurt.id,
            city: _frankfurt.city,
            countryCode: _frankfurt.countryCode,
            displayName: _frankfurt.displayName,
            supportedProtocols: _frankfurt.supportedProtocols,
            supportsIpv6: true,
          ),
        ];
        h.api.ipFailures[renewal] = [
          lost,
          if (fallback)
            const ApiException(statusCode: 503, errorCode: 'ipv6_unavailable')
          else
            lost,
        ];
        await _resumeRenewal(h);
        expect(
          h.api.ipRequests.where((e) => e.$1 == renewal).map((e) => e.$2),
          [true, true, !fallback],
        );
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.tunnel.openVpnConnections, hasLength(1));
        expect(pauses, [
          const Duration(seconds: 2),
        ], reason: 'two resends outside the tunnel, including IP fallback');
      });
    }

    for (final committed in [false, true]) {
      test('signer unavailable committed=$committed observation', () async {
        final h = await _renewalHarness(delay: (_) async {});
        h.api.ipFailures[renewal] = [
          const ApiException(
            statusCode: 503,
            errorCode: 'openvpn_signer_unavailable',
          ),
        ];
        await _resumeRenewal(h);
        expect(h.tunnel.disconnectCalls, 0);
        expect(h.api.csrRequests, hasLength(1));
        if (committed) {
          // Synthetic consequence of the server-side result verified in Go.
          h.tunnel.emitState(
            VpnRuntimeState.fromWire(const {
              'status': 'error',
              'protocol': 'openvpn',
              'message_code': 'tunnel_disconnected',
            }),
          );
          await pumpEventQueue();
        }
        await _resumeRenewal(h);
        // Characterisation only. The client cannot infer commitment today.
        expect(h.api.csrRequests, hasLength(1));
        expect(h.tunnel.openVpnConnections, isEmpty);
        expect(h.controller.isConnected, !committed);
      });
    }
  });
}
