import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

import 'support/http_transport_doubles.dart';

void main() {
  for (final (status, complete, expectedCode) in [
    (409, true, 'openvpn_operation_pending'),
    (409, false, 'api_error'),
    (429, false, 'api_error'),
  ]) {
    test(
      'audit9 certificat HTTP $status complete=$complete observation',
      () async {
        final response = MemoryHttpResponse(statusCode: status);
        response.headers.set('retry-after', '2');
        final request = MemoryHttpRequest(() async {
          response.controller.add(utf8.encode('{"error":"openvpn_oper'));
          if (complete) {
            response.controller.add(utf8.encode('ation_pending"}'));
          } else {
            response.controller.addError(
              const HttpException('synthetic interruption'),
            );
          }
          unawaited(response.controller.close());
          return response;
        });
        final transport = IoApiHttpTransport(
          client: MemoryHttpClient(() async => request),
        );
        addTearDown(transport.close);
        final client = ApiClient(
          baseUri: Uri.parse('https://fixture.invalid/'),
          transport: transport,
        );
        await expectLater(
          client.renewOpenVpnProfile(
            token: 'fixture',
            deviceId: 'device-current',
            csrPem: 'synthetic',
          ),
          throwsA(
            isA<ApiException>()
                .having((e) => e.statusCode, 'status', status)
                .having((e) => e.code, 'code', expectedCode)
                .having((e) => e.retryAfterSeconds, 'seconds', 2),
          ),
        );
        expect(request.bytes, isNotEmpty);
        expect(request.closeCalls, 1);
      },
    );
  }
}
