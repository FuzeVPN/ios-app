import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/google_credentials.dart';
import 'package:fuzevpn_ios/core/security_challenge.dart';
import 'package:fuzevpn_ios/google_auth_controller.dart';

class _Slot implements GooglePendingAuthStore {
  String? payload = jsonEncode({
    'version': 1,
    'request_id': 'request-fixture-0001',
    'purpose': 'authenticate',
    'stage': 'challenge',
    'ticket': 'stored-challenge-ticket',
    'context': 'browser-fixture',
    'expires_at': '2026-01-01T00:05:00.000Z',
    'generation': 1,
    'challenge_id': 'stored-challenge-id',
  });
  @override
  Future<String?> readPendingAuthentication() async => payload;
  @override
  Future<void> writePendingAuthentication(String value) async =>
      payload = value;
  @override
  Future<void> clearPendingAuthentication() async => payload = null;
}

class _Provider extends Fake implements GoogleCredentialGateway {
  int capabilitiesRead = 0;
  @override
  Future<void> cancelSignIn({required String requestId}) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) {
    capabilitiesRead++;
    return super.noSuchMethod(invocation);
  }
}

class _Checks extends Fake implements SecurityChallengeGateway {}

class _Transport extends ApiHttpTransport {
  _Transport(this.status, this.code);
  final int status;
  final String code;
  final requests = <ApiHttpRequest>[];
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    return ApiHttpResponse(
      statusCode: status,
      headers: const {'cache-control': 'no-store'},
      body: jsonEncode({'error': code, 'request_id': 'R9'}),
    );
  }
}

void main() {
  for (final (hours, status, code, terminal) in [
    (26, 410, 'google_context_expired', true),
    (26, 409, 'google_context_consumed', true),
    (26, 503, 'google_unavailable', false),
    (26, 401, 'google_invalid_identity', true), // Result after maintenance.
    (26, 401, 'unauthorized', false),
    (24, 401, 'google_invalid_identity', false), // Too early for maintenance.
    (0, 401, 'google_invalid_identity', false), // Still active.
  ]) {
    test(
      'audit9 Google first cancellation after ${hours}h $status $code',
      () async {
        final slot = _Slot();
        final provider = _Provider();
        final http = _Transport(status, code);
        final api = ApiClient(
          baseUri: Uri.parse('https://fixture.invalid/'),
          transport: http,
        );
        final outcomes = <bool>[];
        for (var run = 0; run < 2; run++) {
          final c = GoogleAuthController(
            api: api,
            gateway: provider,
            pendingStore: slot,
            challengeGateway: _Checks(),
            now: () => DateTime.utc(2026, 1, 1).add(Duration(hours: hours)),
            identity: () => GoogleIdentitySnapshot(
              userId: null,
              accessToken: null,
              isGuest: false,
            ),
            identityMatches: (_) => true,
            canBegin: (_) => true,
            admitSession: (_, _, _) async => false,
            admitClaim: (_, _) async => false,
          );
          await c.begin(GoogleAuthPurpose.authenticate);
          expect(c.state.step, GoogleAuthStep.uncertain);
          await c.resume();
          expect(c.state.step, GoogleAuthStep.uncertain);
          final result = await c.cancel();
          outcomes.add(result);
          expect(http.requests.last.uri.path, '/v1/auth/google/cancel');
          expect(http.requests.length, run + 1);
          expect(provider.capabilitiesRead, 0);
          c.dispose();
          if (result) break;
        }
        expect(outcomes, terminal ? [true] : [false, false]);
        expect(slot.payload == null, terminal);
      },
    );
  }
}
