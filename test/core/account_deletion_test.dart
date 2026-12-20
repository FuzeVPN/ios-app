import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

class _Transport extends ApiHttpTransport {
  _Transport(this.status);
  final int status;
  final sent = <ApiHttpRequest>[];

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    sent.add(request);
    return ApiHttpResponse(statusCode: status, headers: {}, body: '');
  }
}

void main() {
  testWidgets(
    'deleting a guest requests a single native session and credential purge',
    (tester) async {
      const channel = MethodChannel('account-deletion-test');
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return {'tunnel_stopped': true, 'session_cleared': true};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final store = NativeSecureStore(NativeVpnBridge(channel: channel));
      final result = await store.clearSessionFor(SessionEndCause.deletedGuest);
      expect(result.isComplete, isTrue);
      expect(calls.single.method, 'storageClearSession');
      expect(calls.single.arguments, {
        'reason': 'deletedGuest',
        'session_expired': false,
      });
    },
  );

  for (final status in [202, 204, 200, 401, 403, 404, 500]) {
    test(
      'account deletion requires an explicit server response ($status)',
      () async {
        final transport = _Transport(status);
        final client = ApiClient(transport: transport);
        final pending = client.requestAccountDeletion('session-token');
        if (status == 202 || status == 204) {
          await pending;
        } else {
          await expectLater(pending, throwsA(isA<ApiFailure>()));
        }
        final request = transport.sent.single;
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/me/deletion-requests');
        expect(request.uri.query, isEmpty);
        expect(request.headers['authorization'], 'Bearer session-token');
        expect(jsonDecode(request.body!), {'confirm': true});
      },
    );
  }
}
