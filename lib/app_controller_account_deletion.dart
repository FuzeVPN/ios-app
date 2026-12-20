part of 'app_controller.dart';

extension AccountDeletionController on VpnAppController {
  bool get canRequestAccountDeletion {
    final user = profile;
    return PlatformFeatures.isIos &&
        isSignedIn &&
        user != null &&
        (user.isGuest || (user.canManageAccount && !user.profileRedacted));
  }

  bool get deletingAccount =>
      _deletionOwner != null && _ownsAuthentication(_deletionOwner!);

  /// Bind confirmation to the account that opened the dialog. A response
  /// arriving after a logout must never end the next session.
  Future<void> requestAccountDeletion(Object expectedSession) async {
    if (_disposed ||
        !canRequestAccountDeletion ||
        !identical(sessionIdentity, expectedSession) ||
        isAuthenticating ||
        isGuestActionBusy ||
        deletingAccount) {
      return;
    }
    final owner = _beginAuthentication();
    _deletionOwner = owner;
    notice = null;
    notifyListeners();
    bool current() =>
        _ownsAuthentication(owner) &&
        identical(sessionIdentity, expectedSession);
    try {
      final api = _api;
      if (api is! AccountDeletionRepository) {
        throw StateError('Account deletion unavailable');
      }
      if (!current()) return;
      if (_accessDueForRenewal && !await _renewAccessForOperation()) return;
      if (!current()) return;
      await _authorized(
        (api as AccountDeletionRepository).requestAccountDeletion,
      );
      if (!current()) return;
      if (profile?.isGuest == true) {
        await _safe<void>(
          _guestStore?.clearGuestCredentials() ?? Future<void>.value(),
        );
        if (!current()) return;
      }
      // The voluntary end also fences pending session writes, stops the
      // tunnel and revokes automatic recovery of this guest on restart.
      await _signOut(authenticationOwner: owner);
      if (_ownsAuthentication(owner) && sessionIdentity == null) {
        notice = const AppNotice(
          titleKey: 'settings.deleteAccount',
          messageKey: 'account.deletionAccepted',
        );
      }
    } catch (_) {
      if (current()) {
        notice = const AppNotice(
          titleKey: 'settings.deleteAccount',
          messageKey: 'account.deletionFailed',
        );
      }
    } finally {
      if (identical(_deletionOwner, owner)) _deletionOwner = null;
      _finishAuthentication(owner);
      if (!_disposed) notifyListeners();
    }
  }
}
