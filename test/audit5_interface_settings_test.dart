// SmartDNS, the ad blocker and the diagnostic report: a failure comes on
// screen when it appears, leaves when it no longer holds, and a copied
// address is told from the next one.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/dns_filter.dart';
import 'package:fuzevpn_ios/core/smart_dns.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

const _refused = ApiException(
  statusCode: 503,
  errorCode: 'service_unavailable',
);
const _addressTaken = ApiException(
  statusCode: 409,
  errorCode: 'smartdns_ip_taken',
);

SmartDnsStatus _smartDns({
  int servers = 2,
  String choice = SmartDnsStatus.defaultChoice,
  String? ip = '81.2.69.160',
}) => SmartDnsStatus(
  available: true,
  eligible: true,
  dnsServers: const <String>['51.15.0.10', '51.15.0.11'],
  ip: ip,
  currentIp: '81.2.69.160',
  changesLeft: 3,
  choice: choice,
  effectiveNode: smartDnsLondon,
  defaultNode: smartDnsLondon,
  nodes: <SmartDnsNode>[
    smartDnsLondon,
    smartDnsPhiladelphia,
    for (var i = 3; i <= servers; i++)
      SmartDnsNode(
        id: 'server-$i',
        displayName: 'Serveur $i',
        countryCode: 'FR',
      ),
  ],
  services: const <String>['Netflix', 'BBC iPlayer'],
);

void main() {
  setUpAll(loadAppFonts);

  Future<InterfaceHarness> smartDnsPage(
    WidgetTester tester,
    Phone phone,
    SmartDnsStatus status,
  ) async {
    usePhone(tester, phone);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    h.api.smartDnsStatus = status;
    await tester.pumpWidget(
      interfaceApp(
        h.controller,
        home: () => SmartDnsPage(controller: h.controller),
      ),
    );
    await tester.pumpAndSettle();
    return h;
  }

  for (final phone in phones) {
    for (final servers in [2, 6]) {
      testWidgets('$phone, $servers servers: a refused server says so on '
          'screen, each time', (tester) async {
        final h = await smartDnsPage(
          tester,
          phone,
          _smartDns(servers: servers, choice: 'london-01'),
        );
        h.api.onChooseSmartDnsNode = (_, _) async => throw _refused;
        final failure = find.byKey(const ValueKey('smart-dns-node-failure'));
        for (final id in ['default', 'philadelphia-01']) {
          final server = find.byKey(ValueKey('smart-dns-node-$id'));
          await scrollToSee(tester, server, up: id != 'default');
          await tester.tap(server);
          await tester.pumpAndSettle();
          expect(h.controller.smartDnsFailure, SmartDnsFailure.save);
          expect(fullySeen(tester, failure), isTrue, reason: id);
        }
      }, variant: iosOnly);
    }

    testWidgets('$phone: a refused address says so on screen', (tester) async {
      final h = await smartDnsPage(tester, phone, _smartDns(ip: null));
      h.api.onAuthorizeSmartDnsIp = (_) async => throw _addressTaken;
      final authorize = find.byKey(const ValueKey('smart-dns-authorize'));
      await scrollToSee(tester, authorize);
      await tester.tap(authorize);
      await tester.pumpAndSettle();
      expect(
        fullySeen(
          tester,
          find.byKey(const ValueKey('smart-dns-address-failure')),
        ),
        isTrue,
      );
    }, variant: iosOnly);

    testWidgets('$phone: a report that is not saved says so on screen, each '
        'time', (tester) async {
      usePhone(tester, phone);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.tunnel.exportFails = true;
      await tester.pumpWidget(
        interfaceApp(
          h.controller,
          home: () => DiagnosticsPage(controller: h.controller),
        ),
      );
      await tester.pumpAndSettle();
      final run = find.byKey(const ValueKey('run-diagnostics'));
      await scrollToSee(tester, run);
      await tester.tap(run);
      await tester.pumpAndSettle();
      final export = find.byKey(const ValueKey('export-diagnostic-report'));
      final failure = find.text(french.diagnostics_exportFailed);
      for (var i = 0; i < 2; i++) {
        await scrollToSee(tester, export);
        await tester.tap(export);
        await tester.pumpAndSettle();
        expect(h.controller.diagnosticExportFailed, isTrue);
        expect(fullySeen(tester, failure), isTrue);
      }
    }, variant: iosOnly);
  }

  testWidgets('each address has its own copy button, which says what became '
      'of it', (tester) async {
    final semantics = tester.ensureSemantics();
    var works = true;
    useClipboard(tester, works: () => works);
    await smartDnsPage(tester, phone15, _smartDns());
    final first = find.byKey(const ValueKey('smart-dns-copy-51.15.0.10'));
    final second = find.byKey(const ValueKey('smart-dns-copy-51.15.0.11'));
    await scrollToSee(tester, second);
    expect(
      spoken(tester)
          .map((data) => data.tooltip)
          .where((text) => text.startsWith(french.action_copy)),
      ['${french.action_copy} 51.15.0.10', '${french.action_copy} 51.15.0.11'],
    );

    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(fullySeen(tester, find.text(french.action_copied)), isTrue);
    expect(announced(tester), [french.action_copied]);
    // The same answer again, for a copy of its own.
    final said = liveRegions(tester);
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(announced(tester), [french.action_copied]);
    expect(liveRegions(tester), isNot(said));

    works = false;
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(fullySeen(tester, find.text(french.action_copyFailed)), isTrue);
    expect(announced(tester), [french.action_copied, french.action_copyFailed]);
    semantics.dispose();
  }, variant: iosOnly);

  group('the refusal of an earlier change', () {
    test('leaves with the SmartDNS state read again', () async {
      final h = await InterfaceHarness.account();
      h.api.smartDnsStatus = _smartDns(choice: 'london-01');
      await h.controller.loadSmartDns();
      h.api.onChooseSmartDnsNode = (_, _) async => throw _refused;
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      expect(h.controller.smartDnsFailure, SmartDnsFailure.save);

      // Unreadable: nothing contradicts it.
      h.api.onSmartDns = (_) async => throw _refused;
      await h.controller.refreshSmartDns();
      expect(h.controller.smartDnsLoadFailed, isTrue);
      expect(h.controller.smartDnsFailure, SmartDnsFailure.save);

      h.api.onSmartDns = null;
      await h.controller.refreshSmartDns();
      expect(h.controller.smartDnsFailure, isNull);
      await h.close();
    });

    test('stays when the servers are read again because of it', () async {
      final h = await InterfaceHarness.account();
      h.api.smartDnsStatus = _smartDns(choice: 'london-01');
      await h.controller.loadSmartDns();
      h.api.onChooseSmartDnsNode = (_, _) async => throw const ApiException(
        statusCode: 409,
        errorCode: 'smartdns_node_unavailable',
      );
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      expect(h.api.smartDnsCalls.last.$1, 'GET');
      expect(h.controller.smartDnsFailure, SmartDnsFailure.nodeUnavailable);
      await h.close();
    });

    test('leaves with the ad blocker choice read again', () async {
      final h = await InterfaceHarness.account();
      await h.controller.loadAdBlocker();
      h.api.onUpdateDnsFilter = (_, _) async => throw _refused;
      await h.controller.setAdBlocking(true);
      expect(h.controller.adBlockerSaveFailed, isTrue);

      h.api.onDnsFilter = (_) async => throw _refused;
      await h.controller.refreshAdBlocker();
      expect(h.controller.adBlockerSaveFailed, isTrue);

      // Turned on from another device meanwhile.
      h.api.onDnsFilter = null;
      h.api.dnsFilterSettings = const DnsFilterSettings(
        adBlocking: true,
        available: true,
      );
      await h.controller.refreshAdBlocker();
      expect(h.controller.adBlocking, isTrue);
      expect(h.controller.adBlockerSaveFailed, isFalse);
      await h.close();
    });
  });
}
