part of 'app_controller.dart';

/// The account whose last deletion request may have reached the server without
/// its answer (timeout, connection lost after sending). Compared by identity:
/// each such request raises its own doubt.
class _DeletionDoubt {
  _DeletionDoubt(UserProfile account)
    : userId = account.userId,
      guest = account.isGuest;
  final String userId;
  final bool guest;

  bool concerns(UserProfile? user) =>
      user?.userId == userId && user?.isGuest == guest;
}

/// A registered account can lose its session on the server before the
/// deletion response arrives. Keep the local binding for that response.
class _RegisteredDeletion {
  _RegisteredDeletion(this.identity);

  final Object identity;
  Completer<void>? expiry;
}

/// One server outcome for the entire local cleanup, including its retries.
/// A pending cleanup restored on a later launch has no such confirmation.
class _DeletedAccount {
  _DeletedAccount({required this.guest, required bool probable})
    : notice = AppNotice(
        titleKey: 'settings.deleteAccount',
        messageKey: probable
            ? 'account.deletionProbablyProcessed'
            : 'account.deletionAccepted',
      );

  final bool guest;
  final AppNotice notice;

  SessionEndCause get cause =>
      guest ? SessionEndCause.deletedGuest : SessionEndCause.deletedAccount;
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
        (user.isGuest || GuestAccountsController._isPersonal(user));
  }

  bool get deletingAccount =>
      _deletionOwner != null && _ownsAuthentication(_deletionOwner!);

  /// A guest renewal can replace the token while keeping this dialog valid.
  /// A new sign-in, even for the same account, cannot inherit its retry.
  Object? get deletionDialogScope =>
      _sessionOperation.isCurrent ? _sessionOperation.lineage : null;

  AppNotice? get deletionCleanupNotice =>
      sessionTermination == null ? null : _terminationDeletion?.notice;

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

  /// The doubt that a request of the current account, sent from now on, lifts
  /// by succeeding: a deleted account no longer answers. A request already in
  /// flight when the doubt was raised proves nothing.
  _DeletionDoubt? get _currentDeletionDoubt {
    final pending = _ambiguousAccountDeletions[this];
    return pending?.concerns(profile) == true ? pending : null;
  }

  /// Bind a successful authenticated answer to the doubt that existed when
  /// its request was sent. The IO guard runs again after any asynchronous
  /// preparation, immediately before add/close. For an in-memory repository
  /// the call itself is the only observable send.
  Future<T> _withDeletionProof<T>(
    Future<T> Function() request, {
    bool Function()? stillCurrent,
  }) async {
    final operation = _sessionOperation;
    final identity = sessionIdentity;
    final account = profile;
    var pending = _ambiguousAccountDeletions[this];
    final answer = await ApiRequestDeadline.guarded(
      request,
      beforeWrite: () => pending = _ambiguousAccountDeletions[this],
    );
    final doubt = pending;
    // At restoration /me is the first evidence of the account. Otherwise a
    // returned profile must also agree with the session that sent the request.
    final proven = answer is UserProfile ? answer : account;
    if (doubt != null &&
        identical(_ambiguousAccountDeletions[this], doubt) &&
        !_disposed &&
        operation.isCurrent &&
        identity != null &&
        identical(identity, sessionIdentity) &&
        doubt.concerns(proven) &&
        (account == null || doubt.concerns(account)) &&
        (stillCurrent?.call() ?? true)) {
      _ambiguousAccountDeletions[this] = null;
    }
    return answer;
  }

  /// Native code can return a cached rotation. Confirm the new access with
  /// the server, without publishing the profile or starting another renewal.
  Future<void> _confirmAccountAfterRotation(AuthSession session) async {
    await _safe<UserProfile>(
      _withDeletionProof(
        () => _api.me(session.accessToken),
        stillCurrent: () => identical(session, _session),
      ),
    );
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
      final renewable =
          _identityOf(session)?.renewal == _AccessRenewal.renewable;
      final Future<String?> renewing = _accessAfterUnauthorized(session);
      // The renewal it starts or joins is registered before its first await.
      final outcome = _renewalForRefusedAccess(session);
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

  /// Queue the purge before logout invalidates this binding. Native code
  /// stops the tunnel before erasing the identity. If the device differs,
  /// clear its binding before retrying and discard both migration records.
  /// Every cleanup is best effort. Session end bounds the wait, sweeps
  /// the remaining account data and preserves the deletion notice.
  void _queueDeletedAccountPurge(String userId, String? deviceId) {
    Future<bool> attempt(Future<void> Function() step) async {
      try {
        await step();
        return true;
      } catch (_) {
        return false;
      }
    }

    Future<bool> clearIdentity(String? expected) => attempt(
      () => _tunnel.clearAccountIdentity(
        accountId: userId,
        expectedDeviceId: expected,
      ),
    );

    Future<void> purge() async {
      final identityCleared = await clearIdentity(deviceId);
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
      if (!identityCleared && deviceCleared) await clearIdentity(null);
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
    final pending = _currentDeletionDoubt;
    if (pending == null ||
        !pending.guest ||
        pending.userId != userId ||
        sessionTermination != null) {
      return false;
    }
    unawaited(_endDeletedAccount(pending, probable: true));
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
    final pending = _currentDeletionDoubt;
    if (pending == null ||
        pending.guest ||
        _identityOf(_session)?.refused != true ||
        sessionTermination != null) {
      return null;
    }
    return _endDeletedAccount(pending, probable: true);
  }

  /// Fence the pending writes before any competing expiry. Native logout
  /// sweeps the entire account even if an individual purge step fails.
  Future<void> _endDeletedAccount(
    _DeletionDoubt account, {
    required bool probable,
    Object? owner,
  }) {
    _ambiguousAccountDeletions[this] = null;
    _queueDeletedAccountPurge(account.userId, currentDeviceId);
    return _signOut(
      authenticationOwner: owner,
      deletion: _DeletedAccount(guest: account.guest, probable: probable),
    );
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
  /// A registered account requires its password or a fresh Apple proof.
  /// Neither is persisted. Answers why the account is still there;
  /// null when it is not, when the session changed or when nothing was sent.
  Future<AppNotice?> requestAccountDeletion(
    Object expectedSession, {
    String? password,
    bool withApple = false,
  }) async {
    final apple = _appleApi;
    if (withApple &&
        (apple == null ||
            profile?.isGuest != false ||
            profile?.linkedTo('apple') != true ||
            password != null)) {
      return const AppNotice(
        titleKey: 'settings.deleteAccount',
        messageKey: 'account.deletionUnavailable',
      );
    }
    if (_authenticationBlocked ||
        !canRequestAccountDeletion ||
        !identical(sessionIdentity, expectedSession)) {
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
    final account = _DeletionDoubt(profile!);
    Object? requestFailure;
    _deletionOwner = owner;
    notice = null;
    notifyListeners();
    bool current() =>
        _ownsAuthentication(owner) &&
        identical(deletionDialogScope, lineage) &&
        account.concerns(profile);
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
      void check() {
        if (!current()) throw const SessionOperationCancelled();
      }

      // A cancelled or failed challenge is never an ambiguous deletion.
      // No automatic fallback to a password or to the guest route.
      String? proof;
      if (withApple) {
        try {
          proof = await apple!.deletionProof(token!, check: check);
        } on AppleCredentialException catch (error) {
          if (error.code == 'cancelled' || error.code == 'interrupted') {
            return null;
          }
          rethrow;
        }
        check();
      }
      Future<void> request(String access) async {
        check();
        try {
          await ApiRequestDeadline.guarded(
            () => account.guest
                ? deletion.requestAccountDeletion(access)
                : proof != null
                ? apple!.deleteAccount(access, proof)
                : deletion.deleteAccount(access, currentPassword: password!),
            beforeWrite: check,
          );
        } on ApiProtocolException catch (error) {
          // Neither deletion route reads a success payload. A malformed body
          // after the acceptance status does not undo that acceptance.
          if (error.statusCode == 202 ||
              (account.guest && error.statusCode == 204)) {
            return;
          }
          requestFailure = error;
          rethrow;
        } catch (error) {
          requestFailure = error;
          rethrow;
        }
      }

      var probable = false;
      if (!account.guest) {
        _registeredDeletion = _RegisteredDeletion(expectedSession);
        probable = await _authorizedReportingRefusal(request);
      } else {
        final access = token!;
        try {
          await request(access);
        } on ApiFailure catch (error) {
          if (!current() || !_accessRefused(error)) {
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
      await _endDeletedAccount(account, probable: probable, owner: owner);
      return null;
    } catch (error) {
      if (!current()) return null;
      final bool passwordRefused =
          error is ApiFailure && error.code == 'invalid_current_password';
      final fromRequest = identical(error, requestFailure);
      if (fromRequest && _deliveryUnknown(error)) {
        _ambiguousAccountDeletions[this] = account;
      } else if ((passwordRefused ||
              error is ApiFailure &&
                  error.statusCode != null &&
                  error.statusCode != 401 &&
                  !_isTransientFailure(error)) &&
          _currentDeletionDoubt != null) {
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
      return notice = _deletionFailureNotice(fromRequest ? error : null);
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
