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
  'offerToken': 'com.fuzevpn.premium.month',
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
  bool offline = false;
  bool contextAvailable = true;
  bool purchaseAllowed = true;
  Completer<void>? subscriptionGate;
  String purchaseStatus = 'verified';
  Completer<void>? verification;
  String? verificationError;
  final errors = <String, (int, String)>{};
  final retryAfter = <String, int>{};
  Map<String, Object> subscription = _inactive;
  final verifiedSubscriptions = <String, Map<String, Object>>{};
  Iterable<String> get verifications => requests
      .where((r) => r.uri.path.endsWith('/purchases/verify'))
      .map((r) => (jsonDecode(r.body!) as Map)['purchase_token'] as String);

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    if (offline) throw const ApiNetworkException(stage: 'connect');
    int? retry;
    ApiHttpResponse response(int status, Object body) => ApiHttpResponse(
      statusCode: status,
      headers: {
        'cache-control': 'no-store',
        if (retry != null) 'retry-after': '$retry',
      },
      body: jsonEncode(body),
    );
    switch (request.uri.path) {
      case '/v1/billing/subscription':
        if (subscriptionGate != null) await subscriptionGate!.future;
        return response(200, subscription);
      case '/v1/billing/providers/app-store/purchase-context':
        if (!contextAvailable) return response(404, {'error': 'not_found'});
        return response(200, {
          'obfuscated_account_id': _owner,
          'purchase_allowed': purchaseAllowed,
        });
      case '/v1/billing/providers/app-store/purchases/verify':
        await verification?.future;
        final error = verificationError;
        if (error != null) return response(409, {'error': error});
        final token = (jsonDecode(request.body!) as Map)['purchase_token'];
        retry = retryAfter[token];
        if (errors[token] case (final status, final code)) {
          return response(status, {'error': code});
        }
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

class _Audit7Gateway extends NativePlayBillingGateway {
  _Audit7Gateway() : super(appStoreEnabled: true);
  final updates = StreamController<PlayBillingEvent>.broadcast(sync: true);

  @override
  Stream<PlayBillingEvent> get events => updates.stream;

  @override
  void dispose() => unawaited(updates.close());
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
  bool partialQueue = false;
  Completer<void>? queueGate;
  String? launchFailure;
  Completer<void>? launchGate;
  Iterable<String> operations() => calls.map((call) => call.method);
  Iterable<Object?> finishes() => calls
      .where((call) => call.method == 'finishTransaction')
      .map((call) => (call.arguments as Map)['purchaseToken']);

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    calls.clear();
    receipts.clear();
    unfinished.clear();
    failOwnership = false;
    failFinish = false;
    partialQueue = false;
    queueGate = null;
    launchFailure = null;
    launchGate = null;
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      if (call.method == 'launchSubscription' && launchGate != null) {
        await launchGate!.future;
      }
      if (call.method == 'queryUnfinishedPurchases') {
        await queueGate?.future;
      }
      return switch (call.method) {
        'queryPremiumPlans' => [_offer],
        'launchSubscription' when launchFailure != null =>
          throw PlatformException(code: launchFailure!),
        'queryOwnedPurchases' when failOwnership => throw PlatformException(
          code: 'network',
        ),
        'queryOwnedPurchases' => receipts,
        'queryUnfinishedPurchases' when partialQueue => {
          'complete': false,
          'purchases': unfinished,
        },
        'queryUnfinishedPurchases' => unfinished,
        'finishTransaction' when failFinish => throw PlatformException(
          code: 'network',
        ),
        _ => null,
      };
    });
    var listening = false;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          stream = sink;
          listening = true;
        },
      ),
    );
    account = BillingAccount(
      userId: 'fixture-account',
      accessToken: 'fixture-token',
      scope: Object(),
    );
    server = _Server();
    api = ApiClient(transport: server);
    // Capturing the sink alone does not prove that the listen reply decoded.
    final previous = FlutterError.onError;
    final activationErrors = <FlutterErrorDetails>[];
    FlutterError.onError = activationErrors.add;
    try {
      billing = BillingController(
        gateway: NativePlayBillingGateway(appStoreEnabled: true),
        api: api,
        currentAccount: () => account,
        processingRetryDelays: const [],
      );
      await pumpEventQueue(times: 1);
    } finally {
      FlutterError.onError = previous;
    }
    expect(listening, isTrue);
    expect(activationErrors, isEmpty);
  });

  tearDown(() {
    billing.dispose();
    api.close();
    messenger.setMockMethodCallHandler(methods, null);
    messenger.setMockStreamHandler(events, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('closed App Store reads only the common entitlement', () async {
    billing.dispose();
    calls.clear();
    final closed = NativePlayBillingGateway();
    expect(await closed.events.isEmpty, isTrue);
    await expectLater(
      closed.queryPlans(),
      throwsA(isA<PlayBillingException>()),
    );
    billing = BillingController(
      gateway: const UnavailablePlayBillingGateway.otherStore(),
      api: api,
      currentAccount: () => account,
      autoRestore: true,
    );
    await pumpEventQueue();
    expect(billing.supportsPlay, isFalse);
    expect(calls, isEmpty);
    expect(server.requests.map((request) => request.uri.path), [
      '/v1/billing/subscription',
    ]);
  });

  for (final (name, before, after, offline, message) in [
    (
      'a failure is not told while the access stands',
      _active,
      null,
      true,
      null,
    ),
    (
      'a failure is told without access',
      _inactive,
      null,
      true,
      'guest.serviceUnavailable',
    ),
    ('a lost access is applied', _active, _inactive, false, null),
  ]) {
    test('closed App Store, return to the application: $name', () async {
      billing.dispose();
      billing = BillingController(
        gateway: const UnavailablePlayBillingGateway.otherStore(),
        api: api,
        currentAccount: () => account,
      );
      server.subscription = before;
      await billing.refreshSubscriptionIfStale();
      expect(billing.subscription?.hasAccess, before['has_access']);

      server.offline = offline;
      if (after != null) server.subscription = after;
      billing.onAppPaused();
      await billing.onAppResumed();
      expect(server.requests.map((request) => request.uri.path), [
        '/v1/billing/subscription',
        '/v1/billing/subscription',
      ]);
      expect(billing.messageKey, message);
      expect(billing.subscription?.hasAccess, (after ?? before)['has_access']);
      expect(billing.isBusy, isFalse);
    });
  }

  for (final allowed in [true, false]) {
    test('promoted purchase waits for a session, allowed=$allowed', () async {
      final chosen = account;
      account = null;
      billing.syncAccount();
      server.purchaseAllowed = allowed;
      stream.success({'type': 'purchaseIntent', 'basePlanId': 'monthly'});
      await pumpEventQueue();
      expect(server.requests, isEmpty);
      expect(operations(), isNot(contains('launchSubscription')));
      account = chosen;
      billing.syncAccount();
      await pumpEventQueue();
      expect(
        server.requests.last.uri.path,
        '/v1/billing/providers/app-store/purchase-context',
      );
      final launches = calls.where(
        (call) => call.method == 'launchSubscription',
      );
      expect(launches, hasLength(allowed ? 1 : 0));
      if (allowed) {
        expect(
          launches.single.arguments,
          containsPair('obfuscatedAccountId', _owner),
        );
        expect(
          launches.single.arguments,
          containsPair('basePlanId', 'monthly'),
        );
        expect(
          launches.single.arguments,
          containsPair('offerToken', 'com.fuzevpn.premium.month'),
        );
        expect(
          (launches.single.arguments as Map)['pricingPhases'],
          hasLength(1),
        );
        expect(PlaySubscriptionPlan.fromJson(_offer).freeTrialDays, isNull);
      }
    });
  }

  test('invalid or unknown promoted plan never buys a fallback', () async {
    stream.success({'type': 'purchaseIntent', 'basePlanId': 'unknown'});
    await pumpEventQueue();
    expect(server.requests, isEmpty);
    stream.success({'type': 'purchaseIntent', 'basePlanId': 'yearly'});
    await pumpEventQueue();
    expect(operations(), contains('queryPremiumPlans'));
    expect(operations(), isNot(contains('launchSubscription')));
    expect(billing.messageKey, 'billing.offerChanged');
  });

  for (final (status, seconds) in [(202, 95), (429, 60), (503, 74)]) {
    testWidgets(
      'HTTP $status waits $seconds seconds despite a second restore',
      (tester) async {
        billing.dispose();
        billing = BillingController(
          gateway: _Audit7Gateway(),
          api: api,
          currentAccount: () => account,
        );
        final token = _receipt['purchaseToken'] as String;
        receipts.add({..._receipt}..remove('obfuscatedAccountId'));
        server.retryAfter[token] = status == 429 ? 2 : seconds;
        if (status == 202) {
          server.purchaseStatus = 'processing';
        } else {
          server.errors[token] = (
            status,
            status == 429 ? 'rate_limited' : 'app_store_unavailable',
          );
        }
        await billing.restorePurchases();
        expect(server.verifications, [token]);
        expect(finishes(), isEmpty);
        server.errors.clear();
        server.purchaseStatus = 'verified';
        billing.onAppPaused();
        await tester.pump(const Duration(seconds: 5));
        await billing.onAppResumed();
        await billing.restorePurchases(userInitiated: true);
        await tester.pump(Duration(seconds: seconds - 6));
        expect(server.verifications, [token]);
        expect(finishes(), isEmpty);
        await tester.pump(const Duration(seconds: 1));
        expect(server.verifications, [token, token]);
        expect(finishes(), [token]);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  test('a 201 adopted guest does not finish a 409 transaction', () async {
    server.verificationError = 'app_store_account_mismatch';
    billing.acceptRecoveredSubscription(
      recovered: BillingSubscription.fromJson(_active),
      purchaseStatus: 'verified',
      purchase: PlayPurchase.fromJson(_receipt),
    );
    await pumpEventQueue();
    expect(server.verifications, [_receipt['purchaseToken']]);
    expect(finishes(), isEmpty);
    expect(billing.storeAccountMismatch, isTrue);
  });

  testWidgets('a final 429 without a header also delays a manual restore', (
    tester,
  ) async {
    billing.dispose();
    billing = BillingController(
      gateway: _Audit7Gateway(),
      api: api,
      currentAccount: () => account,
      processingRetryDelays: const [Duration(seconds: 1)],
    );
    final token = _receipt['purchaseToken'] as String;
    receipts.add(_receipt);
    server.errors[token] = (429, 'rate_limited');
    await billing.restorePurchases();
    await tester.pump(const Duration(minutes: 1));
    expect(server.verifications, [token, token]);
    server.errors.clear();
    await tester.pump(const Duration(seconds: 59));
    await billing.restorePurchases(userInitiated: true);
    expect(server.verifications, [token, token]);
    expect(finishes(), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await billing.restorePurchases(userInitiated: true);
    expect(server.verifications, [token, token, token]);
    expect(finishes(), [token]);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'a tokenless receipt found by the native precheck is verified',
    () async {
      await billing.loadPlans();
      receipts.add({..._receipt}..remove('obfuscatedAccountId'));
      launchFailure = 'already_owned';
      await billing.purchase(billing.plans.single);
      expect(
        operations().where((name) => name == 'launchSubscription'),
        hasLength(1),
      );
      expect(operations(), isNot(contains('syncPurchases')));
      expect(server.verifications, [_receipt['purchaseToken']]);
      expect(finishes(), server.verifications);
      expect(billing.subscription?.hasAccess, isTrue);
    },
  );

  for (final refusal in [
    'app_store_account_mismatch',
    'app_store_test_purchase_not_allowed',
  ]) {
    test('audit7 deferred approval rejected with $refusal', () async {
      await billing.loadPlans();
      await billing.purchase(billing.plans.single);
      stream.success({'type': 'pending', 'obfuscatedAccountId': _owner});
      await pumpEventQueue();
      expect(billing.hasUnsettledPurchase, isTrue);
      server.verificationError = refusal;
      receipts.add(_receipt);
      stream.success({
        'type': 'purchases',
        'purchases': [_receipt],
      });
      await pumpEventQueue();
      expect(server.verifications, [_receipt['purchaseToken']]);
      List<bool> state() => [
        billing.hasUnsettledPurchase,
        billing.playCheckoutBlocked,
        billing.canManagePlaySubscription,
      ];
      final afterRefusal = state();
      await billing.refreshSubscription();
      final afterRefresh = state();
      await billing.restorePurchases(userInitiated: true);
      expect(finishes(), isEmpty);
      expect([
        afterRefusal,
        afterRefresh,
        state(),
      ], everyElement([false, true, refusal != 'app_store_account_mismatch']));
    });
  }

  for (final foreign in [false, true]) {
    test(
      'audit7 receipt no longer held after resume, foreign=$foreign',
      () async {
        await billing.loadPlans();
        if (foreign) {
          launchFailure = 'account_mismatch';
          await billing.purchase(billing.plans.single);
          expect(
            billing.messageKey,
            BillingController.appleAccountMismatchMessageKey,
          );
        } else {
          server.purchaseStatus = 'pending';
          receipts.add(_receipt);
          await billing.restorePurchases();
          expect(billing.messageKey, 'billing.pending');
        }
        receipts.clear();
        billing.onAppLifecycleLeft(hidden: true);
        billing.onAppPaused();
        billing.onAppLifecycleResumed();
        await billing.onAppResumed();
        expect(billing.hasUnsettledPurchase, isFalse);
        expect(billing.purchaseAllowed, isTrue);
        expect(billing.canManagePlaySubscription, isFalse);
        expect(billing.messageKey, isNull);
      },
    );
  }

  for (final firstDelay in [60, 1]) {
    testWidgets('audit7 per transaction Retry-After, current=$firstDelay', (
      tester,
    ) async {
      billing.dispose();
      billing = BillingController(
        gateway: _Audit7Gateway(),
        api: api,
        currentAccount: () => account,
      );
      final current = _receipt['purchaseToken']! as String;
      final previous = _past['purchaseToken']! as String;
      receipts.add(_receipt);
      unfinished.add(_past);
      server.purchaseStatus = 'processing';
      server.retryAfter[current] = firstDelay;
      server.retryAfter[previous] = 61 - firstDelay;
      await billing.restorePurchases();
      expect(server.verifications, [current, previous]);
      server.purchaseStatus = 'verified';
      await tester.pump(const Duration(seconds: 1));
      final afterOneSecond = server.verifications.toList();
      await tester.pump(const Duration(seconds: 58));
      final beforeDeadline = server.verifications.toList();
      await tester.pump(const Duration(seconds: 1));
      final afterBoth = server.verifications.toList();
      debugDefaultTargetPlatformOverride = null;
      final early = firstDelay == 1 ? current : previous;
      final late = firstDelay == 1 ? previous : current;
      final expected = [current, previous, early];
      expect(
        [afterOneSecond, beforeDeadline, afterBoth],
        [
          expected,
          expected,
          [...expected, late],
        ],
      );
    });
  }

  testWidgets('audit7 live update has its own five retries', (tester) async {
    billing.dispose();
    final gateway = _Audit7Gateway();
    billing = BillingController(
      gateway: gateway,
      api: api,
      currentAccount: () => account,
    );
    final current = _receipt['purchaseToken']! as String;
    final previous = _past['purchaseToken']! as String;
    unfinished.add(_past);
    server.purchaseStatus = 'processing';
    server.retryAfter[current] = 1;
    server.retryAfter[previous] = 1;
    await billing.restorePurchases();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(server.verifications, List.filled(6, previous));
    gateway.updates.add(
      PlayBillingEvent(
        type: 'purchases',
        purchases: [PlayPurchase.fromJson(_receipt)],
      ),
    );
    await tester.pump();
    expect(server.verifications.last, current);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    debugDefaultTargetPlatformOverride = null;
    expect(
      server.verifications.where((token) => token == current),
      hasLength(6),
    );
  });

  group('audit7 verified StoreKit revocations', () {
    void revoke([Object? owner = _owner]) =>
        stream.success({'type': 'revoked', 'obfuscatedAccountId': owner});
    int reads() => server.requests
        .where((r) => r.uri.path == '/v1/billing/subscription')
        .length;

    test('refresh a recent right without presenting a receipt', () async {
      server.subscription = _active;
      await billing.refreshSubscription();
      expect(billing.subscription?.hasAccess, isTrue);
      server.subscription = _inactive;
      revoke();
      await pumpEventQueue();
      expect(reads(), 2);
      expect(billing.subscription?.hasAccess, isFalse);
      expect(billing.purchaseAllowed, isTrue);
      expect(server.verifications, isEmpty);
      expect(finishes(), isEmpty);
      expect(operations(), isNot(contains('syncPurchases')));
      expect(billing.messageKey, isNull);
    });

    test('only the server can withdraw access for the current owner', () async {
      server.subscription = _active;
      await billing.refreshSubscription();
      billing.messageKey = 'billing.success';
      server.requests.clear();
      revoke(_other);
      revoke('unknown');
      await pumpEventQueue();
      expect(server.requests, isEmpty);
      revoke(null);
      await pumpEventQueue();
      expect(reads(), 1);
      revoke();
      await pumpEventQueue();
      expect(reads(), 2);
      expect(billing.subscription?.hasAccess, isTrue);
      expect(billing.messageKey, 'billing.success');
    });

    test('identify the owner before the first entitlement read', () async {
      revoke(_other);
      await pumpEventQueue();
      expect(reads(), 0);
      expect(billing.subscription, isNull);
      revoke();
      await pumpEventQueue();
      expect(reads(), 1);
      account = null;
      billing.syncAccount();
      server.requests.clear();
      revoke();
      await pumpEventQueue();
      expect(server.requests, isEmpty);
    });

    test('a refund during a sheet does not consume its cancellation', () async {
      await billing.loadPlans();
      await billing.purchase(billing.plans.single);
      final before = reads();
      revoke();
      revoke();
      await pumpEventQueue();
      expect(billing.isBusy, isTrue);
      expect(reads(), before);
      stream.success({'type': 'cancelled', 'obfuscatedAccountId': _owner});
      await pumpEventQueue();
      expect(reads(), before + 1);
      expect(billing.messageKey, 'billing.cancelled');
      expect(billing.isBusy, isFalse);
    });

    test('a refund during a restore supersedes its older answer', () async {
      receipts.add({..._receipt, 'acknowledged': true});
      final gate = server.verification = Completer<void>();
      final restoring = billing.restorePurchases();
      await pumpEventQueue();
      expect(server.verifications, [_receipt['purchaseToken']]);
      revoke();
      await pumpEventQueue();
      expect(reads(), 1);
      gate.complete();
      await restoring;
      await pumpEventQueue();
      expect(reads(), 2);
      expect(server.verifications, hasLength(1));
      expect(billing.subscription?.hasAccess, isFalse);
      expect(billing.messageKey, isNull);
      expect(billing.isBusy, isFalse);
    });

    test('a queued refund belongs to the session that received it', () async {
      await billing.loadPlans();
      await billing.purchase(billing.plans.single);
      server.requests.clear();
      revoke();
      await pumpEventQueue();
      expect(billing.isBusy, isTrue);
      account = BillingAccount(
        userId: 'other-user',
        accessToken: 'other-token',
        scope: Object(),
      );
      billing.syncAccount();
      await pumpEventQueue();
      expect(server.requests, isEmpty);
      expect(billing.isBusy, isFalse);
    });

    test('a failed reread leaves the last server answer in place', () async {
      server.subscription = _active;
      await billing.refreshSubscription();
      billing.messageKey = 'billing.success';
      final gate = server.subscriptionGate = Completer<void>();
      revoke();
      await pumpEventQueue();
      expect(reads(), 2);
      gate.completeError(StateError('subscription unavailable'));
      await pumpEventQueue();
      expect(billing.subscription?.hasAccess, isTrue);
      expect(billing.messageKey, 'billing.success');
      expect(billing.isBusy, isFalse);
      server.subscriptionGate = null;
      server.subscription = _inactive;
      revoke();
      await pumpEventQueue();
      expect(billing.subscription?.hasAccess, isFalse);
      expect(billing.messageKey, isNull);
    });

    test('a late refund lookup cannot update a replacement session', () async {
      server.subscription = _active;
      await billing.refreshSubscription();
      final gate = server.subscriptionGate = Completer<void>();
      revoke();
      await pumpEventQueue();
      expect(reads(), 2);
      account = BillingAccount(
        userId: 'other-user',
        accessToken: 'other-token',
        scope: Object(),
      );
      billing.syncAccount();
      gate.complete();
      await pumpEventQueue();
      expect(billing.subscription, isNull);
      expect(billing.isBusy, isFalse);
      expect(server.requests.last.uri.path, '/v1/billing/subscription');
    });
  });

  group('audit7 StoreKit sheet across token renewal', () {
    final lineage = Object();

    void renew(String token, {bool newSession = false}) {
      account = BillingAccount(
        userId: 'fixture-account',
        accessToken: token,
        scope: Object(),
        lineage: newSession ? Object() : lineage,
      );
      billing.syncAccount();
    }

    setUp(() async {
      renew('before');
      await billing.loadPlans();
    });

    for (final failure in ['cancelled', 'unavailable']) {
      test('a rejected preparation unlocks the new token ($failure)', () async {
        final gate = launchGate = Completer<void>();
        final attempt = billing.purchase(billing.plans.single);
        await pumpEventQueue();
        expect(operations().last, 'launchSubscription');
        renew('after');
        expect(operations().last, 'invalidateAccount');
        launchFailure = failure;
        gate.complete();
        await attempt;
        expect(billing.isBusy, isFalse);
        expect(billing.awaitingPaymentDecision, isFalse);
        expect(billing.messageKey, isNull);
        await billing.loadPlans();
        expect(billing.purchaseAllowed, isTrue);
      });
    }

    test('a new session never inherits a sheet or its result', () async {
      await billing.purchase(billing.plans.single);
      renew('another-session', newSession: true);
      stream.success({'type': 'pending', 'obfuscatedAccountId': _owner});
      await pumpEventQueue();
      expect(billing.isBusy, isFalse);
      expect(billing.awaitingPaymentDecision, isFalse);
      expect(billing.approvalAsked, isFalse);
    });

    test('the accepted sheet verifies using the new token only', () async {
      await billing.purchase(billing.plans.single);
      renew('after');
      expect(billing.awaitingPaymentDecision, isTrue);
      stream.success({
        'type': 'purchases',
        'obfuscatedAccountId': _owner,
        'purchases': [_receipt],
      });
      await pumpEventQueue();
      expect(server.verifications, [_receipt['purchaseToken']]);
      expect(server.requests.last.headers['authorization'], 'Bearer after');
      expect(billing.subscription?.hasAccess, isTrue);
      expect(billing.isBusy, isFalse);
    });

    test('a pending answer queued behind an update survives renewal', () async {
      await billing.purchase(billing.plans.single);
      final gate = server.verification = Completer<void>();
      stream.success({
        'type': 'purchases',
        'purchases': [_past],
      });
      await pumpEventQueue();
      expect(server.verifications, [_past['purchaseToken']]);
      stream.success({'type': 'pending', 'obfuscatedAccountId': _owner});
      await pumpEventQueue();
      renew('after');
      await pumpEventQueue();
      expect(billing.approvalAsked, isTrue);
      expect(billing.isBusy, isFalse);
      gate.complete();
      await pumpEventQueue();
      expect(billing.awaitingPaymentDecision, isTrue);
      expect(billing.subscription, isNull);
      expect(finishes(), isEmpty);
    });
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
      server.verification = Completer<void>();
      billing.acceptRecoveredSubscription(
        recovered: result.subscription,
        purchaseStatus: result.purchaseStatus,
        purchase: found.single,
      );
      await pumpEventQueue();
      expect(server.verifications, [_receipt['purchaseToken']]);
      expect(finishes(), isEmpty);
      server.verification!.complete();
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
        gateway: NativePlayBillingGateway(appStoreEnabled: true),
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
      expect(server.requests.first.uri.path, endsWith('/purchases/verify'));
      expect(server.verifications, [
        _receipt['purchaseToken'],
        _past['purchaseToken'],
      ]);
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
        gateway: NativePlayBillingGateway(appStoreEnabled: true),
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
      expect(
        operations(),
        containsAllInOrder(['queryUnfinishedPurchases', 'queryOwnedPurchases']),
      );
      expect(server.verifications, [
        _past['purchaseToken'],
        _receipt['purchaseToken'],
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

  for (final refusal in [false, true]) {
    test('only a new receipt settles Ask to Buy, refusal=$refusal', () async {
      await billing.loadPlans();
      await billing.purchase(billing.plans.single);
      stream.success({'type': 'pending', 'obfuscatedAccountId': _owner});
      await pumpEventQueue();
      final now = DateTime.now().millisecondsSinceEpoch;
      if (refusal) server.verificationError = 'app_store_account_mismatch';
      stream.success({
        'type': 'purchases',
        'purchases': [
          {..._past, 'purchaseDateMillis': now - Duration.millisecondsPerDay},
        ],
      });
      await pumpEventQueue();
      expect(billing.approvalAsked, isTrue);
      expect(billing.awaitingPaymentDecision, isTrue);
      expect(billing.messageKey, 'billing.pending');
      // Even if the server still finds access (e.g. grace), the older
      // transaction is not the answer to this sheet.
      expect(billing.subscription?.hasAccess, !refusal);
      expect(finishes(), refusal ? isEmpty : [_past['purchaseToken']]);
      stream.success({
        'type': 'purchases',
        'purchases': [
          {..._receipt, 'purchaseDateMillis': now + 1},
        ],
      });
      await pumpEventQueue();
      expect(billing.approvalAsked, isFalse);
      expect(billing.awaitingPaymentDecision, isFalse);
      expect(billing.hasUnsettledPurchase, isFalse);
      expect(server.verifications, [
        _past['purchaseToken'],
        _receipt['purchaseToken'],
      ]);
      expect(finishes(), refusal ? isEmpty : server.verifications);
      expect(
        billing.messageKey,
        refusal
            ? BillingController.appleAccountMismatchMessageKey
            : 'billing.success',
      );
    });
  }

  test('a partial queue cannot dismiss an unanswered approval', () async {
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    stream.success({'type': 'pending', 'obfuscatedAccountId': _owner});
    await pumpEventQueue();
    partialQueue = true;
    await billing.restorePurchases(userInitiated: true);
    expect(billing.awaitingPaymentDecision, isTrue);
    expect(billing.messageKey, 'billing.pending');
    partialQueue = false;
    await billing.restorePurchases(userInitiated: true);
    expect(billing.awaitingPaymentDecision, isFalse);
    expect(billing.approvalAsked, isTrue);
    expect(billing.messageKey, 'billing.restoreEmpty');
    expect(server.verifications, isEmpty);
    expect(finishes(), isEmpty);
  });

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

  for (final later in ['re-signed', 'foreign', 'gone', 'switched']) {
    test('late open evidence after server verification, $later', () async {
      receipts.add({..._receipt, 'acknowledged': true});
      queueGate = Completer<void>();
      final restoring = billing.restorePurchases();
      await pumpEventQueue();
      expect(server.verifications, [_receipt['purchaseToken']]);
      expect(billing.subscription?.hasAccess, isTrue);
      expect(operations().last, 'queryUnfinishedPurchases');
      expect(finishes(), isEmpty);
      if (later == 'switched') {
        account = BillingAccount(
          userId: 'other-account',
          accessToken: 'replacement',
          scope: Object(),
        );
        billing.syncAccount();
      }
      if (later != 'gone') {
        unfinished.addAll([
          for (final signature in ['new', 'again'])
            {
              ..._receipt,
              'purchaseToken': signature,
              if (later == 'foreign') 'obfuscatedAccountId': _other,
            },
        ]);
      }
      queueGate!.complete();
      await restoring;
      await pumpEventQueue();
      expect(server.verifications, [_receipt['purchaseToken']]);
      expect(finishes(), later == 're-signed' ? ['new'] : isEmpty);
    });
  }

  test('a live update waits for the ongoing verification', () async {
    server.verification = Completer<void>();
    receipts.add({..._receipt, 'acknowledged': true});
    final restoring = billing.restorePurchases();
    await pumpEventQueue();
    expect(server.verifications, [_receipt['purchaseToken']]);
    stream.success({
      'type': 'purchases',
      'purchases': [
        {..._receipt, 'purchaseToken': 'resigned'},
      ],
    });
    await pumpEventQueue();
    expect(finishes(), isEmpty);
    unfinished.add(_receipt);
    server.verification!.complete();
    await restoring;
    await pumpEventQueue();
    expect(server.verifications, [_receipt['purchaseToken']]);
    expect(finishes(), ['resigned']);
  });

  test('verified members of a partial queue are still replayed', () async {
    receipts.add({..._receipt, 'obfuscatedAccountId': _other});
    server.errors[_receipt['purchaseToken'] as String] = (
      409,
      'app_store_account_mismatch',
    );
    unfinished.add(_past);
    partialQueue = true;
    server.verifiedSubscriptions[_past['purchaseToken']! as String] = _inactive;
    await billing.restorePurchases();
    await pumpEventQueue();
    expect(server.verifications, [
      _receipt['purchaseToken'],
      _past['purchaseToken'],
    ]);
    expect(finishes(), [_past['purchaseToken']]);
    expect(billing.holdsOnlyForeignReceipts, isFalse);
    unfinished.clear();
    partialQueue = false;
    await billing.restorePurchases();
    expect(billing.holdsOnlyForeignReceipts, isTrue);
    expect(finishes(), [_past['purchaseToken']]);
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

  test('a foreign subscription goes to the API before recovery', () async {
    receipts.add({..._receipt, 'obfuscatedAccountId': _other});
    server.verificationError = 'app_store_account_mismatch';
    await billing.restorePurchases();
    expect(billing.playCheckoutBlock, PlayCheckoutBlock.existingReceipt);
    expect(billing.storeAccountMismatch, isTrue);
    expect(billing.canManagePlaySubscription, isFalse);
    expect(server.verifications, [_receipt['purchaseToken']]);
    expect(operations(), isNot(contains('finishTransaction')));
    billing.rememberUnlinkedGuestReceipt(
      PlayPurchase.fromJson(receipts.single),
    );
    expect(billing.canManagePlaySubscription, isTrue);
    expect(billing.storeAccountMismatch, isFalse);
  });

  test(
    'a tokenless purchase requires a selected session and server approval',
    () async {
      final tokenless = Map<String, Object>.of(_receipt)
        ..remove('obfuscatedAccountId');
      final chosen = account;
      account = null;
      void update() => stream.success({
        'type': 'purchases',
        'purchases': [tokenless],
      });
      update();
      await pumpEventQueue();
      expect(server.requests, isEmpty);
      expect(finishes(), isEmpty);
      account = chosen;
      server.verification = Completer<void>();
      update();
      await pumpEventQueue();
      expect(server.verifications, [_receipt['purchaseToken']]);
      expect(finishes(), isEmpty);
      server.verification!.complete();
      await pumpEventQueue();
      expect(finishes(), [_receipt['purchaseToken']]);
      receipts.add(tokenless);
      await billing.restorePurchases(userInitiated: true);
      expect(server.verifications, [
        _receipt['purchaseToken'],
        _receipt['purchaseToken'],
      ]);
      expect(finishes(), server.verifications);
      expect(billing.subscription?.hasAccess, isTrue);
      expect(billing.purchaseAllowed, isFalse);
      expect(billing.canManagePlaySubscription, isTrue);
      expect(billing.hasUnsettledPurchase, isFalse);
    },
  );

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

  // An active chain of another FuzeVPN account calls for recovery first.
  test('an active subscription of another account refuses checkout', () async {
    await billing.loadPlans();
    launchFailure = 'account_mismatch';
    calls.clear();
    await billing.purchase(billing.plans.single);
    expect(operations(), ['launchSubscription']);
    expect(
      billing.messageKey,
      BillingController.appleAccountMismatchMessageKey,
    );
    expect(billing.playCheckoutBlock, PlayCheckoutBlock.existingReceipt);
    expect(billing.purchaseAllowed, isFalse);
    expect(billing.canManagePlaySubscription, isFalse);
    expect(billing.isBusy, isFalse);
  });

  // A chain the server binds to another account is explained
  // and can be recovered. It is neither finished nor shown as pending.
  test('a server account mismatch explains the block', () async {
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    server.verificationError = 'app_store_account_mismatch';
    stream.success({
      'type': 'purchases',
      'obfuscatedAccountId': _owner,
      'purchases': [_receipt],
    });
    await pumpEventQueue();
    expect(server.verifications, [_receipt['purchaseToken']]);
    expect(finishes(), isEmpty);
    expect(
      billing.messageKey,
      BillingController.appleAccountMismatchMessageKey,
    );
    expect(billing.hasUnsettledPurchase, isFalse);
    expect(billing.playCheckoutBlock, PlayCheckoutBlock.existingReceipt);
    expect(billing.canManagePlaySubscription, isFalse);
    expect(billing.purchaseAllowed, isFalse);
    await billing.refreshSubscriptionIfStale();
    expect(
      billing.playCheckoutBlockedMessageKey,
      BillingController.appleAccountMismatchMessageKey,
    );

    // Another 409 keeps the retryable verification error.
    server.verificationError = 'app_store_purchase_unsupported';
    receipts.add(_receipt);
    await billing.restorePurchases();
    expect(billing.messageKey, 'billing.verificationError');
    expect(billing.hasUnsettledPurchase, isTrue);
    expect(finishes(), isEmpty);
  });

  // The server refuses only local Xcode test transactions.
  // The refusal is final and explained: the transaction is neither finished
  // nor left as a pending payment, and a restore sends it again.
  test('a refused test purchase is explained, never pending', () async {
    await billing.loadPlans();
    await billing.purchase(billing.plans.single);
    server.verificationError = 'app_store_test_purchase_not_allowed';
    stream.success({
      'type': 'purchases',
      'obfuscatedAccountId': _owner,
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

  // The StoreKit sheet only makes the app inactive. Its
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
      'obfuscatedAccountId': _owner,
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
