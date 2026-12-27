part of 'app_controller.dart';

extension _EmailAuthentication on VpnAppController {
  Future<AuthSession?> _emailLogin({
    required String email,
    required String password,
    required Future<String> Function()? confirm,
    required Object owner,
    required SessionOperation operation,
  }) {
    Future<AuthSession> login() => _api.login(email: email, password: password);
    if (confirm == null || !PlatformFeatures.isIos) return login();
    return _emailRequest(
      action: EmailChallengeAction.login,
      confirm: confirm,
      isCurrent: () => operation.isCurrent && _ownsAuthentication(owner),
      send: (proof) => proof == null
          ? login()
          : (_api as EmailChallengeRepository).login(
              email: email,
              password: password,
              turnstileToken: proof,
            ),
    );
  }

  /// Login is adaptive. Reset is optional on deployments still rolling out
  /// the challenge. Never send credentials on a widget callback: the user
  /// confirms the second submission separately in the originating form.
  Future<T?> _emailRequest<T extends Object>({
    required EmailChallengeAction action,
    required Future<String> Function() confirm,
    required bool Function() isCurrent,
    required Future<T> Function(String?) send,
  }) async {
    void show(String key) {
      notice = AppNotice(titleKey: 'google.challengeTitle', messageKey: key);
    }

    void unavailable(DateTime deadline) {
      final ms = deadline.difference(DateTime.now()).inMilliseconds;
      notice = AppNotice(
        titleKey: 'google.challengeUnavailable',
        messageKey: 'notice.retryAfter',
        arguments: {'seconds': max(1, (ms / 1000).ceil())},
      );
    }

    final retry = _challengeRetry[action];
    if (retry != null && retry.isAfter(DateTime.now())) {
      unavailable(retry);
      return null;
    }
    _challengeRetry.remove(action);
    try {
      try {
        return await send(null);
      } on ApiException catch (error) {
        if (error.statusCode != 403 ||
            (error.code != 'turnstile_required' &&
                error.code != 'turnstile_invalid')) {
          rethrow;
        }
      }
      if (!isCurrent()) return null;
      if (_api is! EmailChallengeRepository) {
        show('google.challengeBlocked');
        return null;
      }
      final proof = await confirm();
      if (!isCurrent()) return null;
      return await send(proof);
    } on SecurityChallengeException catch (error) {
      if (!isCurrent()) return null;
      show(switch (error.code) {
        'cancelled' || 'interrupted' => 'google.challengeCancelled',
        'expired' => 'google.challengeExpired',
        'unavailable' => 'google.challengeBlocked',
        _ => 'google.challengeFailed',
      });
    } on ApiException catch (error) {
      if (!isCurrent()) return null;
      if (error.statusCode == 503 && error.code == 'turnstile_unavailable') {
        final deadline = DateTime.now().add(
          Duration(seconds: error.retryAfterSeconds ?? 30),
        );
        _challengeRetry[action] = deadline;
        unavailable(deadline);
      } else if (error.statusCode == 403 &&
          (error.code == 'turnstile_invalid' ||
              error.code == 'turnstile_required')) {
        // A second challenge refusal ends the attempt. No implicit loop.
        show('google.challengeFailed');
      } else {
        rethrow;
      }
    }
    return null;
  }
}
