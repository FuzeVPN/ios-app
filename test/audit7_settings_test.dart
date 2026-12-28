import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

const _homeIp = '81.2.69.160';
const _otherIp = '81.2.69.170';
Finder _key(String key) => find.byKey(ValueKey<String>(key));
List<String> _requests(InterfaceHarness h) => [
  for (final (name, _) in h.api.smartDnsCalls) name,
];

Future<InterfaceHarness> _open(WidgetTester tester, {bool hasIp = true}) async {
  usePhone(tester, phone15);
  final h = await InterfaceHarness.account();
  addTearDown(h.close);
  if (!hasIp) h.api.smartDnsStatus = h.api.smartDnsWith(keepIp: false);
  await h.showHome(tester);
  await tester.tap(find.text(french.nav_account).last);
  await tester.pumpAndSettle();
  await scrollToSee(tester, _key('smart-dns-open'));
  await tapKey(tester, 'smart-dns-open');
  expect(_key('smart-dns-page'), findsOneWidget);
  return h;
}

class _ThemeWriteFailure extends SessionPreferences {
  @override
  Future<void> writeThemeMode(String value) async =>
      throw StateError('storage unavailable');
}

class _ProtocolWriteFailure extends SessionPreferences {
  @override
  Future<void> writeSelectedProtocol(String value) async =>
      throw StateError('storage unavailable');
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets(
    'audit7 a protocol write failure is visible and announced in advanced options',
    (tester) async {
      usePhone(tester, phoneSe1, textScale: 1.75);
      final h = SessionHarness();
      h.store.activeUser = 'registered-b';
      h.store.accountSessions['registered-b'] = session('token-b');
      final controller = VpnAppController(
        api: h.api,
        sessionStore: h.store,
        preferences: _ProtocolWriteFailure(),
        tunnel: h.tunnel,
      );
      addTearDown(() async {
        controller.dispose();
        await h.close();
      });
      await controller.initialize();
      await tester.pumpWidget(
        interfaceApp(controller, home: () => HomeShell(controller: controller)),
      );
      await tester.pumpAndSettle();
      final expansion = find.text(french.connection_advancedOptions);
      await scrollToSee(tester, expansion);
      await tester.tap(expansion);
      await tester.pumpAndSettle();
      await scrollToSee(tester, _key('protocol-option-openvpn'));
      await tapKey(tester, 'protocol-option-openvpn');
      expect(controller.notice?.arguments['preference'], 'protocol');
      final title = french.notice_preferenceSave_title;
      expect(find.text(title), findsOneWidget);
      expect(fullySeen(tester, find.text(title)), isTrue);
      expect(
        announced(tester).where((text) => text.contains(title)),
        hasLength(1),
      );
    },
    variant: iosOnly,
  );

  testWidgets(
    'audit7 SmartDNS confirmation cannot remove a new address after a refresh',
    (tester) async {
      final h = await _open(tester);
      expect(h.controller.smartDns?.ip, _homeIp);
      await scrollToSee(tester, _key('smart-dns-remove'));
      await tapKey(tester, 'smart-dns-remove');
      final gate = Completer<void>();
      final before = _requests(h).length;
      h.api.onSmartDns = (_) async {
        await gate.future;
        return h.api.smartDnsStatus = h.api.smartDnsWith(ip: _otherIp);
      };
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_requests(h).skip(before), ['GET']);
      await tester.tap(_key('smart-dns-remove-confirm'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(h.controller.smartDnsBusy, isTrue);
      gate.complete();
      await tester.pumpAndSettle();
      expect(
        [
          _requests(h).skip(before).toList(),
          h.api.smartDnsStatus.ip,
          h.controller.smartDns?.ip,
        ],
        [
          ['GET'],
          _otherIp,
          _otherIp,
        ],
        reason:
            'A new address, detected before DELETE, needs a fresh confirmation.',
      );
    },
    variant: iosOnly,
  );

  testWidgets(
    'audit7 SmartDNS does not authorize a different source between GET and PUT',
    (tester) async {
      final h = await _open(tester, hasIp: false);
      expect(h.controller.smartDnsCurrentIp, _homeIp);
      expect(h.api.smartDnsStatus.changesLeft, 3);
      final before = _requests(h).length;
      // The preflight GET saw A. The server sees B for later connections.
      // The normal test server implementation handles the actual PUT.
      h.api.onSmartDns = (_) async {
        final reply = h.api.smartDnsWith();
        h.api.smartDnsCallerIp = _otherIp;
        return reply;
      };
      await scrollToSee(tester, _key('smart-dns-authorize'));
      await tapKey(tester, 'smart-dns-authorize');
      expect(
        [h.api.smartDnsStatus.ip, h.api.smartDnsStatus.changesLeft],
        [null, 3],
        reason:
            'calls=${_requests(h).skip(before)} ip=${h.controller.smartDns?.ip} failure=${h.controller.smartDnsFailure}',
      );
    },
    variant: iosOnly,
  );

  testWidgets(
    'audit7 SmartDNS stops offering removal after the route goes away',
    (tester) async {
      final h = await _open(tester);
      await scrollToSee(tester, _key('smart-dns-remove'));
      h.api.onSmartDns = (_) async =>
          throw const ApiException(statusCode: 404, errorCode: 'not_found');
      await h.controller.refreshSmartDns();
      await tester.pumpAndSettle();
      expect(h.controller.supportsSmartDns, isFalse);
      final button = _key('smart-dns-remove');
      final enabled =
          button.evaluate().isNotEmpty &&
          tester.widget<ButtonStyleButton>(button).enabled;
      expect(
        enabled,
        isFalse,
        reason:
            'Unavailable SmartDNS must not expose an enabled no-op control.',
      );
    },
    variant: iosOnly,
  );

  testWidgets('audit7 SmartDNS copied flag belongs to the copied DNS address', (
    tester,
  ) async {
    final h = await _open(tester);
    useClipboard(tester, works: () => true);
    const old = '51.15.0.10';
    const fresh = '51.15.0.12';
    await scrollToSee(tester, _key('smart-dns-copy-$old'));
    await tapKey(tester, 'smart-dns-copy-$old');
    Finder copied(String ip) => find.descendant(
      of: _key('smart-dns-copy-$ip'),
      matching: find.byIcon(Icons.check),
    );
    expect(copied(old), findsOneWidget);
    h.api.onSmartDns = (_) async => SmartDnsStatus(
      available: true,
      eligible: true,
      ip: _homeIp,
      currentIp: _homeIp,
      changesLeft: 3,
      dnsServers: const [fresh, '51.15.0.11'],
      nodes: h.api.smartDnsStatus.nodes,
    );
    await h.controller.refreshSmartDns();
    await tester.pumpAndSettle();
    expect(_key('smart-dns-copy-$fresh'), findsOneWidget);
    expect(copied(fresh), findsNothing, reason: 'Only $old was copied.');
  }, variant: iosOnly);

  testWidgets(
    'audit7 SmartDNS selecting the current node leaves IP refusal with the address',
    (tester) async {
      final h = await _open(tester, hasIp: false);
      h.api.onAuthorizeSmartDnsIp = (_) async => throw const ApiException(
        statusCode: 409,
        errorCode: 'smartdns_ip_taken',
      );
      await scrollToSee(tester, _key('smart-dns-authorize'));
      await tapKey(tester, 'smart-dns-authorize');
      expect(_key('smart-dns-address-failure'), findsOneWidget);
      final before = _requests(h).length;
      await scrollToSee(tester, _key('smart-dns-node-default'));
      expect(h.controller.smartDnsChoice, 'default');
      await tapKey(tester, 'smart-dns-node-default');
      expect(_requests(h), hasLength(before));
      expect(h.controller.smartDnsFailure, SmartDnsFailure.taken);
      expect(
        _key('smart-dns-node-failure'),
        findsNothing,
        reason: 'The IP refusal does not concern server selection.',
      );
    },
    variant: iosOnly,
  );

  testWidgets('audit7 a theme write failure is visible on the account screen', (
    tester,
  ) async {
    usePhone(tester, phoneSe1);
    final h = SessionHarness();
    h.store.activeUser = 'registered-b';
    h.store.accountSessions['registered-b'] = session('token-b');
    final controller = VpnAppController(
      api: h.api,
      sessionStore: h.store,
      preferences: _ThemeWriteFailure(),
      tunnel: h.tunnel,
    );
    addTearDown(() async {
      controller.dispose();
      await h.close();
    });
    await controller.initialize();
    await tester.pumpWidget(
      interfaceApp(controller, home: () => HomeShell(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(french.nav_account).last);
    await tester.pumpAndSettle();
    await scrollToSee(tester, _key('appearance-settings'));
    await tester.ensureVisible(_key('appearance-settings'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'appearance-settings');
    await tapKey(tester, 'theme-dark');
    expect(controller.themeMode, ThemeMode.dark);
    expect(controller.notice?.arguments['preference'], 'theme');
    final title = find.text(french.notice_preferenceSave_title);
    expect(
      fullySeen(tester, title),
      isTrue,
      reason:
          'The preference notice must be visible after closing the theme sheet.',
    );
  }, variant: iosOnly);
}
