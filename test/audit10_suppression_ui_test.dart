import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/widgets/account_deletion_dialog.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';
import 'support/interface_harness.dart';

// The two invocations joining a single native end receive the same verdict.
class _Exit extends AccountsStore {
  bool failed = false;

  @override
  Future<SessionTerminationResult> clearSessionFor(
    SessionEndCause cause,
  ) async {
    causes.add(cause);
    this.session = null;
    return failed
        ? const SessionTerminationResult(
            sessionCleared: true,
            tunnelStopped: false,
            stopError: 'tunnel_stop_timeout',
          )
        : const SessionTerminationResult.complete();
  }
}

void main() {
  setUpAll(loadAppFonts);
  for (final (phone, scale) in [
    (phone15, 1.0),
    (phoneSe, 1.94),
    (phoneSe, 2.76),
  ]) {
    testWidgets('audit10 suppression reset notice $phone scale=$scale', (
      tester,
    ) async {
      usePhone(tester, phone, textScale: scale);
      final h = await InterfaceHarness.account(hasPassword: false);
      addTearDown(h.close);
      await h.showHome(tester);
      final ctx = tester.element(find.byType(Scaffold).first);
      unawaited(showAccountDeletionRequest(ctx, h.controller));
      await tester.pumpAndSettle();
      final button = find.byKey(
        const ValueKey('delete-account-forgot-password'),
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(h.api.resetEmails.length, 1);
      expect(h.api.deletions, 0);
      final sent = find.text(
        french.notice_controller_message('password_reset_sent', ''),
      );
      expect(sent, findsOneWidget);
      final notice = tester.getRect(sent);
      final visible = sent.hitTestable().evaluate().isNotEmpty;
      final dialog = tester.getRect(find.byType(AlertDialog));
      final scroll = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Scrollable),
      );
      final zone = tester.getRect(scroll.first);
      await tester.ensureVisible(sent);
      await tester.pumpAndSettle();
      expect(sent.hitTestable(), findsOneWidget);
      expect(
        visible,
        isTrue,
        reason: 'notice=$notice, area=$zone, dialog=$dialog',
      );
    }, variant: iosOnly);
  }
  for (final retry in [false, true]) {
    testWidgets('audit10 suppression visible after cleanup retry=$retry', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final store = _Exit()
        ..deviceId = null
        ..failed = retry;
      final api = InterfaceApi()..hasPassword = true;
      store.session = session.session('token-b');
      final tunnel = InterfaceTunnel();
      final c = VpnAppController(
        api: api,
        sessionStore: store,
        tunnel: tunnel,
        preferences: session.SessionPreferences(),
      );
      addTearDown(() async {
        c.dispose();
        await tunnel.close();
      });
      await c.initialize();
      expect(c.canRequestAccountDeletion, isTrue);
      await tester.pumpWidget(FuzeVpnApp(controller: c, autoInitialize: false));
      await tester.pumpAndSettle();
      final ctx = tester.element(find.byType(Scaffold).first);
      final copy = AppLocalizations.of(ctx);
      unawaited(showAccountDeletionRequest(ctx, c));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('delete-account-password'));
      await tester.enterText(field, 'fixture');
      final button = find.byKey(const ValueKey('delete-account-continue'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(api.deletions, 1);
      expect(c.notice?.messageKey, 'account.deletionAccepted');
      final accepted = find.text(copy.account_deletionAccepted);
      final initial = accepted.evaluate().isNotEmpty;
      if (retry) {
        expect(c.sessionTermination?.tunnelStopped, isFalse);
        expect(find.text(copy.session_retryStop), findsOneWidget);
        store.failed = false;
        await tester.tap(find.text(copy.session_retryStop));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(api.deletions, 1);
      expect(c.sessionTermination, isNull);
      expect(find.byKey(const ValueKey('welcome-page')), findsOneWidget);
      expect(
        initial || accepted.evaluate().isNotEmpty,
        isTrue,
        reason:
            'before retry=$initial, final notice=${c.notice?.messageKey}, end causes=${store.causes}',
      );
    }, variant: iosOnly);
  }
}
