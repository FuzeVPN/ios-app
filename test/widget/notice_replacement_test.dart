import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/widgets/notice_card.dart';

import '../support/interface_harness.dart';

const _interruption = VpnRuntimeState(
  phase: VpnRuntimePhase.error,
  protocol: VpnProtocol.wireGuard,
  messageCode: 'tunnel_disconnected',
);
final _title = french.notice_native_title('tunnel_disconnected', 'WireGuard');
final _close = find.byTooltip(french.notice_close).hitTestable();

void main() {
  setUpAll(loadAppFonts);

  for (final (page, preference) in [
    (french.nav_locations, null),
    (french.nav_account, 'theme'),
    (french.nav_connection, 'protocol'),
  ]) {
    testWidgets('$page keeps a deferred failure until its own dismissal', (
      tester,
    ) async {
      usePhone(tester, phoneSe, textScale: 1.94);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      await h.showHome(tester);
      await tester.tap(find.text(page).last);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -460));
      await tester.pumpAndSettle();
      final previous = preference == null
          ? const AppNotice(
              titleKey: 'notice.targetUnavailable.title',
              messageKey: 'connection.locationUnavailable',
              arguments: {'name': 'Paris'},
            )
          : AppNotice(
              titleKey: 'notice.preferenceSave.title',
              messageKey: 'notice.preferenceSave.message',
              arguments: {'preference': preference},
            );
      h.controller.notice = previous;
      h.tunnel.emit(_interruption);
      await tester.pumpAndSettle();
      expect(h.controller.notice, same(previous));
      final point = tester.getCenter(_close);
      await tester.tapAt(point);
      final successor = h.controller.notice;
      expect(successor?.arguments['code'], _interruption.messageCode);
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(h.controller.notice, same(successor));
      expect(fullySeen(tester, find.text(_title)), isTrue);
      expect(announced(tester).where((s) => s.contains(_title)), hasLength(1));
      await tester.tap(_close);
      await tester.pumpAndSettle();
      expect(h.controller.notice, isNull);
      h.tunnel.emit(await h.tunnel.getState());
      await tester.pumpAndSettle();
      expect(h.controller.notice, isNull);
      expect(announced(tester).where((s) => s.contains(_title)), isEmpty);
    }, variant: iosOnly);
  }

  testWidgets('a replacement starts at the top of a scrolled banner', (
    tester,
  ) async {
    usePhone(tester, phoneSe1, textScale: 3.12);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await h.showHome(tester);
    await tester.tap(find.text(french.nav_locations).last);
    await tester.pumpAndSettle();
    h.tunnel.emit(
      const VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        protocol: VpnProtocol.openVpn,
        messageCode: 'openvpn_recovery_failed',
      ),
    );
    await tester.pumpAndSettle();
    final first = h.controller.notice;
    expect(first?.arguments['code'], 'openvpn_recovery_failed');
    final banner = find.ancestor(
      of: find.byType(NoticeCard),
      matching: find.byType(SingleChildScrollView),
    );
    await tester.drag(banner, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(_close, findsNothing);
    h.tunnel.emit(_interruption);
    await tester.pumpAndSettle();
    h.controller.retireNotice(first);
    await tester.pumpAndSettle();
    expect(_close, findsOneWidget);
    expect(fullySeen(tester, find.text(_title)), isTrue);
  }, variant: iosOnly);

  testWidgets('the IPv4 shortcut cannot dismiss a new identical message', (
    tester,
  ) async {
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    AppNotice fallback() => AppNotice(
      titleKey: 'network.ipv4Fallback',
      messageKey: 'network.ipv4Fallback',
    );
    h.controller.notice = fallback();
    await tester.pumpWidget(
      interfaceApp(
        h.controller,
        home: () => Scaffold(body: NoticeCard.fromController(h.controller)),
      ),
    );
    final next = fallback();
    h.controller.notice = next;
    await tester.tap(_close);
    expect(h.controller.notice, same(next));
  }, variant: iosOnly);
}
