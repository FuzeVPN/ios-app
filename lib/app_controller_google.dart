part of 'app_controller.dart';

extension _GoogleAccountOperations on VpnAppController {
  GoogleIdentitySnapshot _googleIdentity() {
    if (_session == null &&
        !_sessionOperation.isCurrent &&
        sessionTermination == null &&
        !_disposed) {
      _openSessionScope();
    }
    return GoogleIdentitySnapshot(
      userId: profile?.userId,
      accessToken: token,
      session: sessionIdentity,
      scope: _sessionOperation,
      isGuest: profile?.isGuest == true,
      canManageAccount:
          profile?.canManageAccount == true &&
          profile?.profileRedacted == false,
    );
  }

  bool _googleIdentityMatches(GoogleIdentitySnapshot before) =>
      !_disposed &&
      identical(before.scope, _sessionOperation) &&
      _sessionOperation.isCurrent &&
      before.userId == profile?.userId &&
      identical(before.session, sessionIdentity);

  bool _ownsGoogleIntent(
    GoogleIdentitySnapshot before,
    bool Function() current,
  ) => _googleIdentityMatches(before) && current();

  bool _providerProfile(UserProfile user, bool apple) =>
      GuestAccountsController._isPersonal(user) &&
      user.linkedTo(apple ? 'apple' : 'google');

  bool _canBeginGoogle(GoogleAuthPurpose purpose) {
    if (_disposed ||
        _isAuthenticating ||
        sessionTermination != null ||
        isIdentityBusy ||
        _guestFlowBusy) {
      return false;
    }
    if (purpose == GoogleAuthPurpose.claim) {
      return canSubmitGuestClaim;
    }
    // Association from the profile is a separate future screen. Authenticate
    // may deliberately replace a guest or restricted Play session after proof.
    return purpose == GoogleAuthPurpose.authenticate &&
        (_session == null || _separateLogin);
  }

  void _googleChanged() {
    if (_disposed) return;
    if (_hasPendingProviderIntent) {
      if (profile?.isGuest == true && _guestActionOwner == null) {
        _guestActionOwner = _googleGuestOwner = Object();
      }
    } else {
      if (identical(_guestActionOwner, _googleGuestOwner)) {
        _guestActionOwner = _googleGuestOwner = null;
      }
      _scheduleSessionUpgrade();
    }
    notifyListeners();
  }

  Future<bool> _admitGoogleSession(
    GoogleAuthenticatedResult result,
    GoogleIdentitySnapshot before,
    bool Function() isCurrent, {
    bool apple = false,
  }) async {
    if (!_ownsGoogleIntent(before, isCurrent)) return false;
    // The server owns the expiry of the session it just delivered; /me below
    // proves it valid even if the device clock runs ahead.
    final candidate = result.session;
    final verified = await _api.me(candidate.accessToken);
    if (!_ownsGoogleIntent(before, isCurrent)) return false;
    if (!_providerProfile(verified, apple)) throw const ApiProtocolException();
    if (_session != null) {
      // Only the explicit login screen reaches here; the guest is kept until
      // the candidate is proven. No subscription, device or key is transferred.
      final store = _guestStore;
      if (store != null) {
        final operation = _sessionOperation;
        var restoreResume = false;
        try {
          await _sessionWrite(operation, () async {
            final enabled = before.isGuest && await store.readGuestAutoResume();
            if (!_ownsGoogleIntent(before, isCurrent)) return;
            restoreResume = enabled;
            await store.writeGuestAutoResume(false);
          });
          if (!_ownsGoogleIntent(before, isCurrent)) return false;
          // No await between this decision and starting the old session's end.
          restoreResume = false;
        } finally {
          // Back or a failed write leaves the guest in place. Serialize the
          // repair with logout and conversion so neither can be undone.
          if (restoreResume && operation.isCurrent) {
            await _sessionWrite(operation, () async {
              if (_googleIdentityMatches(before) && profile?.isGuest == true) {
                await store.writeGuestAutoResume(true);
              }
            });
          }
        }
      }
      final oldToken = token;
      // Written by native code before the end erases the session, as in
      // _signOut.
      final Future<bool>? nativeLogout = _beginNativeLogout();
      await _terminateSession();
      if (oldToken != null) {
        unawaited(_logoutRemotely(oldToken, nativeLogout: nativeLogout));
      }
      if (_disposed || sessionTermination != null || !isCurrent()) return false;
    }
    _sessionOperation.invalidate();
    _openSessionScope();
    final operation = _sessionOperation;
    operation.check();
    if (!isCurrent()) return false;
    try {
      final restored = await _setSession(
        candidate,
        verificationNeeded: verified.emailVerified == false,
        verificationEmailUnsent: result.verificationEmailSent == false,
        authorizationCurrent: isCurrent,
      );
      // The candidate, whatever renewal of its access token is current.
      final candidateKept = identical(sessionIdentity, _identityOf(candidate));
      if (!isCurrent()) {
        if (candidateKept && operation.isCurrent) {
          await _terminateSession();
        }
        return false;
      }
      // Profile/catalog restoration may need a retry after the candidate was
      // already verified and durably committed. That is an admitted session,
      // not a still-pending Google intent to revoke on Back.
      return restored || (candidateKept && hasPendingAccountRestoration);
    } on NativeVpnException catch (error) {
      if (operation.isCurrent) await _handleInitialSessionWriteFailure(error);
      return false;
    } on SessionOperationCancelled {
      if (operation.isCurrent && !isCurrent()) {
        await _terminateSession();
      }
      return false;
    }
  }

  Future<bool> _admitGoogleClaim(
    GoogleIdentitySnapshot before,
    bool Function() isCurrent, {
    bool apple = false,
  }) async {
    if (!_ownsGoogleIntent(before, isCurrent) ||
        before.userId == null ||
        before.accessToken == null) {
      return false;
    }
    final read = _beginGuestProfileRead();
    final next = await _api.me(before.accessToken!);
    if (!_ownsGoogleIntent(before, isCurrent)) return false;
    if (next.userId != before.userId) throw const ApiProtocolException();
    if (!_providerProfile(next, apple)) return false;
    final resolved = _resolveClaimProfile(read, next);
    if (resolved == null || !_providerProfile(resolved, apple)) {
      return false;
    }
    // Only the initiating session receives personal permissions. Conversion
    // changes profile metadata, never the bearer, logical device or live VPN.
    _publishClaimedProfile(resolved, byEmail: false);
    await _forgetClaimedGuest(_sessionOperation);
    if (!isCurrent() || !_googleIdentityMatches(before)) return false;
    _announceClaimedAccount(
      emailUnsent:
          (apple ? _appleAuth! : _googleAuth).claimEmailUnsent &&
          mayNeedEmailVerification,
    );
    return true;
  }
}
