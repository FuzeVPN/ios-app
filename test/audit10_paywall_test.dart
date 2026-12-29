import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';

import 'support/audit5_comptes_harness.dart';
import 'support/audit6_achats_harness.dart';
import 'support/interface_harness.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _launch(
  WidgetTester t,
  VpnAppController c, {
  double scale = 1,
}) async {
  usePhone(t, phoneSe, textScale: scale);
  addTearDown(c.dispose);
  await c.initialize();
  await t.pump();
  await t.pumpWidget(FuzeVpnApp(controller: c, autoInitialize: false));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String k) async {
  await t.ensureVisible(_key(k));
  await t.pumpAndSettle();
  await t.tap(_key(k));
  await t.pumpAndSettle();
}

String _copy(WidgetTester t, String k) =>
    t.element(find.byType(Scaffold).last).copy(k);

class _ManageShop extends LaunchCheckGateway {
  bool fails = false;
  bool locked = false;
  final delay = Completer<void>();

  @override
  Future<void> openSubscriptionManagement() async {
    managementOpened++;
    if (locked) throw const PlayBillingException('busy');
    if (fails) throw const PlayBillingException('unavailable');
    locked = true;
    await delay.future;
    locked = false;
  }
}

void main() {
  setUpAll(loadAppFonts);
  for (final twice in [false, true]) {
    testWidgets('audit10 paywall retour unique après ouverture twice=$twice', (
      t,
    ) async {
      final h = PurchaseHarness();
      await _launch(t, h.controller);
      await t.ensureVisible(_key('welcome-start'));
      await t.pumpAndSettle();
      final start = t.getCenter(_key('welcome-start'));
      await t.tapAt(start);
      if (twice) await t.tapAt(start);
      await t.pumpAndSettle();
      expect(_key('subscription-plan-monthly'), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(_key('welcome-start'), findsOneWidget);
    }, variant: iosOnly);
  }

  for (final path in ['welcome', 'paywall', 'account']) {
    for (final outcome in ['ok', 'error', 'twice']) {
      testWidgets('audit10 paywall gestion $path $outcome', (t) async {
        final shop = _ManageShop()..owned = [paidReceipt];
        final h = path == 'account'
            ? AccountsHarness.registered(shop: shop)
            : AccountsHarness(shop: shop);
        final manage = switch (path) {
          'welcome' => 'welcome-manage-subscription',
          'paywall' => 'subscription-paywall-manage',
          _ => 'subscription-manage',
        };
        if (path == 'account') {
          h.server.subscription = activeSubscription;
          shop.owned = [storePurchase('22')];
        } else {
          h.server.down['guest-restore'] = refusal(
            409,
            'app_store_account_mismatch',
          );
        }
        await _launch(t, h.controller);
        if (path == 'account') {
          await t.tap(find.byIcon(Icons.person_outline).last);
          await t.pumpAndSettle();
          await scrollToSee(t, _key(manage));
        } else {
          if (path == 'paywall') await _tap(t, 'welcome-start');
          final restore = path == 'welcome'
              ? 'welcome-restore'
              : 'subscription-selection-restore';
          await _tap(t, restore);
          expect(h.controller.canManageUnlinkedGuestReceipt, isFalse);
          expect(h.controller.canRestoreWithFreshGuestCredential, isTrue);
          expect(_key(manage), findsNothing);
          await _tap(t, restore);
          expect(h.server.count('guest-restore'), 2);
          expect(h.server.credentials.toSet(), hasLength(2));
          expect(h.controller.canManageUnlinkedGuestReceipt, isTrue);
        }
        shop.fails = outcome == 'error';
        await t.ensureVisible(_key(manage));
        await t.pumpAndSettle();
        await t.tap(_key(manage));
        if (outcome == 'twice') await t.tap(_key(manage));
        await t.pumpAndSettle();
        shop.delay.complete();
        await t.pumpAndSettle();
        final error = find
            .text(_copy(t, 'billing.managementError'))
            .evaluate()
            .length;
        final canRetry = _key(manage).evaluate().length;
        expect(
          [shop.managementOpened, error, canRetry],
          [1, outcome == 'error' ? 1 : 0, 1],
          reason:
              'ouvertures, erreur affichée, possibilité de revenir à la gestion',
        );
      }, variant: iosOnly);
    }
  }

  for (final before in ['welcome', 'account', 'paywall']) {
    for (final scale in [1.0, 2.35]) {
      testWidgets(
        'audit10 paywall résultat restauration visible $before $scale',
        (t) async {
          final h = before == 'account'
              ? PurchaseHarness.registered()
              : PurchaseHarness();
          await _launch(t, h.controller, scale: scale);
          if (before == 'paywall') await _tap(t, 'welcome-start');
          final restore = switch (before) {
            'paywall' => 'subscription-selection-restore',
            'welcome' => 'welcome-restore',
            _ => 'subscription-restore',
          };
          if (before == 'account') {
            await t.tap(find.byIcon(Icons.person_outline).last);
            await t.pumpAndSettle();
            await scrollToSee(t, _key(restore));
          }
          h.shop.syncFailure = 'network';
          await _tap(t, restore);
          final message =
              h.controller.guestMessageKey ?? h.controller.billing.messageKey!;
          expect(
            message,
            isIn([
              'billing.restoreError',
              'guest.networkOffline',
              'network.offline',
            ]),
          );
          final text = find.text(_copy(t, message));
          expect(text, findsOneWidget);
          final rect = t.getRect(text);
          expect(
            rect.top >= 20 && rect.bottom <= 667,
            isTrue,
            reason: 'message $rect, écran y=20..667',
          );
        },
        variant: iosOnly,
      );
    }
  }

  for (final changed in [false, true]) {
    testWidgets(
      'audit10 paywall avis offre à jour après nouveau choix changed=$changed',
      (t) async {
        final h = PurchaseHarness();
        await _launch(t, h.controller);
        await _tap(t, 'welcome-start');
        await _tap(t, 'subscription-plan-monthly');
        if (changed) {
          h.shop.plans = [
            storePlan('monthly', trial: true),
            storePlan('yearly'),
          ];
          await _tap(t, 'subscription-continue');
          expect(h.shop.launches, 0);
          expect(find.text(_copy(t, 'billing.offerChanged')), findsOneWidget);
        }
        await _tap(t, 'subscription-plan-yearly');
        expect(
          t.widget<FilledButton>(_key('subscription-continue')).enabled,
          isTrue,
        );
        expect(find.text(_copy(t, 'billing.offerChanged')), findsNothing);
      },
      variant: iosOnly,
    );
  }

  for (final paid in [true, false]) {
    testWidgets(
      'audit10 paywall état du paiement après retour sans droit VPN paid=$paid',
      (t) async {
        final h = PurchaseHarness();
        await _launch(t, h.controller);
        await _tap(t, 'welcome-start');
        await _tap(t, 'subscription-plan-monthly');
        h.shop.sheetAnswer = 'pending';
        await _tap(t, 'subscription-continue');
        await t.tap(find.byType(BackButton));
        await t.pumpAndSettle();
        expect(_key('welcome-start'), findsOneWidget);
        expect(find.text(_copy(t, 'billing.pending')), findsOneWidget);
        if (paid) {
          h.server.down['me'] = networkDown;
          final receipt = h.payGuest();
          h.shop.emit(
            PlayBillingEvent(type: 'purchases', purchases: [receipt]),
          );
          await t.pumpAndSettle();
          expect(h.controller.billing.subscription?.hasAccess, isTrue);
          expect(h.controller.profile?.canUseVpn, isFalse);
        }
        final keys = [
          'billing.pending',
          'billing.active',
          'billing.success',
          'billing.checkingAccess',
          'guest.serviceUnavailable',
          'billing.refresh',
        ];
        final found = keys
            .where((key) => find.text(_copy(t, key)).evaluate().isNotEmpty)
            .toList();
        expect(
          found,
          isNotEmpty,
          reason:
              'état de l’achat ou moyen de relire le profil. Vue = ${t.widgetList<Text>(find.byType(Text)).map((w) => w.data).join(" | ")}',
        );
      },
      variant: iosOnly,
    );
  }

  for (final twice in [false, true]) {
    for (final available in [true, false]) {
      testWidgets(
        'audit10 paywall actualisation accès twice=$twice available=$available',
        (t) async {
          final h = PurchaseHarness();
          await _launch(t, h.controller);
          await _tap(t, 'welcome-start');
          await _tap(t, 'subscription-plan-monthly');
          h.shop.sheetAnswer = 'pending';
          await _tap(t, 'subscription-continue');
          h.server.down['me'] = networkDown;
          final receipt = h.payGuest();
          h.shop.emit(
            PlayBillingEvent(type: 'purchases', purchases: [receipt]),
          );
          await t.pumpAndSettle();
          expect(h.controller.billing.subscription?.hasAccess, isTrue);
          expect(h.controller.profile?.canUseVpn, isFalse);
          h.server.latency = const Duration(milliseconds: 300);
          if (available) h.server.down.remove('me');
          final refresh = _key('subscription-access-refresh');
          await t.ensureVisible(refresh);
          await t.pumpAndSettle();
          final me = h.server.count('me'), context = h.server.count('context');
          await t.tap(refresh);
          await t.pump(const Duration(milliseconds: 100));
          if (twice) await t.tap(refresh);
          for (var i = 0; i < 50; i++) {
            await t.pump(const Duration(milliseconds: 100));
          }
          await t.pumpAndSettle();
          expect(h.controller.profile?.canUseVpn, available);
          expect(
            [h.server.count('me') - me, h.server.count('context') - context],
            [1, available ? 0 : 1],
            reason: 'appels profil, contexte',
          );
        },
        variant: iosOnly,
      );
    }
  }
  for (final anonymous in [false, true]) {
    testWidgets(
      'audit10 paywall vérification énoncée une fois anonymous=$anonymous',
      (t) async {
        final h = anonymous ? PurchaseHarness() : PurchaseHarness.registered();
        await _launch(t, h.controller);
        if (anonymous) {
          await _tap(t, 'welcome-start');
        } else {
          await t.tap(find.byIcon(Icons.person_outline).last);
          await t.pumpAndSettle();
          await scrollToSee(t, _key('subscription-open'));
          await _tap(t, 'subscription-open');
        }
        final restore = _key('subscription-selection-restore');
        await t.ensureVisible(restore);
        await t.pumpAndSettle();
        final gate = h.shop.syncGate = Completer<void>();
        await t.tap(restore);
        await t.pump();
        await t.pump(const Duration(milliseconds: 250));
        expect(h.shop.reads.where((e) => e == 'sync').length, 1);
        final messages = [
          'billing.verifying',
          'billing.restoring',
        ].map((k) => _copy(t, k)).toList();
        final count = messages.fold<int>(
          0,
          (n, text) => n + find.text(text).evaluate().length,
        );
        final live = announced(
          t,
        ).where((label) => messages.contains(label)).toList();
        gate.complete();
        await t.pumpAndSettle();
        expect(
          count,
          1,
          reason: 'annonces identiques du même traitement $live',
        );
      },
      variant: iosOnly,
    );
  }

  for (final pendingSheet in [false, true]) {
    testWidgets(
      'audit10 paywall catalogue lent après achat confirmé pendingSheet=$pendingSheet',
      (t) async {
        final h = PurchaseHarness();
        await _launch(t, h.controller);
        await _tap(t, 'welcome-start');
        await _tap(t, 'subscription-plan-monthly');
        if (!pendingSheet) h.shop.sheetAnswer = 'pending';
        final buy = _key('subscription-continue');
        await t.ensureVisible(buy);
        await t.pumpAndSettle();
        await t.tap(buy);
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        expect(h.shop.launches, 1);
        h.server.down['me'] = networkDown;
        final receipt = h.payGuest();
        h.shop.emit(PlayBillingEvent(type: 'purchases', purchases: [receipt]));
        await t.pumpAndSettle();
        expect(h.controller.billing.subscription?.hasAccess, isTrue);
        expect(h.controller.profile?.canUseVpn, isFalse);
        expect(h.controller.billing.awaitingPaymentDecision, pendingSheet);
        final refresh = _key('subscription-access-refresh');
        expect(t.widget<ButtonStyleButton>(refresh).enabled, isTrue);
        await t.tap(find.byType(BackButton));
        await t.pumpAndSettle();
        final gate = h.shop.catalogueGate = Completer<void>();
        final open = _key('welcome-start');
        await t.ensureVisible(open);
        await t.pumpAndSettle();
        await t.tap(open);
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 500));
        }
        final enabled = t.widget<ButtonStyleButton>(refresh).enabled;
        final loading = h.controller.billing.isLoadingCatalog;
        expect(h.controller.profile?.canUseVpn, isFalse);
        h.server.down.remove('me');
        final before = h.server.count('me');
        await t.ensureVisible(refresh);
        await t.pump();
        await t.tap(refresh);
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        final observation = [
          enabled,
          h.server.count('me') > before,
          h.controller.canShowHome,
        ];
        gate.complete();
        if (pendingSheet) h.shop.answer('cancelled');
        await t.pumpAndSettle();
        expect(
          observation,
          [true, true, true],
          reason:
              'chargement du catalogue=$loading. action, requête /me, accès à l’accueil après 5 secondes',
        );
      },
      variant: iosOnly,
    );
  }
}
