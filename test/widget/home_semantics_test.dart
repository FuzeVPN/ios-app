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

import '../session/support/session_harness.dart';
import '../support/interface_harness.dart';

Finder _key(String name) => find.byKey(ValueKey(name));

Future<InterfaceHarness> _open(
  WidgetTester tester, {
  Phone phone = phoneMax,
  double scale = 1,
  bool locations = false,
}) async {
  usePhone(tester, phone, textScale: scale);
  final h = await InterfaceHarness.account();
  addTearDown(h.close);
  await h.showHome(tester);
  await tester.tap(
    find.text(locations ? french.nav_locations : french.nav_account).last,
  );
  await tester.pumpAndSettle();
  return h;
}

void main() {
  setUpAll(loadAppFonts);
  const refusal = ApiException(statusCode: 429, errorCode: 'rate_limited');

  for (final delayed in [false, true]) {
    testWidgets('home semantics repeated filter refusal delayed=$delayed', (
      tester,
    ) async {
      final h = await _open(tester);
      final toggle = _key('ad-blocker-switch');
      await scrollToSee(tester, toggle);
      h.api.onUpdateDnsFilter = (_, _) async => throw refusal;
      await tapKey(tester, 'ad-blocker-switch');
      final message = french.adBlocker_saveFailed;
      expect(announced(tester), [message]);
      final first = liveRegions(tester).single;
      await h.controller.refreshDevices();
      await tester.pumpAndSettle();
      expect(liveRegions(tester).single, first);
      final gate = Completer<DnsFilterSettings>();
      if (delayed) h.api.onUpdateDnsFilter = (_, _) => gate.future;
      await tester.tap(toggle);
      if (delayed) {
        await tester.pump();
        expect(announced(tester), isEmpty);
        gate.completeError(refusal);
      }
      await tester.pumpAndSettle();
      expect(announced(tester), [message]);
      expect(liveRegions(tester).single, isNot(first));
      final data = tester.getSemantics(toggle).getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.flagsCollection.isToggled, Tristate.isFalse);
      expect(data.label, contains(french.adBlocker_title));
      expect(data.label, isNot(contains(message)));
      h.api.onUpdateDnsFilter = null;
      await tapKey(tester, 'ad-blocker-switch');
      expect(announced(tester), isEmpty);
      expect(h.controller.adBlocking, isTrue);
    }, variant: iosOnly);
  }

  testWidgets('home semantics read failures and retries stay independent', (
    tester,
  ) async {
    final h = await _open(tester);
    await scrollToSee(tester, _key('ad-blocker-switch'));
    h.api.onDnsFilter = (_) async => throw const ApiNetworkException();
    await h.controller.refreshAdBlocker();
    await tester.pumpAndSettle();
    await scrollToSee(tester, _key('ad-blocker-retry'));
    expect(announced(tester), [french.adBlocker_loadFailed]);
    final first = liveRegions(tester).single;
    await tapKey(tester, 'ad-blocker-retry');
    expect(announced(tester), [french.adBlocker_loadFailed]);
    expect(liveRegions(tester).single, isNot(first));
    h.api.onDnsFilter = null;
    await tapKey(tester, 'ad-blocker-retry');
    expect(announced(tester), isEmpty);
    expect(_key('ad-blocker-retry'), findsNothing);
  }, variant: iosOnly);

  testWidgets('home semantics failed refresh keeps the refusal node', (
    tester,
  ) async {
    final h = await _open(tester);
    await scrollToSee(tester, _key('ad-blocker-switch'));
    final read = Completer<DnsFilterSettings>();
    h.api.onDnsFilter = (_) => read.future;
    h.api.onUpdateDnsFilter = (_, _) async => throw refusal;
    final write = h.controller.setAdBlocking(true);
    await h.controller.refreshAdBlocker();
    await write;
    await tester.pumpAndSettle();
    expect(announced(tester), [french.adBlocker_saveFailed]);
    final saved = liveRegions(tester).single;
    read.completeError(const ApiNetworkException());
    await tester.pumpAndSettle();
    expect(announced(tester), [
      french.adBlocker_saveFailed,
      french.adBlocker_loadFailed,
    ]);
    expect(liveRegions(tester), contains(saved));
  }, variant: iosOnly);

  for (final scale in [1.0, 1.94, 3.12]) {
    testWidgets('home semantics one search status with keyboard x$scale', (
      tester,
    ) async {
      await _open(tester, phone: phone15, scale: scale, locations: true);
      final field = _key('locations-search');
      await scrollToSee(tester, field);
      await tester.showKeyboard(field);
      tester.view
        ..viewInsets = const FakeViewPadding(bottom: 336)
        ..padding = const FakeViewPadding(top: 59);
      await tester.pumpAndSettle();
      final status = liveRegions(tester).single;
      for (final (query, expected) in [
        ('a', french.locations_serverCount(2)),
        ('Paris', french.locations_serverCount(1)),
        ('Parisz', french.locations_noResults),
        ('Paris', french.locations_serverCount(1)),
        ('', french.locations_countryCount(2)),
      ]) {
        tester.testTextInput.enterText(query);
        await tester.pumpAndSettle();
        expect(announced(tester), [expected], reason: query);
        expect(liveRegions(tester).single, status);
        expect(
          spoken(tester).where((data) => data.label == expected),
          hasLength(1),
        );
        expect(tester.testTextInput.isVisible, isTrue);
        expect(fullySeen(tester, find.byType(EditableText)), isTrue);
      }
    }, variant: iosOnly);
  }

  testWidgets('home semantics empty favorites keep help and action separate', (
    tester,
  ) async {
    await _open(tester, locations: true);
    await tapKey(tester, 'locations-filter-favorites');
    expect(announced(tester), [french.locations_noFavorites]);
    await tester.enterText(_key('locations-search'), 'Paris');
    await tester.pumpAndSettle();
    expect(announced(tester), [french.locations_noResults]);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(announced(tester), [french.locations_noResults]);
    expect(
      spoken(
        tester,
      ).where((data) => data.label == french.locations_noResultsHint),
      hasLength(1),
    );
    final action = _key('locations-empty-action');
    expect(
      tester
          .getSemantics(action)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isTrue,
    );
    await tapKey(tester, 'locations-empty-action');
    expect(announced(tester), [french.locations_noFavorites]);
    await tapKey(tester, 'locations-empty-action');
    expect(announced(tester), [french.locations_countryCount(2)]);
  }, variant: iosOnly);

  for (final scale in [1.0, 2.0]) {
    testWidgets('home semantics country and city actions x$scale', (
      tester,
    ) async {
      await _open(tester, locations: true, scale: scale);
      for (final (key, action, count) in [
        (
          'browse-country-FR',
          french.locations_viewCities('France'),
          french.locations_cityCount(1),
        ),
        (
          'browse-city-FR-paris',
          french.locations_viewServers('Paris'),
          french.locations_serverCount(1),
        ),
      ]) {
        await scrollToSee(tester, _key(key));
        final item = spoken(tester).singleWhere(
          (data) =>
              data.hasAction(SemanticsAction.tap) &&
              data.label.contains(action),
        );
        expect(action.allMatches(item.label + item.tooltip), hasLength(1));
        expect(item.label, contains(count));
        expect(find.byTooltip(action), findsOneWidget);
        await tapKey(tester, key);
      }
      expect(_key('location-paris-01'), findsOneWidget);
    }, variant: iosOnly);
  }

  for (final otherName in ['iPad', 'iPhone', '']) {
    testWidgets('home semantics current and other device "$otherName"', (
      tester,
    ) async {
      final h = await _open(tester);
      final devices = [
        for (final (id, name, location) in [
          ('local-a', otherName.isEmpty ? ' ' : 'iPhone', frankfurt),
          ('local-b', otherName, otherName.isEmpty ? frankfurt : paris),
        ])
          VpnDevice(
            deviceId: id,
            name: name,
            location: location,
            createdAt: null,
          ),
      ];
      h.api.onDevices = (_) async => DeviceList(limit: 4, devices: devices);
      await h.controller.refreshDevices();
      h.controller.currentDeviceId = devices.first.deviceId;
      await tester.pumpAndSettle();
      final manage = find.text(french.devices_manage);
      await scrollToSee(tester, manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      final labels = <String>{};
      for (final (index, device) in devices.indexed) {
        final button = find.descendant(
          of: find.byType(DeviceRow).at(index),
          matching: find.byType(TextButton),
        );
        await scrollToSee(tester, button);
        final data = tester.getSemantics(button).getSemanticsData();
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(data.flagsCollection.isButton, isTrue);
        expect(french.action_remove.allMatches(data.label), hasLength(1));
        expect(data.label.contains(french.devices_thisDevice), index == 0);
        expect(data.label, isNot(contains(device.deviceId)));
        if (otherName.isEmpty) {
          expect(data.label, contains(french.devices_unnamed));
          expect(data.label, matches(RegExp('#[0-9A-F]{8}')));
        } else {
          expect(data.label, contains(device.name));
          if (otherName == 'iPhone') {
            expect(data.label, contains(device.location!.city));
          }
        }
        labels.add(data.label);
      }
      expect(labels, hasLength(2));
      expect(h.api.revokedDevices, isEmpty);
    }, variant: iosOnly);
  }
}
