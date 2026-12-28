import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';
import 'support/interface_harness.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Future<InterfaceHarness> _open(
  WidgetTester tester,
  Phone phone,
  double scale, {
  bool locations = false,
  InterfaceTunnel? tunnel,
}) async {
  usePhone(tester, phone, textScale: scale);
  final h = await InterfaceHarness.account(withTunnel: tunnel);
  addTearDown(h.close);
  await h.showHome(tester);
  await tester.tap(
    find.text(locations ? french.nav_locations : french.nav_account).last,
  );
  await tester.pumpAndSettle();
  return h;
}

Future<void> _reveal(
  WidgetTester tester,
  String name, {
  bool bottom = false,
}) async {
  await tester.scrollUntilVisible(
    _key(name),
    137,
    scrollable: find.byType(Scrollable).hitTestable().first,
  );
  await tester.pumpAndSettle();
  if (bottom) {
    await Scrollable.ensureVisible(tester.element(_key(name)), alignment: 1);
    await tester.pumpAndSettle();
  }
  expect(_key(name).hitTestable(), findsOneWidget);
}

void _visible(WidgetTester tester, String label) {
  final text = find.descendant(
    of: find.byType(ListView),
    matching: find.text(label, skipOffstage: false),
    skipOffstage: false,
  );
  final area = text.evaluate().length == 1 ? tester.getRect(text) : null;
  final list = tester.getRect(find.byType(ListView));
  final live = announced(tester).where((s) => s.contains(label)).length;
  expect(
    fullySeen(tester, find.text(label)),
    isTrue,
    reason: '$label — $area in $list, matching live regions $live',
  );
}

class _Tunnel extends InterfaceTunnel {
  Completer<void>? read;
  bool preparationFails = false;
  int reads = 0;
  int exports = 0;
  Completer<void>? exportGate;
  @override
  Future<Map<String, Object?>> diagnosticMetadata() async {
    const code = 'diagnostic_metadata_unavailable';
    if (preparationFails) throw const NativeVpnException(code);
    if (read case final gate?) {
      reads++;
      await gate.future;
    }
    return super.diagnosticMetadata();
  }

  @override
  Future<bool> exportDiagnosticReport(String json) async {
    exports++;
    await exportGate?.future;
    throw const NativeVpnException('diagnostic_export_failed');
  }
}

void main() {
  setUpAll(loadAppFonts);

  for (final previous in [false, true]) {
    testWidgets(
      'audit9 UI filter rejected write after failed refresh=$previous',
      (tester) async {
        final h = await _open(tester, phone15, 1);
        await _reveal(tester, 'ad-blocker-switch');
        expect(h.controller.adBlocking, isFalse);
        if (previous) {
          h.api.onDnsFilter = (_) async => throw const ApiNetworkException();
          await tester.tap(find.text(french.nav_connection).last);
          await tester.pumpAndSettle();
          await tester.tap(find.text(french.nav_account).last);
          await tester.pumpAndSettle();
          expect(h.controller.adBlockerLoadFailed, isTrue);
          expect(find.text(french.adBlocker_loadFailed), findsOneWidget);
        }
        h.api.onUpdateDnsFilter = (_, _) async => throw const ApiException(
          statusCode: 429,
          errorCode: 'rate_limited',
        );
        await tapKey(tester, 'ad-blocker-switch');
        expect(
          h.api.dnsFilterCalls.where((transfer) => transfer.$1 == 'PUT true'),
          hasLength(1),
        );
        expect(h.controller.adBlocking, isFalse);
        expect(h.controller.adBlockerSaveFailed, isTrue);
        expect(
          tester.widget<Text>(_key('ad-blocker-status')).data,
          french.adBlocker_saveFailed,
        );
      },
      variant: iosOnly,
    );
  }

  for (final bottom in [false, true]) {
    testWidgets(
      'audit9 UI filter rejected write is visible at bottom=$bottom',
      (tester) async {
        final h = await _open(tester, phone15, 1);
        await _reveal(tester, 'ad-blocker-switch', bottom: bottom);
        expect(fullySeen(tester, _key('ad-blocker-switch')), isTrue);
        h.api.onUpdateDnsFilter = (_, _) async => throw const ApiException(
          statusCode: 429,
          errorCode: 'rate_limited',
        );
        await tapKey(tester, 'ad-blocker-switch');
        expect(h.controller.adBlockerSaveFailed, isTrue);
        _visible(tester, french.adBlocker_saveFailed);
      },
      variant: iosOnly,
    );
  }

  for (final scale in [1.0, 1.94]) {
    testWidgets(
      'audit9 UI locations pull-to-refresh refusal at text scale $scale',
      (tester) async {
        final h = await _open(tester, phoneSe, scale, locations: true);
        h.api.locationsFailure = const ApiException(
          statusCode: 503,
          errorCode: 'server_error',
        );
        final calls = h.api.locationCalls;
        await tester.drag(find.byType(ListView), const Offset(0, 400));
        await tester.pumpAndSettle();
        expect(h.api.locationCalls, calls + 1);
        expect(h.controller.notice?.arguments['code'], 'server_error');
        _visible(tester, french.notice_api_title('server_error'));
      },
      variant: iosOnly,
    );

    testWidgets(
      'audit9 UI diagnostics preparation refusal at text scale $scale',
      (tester) async {
        final tunnel = _Tunnel();
        final h = await _open(tester, phoneSe, scale, tunnel: tunnel);
        await _reveal(tester, 'open-diagnostics');
        await tapKey(tester, 'open-diagnostics');
        await _reveal(tester, 'run-diagnostics', bottom: true);
        tunnel.preparationFails = true;
        await tapKey(tester, 'run-diagnostics');
        expect(h.controller.diagnosticsPreparationFailed, isTrue);
        _visible(tester, french.diagnostics_preparationFailed);
      },
      variant: iosOnly,
    );
  }

  for (final waitFrame in [true, false]) {
    testWidgets('audit9 UI diagnostics two taps with frame=$waitFrame', (
      tester,
    ) async {
      final tunnel = _Tunnel();
      final h = await _open(tester, phone15, 1, tunnel: tunnel);
      await _reveal(tester, 'open-diagnostics');
      await tapKey(tester, 'open-diagnostics');
      await _reveal(tester, 'run-diagnostics');
      final button = _key('run-diagnostics');
      final pending = Completer<void>();
      tunnel.read = pending;
      await tester.tap(button);
      expect(h.controller.diagnosticsBusy, isTrue);
      if (waitFrame) await tester.pump();
      await tester.tap(button);
      pending.complete();
      await tester.pumpAndSettle();
      expect(h.controller.diagnosticReport, isNotNull);
      expect(tunnel.reads, 1);
    }, variant: iosOnly);

    testWidgets('audit9 UI second export refusal with frame=$waitFrame', (
      tester,
    ) async {
      final tunnel = _Tunnel();
      final h = await _open(tester, phone15, 1, tunnel: tunnel);
      await _reveal(tester, 'open-diagnostics');
      await tapKey(tester, 'open-diagnostics');
      await _reveal(tester, 'run-diagnostics');
      await tapKey(tester, 'run-diagnostics');
      expect(h.controller.diagnosticReport, isNotNull);
      for (var i = 1; i <= 2; i++) {
        await _reveal(tester, 'export-diagnostic-report', bottom: true);
        final pending = Completer<void>();
        tunnel.exportGate = pending;
        await tester.tap(_key('export-diagnostic-report'));
        if (waitFrame) await tester.pump();
        pending.complete();
        await tester.pumpAndSettle();
        expect(tunnel.exports, i);
        expect(h.controller.diagnosticExportFailed, isTrue);
        _visible(tester, french.diagnostics_exportFailed);
      }
    }, variant: iosOnly);
  }

  for (final scale in [1.94, 1.0]) {
    testWidgets('audit9 UI focused search after rotating phone15 x$scale', (
      tester,
    ) async {
      await _open(tester, phone15, scale, locations: true);

      await _reveal(tester, 'locations-search');
      await tester.tap(_key('locations-search'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      tester.view.padding = const FakeViewPadding(top: 59);
      await tester.pumpAndSettle();
      tester.testTextInput.enterText('London');
      await tester.pumpAndSettle();
      expect(fullySeen(tester, find.byType(EditableText)), isTrue);
      tester.view
        ..physicalSize = const Size(852, 393)
        ..viewInsets = const FakeViewPadding(bottom: 225)
        ..padding = const FakeViewPadding(left: 47, right: 47)
        ..viewPadding = const FakeViewPadding(left: 47, right: 47, bottom: 21);
      await tester.pumpAndSettle();
      final field = find.byType(EditableText, skipOffstage: false);
      final w = tester.widget<EditableText>(field);
      expect(w.controller.text, 'London');
      expect(w.focusNode.hasFocus, isTrue);
      final rect = tester.getRect(field);
      final list = tester.getRect(find.byType(ListView));
      final visible = rect.overlaps(list);
      tester.testTextInput.enterText('Londons');
      await tester.pumpAndSettle();
      expect(
        tester.getRect(field).overlaps(tester.getRect(find.byType(ListView))),
        isTrue,
      );
      expect(
        visible,
        isTrue,
        reason: 'Focused search $rect outside viewport $list before next key',
      );
    }, variant: iosOnly);
  }
}
