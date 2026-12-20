part of 'app_controller.dart';

/// Per controller, the account whose last deletion request may have reached
/// the server without its answer (timeout, connection lost after sending).
final Expando<({String userId, bool guest})> _ambiguousAccountDeletions =
    Expando<({String userId, bool guest})>('ambiguousAccountDeletion');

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

  /// Whether the server may have received a request that failed this way:
  /// lost after it was sent, or answered by a server failure. A failure
  /// before sending (opening, client defect, unclassified) is not.
  static bool _deliveryUnknown(Object error) {
    if (error is ApiNetworkException) {
      return error.stage == 'http' || error.code == 'network_timeout';
    }
    if (error is ApiFailure) {
      final status = error.statusCode;
      return status != null && status >= 500;
    }
    return error is TimeoutException;
  }

  /// [_authorized] for [request], answering true instead of its 401 when
  /// native code explicitly refused to renew the session by its refresh token
  /// (session refused, refresh token expired). A classic session, a
  /// conversion still owed, a renewal failing for the moment or returning the
  /// same access keep the 401.
  Future<bool> _authorizedReportingRefusal(
    Future<void> Function(String token) request,
  ) async {
    final AuthSession? session = _session;
    if (session == null) throw const SessionOperationCancelled();
    try {
      await request(session.accessToken);
      return false;
    } on ApiFailure catch (error) {
      if (error.code != 'unauthorized' && error.statusCode != 401) rethrow;
      final _SessionIdentity? identity = _identityOf(session);
      final bool renewable = identity?.renewal == _AccessRenewal.renewable;
      final Future<String?> renewing = _accessAfterUnauthorized(session);
      // The renewal it starts or joins is registered before its first await.
      final _UnauthorizedRenewal? shared = _unauthorizedRenewal;
      final Future<_Freshness>? outcome =
          shared != null &&
              shared.refused == session.accessToken &&
              identical(shared.identity, identity)
          ? shared.outcome
          : null;
      final String? renewed = await renewing;
      if (renewed != null) {
        await request(renewed);
        return false;
      }
      if (renewable && outcome != null && await outcome == _Freshness.refused) {
        return true;
      }
      rethrow;
    }
  }

  /// After an unanswered deletion request of this guest, any renewal whose
  /// stored credential the server refuses ends the session as that deletion
  /// would have: credentials purged, with the probable outcome shown. True
  /// when this end started; the renewal then reports a refusal.
  bool _endGuestProbablyDeleted(String userId) {
    if (_ambiguousAccountDeletions[this] != (userId: userId, guest: true) ||
        profile?.userId != userId ||
        profile?.isGuest != true ||
        sessionTermination != null) {
      return false;
    }
    _ambiguousAccountDeletions[this] = null;
    // Started synchronously: the session operation is invalidated before the
    // caller of the renewal could end the session as an expiry.
    final Future<void> ending = _signOut(deletedGuest: true);
    unawaited(() async {
      await ending;
      if (_disposed || sessionIdentity != null) return;
      notice = const AppNotice(
        titleKey: 'settings.deleteAccount',
        messageKey: 'account.deletionProbablyProcessed',
      );
      notifyListeners();
    }());
    return true;
  }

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
    final attempt = (userId: account.userId, guest: account.isGuest);
    // An earlier request of this account may have reached the server without
    // its answer.
    final repeated = _ambiguousAccountDeletions[this] == attempt;
    Object? requestFailure;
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
      // After an unanswered request, a refusal to renew this account's access
      // means the server has most likely deleted it already.
      var probable = false;
      if (_accessDueForRenewal) {
        if (!repeated) {
          if (!await _renewAccessForOperation()) return;
        } else {
          final identity = _identityOf(_session)!;
          final outcome = await _refreshAccess(identity);
          if (!current() || !identical(_identityOf(_session), identity)) return;
          probable = outcome == _Freshness.refused;
        }
      }
      if (!current()) return;
      if (!probable) {
        final deletion =
            (api as AccountDeletionRepository).requestAccountDeletion;
        Future<void> request(String access) async {
          try {
            await deletion(access);
          } catch (error) {
            requestFailure = error;
            rethrow;
          }
        }

        final access = token!;
        if (repeated && !account.isGuest) {
          probable = await _authorizedReportingRefusal(request);
          if (!current()) return;
        } else {
          try {
            await _authorized(request);
          } on ApiFailure catch (error) {
            if (!current() ||
                !account.isGuest ||
                (error.statusCode != 401 && error.code != 'unauthorized')) {
              rethrow;
            }
            // Guest renewal verifies /me and replaces the token only for the
            // same guest. Never repeat an ambiguous request after a timeout.
            final (result, credentialRefused) =
                await _renewGuestSessionReportingRefusal(owner: owner);
            if (repeated && credentialRefused && current()) {
              probable = true;
            } else if (result != _GuestRecovery.admitted ||
                !current() ||
                token == access) {
              rethrow;
            } else {
              await request(token!);
            }
          }
        }
      }
      if (!current()) return;
      _ambiguousAccountDeletions[this] = null;
      // The voluntary end also fences pending session writes, stops the
      // tunnel and revokes automatic recovery of this guest on restart.
      await _signOut(authenticationOwner: owner, deletedGuest: account.isGuest);
      if (_ownsAuthentication(owner) && sessionIdentity == null) {
        notice = AppNotice(
          titleKey: 'settings.deleteAccount',
          messageKey: probable
              ? 'account.deletionProbablyProcessed'
              : 'account.deletionAccepted',
        );
      }
    } catch (error) {
      if (identical(error, requestFailure) && _deliveryUnknown(error)) {
        _ambiguousAccountDeletions[this] = attempt;
      } else if (error is ApiFailure &&
          error.statusCode != null &&
          error.statusCode != 401 &&
          !_isTransientFailure(error) &&
          _ambiguousAccountDeletions[this] == attempt) {
        // The server answered for this account: it still exists.
        _ambiguousAccountDeletions[this] = null;
      }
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
