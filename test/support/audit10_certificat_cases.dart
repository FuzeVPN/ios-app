part of '../app_controller_test.dart';

void audit10CertificatCases() {
  const renewal = 'renewOpenVpnProfile';
  const pending = ApiException(
    statusCode: 409,
    errorCode: 'openvpn_operation_pending',
    retryAfterSeconds: 2,
  );

  void offerDualStack(_RestoredHarness h) {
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
  }

  group('audit10 certificat', () {
    for (final timing in ['avant', 'apres', 'sans']) {
      test(
        'quota reçu $timing la lecture du délai de la nouvelle commande',
        () async {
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
          await started.future.timeout(const Duration(seconds: 5));
          await h.controller.requestUserDisconnect();
          expect(h.controller.isConnected, isFalse);
          final prepared = Completer<void>();
          final send = Completer<void>();
          h.tunnel.hooks['getOrCreateOpenVpnCsr'] = () {
            prepared.complete();
            return send.future;
          };
          if (timing == 'avant') {
            response.complete();
            await pumpEventQueue();
          }
          final pendingCommand = h.controller.connect();
          if (timing != 'avant') {
            await prepared.future.timeout(const Duration(seconds: 5));
            if (timing == 'apres') {
              response.complete();
              await pumpEventQueue();
            }
          }
          if (timing != 'sans') {
            expect(h.tunnel.deferredOpenVpnRequests, [
              'user-a/device-current 300',
            ]);
            expect(h.tunnel.openVpnRetryAfterSeconds, 300);
            expect(h.api.csrRequests.length, 1);
          } else {
            h.api.ipFailures[renewal]!.clear();
          }
          send.complete();
          await pendingCommand;
          if (timing == 'sans') {
            response.complete();
            await pumpEventQueue();
          }
          expect(h.api.csrRequests.map((e) => e.$2).toSet(), hasLength(1));
          expect(
            h.api.csrRequests.length,
            timing == 'sans' ? 2 : 1,
            reason:
                'au moment de la préparation de la seconde demande, le pont a déjà le délai de 300 s',
          );
        },
      );
    }
    for (final arrival in ['avant', 'pendant', 'apres']) {
      test('HTTP 429 traité $arrival la seconde ouverture HTTP', () async {
        final h = await _renewalHarness(delay: (_) async {});
        final first = HeldHttpRefusal(429);
        final second = DelayedHttpOpening();
        h.api.hooks[renewal] = first.send;
        await h.controller.onAppResumed();
        await pumpEventQueue();
        expect(first.requestsClosed, 1);
        expect(first.reading, isTrue);
        await h.controller.requestUserDisconnect();
        expect(h.controller.isConnected, isFalse);
        h.api.hooks[renewal] = second.send;
        if (arrival == 'avant') {
          await first.release();
          await pumpEventQueue();
        }
        final pendingCommand = h.controller.connect();
        if (arrival != 'avant') {
          await second.opening.future.timeout(const Duration(seconds: 5));
        }
        if (arrival == 'pendant') {
          await first.release();
          await pumpEventQueue();
        }
        if (arrival != 'apres') {
          expect(h.tunnel.deferredOpenVpnRequests, [
            'user-a/device-current 300',
          ]);
          expect(second.bytes, 0);
        }
        second.opened.complete();
        await pendingCommand;
        if (arrival == 'apres') {
          await first.release();
          await pumpEventQueue();
        }
        expect(
          [second.requestsClosed, second.bytes > 0],
          arrival == 'apres' ? [1, true] : [0, false],
          reason:
              'un délai de 300 s traité avant écriture doit suspendre le second POST',
        );
      });
    }
    for (final event in ['stable', 'reprise', 'inconnu', 'arret']) {
      for (final step in ['avantCSR', 'recuperation', 'activation']) {
        test('même tunnel $event pendant $step', () async {
          final h = await _renewalHarness(delay: (_) async {});
          final started = Completer<void>();
          final response = Completer<void>();
          if (step == 'avantCSR') {
            h.api.hooks['locations'] = () {
              h.api.hooks.remove('locations');
              started.complete();
              return response.future;
            };
          } else {
            h.api.hooks[renewal] = () {
              h.api.hooks.remove(renewal);
              started.complete();
              return response.future;
            };
            if (step == 'recuperation') h.api.ipFailures[renewal] = [pending];
          }
          final initial = VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.openVpn,
            locationId: _frankfurt.id,
            connectedAt: DateTime.now().toUtc().subtract(
              const Duration(minutes: 10),
            ),
          );
          h.tunnel.emitState(initial);
          await pumpEventQueue();
          await h.controller.onAppResumed();
          await started.future.timeout(const Duration(seconds: 5));
          if (event == 'arret') {
            h.tunnel.emitState(
              const VpnRuntimeState(phase: VpnRuntimePhase.idle),
            );
          } else {
            if (event == 'reprise' || event == 'inconnu') {
              h.tunnel.emitState(
                VpnRuntimeState(
                  phase: VpnRuntimePhase.connecting,
                  protocol: VpnProtocol.openVpn,
                  messageCode: event == 'reprise'
                      ? 'openvpn_reconnecting'
                      : 'tunnel_status_unknown',
                  openVpnInterfaceHeld: event == 'reprise' ? true : null,
                  locationId: initial.locationId,
                  connectedAt: initial.connectedAt,
                ),
              );
              await pumpEventQueue();
              expect(h.controller.tunnelState.isReconnecting, isTrue);
            }
            h.tunnel.emitState(initial);
          }
          await pumpEventQueue();
          response.complete();
          await pumpEventQueue();
          h.tunnel.openVpnRetryAfterSeconds = null;
          await _resumeRenewal(h);
          expect(
            [h.api.csrRequests.length, h.tunnel.openVpnConnections.length],
            event == 'arret'
                ? [step == 'avantCSR' ? 0 : 1, 0]
                : [step == 'recuperation' ? 2 : 1, 1],
            reason:
                'une reprise du même tunnel ne doit pas neutraliser la demande au retour suivant',
          );
        });
      }
    }
    // Simulated API elapsed time. The real controller decides whether to
    // request another delay, a new CSR, stop the tunnel or hand back control.
    for (final readyAt in [2, 6, 15]) {
      test(
        'serveur-2 file prête à t+$readyAt, réponse 409 avec délai 2',
        () async {
          var clock = 0;
          final requests = <int>[];
          final h = await _renewalHarness(
            delay: (d) async {
              clock += d.inSeconds;
            },
          );
          h.api.hooks[renewal] = () async {
            requests.add(clock);
            if (clock < readyAt) h.api.ipFailures[renewal] = [pending];
          };
          await _resumeRenewal(h);
          expect(h.controller.isConnecting, isFalse);
          final beforeReturn = h.tunnel.openVpnConnections.length;
          final times = requests.toList();
          if (beforeReturn == 0) {
            expect(h.tunnel.disconnectCalls, 1);
            expect(h.controller.isConnected, isFalse);
            expect(h.tunnel.openVpnRetryAfterSeconds, 2);
            clock = readyAt;
            h.tunnel.openVpnRetryAfterSeconds = null;
            await _resumeRenewal(h);
          }
          expect(h.api.csrRequests.map((e) => e.$2).toSet(), hasLength(1));
          expect(h.tunnel.openVpnConnections.length, 1);
          expect(h.controller.isConnected, isTrue);
          // Keep the actual retry budget visible. The server must align its
          // advertised delay with the time this operation can become available.
          expect(times.length, lessThanOrEqualTo(4));
          expect(
            beforeReturn,
            1,
            reason: 'envois $times avant le retour, puis $requests avec retour',
          );
        },
      );
    }
    for (final header in [true, false]) {
      for (final cut in [true, false]) {
        test(
          'serveur-1 double pile après mise en file, délai=$header, JSON interrompu=$cut',
          () async {
            final h = await _renewalHarness(delay: (_) async {});
            offerDualStack(h);
            h.api.ipFailures[renewal] = [
              pending,
              ApiException.fromResponse(
                statusCode: 409,
                body: cut
                    ? '{"error":"openvpn_oper'
                    : '{"error":"openvpn_operation_pending"}',
                retryAfterHeader: header ? '2' : null,
              ),
            ];
            await _resumeRenewal(h);
            h.tunnel.openVpnRetryAfterSeconds = null;
            await _resumeRenewal(h);
            expect(
              h.api.ipRequests.where((e) => e.$1 == renewal).every((e) => e.$2),
              isTrue,
            );
            expect(h.api.csrRequests.map((e) => e.$2).toSet(), hasLength(1));
            expect(
              [h.api.csrRequests.length, h.tunnel.openVpnConnections.length],
              [3, 1],
              reason: 'la reprise doit pouvoir relire la demande en file',
            );
          },
        );
      }
    }
  });
}
