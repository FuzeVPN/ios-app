import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/play_billing_bridge.dart';

import 'support/audit5_comptes_harness.dart';
import 'support/audit6_achats_harness.dart';
import 'support/storekit_projection.dart';

final _projected = (jsonDecode(projectionStoreKit) as Map<String, Object?>)
    .cast<String, Map<String, Object?>>();
List<PlayPurchase> _rows(String fixture, String field) {
  final value = _projected[fixture]![field];
  if (value is Map<String, Object?>) expect(value['complete'], isFalse);
  final rows = value is Map<String, Object?> ? value['purchases'] : value;
  return (rows as List<Object?>)
      .cast<Map<String, Object?>>()
      .map(
        (row) => PlayPurchase.fromJson(row, unfinishedOnly: field == 'queue'),
      )
      .toList();
}

class _PaidServer extends AccountsServer {
  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async =>
      const BillingPurchaseContext(
        obfuscatedAccountId: paidOwner,
        purchaseAllowed: false,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final known in [true, false]) {
    test(
      'audit10 storekit old expired renewal after pending known=$known',
      () async {
        final h = PurchaseHarness.registered();
        addTearDown(h.dispose);
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        h.shop.unfinishedUnreadable = !known;
        h.server.down['verify'] = refusal(503, 'app_store_unavailable');
        h.shop.unfinished = _rows('verified', 'queue');
        // When the first read fails, 51 is only discovered via Transaction.updates.
        await h.start();
        expect(h.server.count('verify'), known ? 1 : 0);
        h.server.down.remove('verify');
        final b = h.controller.billing;
        await b.loadPlans();
        expect(b.purchaseAllowed, true);
        h.shop.sheetAnswer = _projected['noneEvent']!['type'] as String;
        await b.purchase(b.plans.first);
        await pumpEventQueue();
        expect(b.awaitingPaymentDecision, true);
        expect(b.approvalAsked, true);
        h.server.verification = const BillingVerification(
          purchaseStatus: 'verified',
          subscription: noSubscription,
        );
        h.shop.unfinishedUnreadable = false;
        h.shop.emit(
          PlayBillingEvent(
            type: _projected['expiredEvent']!['type'] as String,
            purchases: _rows('expiredEvent', 'purchases'),
          ),
        );
        await pumpEventQueue();
        expect(b.subscription?.hasAccess, false);
        expect(h.server.count('verify'), known ? 2 : 1);
        final blocked = b.awaitingPaymentDecision;
        final asked = b.approvalAsked;
        final message = b.messageKey;
        h.server.down['deletion'] = refusal(401, 'invalid_current_password');
        final error = await h.controller.requestAccountDeletion(
          h.controller.sessionIdentity!,
          password: 'synthetic-only',
        );
        expect(
          [
            blocked,
            asked,
            message,
            h.server.count('deletion'),
            error?.messageKey,
          ],
          [true, true, 'billing.pending', 0, 'account.deletionPaymentPending'],
        );
      },
    );
  }
  for (final second in ['verified', 'unverified', 'empty', 'error']) {
    test(
      'audit10 storekit old unpaid verification then second queue=$second',
      () async {
        final h = PurchaseHarness();
        addTearDown(h.dispose);
        await h.start();
        await h.leaveCheckout();
        h.server.down['verify'] = refusal(503, 'app_store_unavailable');
        h.shop.owned = _rows('verified', 'owned');
        h.shop.unfinished = _rows('verified', 'queue');
        await h.away();
        expect(h.userId, 'guest-1');
        // Both the active foreign receipt and the previous period reach the server.
        expect(h.server.count('verify'), 2);
        expect(h.controller.billing.holdsOnlyForeignReceipts, false);
        if (second == 'error') {
          h.shop.unfinishedUnreadable = true;
        } else {
          h.shop.owned = _rows(second, 'owned');
          h.shop.unfinished = _rows(second, 'queue');
          if (_projected[second]!['owned'] is Map<String, Object?>) {
            h.shop.readFailure = IncompleteStoreKitInventory(h.shop.owned);
          }
          h.shop.unfinishedIncomplete =
              _projected[second]!['queue'] is Map<String, Object?>;
        }
        await h.controller.restoreGuestPurchases();
        await pumpEventQueue();
        expect(h.server.count('guest-restore'), 0);
        if (second == 'empty') h.server.down.clear();
        await h.controller.restoreWithFreshGuestCredential();
        await pumpEventQueue();
        expect([
          h.userId,
          h.server.count('guest-restore'),
          h.store.causes.length,
        ], second == 'empty' ? ['guest-paid', 1, 1] : ['guest-1', 0, 0]);
      },
    );
  }
  for (final fixture in ['seenAck', 'unverifiedAck']) {
    test(
      'audit10 storekit verified queue after owned receipt $fixture',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        const methods = MethodChannel('com.fuzevpn/billing');
        const events = EventChannel('com.fuzevpn/billing/events');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final finishes = <String>[];
        final queries = <String>[];
        messenger.setMockMethodCallHandler(methods, (call) async {
          queries.add(call.method);
          switch (call.method) {
            case 'queryOwnedPurchases':
              return _projected[fixture]!['owned'];
            case 'queryUnfinishedPurchases':
              return _projected[fixture]!['queue'];
            case 'finishTransaction':
              final args = call.arguments as Map<Object?, Object?>;
              finishes.add(args['purchaseToken']! as String);
          }
          return null;
        });
        messenger.setMockStreamHandler(
          events,
          MockStreamHandler.inline(onListen: (_, sink) {}),
        );
        final account = BillingAccount(
          userId: 'fixture',
          accessToken: 'token',
          scope: Object(),
        );
        final api = _PaidServer();
        final b = BillingController(
          gateway: NativePlayBillingGateway(appStoreEnabled: true),
          api: api,
          currentAccount: () => account,
        );
        addTearDown(() {
          b.dispose();
          messenger.setMockMethodCallHandler(methods, null);
          messenger.setMockStreamHandler(events, null);
          debugDefaultTargetPlatformOverride = null;
        });
        await b.restorePurchases();
        await pumpEventQueue();
        expect(
          queries,
          containsAllInOrder([
            'queryOwnedPurchases',
            'queryUnfinishedPurchases',
          ]),
        );
        expect(api.count('verify'), 1);
        expect(b.subscription?.hasAccess, true);
        expect(finishes, ['jws-paid']);
      },
    );
  }
}
