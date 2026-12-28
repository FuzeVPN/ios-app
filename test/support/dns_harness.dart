import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'interface_harness.dart';

Finder dnsKey(String name) => find.byKey(ValueKey(name));
const oldIp = '81.2.69.160';
const newIp = '81.2.69.170';

Future<InterfaceHarness> openDnsAccount(
  WidgetTester tester, {
  bool page = false,
}) async {
  usePhone(tester, phone15);
  final h = await InterfaceHarness.account();
  addTearDown(h.close);
  await h.showHome(tester);
  await tester.tap(find.text(french.nav_account).last);
  await tester.pumpAndSettle();
  if (page) {
    await scrollToSee(tester, dnsKey('smart-dns-open'));
    await tapKey(tester, 'smart-dns-open');
    expect(dnsKey('smart-dns-page'), findsOneWidget);
  } else {
    await scrollToSee(tester, dnsKey('ad-blocker-switch'));
  }
  return h;
}

void resumeDnsApp(WidgetTester tester) {
  tester.binding
    ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
    ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}
