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
  'purchaseToken': 'header.payload.signature',
  'state': 'purchased',
  'obfuscatedAccountId': _owner,
  'acknowledged': false,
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
  Map<String, Object> subscription = _inactive;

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
        return response(purchaseStatus == 'processing' ? 202 : 200, {
          'purchase_status': purchaseStatus,
          'subscription': purchaseStatus == 'verified' ? _active : _inactive,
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
  Iterable<String> operations() => calls.map((call) => call.method);

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    calls.clear();
    receipts.clear();
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return switch (call.method) {
        'queryPremiumPlans' => [_offer],
        'queryOwnedPurchases' => receipts,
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
      expect(operations(), ['syncPurchases', 'queryOwnedPurchases']);
      expect(calls.first.arguments, isNull);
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

  for (final status in ['processing', 'pending']) {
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
}
