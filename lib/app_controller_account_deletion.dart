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
    final lineage = _sessionOperation.lineage;
    final account = profile!;
    _deletionOwner = owner;
    notice = null;
    notifyListeners();
    bool current() =>
        _ownsAuthentication(owner) &&
        identical(_sessionOperation.lineage, lineage) &&
        _sessionOperation.isCurrent &&
        profile?.userId == account.userId &&
        profile?.isGuest == account.isGuest;
    try {
      final api = _api;
      if (api is! AccountDeletionRepository) {
        throw StateError('Account deletion unavailable');
      }
      if (!current()) return;
      if (_accessDueForRenewal && !await _renewAccessForOperation()) return;
      if (!current()) return;
      final request = (api as AccountDeletionRepository).requestAccountDeletion;
      final access = token!;
      try {
        await _authorized(request);
      } on ApiFailure catch (error) {
        if (!account.isGuest ||
            !current() ||
            (error.statusCode != 401 && error.code != 'unauthorized')) {
          rethrow;
        }
        // Guest renewal verifies /me and replaces the token only for the
        // same guest. Never repeat an ambiguous request after a timeout.
        final result = await _renewGuestSession(owner: owner);
        if (result != _GuestRecovery.admitted ||
            !current() ||
            token == access) {
          rethrow;
        }
        await request(token!);
      }
      if (!current()) return;
      // The voluntary end also fences pending session writes, stops the
      // tunnel and revokes automatic recovery of this guest on restart.
      await _signOut(authenticationOwner: owner, deletedGuest: account.isGuest);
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
