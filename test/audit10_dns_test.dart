import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/core/smart_dns.dart';

import 'session/support/session_harness.dart';
import 'support/dns_harness.dart';
import 'support/interface_harness.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final held in [false, true]) {
    testWidgets(
      'audit10 dns open page after network switch with outstanding read = $held',
      (tester) async {
        final h = await openDnsAccount(tester);
        await scrollToSee(tester, dnsKey('smart-dns-open'));
        final release = Completer<void>();
        final old = h.api.smartDnsWith();
        var reads = 0;
        h.api.onSmartDns = (_) async {
          if (++reads == 1) {
            await release.future;
            return old;
          }
          return h.api.smartDnsWith();
        };
        resumeDnsApp(tester);
        await tester.pump();
        expect(reads, 1);
        if (!held) {
          release.complete();
          await tester.pumpAndSettle();
        }
        h.api.smartDnsCallerIp = newIp;
        await tester.tap(dnsKey('smart-dns-open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(dnsKey('smart-dns-page'), findsOneWidget);
        if (held) release.complete();
        await tester.pumpAndSettle();
        expect(
          [
            h.controller.smartDnsCurrentIp,
            dnsKey('smart-dns-matches').evaluate().length,
            dnsKey('smart-dns-authorize').evaluate().length,
            reads,
          ],
          [newIp, 0, 1, 2],
        );
      },
      variant: iosOnly,
    );

    for (final smart in [true, false]) {
      testWidgets(
        'audit10 dns ${smart ? 'address' : 'filter'} refusal with foreground while saving = $held',
        (tester) async {
          final h = await openDnsAccount(tester, page: smart);
          final release = Completer<void>();
          var writes = 0;
          var reads = 0;
          if (smart) {
            h.api.smartDnsCallerIp = newIp;
            await h.controller.loadSmartDns();
            await tester.pumpAndSettle();
            h.api.onSmartDns = (_) async {
              reads++;
              return h.api.smartDnsWith();
            };
            h.api.onAuthorizeSmartDnsIp = (_) async {
              writes++;
              await release.future;
              throw const ApiException(
                statusCode: 409,
                errorCode: 'smartdns_ip_taken',
              );
            };
            await scrollToSee(tester, dnsKey('smart-dns-authorize'));
            await tester.tap(dnsKey('smart-dns-authorize'));
          } else {
            h.api.onDnsFilter = (_) async {
              reads++;
              return h.api.dnsFilterSettings;
            };
            h.api.onUpdateDnsFilter = (_, _) async {
              writes++;
              await release.future;
              throw const ApiException(
                statusCode: 429,
                errorCode: 'rate_limited',
              );
            };
            await tester.tap(dnsKey('ad-blocker-switch'));
          }
          await tester.pump();
          expect(writes, 1);
          if (held) {
            resumeDnsApp(tester);
            await tester.pump();
          }
          release.complete();
          await tester.pumpAndSettle();
          expect(writes, 1);
          expect(reads, (held ? 1 : 0) + (smart ? 1 : 0));
          if (smart) {
            expect(h.controller.smartDns?.ip, oldIp);
            expect(
              [
                h.controller.smartDnsFailure,
                dnsKey('smart-dns-address-failure').evaluate().length,
              ],
              [SmartDnsFailure.taken, 1],
            );
          } else {
            expect(h.controller.adBlocking, isFalse);
            expect(
              [
                h.controller.adBlockerSaveFailed,
                dnsKey('ad-blocker-status').evaluate().length,
              ],
              [true, 1],
            );
          }
        },
        variant: iosOnly,
      );
    }
  }

  for (final connectedProven in [true, false]) {
    testWidgets(
      'audit10 dns uncertain stop during GET with connected event = $connectedProven',
      (tester) async {
        final h = await openDnsAccount(tester, page: true);
        final release = Completer<void>();
        var reads = 0;
        h.api.onSmartDns = (_) async {
          if (++reads == 1) {
            await release.future;
            return SmartDnsStatus(
              available: true,
              eligible: true,
              ip: oldIp,
              currentIp: '51.15.0.10',
              changesLeft: 2,
            );
          }
          return h.api.smartDnsWith();
        };
        resumeDnsApp(tester);
        await tester.pump();
        expect(reads, 1);
        void phase(VpnRuntimePhase value) => h.tunnel.emit(
          VpnRuntimeState(
            phase: value,
            protocol: VpnProtocol.openVpn,
            locationId: frankfurt.id,
          ),
        );
        phase(VpnRuntimePhase.connecting);
        await tester.pump();
        if (connectedProven) {
          phase(VpnRuntimePhase.connected);
          await tester.pump();
        }
        phase(VpnRuntimePhase.disconnecting);
        await tester.pump();
        h.tunnel.emit(
          VpnRuntimeState(
            phase: VpnRuntimePhase.error,
            protocol: VpnProtocol.openVpn,
            messageCode: 'openvpn_stop_timeout',
            locationId: frankfurt.id,
          ),
        );
        await tester.pump();
        expect(h.controller.needsStopConfirmation, isTrue);
        h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await tester.pump();
        expect(h.controller.smartDnsThroughVpn, isFalse);
        release.complete();
        await tester.pumpAndSettle();
        expect(
          [
            h.controller.smartDnsCurrentIp,
            reads,
            dnsKey('smart-dns-authorize').evaluate().length,
          ],
          [oldIp, 2, 0],
        );
      },
      variant: iosOnly,
    );
  }

  for (final auto in [false, true]) {
    testWidgets(
      'audit10 dns no effective relay for automatic selection = $auto',
      (tester) async {
        final h = await openDnsAccount(tester, page: true);
        const london = <String, dynamic>{
          'node_id': 'london-01',
          'display_name': 'Londres',
          'country_code': 'GB',
        };
        final state = SmartDnsStatus.fromJson({
          'available': true,
          'eligible': true,
          'ip': oldIp,
          'current_ip': oldIp,
          'current_ip_family': 'ipv4',
          'current_ip_matches': true,
          'changes_left': 2,
          'dns_servers': ['51.15.0.10'],
          'nodes': [london],
          'choice': auto ? 'default' : 'philadelphia-01',
          'fallback': !auto,
          'default_node': null,
          'effective_node': null,
          'services': <Object>[],
        });
        if (auto) {
          h.api.onSmartDns = (_) async =>
              h.api.smartDnsWith(choice: smartDnsLondon.id);
          resumeDnsApp(tester);
          await tester.pumpAndSettle();
          await scrollToSee(tester, dnsKey('smart-dns-node-default'));
          expect(h.controller.smartDns?.effectiveNode, smartDnsLondon);
          h.api.onChooseSmartDnsNode = (_, node) async {
            expect(node, SmartDnsStatus.defaultChoice);
            return state;
          };
          await tapKey(tester, 'smart-dns-node-default');
        } else {
          h.api.onSmartDns = (_) async => state;
          resumeDnsApp(tester);
          await tester.pumpAndSettle();
          await scrollToSee(tester, dnsKey('smart-dns-node-london-01'));
        }
        expect(h.controller.smartDns?.effectiveNode, isNull);
        expect(
          tester.widget<ListTile>(dnsKey('smart-dns-node-default')).selected,
          auto,
        );
        expect(find.text(french.smartDns_nodeUnavailable), findsOneWidget);
      },
      variant: iosOnly,
    );
  }
}
