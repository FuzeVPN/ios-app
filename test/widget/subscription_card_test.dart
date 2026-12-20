import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

import '../support/welcome_ui_fixture.dart';

const _billingReview = bool.fromEnvironment('FUZEVPN_BILLING_REVIEW');

const _monthly = PlaySubscriptionPlan(
  productId: 'premium',
  basePlanId: 'monthly',
  offerToken: 'monthly-offer',
  formattedPrice: 'CA\$7.39',
  currencyCode: 'CAD',
  billingPeriod: 'P1M',
  priceAmountMicros: 7390000,
);
const _yearly = PlaySubscriptionPlan(
  productId: 'premium',
  basePlanId: 'yearly',
  offerToken: 'yearly-offer',
  formattedPrice: '₹1,499.00',
  currencyCode: 'INR',
  billingPeriod: 'P1Y',
  priceAmountMicros: 1499000000,
);

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  testWidgets(
    'iOS discloses VPN data before a guest purchase without requesting permission',
    (tester) async {
      final app = WelcomeUiController();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        welcomeUiTestApp(app, SubscriptionPaywallPage(controller: app)),
      );
      await tester.pumpAndSettle();
      await _checkVpnDisclosure(tester, 'billing.continue');
      expect(app.purchaseRequests, isEmpty);
      await tester.tap(find.byKey(const ValueKey('subscription-continue')));
      await tester.pumpAndSettle();
      expect(app.purchaseRequests.single.basePlanId, 'monthly');
      expect(find.byKey(const ValueKey('vpn-disclosure-accept')), findsNothing);
    },
    variant: ios,
  );

  testWidgets('iOS discloses VPN data before a trial in the account sheet', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = _BillingFixture();
    addTearDown(fixture.controller.dispose);
    fixture.gateway.plans = [_withTrial(_monthly)];
    await tester.pumpWidget(_app(fixture.controller));
    await _openPlans(tester);
    await _checkVpnDisclosure(tester, 'billing.trialStart');
    expect(fixture.gateway.launchedPlans, isEmpty);
    await tester.tap(find.byKey(const ValueKey('subscription-continue')));
    await tester.pump();
    expect(fixture.gateway.launchedPlans.single.freeTrialDays, 14);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: ios);

  testWidgets(
    'iOS keeps management available without checkout for an active subscriber',
    (tester) async {
      final fixture = _BillingFixture();
      addTearDown(fixture.controller.dispose);
      fixture.api.subscription = const BillingSubscription(
        status: 'active',
        hasAccess: true,
        provider: 'app_store',
      );
      await fixture.controller.refreshSubscription();
      await tester.pumpWidget(_app(fixture.controller));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('subscription-open')), findsNothing);
      expect(
        find.byKey(const ValueKey('subscription-vpn-disclosure')),
        findsNothing,
      );
      final manage = find.byKey(const ValueKey('subscription-manage'));
      await tester.ensureVisible(manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      expect(fixture.gateway.managementRequests, 1);
      expect(fixture.gateway.launchedPlans, isEmpty);
    },
    variant: ios,
  );

  testWidgets('a Fire TV account refreshes server access without Play', (
    tester,
  ) async {
    final api = _BillingApi();
    final account = BillingAccount(
      userId: 'amazon-user',
      accessToken: 'amazon-session',
      scope: Object(),
    );
    final billing = BillingController(
      gateway: const UnavailablePlayBillingGateway.otherStore(),
      api: api,
      currentAccount: () => account,
    );
    addTearDown(billing.dispose);
    await billing.refreshSubscriptionIfStale();
    await tester.pumpWidget(_app(billing));
    await tester.pumpAndSettle();
    final copy = AppLocalizations.of(
      tester.element(find.byType(SubscriptionCard)),
    );
    expect(find.text(copy.billing_otherStore), findsOneWidget);
    expect(find.byKey(const ValueKey('subscription-open')), findsNothing);
    expect(find.byKey(const ValueKey('subscription-restore')), findsNothing);
    expect(find.byKey(const ValueKey('subscription-refresh')), findsOneWidget);
    expect(api.subscriptionRequests, 1);
    expect(api.contextRequests, 0);

    billing.onAppPaused();
    api.subscription = const BillingSubscription(
      status: 'active',
      hasAccess: true,
      provider: 'google_play',
    );
    await billing.onAppResumed();
    await tester.pumpAndSettle();
    expect(api.subscriptionRequests, 2);
    expect(api.contextRequests, 0);
    expect(billing.messageKey, isNull);
    expect(billing.subscription?.hasAccess, isTrue);
    expect(billing.canManagePlaySubscription, isFalse);
    expect(find.byKey(const ValueKey('subscription-manage')), findsNothing);
    expect(find.byKey(const ValueKey('subscription-restore')), findsNothing);
  });

  setUpAll(() async {
    if (!_billingReview) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    await (FontLoader(
      'Archivo',
    )..addFont(rootBundle.load('assets/fonts/Archivo-Variable.ttf'))).load();
    await (FontLoader('IBM Plex Mono')
          ..addFont(rootBundle.load('assets/fonts/IBMPlexMono-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/IBMPlexMono-SemiBold.ttf')))
        .load();
    await (FontLoader(
      'Noto Sans Arabic',
    )..addFont(rootBundle.load('assets/fonts/NotoSansArabic.ttf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  if (_billingReview) {
    for (final review in <(String, Size)>[
      ('mobile', const Size(412, 915)),
      ('tablet', const Size(800, 1280)),
      ('desktop', const Size(1280, 800)),
    ]) {
      testWidgets(
        'billing review with fixture prices on ${review.$1}',
        (tester) async {
          tester.view.physicalSize = review.$2;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final fixture = _BillingFixture();
          addTearDown(fixture.controller.dispose);
          await tester.pumpWidget(
            RepaintBoundary(
              key: const ValueKey('billing-review-screen'),
              child: _app(fixture.controller, review: true),
            ),
          );
          await _openPlans(tester);
          await tester.tap(
            find.byKey(const ValueKey('subscription-plan-yearly')),
          );
          await tester.pumpAndSettle();
          expect(fixture.gateway.launchedPlans, isEmpty);
          expect(find.text('REVUE UI · PRIX DE TEST'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byKey(const ValueKey('billing-review-screen')),
            matchesGoldenFile(
              '../../build/reports/play-billing-integration-2026-10-03/ui/'
              'subscription_${review.$1}_test_prices.png',
            ),
          );
        },
        tags: <String>['billing-review'],
      );
    }
  }

  testWidgets('card build never queries the store or account API', (
    tester,
  ) async {
    final fixture = _BillingFixture();
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await tester.pumpAndSettle();
    expect(fixture.gateway.catalogRequests, 0);
    expect(fixture.api.subscriptionRequests, 0);
    expect(fixture.api.contextRequests, 0);
    expect(find.byKey(const ValueKey('subscription-open')), findsOneWidget);
  });

  testWidgets(
    'exact store prices require selection then a separate payment tap',
    (tester) async {
      final fixture = _BillingFixture();
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(_app(fixture.controller));
      await _openPlans(tester);
      expect(find.text(_monthly.formattedPrice), findsOneWidget);
      expect(find.text(_yearly.formattedPrice), findsOneWidget);
      expect(_continueButton(tester).onPressed, isNull);
      expect(fixture.gateway.launchedPlans, isEmpty);

      await tester.tap(find.byKey(const ValueKey('subscription-plan-yearly')));
      await tester.pumpAndSettle();
      expect(_continueButton(tester).onPressed, isNotNull);
      expect(fixture.gateway.launchedPlans, isEmpty);
      final copy = AppLocalizations.of(
        tester.element(find.byKey(const ValueKey('subscription-selection'))),
      );
      expect(find.text(copy.billing_renewalYearly), findsOneWidget);
      expect(find.text(copy.billing_priceDisclosure), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('subscription-continue')),
      );
      await tester.tap(find.byKey(const ValueKey('subscription-continue')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(fixture.gateway.launchedPlans, <PlaySubscriptionPlan>[_yearly]);
      expect(fixture.gateway.launchedOwners, <String>['opaque-owner']);
      expect(fixture.controller.subscription?.hasAccess, false);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'available Google prices stay visible when purchase API is gated',
    (tester) async {
      final fixture = _BillingFixture()..api.contextUnavailable = true;
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(_app(fixture.controller));
      await _openPlans(tester);
      expect(find.text(_monthly.formattedPrice), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('subscription-plan-monthly')));
      await tester.pumpAndSettle();
      expect(_continueButton(tester).onPressed, isNull);
      final copy = AppLocalizations.of(
        tester.element(find.byKey(const ValueKey('subscription-selection'))),
      );
      expect(find.text(copy.billing_comingSoon), findsWidgets);
      expect(fixture.gateway.launchedPlans, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'eligible trial has a separate choice and clear recurring terms',
    (tester) async {
      final fixture = _BillingFixture();
      fixture.gateway.plans = [_withTrial(_monthly), _withTrial(_yearly)];
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(_app(fixture.controller));
      await _openPlans(tester);
      final copy = AppLocalizations.of(
        tester.element(find.byKey(const ValueKey('subscription-selection'))),
      );
      expect(find.text(copy.billing_trialTitle), findsOneWidget);
      expect(_continueButton(tester).onPressed, isNull);
      expect(
        find.byKey(const ValueKey('subscription-trial-summary')),
        findsNothing,
      );
      expect(fixture.gateway.launchedPlans, isEmpty);
      await tester.ensureVisible(
        find.byKey(const ValueKey('subscription-plan-monthly')),
      );
      await tester.tap(find.byKey(const ValueKey('subscription-plan-monthly')));
      await tester.pumpAndSettle();
      expect(find.text(copy.billing_trialToday), findsOneWidget);
      expect(
        find.text(copy.billing_trialThenMonthly(_monthly.formattedPrice)),
        findsOneWidget,
      );
      expect(find.text(copy.billing_trialTerms), findsOneWidget);
      expect(find.text(copy.billing_trialConfirmation), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-terms')), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-privacy')), findsOneWidget);
      expect(find.text(copy.billing_trialStart), findsOneWidget);
      expect(_continueButton(tester).onPressed, isNotNull);
      expect(fixture.gateway.launchedPlans, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'mixed catalog stops promising a trial for the selected paid plan',
    (tester) async {
      final fixture = _BillingFixture();
      fixture.gateway.plans = [_withTrial(_monthly), _yearly];
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(_app(fixture.controller));
      await _openPlans(tester);
      final copy = AppLocalizations.of(
        tester.element(find.byKey(const ValueKey('subscription-selection'))),
      );
      expect(find.text(copy.billing_trialTitle), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('subscription-plan-yearly')),
      );
      await tester.tap(find.byKey(const ValueKey('subscription-plan-yearly')));
      await tester.pumpAndSettle();
      expect(find.text(copy.billing_trialTitle), findsNothing);
      expect(find.text(copy.billing_premiumTitle), findsOneWidget);
      expect(find.text(copy.billing_trialStart), findsNothing);
      expect(
        find.byKey(const ValueKey('subscription-trial-summary')),
        findsNothing,
      );
      expect(_continueButton(tester).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'price_changed then an identical catalog requires a fresh choice',
    (tester) async {
      final fixture = _BillingFixture();
      final trialMonthly = _withTrial(_monthly);
      fixture.gateway.plans = [trialMonthly, _withTrial(_yearly)];
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(_app(fixture.controller));
      await _openPlans(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('subscription-plan-monthly')),
      );
      await tester.tap(find.byKey(const ValueKey('subscription-plan-monthly')));
      await tester.pumpAndSettle();
      fixture.gateway.priceChangedOnLaunch = true;
      await tester.ensureVisible(
        find.byKey(const ValueKey('subscription-continue')),
      );
      await tester.tap(find.byKey(const ValueKey('subscription-continue')));
      await tester.pumpAndSettle();
      expect(fixture.controller.messageKey, 'billing.offerChanged');
      expect(fixture.controller.plans, isEmpty);
      fixture.gateway.priceChangedOnLaunch = false;
      await tester.ensureVisible(
        find.byKey(const ValueKey('subscription-retry-plans')),
      );
      await tester.tap(find.byKey(const ValueKey('subscription-retry-plans')));
      await tester.pumpAndSettle();
      expect(fixture.controller.plans.first.sameOffer(trialMonthly), isTrue);
      expect(_continueButton(tester).onPressed, isNull);
      expect(
        find.byKey(const ValueKey('subscription-trial-summary')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('catalog without an eligible offer makes no free trial promise', (
    tester,
  ) async {
    final fixture = _BillingFixture();
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await _openPlans(tester);
    final copy = AppLocalizations.of(
      tester.element(find.byKey(const ValueKey('subscription-selection'))),
    );
    expect(find.text(copy.billing_trialTitle), findsNothing);
    expect(find.text(copy.billing_premiumTitle), findsOneWidget);
    expect(
      find.byKey(const ValueKey('subscription-trial-monthly')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('subscription-plan-monthly')));
    await tester.pumpAndSettle();
    expect(find.text(copy.billing_trialStart), findsNothing);
    expect(find.text(copy.billing_continue), findsOneWidget);
    expect(
      find.byKey(const ValueKey('subscription-first-charge')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a changed offer invalidates the selected terms before payment', (
    tester,
  ) async {
    final fixture = _BillingFixture();
    fixture.gateway.plans = [_withTrial(_monthly), _yearly];
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await _openPlans(tester);
    await tester.ensureVisible(
      find.byKey(const ValueKey('subscription-plan-monthly')),
    );
    await tester.tap(find.byKey(const ValueKey('subscription-plan-monthly')));
    await tester.pumpAndSettle();
    expect(_continueButton(tester).onPressed, isNotNull);
    fixture.gateway.plans = [_monthly, _yearly];
    await fixture.controller.loadPlans();
    await tester.pumpAndSettle();
    expect(_continueButton(tester).onPressed, isNull);
    expect(
      find.byKey(const ValueKey('subscription-trial-summary')),
      findsNothing,
    );
    expect(fixture.gateway.launchedPlans, isEmpty);
    await tester.ensureVisible(
      find.byKey(const ValueKey('subscription-plan-monthly')),
    );
    await tester.tap(find.byKey(const ValueKey('subscription-plan-monthly')));
    await tester.pumpAndSettle();
    expect(_continueButton(tester).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('store failure has a retry without inventing prices', (
    tester,
  ) async {
    final fixture = _BillingFixture()..gateway.catalogUnavailable = true;
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await _openPlans(tester);
    expect(find.text(_monthly.formattedPrice), findsNothing);
    expect(find.byKey(const ValueKey('subscription-continue')), findsNothing);
    expect(
      find.byKey(const ValueKey('subscription-retry-plans')),
      findsOneWidget,
    );
    fixture.gateway.catalogUnavailable = false;
    await tester.ensureVisible(
      find.byKey(const ValueKey('subscription-retry-plans')),
    );
    await tester.tap(find.byKey(const ValueKey('subscription-retry-plans')));
    await tester.pumpAndSettle();
    expect(find.text(_monthly.formattedPrice), findsOneWidget);
    expect(fixture.gateway.catalogRequests, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'changing accounts closes the old selection before another action',
    (tester) async {
      final fixture = _BillingFixture();
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(_app(fixture.controller));
      await _openPlans(tester);
      await tester.tap(find.byKey(const ValueKey('subscription-plan-monthly')));
      await tester.pumpAndSettle();
      fixture.account = BillingAccount(
        userId: 'second-user',
        accessToken: 'second-session',
        scope: Object(),
      );
      fixture.controller.syncAccount();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('subscription-selection')),
        findsNothing,
      );
      expect(fixture.gateway.launchedPlans, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('active web access hides purchase and Google management', (
    tester,
  ) async {
    final fixture = _BillingFixture()
      ..api.subscription = const BillingSubscription(
        status: 'active',
        hasAccess: true,
        provider: 'sumup',
      );
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await tester.tap(find.byKey(const ValueKey('subscription-refresh')));
    await tester.pumpAndSettle();
    final copy = AppLocalizations.of(
      tester.element(find.byType(SubscriptionCard)),
    );
    expect(find.text(copy.billing_webManaged), findsOneWidget);
    expect(find.byKey(const ValueKey('subscription-open')), findsNothing);
    expect(find.byKey(const ValueKey('subscription-manage')), findsNothing);
    expect(fixture.gateway.launchedPlans, isEmpty);
  });

  // Review round 2 (probe W1): a web subscriber whose device holds another
  // account's Play receipt is never told Google Play manages the subscription.
  testWidgets('H-R13-01-01 web access with a foreign Play receipt restores '
      'without a Google Play reason', (tester) async {
    final fixture = _BillingFixture()
      ..api.subscription = const BillingSubscription(
        status: 'active',
        hasAccess: true,
        provider: 'sumup',
      )
      ..gateway.owned = [_receipt('foreign', owner: 'other-owner')];
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await tester.tap(find.byKey(const ValueKey('subscription-restore')));
    await tester.pumpAndSettle();
    final copy = AppLocalizations.of(
      tester.element(find.byType(SubscriptionCard)),
    );
    expect(find.text(copy.billing_restoreEmpty), findsOneWidget);
    expect(find.text(copy.billing_playManaged), findsNothing);
    expect(find.text(copy.billing_webManaged), findsOneWidget);
    expect(find.byKey(const ValueKey('subscription-manage')), findsNothing);
    expect(find.byKey(const ValueKey('subscription-play-block')), findsNothing);
    expect(fixture.gateway.launchedPlans, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Google subscribers can open management and restore purchases', (
    tester,
  ) async {
    final fixture = _BillingFixture()
      ..api.subscription = const BillingSubscription(
        status: 'active',
        hasAccess: true,
        provider: 'google_play',
      );
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await tester.tap(find.byKey(const ValueKey('subscription-refresh')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('subscription-manage')));
    await tester.pumpAndSettle();
    expect(fixture.gateway.managementRequests, 1);
    await tester.tap(find.byKey(const ValueKey('subscription-restore')));
    await tester.pumpAndSettle();
    expect(fixture.gateway.restoreRequests, 1);
    final copy = AppLocalizations.of(
      tester.element(find.byType(SubscriptionCard)),
    );
    expect(find.text(copy.billing_restoreEmpty), findsOneWidget);
  });

  for (final (label, server, receipt)
      in <(String, BillingSubscription, PlayPurchase)>[
        (
          'A07-billing-02 suspended Play subscription',
          const BillingSubscription(
            status: 'past_due',
            hasAccess: false,
            provider: 'google_play',
          ),
          _receipt('held', suspended: true),
        ),
        (
          'H-R13-01-01 receipt without owner',
          const BillingSubscription(status: 'inactive', hasAccess: false),
          _receipt('unbound', owner: null),
        ),
        (
          'H-R13-01-01 receipt of another account',
          const BillingSubscription(status: 'inactive', hasAccess: false),
          _receipt('foreign', owner: 'other-owner'),
        ),
      ]) {
    testWidgets('$label offers Play management instead of a refused '
        'purchase', (tester) async {
      final fixture = _BillingFixture()
        ..api.subscription = server
        ..gateway.owned = [receipt];
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(_app(fixture.controller));
      await tester.tap(find.byKey(const ValueKey('subscription-restore')));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(SubscriptionCard));
      final message = fixture.controller.messageKey;
      expect(message, isNot('billing.restoreEmpty'));
      expect(message, isNot('billing.inactive'));
      expect(find.text(context.copy(message!)), findsOneWidget);
      expect(find.byKey(const ValueKey('subscription-open')), findsNothing);
      expect(find.byKey(const ValueKey('subscription-manage')), findsOneWidget);
      // The explanation stays once a later action clears the message.
      await fixture.controller.loadPlans();
      await tester.pumpAndSettle();
      expect(fixture.controller.messageKey, isNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('subscription-play-block')),
          matching: find.text(context.copy(message)),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('subscription-manage')));
      await tester.pumpAndSettle();
      expect(fixture.gateway.managementRequests, 1);
      expect(fixture.gateway.launchedPlans, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('A07-billing-02 a refused checkout turns the plan sheet into '
      'Play management', (tester) async {
    final fixture = _BillingFixture()
      ..gateway.launchError = const PlayBillingException('already_owned');
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await _openPlans(tester);
    expect(
      find.byKey(const ValueKey('subscription-selection-manage')),
      findsNothing,
    );
    fixture.gateway.owned = [_receipt('unbound', owner: null)];
    await tester.tap(find.byKey(const ValueKey('subscription-plan-monthly')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('subscription-continue')),
    );
    await tester.tap(find.byKey(const ValueKey('subscription-continue')));
    await tester.pumpAndSettle();
    expect(fixture.gateway.restoreRequests, 1);
    expect(_continueButton(tester).onPressed, isNull);
    final copy = AppLocalizations.of(
      tester.element(find.byKey(const ValueKey('subscription-selection'))),
    );
    expect(find.text(copy.billing_comingSoon), findsNothing);
    expect(find.text(copy.billing_restoreEmpty), findsNothing);
    final manage = find.byKey(const ValueKey('subscription-selection-manage'));
    await tester.ensureVisible(manage);
    await tester.tap(manage);
    await tester.pumpAndSettle();
    expect(fixture.gateway.managementRequests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A07-billing-02 review: after a lapse in the session the card '
      'offers Subscribe again', (tester) async {
    final fixture = _BillingFixture()
      ..api.subscription = const BillingSubscription(
        status: 'active',
        hasAccess: true,
        provider: 'google_play',
      )
      ..gateway.owned = [_receipt('mine')];
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await tester.tap(find.byKey(const ValueKey('subscription-restore')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('subscription-manage')), findsOneWidget);
    expect(find.byKey(const ValueKey('subscription-open')), findsNothing);
    // Expiry or refund: Play drops the receipt, the server reports it.
    fixture.gateway.owned = const [];
    fixture.api.subscription = const BillingSubscription(
      status: 'expired',
      hasAccess: false,
      provider: 'google_play',
    );
    await tester.tap(find.byKey(const ValueKey('subscription-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('subscription-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('subscription-manage')), findsNothing);
    expect(find.byKey(const ValueKey('subscription-play-block')), findsNothing);
    expect(fixture.gateway.restoreRequests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A07-billing-02 witness: an expired Play subscription can '
      'subscribe again', (tester) async {
    final fixture = _BillingFixture()
      ..api.subscription = const BillingSubscription(
        status: 'expired',
        hasAccess: false,
        provider: 'google_play',
      );
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller));
    await tester.tap(find.byKey(const ValueKey('subscription-restore')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('subscription-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('subscription-manage')), findsNothing);
    expect(find.byKey(const ValueKey('subscription-play-block')), findsNothing);
  });

  for (final (locale, system, date) in <(Locale, Locale, String)>[
    (const Locale('en'), const Locale('en', 'GB'), '2 November 2026'),
    (const Locale('en'), const Locale('en', 'US'), 'November 2, 2026'),
    (const Locale('fr'), const Locale('fr', 'FR'), '2 novembre 2026'),
  ]) {
    testWidgets('A16-01 access date follows the ${system.toLanguageTag()} '
        'region', (tester) async {
      tester.platformDispatcher.localesTestValue = [system];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final fixture = _BillingFixture()
        ..api.subscription = BillingSubscription(
          status: 'active',
          hasAccess: true,
          provider: 'google_play',
          expiresAt: DateTime(2026, 11, 2, 12),
        );
      addTearDown(fixture.controller.dispose);
      await tester.pumpWidget(_app(fixture.controller, locale: locale));
      await tester.tap(find.byKey(const ValueKey('subscription-refresh')));
      await tester.pumpAndSettle();
      expect(find.textContaining(date), findsOneWidget);
      expect(find.textContaining('11/2/2026'), findsNothing);
      expect(find.textContaining('02/11/2026'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final language in AppLanguages.all) {
    testWidgets(
      'subscription is readable at 320dp and 200% in ${language.tag}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 915);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final fixture = _BillingFixture();
        addTearDown(fixture.controller.dispose);
        await tester.pumpWidget(
          _app(fixture.controller, locale: language.locale),
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('subscription-open')),
        );
        await _openPlans(tester);
        expect(find.text(_monthly.formattedPrice), findsOneWidget);
        expect(
          tester
              .getSize(find.byKey(const ValueKey('subscription-price-monthly')))
              .width,
          greaterThan(180),
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('subscription-plan-yearly')),
        );
        await tester.tap(
          find.byKey(const ValueKey('subscription-plan-yearly')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('subscription-continue')),
        );
        expect(_continueButton(tester).onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('wide dark display uses a bounded dialog', (tester) async {
    tester.view.physicalSize = const Size(1024, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = _BillingFixture();
    addTearDown(fixture.controller.dispose);
    await tester.pumpWidget(_app(fixture.controller, dark: true));
    await _openPlans(tester);
    expect(find.byType(Dialog), findsOneWidget);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('subscription-selection')))
          .width,
      lessThanOrEqualTo(560),
    );
    expect(tester.takeException(), isNull);
  });
}

Future<void> _checkVpnDisclosure(WidgetTester tester, String action) async {
  final disclosure = find.byKey(const ValueKey('subscription-vpn-disclosure'));
  final proceed = find.byKey(const ValueKey('subscription-continue'));
  expect(disclosure, findsOneWidget);
  expect(_continueButton(tester).onPressed, isNull);
  final monthly = find.byKey(const ValueKey('subscription-plan-monthly'));
  await tester.ensureVisible(monthly);
  await tester.tap(monthly);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('vpn-disclosure-accept')), findsNothing);
  final context = tester.element(disclosure);
  final copy = AppLocalizations.of(context);
  final label = context.copy(action);
  for (final paragraph in [
    find.textContaining('Network Extension'),
    find.text(copy.vpnDisclosure_dataBody),
    find.text(copy.vpnDisclosure_statusBody),
  ]) {
    expect(
      find.descendant(of: disclosure, matching: paragraph),
      findsOneWidget,
    );
    await tester.ensureVisible(paragraph);
    await tester.pumpAndSettle();
    expect(paragraph.hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(paragraph).dy,
      lessThan(tester.getTopLeft(proceed).dy),
    );
  }
  await tester.ensureVisible(proceed);
  await tester.pumpAndSettle();
  expect(
    find.descendant(of: proceed, matching: find.text(label)),
    findsOneWidget,
  );
  expect(_continueButton(tester).onPressed, isNotNull);
}

Future<void> _openPlans(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('subscription-open')));
  await tester.pumpAndSettle();
}

FilledButton _continueButton(WidgetTester tester) => tester
    .widget<FilledButton>(find.byKey(const ValueKey('subscription-continue')));

Widget _app(
  BillingController controller, {
  Locale locale = const Locale('fr'),
  bool dark = false,
  bool review = false,
}) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizationDelegates.all,
  theme: dark ? FuzeVpnTheme.dark() : FuzeVpnTheme.light(),
  builder: review
      ? (context, child) => Stack(
          fit: StackFit.expand,
          children: <Widget>[
            child!,
            Positioned(
              top: 8,
              left: 8,
              right: 8,
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Material(
                    color: FuzeVpnTheme.signal,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Text(
                        'REVUE UI · PRIX DE TEST',
                        style: FuzeVpnTheme.mono(
                          fontSize: 11,
                          color: FuzeVpnTheme.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        )
      : null,
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SubscriptionCard(controller: controller),
    ),
  ),
);

class _BillingFixture {
  _BillingFixture() {
    controller = BillingController(
      gateway: gateway,
      api: api,
      currentAccount: () => account,
    );
  }
  final gateway = _Store();
  final api = _BillingApi();
  BillingAccount? account = BillingAccount(
    userId: 'first-user',
    accessToken: 'first-session',
    scope: Object(),
  );
  late final BillingController controller;
}

PlayPurchase _receipt(
  String token, {
  String? owner = 'opaque-owner',
  bool suspended = false,
}) => PlayPurchase(
  productId: 'premium',
  purchaseToken: token,
  state: 'purchased',
  obfuscatedAccountId: owner,
  acknowledged: true,
  suspended: suspended,
);

class _Store implements PlayBillingGateway {
  final _events = StreamController<PlayBillingEvent>.broadcast();
  int catalogRequests = 0;
  int restoreRequests = 0;
  int managementRequests = 0;
  bool catalogUnavailable = false;
  bool priceChangedOnLaunch = false;
  PlayBillingException? launchError;
  List<PlayPurchase> owned = const <PlayPurchase>[];
  List<PlaySubscriptionPlan> plans = const [_monthly, _yearly];
  final launchedPlans = <PlaySubscriptionPlan>[];
  final launchedOwners = <String>[];
  @override
  Stream<PlayBillingEvent> get events => _events.stream;
  @override
  Future<List<PlaySubscriptionPlan>> queryPlans() async {
    catalogRequests++;
    if (catalogUnavailable) throw const PlayBillingException('unavailable');
    return plans;
  }

  @override
  Future<void> launchSubscription({
    required PlaySubscriptionPlan plan,
    required String obfuscatedAccountId,
  }) async {
    if (priceChangedOnLaunch) throw const PlayBillingException('price_changed');
    final error = launchError;
    if (error != null) throw error;
    launchedPlans.add(plan);
    launchedOwners.add(obfuscatedAccountId);
  }

  @override
  Future<List<PlayPurchase>> queryOwnedPurchases() async {
    restoreRequests++;
    return List.of(owned);
  }

  @override
  Future<void> openSubscriptionManagement() async => managementRequests++;
  @override
  void dispose() => unawaited(_events.close());
}

PlaySubscriptionPlan _withTrial(PlaySubscriptionPlan recurring) =>
    PlaySubscriptionPlan(
      productId: recurring.productId,
      basePlanId: recurring.basePlanId,
      offerToken: 'trial-${recurring.offerToken}',
      formattedPrice: recurring.formattedPrice,
      currencyCode: recurring.currencyCode,
      billingPeriod: recurring.billingPeriod,
      priceAmountMicros: recurring.priceAmountMicros,
      offerId: 'freetest',
      pricingPhases: [
        PlayPricingPhase(
          formattedPrice: '0',
          priceAmountMicros: 0,
          currencyCode: recurring.currencyCode,
          billingPeriod: 'P2W',
          billingCycleCount: 1,
          recurrenceMode: 2,
        ),
        ...recurring.pricingPhases,
      ],
    );

class _BillingApi implements BillingApiRepository {
  bool contextUnavailable = false;
  int subscriptionRequests = 0;
  int contextRequests = 0;
  BillingSubscription subscription = const BillingSubscription(
    status: 'none',
    hasAccess: false,
  );
  @override
  Future<BillingSubscription> getSubscription(String token) async {
    subscriptionRequests++;
    return subscription;
  }

  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async {
    contextRequests++;
    if (contextUnavailable) throw const PlayBillingException('unavailable');
    return BillingPurchaseContext(
      obfuscatedAccountId: BillingStore.current == BillingStore.appStore
          ? '724b2228-6ac6-4b6c-8e98-5f34b941e6fd'
          : 'opaque-owner',
      purchaseAllowed: true,
    );
  }

  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) async => BillingVerification(
    purchaseStatus: 'verified',
    subscription: subscription,
  );
}
