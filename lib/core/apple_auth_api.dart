part of 'api_client.dart';

/// Native Apple proofs are used once. Only the opaque context ticket can be
/// kept for resuming a registration, guest conversion or association.
final class AppleAuthApi with _IdentityRequests {
  AppleAuthApi(this._client, this.gateway, [this._profileNames = const {}]);

  @override
  final ApiClient _client;
  final AppleCredentialGateway gateway;
  @override
  bool get _apple => true;
  @override
  final Map<String, String> _profileNames;

  static Map<String, String> _names(String? first, String? last) => {
    if (first != null && first.isNotEmpty) 'first_name': first,
    if (last != null && last.isNotEmpty) 'last_name': last,
  };

  AppleAuthApi withProfile(GoogleAuthContext context) => AppleAuthApi(
    _client,
    gateway,
    _names(context.firstName, context.lastName),
  );

  Future<ApiHttpResponse> _verify(
    GoogleBrowserContext browser,
    GoogleAuthChallenge challenge,
    AppleCredentialResult credential, {
    bool deleting = false,
  }) => _identityRequest(
    'POST',
    'v1/auth/apple/verify',
    token: challenge.contextToken,
    extraHeaders: _IdentityRequests._googleContextHeaders(browser),
    body: {
      'challenge_id': challenge.challengeId,
      'identity_token': credential.identityToken,
      'authorization_code': credential.authorizationCode,
      ..._names(credential.firstName, credential.lastName),
    },
    expectedStatusCodes: deleting ? const {200} : const {200, 201},
  );

  Future<GoogleAuthResult> verifyAppleCredential(
    GoogleBrowserContext browser,
    GoogleAuthChallenge challenge,
    AppleCredentialResult credential,
  ) async {
    final response = await _verify(browser, challenge, credential);
    final result = _client._parseObject(
      response,
      (json) =>
          GoogleAuthResult.fromJson(json, statusCode: response.statusCode),
    );
    if (result is GoogleContinuationResult) {
      _validateTicket(result.contextToken);
      if (result.contextToken == challenge.contextToken) {
        throw const ApiProtocolException();
      }
    }
    return result;
  }

  Future<String> deletionProof(
    String token, {
    required void Function() check,
  }) async {
    final browser = await createGoogleBrowserContext(token: token);
    check();
    final challenge = await createGoogleChallenge(
      browserContext: browser,
      purpose: 'delete',
      token: token,
    );
    try {
      check();
      final credential = await gateway.signIn(
        requestId: challenge.challengeId,
        nonce: challenge.nonce,
      );
      check();
      final response = await _verify(
        browser,
        challenge,
        credential,
        deleting: true,
      );
      return _client._parseObject<String>(response, (json) {
        final proof = json['reauth_token'];
        if (json['status'] != 'reauthenticated' ||
            json.containsKey('access_token') ||
            json.containsKey('context_token') ||
            proof is! String ||
            !RegExp(r'^art_[A-Za-z0-9_-]+$').hasMatch(proof)) {
          throw const FormatException('invalid_apple_reauthentication');
        }
        return proof;
      });
    } catch (_) {
      try {
        await cancelGoogleAuth(
          browserContext: browser,
          contextToken: challenge.contextToken,
          challengeId: challenge.challengeId,
        );
      } catch (_) {
        // A cancelled proof cannot delete a user, even if cancellation was offline.
      }
      rethrow;
    }
  }

  Future<void> deleteAccount(String token, String proof) async {
    if (!proof.startsWith('art_') || proof.length <= 4) {
      throw const ApiProtocolException();
    }
    await _client._request(
      'POST',
      'v1/account/delete',
      token: token,
      body: {'reauth_token': proof},
      expectedStatusCodes: const {202},
      statusOnly: true,
    );
  }
}
