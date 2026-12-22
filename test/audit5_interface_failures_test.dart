// A failure is shown where the person looks: a refused connection, a device
// that stays, an account that is not deleted. On the screen sizes in use.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'support/interface_harness.dart';

final _connect = find.widgetWithText(FilledButton, french.connection_connect);
final _notice = find.byKey(const ValueKey('connection-error-notice'));

const _networkCut = ApiNetworkException();
const _notDeployed = ApiException(statusCode: 404, errorCode: 'not_found');
const _conflict = ApiException(statusCode: 409, errorCode: 'conflict');
const _full = ApiException(statusCode: 409, errorCode: 'server_full');

void main() {
  setUpAll(loadAppFonts);

  Future<InterfaceHarness> home(
    WidgetTester tester,
    Phone phone, {
    bool canUseVpn = true,
  }) async {
    usePhone(tester, phone);
    final h = await InterfaceHarness.account(canUseVpn: canUseVpn);
    addTearDown(h.close);
    await h.showHome(tester);
    await scrollToSee(tester, _connect);
    return h;
  }

  for (final phone in phones) {
    for (final (name, failure) in <(String, Object?)>[
      ('no subscription', null),
      ('server full', _full),
      ('no network', _networkCut),
    ]) {
      testWidgets('$phone: a refused connection shows why ($name)', (
        tester,
      ) async {
        final h = await home(tester, phone, canUseVpn: failure != null);
        h.api.onRegister = (_, _) async => throw failure!;
        await tester.tap(_connect);
        await tester.pumpAndSettle();
        expect(h.controller.notice, isNotNull);
        expect(h.controller.isTunnelActive, isFalse);
        expect(fullySeen(tester, _notice), isTrue);
        // The button stays, or comes back with a short scroll. The same
        // refusal shows again, from the top of the page.
        await tester.drag(find.byType(ListView).first, const Offset(0, 600));
        await tester.pumpAndSettle();
        await scrollToSee(tester, _connect, up: true);
        await tester.tap(_connect);
        await tester.pumpAndSettle();
        expect(fullySeen(tester, _notice), isTrue);
      }, variant: iosOnly);
    }
  }

  testWidgets('a refusal seen lower on the page comes back on screen', (
    tester,
  ) async {
    final h = await home(tester, phoneSe);
    await scrollToSee(tester, find.text(french.connection_advancedOptions));
    await tester.tap(find.text(french.connection_advancedOptions));
    await tester.pumpAndSettle();
    await scrollToSee(tester, find.text(french.trust_note));
    expect(_connect.hitTestable(), findsNothing);
    h.api.locationsFailure = _networkCut;
    await h.controller.refreshLocations();
    await tester.pumpAndSettle();
    expect(fullySeen(tester, _notice), isTrue);
  }, variant: iosOnly);

  for (final phone in phones) {
    testWidgets('$phone: without a subscription, the refusal leads to the '
        'offer', (tester) async {
      // With the subscription card of the account page, under the offer.
      final h = await home(tester, phone, canUseVpn: false);
      await tester.tap(_connect);
      await tester.pumpAndSettle();
      final subscribe = find.byKey(
        const ValueKey('connection-error-subscribe'),
      );
      expect(fullySeen(tester, subscribe), isTrue);
      await tester.tap(subscribe);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('subscription-paywall-page')),
        findsOneWidget,
      );

      // Left without buying: the refusal still holds.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'guest.premiumRequired');

      // Back with the right the purchase gave: it no longer does.
      await scrollToSee(tester, subscribe);
      await tester.tap(subscribe);
      await tester.pumpAndSettle();
      h.api.canUseVpn = true;
      h.billing.subscription = const BillingSubscription(
        status: 'active',
        hasAccess: true,
      );
      await h.controller.billing.refreshSubscription();
      await tester.pumpAndSettle();
      expect(h.controller.profile?.canUseVpn, isTrue);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(h.controller.notice, isNull);
      expect(subscribe, findsNothing);
    }, variant: iosOnly);
  }

  testWidgets('the account page leads to the offer too', (tester) async {
    usePhone(tester, phoneSe);
    final h = await InterfaceHarness.account(canUseVpn: false);
    addTearDown(h.close);
    await h.showHome(tester);
    await tester.tap(find.text(french.nav_account));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('subscription-open'));
    await scrollToSee(tester, open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('subscription-plan-monthly')),
      findsOneWidget,
    );
  }, variant: iosOnly);

  testWidgets('a right read later takes the refusal away', (tester) async {
    final h = await home(tester, phone15, canUseVpn: false);
    await tester.tap(_connect);
    await tester.pumpAndSettle();
    expect(h.controller.notice?.messageKey, 'guest.premiumRequired');
    // Back from another app, first without the right, then with it.
    for (final granted in [false, true]) {
      h.api.canUseVpn = granted;
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await tester.pumpAndSettle();
      expect(h.controller.profile?.canUseVpn, granted);
      expect(
        find.text(french.guest_premiumRequired),
        granted ? findsNothing : findsOneWidget,
      );
    }
  }, variant: iosOnly);

  testWidgets('a right read later leaves another refusal', (tester) async {
    final h = await home(tester, phone15, canUseVpn: false);
    h.api.locationsFailure = _full;
    await h.controller.refreshLocations();
    final refusal = h.controller.notice;
    expect(refusal, isNotNull);
    h.api.canUseVpn = true;
    await h.controller.refreshGuestAccount();
    expect(h.controller.profile?.canUseVpn, isTrue);
    expect(h.controller.notice, same(refusal));
  }, variant: iosOnly);

  testWidgets('another refusal does not offer a subscription', (tester) async {
    final h = await home(tester, phoneSe);
    h.api.onRegister = (_, _) async => throw _full;
    await tester.tap(_connect);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('connection-error-subscribe')),
      findsNothing,
    );
    expect(
      fullySeen(
        tester,
        find.byKey(const ValueKey('connection-error-choose-location')),
      ),
      isTrue,
    );
  }, variant: iosOnly);

  for (final phone in phones) {
    testWidgets('$phone: a device that stays says so where it was removed', (
      tester,
    ) async {
      usePhone(tester, phone);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = (_) async => const DeviceList(
        limit: 5,
        devices: <VpnDevice>[
          VpnDevice(
            deviceId: 'device-b',
            name: 'Tablette',
            location: null,
            createdAt: null,
            profiles: [],
          ),
        ],
      );
      await h.controller.refreshDevices();
      await h.showHome(tester);
      await tester.tap(find.text(french.nav_account));
      await tester.pumpAndSettle();
      final manage = find.text(french.devices_manage);
      await scrollToSee(tester, manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      final remove = find.descendant(
        of: find.byType(DeviceRow),
        matching: find.byType(TextButton),
      );
      await scrollToSee(tester, remove);

      h.api.onRevoke = (_, _) async => throw _networkCut;
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, french.action_remove));
      await tester.pumpAndSettle();
      expect(h.api.revokedDevices, hasLength(1));
      final failure = find.byKey(const ValueKey('remove-device-failure'));
      expect(failure, findsOneWidget);
      final message = find.descendant(
        of: failure,
        matching: find.text(french.notice_api_message('network_unavailable')),
      );
      expect(fullySeen(tester, message), isTrue);

      // Again without a network, then with one.
      await tester.tap(find.widgetWithText(FilledButton, french.action_retry));
      await tester.pumpAndSettle();
      expect(h.api.revokedDevices, hasLength(2));
      expect(failure, findsOneWidget);
      h.api.onRevoke = null;
      await tester.tap(find.widgetWithText(FilledButton, french.action_retry));
      await tester.pumpAndSettle();
      expect(h.api.revokedDevices, hasLength(3));
      expect(failure, findsNothing);
      expect(h.controller.notice?.arguments['code'], 'device_revoked');
    }, variant: iosOnly);
  }

  testWidgets('a confirmed removal is sent even if the list was read again '
      'meanwhile', (tester) async {
    usePhone(tester, phoneSe);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    Future<DeviceList> devices(String token) async => const DeviceList(
      limit: 5,
      devices: <VpnDevice>[
        VpnDevice(
          deviceId: 'device-b',
          name: 'Tablette',
          location: null,
          createdAt: null,
          profiles: [],
        ),
      ],
    );
    h.api.onDevices = devices;
    await h.controller.refreshDevices();
    await h.showHome(tester);
    await tester.tap(find.text(french.nav_account));
    await tester.pumpAndSettle();
    final manage = find.text(french.devices_manage);
    await scrollToSee(tester, manage);
    await tester.tap(manage);
    await tester.pumpAndSettle();
    final remove = find.descendant(
      of: find.byType(DeviceRow),
      matching: find.byType(TextButton),
    );
    await scrollToSee(tester, remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();

    // The list hides its rows while it is read.
    final answer = Completer<void>();
    h.api.onDevices = (token) async {
      await answer.future;
      return devices(token);
    };
    final reading = h.controller.refreshDevices();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(DeviceRow), findsNothing);
    answer.complete();
    await reading;
    await tester.pumpAndSettle();

    h.api.onRevoke = (_, _) async => throw _networkCut;
    await tester.tap(find.widgetWithText(FilledButton, french.action_remove));
    await tester.pumpAndSettle();
    expect(h.api.revokedDevices, hasLength(1));
    // Its failure still shows, and can be tried again.
    h.api.onRevoke = null;
    await tester.tap(find.widgetWithText(FilledButton, french.action_retry));
    await tester.pumpAndSettle();
    expect(h.api.revokedDevices, hasLength(2));
    expect(h.controller.notice?.arguments['code'], 'device_revoked');
  }, variant: iosOnly);

  for (final phone in phones) {
    for (final (name, failure) in <(String, Object)>[
      ('no network', _networkCut),
      ('404', _notDeployed),
      ('409', _conflict),
    ]) {
      testWidgets('$phone: an account that is not deleted says so ($name)', (
        tester,
      ) async {
        usePhone(tester, phone);
        final h = await InterfaceHarness.account();
        addTearDown(h.close);
        await h.showHome(tester);
        await tester.tap(find.text(french.nav_account));
        await tester.pumpAndSettle();
        final delete = find.byKey(const ValueKey('delete-account'));
        await scrollToSee(tester, delete);

        h.api.deletionFailure = failure;
        await tester.tap(delete);
        await tester.pumpAndSettle();
        final confirm = find.byKey(const ValueKey('delete-account-continue'));
        await tester.ensureVisible(confirm);
        await tester.pumpAndSettle();
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(h.api.deletions, 1);
        expect(h.controller.isSignedIn, isTrue);
        final dialog = find.byKey(const ValueKey('delete-account-failure'));
        final message = find.descendant(
          of: dialog,
          matching: find.text(french.account_deletionFailed),
        );
        expect(fullySeen(tester, message), isTrue);

        await tester.tap(
          find.widgetWithText(FilledButton, french.action_retry),
        );
        await tester.pumpAndSettle();
        expect(h.api.deletions, 2);
        expect(fullySeen(tester, message), isTrue);
        await tester.tap(find.widgetWithText(TextButton, french.action_close));
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(h.api.deletions, 2);
        expect(h.controller.isSignedIn, isTrue);
      }, variant: iosOnly);
    }
  }

  testWidgets('a deletion accepted on the second try leaves no dialog', (
    tester,
  ) async {
    usePhone(tester, phoneSe);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await tester.pumpWidget(
      interfaceApp(
        h.controller,
        home: () => h.controller.isSignedIn
            ? HomeShell(controller: h.controller)
            : WelcomePage(controller: h.controller),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(french.nav_account));
    await tester.pumpAndSettle();
    final delete = find.byKey(const ValueKey('delete-account'));
    await scrollToSee(tester, delete);
    h.api.deletionFailure = _conflict;
    await tester.tap(delete);
    await tester.pumpAndSettle();
    final confirm = find.byKey(const ValueKey('delete-account-continue'));
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    h.api.deletionFailure = null;
    await tester.tap(find.widgetWithText(FilledButton, french.action_retry));
    await tester.pumpAndSettle();
    expect(h.api.deletions, 2);
    expect(h.controller.isSignedIn, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
    expect(h.controller.notice?.messageKey, 'account.deletionAccepted');
  }, variant: iosOnly);
}
