part of 'app_controller.dart';

/// The account whose last deletion request may have reached the server without
/// its answer (timeout, connection lost after sending). Compared by identity:
/// each such request raises its own doubt.
class _DeletionDoubt {
  const _DeletionDoubt(this.userId, {required this.guest});
  final String userId;
  final bool guest;

  bool concerns(String userId, {required bool guest}) =>
      this.userId == userId && this.guest == guest;
}

/// A registered account can lose its session on the server before the
/// deletion response arrives. Keep the local binding for that response.
class _RegisteredDeletion {
  _RegisteredDeletion(this.identity);

  final Object identity;
  Completer<void>? expiry;
}

/// Per controller, the doubt still open.
final Expando<_DeletionDoubt> _ambiguousAccountDeletions =
    Expando<_DeletionDoubt>('ambiguousAccountDeletion');

extension AccountDeletionController on VpnAppController {
  bool get canRequestAccountDeletion {
    final user = profile;
    return PlatformFeatures.isIos &&
        isSignedIn &&
        !awaitingClaimedProfile &&
        user != null &&
        (user.isGuest || (user.canManageAccount && !user.profileRedacted));
  }

  bool get deletingAccount =>
      _deletionOwner != null && _ownsAuthentication(_deletionOwner!);

  /// During the HTTP request only. Expiry before the first send (including
  /// refusal of a required renewal) must remain possible.
  Future<void>? _deferExpiryDuringDeletion() {
    final request = _registeredDeletion;
    if (request == null || !identical(sessionIdentity, request.identity)) {
      return null;
    }
    return (request.expiry ??= Completer<void>()).future;
  }

  /// The account has already ended, by deletion or by an explicit logout.
  /// The operations waiting on that account are invalidated with it.
  void _releaseDeletionWaiters() {
    final request = _registeredDeletion;
    _registeredDeletion = null;
    request?.expiry?.complete();
  }

  bool _deletionInDoubt(String userId, {required bool guest}) =>
      _ambiguousAccountDeletions[this]?.concerns(userId, guest: guest) == true;

  /// The doubt that a request of the current account, sent from now on, lifts
  /// by succeeding: a deleted account no longer answers. A request already in
  /// flight when the doubt was raised proves nothing.
  _DeletionDoubt? get _currentDeletionDoubt {
    final UserProfile? user = profile;
    return user != null && _deletionInDoubt(user.userId, guest: user.isGuest)
        ? _ambiguousAccountDeletions[this]
        : null;
  }

  void _liftDeletionDoubt(_DeletionDoubt? doubt) {
    if (doubt != null && identical(_ambiguousAccountDeletions[this], doubt)) {
      _ambiguousAccountDeletions[this] = null;
    }
  }

  /// Native code can return a cached rotation. Confirm the new access with
  /// the server, without publishing the profile or starting another renewal.
  Future<void> _confirmAccountAfterRotation(
    _DeletionDoubt doubt,
    AuthSession session,
  ) async {
    final confirmed = await _safe<UserProfile>(_api.me(session.accessToken));
    if (!_disposed &&
        identical(session, _session) &&
        confirmed != null &&
        doubt.concerns(confirmed.userId, guest: confirmed.isGuest)) {
      _liftDeletionDoubt(doubt);
    }
  }

  /// Whether the server may have received a request that failed this way:
  /// lost after it was sent, or answered by a server failure. A failure
  /// before sending (opening, client defect, unclassified) is not.
  static bool _deliveryUnknown(Object error) {
    if (error is ApiNetworkException) {
      if (error.definitelyNotSent) return false;
      return error.stage == 'http' || error.code == 'network_timeout';
    }
    if (error is ApiFailure) {
      final status = error.statusCode;
      return status != null && status >= 500;
    }
    return error is TimeoutException;
  }

  /// As [_authorized] for a registered deletion. Only an explicit session
  /// refusal permits a retry: a 401 with an unreadable body can also be a
  /// wrong password, and each attempt counts. Returns true instead of a 401
  /// after an earlier unanswered deletion of that account when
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
      if (error.code != 'unauthorized' || error.statusCode != 401) rethrow;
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
      if (renewable &&
          outcome != null &&
          await outcome == _Freshness.refused &&
          _currentDeletionDoubt != null) {
        return true;
      }
      rethrow;
    }
  }

  /// Purges the local scope of an account the server deleted (or most likely
  /// deleted): its WireGuard, AmneziaWG and OpenVPN identities and prepared
  /// profiles, then its current device and that device's pending location
  /// migration. Native code accepts these only while the account's session
  /// is stored, and stops this account's tunnel, with confirmation, before
  /// deleting its keys. The purge is therefore queued just before the end of
  /// the session, which drains queued writes before clearing it, with the
  /// account and device captured before the end resets them. That end then
  /// carries [SessionEndCause.deletedAccount]: native code erases whatever
  /// remains of the account's scope (location migrations of its other
  /// devices, a guest onboarding marker, anything this purge failed to
  /// remove) in the transaction that clears the session.
  ///
  /// Every step is attempted even when an earlier one fails. A refused
  /// identity purge (another binding stored natively, a tunnel the identity
  /// path could not stop) is retried once the device binding is cleared:
  /// that clear stops the tunnel through the session-end path, and the retry
  /// then expects no device. A failure never holds the end or replaces the
  /// deletion notice: the end bounds its wait for queued writes, and native
  /// code refuses the purge once the end has begun. It is not reported: the
  /// session, and with it the account of any diagnostic, is already gone.
  void _queueDeletedAccountPurge(String userId, String? deviceId) {
    Future<bool> attempt(Future<void> Function() step) async {
      try {
        await step();
        return true;
      } catch (_) {
        return false;
      }
    }

    Future<void> purge() async {
      // The captured device guards against a binding replaced meanwhile,
      // as in the device revocations.
      final bool identityCleared = await attempt(
        () => _tunnel.clearAccountIdentity(
          accountId: userId,
          expectedDeviceId: deviceId,
        ),
      );
      final Set<String> devices = <String>{if (deviceId != null) deviceId};
      if (!identityCleared) {
        // The binding stored natively may differ from the captured one: its
        // pending location migration belongs to the deleted account too.
        try {
          final String? stored = await _sessionStore.readCurrentDeviceId(
            userId: userId,
          );
          if (stored != null) devices.add(stored);
        } catch (_) {
          // The captured device is still purged.
        }
      }
      final bool deviceCleared = await attempt(
        () => _sessionStore.clearCurrentDeviceId(userId: userId),
      );
      if (!identityCleared && deviceCleared) {
        await attempt(
          () => _tunnel.clearAccountIdentity(
            accountId: userId,
            expectedDeviceId: null,
          ),
        );
      }
      for (final String device in devices) {
        await attempt(
          () => _sessionStore.clearLocationMigration(
            userId: userId,
            deviceId: device,
          ),
        );
      }
    }

    _sessionWrites = _sessionWrites.then<void>((_) => purge());
  }

  /// After an unanswered deletion request of this guest, any renewal whose
  /// stored credential the server refuses ends the session as that deletion
  /// would have: credentials purged, with the probable outcome shown. True
  /// when this end started; the renewal then reports a refusal.
  bool _endGuestProbablyDeleted(String userId) {
    if (!_deletionInDoubt(userId, guest: true) ||
        profile?.userId != userId ||
        profile?.isGuest != true ||
        sessionTermination != null) {
      return false;
    }
    unawaited(_endProbablyDeleted(userId, guest: true));
    return true;
  }

  /// After an unanswered deletion request of this registered account, a
  /// renewal native code refused for its session (session_unauthorized,
  /// session_refresh_expired: the server revoked it with the account) ends
  /// that session as the deletion would have, as in the deletion dialog:
  /// the account's scope purged, with the probable outcome shown. A 401
  /// without that refusal (a classic session, a renewal unavailable for the
  /// moment) is no such evidence. Returns the end when it started; null
  /// leaves the caller's expiry.
  Future<void>? _endRegisteredProbablyDeleted() {
    final UserProfile? user = profile;
    if (user == null ||
        user.isGuest ||
        _identityOf(_session)?.refused != true ||
        !_deletionInDoubt(user.userId, guest: false) ||
        sessionTermination != null) {
      return null;
    }
    return _endProbablyDeleted(user.userId, guest: false);
  }

  /// Ends the session of [userId] as an accepted deletion would: purge of
  /// the account's scope, then an end with the deletion causes, and the
  /// probable outcome once it is complete.
  Future<void> _endProbablyDeleted(String userId, {required bool guest}) {
    _ambiguousAccountDeletions[this] = null;
    _queueDeletedAccountPurge(userId, currentDeviceId);
    // Started synchronously: the session operation is invalidated before the
    // caller of the renewal could end the session as an expiry.
    final Future<void> ending = _signOut(
      deletedGuest: guest,
      deletedAccount: true,
    );
    return () async {
      await ending;
      if (_disposed || sessionIdentity != null) return;
      notice = const AppNotice(
        titleKey: 'settings.deleteAccount',
        messageKey: 'account.deletionProbablyProcessed',
      );
      notifyListeners();
    }();
  }

  /// What a request the server did not accept tells the user.
  static AppNotice _deletionFailureNotice(Object? error) {
    final (String messageKey, Map<String, Object?> arguments) = switch (error) {
      ApiFailure(code: 'billing_operation_in_progress') => (
        'account.deletionPaymentPending',
        const {},
      ),
      ApiFailure(statusCode: 429, retryAfterSeconds: final int seconds)
          when seconds > 0 =>
        ('notice.retryAfter', {'seconds': seconds}),
      ApiFailure(statusCode: 429) => ('notice.tryAgainLater', const {}),
      // The server has no such route, or keeps it from this kind of session:
      // the same request will not succeed later.
      ApiFailure(statusCode: 404) ||
      ApiFailure(
        code: 'account_login_required',
      ) => ('account.deletionUnavailable', const {}),
      _ => ('account.deletionFailed', const {}),
    };
    // Keep the deletion-specific wording. Only the screen receives the
    // validated support reference, with the same code as other API errors.
    final reference = error is ApiException && error.statusCode == 500
        ? ApiErrorMessages.fromFailure(error)
        : null;
    return AppNotice(
      titleKey: 'settings.deleteAccount',
      messageKey: messageKey,
      arguments: arguments,
      diagnosticCode: reference?.diagnosticCode,
      requestId: reference?.requestId,
    );
  }

  /// Bind confirmation to the account that opened the dialog. A response
  /// arriving after a logout must never end the next session.
  ///
  /// A registered account is confirmed by its [password], which goes to that
  /// one route and is kept nowhere. Answers why the account is still there;
  /// null when it is not, when the session changed or when nothing was sent.
  Future<AppNotice?> requestAccountDeletion(
    Object expectedSession, {
    String? password,
  }) async {
    if (_disposed ||
        !canRequestAccountDeletion ||
        !identical(sessionIdentity, expectedSession) ||
        isAuthenticating ||
        isGuestActionBusy ||
        deletingAccount) {
      return null;
    }
    // A sheet may already have opened. Invalidating preparation cannot close
    // it or withdraw an Ask to Buy request sent to a parent.
    if (_billing.awaitingPaymentDecision) {
      _billing.cancelPurchasePreparation();
      return const AppNotice(
        titleKey: 'settings.deleteAccount',
        messageKey: 'account.deletionPaymentPending',
      );
    }
    final owner = _beginAuthentication();
    final lineage = _sessionOperation.lineage;
    final account = profile!;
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
      if (!current()) return null;
      if (_accessDueForRenewal && !await _renewAccessForOperation()) {
        return null;
      }
      if (!current()) return null;
      final deletion = api as AccountDeletionRepository;
      Future<void> request(String access) async {
        if (!current()) throw const SessionOperationCancelled();
        try {
          await (account.isGuest
              ? deletion.requestAccountDeletion(access)
              : deletion.deleteAccount(access, currentPassword: password!));
        } catch (error) {
          requestFailure = error;
          rethrow;
        }
      }

      var probable = false;
      if (!account.isGuest) {
        _registeredDeletion = _RegisteredDeletion(expectedSession);
        probable = await _authorizedReportingRefusal(request);
      } else {
        final access = token!;
        try {
          await request(access);
        } on ApiFailure catch (error) {
          if (!current() ||
              (error.statusCode != 401 && error.code != 'unauthorized')) {
            rethrow;
          }
          // Guest renewal verifies /me and replaces the token only for the
          // same guest. Never repeat an ambiguous request after a timeout.
          final (result, credentialRefused) =
              await _renewGuestSessionReportingRefusal(owner: owner);
          if (!current()) return null;
          if (credentialRefused && _currentDeletionDoubt != null) {
            probable = true;
          } else if (result != _GuestRecovery.admitted || token == access) {
            rethrow;
          } else {
            await request(token!);
          }
        }
      }
      if (!current()) return null;
      _ambiguousAccountDeletions[this] = null;
      _queueDeletedAccountPurge(account.userId, currentDeviceId);
      // The voluntary end also fences pending session writes, stops the
      // tunnel and revokes automatic recovery of this guest on restart. Its
      // deletion cause makes native code erase the account's whole local
      // scope with the session, even if the purge queued above failed.
      await _signOut(
        authenticationOwner: owner,
        deletedGuest: account.isGuest,
        deletedAccount: true,
      );
      if (_ownsAuthentication(owner) && sessionIdentity == null) {
        notice = AppNotice(
          titleKey: 'settings.deleteAccount',
          messageKey: probable
              ? 'account.deletionProbablyProcessed'
              : 'account.deletionAccepted',
        );
      }
      return null;
    } catch (error) {
      if (!current()) return null;
      final bool passwordRefused =
          error is ApiFailure && error.code == 'invalid_current_password';
      if (identical(error, requestFailure) && _deliveryUnknown(error)) {
        _ambiguousAccountDeletions[this] = _DeletionDoubt(
          account.userId,
          guest: account.isGuest,
        );
      } else if ((passwordRefused ||
              error is ApiFailure &&
                  error.statusCode != null &&
                  error.statusCode != 401 &&
                  !_isTransientFailure(error)) &&
          _deletionInDoubt(account.userId, guest: account.isGuest)) {
        // The server answered for this account: it still exists.
        _ambiguousAccountDeletions[this] = null;
      }
      // Said where the password is typed again, not over the page.
      if (passwordRefused) {
        return const AppNotice(
          titleKey: 'settings.deleteAccount',
          messageKey: 'account.deletionWrongPassword',
        );
      }
      return notice = _deletionFailureNotice(
        identical(error, requestFailure) ? error : null,
      );
    } finally {
      if (identical(_deletionOwner, owner)) {
        _deletionOwner = null;
        // A 202 or voluntary logout already released the other requests.
        // After a failure apply any deferred expiry exactly once, with the
        // deletion doubt now settled by this response or timeout.
        final expiry = _registeredDeletion?.expiry;
        _registeredDeletion = null;
        if (expiry != null) {
          try {
            if (current()) await _endRefusedSession();
          } finally {
            expiry.complete();
          }
        }
      }
      _finishAuthentication(owner);
      if (!_disposed) notifyListeners();
    }
  }
}
