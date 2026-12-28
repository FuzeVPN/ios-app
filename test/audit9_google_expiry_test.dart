import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/google_auth.dart';
import 'package:fuzevpn_ios/core/google_credentials.dart';
import 'package:fuzevpn_ios/core/security_challenge.dart';
import 'package:fuzevpn_ios/google_auth_controller.dart';

final _issued = DateTime.utc(2026, 12, 27);
final _expiry = _issued.add(const Duration(minutes: 15));

class _Store extends Fake implements GooglePendingAuthStore {
  String saved = jsonEncode({
    'version': 1,
    'request_id': 'request-fixture-0001',
    'purpose': 'authenticate',
    'stage': 'continuation',
    'ticket': 'stored-continuation-ticket',
    'context': 'browser-fixture',
    'expires_at': _expiry.toIso8601String(),
    'generation': 1,
  });
  @override
  Future<String?> readPendingAuthentication() async => saved;
  @override
  Future<void> writePendingAuthentication(String payload) async {
    saved = payload;
  }
}

class _Gateway extends Fake implements GoogleCredentialGateway {
  @override
  Future<void> cancelSignIn({required String requestId}) async {}
}

class _Challenge extends Fake implements SecurityChallengeGateway {
  int shown = 0;
  void Function()? beforeSuccess;
  @override
  Future<SecurityChallengeResult> solve({
    required String requestId,
    required String title,
    required String cancelLabel,
  }) async {
    shown++;
    if (beforeSuccess != null) {
      beforeSuccess!();
      return SecurityChallengeResult(requestId: requestId, token: 'fixture');
    }
    throw SecurityChallengeException('cancelled');
  }
}

class _Api extends Fake implements GoogleAuthApiRepository {
  int reads = 0;
  int submissions = 0;
  @override
  Future<GoogleAuthContext> getGoogleContext({
    required GoogleBrowserContext browserContext,
    required String contextToken,
  }) async {
    reads++;
    return GoogleAuthContext(
      status: 'registration_required',
      purpose: 'authenticate',
      expiresAt: _expiry,
      email: 'account@example.test',
    );
  }

  @override
  Future<GoogleAuthenticatedResult> registerGoogleAccount({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    required String countryCode,
    required bool termsAccepted,
    required bool privacyAccepted,
    String? turnstileToken,
  }) async {
    submissions++;
    throw const ApiException(statusCode: 403, errorCode: 'turnstile_required');
  }

  @override
  Future<void> cancelGoogleAuth({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    String? challengeId,
  }) async => throw const ApiNetworkException();
}

void main() {
  for (final inTime in [true, false]) {
    test('audit9 Google challenge returns in time=$inTime', () async {
      var now = _expiry.subtract(const Duration(seconds: 2));
      final challenge = _Challenge()
        ..beforeSuccess = () {
          now = _expiry.subtract(Duration(seconds: inTime ? 1 : 0));
        };
      final auth = GoogleAuthController(
        api: _Api(),
        gateway: _Gateway(),
        pendingStore: _Store(),
        challengeGateway: challenge,
        now: () => now,
      );
      addTearDown(auth.dispose);
      await auth.begin(GoogleAuthPurpose.authenticate);
      await auth.completeProfile(
        countryCode: 'FR',
        termsAccepted: true,
        privacyAccepted: true,
      );
      await auth.solveSecurityChallenge(title: 'Check', cancelLabel: 'Cancel');
      expect(challenge.shown, 1);
      if (inTime) {
        expect(auth.state.messageKey, 'google.challengeReady');
        expect(auth.state.challengeExpiresAt, _expiry);
        now = _expiry;
        auth.expireSecurityChallenge();
      }
      expect(auth.state.messageKey, 'google.expired');
      expect(auth.state.challengeExpiresAt, isNull);
    });
  }

  for (final expired in [false, true]) {
    for (final lostContext in [false, true]) {
      test(
        'audit9 Google continuation expired=$expired lostContext=$lostContext',
        () async {
          final api = _Api();
          final challenge = _Challenge();
          var now = _issued;
          final auth = GoogleAuthController(
            api: api,
            gateway: _Gateway(),
            pendingStore: _Store(),
            challengeGateway: challenge,
            now: () => now,
          );
          addTearDown(auth.dispose);
          await auth.begin(GoogleAuthPurpose.authenticate);
          expect(auth.state.step, GoogleAuthStep.registrationRequired);
          await auth.completeProfile(
            countryCode: 'FR',
            termsAccepted: true,
            privacyAccepted: true,
          );
          expect(auth.state.block, GoogleAuthBlock.securityChallenge);
          if (lostContext) expect(await auth.cancel(), isFalse);
          expect(auth.state.context == null, lostContext);
          now = _expiry.add(Duration(seconds: expired ? 1 : -1));
          await auth.solveSecurityChallenge(
            title: 'Défi',
            cancelLabel: 'Annuler',
          );
          expect(api.submissions, 1);
          expect(api.reads, lostContext && !expired ? 2 : 1);
          expect(
            [challenge.shown, auth.state.messageKey],
            expired ? [0, 'google.expired'] : [1, 'google.challengeCancelled'],
          );
        },
      );
    }
  }
}
