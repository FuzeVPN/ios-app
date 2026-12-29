import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/play_billing_bridge.dart';

import 'support/billing_ui_controller.dart';

const owner = '724b2228-6ac6-4b6c-8e98-5f34b941e6fd';
const monthly = {
  'productId': 'premium',
  'basePlanId': 'monthly',
  'offerToken': 'com.fuzevpn.premium.month',
  'formattedPrice': '4,99 €',
  'priceAmountMicros': 4990000,
  'currencyCode': 'EUR',
  'billingPeriod': 'P1M',
};
Map<String, Object> receipt(String id) => {
  'productId': 'premium',
  'transactionId': id,
  'purchaseToken': 'synthetic.$id.proof',
  'state': 'purchased',
  'obfuscatedAccountId': owner,
  'acknowledged': false,
  'suspended': false,
};

class _Api implements BillingApiRepository {
  final checked = <String>[];
  final gate = Completer<void>();
  String? waitFor;
  bool pending = false;
  var current = const BillingSubscription(status: 'inactive', hasAccess: false);
  @override
  Future<BillingSubscription> getSubscription(String token) async => current;
  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async =>
      BillingPurchaseContext(
        obfuscatedAccountId: owner,
        purchaseAllowed: !current.hasAccess,
      );
  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) async {
    final id = purchaseToken.split('.')[1];
    checked.add(id);
    if (id == waitFor) await gate.future;
    if (id == '102') {
      current = const BillingSubscription(
        status: 'active',
        hasAccess: true,
        provider: 'app_store',
      );
    }
    return BillingVerification(
      purchaseStatus: pending ? 'pending' : 'verified',
      subscription: current,
    );
  }
}

class _Channel {
  static const methods = MethodChannel('com.fuzevpn/billing');
  static const events = EventChannel('com.fuzevpn/billing/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MockStreamHandlerEventSink stream;
  final api = _Api();
  final inventory = Completer<void>();
  final finished = <String>[];
  final unfinished = <Map<String, Object>>[];
  late BillingController billing;
  BillingAccount? account;
  bool waitForInventory = false;
  bool inventoryStarted = false;
  bool failFirstQueue = false;

  void open() {
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'queryPremiumPlans':
          return [monthly];
        case 'queryOwnedPurchases':
          inventoryStarted = true;
          if (waitForInventory) await inventory.future;
          return [];
        case 'queryUnfinishedPurchases':
          if (failFirstQueue) {
            failFirstQueue = false;
            throw PlatformException(code: 'network');
          }
          return unfinished;
        case 'finishTransaction':
          finished.add(
            ((call.arguments as Map)['purchaseToken'] as String).split('.')[1],
          );
          return null;
        default:
          return null;
      }
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          stream = sink;
        },
      ),
    );
    billing = BillingController(
      gateway: NativePlayBillingGateway(appStoreEnabled: true),
      api: api,
      currentAccount: () => account,
      autoRestore: true,
    );
    addTearDown(() {
      billing.dispose();
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockStreamHandler(events, null);
    });
  }

  void login() {
    account = BillingAccount(
      userId: 'account',
      accessToken: 'local',
      scope: Object(),
    );
    billing.syncAccount();
  }

  void update(String id) => stream.success({
    'type': 'purchases',
    'purchases': [receipt(id)],
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final iOS = TargetPlatformVariant.only(TargetPlatform.iOS);
  for (final manual in [false, true]) {
    for (final lateEvent in [false, true]) {
      testWidgets(
        'audit9 storekit deferred approval manual=$manual lateEvent=$lateEvent',
        (tester) async {
          final h = _Channel()..open();
          await tester.pump();
          // A timeout on the previous queue read kept 101 open.
          h.failFirstQueue = true;
          h.login();
          await tester.pump();
          final b = h.billing;
          await b.loadPlans();
          await b.purchase(b.plans.single);
          h.stream.success({'type': 'pending', 'obfuscatedAccountId': owner});
          await tester.pump();
          expect(b.awaitingPaymentDecision, isTrue);
          // The current-entitlements read is empty. The approval is now
          // visible in Transaction.unfinished, followed by an older period.
          h.unfinished.addAll([receipt('102'), receipt('101')]);
          h.api.waitFor = lateEvent ? '101' : '102';
          final restore = manual
              ? b.restorePurchases(userInitiated: true)
              : b.onAppResumed();
          await tester.pump();
          expect(h.api.checked, lateEvent ? ['102', '101'] : ['102']);
          // The same approved transaction now arrives via Transaction.updates.
          h.update('102');
          await tester.pump();
          h.api.gate.complete();
          await restore;
          await tester.pump();
          expect(h.api.checked, ['102', '101']);
          expect(h.finished, ['102', '101']);
          expect(b.subscription?.hasAccess, isTrue);
          await tester.pumpWidget(
            MaterialApp(
              locale: const Locale('fr'),
              supportedLocales: AppLanguages.supportedLocales,
              localizationsDelegates: AppLocalizationDelegates.all,
              theme: FuzeVpnTheme.light(),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SubscriptionCard(
                    appController: BillingUiController(b, canUseVpn: true),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Votre accès Premium est actif'), findsOneWidget);
          final visible = tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data)
              .toList();
          expect(
            [
              b.awaitingPaymentDecision,
              b.approvalAsked,
              b.hasUnsettledPurchase,
              b.messageKey,
            ],
            [false, false, false, 'billing.success'],
            reason: 'Visible text: $visible',
          );
        },
        variant: iOS,
      );
    }
  }
  for (final launchUpdate in [false, true]) {
    testWidgets(
      'audit9 storekit old unfinished transaction at startup launchUpdate=$launchUpdate',
      (tester) async {
        final h = _Channel()..open();
        await tester.pump();
        h.api.pending = true;
        h.waitForInventory = true;
        h.unfinished.add(receipt('101'));
        h.login();
        await tester.pump();
        expect(h.inventoryStarted, isTrue);
        if (launchUpdate) h.update('101');
        await tester.pump();
        h.inventory.complete();
        await tester.pump();
        final b = h.billing;
        expect(b.isBusy, isFalse);
        expect(h.api.checked, ['101']);
        expect(h.finished, isEmpty);
        expect(b.subscription?.hasAccess, isFalse);
        expect(
          [b.hasUnsettledPurchase, b.purchaseAllowed],
          [false, true],
          reason: b.messageKey,
        );
      },
      variant: iOS,
    );
  }
}
