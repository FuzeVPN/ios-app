// The shared notice: what a screen reader announces, what a copy answers,
// and when a failure that no longer holds leaves the screen.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/widgets/notice_card.dart';

import 'support/interface_harness.dart';

const _networkCut = ApiNetworkException();
const _wrongPassword = ApiException(
  statusCode: 401,
  errorCode: 'invalid_credentials',
);
final _copyReference = find.byKey(const ValueKey('notice-copy-reference'));

void main() {
  setUpAll(loadAppFonts);

  Future<void> submitLogin(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-email')),
      'b@example.test',
    );
    await tester.enterText(
      find.byKey(const ValueKey('auth-login-password')),
      'wrong',
    );
    final submit = find.byKey(const ValueKey('auth-login-submit'));
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
  }

  Future<InterfaceHarness> loginPage(WidgetTester tester) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.signedOut();
    addTearDown(h.close);
    await tester.pumpWidget(
      interfaceApp(
        h.controller,
        home: () => WelcomePage(controller: h.controller),
      ),
    );
    await tester.pumpAndSettle();
    await tapKey(tester, 'welcome-sign-in');
    return h;
  }

  group('VoiceOver', () {
    testWidgets('announces a refused sign-in in full', (tester) async {
      final semantics = tester.ensureSemantics();
      final h = await loginPage(tester);
      h.api.loginFailure = _wrongPassword;
      expect(announced(tester), isEmpty);
      await submitLogin(tester);
      // Back at the top, where the notice is.
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      expect(announced(tester), [
        '${french.notice_api_title('invalid_credentials')}\n'
            '${french.notice_api_message('invalid_credentials')}',
      ]);
      semantics.dispose();
    }, variant: iosOnly);

    testWidgets('announces a refused connection and a removed device', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      await h.showHome(tester);
      h.api.locationsFailure = const ApiException(
        statusCode: 409,
        errorCode: 'server_full',
      );
      await h.controller.refreshLocations();
      await tester.pumpAndSettle();
      final full =
          '${french.notice_api_title('server_full')}\n'
          '${french.notice_api_message('server_full')}';
      expect(announced(tester), contains(full));
      // The buttons of the card keep nodes of their own.
      expect(
        spoken(tester).where(
          (data) =>
              data.hasAction(SemanticsAction.tap) && data.label.contains(full),
        ),
        isEmpty,
      );

      await tester.tap(find.text(french.nav_account));
      await tester.pumpAndSettle();
      await h.controller.revokeDevice(
        const VpnDevice(
          deviceId: 'device-b',
          name: 'Tablette',
          location: null,
          createdAt: null,
          profiles: [],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        announced(tester).single,
        contains(french.notice_controller_message('device_revoked', '')),
      );
      semantics.dispose();
    }, variant: iosOnly);

    for (final locked in [false, true]) {
      testWidgets('tells the VPN status from the location '
          '(${locked ? 'connecting' : 'disconnected'})', (tester) async {
        final semantics = tester.ensureSemantics();
        usePhone(tester, phone15);
        final h = await InterfaceHarness.account();
        addTearDown(h.close);
        await h.showHome(tester);
        final pending = Completer<void>();
        if (locked) {
          // A connection under way: the location cannot be chosen meanwhile.
          h.api.onRegister = (_, _) async {
            await pending.future;
            throw _networkCut;
          };
          unawaited(h.controller.connect());
          await tester.pump(const Duration(milliseconds: 300));
        }
        final nodes = spoken(tester);
        final status = nodes.singleWhere(
          (data) => data.flagsCollection.isLiveRegion,
        );
        expect(
          status.label,
          startsWith(locked ? french.status_preparing : french.status_idle),
        );
        expect(status.flagsCollection.isButton, isFalse);
        expect(status.hasAction(SemanticsAction.tap), isFalse);
        final location = nodes.singleWhere(
          (data) => data.label.startsWith('${french.connection_location}\n'),
        );
        expect(location.flagsCollection.isButton, isTrue);
        expect(location.hasAction(SemanticsAction.tap), !locked);
        expect(location.value, 'Frankfurt, Allemagne');
        // Neither the status nor its own value again, but what the button
        // does, or why it waits.
        expect(
          location.label,
          '${french.connection_location}\n'
          '${locked ? french.locations_changeBusy : french.connection_changeLocation}',
        );
        semantics.dispose();
        pending.complete();
        await tester.pumpAndSettle();
      }, variant: iosOnly);
    }
  });

  testWidgets('copying the reference says what became of it', (tester) async {
    final semantics = tester.ensureSemantics();
    usePhone(tester, phoneSe1);
    var works = true;
    useClipboard(tester, works: () => works);
    AppNotice notice(String code) => AppNotice(
      titleKey: 'notice.api.title',
      messageKey: 'notice.api.message',
      arguments: const <String, Object?>{'code': 'network_unavailable'},
      diagnosticCode: code,
    );
    late StateSetter update;
    var shown = notice('NET-1');
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await tester.pumpWidget(
      interfaceApp(
        h.controller,
        home: () => Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return NoticeCard(notice: shown, onDismiss: () {});
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(french.action_copied), findsNothing);

    await tester.tap(_copyReference);
    await tester.pumpAndSettle();
    expect(fullySeen(tester, find.text(french.action_copied)), isTrue);
    expect(announced(tester), contains(french.action_copied));

    // The same answer again, for a copy of its own.
    final first = liveRegions(tester);
    await tester.tap(_copyReference);
    await tester.pumpAndSettle();
    expect(announced(tester), contains(french.action_copied));
    expect(liveRegions(tester).difference(first), hasLength(1));

    works = false;
    await tester.tap(_copyReference);
    await tester.pumpAndSettle();
    expect(find.text(french.action_copied), findsNothing);
    expect(fullySeen(tester, find.text(french.action_copyFailed)), isTrue);
    expect(announced(tester), contains(french.action_copyFailed));

    // Another failure has another reference, not copied yet.
    update(() => shown = notice('NET-2'));
    await tester.pumpAndSettle();
    expect(find.text(french.action_copyFailed), findsNothing);
    semantics.dispose();
  }, variant: iosOnly);

  group('a failure that no longer holds', () {
    test('leaves with the next successful read of the locations', () async {
      final h = await InterfaceHarness.account();
      h.api.locationsFailure = _networkCut;
      await h.controller.refreshLocations();
      expect(h.controller.notice, isNotNull);
      // The same read failing again, or in the background, keeps it.
      await h.controller.refreshLocations(quiet: true);
      expect(h.controller.notice, isNotNull);
      h.api.locationsFailure = null;
      await h.controller.refreshLocations();
      expect(h.controller.notice, isNull);
      await h.close();
    });

    test('leaves with the next successful read of the devices', () async {
      final h = await InterfaceHarness.account();
      h.api.onDevices = (_) async => throw _networkCut;
      await h.controller.refreshDevices();
      expect(h.controller.notice, isNotNull);
      h.api.onDevices = null;
      await h.controller.refreshDevices();
      expect(h.controller.notice, isNull);
      await h.close();
    });

    test('is not taken for another one', () async {
      final h = await InterfaceHarness.account();
      // Each list only answers for its own failure.
      h.api.locationsFailure = _networkCut;
      await h.controller.refreshLocations();
      final locations = h.controller.notice;
      await h.controller.refreshDevices();
      expect(h.controller.notice, same(locations));
      h.api.locationsFailure = null;
      h.api.onDevices = (_) async => throw _networkCut;
      await h.controller.refreshDevices();
      final devices = h.controller.notice;
      expect(devices, isNot(same(locations)));
      await h.controller.refreshLocations();
      expect(h.controller.notice, same(devices));
      // Nor for a notice set since.
      const other = AppNotice(
        titleKey: 'billing.title',
        messageKey: 'guest.premiumRequired',
      );
      h.controller.notice = other;
      h.api.onDevices = null;
      await h.controller.refreshDevices();
      expect(h.controller.notice, same(other));
      await h.close();
    });
  });

  group('the login page', () {
    testWidgets('takes its refusal away with it', (tester) async {
      final h = await loginPage(tester);
      h.api.loginFailure = _wrongPassword;
      await submitLogin(tester);
      expect(h.controller.notice?.arguments['code'], 'invalid_credentials');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(WelcomePage), findsOneWidget);
      expect(h.controller.notice, isNull);
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'welcome-sign-in');
      expect(find.byType(AuthenticationPage), findsOneWidget);
      expect(
        find.text(french.notice_api_message('invalid_credentials')),
        findsNothing,
      );
    }, variant: iosOnly);

    testWidgets('does so over a guest account too', (tester) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.guest();
      addTearDown(h.close);
      await h.showHome(tester);
      await tester.tap(find.text(french.nav_account));
      await tester.pumpAndSettle();
      await scrollToSee(
        tester,
        find.byKey(const ValueKey('guest-existing-subscriber-sign-in')),
      );
      await tapKey(tester, 'guest-existing-subscriber-sign-in');
      h.api.loginFailure = _wrongPassword;
      await submitLogin(tester);
      expect(h.controller.notice?.arguments['code'], 'invalid_credentials');
      await tapKey(tester, 'guest-login-close');
      expect(find.byType(AuthenticationDialog), findsNothing);
      expect(h.controller.notice, isNull);
      expect(h.controller.profile?.isGuest, isTrue);
    }, variant: iosOnly);

    for (final (name, failure) in <(String, Object)>[
      ('no network', _networkCut),
      (
        '503',
        const ApiException(statusCode: 503, errorCode: 'service_unavailable'),
      ),
    ]) {
      testWidgets('leaves why an accepted sign-in could not read its account '
          '($name)', (tester) async {
        usePhone(tester, phone15);
        final h = await InterfaceHarness.signedOut();
        addTearDown(h.close);
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await h.controller.setLocale(const Locale('fr'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('welcome-sign-in')),
        );
        await tester.pumpAndSettle();
        await tapKey(tester, 'welcome-sign-in');
        h.api.profileFailure = failure;
        await submitLogin(tester);
        expect(
          find.byKey(const ValueKey('account-restoration-page')),
          findsOneWidget,
        );
        expect(find.byType(AuthenticationPage), findsNothing);
        final code = h.controller.notice!.arguments['code']! as String;
        expect(find.text(french.notice_api_message(code)), findsOneWidget);
      }, variant: iosOnly);
    }

    testWidgets('leaves the notices of other origins', (tester) async {
      final h = await loginPage(tester);
      h.api.loginFailure = _wrongPassword;
      await submitLogin(tester);
      expect(await h.controller.requestPasswordReset('b@example.test'), isTrue);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(WelcomePage), findsOneWidget);
      expect(h.controller.notice?.arguments['code'], 'password_reset_sent');
    }, variant: iosOnly);
  });
}
