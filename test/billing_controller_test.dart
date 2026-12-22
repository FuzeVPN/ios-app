import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/stealth.dart' show NetworkReachability;

const _monthly = PlaySubscriptionPlan(
  productId: 'premium',
  basePlanId: 'monthly',
  offerToken: 'play-offer-test',
  formattedPrice: '4,99 €',
  currencyCode: 'EUR',
  billingPeriod: 'P1M',
  priceAmountMicros: 4990000,
);
const _inactive = BillingSubscription(status: 'inactive', hasAccess: false);
const _ownerA = 'opaque-account-a';
const _ownerB = 'opaque-account-b';
const _processing = BillingVerification(
  purchaseStatus: 'processing',
  subscription: _inactive,
);
const _shortRetryDelays = <Duration>[
  Duration(seconds: 1),
  Duration(seconds: 1),
  Duration(seconds: 1),
  Duration(seconds: 1),
  Duration(seconds: 1),
];

BillingSubscription _active({
  DateTime? expiresAt,
  String provider = 'google_play',
}) => BillingSubscription(
  status: 'active',
  hasAccess: true,
  provider: provider,
  expiresAt: expiresAt ?? DateTime.utc(2099, 1, 1),
);

PlayPurchase _purchase({
  String? owner = _ownerA,
  String token = 'purchase-token-test',
  String state = 'purchased',
  bool acknowledged = false,
  bool suspended = false,
}) => PlayPurchase(
  productId: 'premium',
  purchaseToken: token,
  state: state,
  obfuscatedAccountId: owner,
  acknowledged: acknowledged,
  suspended: suspended,
);

Future<void> _drainEvents() => Future<void>.delayed(Duration.zero);

Future<void> _until(bool Function() ready) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    if (ready()) return;
    await _drainEvents();
  }
  fail('The controlled billing operation did not reach its expected boundary.');
}

void main() {
  group('the phone network (stealth contract §3.3)', () {
    const offline = ApiNetworkException(stage: 'connect');

    test('each operation that cannot reach the API says what the network '
        'shows', () async {
      final probed = <Object>[];
      final fixture = _Fixture(
        networkMessage: (error) {
          probed.add(error);
          return Future<String?>.value('network.offline');
        },
      );
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      expect(fixture.controller.messageKey, isNull);
      fixture.api.onContext = (_) async => throw offline;
      for (final (String name, Future<void> Function() operation)
          in <(String, Future<void> Function())>[
            ('purchase', () => fixture.controller.purchase(_monthly)),
            ('restore', fixture.controller.restorePurchases),
            ('refresh', fixture.controller.refreshSubscription),
            ('catalogue', fixture.controller.loadPlans),
          ]) {
        probed.clear();
        await operation();
        expect(probed, <Object>[offline], reason: name);
        expect(fixture.controller.messageKey, 'network.offline', reason: name);
        expect(fixture.controller.isBusy, isFalse, reason: name);
      }
      expect(fixture.gateway.launchRequests, isEmpty);
    });

    test('without an answer from the network, the service is said '
        'unavailable', () async {
      for (final probe in <Future<String?>? Function(Object)>[
        (_) => null,
        (_) => Future<String?>.value(),
        (_) => Future<String?>.error(StateError('probe')),
      ]) {
        final fixture = _Fixture(networkMessage: probe);
        await fixture.controller.loadPlans();
        fixture.api.onContext = (_) async => throw offline;
        await fixture.controller.purchase(_monthly);
        expect(fixture.controller.messageKey, 'guest.serviceUnavailable');
        await fixture.controller.restorePurchases();
        expect(fixture.controller.messageKey, 'guest.serviceUnavailable');
        fixture.dispose();
      }
    });

    test('a late answer never replaces a newer account', () async {
      final answer = Completer<String?>();
      final fixture = _Fixture(networkMessage: (_) => answer.future);
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      fixture.api.onContext = (_) async => throw offline;
      final purchasing = fixture.controller.purchase(_monthly);
      await pumpEventQueue();
      fixture.switchToB();
      answer.complete('network.offline');
      await purchasing;
      expect(fixture.controller.messageKey, isNot('network.offline'));
    });

    // The application's probe (VpnAppController._accountNetworkMessage):
    // only a failure that may come from the phone's network is probed, and
    // an unknown state keeps the operation's own message.
    Future<String?>? Function(Object) probeShowing(
      NetworkReachability reachability,
      List<Object> probed,
    ) => (Object error) {
      probed.add(error);
      if (error is! ApiFailure || !ApiErrorMessages.networkFailure(error)) {
        return null;
      }
      return Future<String?>.value(switch (reachability) {
        NetworkReachability.offline => 'network.offline',
        NetworkReachability.captive => 'network.captivePortal',
        NetworkReachability.unvalidated => 'network.unvalidated',
        NetworkReachability.online => 'network.apiUnreachable',
        NetworkReachability.unknown => null,
      });
    };

    test('a purchase or a restoration that fails on the network after the '
        'purchase context says what the network shows', () async {
      const failure = ApiNetworkException(stage: 'tls');
      for (final (NetworkReachability reachability, String? key)
          in <(NetworkReachability, String?)>[
            (NetworkReachability.offline, 'network.offline'),
            (NetworkReachability.captive, 'network.captivePortal'),
            (NetworkReachability.unvalidated, 'network.unvalidated'),
            (NetworkReachability.online, 'network.apiUnreachable'),
            (NetworkReachability.unknown, null),
          ]) {
        final probed = <Object>[];
        final fixture = _Fixture(
          networkMessage: probeShowing(reachability, probed),
        );
        await fixture.controller.loadPlans();
        fixture.gateway.onLaunch = (_, _) async => throw failure;
        await fixture.controller.purchase(_monthly);
        expect(probed, <Object>[failure], reason: 'purchase $reachability');
        expect(
          fixture.controller.messageKey,
          key ?? 'billing.purchaseError',
          reason: 'purchase $reachability',
        );
        expect(fixture.controller.isBusy, isFalse);
        expect(fixture.gateway.launchRequests, <String>[_ownerA]);

        probed.clear();
        fixture.gateway.onQueryOwned = () async => throw failure;
        await fixture.controller.restorePurchases();
        expect(probed, <Object>[failure], reason: 'restore $reachability');
        expect(
          fixture.controller.messageKey,
          key ?? 'billing.restoreError',
          reason: 'restore $reachability',
        );
        expect(fixture.controller.isBusy, isFalse);
        expect(fixture.gateway.ownedQueries, 1);
        expect(fixture.api.verifications, isEmpty);
        fixture.dispose();
      }
    });

    test('a Play failure after the purchase context keeps the operation '
        'message', () async {
      final probed = <Object>[];
      final fixture = _Fixture(
        networkMessage: probeShowing(NetworkReachability.offline, probed),
      );
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      // What the native gateway throws for any Play failure, network included.
      const playFailure = PlayBillingException('network');
      fixture.gateway.onQueryOwned = () async => throw playFailure;
      await fixture.controller.restorePurchases();
      expect(probed, <Object>[playFailure]);
      expect(fixture.controller.messageKey, 'billing.restoreError');
      // A failure refused by the API is never the network's either.
      probed.clear();
      const refused = ApiException(statusCode: 503, errorCode: 'server_error');
      fixture.gateway.onLaunch = (_, _) async => throw refused;
      await fixture.controller.purchase(_monthly);
      expect(probed, <Object>[refused]);
      expect(fixture.controller.messageKey, 'billing.purchaseError');
    });
  });

  test('a tab visit keeps a subscription read in the last minute', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.controller.refreshSubscriptionIfStale();
    expect(fixture.api.contextReads, ['session-a']);
    // A visit within the minute still clears a message left by an
    // automatic restore, like a refresh, without reading again.
    fixture.controller.messageKey = 'billing.restoreEmpty';
    await fixture.controller.refreshSubscriptionIfStale();
    expect(fixture.api.contextReads, ['session-a']);
    expect(fixture.controller.messageKey, isNull);
    // The refresh button always reads.
    await fixture.controller.refreshSubscription();
    expect(fixture.api.contextReads, ['session-a', 'session-a']);
    // A failed read is never kept.
    fixture.api.onContext = (_) async => throw const ApiException(
      statusCode: 503,
      errorCode: 'google_play_unavailable',
    );
    await fixture.controller.refreshSubscription();
    fixture.api.onContext = null;
    await fixture.controller.refreshSubscriptionIfStale();
    expect(fixture.api.contextReads, hasLength(4));
    // Another account never reuses the previous account's read.
    fixture.switchToB();
    await fixture.controller.refreshSubscriptionIfStale();
    expect(fixture.api.contextReads.last, 'session-b');
    expect(fixture.api.contextReads, hasLength(5));
  });

  test(
    'changed Play offer clears catalogue and requires a new choice',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      fixture.gateway.onLaunch = (_, _) async =>
          throw const PlayBillingException('price_changed');

      await fixture.controller.purchase(_monthly);

      expect(fixture.controller.messageKey, 'billing.offerChanged');
      expect(fixture.controller.plans, isEmpty);
      expect(fixture.controller.catalogLoaded, isFalse);
      expect(fixture.controller.isBusy, isFalse);
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.gateway.openedOwners, isEmpty);
      expect(fixture.api.verifications, isEmpty);

      await fixture.controller.purchase(_monthly);
      expect(fixture.gateway.launchRequests, hasLength(1));
      fixture.gateway.onLaunch = null;
      await fixture.controller.loadPlans();
      expect(fixture.controller.messageKey, isNull);
      await fixture.controller.purchase(_monthly);
      expect(fixture.gateway.openedOwners, <String>[_ownerA]);
    },
  );

  test(
    'Play acceptance and acknowledgement do not grant access before verification',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final verification = Completer<BillingVerification>();
      fixture.api.onVerify = (_, _) => verification.future;
      await fixture.controller.loadPlans();
      await fixture.controller.purchase(_monthly);

      expect(fixture.gateway.openedOwners, <String>[_ownerA]);
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.isBusy, isTrue);

      fixture.gateway.emitPurchase(_purchase(acknowledged: true));
      await _until(() => fixture.api.verifications.length == 1);
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.messageKey, 'billing.verifying');
      expect(fixture.controller.isBusy, isTrue);

      verification.complete(
        BillingVerification(
          purchaseStatus: 'verified',
          subscription: _active(),
        ),
      );
      await _until(() => fixture.controller.subscription?.hasAccess == true);
      expect(fixture.controller.messageKey, 'billing.success');
      expect(fixture.controller.isBusy, isFalse);
      expect(fixture.api.verifications.single.accessToken, 'session-a');
      expect(
        fixture.api.verifications.single.purchaseToken,
        'purchase-token-test',
      );
    },
  );

  for (final status in <String>['pending', 'processing']) {
    test(
      '$status grants no new access and prevents a second checkout',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        fixture.api.verification = BillingVerification(
          purchaseStatus: status,
          subscription: _inactive,
        );
        await fixture.controller.loadPlans();
        await fixture.controller.purchase(_monthly);
        fixture.gateway.emitPurchase(_purchase(state: 'pending'));
        await _until(
          () =>
              fixture.api.verifications.length == 1 &&
              !fixture.controller.isBusy,
        );

        expect(fixture.controller.subscription?.hasAccess, isFalse);
        expect(fixture.controller.purchaseAllowed, isFalse);
        await fixture.controller.purchase(_monthly);
        expect(fixture.gateway.launchRequests, hasLength(1));
        expect(fixture.controller.isBusy, isFalse);
      },
    );
  }

  test(
    'pending preserves independent web access confirmed by the server',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.api.verification = BillingVerification(
        purchaseStatus: 'pending',
        subscription: _active(provider: 'sumup'),
      );
      await fixture.controller.loadPlans();
      fixture.gateway.emitPurchase(_purchase(state: 'pending'));
      await _until(() => fixture.controller.messageKey == 'billing.pending');

      expect(fixture.controller.subscription?.hasAccess, isTrue);
      expect(fixture.controller.subscription?.provider, 'sumup');
      expect(fixture.controller.purchaseAllowed, isFalse);
    },
  );

  test(
    'an absent purchase-context route blocks launch even with cached plans',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      expect(fixture.controller.purchaseAllowed, isTrue);
      fixture.api.onContext = (_) async =>
          throw const ApiException(statusCode: 404, errorCode: 'not_found');

      await fixture.controller.purchase(_monthly);
      expect(fixture.gateway.launchRequests, isEmpty);
      expect(fixture.controller.purchaseAllowed, isFalse);
      expect(fixture.controller.messageKey, 'billing.comingSoon');
      expect(fixture.controller.isBusy, isFalse);
    },
  );

  test(
    'web access blocks checkout even when a context incorrectly allows it',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.api.subscriptions['session-a'] = _active(provider: 'sumup');
      await fixture.controller.loadPlans();
      await fixture.controller.purchase(_monthly);

      expect(fixture.gateway.launchRequests, isEmpty);
      expect(fixture.controller.subscription?.hasAccess, isTrue);
      expect(fixture.controller.messageKey, 'billing.webManaged');
    },
  );

  test(
    'a late context for the previous account cannot start checkout',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      final oldContext = Completer<BillingPurchaseContext>();
      fixture.api.onContext = (token) => token == 'session-a'
          ? oldContext.future
          : Future.value(fixture.api.contexts[token]!);
      final purchasing = fixture.controller.purchase(_monthly);
      await _until(() => fixture.api.contextReads.length == 2);

      fixture.switchToB();
      await fixture.controller.loadPlans();
      final currentRevision = fixture.controller.accountRevision;
      oldContext.complete(
        const BillingPurchaseContext(
          obfuscatedAccountId: _ownerA,
          purchaseAllowed: true,
        ),
      );
      await purchasing;

      expect(fixture.gateway.launchRequests, isEmpty);
      expect(fixture.controller.accountRevision, currentRevision);
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.purchaseAllowed, isTrue);
      expect(fixture.controller.messageKey, isNull);
    },
  );

  for (final sameUser in <bool>[false, true]) {
    test(
      'late verification is ignored after ${sameUser ? 'a new session for the same user' : 'an account change'}',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final verification = Completer<BillingVerification>();
        fixture.api.onVerify = (_, _) => verification.future;
        await fixture.controller.loadPlans();
        fixture.gateway.emitPurchase(_purchase());
        await _until(() => fixture.api.verifications.length == 1);

        fixture.account = BillingAccount(
          userId: sameUser ? 'user-a' : 'user-b',
          accessToken: 'session-b',
          scope: Object(),
        );
        if (sameUser) {
          fixture.api.contexts['session-b'] = const BillingPurchaseContext(
            obfuscatedAccountId: _ownerA,
            purchaseAllowed: true,
          );
        }
        fixture.controller.syncAccount();
        await fixture.controller.loadPlans();
        verification.complete(
          BillingVerification(
            purchaseStatus: 'verified',
            subscription: _active(),
          ),
        );
        await _drainEvents();

        expect(fixture.controller.subscription?.hasAccess, isFalse);
        expect(fixture.controller.purchaseAllowed, isTrue);
        expect(fixture.controller.messageKey, isNull);
        expect(fixture.controller.isBusy, isFalse);
        expect(fixture.gateway.invalidations, 2);
      },
    );
  }

  test(
    'changing account cancels native preparation before the payment sheet opens',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final preparation = Completer<void>();
      fixture.gateway.onLaunch = (_, _) => preparation.future;
      await fixture.controller.loadPlans();
      final purchasing = fixture.controller.purchase(_monthly);
      await _until(() => fixture.gateway.launchRequests.length == 1);

      fixture.switchToB();
      preparation.complete();
      await purchasing;
      expect(fixture.gateway.invalidations, 2);
      expect(fixture.gateway.openedOwners, isEmpty);
      expect(fixture.controller.subscription, isNull);
      expect(fixture.controller.isBusy, isFalse);
      expect(fixture.controller.messageKey, isNull);
    },
  );

  test(
    'foreign purchases and foreign cancellation never affect a checkout',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      await fixture.controller.purchase(_monthly);
      fixture.gateway.emitPurchase(_purchase(owner: _ownerB));
      fixture.gateway.emit(
        const PlayBillingEvent(type: 'cancelled', obfuscatedAccountId: _ownerB),
      );
      await _drainEvents();

      expect(fixture.api.verifications, isEmpty);
      expect(fixture.controller.isBusy, isTrue);
      expect(fixture.controller.subscription?.hasAccess, isFalse);

      fixture.gateway.emit(
        const PlayBillingEvent(type: 'cancelled', obfuscatedAccountId: _ownerA),
      );
      await _until(() => !fixture.controller.isBusy);
      fixture.gateway.owned = <PlayPurchase>[_purchase(owner: _ownerB)];
      await fixture.controller.restorePurchases();
      expect(fixture.api.verifications, isEmpty);
      // H-R13-01-01: the foreign receipt still blocks checkout natively.
      expect(
        fixture.controller.messageKey,
        BillingController.playExistingReceiptMessageKey,
      );
    },
  );

  test(
    'empty recovery with the checkout owner releases the waiting state',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      await fixture.controller.purchase(_monthly);
      expect(fixture.controller.isBusy, isTrue);

      fixture.gateway.emit(
        const PlayBillingEvent(type: 'purchases', obfuscatedAccountId: _ownerA),
      );
      await _until(() => !fixture.controller.isBusy);
      expect(fixture.api.verifications, isEmpty);
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      await fixture.controller.restorePurchases();
      expect(fixture.gateway.ownedQueries, 1);
    },
  );

  test(
    'checkout-owner recovery with only foreign receipts releases waiting without verifying them',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      await fixture.controller.purchase(_monthly);

      fixture.gateway.emit(
        PlayBillingEvent(
          type: 'purchases',
          obfuscatedAccountId: _ownerB,
          purchases: [_purchase(owner: _ownerB)],
        ),
      );
      await _drainEvents();
      expect(fixture.controller.isBusy, isTrue);

      fixture.gateway.emit(
        PlayBillingEvent(
          type: 'purchases',
          obfuscatedAccountId: _ownerA,
          purchases: [_purchase(owner: _ownerB)],
        ),
      );
      await _until(() => !fixture.controller.isBusy);

      expect(fixture.api.verifications, isEmpty);
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      await fixture.controller.restorePurchases();
      expect(fixture.gateway.ownedQueries, 1);
      expect(fixture.controller.messageKey, 'billing.restoreEmpty');
      expect(fixture.controller.isBusy, isFalse);
    },
  );

  for (final sameUser in <bool>[false, true]) {
    test(
      '${sameUser ? 'a new scope for the same user' : 'a new account'} handles cancellation and purchase before an old verification finishes',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final oldVerification = Completer<BillingVerification>();
        final currentSubscription = _active(
          expiresAt: DateTime.utc(2099, 3, 1),
        );
        fixture.api.onVerify = (_, token) => token == 'old-purchase'
            ? oldVerification.future
            : Future.value(
                BillingVerification(
                  purchaseStatus: 'verified',
                  subscription: currentSubscription,
                ),
              );
        await fixture.controller.loadPlans();
        fixture.gateway.emitPurchase(_purchase(token: 'old-purchase'));
        await _until(() => fixture.api.verifications.length == 1);

        final currentOwner = sameUser ? _ownerA : _ownerB;
        fixture.account = BillingAccount(
          userId: sameUser ? 'user-a' : 'user-b',
          accessToken: 'session-b',
          scope: Object(),
        );
        fixture.api.contexts['session-b'] = BillingPurchaseContext(
          obfuscatedAccountId: currentOwner,
          purchaseAllowed: true,
        );
        fixture.controller.syncAccount();
        await fixture.controller.loadPlans();
        await fixture.controller.purchase(_monthly);
        fixture.gateway.emit(
          PlayBillingEvent(
            type: 'cancelled',
            obfuscatedAccountId: currentOwner,
          ),
        );
        await _until(
          () => fixture.controller.messageKey == 'billing.cancelled',
        );
        expect(fixture.controller.isBusy, isFalse);
        expect(oldVerification.isCompleted, isFalse);

        await fixture.controller.purchase(_monthly);
        fixture.gateway.emitPurchase(
          _purchase(owner: currentOwner, token: 'current-purchase'),
        );
        await _until(
          () => identical(fixture.controller.subscription, currentSubscription),
        );
        expect(fixture.controller.isBusy, isFalse);
        expect(fixture.controller.messageKey, 'billing.success');
        expect(fixture.api.verifications, hasLength(2));
        expect(fixture.api.verifications.last.accessToken, 'session-b');
        expect(oldVerification.isCompleted, isFalse);

        oldVerification.complete(
          BillingVerification(
            purchaseStatus: 'verified',
            subscription: _active(),
          ),
        );
        await _drainEvents();
        expect(fixture.controller.subscription, same(currentSubscription));
        expect(fixture.controller.messageKey, 'billing.success');
        expect(fixture.controller.isBusy, isFalse);
      },
    );
  }

  for (final verifiedAccess in <bool>[false, true]) {
    test(
      'a delayed subscription read cannot replace newer verified access=$verifiedAccess',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final staleSubscription = verifiedAccess ? _inactive : _active();
        final currentSubscription = verifiedAccess ? _active() : _inactive;
        fixture.api.subscriptions['session-a'] = staleSubscription;
        final staleRead = Completer<BillingSubscription>();
        var reads = 0;
        fixture.api.onSubscription = (token) => ++reads == 1
            ? staleRead.future
            : Future.value(fixture.api.subscriptions[token]!);
        fixture.api.onContext = (token) async => BillingPurchaseContext(
          obfuscatedAccountId: _ownerA,
          purchaseAllowed: !fixture.api.subscriptions[token]!.hasAccess,
        );
        fixture.api.onVerify = (token, _) async {
          fixture.api.subscriptions[token] = currentSubscription;
          return BillingVerification(
            purchaseStatus: 'verified',
            subscription: currentSubscription,
          );
        };

        final loading = fixture.controller.loadPlans();
        await _until(() => reads == 1);
        fixture.gateway.emitPurchase(_purchase());
        await _drainEvents();
        expect(fixture.api.verifications, isEmpty);
        staleRead.complete(staleSubscription);
        await loading;
        await _until(
          () => identical(fixture.controller.subscription, currentSubscription),
        );
        await _until(() => !fixture.controller.isBusy);
        expect(fixture.controller.subscription, same(currentSubscription));
        expect(
          fixture.controller.messageKey,
          verifiedAccess ? 'billing.success' : 'billing.inactive',
        );
        // The pre-verification context may still prohibit checkout. Only a
        // fresh server context can enable it after the entitlement changes.
        expect(fixture.controller.purchaseAllowed, isFalse);
        expect(fixture.controller.isBusy, isFalse);
        await fixture.controller.refreshSubscription();
        expect(fixture.controller.subscription, same(currentSubscription));
        expect(fixture.controller.purchaseAllowed, !verifiedAccess);

        // Reads issued after verification may still refresh the entitlement.
        fixture.api.subscriptions['session-a'] = staleSubscription;
        await fixture.controller.refreshSubscription();
        expect(fixture.controller.subscription, same(staleSubscription));
        expect(fixture.controller.isBusy, isFalse);
      },
    );
  }

  for (final newerReadFirst in <bool>[false, true]) {
    test(
      'subscription reads serialize when newer response becomes ready ${newerReadFirst ? 'first' : 'last'}',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final olderRead = Completer<BillingSubscription>();
        final newerRead = Completer<BillingSubscription>();
        final context = Completer<BillingPurchaseContext>();
        final currentSubscription = _active();
        var reads = 0;
        fixture.api.onSubscription = (_) =>
            ++reads == 1 ? olderRead.future : newerRead.future;
        fixture.api.onContext = (_) => context.future;
        fixture.api.verification = BillingVerification(
          purchaseStatus: 'verified',
          subscription: currentSubscription,
        );
        final loading = fixture.controller.loadPlans();
        await _until(() => reads == 1);
        fixture.gateway.emitPurchase(_purchase());
        await _drainEvents();
        expect(reads, 1);
        if (newerReadFirst) {
          newerRead.complete(currentSubscription);
        }
        olderRead.complete(_inactive);
        await _until(() => reads == 2);
        if (!newerReadFirst) {
          newerRead.complete(currentSubscription);
        }
        await _until(() => fixture.api.contextReads.length == 2);
        expect(fixture.api.verifications, isEmpty);
        expect(fixture.controller.subscription, same(currentSubscription));

        context.complete(
          const BillingPurchaseContext(
            obfuscatedAccountId: _ownerA,
            purchaseAllowed: false,
          ),
        );
        await loading;
        await _until(() => !fixture.controller.isBusy);
        expect(fixture.controller.subscription, same(currentSubscription));
      },
    );
  }

  test(
    'a recovered server subscription supersedes an outstanding subscription read',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final staleRead = Completer<BillingSubscription>();
      var readStarted = false;
      fixture.api.onSubscription = (_) {
        readStarted = true;
        return staleRead.future;
      };
      final loading = fixture.controller.loadPlans();
      await _until(() => readStarted);
      final recovered = _active();
      fixture.controller.acceptRecoveredSubscription(
        recovered: recovered,
        purchaseStatus: 'verified',
        purchase: _purchase(),
      );

      staleRead.complete(_inactive);
      await loading;

      expect(fixture.controller.subscription, same(recovered));
      expect(fixture.controller.messageKey, 'billing.restored');
      expect(fixture.controller.purchaseAllowed, isFalse);
      expect(fixture.controller.isBusy, isFalse);
    },
  );

  test(
    'a subscription read requested during verification starts after the server mutation',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      final catalog = Completer<List<PlaySubscriptionPlan>>();
      fixture.gateway.onQueryPlans = () => catalog.future;
      final verification = Completer<BillingVerification>();
      fixture.api.onVerify = (_, _) => verification.future;
      final loading = fixture.controller.loadPlans();
      fixture.gateway.emitPurchase(_purchase());
      await _until(() => fixture.api.verifications.length == 1);

      final currentRead = Completer<BillingSubscription>();
      var readStarted = false;
      fixture.api.onSubscription = (_) {
        readStarted = true;
        return currentRead.future;
      };
      catalog.complete(const [_monthly]);
      await _drainEvents();
      expect(readStarted, isFalse);

      final currentSubscription = _active();
      verification.complete(
        BillingVerification(
          purchaseStatus: 'verified',
          subscription: currentSubscription,
        ),
      );
      await _until(
        () => identical(fixture.controller.subscription, currentSubscription),
      );
      await _until(() => readStarted);
      currentRead.complete(currentSubscription);
      await loading;
      expect(fixture.controller.subscription, same(currentSubscription));
      expect(fixture.controller.messageKey, 'billing.success');
      expect(fixture.controller.isBusy, isFalse);
    },
  );

  for (final newAccess in [false, true]) {
    for (final secondCompletesFirst in [false, true]) {
      test(
        'R11-01 distinct tokens serialize common entitlement access=$newAccess secondReadyFirst=$secondCompletesFirst',
        () async {
          final fixture = _Fixture();
          addTearDown(fixture.dispose);
          final old = newAccess ? _inactive : _active();
          final current = newAccess ? _active() : _inactive;
          fixture.api.subscriptions['session-a'] = old;
          await fixture.controller.loadPlans();
          final first = Completer<BillingVerification>();
          final second = Completer<BillingVerification>();
          var inFlight = 0;
          var maximumInFlight = 0;
          var serverSubscription = old;
          fixture.api.onVerify = (_, token) {
            inFlight++;
            if (inFlight > maximumInFlight) {
              maximumInFlight = inFlight;
            }
            final response = token == 'old-token'
                ? first.future
                : second.future;
            if (token == 'new-token') serverSubscription = current;
            return response.whenComplete(() => inFlight--);
          };
          fixture.gateway.owned = [_purchase(token: 'old-token')];
          final restoring = fixture.controller.restorePurchases();
          await _until(() => fixture.api.verifications.length == 1);
          fixture.gateway.emitPurchase(_purchase(token: 'new-token'));
          await _until(
            () => fixture.controller.messageKey == 'billing.verifying',
          );
          await _drainEvents();

          if (secondCompletesFirst) {
            second.complete(
              BillingVerification(
                purchaseStatus: 'verified',
                subscription: current,
              ),
            );
          }
          await _drainEvents();
          // A ready later response must not cause a concurrent server request.
          expect(fixture.api.verifications, hasLength(1));
          expect(fixture.controller.isBusy, isTrue);
          expect(serverSubscription, same(old));
          first.complete(
            BillingVerification(purchaseStatus: 'verified', subscription: old),
          );
          await _until(() => fixture.api.verifications.length == 2);
          if (!secondCompletesFirst) {
            second.complete(
              BillingVerification(
                purchaseStatus: 'verified',
                subscription: current,
              ),
            );
          }
          await restoring;
          await _until(() => !fixture.controller.isBusy);
          expect(maximumInFlight, 1);
          expect(fixture.api.verifications.map((r) => r.purchaseToken), [
            'old-token',
            'new-token',
          ]);
          expect(fixture.controller.subscription, same(current));
          expect(serverSubscription, same(current));
          expect(
            fixture.controller.messageKey,
            newAccess ? 'billing.success' : 'billing.inactive',
          );
        },
      );
    }
  }

  test(
    'R11-01 a failed verification releases the common entitlement queue',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final first = Completer<BillingVerification>();
      final current = _active();
      fixture.api.onVerify = (_, token) => token == 'old-token'
          ? first.future
          : Future.value(
              BillingVerification(
                purchaseStatus: 'verified',
                subscription: current,
              ),
            );
      fixture.gateway.owned = [_purchase(token: 'old-token')];
      final restoring = fixture.controller.restorePurchases();
      await _until(() => fixture.api.verifications.length == 1);
      fixture.gateway.emitPurchase(_purchase(token: 'new-token'));
      await _until(() => fixture.controller.messageKey == 'billing.verifying');
      expect(fixture.api.verifications, hasLength(1));
      first.completeError(
        const ApiException(statusCode: 503, errorCode: 'synthetic'),
      );
      await restoring;
      await _until(() => !fixture.controller.isBusy);
      expect(fixture.api.verifications, hasLength(2));
      expect(fixture.controller.subscription, same(current));
      expect(fixture.controller.messageKey, 'billing.success');
    },
  );

  for (final sameUser in [false, true]) {
    test(
      'R11-01 replacement scope detaches queued tokens sameUser=$sameUser',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final old = Completer<BillingVerification>();
        final current = _active();
        fixture.api.onVerify = (session, _) => session == 'session-a'
            ? old.future
            : Future.value(
                BillingVerification(
                  purchaseStatus: 'verified',
                  subscription: current,
                ),
              );
        fixture.gateway.owned = [_purchase(token: 'old-running')];
        final restoring = fixture.controller.restorePurchases();
        await _until(() => fixture.api.verifications.length == 1);
        fixture.gateway.emitPurchase(_purchase(token: 'old-queued'));
        await _until(
          () => fixture.controller.messageKey == 'billing.verifying',
        );
        final owner = sameUser ? _ownerA : _ownerB;
        fixture.api.contexts['session-b'] = BillingPurchaseContext(
          obfuscatedAccountId: owner,
          purchaseAllowed: true,
        );
        fixture.account = BillingAccount(
          userId: sameUser ? 'user-a' : 'user-b',
          accessToken: 'session-b',
          scope: Object(),
        );
        fixture.controller.syncAccount();
        await fixture.controller.loadPlans();
        fixture.gateway.emitPurchase(
          _purchase(owner: owner, token: 'new-scope'),
        );
        await _until(() => identical(fixture.controller.subscription, current));
        expect(old.isCompleted, isFalse);
        old.complete(
          const BillingVerification(
            purchaseStatus: 'verified',
            subscription: _inactive,
          ),
        );
        await restoring;
        await _drainEvents();
        expect(
          fixture.api.verifications.map(
            (r) => (r.accessToken, r.purchaseToken),
          ),
          [('session-a', 'old-running'), ('session-b', 'new-scope')],
        );
        expect(fixture.controller.subscription, same(current));
        expect(fixture.controller.isBusy, isFalse);
        expect(fixture.controller.messageKey, 'billing.success');
      },
    );
  }

  test(
    'R11-01 reentrant scope replacement cannot dispatch the old verification',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      final current = Completer<BillingVerification>();
      fixture.api.onVerify = (session, _) {
        expect(session, 'session-b');
        return current.future;
      };
      Future<void>? replacement;
      var replaced = false;
      fixture.controller.addListener(() {
        if (replaced || fixture.controller.messageKey != 'billing.verifying') {
          return;
        }
        replaced = true;
        fixture.switchToB();
        replacement = () async {
          await fixture.controller.loadPlans();
          fixture.gateway.emitPurchase(_purchase(owner: _ownerB));
        }();
      });
      fixture.gateway.emitPurchase(_purchase());
      await _until(() => replacement != null);
      await replacement;
      await _until(() => fixture.api.verifications.length == 1);
      expect(fixture.api.verifications.single.accessToken, 'session-b');
      expect(fixture.controller.isBusy, isTrue);
      expect(fixture.controller.messageKey, 'billing.verifying');
      current.complete(
        BillingVerification(
          purchaseStatus: 'verified',
          subscription: _active(),
        ),
      );
      await _until(() => !fixture.controller.isBusy);
      expect(fixture.controller.subscription?.hasAccess, isTrue);
    },
  );

  test(
    'R13-01 unknown owners remain recovery evidence without acquiring account access',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.gateway.owned = [
        _purchase(owner: null, token: 'unbound', suspended: true),
        _purchase(owner: _ownerB, token: 'foreign', suspended: true),
        _purchase(token: 'owned', suspended: true, acknowledged: true),
      ];
      final discovered = await fixture.controller.queryRecoveryPurchases();
      expect(discovered.map((p) => p.obfuscatedAccountId), [
        null,
        _ownerB,
        _ownerA,
      ]);
      expect(discovered.every((p) => p.suspended), isTrue);
      fixture.api.verification = const BillingVerification(
        purchaseStatus: 'verified',
        subscription: _inactive,
      );
      await fixture.controller.restorePurchases();
      expect(fixture.api.verifications.map((r) => r.purchaseToken), ['owned']);
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      // A07-billing-02: a suspended receipt without access is a Play hold.
      expect(
        fixture.controller.messageKey,
        BillingController.playPaymentIssueMessageKey,
      );
    },
  );

  test(
    'a queued cancellation from an earlier session cannot clear a new checkout for the same owner',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final delayed = Completer<BillingVerification>();
      fixture.api.onVerify = (_, _) => delayed.future;
      await fixture.controller.loadPlans();
      fixture.gateway.emitPurchase(_purchase());
      await _until(() => fixture.api.verifications.isNotEmpty);
      fixture.gateway.emit(
        const PlayBillingEvent(type: 'cancelled', obfuscatedAccountId: _ownerA),
      );
      fixture.account = BillingAccount(
        userId: fixture.account!.userId,
        accessToken: fixture.account!.accessToken,
        scope: Object(),
      );
      fixture.controller.syncAccount();
      await fixture.controller.loadPlans();
      await fixture.controller.purchase(_monthly);
      expect(fixture.controller.isBusy, isTrue);
      delayed.complete(
        BillingVerification(
          purchaseStatus: 'verified',
          subscription: _active(),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(fixture.controller.isBusy, isTrue);
      expect(fixture.controller.messageKey, isNot('billing.cancelled'));
      expect(fixture.controller.subscription?.hasAccess, isFalse);
    },
  );

  test('a repeated subscription token is reverified after renewal', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final firstExpiry = DateTime.utc(2099, 1, 1);
    final renewedExpiry = DateTime.utc(2099, 2, 1);
    fixture.api.onVerify = (_, _) async => BillingVerification(
      purchaseStatus: 'verified',
      subscription: _active(
        expiresAt: fixture.api.verifications.length == 1
            ? firstExpiry
            : renewedExpiry,
      ),
    );
    await fixture.controller.loadPlans();
    fixture.gateway.emitPurchase(_purchase());
    await _until(
      () => fixture.controller.subscription?.expiresAt == firstExpiry,
    );

    fixture.gateway.emitPurchase(_purchase(acknowledged: true));
    await _until(
      () => fixture.controller.subscription?.expiresAt == renewedExpiry,
    );
    expect(fixture.api.verifications, hasLength(2));
    expect(
      fixture.api.verifications.map((request) => request.purchaseToken).toSet(),
      hasLength(1),
    );
  });

  test(
    'a Play callback before launch completion remains busy until verification finishes',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final launch = Completer<void>();
      final verification = Completer<BillingVerification>();
      fixture.api.onVerify = (_, _) => verification.future;
      fixture.gateway.onLaunch = (_, _) {
        fixture.gateway.emitPurchase(_purchase());
        return launch.future;
      };
      await fixture.controller.loadPlans();
      final purchasing = fixture.controller.purchase(_monthly);
      await _until(() => fixture.api.verifications.length == 1);

      launch.complete();
      await purchasing;
      expect(fixture.controller.isBusy, isTrue);
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      await fixture.controller.purchase(_monthly);
      expect(fixture.gateway.launchRequests, hasLength(1));

      verification.complete(
        BillingVerification(
          purchaseStatus: 'verified',
          subscription: _active(),
        ),
      );
      await _until(() => !fixture.controller.isBusy);
      expect(fixture.controller.subscription?.hasAccess, isTrue);
    },
  );

  test(
    'an event and restoration share an in-flight verification of the same token',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final verification = Completer<BillingVerification>();
      fixture.api.onVerify = (_, _) => verification.future;
      fixture.gateway.owned = <PlayPurchase>[_purchase()];
      final restoring = fixture.controller.restorePurchases();
      await _until(() => fixture.api.verifications.length == 1);

      fixture.gateway.emitPurchase(_purchase());
      await _drainEvents();
      expect(fixture.api.verifications, hasLength(1));
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.isBusy, isTrue);

      verification.complete(
        BillingVerification(
          purchaseStatus: 'verified',
          subscription: _active(),
        ),
      );
      await restoring;
      await _until(() => !fixture.controller.isBusy);
      expect(fixture.api.verifications, hasLength(1));
      expect(fixture.controller.subscription?.hasAccess, isTrue);
    },
  );

  test(
    'restoration revalidates acknowledged purchases and never trusts their local state',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.gateway.owned = <PlayPurchase>[_purchase(acknowledged: true)];
      fixture.api.verification = const BillingVerification(
        purchaseStatus: 'verified',
        subscription: _inactive,
      );

      await fixture.controller.restorePurchases();
      expect(fixture.api.verifications, hasLength(1));
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.messageKey, 'billing.inactive');
    },
  );

  test(
    'a suspended purchased receipt is restored through the server without local access',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.gateway.owned = [_purchase(suspended: true, acknowledged: true)];
      fixture.api.verification = const BillingVerification(
        purchaseStatus: 'verified',
        subscription: _inactive,
      );

      await fixture.controller.restorePurchases();

      expect(fixture.api.verifications, hasLength(1));
      expect(
        fixture.api.verifications.single.purchaseToken,
        'purchase-token-test',
      );
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      // A07-billing-02: a suspended receipt without access is a Play hold.
      expect(
        fixture.controller.messageKey,
        BillingController.playPaymentIssueMessageKey,
      );
      expect(fixture.gateway.openedOwners, isEmpty);
      expect(fixture.controller.isBusy, isFalse);
    },
  );

  test(
    'an unknown verification status cannot grant access through an injected API',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.api.verification = BillingVerification(
        purchaseStatus: 'unexpected',
        subscription: _active(),
      );
      await fixture.controller.loadPlans();
      fixture.gateway.emitPurchase(_purchase());
      await _until(
        () => fixture.controller.messageKey == 'billing.verificationError',
      );

      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.purchaseAllowed, isFalse);
    },
  );

  testWidgets(
    'processing retries use the default delays and stop after five attempts',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.api.verification = _processing;
      fixture.gateway.owned = <PlayPurchase>[_purchase()];
      await fixture.controller.restorePurchases();
      expect(fixture.api.verifications, hasLength(1));

      const delays = <Duration>[
        Duration(seconds: 2),
        Duration(seconds: 4),
        Duration(seconds: 8),
        Duration(seconds: 12),
        Duration(seconds: 16),
      ];
      for (var index = 0; index < delays.length; index++) {
        await tester.pump(delays[index] - const Duration(milliseconds: 1));
        expect(fixture.api.verifications, hasLength(index + 1));
        await tester.pump(const Duration(milliseconds: 1));
        expect(fixture.api.verifications, hasLength(index + 2));
      }
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(6));
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.purchaseAllowed, isFalse);
      fixture.dispose();
    },
  );

  testWidgets(
    'a processing retry grants only verified server access and then stops',
    (tester) async {
      final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
      addTearDown(fixture.dispose);
      fixture.gateway.owned = <PlayPurchase>[_purchase()];
      fixture.api.onVerify = (_, _) async =>
          fixture.api.verifications.length == 1
          ? _processing
          : BillingVerification(
              purchaseStatus: 'verified',
              subscription: _active(),
            );
      await fixture.controller.restorePurchases();
      expect(fixture.controller.subscription?.hasAccess, isFalse);

      await tester.pump(const Duration(seconds: 1));
      expect(fixture.api.verifications, hasLength(2));
      expect(fixture.controller.subscription?.hasAccess, isTrue);
      expect(fixture.controller.subscription?.provider, 'google_play');
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(2));
      expect(fixture.controller.subscription?.hasAccess, isTrue);
      fixture.dispose();
    },
  );

  for (final (serverDelay, expectedDelay) in const <(Duration, Duration)>[
    (Duration(seconds: 5), Duration(seconds: 5)),
    (Duration.zero, Duration(seconds: 2)),
    (Duration(seconds: 61), Duration(seconds: 2)),
  ]) {
    testWidgets(
      'processing Retry-After ${serverDelay.inSeconds}s uses a ${expectedDelay.inSeconds}s delay',
      (tester) async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        fixture.api.verification = BillingVerification(
          purchaseStatus: 'processing',
          subscription: _inactive,
          retryAfter: serverDelay,
        );
        fixture.gateway.owned = <PlayPurchase>[_purchase()];
        await fixture.controller.restorePurchases();
        expect(fixture.api.verifications, hasLength(1));

        await tester.pump(expectedDelay - const Duration(milliseconds: 1));
        expect(fixture.api.verifications, hasLength(1));
        await tester.pump(const Duration(milliseconds: 1));
        expect(fixture.api.verifications, hasLength(2));
        expect(fixture.controller.subscription?.hasAccess, isFalse);
        fixture.dispose();
      },
    );
  }

  for (final status in ['pending', 'processing']) {
    for (final eventFirst in [true, false]) {
      testWidgets(
        'an empty receipt read preserves a $status callback, eventFirst=$eventFirst',
        (tester) async {
          final f = _Fixture(processingRetryDelays: _shortRetryDelays);
          addTearDown(f.dispose);
          await f.controller.loadPlans();
          final read = Completer<void>();
          f.gateway.onQueryOwned = () => read.future;
          final restoring = f.controller.restorePurchases();
          await tester.pump();
          expect(f.gateway.ownedQueries, 1);
          if (!eventFirst) {
            read.complete();
            await restoring;
          }
          f.api.verification = BillingVerification(
            purchaseStatus: status,
            subscription: _inactive,
          );
          f.gateway.emitPurchase(
            _purchase(state: status == 'pending' ? 'pending' : 'purchased'),
          );
          await tester.pump();
          expect(f.api.verifications, hasLength(1));
          expect(f.controller.hasUnsettledPurchase, isTrue);
          if (eventFirst) {
            read.complete();
            await restoring;
          }
          expect(f.controller.hasUnsettledPurchase, isTrue);
          expect(f.controller.purchaseAllowed, isFalse);
          f.api.verification = BillingVerification(
            purchaseStatus: 'verified',
            subscription: _active(),
          );
          await tester.pump(const Duration(seconds: 1));
          expect(
            f.api.verifications,
            hasLength(status == 'processing' ? 2 : 1),
          );
          expect(f.controller.hasUnsettledPurchase, status == 'pending');
          f.dispose();
        },
      );
    }
  }

  testWidgets('a duplicate during a restore keeps the processing timer', (
    tester,
  ) async {
    final f = _Fixture();
    addTearDown(f.dispose);
    f.api.verification = _processing;
    f.gateway.owned = [_purchase()];
    await f.controller.restorePurchases();
    await tester.pump(const Duration(seconds: 1));
    final read = Completer<void>();
    f.gateway.owned = [];
    f.gateway.onQueryOwned = () => read.future;
    final restoring = f.controller.restorePurchases();
    await tester.pump();
    f.gateway.emitPurchase(_purchase(acknowledged: true));
    await tester.pump();
    read.complete();
    await restoring;
    expect(f.controller.hasUnsettledPurchase, isTrue);
    expect(f.api.verifications, hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    expect(f.api.verifications, hasLength(2));
    f.dispose();
  });

  testWidgets('a purchased read advances a pending Play callback', (
    tester,
  ) async {
    final f = _Fixture();
    addTearDown(f.dispose);
    final read = Completer<void>();
    f.gateway.onQueryOwned = () => read.future;
    f.gateway.owned = [_purchase()];
    f.api.verification = const BillingVerification(
      purchaseStatus: 'pending',
      subscription: _inactive,
    );
    final restoring = f.controller.restorePurchases();
    await tester.pump();
    f.gateway.emitPurchase(_purchase(state: 'pending'));
    await tester.pump();
    expect(f.controller.hasUnsettledPurchase, isTrue);
    f.api.verification = BillingVerification(
      purchaseStatus: 'verified',
      subscription: _active(),
    );
    read.complete();
    await restoring;
    expect(f.api.verifications, hasLength(2));
    expect(f.controller.hasUnsettledPurchase, isFalse);
    expect(f.controller.subscription?.hasAccess, isTrue);
    f.dispose();
  });

  testWidgets(
    'a late read merges other receipts without retrying a processing token early',
    (tester) async {
      final f = _Fixture();
      addTearDown(f.dispose);
      final read = Completer<void>();
      f.gateway.onQueryOwned = () => read.future;
      f.gateway.owned = [_purchase(), _purchase(token: 'other')];
      f.api.onVerify = (_, token) async => token == 'other'
          ? const BillingVerification(
              purchaseStatus: 'verified',
              subscription: _inactive,
            )
          : _processing;
      final restoring = f.controller.restorePurchases();
      await tester.pump();
      f.gateway.emitPurchase(_purchase());
      await tester.pump();
      read.complete();
      await restoring;
      expect(f.api.verifications.map((r) => r.purchaseToken), [
        'purchase-token-test',
        'other',
      ]);
      expect(f.controller.hasUnsettledPurchase, isTrue);
      expect(f.controller.purchaseAllowed, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(f.api.verifications, hasLength(3));
      expect(f.api.verifications.last.purchaseToken, 'purchase-token-test');
      f.dispose();
    },
  );

  testWidgets(
    'an older restore and its callbacks cannot change a new session',
    (tester) async {
      final f = _Fixture();
      addTearDown(f.dispose);
      final read = Completer<void>();
      f.gateway.onQueryOwned = () => read.future;
      f.api.verification = _processing;
      final restoring = f.controller.restorePurchases();
      await tester.pump();
      f.gateway.emitPurchase(_purchase());
      await tester.pump();
      expect(f.controller.hasUnsettledPurchase, isTrue);
      f.switchToB();
      await f.controller.loadPlans();
      read.complete();
      await restoring;
      await tester.pump(const Duration(minutes: 2));
      expect(f.controller.hasUnsettledPurchase, isFalse);
      expect(f.controller.purchaseAllowed, isTrue);
      expect(f.api.verifications, hasLength(1));
      f.dispose();
    },
  );

  for (final contextFailure in [true, false]) {
    testWidgets(
      'failed restore preserves processing delay and budget, contextFailure=$contextFailure',
      (tester) async {
        final f = _Fixture(processingRetryDelays: _shortRetryDelays);
        addTearDown(f.dispose);
        f.api.verification = const BillingVerification(
          purchaseStatus: 'processing',
          subscription: _inactive,
          retryAfter: Duration(seconds: 5),
        );
        f.gateway.owned = [_purchase()];
        await f.controller.restorePurchases();
        await tester.pump(const Duration(seconds: 5));
        expect(f.api.verifications, hasLength(2));
        await tester.pump(const Duration(seconds: 2));
        if (contextFailure) {
          f.api.onContext = (_) async => throw const ApiException(
            statusCode: 503,
            errorCode: 'google_play_unavailable',
          );
        } else {
          f.gateway.onQueryOwned = () async =>
              throw const PlayBillingException('network');
        }
        await f.controller.restorePurchases();
        expect(f.controller.hasUnsettledPurchase, isTrue);
        await tester.pump(const Duration(milliseconds: 2999));
        expect(f.api.verifications, hasLength(2));
        await tester.pump(const Duration(milliseconds: 1));
        expect(f.api.verifications, hasLength(3));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(seconds: 5));
        }
        expect(f.api.verifications, hasLength(6));
        expect(f.controller.purchaseAllowed, isFalse);
        f.dispose();
      },
    );
  }

  testWidgets(
    'processing verification survives a failed context refresh for the same account',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.controller.loadPlans();
      fixture.api.verification = _processing;
      fixture.gateway.owned = <PlayPurchase>[_purchase()];
      await fixture.controller.restorePurchases();
      expect(fixture.api.verifications, hasLength(1));

      fixture.api.onContext = (_) async => throw const ApiException(
        statusCode: 503,
        errorCode: 'google_play_unavailable',
      );
      await fixture.controller.refreshSubscription();
      expect(fixture.controller.purchaseAllowed, isFalse);
      expect(fixture.controller.messageKey, 'guest.serviceUnavailable');
      fixture.api.verification = BillingVerification(
        purchaseStatus: 'verified',
        subscription: _active(),
      );

      await tester.pump(const Duration(seconds: 2));
      expect(fixture.api.verifications, hasLength(2));
      expect(fixture.api.verifications.last.accessToken, 'session-a');
      expect(
        fixture.api.verifications.last.purchaseToken,
        'purchase-token-test',
      );
      expect(fixture.controller.subscription?.hasAccess, isTrue);
      expect(fixture.controller.purchaseAllowed, isFalse);

      fixture.api.subscriptions['session-a'] = _active();
      await fixture.controller.purchase(_monthly);
      expect(fixture.gateway.launchRequests, isEmpty);
      expect(fixture.controller.purchaseAllowed, isFalse);
      expect(fixture.controller.subscription?.hasAccess, isTrue);
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(2));
      fixture.dispose();
    },
  );

  for (final outcome in <String>['pending', 'error']) {
    testWidgets('$outcome does not start processing retries', (tester) async {
      final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
      addTearDown(fixture.dispose);
      fixture.gateway.owned = <PlayPurchase>[_purchase(state: 'pending')];
      if (outcome == 'pending') {
        fixture.api.verification = const BillingVerification(
          purchaseStatus: 'pending',
          subscription: _inactive,
        );
      } else {
        fixture.api.onVerify = (_, _) async => throw const ApiException(
          statusCode: 503,
          errorCode: 'google_play_unavailable',
        );
      }
      await fixture.controller.restorePurchases();
      await tester.pump(const Duration(minutes: 2));

      expect(fixture.api.verifications, hasLength(1));
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.purchaseAllowed, isFalse);
      fixture.dispose();
    });
  }

  testWidgets('a processing retry that becomes pending stops retrying', (
    tester,
  ) async {
    final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
    addTearDown(fixture.dispose);
    fixture.gateway.owned = <PlayPurchase>[_purchase()];
    fixture.api.onVerify = (_, _) async => fixture.api.verifications.length == 1
        ? _processing
        : const BillingVerification(
            purchaseStatus: 'pending',
            subscription: _inactive,
          );
    await fixture.controller.restorePurchases();
    await tester.pump(const Duration(seconds: 1));
    expect(fixture.api.verifications, hasLength(2));
    expect(fixture.controller.messageKey, 'billing.pending');

    await tester.pump(const Duration(minutes: 2));
    expect(fixture.api.verifications, hasLength(2));
    expect(fixture.controller.purchaseAllowed, isFalse);
    fixture.dispose();
  });

  testWidgets('a processing retry that fails stops retrying', (tester) async {
    final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
    addTearDown(fixture.dispose);
    fixture.gateway.owned = <PlayPurchase>[_purchase()];
    fixture.api.onVerify = (_, _) async {
      if (fixture.api.verifications.length == 1) return _processing;
      throw const ApiException(
        statusCode: 503,
        errorCode: 'google_play_unavailable',
      );
    };
    await fixture.controller.restorePurchases();
    await tester.pump(const Duration(seconds: 1));
    expect(fixture.api.verifications, hasLength(2));
    expect(fixture.controller.messageKey, 'billing.verificationError');

    await tester.pump(const Duration(minutes: 2));
    expect(fixture.api.verifications, hasLength(2));
    expect(fixture.controller.purchaseAllowed, isFalse);
    fixture.dispose();
  });

  testWidgets('account change cancels scheduled processing retries', (
    tester,
  ) async {
    final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
    addTearDown(fixture.dispose);
    fixture.api.verification = _processing;
    fixture.gateway.owned = <PlayPurchase>[_purchase()];
    await fixture.controller.restorePurchases();
    expect(fixture.api.verifications, hasLength(1));

    fixture.switchToB();
    await tester.pump(const Duration(minutes: 2));
    expect(fixture.api.verifications, hasLength(1));
    expect(fixture.controller.subscription, isNull);
    expect(fixture.controller.messageKey, isNull);
    fixture.dispose();
  });

  testWidgets('disposal cancels scheduled processing retries', (tester) async {
    final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
    addTearDown(fixture.dispose);
    fixture.api.verification = _processing;
    fixture.gateway.owned = <PlayPurchase>[_purchase()];
    await fixture.controller.restorePurchases();
    fixture.dispose();

    await tester.pump(const Duration(minutes: 2));
    expect(fixture.api.verifications, hasLength(1));
  });

  testWidgets(
    'foreground restores fresh SDK purchases for a pending transaction',
    (tester) async {
      final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
      addTearDown(fixture.dispose);
      fixture.api.verification = const BillingVerification(
        purchaseStatus: 'pending',
        subscription: _inactive,
      );
      fixture.gateway.owned = <PlayPurchase>[
        _purchase(token: 'before-background'),
      ];
      await fixture.controller.restorePurchases();
      expect(fixture.gateway.ownedQueries, 1);

      fixture.controller.onAppPaused();
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(1));
      fixture.gateway.owned = <PlayPurchase>[_purchase(token: 'after-resume')];
      fixture.api.verification = BillingVerification(
        purchaseStatus: 'verified',
        subscription: _active(),
      );
      await fixture.controller.onAppResumed();

      expect(fixture.gateway.ownedQueries, 2);
      expect(fixture.api.verifications, hasLength(2));
      expect(fixture.api.verifications.last.purchaseToken, 'after-resume');
      expect(fixture.controller.subscription?.hasAccess, isTrue);
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(2));
      fixture.dispose();
    },
  );

  testWidgets(
    'processing resume preserves Retry-After and the five-retry budget despite SDK callbacks',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.api.verification = const BillingVerification(
        purchaseStatus: 'processing',
        subscription: _inactive,
        retryAfter: Duration(seconds: 5),
      );
      fixture.gateway.owned = <PlayPurchase>[_purchase()];
      await fixture.controller.restorePurchases();
      fixture.gateway.emitPurchase(_purchase());
      await tester.pump();
      expect(fixture.api.verifications, hasLength(1));

      await tester.pump(const Duration(seconds: 5));
      expect(fixture.api.verifications, hasLength(2));
      fixture.controller.onAppPaused();
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(2));

      await fixture.controller.onAppResumed();
      expect(fixture.gateway.ownedQueries, 1);
      expect(fixture.api.verifications, hasLength(2));
      await tester.pump(const Duration(milliseconds: 4999));
      expect(fixture.api.verifications, hasLength(2));
      await tester.pump(const Duration(milliseconds: 1));
      expect(fixture.api.verifications, hasLength(3));
      for (var calls = 4; calls <= 6; calls++) {
        await tester.pump(const Duration(seconds: 5));
        expect(fixture.api.verifications, hasLength(calls));
      }
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(6));

      fixture.gateway.emitPurchase(_purchase(acknowledged: true));
      await tester.pump();
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.gateway.ownedQueries, 1);
      expect(fixture.api.verifications, hasLength(6));
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.purchaseAllowed, isFalse);

      // The budget spent, the next return to the foreground restores it.
      fixture.api.verification = BillingVerification(
        purchaseStatus: 'verified',
        subscription: _active(),
      );
      fixture.controller.onAppPaused();
      await fixture.controller.onAppResumed();
      expect(fixture.gateway.ownedQueries, 2);
      expect(fixture.api.verifications, hasLength(7));
      expect(fixture.controller.subscription?.hasAccess, isTrue);
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(7));
      fixture.dispose();
    },
  );

  testWidgets(
    'a purchase still processing after its last retry is verified again on '
    'resume, with a new budget',
    (tester) async {
      final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
      addTearDown(fixture.dispose);
      fixture.api.verification = _processing;
      fixture.gateway.owned = <PlayPurchase>[_purchase()];
      await fixture.controller.restorePurchases();
      await tester.pump(const Duration(minutes: 2));
      final int budget = fixture.api.verifications.length;
      expect(budget, 1 + _shortRetryDelays.length);
      expect(fixture.controller.hasUnsettledPurchase, isTrue);
      expect(fixture.controller.purchaseAllowed, isFalse);

      fixture.controller.onAppPaused();
      await fixture.controller.onAppResumed();
      expect(fixture.gateway.ownedQueries, 2);
      expect(fixture.api.verifications, hasLength(budget + 1));
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(2 * budget));

      fixture.api.verification = BillingVerification(
        purchaseStatus: 'verified',
        subscription: _active(),
      );
      fixture.controller.onAppPaused();
      await fixture.controller.onAppResumed();
      expect(fixture.api.verifications, hasLength(2 * budget + 1));
      expect(fixture.controller.subscription?.hasAccess, isTrue);
      expect(fixture.controller.hasUnsettledPurchase, isFalse);
      fixture.dispose();
    },
  );

  testWidgets(
    'SDK pending-to-purchased progression waits for in-flight verification then verifies once',
    (tester) async {
      final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
      addTearDown(fixture.dispose);
      final initialVerification = Completer<BillingVerification>();
      fixture.gateway.owned = <PlayPurchase>[_purchase(state: 'pending')];
      fixture.api.onVerify = (_, _) => fixture.api.verifications.length == 1
          ? initialVerification.future
          : Future.value(
              BillingVerification(
                purchaseStatus: 'verified',
                subscription: _active(),
              ),
            );
      final restoring = fixture.controller.restorePurchases();
      await tester.pump();
      expect(fixture.api.verifications, hasLength(1));
      expect(fixture.controller.subscription?.hasAccess, isFalse);

      fixture.gateway.owned = <PlayPurchase>[_purchase()];
      fixture.gateway.emitPurchase(_purchase());
      await tester.pump();
      expect(fixture.api.verifications, hasLength(1));
      initialVerification.complete(
        const BillingVerification(
          purchaseStatus: 'pending',
          subscription: _inactive,
        ),
      );
      await restoring;
      await tester.pump();

      expect(fixture.api.verifications, hasLength(2));
      expect(
        fixture.api.verifications
            .map((request) => request.purchaseToken)
            .toSet(),
        <String>{'purchase-token-test'},
      );
      expect(fixture.controller.subscription?.hasAccess, isTrue);
      expect(fixture.controller.isBusy, isFalse);
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(2));
      fixture.dispose();
    },
  );

  testWidgets(
    'resuming during a blocked catalog load restarts processing retries after loading',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.api.verification = _processing;
      fixture.gateway.owned = <PlayPurchase>[_purchase()];
      await fixture.controller.restorePurchases();
      expect(fixture.api.verifications, hasLength(1));

      final catalog = Completer<List<PlaySubscriptionPlan>>();
      fixture.gateway.onQueryPlans = () => catalog.future;
      final loading = fixture.controller.loadPlans();
      await tester.pump();
      expect(fixture.controller.isLoadingCatalog, isTrue);
      expect(fixture.controller.isBusy, isTrue);

      fixture.controller.onAppPaused();
      await tester.pump(const Duration(seconds: 10));
      expect(fixture.api.verifications, hasLength(1));
      await fixture.controller.onAppResumed();
      await tester.pump(const Duration(seconds: 2));
      expect(fixture.api.verifications, hasLength(1));
      expect(fixture.controller.isLoadingCatalog, isTrue);

      catalog.complete(const <PlaySubscriptionPlan>[_monthly]);
      await loading;
      expect(fixture.controller.isLoadingCatalog, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(fixture.api.verifications, hasLength(2));
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      expect(fixture.controller.purchaseAllowed, isFalse);
      fixture.dispose();
    },
  );

  testWidgets(
    'a processing response arriving in background does not schedule retries',
    (tester) async {
      final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
      addTearDown(fixture.dispose);
      final verification = Completer<BillingVerification>();
      fixture.api.onVerify = (_, _) => verification.future;
      fixture.gateway.owned = <PlayPurchase>[_purchase()];
      final restoring = fixture.controller.restorePurchases();
      await tester.pump();
      expect(fixture.api.verifications, hasLength(1));

      fixture.controller.onAppPaused();
      verification.complete(_processing);
      await restoring;
      await tester.pump(const Duration(minutes: 2));
      expect(fixture.api.verifications, hasLength(1));
      expect(fixture.controller.subscription?.hasAccess, isFalse);
      fixture.dispose();
    },
  );

  for (final unsettledStatus in <String>['pending', 'processing']) {
    testWidgets(
      'a verified second token does not clear an earlier $unsettledStatus purchase',
      (tester) async {
        final fixture = _Fixture(processingRetryDelays: _shortRetryDelays);
        addTearDown(fixture.dispose);
        await fixture.controller.loadPlans();
        fixture.gateway.owned = <PlayPurchase>[
          _purchase(token: 'unsettled-token', state: 'pending'),
          _purchase(token: 'verified-token'),
        ];
        fixture.api.onVerify = (_, token) async => BillingVerification(
          purchaseStatus: token == 'unsettled-token'
              ? unsettledStatus
              : 'verified',
          subscription: _inactive,
        );
        await fixture.controller.restorePurchases();

        expect(fixture.api.verifications, hasLength(2));
        expect(fixture.controller.subscription?.hasAccess, isFalse);
        expect(fixture.controller.purchaseAllowed, isFalse);
        await fixture.controller.purchase(_monthly);
        expect(fixture.gateway.launchRequests, isEmpty);
        fixture.dispose();
      },
    );
  }
}

class _Fixture {
  _Fixture({
    List<Duration>? processingRetryDelays,
    Future<String?>? Function(Object)? networkMessage,
  }) {
    controller = processingRetryDelays == null
        ? BillingController(
            gateway: gateway,
            api: api,
            currentAccount: () => account,
            networkMessage: networkMessage,
          )
        : BillingController(
            gateway: gateway,
            api: api,
            currentAccount: () => account,
            processingRetryDelays: processingRetryDelays,
            networkMessage: networkMessage,
          );
  }

  BillingAccount? account = BillingAccount(
    userId: 'user-a',
    accessToken: 'session-a',
    scope: Object(),
  );
  final gateway = _FakeGateway();
  final api = _FakeApi();
  late final BillingController controller;
  bool _disposed = false;

  void switchToB() {
    account = BillingAccount(
      userId: 'user-b',
      accessToken: 'session-b',
      scope: Object(),
    );
    controller.syncAccount();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    controller.dispose();
  }
}

class _VerificationRequest {
  const _VerificationRequest(this.accessToken, this.purchaseToken);
  final String accessToken;
  final String purchaseToken;
}

class _FakeApi implements BillingApiRepository {
  final subscriptions = <String, BillingSubscription>{
    'session-a': _inactive,
    'session-b': _inactive,
  };
  final contexts = <String, BillingPurchaseContext>{
    'session-a': const BillingPurchaseContext(
      obfuscatedAccountId: _ownerA,
      purchaseAllowed: true,
    ),
    'session-b': const BillingPurchaseContext(
      obfuscatedAccountId: _ownerB,
      purchaseAllowed: true,
    ),
  };
  final contextReads = <String>[];
  final verifications = <_VerificationRequest>[];
  BillingVerification verification = BillingVerification(
    purchaseStatus: 'verified',
    subscription: _active(),
  );
  Future<BillingPurchaseContext> Function(String)? onContext;
  Future<BillingSubscription> Function(String)? onSubscription;
  Future<BillingVerification> Function(String, String)? onVerify;

  @override
  Future<BillingSubscription> getSubscription(String token) async =>
      onSubscription == null
      ? subscriptions[token]!
      : await onSubscription!(token);

  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async {
    contextReads.add(token);
    return onContext == null ? contexts[token]! : await onContext!(token);
  }

  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) async {
    verifications.add(_VerificationRequest(token, purchaseToken));
    return onVerify == null
        ? verification
        : await onVerify!(token, purchaseToken);
  }
}

class _FakeGateway implements PlayBillingGateway, BillingSessionGateway {
  final _events = StreamController<PlayBillingEvent>.broadcast(sync: true);
  final launchRequests = <String>[];
  final openedOwners = <String>[];
  List<PlayPurchase> owned = <PlayPurchase>[];
  Future<List<PlaySubscriptionPlan>> Function()? onQueryPlans;
  Future<void> Function(PlaySubscriptionPlan, String)? onLaunch;
  Future<void> Function()? onQueryOwned;
  int invalidations = 0;
  int ownedQueries = 0;

  void emit(PlayBillingEvent event) => _events.add(event);

  void emitPurchase(PlayPurchase purchase) => emit(
    PlayBillingEvent(type: 'purchases', purchases: <PlayPurchase>[purchase]),
  );

  @override
  Stream<PlayBillingEvent> get events => _events.stream;

  @override
  Future<List<PlaySubscriptionPlan>> queryPlans() async => onQueryPlans == null
      ? const <PlaySubscriptionPlan>[_monthly]
      : await onQueryPlans!();

  @override
  Future<void> launchSubscription({
    required PlaySubscriptionPlan plan,
    required String obfuscatedAccountId,
  }) async {
    final generation = invalidations;
    launchRequests.add(obfuscatedAccountId);
    if (onLaunch != null) await onLaunch!(plan, obfuscatedAccountId);
    if (generation != invalidations) {
      throw const PlayBillingException('cancelled');
    }
    openedOwners.add(obfuscatedAccountId);
  }

  @override
  Future<List<PlayPurchase>> queryOwnedPurchases() async {
    ownedQueries++;
    if (onQueryOwned != null) await onQueryOwned!();
    return List<PlayPurchase>.of(owned);
  }

  @override
  Future<void> invalidateAccount() async {
    invalidations++;
  }

  @override
  Future<void> openSubscriptionManagement() async {}

  @override
  void dispose() {
    unawaited(_events.close());
  }
}
