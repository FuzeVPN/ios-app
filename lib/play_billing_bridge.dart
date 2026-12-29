import 'package:flutter/services.dart';
import 'core/ios_services.dart';
import 'core/play_billing.dart';

class NativePlayBillingGateway
    implements StoreKitGateway, BillingSessionGateway {
  NativePlayBillingGateway({this.appStoreEnabled = IosServices.appStore});

  final bool appStoreEnabled;
  bool get _disabled =>
      BillingStore.current == BillingStore.appStore && !appStoreEnabled;

  static const _methods = MethodChannel('com.fuzevpn/billing');
  static const _events = EventChannel('com.fuzevpn/billing/events');
  late final Stream<PlayBillingEvent>
  _stream = _events.receiveBroadcastStream().map((event) {
    if (event is! Map) throw const PlayBillingException('invalid_response');
    final type = event['type'];
    if (type == 'purchaseIntent' &&
        BillingStore.current == BillingStore.appStore) {
      final plan = event['basePlanId'];
      return PlayBillingEvent(
        type: 'purchaseIntent',
        basePlanId: plan is String ? plan : null,
      );
    }
    if (type == 'revoked' && BillingStore.current == BillingStore.appStore) {
      // An unrelated update cannot complete a payment sheet, even if its
      // owner is missing or malformed. Never decode a receipt from it.
      final owner = event['obfuscatedAccountId'];
      return PlayBillingEvent(
        type: 'revoked',
        obfuscatedAccountId: owner is String? ? owner : '',
      );
    }
    if (!const ['purchases', 'cancelled', 'error'].contains(type) &&
        !(type == 'pending' && BillingStore.current == BillingStore.appStore)) {
      throw const PlayBillingException('invalid_response');
    }
    return PlayBillingEvent(
      type: type as String,
      purchases: type == 'purchases'
          ? _purchases(event['purchases'])
          : const [],
      code: _safeCode(event['code']),
      obfuscatedAccountId: event['obfuscatedAccountId'] as String?,
    );
  });
  @override
  Stream<PlayBillingEvent> get events =>
      _disabled ? const Stream.empty() : _stream;
  @override
  Future<List<PlaySubscriptionPlan>> queryPlans() async {
    final raw = await _invoke('queryPremiumPlans');
    if (raw is! List) throw const PlayBillingException('invalid_response');
    try {
      final plans = raw
          .map((value) => PlaySubscriptionPlan.fromJson(value as Map))
          .toList();
      if (plans.map((p) => p.basePlanId).toSet().length != plans.length) {
        throw const FormatException('duplicate_plan');
      }
      plans.sort((a, b) => a.basePlanId.compareTo(b.basePlanId));
      return List.unmodifiable(plans);
    } catch (_) {
      throw const PlayBillingException('invalid_response');
    }
  }

  @override
  Future<void> launchSubscription({
    required PlaySubscriptionPlan plan,
    required String obfuscatedAccountId,
  }) async {
    await _invoke('launchSubscription', <String, Object?>{
      'basePlanId': plan.basePlanId,
      'offerId': plan.offerId,
      'offerToken': plan.offerToken,
      'formattedPrice': plan.formattedPrice,
      'currencyCode': plan.currencyCode,
      'billingPeriod': plan.billingPeriod,
      'priceAmountMicros': plan.priceAmountMicros,
      'pricingPhases': plan.pricingPhases
          .map((phase) => phase.toJson())
          .toList(),
      'obfuscatedAccountId': obfuscatedAccountId,
    });
  }

  @override
  Future<List<PlayPurchase>> queryOwnedPurchases() async =>
      _inventory(await _invoke('queryOwnedPurchases'));

  @override
  Future<List<PlayPurchase>> queryUnfinishedPurchases() async => _inventory(
    await _invoke('queryUnfinishedPurchases'),
    unfinishedOnly: true,
  );

  static List<PlayPurchase> _inventory(
    dynamic value, {
    bool unfinishedOnly = false,
  }) {
    if (BillingStore.current == BillingStore.appStore &&
        value is Map &&
        value['complete'] == false) {
      throw IncompleteStoreKitInventory(
        _purchases(value['purchases'], unfinishedOnly: unfinishedOnly),
      );
    }
    return _purchases(value, unfinishedOnly: unfinishedOnly);
  }

  @override
  Future<void> syncPurchases() async {
    await _invoke('syncPurchases');
  }

  @override
  Future<void> finishTransaction(String purchaseToken) async {
    await _invoke('finishTransaction', {'purchaseToken': purchaseToken});
  }

  @override
  Future<void> openSubscriptionManagement() async {
    await _invoke('openSubscriptionManagement');
  }

  @override
  void dispose() {}

  @override
  Future<void> invalidateAccount() async {
    try {
      await _invoke('invalidateAccount');
    } catch (_) {
      /* Fail closed in native preparation. */
    }
  }

  Future<dynamic> _invoke(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    if (_disabled) throw const PlayBillingException('unavailable');
    try {
      return await _methods.invokeMethod<dynamic>(method, arguments);
    } on PlatformException catch (error) {
      throw PlayBillingException(_safeCode(error.code));
    } on MissingPluginException {
      throw const PlayBillingException('unavailable');
    }
  }

  static List<PlayPurchase> _purchases(
    dynamic value, {
    bool unfinishedOnly = false,
  }) {
    try {
      if (value is! List) throw const FormatException('invalid_purchases');
      return List.unmodifiable(
        value.map(
          (row) =>
              PlayPurchase.fromJson(row as Map, unfinishedOnly: unfinishedOnly),
        ),
      );
    } catch (_) {
      throw const PlayBillingException('invalid_response');
    }
  }

  static String _safeCode(dynamic code) =>
      const [
        'unavailable',
        'network',
        'price_changed',
        'already_owned',
        'account_mismatch',
        'busy',
        'invalid_request',
        'cancelled',
      ].contains(code)
      ? code as String
      : 'unavailable';
}
