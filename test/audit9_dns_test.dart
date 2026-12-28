import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/dns_filter.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/core/smart_dns.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/dns_harness.dart';
import 'support/interface_harness.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final delayed in [false, true]) {
    for (final smart in [true, false]) {
      testWidgets(
        'audit9 DNS ${smart ? 'SmartDNS' : 'filter'} resume while earlier read pending = $delayed',
        (tester) async {
          final h = await openDnsAccount(tester, page: smart);
          final old = h.api.smartDnsWith();
          final previousFilter = h.api.dnsFilterSettings;
          final release = Completer<void>();
          var reads = 0;
          if (smart) {
            expect(dnsKey('smart-dns-matches'), findsOneWidget);
            h.api.onSmartDns = (_) async {
              if (++reads == 1) {
                await release.future;
                return old;
              }
              return h.api.smartDnsWith();
            };
          } else {
            expect(h.controller.adBlocking, isFalse);
            h.api.onDnsFilter = (_) async {
              if (++reads == 1) {
                await release.future;
                return previousFilter;
              }
              return h.api.dnsFilterSettings;
            };
          }
          resumeDnsApp(tester);
          await tester.pump();
          expect(reads, 1);
          if (!delayed) {
            release.complete();
            await tester.pumpAndSettle();
          }
          // A new network, or a switch changed from another device.
          h.api.smartDnsCallerIp = newIp;
          h.api.dnsFilterSettings = const DnsFilterSettings(
            adBlocking: true,
            available: true,
          );
          resumeDnsApp(tester);
          await tester.pump();
          if (delayed) release.complete();
          await tester.pumpAndSettle();
          if (smart) {
            expect(h.controller.smartDns?.ip, oldIp);
            expect(
              [
                h.controller.smartDnsCurrentIp,
                dnsKey('smart-dns-matches').evaluate().length,
                dnsKey('smart-dns-authorize').evaluate().length,
                reads,
              ],
              [newIp, 0, 1, 2],
            );
          } else {
            expect(
              [
                tester
                    .widget<SwitchListTile>(dnsKey('ad-blocker-switch'))
                    .value,
                reads,
              ],
              [true, 2],
            );
          }
        },
        variant: iosOnly,
      );
    }
  }

  for (final hasTarget in [true, false]) {
    testWidgets('audit9 DNS fallback with effective node = $hasTarget', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      // The designated DNS server in London answers, the selected relay
      // in Philadelphia does not. The default relay may also be down.
      const london = <String, dynamic>{
        'node_id': 'london-01',
        'display_name': 'Londres',
        'country_code': 'GB',
      };
      final status = SmartDnsStatus.fromJson({
        'available': true,
        'eligible': true,
        'ip': oldIp,
        'current_ip': oldIp,
        'current_ip_family': 'ipv4',
        'current_ip_matches': true,
        'changes_left': 2,
        'dns_servers': ['51.15.0.10'],
        'nodes': [london],
        'choice': 'philadelphia-01',
        'fallback': true,
        'default_node': hasTarget ? london : null,
        'effective_node': hasTarget ? london : null,
        'services': <Object>[],
      });
      h.api.onSmartDns = (_) async => status;
      await tester.pumpWidget(
        interfaceApp(
          h.controller,
          home: () => SmartDnsPage(controller: h.controller),
        ),
      );
      await tester.pumpAndSettle();
      await scrollToSee(tester, dnsKey('smart-dns-node-london-01'));
      expect(h.controller.smartDns?.effectiveNode != null, hasTarget);
      expect(
        find.text(french.smartDns_fallback),
        hasTarget ? findsOneWidget : findsNothing,
      );
    }, variant: iosOnly);
  }

  for (final routeGone in [false, true]) {
    testWidgets(
      'audit9 DNS filter last frame tap after route gone = $routeGone',
      (tester) async {
        final h = await openDnsAccount(tester);
        final tile = dnsKey('ad-blocker-switch');
        expect(tester.widget<SwitchListTile>(tile).value, isFalse);
        final before = h.api.dnsFilterCalls.length;
        if (routeGone) {
          h.api.onDnsFilter = (_) async =>
              throw const ApiException(statusCode: 404, errorCode: 'not_found');
        }
        resumeDnsApp(tester);
        await tester.idle();
        expect(h.controller.supportsAdBlocker, !routeGone);
        // A tap on the last rendered tile before the first post-resume frame.
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(tile, routeGone ? findsNothing : findsOneWidget);
        expect(
          h.api.dnsFilterCalls.skip(before).map((call) => call.$1).toList(),
          routeGone ? ['GET'] : ['GET', 'PUT true'],
        );
      },
      variant: iosOnly,
    );
  }

  for (final stoppedBeforeReply in [false, true]) {
    testWidgets(
      'audit9 DNS tunnel starts during GET and stops before reply = $stoppedBeforeReply',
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
        h.tunnel.emit(connectedAt(frankfurt));
        await tester.pump();
        expect(h.controller.smartDnsThroughVpn, isTrue);
        if (!stoppedBeforeReply) {
          release.complete();
          await tester.pump();
        }
        h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await tester.pump();
        expect(h.controller.smartDnsThroughVpn, isFalse);
        if (stoppedBeforeReply) release.complete();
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
}
