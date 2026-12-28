import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

Finder _key(String value) => find.byKey(ValueKey(value));

Future<InterfaceHarness> _open(
  WidgetTester t, {
  Phone phone = phone15,
  double scale = 1,
  bool dark = false,
}) async {
  usePhone(t, phone, textScale: scale);
  final h = await InterfaceHarness.account();
  addTearDown(h.close);
  h.controller.locale = const Locale('fr');
  if (dark) h.controller.themeMode = ThemeMode.dark;
  await t.pumpWidget(
    FuzeVpnApp(controller: h.controller, autoInitialize: false),
  );
  await t.pumpAndSettle();
  await t.tap(find.text(french.nav_account).last);
  await t.pumpAndSettle();
  return h;
}

Future<void> _reach(WidgetTester t, String key) async {
  final list = find.byType(Scrollable).hitTestable().first;
  await t.scrollUntilVisible(_key(key), 160, scrollable: list, maxScrolls: 120);
  await t.pumpAndSettle();
  expect(_key(key).hitTestable(), findsOneWidget);
}

void main() {
  setUpAll(loadAppFonts);
  for (final twice in [false, true]) {
    for (final act in [
      'language-settings',
      'appearance-settings',
      'account-sign-out',
    ]) {
      testWidgets('audit10 UI pop $act twice=$twice', (t) async {
        final h = await _open(t);
        await _reach(t, act);
        await tapKey(t, act);
        final Finder button = switch (act) {
          'language-settings' => _key('language-system'),
          'appearance-settings' => _key('theme-light'),
          _ => find.text(french.action_cancel),
        };
        expect(button.hitTestable(), findsOneWidget);
        final where = t.getCenter(button);
        await t.tapAt(where);
        if (twice) await t.tapAt(where);
        await t.pumpAndSettle();
        expect(find.byType(HomeShell), findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
        expect(h.controller.isSignedIn, isTrue);
      }, variant: iosOnly);
    }
  }

  for (final copyWorks in [false, true]) {
    for (final link in ['privacy', 'support']) {
      for (final scale in [1.0, 1.94]) {
        testWidgets('audit10 UI externalLink copy=$copyWorks $link x$scale', (
          t,
        ) async {
          const channel = MethodChannel('plugins.flutter.io/url_launcher');
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (_) async => false,
          );
          addTearDown(
            () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              channel,
              null,
            ),
          );
          useClipboard(t, works: () => copyWorks);
          await _open(t, phone: phoneSe, scale: scale);
          await _reach(t, 'contact-support');
          if (link == 'privacy') {
            await t.scrollUntilVisible(
              find.text(french.settings_privacy),
              120,
              scrollable: find.byType(Scrollable).hitTestable().first,
            );
            await t.pumpAndSettle();
            await t.tap(find.text(french.settings_privacy));
            await t.pumpAndSettle();
          } else {
            await tapKey(t, 'contact-support');
          }
          await tapKey(t, 'copy-external-link');
          final label = link == 'support'
              ? (copyWorks ? french.action_copied : french.action_copyFailed)
              : (copyWorks
                    ? french.externalLink_copied
                    : french.externalLink_copyFailed);
          final msg = find.text(label);
          final view = find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(Scrollable),
              )
              .first;
          expect(msg, findsOneWidget);
          expect(
            fullySeen(t, msg),
            isTrue,
            reason:
                '${t.getRect(msg)} in ${t.getRect(view)}, live=${announced(t)}',
          );
        }, variant: iosOnly);
      }
    }
  }
  for (final twice in [false, true]) {
    testWidgets('audit10 UI deferred notice dismiss twice=$twice', (t) async {
      final h = await _open(t);
      h.tunnel.emit(connectedAt(h.controller.selectedLocation!));
      await t.pumpAndSettle();
      await t.tap(find.text(french.nav_locations).last);
      await t.pumpAndSettle();
      h.api.locationsFailure = const ApiException(
        statusCode: 500,
        errorCode: 'server_error',
      );
      await h.controller.refreshLocations();
      await t.pumpAndSettle();
      final previous = h.controller.notice;
      expect(previous?.titleKey, 'notice.api.title');
      h.tunnel.emit(
        VpnRuntimeState.fromWire({
          'status': 'error',
          'protocol': 'wireguard',
          'message_code': 'tunnel_disconnected',
        }),
      );
      await t.pumpAndSettle();
      expect(h.controller.notice, same(previous));
      h.api.locationsFailure = null;
      final close = find.byTooltip(french.notice_close).hitTestable();
      final xy = t.getCenter(close);
      await t.tapAt(xy);
      expect(h.controller.notice?.arguments['code'], 'tunnel_disconnected');
      if (twice) await t.tapAt(xy);
      await t.pumpAndSettle();
      expect(h.controller.notice?.arguments['code'], 'tunnel_disconnected');
    }, variant: iosOnly);
  }

  for (final scale in [1.0, 1.94]) {
    testWidgets('audit10 UI deferred notice visibility x$scale', (t) async {
      final h = await _open(t, phone: phoneSe, scale: scale);
      h.tunnel.emit(connectedAt(h.controller.selectedLocation!));
      await t.pumpAndSettle();
      await t.tap(find.text(french.nav_locations).last);
      await t.pumpAndSettle();
      h.api.locationsFailure = const ApiException(
        statusCode: 500,
        errorCode: 'server_error',
      );
      await h.controller.refreshLocations();
      await t.pumpAndSettle();
      final previous = h.controller.notice;
      expect(previous?.titleKey, 'notice.api.title');
      h.tunnel.emit(
        VpnRuntimeState.fromWire({
          'status': 'error',
          'protocol': 'wireguard',
          'message_code': 'tunnel_disconnected',
        }),
      );
      await t.pumpAndSettle();
      expect(h.controller.notice, same(previous));
      h.api.locationsFailure = null;
      final close = find.byTooltip(french.notice_close).hitTestable();
      final xy = t.getCenter(close);
      await t.tapAt(xy);
      expect(h.controller.notice?.arguments['code'], 'tunnel_disconnected');

      await t.pumpAndSettle();
      expect(h.controller.notice?.arguments['code'], 'tunnel_disconnected');

      final title = french.notice_native_title(
        'tunnel_disconnected',
        'WireGuard',
      );
      final msg = find.text(title);
      final list = t.getRect(find.byType(ListView));
      final rect = msg.evaluate().isNotEmpty ? t.getRect(msg) : null;
      final seen = fullySeen(t, msg);
      final live = announced(t);
      if (!seen) {
        await t.scrollUntilVisible(
          msg,
          120,
          scrollable: find.byType(Scrollable).hitTestable().first,
        );
        await t.pumpAndSettle();
        expect(fullySeen(t, msg), isTrue);
      }
      expect(seen, isTrue, reason: '$title $rect in $list, live=$live');
    }, variant: iosOnly);
  }
  for (final dims in [
    const Size(667, 375),
    const Size(852, 393),
    const Size(1024, 768),
  ]) {
    for (final scale in [1.0, 1.94, 3.12]) {
      testWidgets('audit10 UI keyboard landscape $dims x$scale', (t) async {
        await _open(
          t,
          phone: dims.width == 852 ? phone15 : phoneSe,
          scale: scale,
          dark: true,
        );
        await t.tap(find.text(french.nav_locations).last);
        await t.pumpAndSettle();
        await _reach(t, 'locations-search');
        await t.tap(_key('locations-search'));
        await t.pumpAndSettle();
        t.testTextInput.enterText('Frankfurt');
        await t.pumpAndSettle();
        final edge = dims.width == 852 ? 47.0 : 0.0;
        t.view
          ..physicalSize = dims
          ..viewInsets = FakeViewPadding(
            bottom: dims.width == 667
                ? 216
                : dims.width == 852
                ? 225
                : 338,
          )
          ..padding = FakeViewPadding(left: edge, right: edge)
          ..viewPadding = FakeViewPadding(
            left: edge,
            right: edge,
            bottom: edge > 0 ? 21 : 0,
          );
        await t.pumpAndSettle();
        final field = find.byType(EditableText, skipOffstage: false);
        expect(t.widget<EditableText>(field).focusNode.hasFocus, isTrue);
        final rect = t.getRect(field);
        final list = t.getRect(find.byType(ListView));
        expect(list.contains(rect.center), isTrue, reason: '$rect in $list');
        expect(t.takeException(), isNull);
      }, variant: iosOnly);
    }
  }
}
