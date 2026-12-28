import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/dns_filter.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

Finder _key(String name) => find.byKey(ValueKey(name));

Future<InterfaceHarness> _open(
  WidgetTester t, {
  bool locations = false,
  bool devices = false,
}) async {
  usePhone(t, phoneMax);
  final h = await InterfaceHarness.account();
  addTearDown(h.close);
  if (devices) {
    h.api.onDevices = (_) async => DeviceList(
      limit: 5,
      devices: [
        for (final id in ['device-a', 'device-b'])
          VpnDevice(
            deviceId: id,
            name: 'FuzeVPN — iPhone',
            location: frankfurt,
            createdAt: DateTime(2026, 12, 12, 13),
            profiles: const [
              VpnProfile(protocol: VpnProtocol.wireGuard, status: 'active'),
            ],
          ),
      ],
    );
    await h.controller.refreshDevices();
  }
  await h.showHome(t);
  await t.tap(
    find.text(locations ? french.nav_locations : french.nav_account).last,
  );
  await t.pumpAndSettle();
  return h;
}

Future<void> _act(WidgetTester t, Finder finder, {bool settle = true}) async {
  final n = t.getSemantics(finder);
  expect(n.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
  t
      .renderObject<RenderObject>(finder)
      .owner!
      .semanticsOwner!
      .performAction(n.id, SemanticsAction.tap);
  if (settle) await t.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  for (final failure in [false, true]) {
    testWidgets('audit10 a11y filter delay refused=$failure', (t) async {
      final h = await _open(t);
      final block = _key('ad-blocker-switch');
      await scrollToSee(t, block);
      expect(h.controller.adBlocking, isFalse);
      final wait = Completer<DnsFilterSettings>();
      h.api.onUpdateDnsFilter = (_, _) => wait.future;
      await _act(t, block, settle: false);
      await t.pump(const Duration(milliseconds: 500));
      expect(h.controller.adBlocking, isTrue);
      if (failure) {
        wait.completeError(
          const ApiException(statusCode: 429, errorCode: 'rate_limited'),
        );
      } else {
        wait.complete(
          const DnsFilterSettings(adBlocking: true, available: true),
        );
      }
      await t.pumpAndSettle();
      final item = spoken(
        t,
      ).singleWhere((s) => s.label.contains(french.adBlocker_title));
      expect(h.controller.adBlocking, !failure);
      expect(
        item.flagsCollection.isToggled,
        failure ? Tristate.isFalse : Tristate.isTrue,
      );
      if (failure) {
        expect(fullySeen(t, find.text(french.adBlocker_saveFailed)), isTrue);
        expect(
          announced(t),
          contains(french.adBlocker_saveFailed),
          reason: 'live=${announced(t)}, switch=${item.label}',
        );
      }
    }, variant: iosOnly);
  }

  for (final zero in [false, true]) {
    testWidgets('audit10 a11y location results zero=$zero', (t) async {
      await _open(t, locations: true);
      final search = _key('locations-search');
      await t.enterText(search, 'Frankfurt');
      await t.pumpAndSettle();
      if (zero) {
        await t.enterText(search, 'Frankfurtz');
        await t.pumpAndSettle();
      }
      final message = zero
          ? french.locations_noResults
          : t.widget<Text>(_key('locations-results-count')).data!;
      expect(fullySeen(t, find.text(message).first), isTrue);
      expect(
        announced(t),
        contains(contains(message)),
        reason: 'live=${announced(t)}, expected=$message',
      );
    }, variant: iosOnly);
  }

  for (final browse in [false, true]) {
    testWidgets('audit10 a11y one action in iOS label browse=$browse', (
      t,
    ) async {
      await _open(t, locations: true);
      final action = browse
          ? french.locations_viewCities('France')
          : french.nav_account;
      final item = spoken(t).singleWhere(
        (s) =>
            s.hasAction(SemanticsAction.tap) &&
            (s.label.contains(action) || s.tooltip.contains(action)),
      );
      // SemanticsObject.mm:520-533 appends the tooltip to the iOS label.
      final label = [
        item.label,
        item.tooltip,
      ].where((s) => s.isNotEmpty).join('\n');
      expect(action.allMatches(label), hasLength(1), reason: label);
    }, variant: iosOnly);
  }

  for (final dialogs in [true, false]) {
    testWidgets('audit10 a11y device names in dialogs=$dialogs', (t) async {
      final h = await _open(t, devices: true);
      final manage = find.text(french.devices_manage);
      await scrollToSee(t, manage);
      await t.tap(manage);
      await t.pumpAndSettle();
      final labels = <String>[];
      final details = <String>[];
      for (final i in [0, 1]) {
        final remove = find.descendant(
          of: find.byType(DeviceRow).at(i),
          matching: find.byType(TextButton),
        );
        await scrollToSee(t, remove);
        final data = t.getSemantics(remove).getSemanticsData();
        labels.add(
          [data.label, data.value, data.hint, data.tooltip].join(' | '),
        );
        await _act(t, remove);
        expect(find.byType(AlertDialog), findsOneWidget);
        details.add(spoken(t).map((s) => s.label).join(' | '));
        await t.tap(find.widgetWithText(TextButton, french.action_cancel));
        await t.pumpAndSettle();
      }
      expect(h.api.revokedDevices, isEmpty);
      expect(
        (dialogs ? details : labels).toSet(),
        hasLength(2),
        reason: 'controls=$labels, dialogs=$details',
      );
    }, variant: iosOnly);
  }
  testWidgets('audit10 a11y SmartDNS refusal has its own live message', (
    t,
  ) async {
    final h = await _open(t);
    final smart = _key('smart-dns-open');
    await scrollToSee(t, smart);
    await t.tap(smart);
    await t.pumpAndSettle();
    final node = _key('smart-dns-node-philadelphia-01');
    await scrollToSee(t, node);
    h.api.onChooseSmartDnsNode = (_, _) async => throw const ApiException(
      statusCode: 503,
      errorCode: 'service_unavailable',
    );
    await _act(t, node);
    expect(h.controller.smartDnsFailure, SmartDnsFailure.save);
    final failure = find.descendant(
      of: _key('smart-dns-node-failure'),
      matching: find.byType(Text),
    );
    expect(announced(t), contains(t.widget<Text>(failure.first).data));
  }, variant: iosOnly);
}
