import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart' show BillingSubscription;
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

Finder key(String name) => find.byKey(ValueKey(name));
final login = key('auth-login-submit');
final close = key('guest-login-close');
final email = key('auth-login-email');
final password = key('auth-login-password');

Future<void> reveal(WidgetTester t, Finder f) async {
  await t.scrollUntilVisible(f, 140, scrollable: find.byType(Scrollable).first);
  await t.pumpAndSettle();
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  expect(f.hitTestable(), findsOneWidget);
}

Future<void> press(WidgetTester t, Finder f) async {
  await reveal(t, f);
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> openLogin(
  WidgetTester t,
  VpnAppController ctrl, {
  required bool guest,
}) async {
  await t.pumpWidget(
    interfaceApp(
      ctrl,
      home: () => guest
          ? Scaffold(body: AccountPage(controller: ctrl))
          : WelcomePage(controller: ctrl),
    ),
  );
  await t.pumpAndSettle();
  await press(
    t,
    key(guest ? 'guest-existing-subscriber-sign-in' : 'welcome-sign-in'),
  );
}

Future<void> fill(WidgetTester t, {String address = 'b@example.test'}) async {
  await reveal(t, email);
  await t.enterText(email, address);
  await t.enterText(password, 'fixture password');
  await t.pumpAndSettle();
  await reveal(t, login);
}

class _Held extends InterfaceApi {
  final answer = Completer<void>();
  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    loginCalls++;
    await answer.future;
    return session('token-b');
  }
}

class _Unknown extends InterfaceApi {
  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) async {
    throw const ApiNetworkException();
  }
}

class _Challenge extends InterfaceApi implements EmailChallengeRepository {
  @override
  Future<AuthSession> login({
    required String email,
    required String password,
    String? turnstileToken,
  }) async {
    loginCalls++;
    throw const ApiException(statusCode: 403, errorCode: 'turnstile_required');
  }

  @override
  Future<void> requestPasswordReset(
    String email, {
    String? turnstileToken,
  }) async {
    resetCalls++;
    throw const ApiException(statusCode: 403, errorCode: 'turnstile_required');
  }
}

// Only extract the error chosen by the local iOS timeout. No live webview.
String deadlineCode() {
  final bridge = File(
    'ios/Runner/Platform/SecurityChallengeBridge.swift',
  ).readAsStringSync();
  final terminal = RegExp(
    r'asyncAfter\(deadline: deadline\)\s*\{[^}]*self\?\.(\w+)\(\)',
  ).firstMatch(bridge)!.group(1)!;
  final method = bridge.split('func $terminal()').last.split('}').first;
  return RegExp(r'BridgeError\("(\w+)"\)').firstMatch(method)!.group(1)!;
}

class _Verification extends InterfaceApi {
  bool confirmed = false;
  int posted = 0;
  final gate = Completer<void>();
  @override
  Future<UserProfile> me(String token) async {
    return UserProfile(
      userId: 'registered-b',
      email: 'b@example.test',
      emailVerified: confirmed,
      hasSessionCapabilities: true,
      canUseVpn: true,
      canManageAccount: true,
    );
  }

  @override
  Future<void> resendVerification(String token) async {
    posted++;
    await gate.future;
    throw const ApiException(
      statusCode: 429,
      errorCode: 'verification_email_cooldown',
      retryAfterSeconds: 33,
    );
  }
}

void main() {
  setUpAll(loadAppFonts);

  for (final guest in [false, true]) {
    for (final scale in [1.0, 3.12]) {
      testWidgets('audit10 auth invalid email guest=$guest scale=$scale', (
        t,
      ) async {
        usePhone(t, phoneSe, textScale: scale);
        final h = guest
            ? await InterfaceHarness.guest()
            : await InterfaceHarness.signedOut();
        addTearDown(h.close);
        await openLogin(t, h.controller, guest: guest);
        await fill(t, address: 'incorrect');
        await t.drag(
          find.byType(Scrollable).hitTestable().first,
          const Offset(0, -55),
        );
        await t.pumpAndSettle();
        expect(login.hitTestable(), findsOneWidget);
        await t.tap(login);
        await t.pumpAndSettle();
        final error = find.text(french.validation_email);
        await t.pump(const Duration(seconds: 2));
        expect(h.api.loginCalls, 0);
        expect(error, findsOneWidget);
        debugPrint(
          'audit10 invalid scale=$scale guest=$guest list=${t.getRect(find.byType(ListView).hitTestable().first)} error=${t.getRect(error)} live=${announced(t)}',
        );
        expect(error.hitTestable(), findsOneWidget);
      }, variant: iosOnly);
    }
  }

  for (final guest in [false, true]) {
    for (final interveningFrame in [false, true]) {
      testWidgets(
        'audit10 auth leave between submission and response guest=$guest frame=$interveningFrame',
        (t) async {
          usePhone(t, phone15);
          final api = _Held();
          final tunnel = InterfaceTunnel();
          final store = SessionStore(tunnel, nativeModel: true);
          if (guest) {
            store.activeUser = 'guest-a';
            store.accountSessions['guest-a'] = session('token-a');
            store.credential = guestCredential;
            store.autoResume = true;
          }
          final ctrl = VpnAppController(
            api: api,
            sessionStore: store,
            preferences: SessionPreferences(),
            tunnel: tunnel,
            billingGateway: InterfaceShop(),
            billingApi: InterfaceBilling()
              ..subscription = const BillingSubscription(
                status: 'active',
                hasAccess: true,
              ),
          );
          addTearDown(() async {
            ctrl.dispose();
            await tunnel.close();
          });
          await ctrl.initialize();

          await openLogin(t, ctrl, guest: guest);
          final start = key(
            guest ? 'guest-existing-subscriber-sign-in' : 'welcome-sign-in',
          );

          await fill(t);
          final dismiss = guest ? close : find.byType(BackButton);
          expect(dismiss.hitTestable(), findsOneWidget);
          final dismissAt = t.getCenter(dismiss);
          await t.tap(login);
          expect(ctrl.isAuthenticating, isTrue);
          expect(api.loginCalls, 1);
          if (interveningFrame) await t.pump();
          await t.tapAt(dismissAt);
          await t.pump();
          await t.pump(const Duration(milliseconds: 600));
          final left = login.evaluate().isEmpty;
          debugPrint(
            'audit10 login guest=$guest frame=$interveningFrame left=$left pending=${ctrl.isAuthenticating} start=${start.evaluate().length} id=${ctrl.profile?.userId}',
          );
          api.answer.complete();
          await t.pumpAndSettle();
          debugPrint(
            'audit10 login profile after response ${ctrl.profile?.userId} home=${find.byType(HomeShell).evaluate().length}',
          );
          final switched = ctrl.profile?.userId == 'registered-b';
          expect(
            switched && left,
            isFalse,
            reason:
                'Closing while login is in flight must block either dismissal or account change',
          );
        },
        variant: iosOnly,
      );
    }
  }
  for (final covered in [true, false]) {
    testWidgets(
      'audit10 auth guest claim recovered while login covered=$covered',
      (t) async {
        usePhone(t, phone15);
        final api = _Unknown();
        final tunnel = InterfaceTunnel();
        final store = SessionStore(tunnel, nativeModel: true)
          ..activeUser = 'guest-a'
          ..accountSessions['guest-a'] = session('token-a')
          ..credential = guestCredential
          ..autoResume = true;
        final ctrl = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: SessionPreferences(),
          tunnel: tunnel,
          billingGateway: InterfaceShop(),
          billingApi: InterfaceBilling()
            ..subscription = const BillingSubscription(
              status: 'active',
              hasAccess: true,
            ),
        );
        addTearDown(() async {
          ctrl.dispose();
          await tunnel.close();
        });
        await ctrl.initialize();
        api.profileFailure = const ApiNetworkException();
        expect(
          await ctrl.claimGuestAccount(
            email: 'a@example.test',
            password: 'fixture password',
          ),
          isFalse,
        );
        expect(ctrl.profile?.isGuest, isTrue);
        ctrl.leaveGuestClaim();
        await openLogin(t, ctrl, guest: true);
        if (covered) {
          await press(t, find.text(french.action_forgotPassword));
          expect(find.byType(BottomSheet), findsOneWidget);
        }
        api.profileFailure = null;
        api.guestAccount = const UserProfile(
          userId: 'guest-a',
          email: 'a@example.test',
          emailVerified: true,
          hasSessionCapabilities: true,
          canUseVpn: true,
          canManageAccount: true,
        );
        await ctrl.onAppResumed();
        await t.pumpAndSettle();
        expect(ctrl.profile?.isGuest, isFalse);
        expect(ctrl.profile?.canManageAccount, isTrue);
        if (covered && find.byType(BottomSheet).evaluate().isNotEmpty) {
          await t.tapAt(const Offset(15, 100));
          await t.pumpAndSettle();
        }
        expect(find.byType(BottomSheet), findsNothing);
        final stuck = find.byType(AuthenticationDialog).evaluate().isNotEmpty;
        if (stuck) {
          await fill(t);
          await t.tap(login);
          await t.pumpAndSettle();
        }
        debugPrint(
          'audit10 auth recovered covered=$covered stuck=$stuck loginCalls=${api.loginCalls} notice=${ctrl.notice?.messageKey} current=${ctrl.profile?.userId}',
        );
        expect(find.byType(AuthenticationDialog), findsNothing);
      },
      variant: iosOnly,
    );
  }

  for (final reset in [true, false]) {
    for (final timeout in [true, false]) {
      testWidgets('audit10 auth challenge local deadline=$timeout reset=$reset', (
        t,
      ) async {
        usePhone(t, phone15);
        const channel = MethodChannel('com.fuzevpn/security_challenge');
        final api = _Challenge();
        final tunnel = InterfaceTunnel();
        final ctrl = VpnAppController(
          api: api,
          sessionStore: SessionStore(tunnel, nativeModel: true),
          preferences: SessionPreferences(),
          tunnel: tunnel,
          billingGateway: InterfaceShop(),
          billingApi: InterfaceBilling()
            ..subscription = const BillingSubscription(
              status: 'active',
              hasAccess: true,
            ),
        );
        addTearDown(() async {
          ctrl.dispose();
          await tunnel.close();
        });
        await ctrl.initialize();
        final code = timeout ? deadlineCode() : 'cancelled';
        final actions = <String>[];
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
          request,
        ) async {
          actions.add(request.arguments['action'] as String);
          throw PlatformException(code: code);
        });
        await openLogin(t, ctrl, guest: false);
        if (reset) {
          await press(t, find.text(french.action_forgotPassword));
          final field = find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(TextFormField),
          );
          await t.enterText(field, 'a@example.test');
          await t.pumpAndSettle();
          await t.tap(find.text(french.passwordReset_send));
        } else {
          await fill(t);
          await t.tap(login);
        }
        await t.pumpAndSettle();
        expect(api.resetCalls + api.loginCalls, 1);
        expect(actions, [reset ? 'password_reset' : 'login']);
        expect(ctrl.isAuthenticating, isFalse);
        debugPrint(
          'audit10 auth timeout=$timeout code=$code actions=$actions live=${announced(t)}',
        );
        expect(
          find.text(
            timeout
                ? french.google_challengeExpired
                : french.google_challengeCancelled,
          ),
          findsOneWidget,
        );
      }, variant: iosOnly);
    }
  }

  for (final order in ['never', 'before', 'after']) {
    testWidgets('audit10 auth verification confirmed $order cooldown', (
      t,
    ) async {
      usePhone(t, phone15);
      final api = _Verification();
      final tunnel = InterfaceTunnel();
      final store = SessionStore(tunnel, nativeModel: true)
        ..activeUser = 'registered-b'
        ..accountSessions['registered-b'] = session('token-b');
      final ctrl = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: SessionPreferences(),
        tunnel: tunnel,
        billingGateway: InterfaceShop(),
        billingApi: InterfaceBilling()
          ..subscription = const BillingSubscription(
            status: 'active',
            hasAccess: true,
          ),
      );
      addTearDown(() async {
        ctrl.dispose();
        await tunnel.close();
      });
      await ctrl.initialize();
      expect(ctrl.mayNeedEmailVerification, isTrue);
      await t.pumpWidget(
        interfaceApp(ctrl, home: () => HomeShell(controller: ctrl)),
      );
      await t.pumpAndSettle();
      final resend = find.text(french.verification_resend);
      await scrollToSee(t, resend);
      await t.tap(resend);
      await t.pumpAndSettle();
      expect(api.posted, 1);
      expect(ctrl.isResendingVerification, isTrue);
      Future<void> confirm() async {
        ctrl.onAppPaused(hidden: true);
        api.confirmed = true;
        await ctrl.onAppResumed();
        await t.pumpAndSettle();
        expect(ctrl.profile?.hasVerifiedEmail, isTrue);
        expect(ctrl.mayNeedEmailVerification, isFalse);
      }

      if (order == 'before') await confirm();
      api.gate.complete();
      await t.pumpAndSettle();
      if (order == 'after') await confirm();
      expect(ctrl.isResendingVerification, isFalse);
      debugPrint(
        'audit10 auth confirmed=$order profile=${ctrl.profile?.hasVerifiedEmail} reminder=${ctrl.mayNeedEmailVerification} notice=${ctrl.notice?.arguments} live=${announced(t)}',
      );
      expect(
        ctrl.notice?.arguments['code'],
        order == 'never' ? 'verification_email_cooldown' : null,
      );
    }, variant: iosOnly);
  }

  for (final taps in [1, 2]) {
    testWidgets('audit10 auth reset opens once taps=$taps', (t) async {
      usePhone(t, phone15);
      final h = await InterfaceHarness.signedOut();
      addTearDown(h.close);
      await openLogin(t, h.controller, guest: false);
      final forgot = find.text(french.action_forgotPassword);
      await reveal(t, forgot);
      final pos = t.getCenter(forgot);
      for (var i = 0; i < taps; i++) {
        await t.tapAt(pos);
      }
      await t.pumpAndSettle();
      final modal = find.byType(BottomSheet);
      final field = find.descendant(
        of: modal,
        matching: find.byType(TextFormField),
      );
      debugPrint('audit10 reset taps=$taps sheets=${modal.evaluate().length}');
      await t.enterText(field.last, 'a@example.test');
      await t.pumpAndSettle();
      await t.tap(find.text(french.passwordReset_send).last);
      await t.pumpAndSettle();
      expect(h.api.resetCalls, 1);
      expect(h.controller.notice?.arguments['code'], 'password_reset_sent');
      debugPrint(
        'audit10 reset taps=$taps remaining=${modal.evaluate().length} feedback=${announced(t)}',
      );
      expect(modal, findsNothing);
    }, variant: iosOnly);
  }
}
