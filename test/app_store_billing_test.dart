import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/play_billing_bridge.dart';

const _owner = '724b2228-6ac6-4b6c-8e98-5f34b941e6fd';
const _other = '0b22fdf0-c514-4e51-8ecc-cf2eb98daa87';
const _receipt = <String, Object>{
  'productId': 'premium',
  'transactionId': '12002',
  'purchaseToken': 'header.payload.signature',
  'state': 'purchased',
  'obfuscatedAccountId': _owner,
  'acknowledged': false,
};
final _past = <String, Object>{
  ..._receipt,
  'transactionId': '12001',
  'purchaseToken': 'header.previous.signature',
};
const _offer = <String, Object>{
  'productId': 'premium',
  'basePlanId': 'monthly',
  'offerToken': 'com.fuzevpn.premium.monthly',
  'formattedPrice': '4,99 €',
  'priceAmountMicros': 4990000,
  'currencyCode': 'EUR',
  'billingPeriod': 'P1M',
};
const _active = {
  'status': 'active',
  'provider': 'app_store',
  'has_access': true,
};
const _inactive = {'status': 'inactive', 'has_access': false};

class _Server extends ApiHttpTransport {
  final requests = <ApiHttpRequest>[];
  bool contextAvailable = true;
  String purchaseStatus = 'verified';
  Completer<void>? verification;
  String? verificationError;
  Map<String, Object> subscription = _inactive;
  final verifiedSubscriptions = <String, Map<String, Object>>{};
  Iterable<String> get verifications => requests
      .where((r) => r.uri.path.endsWith('/purchases/verify'))
      .map((r) => (jsonDecode(r.body!) as Map)['purchase_token'] as String);

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    ApiHttpResponse response(int status, Object body) => ApiHttpResponse(
      statusCode: status,
      headers: {'cache-control': 'no-store'},
      body: jsonEncode(body),
    );
    switch (request.uri.path) {
      case '/v1/billing/subscription':
        return response(200, subscription);
      case '/v1/billing/providers/app-store/purchase-context':
        if (!contextAvailable) return response(404, {'error': 'not_found'});
        return response(200, {
          'obfuscated_account_id': _owner,
          'purchase_allowed': true,
        });
      case '/v1/billing/providers/app-store/purchases/verify':
        await verification?.future;
        final error = verificationError;
        if (error != null) return response(409, {'error': error});
        final token = (jsonDecode(request.body!) as Map)['purchase_token'];
        return response(purchaseStatus == 'processing' ? 202 : 200, {
          'purchase_status': purchaseStatus,
          'subscription': purchaseStatus == 'verified'
              ? verifiedSubscriptions[token] ?? _active
              : _inactive,
        });
      case '/v1/auth/guest/app-store/restore':
        return response(201, {
          'identity_kind': 'guest',
          'access_token': 'fixture-token',
          'expires_at': '2099-01-01T00:00:00Z',
          'user_id': 'fixture-guest',
          'purchase_status': 'verified',
          'subscription': _active,
        });
      default:
        throw StateError('unexpected_billing_endpoint');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('com.fuzevpn/billing');
  const events = EventChannel('com.fuzevpn/billing/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MockStreamHandlerEventSink stream;
  late _Server server;
  late ApiClient api;
  late BillingController billing;
  late BillingAccount? account;
  final calls = <MethodCall>[];
  final receipts = <Map<String, Object>>[];
  final unfinished = <Map<String, Object>>[];
  bool failOwnership = false;
  bool failFinish = false;
  String? launchFailure;
  Iterable<String> operations() => calls.map((call) => call.method);
  Iterable<Object?> finishes() => calls
      .where((call) => call.method == 'finishTransaction')
      .map((call) => (call.arguments as Map)['purchaseToken']);

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    calls.clear();
    receipts.clear();
    unfinished.clear();
    failOwnership = false;
    failFinish = false;
    launchFailure = null;
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return switch (call.method) {
        'queryPremiumPlans' => [_offer],
        'launchSubscription' when launchFailure != null =>
          throw PlatformException(code: launchFailure!),
        'queryOwnedPurchases' when failOwnership => throw PlatformException(
          code: 'network',
        ),
        'queryOwnedPurchases' => receipts,
        'queryUnfinishedPurchases' => unfinished,
        'finishTransaction' when failFinish => throw PlatformException(
          code: 'network',
        ),
        _ => null,
      };
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, sink) => stream = sink),
    );
    account = BillingAccount(
      userId: 'fixture-account',
      accessToken: 'fixture-token',
      scope: Object(),
    );
    server = _Server();
    api = ApiClient(transport: server);
    billing = BillingController(
      gateway: NativePlayBillingGateway(),
      api: api,
      currentAccount: () => account,
      processingRetryDelays: const [],
    );
  });

  tearDown(() {
    billing.dispose();
    api.close();
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockStreamHandler(events, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('only canonical app account tokens can authorize checkout', () {
    expect(validBillingAccountId(_owner), isTrue);
    for (final invalid in [_owner.toUpperCase(), 'play-account', '']) {
      expect(validBillingAccountId(invalid), isFalse);
    }
  });

  test('missing Apple context blocks payment without trying Play', () async {
    server.contextAvailable = false;
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    expect(billing.messageKey, 'billing.comingSoon');
    expect(billing.purchaseAllowed, isFalse);
    expect(operations(), isNot(contains('launchSubscription')));
    expect(
      server.requests.any((r) => r.uri.path.contains('google-play')),
      isFalse,
    );
  });

  test(
    'deferred purchase waits for its own receipt and server proof',
    () async {
      await billing.loadPlans();
      await billing.purchase(billing.plans.single);
      expect(calls.last.method, 'launchSubscription');
      expect(calls.last.arguments, containsPair('obfuscatedAccountId', _owner));
      stream.success({'type': 'pending', 'obfuscatedAccountId': _other});
      await pumpEventQueue();
      expect(billing.isBusy, isTrue);
      stream.success({'type': 'pending', 'obfuscatedAccountId': _owner});
      await pumpEventQueue();
      expect(billing.isBusy, isFalse);
      expect(billing.messageKey, 'billing.pending');
      expect(billing.purchaseAllowed, isFalse);
      await billing.onAppResumed();
      expect(billing.hasUnsettledPurchase, isTrue);
      expect(operations(), isNot(contains('syncPurchases')));

      server.verification = Completer<void>();
      stream.success({
        'type': 'purchases',
        'purchases': [_receipt],
      });
      await pumpEventQueue();
      final request = server.requests.last;
      expect(
        request.uri.path,
        '/v1/billing/providers/app-store/purchases/verify',
      );
      expect(request.headers['authorization'], 'Bearer fixture-token');
      expect(jsonDecode(request.body!), {
        'purchase_token': _receipt['purchaseToken'],
      });
      expect(operations(), isNot(contains('finishTransaction')));
      expect(billing.subscription!.hasAccess, isFalse);
      server.verification!.complete();
      await pumpEventQueue();
      expect(calls.last.method, 'finishTransaction');
      expect(calls.last.arguments, {
        'purchaseToken': _receipt['purchaseToken'],
      });
      expect(billing.hasUnsettledPurchase, isFalse);
      expect(billing.subscription!.hasAccess, isTrue);
      expect(billing.canManagePlaySubscription, isTrue);
    },
  );

  test(
    'only explicit restoration synchronizes, before the local read',
    () async {
      await billing.restorePurchases();
      await billing.onAppResumed();
      expect(operations(), isNot(contains('syncPurchases')));
      calls.clear();
      await billing.restorePurchases(userInitiated: true);
      expect(operations(), [
        'syncPurchases',
        'queryOwnedPurchases',
        'queryUnfinishedPurchases',
      ]);
      expect(calls.every((call) => call.arguments == null), isTrue);
    },
  );

  test(
    'anonymous restoration uses the guest route and finishes after adoption',
    () async {
      final restored = account;
      account = null;
      billing.syncAccount();
      receipts.add(_receipt);
      final found = await billing.queryRecoveryPurchases(userInitiated: true);
      expect(operations(), isNot(contains('queryUnfinishedPurchases')));
      expect(
        operations(),
        containsAllInOrder(['syncPurchases', 'queryOwnedPurchases']),
      );
      final result = await api.restoreGuestSession(
        purchaseToken: found.single.purchaseToken,
        guestCredential: 'fixture-guest',
      );
      final request = server.requests.single;
      expect(request.headers, isNot(contains('authorization')));
      expect(jsonDecode(request.body!), {
        'purchase_token': _receipt['purchaseToken'],
        'guest_credential': 'fixture-guest',
      });
      expect(operations(), isNot(contains('finishTransaction')));
      account = restored;
      billing.acceptRecoveredSubscription(
        recovered: result.subscription,
        purchaseStatus: result.purchaseStatus,
        purchase: found.single,
      );
      await pumpEventQueue();
      expect(operations().last, 'finishTransaction');
      expect(billing.subscription?.hasAccess, isTrue);
    },
  );

  test(
    'guest history waits for adoption and a fresh account context',
    () async {
      account = null;
      billing.dispose();
      billing = BillingController(
        gateway: NativePlayBillingGateway(),
        api: api,
        currentAccount: () => account,
        autoRestore: true,
      );
      receipts.add(_receipt);
      unfinished.addAll([_receipt, _past]);
      final found = await billing.queryRecoveryPurchases();
      expect(operations(), isNot(contains('queryUnfinishedPurchases')));
      account = BillingAccount(
        userId: 'fixture-guest',
        accessToken: 'guest-token',
        scope: Object(),
        allowAutoRestore: false,
      );
      billing.acceptRecoveredSubscription(
        recovered: BillingSubscription.fromJson(_active),
        purchaseStatus: 'verified',
        purchase: found.single,
      );
      await pumpEventQueue();
      expect(server.requests.first.uri.path, endsWith('/purchase-context'));
      expect(server.verifications, [_past['purchaseToken']]);
      expect(finishes(), [_receipt['purchaseToken'], _past['purchaseToken']]);
      expect(billing.messageKey, 'billing.restored');
    },
  );

  test(
    'login replays earlier periods and deduplicates re-signed renewals',
    () async {
      final restored = account;
      account = null;
      billing.dispose();
      billing = BillingController(
        gateway: NativePlayBillingGateway(),
        api: api,
        currentAccount: () => account,
        autoRestore: true,
      );
      await pumpEventQueue();
      expect(operations(), isNot(contains('queryUnfinishedPurchases')));
      receipts.add(_receipt);
      unfinished.addAll([
        _past,
        {..._past, 'purchaseToken': 'header.previous.resigned'},
        {..._receipt, 'purchaseToken': 'header.renewal.resigned'},
      ]);
      account = restored;
      billing.syncAccount();
      await pumpEventQueue();
      expect(operations(), isNot(contains('syncPurchases')));
      expect(server.verifications, [
        _receipt['purchaseToken'],
        _past['purchaseToken'],
      ]);
      expect(finishes(), server.verifications);
      expect(billing.subscription?.hasAccess, isTrue);
      expect(billing.messageKey, 'billing.restored');
    },
  );

  test(
    'expired unfinished evidence is verified without blocking checkout',
    () async {
      unfinished.addAll([
        {..._past, 'obfuscatedAccountId': _other},
        {..._past}..remove('obfuscatedAccountId'),
        {..._past, 'acknowledged': true},
        _past,
      ]);
      server.verifiedSubscriptions[_past['purchaseToken']! as String] =
          _inactive;
      server.verification = Completer<void>();
      final restore = billing.restorePurchases();
      await pumpEventQueue();
      expect(server.verifications, [_past['purchaseToken']]);
      expect(finishes(), isEmpty);
      expect(billing.subscription?.hasAccess, isFalse);
      server.verification!.complete();
      await restore;
      expect(finishes(), [_past['purchaseToken']]);
      expect(billing.subscription?.hasAccess, isFalse);
      expect(billing.purchaseAllowed, isTrue);
      expect(billing.playCheckoutBlocked, isFalse);
      expect(billing.hasUnsettledPurchase, isFalse);
    },
  );

  test(
    'an ownership lookup failure does not hide unfinished periods',
    () async {
      failOwnership = true;
      unfinished.add(_past);
      await billing.restorePurchases();
      expect(server.verifications, [_past['purchaseToken']]);
      expect(finishes(), [_past['purchaseToken']]);
      expect(billing.messageKey, 'billing.restoreError');
      expect(billing.isBusy, isFalse);
    },
  );

  test(
    'a deferred approval joins the unfinished verification in flight',
    () async {
      await billing.loadPlans();
      await billing.purchase(billing.plans.single);
      stream.success({'type': 'pending', 'obfuscatedAccountId': _owner});
      await pumpEventQueue();

      // The approval arrives after the entitlement read, while the independent
      // unfinished queue already has its signed proof.
      unfinished.add(_receipt);
      server.verification = Completer<void>();
      final restore = billing.onAppResumed();
      await pumpEventQueue();
      expect(server.verifications, [_receipt['purchaseToken']]);
      stream.success({
        'type': 'purchases',
        'purchases': [
          {..._receipt, 'purchaseToken': 'header.approval.resigned'},
        ],
      });
      await pumpEventQueue();
      expect(finishes(), isEmpty);
      expect(billing.hasUnsettledPurchase, isTrue);
      expect(billing.subscription?.hasAccess, isFalse);
      server.verification!.complete();
      await restore;
      expect(server.verifications, [_receipt['purchaseToken']]);
      expect(finishes(), server.verifications);
      expect(billing.subscription?.hasAccess, isTrue);
      expect(billing.hasUnsettledPurchase, isFalse);
      expect(billing.messageKey, 'billing.success');
    },
  );

  test('an old unfinished period cannot clear a deferred checkout', () async {
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    stream.success({'type': 'pending', 'obfuscatedAccountId': _owner});
    await pumpEventQueue();
    unfinished.add(_past);
    server.verifiedSubscriptions[_past['purchaseToken']! as String] = _inactive;
    await billing.onAppResumed();
    expect(finishes(), [_past['purchaseToken']]);
    expect(billing.subscription?.hasAccess, isFalse);
    expect(billing.hasUnsettledPurchase, isTrue);
    expect(billing.messageKey, 'billing.pending');
  });

  test('an update during replay does not verify or finish twice', () async {
    unfinished.add(_past);
    server.verification = Completer<void>();
    final restore = billing.restorePurchases();
    await pumpEventQueue();
    expect(server.verifications, [_past['purchaseToken']]);
    stream.success({
      'type': 'purchases',
      'purchases': [
        {..._past, 'purchaseToken': 'header.previous.resigned'},
        _receipt,
      ],
    });
    await pumpEventQueue();
    expect(finishes(), isEmpty);
    server.verification!.complete();
    await restore;
    await pumpEventQueue();
    expect(server.verifications, [
      _past['purchaseToken'],
      _receipt['purchaseToken'],
    ]);
    expect(finishes(), server.verifications);
    expect(billing.messageKey, 'billing.success');
  });

  test('changing accounts during replay discards unfinished work', () async {
    unfinished.addAll([_past, _receipt]);
    server.verification = Completer<void>();
    final restore = billing.restorePurchases();
    await pumpEventQueue();
    expect(server.verifications, [_past['purchaseToken']]);
    account = BillingAccount(
      userId: 'another-account',
      accessToken: 'replacement-token',
      scope: Object(),
    );
    billing.syncAccount();
    server.verification!.complete();
    await restore;
    expect(server.verifications, [_past['purchaseToken']]);
    expect(finishes(), isEmpty);
    expect(billing.subscription, isNull);
  });

  test('a failed finish can retry during a later silent restore', () async {
    unfinished.add(_past);
    failFinish = true;
    await billing.restorePurchases();
    await pumpEventQueue();
    expect(finishes(), [_past['purchaseToken']]);
    failFinish = false;
    await billing.onAppResumed();
    expect(finishes(), [_past['purchaseToken'], _past['purchaseToken']]);
    expect(server.verifications, finishes());
  });

  for (final status in ['processing', 'pending']) {
    test(
      'an unfinished $status receipt stays open until verification',
      () async {
        server.purchaseStatus = status;
        unfinished.add(_past);
        await billing.restorePurchases();
        expect(server.verifications, [_past['purchaseToken']]);
        expect(finishes(), isEmpty);
        expect(billing.subscription?.hasAccess, isFalse);
        expect(billing.playCheckoutBlocked, isFalse);
        server.purchaseStatus = 'verified';
        await billing.restorePurchases();
        expect(finishes(), [_past['purchaseToken']]);
      },
    );

    test('a $status verification never finishes the transaction', () async {
      server.purchaseStatus = status;
      receipts.add(_receipt);
      await billing.restorePurchases();
      expect(operations(), isNot(contains('finishTransaction')));
      expect(billing.hasUnsettledPurchase, isTrue);
      expect(billing.subscription!.hasAccess, isFalse);
    });
  }

  test('a foreign subscription can only be managed', () async {
    receipts.add({..._receipt, 'obfuscatedAccountId': _other});
    await billing.restorePurchases();
    expect(billing.playCheckoutBlock, PlayCheckoutBlock.existingReceipt);
    expect(billing.canManagePlaySubscription, isTrue);
    expect(server.requests.any((r) => r.method == 'POST'), isFalse);
    expect(operations(), isNot(contains('finishTransaction')));
  });

  // AUDIT-IOS-4 11: an offer code redeemed in the App Store yields a purchase
  // without an account token. It is never verified or finished for this
  // account; the checkout refusal it causes is explained and can be managed.
  // Family-shared subscriptions never reach Flutter (StoreReceipt.isEvidence).
  test('a tokenless purchase is explained, never verified', () async {
    final tokenless = Map<String, Object>.of(_receipt)
      ..remove('obfuscatedAccountId');
    await billing.loadPlans();
    stream.success({
      'type': 'purchases',
      'purchases': [tokenless],
    });
    await pumpEventQueue();
    expect(server.verifications, isEmpty);
    receipts.add(tokenless);
    await billing.restorePurchases(userInitiated: true);
    expect(server.verifications, isEmpty);
    expect(finishes(), isEmpty);
    expect(billing.messageKey, BillingController.playExistingReceiptMessageKey);
    expect(billing.playCheckoutBlock, PlayCheckoutBlock.existingReceipt);
    expect(billing.purchaseAllowed, isFalse);
    expect(billing.canManagePlaySubscription, isTrue);
    expect(billing.hasUnsettledPurchase, isFalse);
  });

  test('only a local store hold opens StoreKit management', () async {
    for (final provider in ['app_store', 'google_play', 'sumup']) {
      server.subscription = {
        ..._inactive,
        'provider': provider,
        'status': 'past_due',
      };
      await billing.refreshSubscription();
      expect(billing.canManagePlaySubscription, provider == 'app_store');
    }
  });

  // AUDIT-IOS-2 07: an active chain of another FuzeVPN account blocks the
  // checkout with an explanation, without a misleading restore.
  test('an active subscription of another account refuses checkout', () async {
    await billing.loadPlans();
    launchFailure = 'account_mismatch';
    calls.clear();
    await billing.purchase(billing.plans.single);
    expect(operations(), ['launchSubscription']);
    expect(billing.messageKey, BillingController.playExistingReceiptMessageKey);
    expect(billing.playCheckoutBlock, PlayCheckoutBlock.existingReceipt);
    expect(billing.purchaseAllowed, isFalse);
    expect(billing.canManagePlaySubscription, isTrue);
    expect(billing.isBusy, isFalse);
  });

  // AUDIT-IOS-2 07: a chain the server binds to another account is explained
  // and can be managed; it is neither finished nor shown as pending.
  test('a server account mismatch explains the block', () async {
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    server.verificationError = 'app_store_account_mismatch';
    stream.success({
      'type': 'purchases',
      'purchases': [_receipt],
    });
    await pumpEventQueue();
    expect(server.verifications, [_receipt['purchaseToken']]);
    expect(finishes(), isEmpty);
    expect(billing.messageKey, BillingController.playExistingReceiptMessageKey);
    expect(billing.hasUnsettledPurchase, isFalse);
    expect(billing.playCheckoutBlock, PlayCheckoutBlock.existingReceipt);
    expect(billing.canManagePlaySubscription, isTrue);
    expect(billing.purchaseAllowed, isFalse);
    await billing.refreshSubscriptionIfStale();
    expect(
      billing.playCheckoutBlockedMessageKey,
      BillingController.playExistingReceiptMessageKey,
    );

    // Another 409 keeps the retryable verification error.
    server.verificationError = 'app_store_purchase_unsupported';
    receipts.add(_receipt);
    await billing.restorePurchases();
    expect(billing.messageKey, 'billing.verificationError');
    expect(billing.hasUnsettledPurchase, isTrue);
    expect(finishes(), isEmpty);
  });

  // AUDIT-IOS-3 08: the server refuses only local Xcode test transactions.
  // The refusal is final and explained: the transaction is neither finished
  // nor left as a pending payment, and a restore sends it again.
  test('a refused test purchase is explained, never pending', () async {
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    server.verificationError = 'app_store_test_purchase_not_allowed';
    stream.success({
      'type': 'purchases',
      'purchases': [_receipt],
    });
    await pumpEventQueue();
    expect(server.verifications, [_receipt['purchaseToken']]);
    expect(finishes(), isEmpty);
    expect(
      billing.messageKey,
      BillingController.testPurchaseRejectedMessageKey,
    );
    expect(billing.hasUnsettledPurchase, isFalse);
    expect(billing.subscription?.hasAccess, isNot(isTrue));
    expect(billing.playCheckoutBlock, PlayCheckoutBlock.existingReceipt);
    expect(billing.canManagePlaySubscription, isTrue);
    expect(billing.purchaseAllowed, isFalse);
    // A later visit clears the message: the card keeps the same reason,
    // never the one of a subscription of another account.
    await billing.refreshSubscriptionIfStale();
    expect(billing.messageKey, isNull);
    expect(
      billing.playCheckoutBlockedMessageKey,
      BillingController.testPurchaseRejectedMessageKey,
    );

    // A restore verifies it again and keeps the same final refusal.
    receipts.add(_receipt);
    await billing.restorePurchases();
    expect(server.verifications, hasLength(2));
    expect(
      billing.messageKey,
      BillingController.testPurchaseRejectedMessageKey,
    );
    expect(billing.hasUnsettledPurchase, isFalse);
    expect(billing.purchaseAllowed, isFalse);
    expect(finishes(), isEmpty);
    await billing.refreshSubscription();
    expect(billing.messageKey, isNull);
    expect(
      billing.playCheckoutBlockedMessageKey,
      BillingController.testPurchaseRejectedMessageKey,
    );

    // Once the server accepts the transaction (a Sandbox purchase from the
    // App Review, for instance), it grants access and only then is finished.
    server.verificationError = null;
    await billing.restorePurchases();
    await pumpEventQueue();
    expect(billing.subscription!.hasAccess, isTrue);
    expect(finishes(), [_receipt['purchaseToken']]);
    expect(billing.hasUnsettledPurchase, isFalse);
    expect(billing.playCheckoutBlockedMessageKey, isNull);
  });

  // AUDIT-IOS-2 10: the StoreKit sheet only makes the app inactive. Its
  // return must neither restore nor replace the purchase result.
  test('closing the payment sheet restores nothing', () async {
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    billing.onAppLifecycleLeft(hidden: false);
    billing.onAppPaused();
    stream.success({'type': 'cancelled', 'obfuscatedAccountId': _owner});
    await pumpEventQueue();
    expect(billing.messageKey, 'billing.cancelled');
    calls.clear();
    await billing.onAppResumed();
    expect(operations(), isEmpty);
    expect(billing.messageKey, 'billing.cancelled');
  });

  test('a return from elsewhere restores silently', () async {
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    stream.success({'type': 'cancelled', 'obfuscatedAccountId': _owner});
    await pumpEventQueue();
    for (final hidden in [false, true, true, false]) {
      billing.onAppLifecycleLeft(hidden: hidden);
      billing.onAppPaused();
    }
    calls.clear();
    await billing.onAppResumed();
    expect(operations(), contains('queryOwnedPurchases'));
    expect(operations(), isNot(contains('syncPurchases')));
    expect(billing.messageKey, 'billing.cancelled');
    // The next sheet starts a new cycle: inactive only, no restore.
    billing.onAppLifecycleLeft(hidden: false);
    calls.clear();
    await billing.onAppResumed();
    expect(operations(), isEmpty);
  });

  // A sheet opened while the controller still awaits its resume work skips
  // the billing relay of that return: the sheet's close must not inherit it.
  test('a sheet opened before the resume relay restores nothing', () async {
    await billing.loadPlans();
    billing.onAppLifecycleLeft(hidden: true);
    billing.onAppPaused();
    billing.onAppLifecycleResumed();
    billing.onAppLifecycleLeft(hidden: false);
    billing.onAppPaused();
    billing.onAppLifecycleResumed();
    calls.clear();
    await billing.onAppResumed();
    expect(operations(), isEmpty);
    // A real return reported by the relay still restores.
    billing.onAppLifecycleLeft(hidden: true);
    billing.onAppLifecycleResumed();
    calls.clear();
    await billing.onAppResumed();
    expect(operations(), contains('queryOwnedPurchases'));
  });

  test('an automatic restore keeps a verified purchase result', () async {
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    stream.success({
      'type': 'purchases',
      'purchases': [_receipt],
    });
    await pumpEventQueue();
    expect(billing.messageKey, 'billing.success');
    receipts.add({..._receipt, 'acknowledged': true});
    billing.onAppLifecycleLeft(hidden: true);
    billing.onAppPaused();
    calls.clear();
    await billing.onAppResumed();
    expect(operations(), contains('queryOwnedPurchases'));
    expect(billing.subscription?.hasAccess, isTrue);
    expect(billing.messageKey, 'billing.success');
  });

  test('only a requested restore reports an empty result', () async {
    await billing.loadPlans();
    billing.messageKey = null;
    billing.onAppLifecycleLeft(hidden: true);
    await billing.onAppResumed();
    expect(operations(), contains('queryOwnedPurchases'));
    expect(billing.messageKey, isNull);
    await billing.restorePurchases(userInitiated: true);
    expect(billing.messageKey, 'billing.restoreEmpty');
  });
}
