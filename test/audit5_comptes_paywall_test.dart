// Subscription page on an iPhone: the result of a purchase shows without
// scrolling, the billed price stands above and larger than the free trial,
// and the chosen plan survives a purchase that did not go through. The
// account card reads the VPN right again.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';

import 'support/audit5_comptes_harness.dart';

const _smallest = (Size(320, 568), FakeViewPadding(top: 20));
const _small = (Size(375, 667), FakeViewPadding(top: 20));
const _large = (Size(393, 852), FakeViewPadding(top: 59, bottom: 34));

final _continue = find.byKey(const ValueKey('subscription-continue'));
final _restore = find.byKey(const ValueKey('subscription-selection-restore'));
final _monthly = find.byKey(const ValueKey('subscription-plan-monthly'));

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await (FontLoader(
      'Archivo',
    )..addFont(rootBundle.load('assets/fonts/Archivo-Variable.ttf'))).load();
    await (FontLoader('IBM Plex Mono')
          ..addFont(rootBundle.load('assets/fonts/IBMPlexMono-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/IBMPlexMono-SemiBold.ttf')))
        .load();
  });

  Future<AccountsHarness> open(
    WidgetTester tester, {
    (Size, FakeViewPadding) screen = _small,
    bool trial = false,
    bool registered = false,
    double textScale = 1,
    String language = 'fr',
  }) async {
    tester.view
      ..physicalSize = screen.$1
      ..devicePixelRatio = 1
      ..padding = screen.$2
      ..viewPadding = screen.$2;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final h = registered ? AccountsHarness.registered() : AccountsHarness();
    addTearDown(h.dispose);
    h.shop.plans = [
      storePlan('monthly', trial: trial),
      storePlan('yearly', trial: trial),
    ];
    await h.controller.initialize();
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        supportedLocales: AppLanguages.supportedLocales,
        localizationsDelegates: AppLocalizationDelegates.all,
        theme: FuzeVpnTheme.light(),
        home: SubscriptionPaywallPage(controller: h.controller),
      ),
    );
    await tester.pumpAndSettle();
    return h;
  }

  Future<void> choose(WidgetTester tester, Finder plan) async {
    await tester.ensureVisible(plan);
    await tester.pumpAndSettle();
    await tester.tap(plan);
    await tester.pumpAndSettle();
  }

  Rect viewport(WidgetTester tester) =>
      tester.getRect(find.byType(SingleChildScrollView).first);

  /// Scrolls just enough for [target] to stand at the bottom of the screen.
  Future<void> bringToBottom(WidgetTester tester, Finder target) async {
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final below = tester.getRect(target).bottom - viewport(tester).bottom;
    position.jumpTo(
      (position.pixels + below).clamp(0.0, position.maxScrollExtent),
    );
    await tester.pumpAndSettle();
  }

  void expectInView(WidgetTester tester, Finder target) {
    final view = viewport(tester);
    final rect = tester.getRect(target);
    expect(rect.top, greaterThanOrEqualTo(view.top), reason: '$target');
    expect(rect.bottom, lessThanOrEqualTo(view.bottom), reason: '$target');
  }

  String copy(WidgetTester tester, String key, [Map<String, String>? values]) =>
      tester
          .element(find.byType(SubscriptionPaywallPage))
          .copy(key, arguments: values ?? const {});

  /// Draws every frame until the server and the store have answered.
  Future<void> answered(WidgetTester tester, AccountsHarness h) async {
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (!h.controller.isGuestActionBusy && !h.controller.billing.isBusy) {
        break;
      }
    }
    await tester.pumpAndSettle();
    expect(h.controller.isGuestActionBusy, isFalse);
    expect(h.controller.billing.isBusy, isFalse);
  }

  group('result of a purchase', () {
    for (final (screen, textScale) in [
      (_smallest, 1.0),
      (_small, 1.0),
      (_large, 1.0),
      (_smallest, 2.76),
      (_large, 2.35),
    ]) {
      for (final trial in [false, true]) {
        final page =
            '${screen.$1.width.round()} pt, text $textScale, trial $trial';

        void expectResult(WidgetTester tester, AccountsHarness h) {
          final key =
              h.controller.guestMessageKey ?? h.controller.billing.messageKey!;
          expectInView(tester, find.text(copy(tester, key)));
          // To try again without looking for it.
          if (textScale == 1) expectInView(tester, _continue);
          expect(tester.takeException(), isNull);
        }

        for (final (name, registered) in [
          ('visitor', false),
          ('account', true),
        ]) {
          Future<AccountsHarness> ready(WidgetTester tester) async {
            final h = await open(
              tester,
              screen: screen,
              trial: trial,
              registered: registered,
              textScale: textScale,
            );
            await choose(tester, _monthly);
            await bringToBottom(tester, _continue);
            h.answerLater();
            return h;
          }

          testWidgets('failed checkout is visible: $page, $name', (
            tester,
          ) async {
            final h = await ready(tester);
            h.shop.launchFailure = const PlayBillingException('unavailable');
            await tester.tap(_continue);
            await answered(tester, h);
            expect(h.shop.launches, 1);
            expectResult(tester, h);
          }, variant: ios);

          for (final (answer, message) in [
            ('cancelled', 'billing.cancelled'),
            ('error', 'billing.purchaseError'),
          ]) {
            testWidgets('$answer sheet is visible, twice: $page, $name', (
              tester,
            ) async {
              final h = await ready(tester);
              h.shop.sheetAnswer = answer;
              for (final launches in [1, 2]) {
                await bringToBottom(tester, _continue);
                await tester.tap(_continue);
                await answered(tester, h);
                expect(h.shop.launches, launches);
                expect(h.controller.billing.messageKey, message);
                expectResult(tester, h);
              }
            }, variant: ios);
          }

          testWidgets('network failure is visible: $page, $name', (
            tester,
          ) async {
            final h = await ready(tester);
            h.server.down['guest'] = networkDown;
            h.server.down['context'] = networkDown;
            await tester.tap(_continue);
            await answered(tester, h);
            expect(h.shop.launches, 0);
            expectResult(tester, h);
          }, variant: ios);

          testWidgets('empty restore is visible: $page, $name', (tester) async {
            final h = await ready(tester);
            await bringToBottom(tester, _restore);
            await tester.tap(_restore);
            await answered(tester, h);
            expectResult(tester, h);
          }, variant: ios);
        }
      }
    }
  });

  for (final loaded in [false, true]) {
    testWidgets('the first frame reads the offers and says nothing else '
        '(${loaded ? 'read before' : 'never read'})', (tester) async {
      final h = AccountsHarness();
      addTearDown(h.dispose);
      await h.controller.initialize();
      if (loaded) await h.controller.billing.loadPlans();
      h.answerLater();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          supportedLocales: AppLanguages.supportedLocales,
          localizationsDelegates: AppLocalizationDelegates.all,
          theme: FuzeVpnTheme.light(),
          home: SubscriptionPaywallPage(controller: h.controller),
        ),
      );
      void expectLoading() {
        expect(find.text(copy(tester, 'billing.loadingPlans')), findsOneWidget);
        expect(find.text(copy(tester, 'billing.unavailable')), findsNothing);
        expect(
          find.byKey(const ValueKey('subscription-retry-plans')),
          findsNothing,
        );
        expect(tester.widget<TextButton>(_restore).onPressed, isNull);
      }

      expectLoading();
      await tester.pump(const Duration(milliseconds: 50));
      expectLoading();
      await answered(tester, h);
      expect(_monthly, findsOneWidget);
    }, variant: ios);
  }

  testWidgets('opened while the receipts are checked, it reads the offers '
      'next', (tester) async {
    final h = AccountsHarness.registered(
      canUseVpn: false,
      shop: LaunchCheckGateway(),
    );
    addTearDown(h.dispose);
    await h.controller.initialize();
    h.answerLater();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: AppLanguages.supportedLocales,
        localizationsDelegates: AppLocalizationDelegates.all,
        theme: FuzeVpnTheme.light(),
        home: SubscriptionPaywallPage(controller: h.controller),
      ),
    );
    expect(h.controller.billing.isRestoring, isTrue);
    for (var i = 0; i < 60 && _monthly.evaluate().isEmpty; i++) {
      expect(find.text(copy(tester, 'billing.loadingPlans')), findsOneWidget);
      expect(find.text(copy(tester, 'billing.unavailable')), findsNothing);
      // The check answers a question that nobody asked here.
      expect(find.text(copy(tester, 'billing.restoreEmpty')), findsNothing);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(_monthly, findsOneWidget);
    expect(h.controller.billing.messageKey, isNull);
    expect(tester.takeException(), isNull);
  }, variant: ios);

  group('price and free trial', () {
    /// The font size as painted; the engine's default when none is given.
    double sizeOf(WidgetTester tester, Widget text) =>
        tester
            .widget<RichText>(
              find.descendant(
                of: find.byWidget(text),
                matching: find.byType(RichText),
              ),
            )
            .text
            .style
            ?.fontSize ??
        kDefaultFontSize;

    for (final (language, free) in [('fr', 'gratuit'), ('en', 'free')]) {
      for (final period in ['monthly', 'yearly']) {
        testWidgets('$language $period: the billed price comes first and '
            'largest', (tester) async {
          await open(tester, trial: true, language: language);
          await choose(
            tester,
            find.byKey(ValueKey('subscription-plan-$period')),
          );
          final price = find.byKey(const ValueKey('subscription-billed-price'));
          final billed = storePlan(period).formattedPrice;
          expect(tester.widget<Text>(price).data, billed);

          final today = copy(tester, 'billing.trialToday');
          final announcements = find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                widget.data != null &&
                (widget.data!.toLowerCase().contains(free) ||
                    widget.data == today),
          );
          expect(announcements, findsAtLeastNWidgets(3));
          for (final element in announcements.evaluate()) {
            expect(
              sizeOf(tester, element.widget),
              lessThan(sizeOf(tester, tester.widget(price))),
              reason: (element.widget as Text).data,
            );
          }
          expect(find.text(copy(tester, 'billing.trialTitle')), findsNothing);
          expect(
            find.text(copy(tester, 'billing.premiumSubtitle')),
            findsOneWidget,
          );

          // The price above the trial, both in view with the button.
          expect(
            tester.getRect(price).bottom,
            lessThanOrEqualTo(tester.getRect(find.text(today)).top),
          );
          await bringToBottom(tester, _continue);
          expectInView(tester, price);
          expectInView(tester, find.text(today));
          expectInView(tester, _continue);

          // The length of the trial and what follows are still stated.
          final summary = find.byKey(
            const ValueKey('subscription-trial-summary'),
          );
          expect(
            find.descendant(
              of: summary,
              matching: find.text(copy(tester, 'billing.trialWeeks')),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: summary,
              matching: find.text(
                copy(
                  tester,
                  period == 'yearly'
                      ? 'billing.trialThenYearly'
                      : 'billing.trialThenMonthly',
                  {'price': billed},
                ),
              ),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }, variant: ios);
      }
    }

    testWidgets('Android keeps its trial announcement', (tester) async {
      await open(tester, trial: true);
      await choose(tester, _monthly);
      expect(find.text(copy(tester, 'billing.trialTitle')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('subscription-billed-price')),
        findsNothing,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  testWidgets('refreshing the access from the card reads a VPN right granted '
      'later', (tester) async {
    final h = AccountsHarness.registered(canUseVpn: false);
    addTearDown(h.dispose);
    h.server.subscription = activeSubscription;
    await h.controller.initialize();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: AppLanguages.supportedLocales,
        localizationsDelegates: AppLocalizationDelegates.all,
        theme: FuzeVpnTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SubscriptionCard(
              controller: h.controller.billing,
              appController: h.controller,
            ),
          ),
        ),
      ),
    );
    await h.controller.billing.refreshSubscription();
    await tester.pumpAndSettle();
    expect(h.controller.profile?.canUseVpn, isFalse);
    // The subscription does not change any more: only the profile does.
    h.server.sessions['stored-token'] = const UserProfile(
      userId: 'registered-user',
      emailVerified: true,
    );
    final refresh = find.byKey(const ValueKey('subscription-refresh'));
    await tester.ensureVisible(refresh);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(h.controller.profile?.canUseVpn, isTrue);
  }, variant: ios);

  group('chosen plan', () {
    for (final code in ['cancelled', 'unavailable']) {
      testWidgets('stays chosen after a first purchase $code', (tester) async {
        final h = await open(tester);
        await choose(tester, _monthly);
        h.shop.launchFailure = PlayBillingException(code);
        await bringToBottom(tester, _continue);
        await tester.tap(_continue);
        await tester.pumpAndSettle();
        expect(h.shop.launches, 1);
        expect(h.controller.isSignedIn, isTrue);

        expect(
          find.descendant(
            of: _monthly,
            matching: find.byIcon(Icons.radio_button_checked),
          ),
          findsOneWidget,
        );
        expect(tester.widget<FilledButton>(_continue).onPressed, isNotNull);
        await tester.ensureVisible(_continue);
        await tester.tap(_continue);
        await tester.pumpAndSettle();
        expect(h.shop.launches, 2);
      }, variant: ios);
    }

    testWidgets('is dropped when the store no longer sells it', (tester) async {
      final h = await open(tester);
      await choose(tester, _monthly);
      h.shop.plans = [storePlan('yearly')];
      await h.controller.billing.loadPlans();
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.radio_button_checked), findsNothing);
      expect(tester.widget<FilledButton>(_continue).onPressed, isNull);
    }, variant: ios);
  });
}
