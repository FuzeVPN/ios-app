import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

import 'support/audit5_comptes_harness.dart';

final _now = DateTime.utc(2026, 12, 27, 11);

class _RetryTransport extends ApiHttpTransport {
  _RetryTransport(this.retry);
  final String retry;
  int attempts = 0;

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    ApiHttpResponse answer(Object body, {int status = 200}) => ApiHttpResponse(
      statusCode: status,
      headers: {
        'cache-control': 'no-store',
        'date': HttpDate.format(_now),
        if (status == 202) 'retry-after': retry,
      },
      body: jsonEncode(body),
    );
    const inactive = {'status': 'inactive', 'has_access': false};
    switch (request.uri.path) {
      case '/v1/billing/subscription':
        return answer(inactive);
      case '/v1/billing/providers/app-store/purchase-context':
        return answer({
          'obfuscated_account_id': storeOwner,
          'purchase_allowed': true,
        });
      case '/v1/billing/providers/app-store/purchases/verify':
        attempts++;
        return attempts == 1
            ? answer({
                'purchase_status': 'processing',
                'subscription': inactive,
              }, status: 202)
            : answer({
                'purchase_status': 'verified',
                'subscription': {
                  'status': 'active',
                  'provider': 'app_store',
                  'has_access': true,
                },
              });
      default:
        throw StateError('unexpected_billing_endpoint');
    }
  }
}

void main() {
  for (final (label, retry) in [
    ('seconds', '60'),
    ('HTTP date', HttpDate.format(_now.add(const Duration(seconds: 60)))),
  ]) {
    testWidgets('audit9 transport HTTP 202 App Store Retry-After $label', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final transport = _RetryTransport(retry);
      final api = ApiClient(transport: transport);
      final shop = AppStoreGateway()..owned = [storePurchase('101')];
      final account = BillingAccount(
        userId: 'fixture-account',
        accessToken: 'fixture',
        scope: Object(),
      );
      final billing = BillingController(
        gateway: shop,
        api: api,
        currentAccount: () => account,
      );
      try {
        expect(
          ApiRetryAfter.parseHeader(retry, dateHeader: HttpDate.format(_now)),
          60,
        );
        await billing.restorePurchases();
        final counts = [transport.attempts];
        for (final seconds in [1, 1, 57, 1]) {
          await tester.pump(Duration(seconds: seconds));
          counts.add(transport.attempts);
        }
        expect(counts, [
          1,
          1,
          1,
          1,
          2,
        ], reason: 'verification count at 0, 1, 2, 59, 60s');
      } finally {
        billing.dispose();
        api.close();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
