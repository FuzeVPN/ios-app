import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/password_policy.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'package:fuzevpn_ios/features/auth/guest_claim_page.dart';
import 'package:fuzevpn_ios/features/auth/welcome_page.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

import '../support/welcome_ui_fixture.dart';

void main() {
  testWidgets('Fire TV directs subscribers to sign in without a Play action', (
    tester,
  ) async {
    final controller = WelcomeUiController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      welcomeUiTestApp(
        controller,
        DeviceProfileScope(
          profile: const DeviceProfile(television: true, amazon: true),
          child: WelcomePage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final copy = AppLocalizations.of(tester.element(find.byType(WelcomePage)));
    expect(find.text(copy.billing_otherStore), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-start')), findsNothing);
    expect(find.byKey(const ValueKey('welcome-restore')), findsNothing);
    final signIn = find.byKey(const ValueKey('welcome-sign-in'));
    await _reveal(tester, signIn);
    expect(tester.widget<OutlinedButton>(signIn).onPressed, isNotNull);
    expect(tester.widget<OutlinedButton>(signIn).autofocus, isTrue);
  });

  for (final language in AppLanguages.all) {
    testWidgets(
      'welcome ${language.tag} keeps every entry action reachable at 320dp and 200% text',
      (tester) async {
        _screen(tester, const Size(320, 640), scale: 2);
        final controller = WelcomeUiController()..locale = language.locale;
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          welcomeUiTestApp(controller, WelcomePage(controller: controller)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TextFormField), findsNothing);
        for (final key in [
          'welcome-start',
          'welcome-sign-in',
          'welcome-restore',
          'onboarding-terms',
          'onboarding-privacy',
        ]) {
          final action = find.byKey(ValueKey(key));
          await _reveal(tester, action);
          await tester.pumpAndSettle();
          expect(action.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in [
    const Size(411, 915),
    const Size(800, 1280),
    const Size(1920, 1080),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'welcome ${size.width}dp ${dark ? "dark" : "light"} stays within the viewport',
        (tester) async {
          _screen(tester, size);
          final controller = WelcomeUiController();
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            welcomeUiTestApp(
              controller,
              WelcomePage(controller: controller),
              dark: dark,
            ),
          );
          await tester.pumpAndSettle();
          final start = find.byKey(const ValueKey('welcome-start'));
          await _reveal(tester, start);
          await tester.pumpAndSettle();
          expect(start.hitTestable(), findsOneWidget);
          expect(tester.getSize(start).width, lessThanOrEqualTo(520));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('welcome sign in opens only the identification form', (
    tester,
  ) async {
    final controller = WelcomeUiController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      welcomeUiTestApp(controller, WelcomePage(controller: controller)),
    );
    await _reveal(tester, find.byKey(const ValueKey('welcome-sign-in')));
    await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
    await tester.pumpAndSettle();
    expect(find.byType(AuthenticationPage), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.text('Créer un compte'), findsNothing);
    expect(controller.restores, 0);
    expect(controller.purchaseRequests, isEmpty);
  });

  testWidgets(
    'already purchased invokes restoration directly without a registration form',
    (tester) async {
      final controller = WelcomeUiController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, WelcomePage(controller: controller)),
      );
      final restore = find.byKey(const ValueKey('welcome-restore'));
      await _reveal(tester, restore);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(controller.restores, 1);
      expect(find.text('Démarrer'), findsOneWidget);
      expect(find.text('Voir les formules'), findsNothing);
      expect(find.text('Réessayer'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(controller.purchaseRequests, isEmpty);
    },
  );

  testWidgets(
    'welcome can display an API notice without requiring intrinsic layout of its banner',
    (tester) async {
      _screen(tester, const Size(320, 640), scale: 2);
      final controller = WelcomeUiController()
        ..notice = const AppNotice(
          titleKey: 'accountRestoration.title',
          messageKey: 'accountRestoration.message',
        );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, WelcomePage(controller: controller)),
      );
      await tester.pumpAndSettle();
      await _reveal(tester, find.byKey(const ValueKey('welcome-start')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'paywall shows exact SDK prices with no selected plan and requires an explicit choice',
    (tester) async {
      final controller = WelcomeUiController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, WelcomePage(controller: controller)),
      );
      await _reveal(tester, find.byKey(const ValueKey('welcome-start')));
      await tester.tap(find.byKey(const ValueKey('welcome-start')));
      await tester.pumpAndSettle();
      expect(find.byType(SubscriptionPaywallPage), findsOneWidget);
      expect(find.text('4,79 €'), findsOneWidget);
      expect(find.text('37,99 €'), findsOneWidget);
      final proceed = find.byKey(const ValueKey('subscription-continue'));
      await _reveal(tester, proceed);
      expect(tester.widget<FilledButton>(proceed).onPressed, isNull);
      expect(controller.purchaseRequests, isEmpty);
      await _reveal(
        tester,
        find.byKey(const ValueKey('subscription-plan-yearly')),
      );
      await tester.tap(find.byKey(const ValueKey('subscription-plan-yearly')));
      await tester.pumpAndSettle();
      await _reveal(tester, proceed);
      expect(tester.widget<FilledButton>(proceed).onPressed, isNotNull);
      expect(controller.purchaseRequests, isEmpty);
    },
  );

  testWidgets(
    'paid entitlement waits for fresh VPN permission before optional account activation',
    (tester) async {
      final controller = WelcomeUiController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, WelcomePage(controller: controller)),
      );
      await _reveal(tester, find.byKey(const ValueKey('welcome-start')));
      await tester.tap(find.byKey(const ValueKey('welcome-start')));
      await tester.pumpAndSettle();
      await _reveal(
        tester,
        find.byKey(const ValueKey('subscription-plan-monthly')),
      );
      await tester.tap(find.byKey(const ValueKey('subscription-plan-monthly')));
      await tester.pumpAndSettle();
      final proceed = find.byKey(const ValueKey('subscription-continue'));
      await _reveal(tester, proceed);
      await tester.tap(proceed);
      await tester.pumpAndSettle();
      expect(controller.purchaseRequests.single.basePlanId, 'monthly');
      expect(find.byKey(const ValueKey('guest-activation')), findsNothing);
      expect(
        find.byKey(const ValueKey('subscription-access-refresh')),
        findsOneWidget,
      );
      controller.confirmVpnAccess();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('guest-activation')), findsOneWidget);
      expect(controller.claims, 0);
      final use = find.byKey(const ValueKey('guest-activation-use-vpn'));
      await _reveal(tester, use);
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(find.byType(SubscriptionPaywallPage), findsNothing);
      expect(controller.claims, 0);
    },
  );

  testWidgets(
    'successful paywall restoration returns to the application without an account invitation',
    (tester) async {
      final controller = WelcomeUiController()..restoreSucceeds = true;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, WelcomePage(controller: controller)),
      );
      final start = find.byKey(const ValueKey('welcome-start'));
      await _reveal(tester, start);
      await tester.tap(start);
      await tester.pumpAndSettle();
      final restore = find.byKey(
        const ValueKey('subscription-selection-restore'),
      );
      await _reveal(tester, restore);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(controller.restores, 1);
      expect(controller.profile?.canUseVpn, isTrue);
      expect(find.byType(SubscriptionPaywallPage), findsNothing);
      expect(find.byKey(const ValueKey('guest-activation')), findsNothing);
      expect(find.byType(GuestClaimPage), findsNothing);
      expect(controller.claims, 0);
    },
  );

  testWidgets(
    'an already owned purchase restored during Continue does not show the new-purchase account invitation',
    (tester) async {
      final controller = WelcomeUiController()
        ..purchaseResultKey = 'billing.restored';
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, WelcomePage(controller: controller)),
      );
      final start = find.byKey(const ValueKey('welcome-start'));
      await _reveal(tester, start);
      await tester.tap(start);
      await tester.pumpAndSettle();
      final monthly = find.byKey(const ValueKey('subscription-plan-monthly'));
      await _reveal(tester, monthly);
      await tester.tap(monthly);
      await tester.pumpAndSettle();
      final proceed = find.byKey(const ValueKey('subscription-continue'));
      await _reveal(tester, proceed);
      await tester.tap(proceed);
      await tester.pumpAndSettle();
      controller.confirmVpnAccess();
      await tester.pumpAndSettle();
      expect(controller.purchaseRequests, hasLength(1));
      expect(controller.profile?.canUseVpn, isTrue);
      expect(find.byKey(const ValueKey('guest-activation')), findsNothing);
      expect(find.byType(GuestClaimPage), findsNothing);
      expect(controller.claims, 0);
      final useVpn = find.byKey(const ValueKey('subscription-use-vpn'));
      await _reveal(tester, useVpn);
      await tester.tap(useVpn);
      await tester.pumpAndSettle();
      expect(find.byType(SubscriptionPaywallPage), findsNothing);
    },
  );

  testWidgets(
    'claim uses only email and password and remains skippable at 200% text',
    (tester) async {
      _screen(tester, const Size(320, 640), scale: 2);
      final controller = WelcomeUiController()
        ..profile = guestUiProfile(canUseVpn: true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, WelcomePage(controller: controller)),
      );
      unawaited(
        Navigator.of(tester.element(find.byType(WelcomePage))).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => GuestClaimPage(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _reveal(tester, find.byKey(const ValueKey('guest-claim-email')));
      expect(find.byType(TextFormField), findsNWidgets(2));
      final skip = find.byKey(const ValueKey('guest-claim-skip'));
      await _reveal(tester, skip);
      await tester.pumpAndSettle();
      expect(skip.hitTestable(), findsOneWidget);
      await tester.tap(skip);
      await tester.pumpAndSettle();
      expect(find.byType(GuestClaimPage), findsNothing);
      expect(controller.profile?.userId, 'guest-fixture');
      expect(controller.claims, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'claim validates malformed email and short password without submitting',
    (tester) async {
      final controller = WelcomeUiController()
        ..profile = guestUiProfile(canUseVpn: true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, GuestClaimPage(controller: controller)),
      );
      await tester.enterText(
        find.byKey(const ValueKey('guest-claim-email')),
        'invalid',
      );
      await tester.enterText(
        find.byKey(const ValueKey('guest-claim-password')),
        'short',
      );
      final submit = find.byKey(const ValueKey('guest-claim-submit'));
      await _reveal(tester, submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(controller.claims, 0);
      final localizations = AppLocalizations.of(
        tester.element(find.byType(GuestClaimPage)),
      );
      await _reveal(tester, find.byKey(const ValueKey('guest-claim-email')));
      expect(find.text(localizations.validation_email), findsOneWidget);
      expect(find.text(localizations.validation_password), findsOneWidget);
    },
  );

  for (final (description, value, issue)
      in <(String, String, PasswordLengthIssue?)>[
        ('ASCII 7 bytes', 'a' * 7, PasswordLengthIssue.tooShort),
        ('ASCII 8 bytes', 'a' * 8, null),
        ('ASCII 72 bytes', 'a' * 72, null),
        ('ASCII 73 bytes', 'a' * 73, PasswordLengthIssue.tooLong),
        ('accented 8 bytes', 'é' * 4, null),
        ('accented 74 bytes', 'é' * 37, PasswordLengthIssue.tooLong),
        ('combining 72 bytes', 'e\u0301' * 24, null),
        ('emoji 76 bytes', '🚀' * 19, PasswordLengthIssue.tooLong),
        ('outer spaces', ' é e\u0301 🚀 ', null),
      ]) {
    testWidgets('guest claim checks a password of $description, then sends it '
        'unchanged', (tester) async {
      final controller = WelcomeUiController()
        ..profile = guestUiProfile(canUseVpn: true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, GuestClaimPage(controller: controller)),
      );
      final copy = AppLocalizations.of(
        tester.element(find.byType(GuestClaimPage)),
      );
      await tester.enterText(
        find.byKey(const ValueKey('guest-claim-email')),
        'fixture@example.invalid',
      );
      await tester.enterText(
        find.byKey(const ValueKey('guest-claim-password')),
        value,
      );
      final submit = find.byKey(const ValueKey('guest-claim-submit'));
      await _reveal(tester, submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(controller.claimedPassword, issue == null ? value : isNull);
      for (final (message, shown) in [
        (copy.validation_password, issue == PasswordLengthIssue.tooShort),
        (copy.validation_passwordTooLong, issue == PasswordLengthIssue.tooLong),
      ]) {
        expect(find.text(message), shown ? findsOneWidget : findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('guest claim keeps both fields when correcting a long email', (
    tester,
  ) async {
    _screen(tester, const Size(320, 640), scale: 2);
    final controller = WelcomeUiController()
      ..profile = guestUiProfile(canUseVpn: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      welcomeUiTestApp(controller, GuestClaimPage(controller: controller)),
    );
    final copy = AppLocalizations.of(
      tester.element(find.byType(GuestClaimPage)),
    );
    final email = find.byKey(const ValueKey('guest-claim-email'));
    final password = find.byKey(const ValueKey('guest-claim-password'));
    final submit = find.byKey(const ValueKey('guest-claim-submit'));
    final longAddress = '${'é' * 126}@a.test';
    await _reveal(tester, email);
    await tester.enterText(email, 'first');
    await tester.pumpAndSettle();
    expect(find.text(copy.validation_email), findsNothing);
    await tester.enterText(email, longAddress);
    await tester.pumpAndSettle();
    expect(find.text(copy.validation_email), findsOneWidget);
    await _reveal(tester, password);
    await tester.enterText(password, 'fixture-password');
    await _reveal(tester, submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(controller.claims, 0);
    expect(find.text(copy.validation_email).hitTestable(), findsOneWidget);
    expect(tester.widget<TextFormField>(email).controller?.text, longAddress);
    expect(
      tester.widget<TextFormField>(password).controller?.text,
      'fixture-password',
    );
    await _reveal(tester, email);
    await tester.enterText(email, 'new@example.test');
    await tester.pumpAndSettle();
    expect(find.text(copy.validation_email), findsNothing);
    expect(controller.claims, 0);
    await _reveal(tester, submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(controller.claims, 1);
  });

  testWidgets('the claim password, hidden or shown, is never corrected nor '
      'learned', (tester) async {
    final controller = WelcomeUiController()
      ..profile = guestUiProfile(canUseVpn: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      welcomeUiTestApp(controller, GuestClaimPage(controller: controller)),
    );
    final password = find.byKey(const ValueKey('guest-claim-password'));
    EditableText text() => tester.widget<EditableText>(
      find.descendant(of: password, matching: find.byType(EditableText)),
    );
    for (final bool shown in <bool>[false, true]) {
      if (shown) {
        final toggle = find.descendant(
          of: password,
          matching: find.byType(IconButton),
        );
        await _reveal(tester, toggle);
        await tester.tap(toggle);
        await tester.pump();
        expect(text().keyboardType, TextInputType.visiblePassword);
      }
      expect(text().obscureText, !shown);
      expect(text().autocorrect, isFalse);
      expect(text().enableSuggestions, isFalse);
      expect(text().enableIMEPersonalizedLearning, isFalse);
    }
  });

  testWidgets(
    'an existing email preserves the guest and lets the user edit the address or sign in separately',
    (tester) async {
      final controller = WelcomeUiController()
        ..profile = guestUiProfile(canUseVpn: true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(controller, GuestClaimPage(controller: controller)),
      );
      final email = find.byKey(const ValueKey('guest-claim-email'));
      final password = find.byKey(const ValueKey('guest-claim-password'));
      await _reveal(tester, email);
      await tester.enterText(email, 'fixture@example.invalid');
      await _reveal(tester, password);
      await tester.enterText(password, 'fixture-password');
      final submit = find.byKey(const ValueKey('guest-claim-submit'));
      await _reveal(tester, submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(controller.claims, 1);
      expect(controller.profile?.isGuest, isTrue);
      expect(controller.profile?.userId, 'guest-fixture');
      await _reveal(tester, email);
      expect(
        tester.widget<TextFormField>(email).controller?.text,
        'fixture@example.invalid',
      );
      await tester.enterText(email, 'another@example.invalid');
      final signIn = find.byKey(const ValueKey('guest-claim-sign-in'));
      await _reveal(tester, signIn);
      await tester.tap(signIn);
      await tester.pumpAndSettle();
      expect(find.byType(AuthenticationPage), findsOneWidget);
      expect(controller.profile?.isGuest, isTrue);
      expect(controller.profile?.userId, 'guest-fixture');
      expect(tester.takeException(), isNull);
    },
  );

  // Audit of 9/12/2026, B9: Android's password manager may offer to save, or
  // to replace a saved password with, whatever a form held when it went
  // away. A claim offers its credentials once the account holds them, while
  // its form is still shown; a refusal that removes the form
  // (guest.loginRequired), or leaving the page, only drops them.
  testWidgets('a claimed account offers its credentials before its form goes '
      'away, even once a refresh shows the account', (tester) async {
    final controller = _ClaimAnswerController([
      _ClaimAnswer.claimed,
    ], refreshFirst: true)..profile = guestUiProfile(canUseVpn: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      welcomeUiTestApp(controller, GuestClaimPage(controller: controller)),
    );
    await _fillClaim(tester);
    final submit = find.byKey(const ValueKey('guest-claim-submit'));
    await _reveal(tester, submit);
    tester.testTextInput.log.clear();
    await tester.tap(submit);
    await tester.pump();
    // A refresh already shows the claimed account: the form stays until the
    // claim itself has its answer.
    expect(controller.profile?.isGuest, isFalse);
    expect(find.byKey(const ValueKey('guest-claim-email')), findsOneWidget);
    expect(_autofillEnds(tester), isEmpty);
    controller.release.complete();
    await tester.pumpAndSettle();
    expect(controller.claims, 1);
    expect(find.byKey(const ValueKey('guest-claim-email')), findsNothing);
    expect(_autofillEnds(tester), <Object?>[true, false]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a claim refused for an existing account never offers its '
      'credentials', (tester) async {
    final controller = _ClaimAnswerController([_ClaimAnswer.loginRequired])
      ..profile = guestUiProfile(canUseVpn: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      welcomeUiTestApp(controller, GuestClaimPage(controller: controller)),
    );
    await _fillClaim(tester);
    final submit = find.byKey(const ValueKey('guest-claim-submit'));
    await _reveal(tester, submit);
    tester.testTextInput.log.clear();
    await tester.tap(submit);
    await tester.pump();
    controller.release.complete();
    await tester.pumpAndSettle();
    expect(controller.guestMessageKey, 'guest.loginRequired');
    expect(find.byKey(const ValueKey('guest-claim-email')), findsNothing);
    expect(_autofillEnds(tester), <Object?>[false]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a claim retried after an existing email offers the accepted '
      'credentials', (tester) async {
    final controller = _ClaimAnswerController([
      _ClaimAnswer.emailExists,
      _ClaimAnswer.claimed,
    ])..profile = guestUiProfile(canUseVpn: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      welcomeUiTestApp(controller, GuestClaimPage(controller: controller)),
    );
    await _fillClaim(tester);
    final submit = find.byKey(const ValueKey('guest-claim-submit'));
    await _reveal(tester, submit);
    tester.testTextInput.log.clear();
    await tester.tap(submit);
    await tester.pump();
    controller.release.complete();
    await tester.pumpAndSettle();
    // The refusal shown above the form keeps its context: nothing is
    // offered, nothing dropped, while the user corrects the address.
    expect(controller.guestMessageKey, 'guest.emailExists');
    expect(_autofillEnds(tester), isEmpty);
    final email = find.byKey(const ValueKey('guest-claim-email'));
    await _reveal(tester, email);
    await tester.enterText(email, 'another@example.invalid');
    await _reveal(tester, submit);
    await tester.tap(submit);
    await tester.pump();
    controller.release.complete();
    await tester.pumpAndSettle();
    expect(controller.claims, 2);
    expect(controller.profile?.email, 'another@example.invalid');
    expect(_autofillEnds(tester), <Object?>[true, false]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving the claim after an existing email never offers its '
      'fields', (tester) async {
    final controller = WelcomeUiController()
      ..profile = guestUiProfile(canUseVpn: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(welcomeUiTestApp(controller, const Scaffold()));
    unawaited(
      Navigator.of(tester.element(find.byType(Scaffold))).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => GuestClaimPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _fillClaim(tester);
    final submit = find.byKey(const ValueKey('guest-claim-submit'));
    await _reveal(tester, submit);
    tester.testTextInput.log.clear();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(controller.claims, 1);
    expect(controller.guestMessageKey, 'guest.emailExists');
    expect(_autofillEnds(tester), isEmpty);
    final skip = find.byKey(const ValueKey('guest-claim-skip'));
    await _reveal(tester, skip);
    await tester.tap(skip);
    await tester.pumpAndSettle();
    expect(find.byType(GuestClaimPage), findsNothing);
    expect(_autofillEnds(tester), <Object?>[false]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Back waits for a running claim: the created account still '
      'offers its credentials', (tester) async {
    final controller = _ClaimAnswerController([_ClaimAnswer.claimed])
      ..profile = guestUiProfile(canUseVpn: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(welcomeUiTestApp(controller, const Scaffold()));
    unawaited(
      Navigator.of(tester.element(find.byType(Scaffold))).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => GuestClaimPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _fillClaim(tester);
    final submit = find.byKey(const ValueKey('guest-claim-submit'));
    await _reveal(tester, submit);
    final skip = tester.widget<TextButton>(
      find.byKey(const ValueKey('guest-claim-skip')),
    );
    tester.testTextInput.log.clear();
    await tester.tap(submit);
    // Both actions still have their idle callbacks until the first frame.
    skip.onPressed!();
    await tester.binding.handlePopRoute();
    expect(ModalRoute.of(tester.element(submit))!.isCurrent, isTrue);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(GuestClaimPage), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    expect(_autofillEnds(tester), isEmpty);
    controller.release.complete();
    await tester.pumpAndSettle();
    expect(find.byType(GuestClaimPage), findsNothing);
    expect(_autofillEnds(tester), <Object?>[true, false]);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _fillClaim(WidgetTester tester) async {
  final email = find.byKey(const ValueKey('guest-claim-email'));
  final password = find.byKey(const ValueKey('guest-claim-password'));
  await _reveal(tester, email);
  await tester.enterText(email, 'new@example.invalid');
  await _reveal(tester, password);
  await tester.enterText(password, 'fixture-password');
}

/// How each autofill context sent to Android ended: true offers its fields
/// to the password manager (commit), false drops them (cancel).
List<Object?> _autofillEnds(WidgetTester tester) => tester.testTextInput.log
    .where((call) => call.method == 'TextInput.finishAutofillContext')
    .map((call) => call.arguments)
    .toList();

enum _ClaimAnswer { emailExists, loginRequired, claimed }

/// Answers each claim attempt in turn, once the test completes [release].
/// Like the controller, an attempt first clears the previous message; a
/// claimed account tells the form, then is shown. With [refreshFirst],
/// another refresh shows the claimed account before the claim's answer.
class _ClaimAnswerController extends WelcomeUiController {
  _ClaimAnswerController(this.answers, {this.refreshFirst = false});
  final List<_ClaimAnswer> answers;
  final bool refreshFirst;
  Completer<void> release = Completer<void>();

  @override
  Future<bool> claimGuestAccount({
    required String email,
    required String password,
    VoidCallback? onCredentialsAccepted,
  }) async {
    final answer = answers[claims++];
    UserProfile account({required bool claimed}) => UserProfile(
      userId: 'guest-fixture',
      identityKind: 'registered',
      email: claimed ? email : '',
      profileRedacted: !claimed,
      canManageAccount: claimed,
      canClaimAccount: false,
      canUseVpn: true,
    );
    guestMessageKey = null;
    if (refreshFirst) profile = account(claimed: true);
    notifyListeners();
    await release.future;
    release = Completer<void>();
    switch (answer) {
      case _ClaimAnswer.emailExists:
        guestMessageKey = 'guest.emailExists';
      case _ClaimAnswer.loginRequired:
        profile = account(claimed: false);
        guestMessageKey = 'guest.loginRequired';
      case _ClaimAnswer.claimed:
        onCredentialsAccepted?.call();
        profile = account(claimed: true);
        guestMessageKey = 'guest.claimSuccess';
    }
    notifyListeners();
    return answer == _ClaimAnswer.claimed;
  }
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  final scrollable = find.byType(Scrollable).first;
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(target, 240, scrollable: scrollable);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
}

void _screen(WidgetTester tester, Size size, {double scale = 1}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}
