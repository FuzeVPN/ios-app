part of 'app_controller.dart';

/// Outcome of an automatic guest admission (resume or token renewal).
enum _GuestRecovery {
  /// The guest session is adopted and its account restored.
  admitted,

  /// A new session is committed; only its account restoration is pending.
  pending,

  /// A temporary failure (network, 429/5xx, Keystore): nothing was adopted or
  /// revoked, and a later attempt may succeed.
  deferred,

  /// Another reset, purchase, connection or renewal owns this moment.
  busy,

  /// Not applicable, definitively refused, or abandoned.
  refused,
}

/// A guest token renewal in flight; requests arriving meanwhile join [task].
/// [renewing] from the moment its preconditions passed until it settles: the
/// session is then being replaced, and other guest work waits.
class _GuestRenewal {
  _GuestRenewal(this.task);
  final Future<_GuestRecovery> task;
  bool renewing = false;

  /// The server answered that the stored guest credential opens no account
  /// (deleted or revoked guest), rather than failing for the moment.
  bool credentialRefused = false;
}

/// Automatic guest recovery deferred by a temporary failure, for [session]
/// only (null: it was attempted without any session).
class _GuestRecoveryDeferral {
  const _GuestRecoveryDeferral(this.session);
  final AuthSession? session;
}

/// A guest Retry-After delay in force: [timer] ends it at [deadline].
class _GuestRetryDelay {
  const _GuestRetryDelay(this.deadline, this.timer);
  final DateTime deadline;
  final Timer timer;
}

/// Guest credentials never enter preferences, diagnostics or presentation.
extension GuestAccountsController on VpnAppController {
  bool _syncGuestHomeAdmission() {
    final value = profile;
    if (!isSignedIn ||
        value == null ||
        !value.isGuest ||
        _guestHomeUserId == value.userId) {
      return false;
    }
    final subscription = _billing.subscription;
    final verifiedAccess = value.canUseVpn && subscription?.hasAccess == true;
    // Older installs have no UI marker. An existing VPN identity or an expired
    // server-confirmed Play subscription also proves a previous activation.
    final previousSubscription =
        subscription?.managedByLocalStore == true &&
        subscription?.expiresAt != null &&
        const {
          'expired',
          'canceled',
          'past_due',
          'withdrawn',
        }.contains(subscription?.status);
    if (!verifiedAccess && currentDeviceId == null && !previousSubscription) {
      return false;
    }
    _guestHomeUserId = value.userId;
    final store = _sessionStore;
    if (store is GuestOnboardingStore) {
      final operation = _sessionOperation;
      unawaited(() async {
        try {
          operation.check();
          await (store as GuestOnboardingStore).writeGuestOnboardingCompleted(
            userId: value.userId,
          );
        } catch (_) {
          // This UI marker grants no VPN rights. A valid subscription can
          // reconstruct it on the next launch even if local persistence fails.
        }
      }());
    }
    return true;
  }

  GuestApiRepository? get _guestApi =>
      _api is GuestApiRepository ? _api as GuestApiRepository : null;
  GuestCredentialStore? get _guestStore => _sessionStore is GuestCredentialStore
      ? _sessionStore as GuestCredentialStore
      : null;

  String _newGuestCredential() {
    final random = Random.secure();
    return base64Url
        .encode(List<int>.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  void _ensureAnonymousGuestScope() {
    if (_session == null &&
        sessionTermination == null &&
        _terminationTask == null &&
        !_sessionOperation.isCurrent) {
      _openSessionScope();
    }
  }

  /// The guest message for a failure that may come from the phone's
  /// network, once native code has said what it sees: no Internet, a
  /// captive portal whose page asks to sign in, or an API that does not
  /// answer from a present network. A network that Android could not
  /// validate is present (censored networks often block its check): the
  /// API does not answer from it. Null without a probe: the caller then
  /// keeps its message, at once as before. The answer is kept for
  /// [_guestConnectsFromCache].
  Future<String?>? _guestNetworkMessage(Object error) {
    if (error is! ApiFailure) return null;
    final Future<NetworkReachability?>? probe = _reachabilityProbe(error);
    if (probe == null) return null;
    return probe.then((NetworkReachability? reachability) {
      _guestReachability = reachability;
      return switch (reachability) {
        NetworkReachability.online ||
        NetworkReachability.unvalidated => 'guest.apiUnreachable',
        NetworkReachability.offline => 'guest.networkOffline',
        NetworkReachability.captive => 'guest.captivePortal',
        _ => null,
      };
    });
  }

  /// The guest network message last shown, for the notices that repeat it.
  String? get _guestNetworkMessageKey => switch (_guestMessage) {
    'guest.networkOffline' ||
    'guest.captivePortal' ||
    'guest.apiUnreachable' => _guestMessage,
    _ => null,
  };

  /// A guest token that could not be renewed near its expiry may still
  /// connect: it is valid, a network is present but the API does not answer,
  /// and the mode is offered with entries this device keeps. The connection
  /// then reaches its cached profile once the API fails again.
  Future<bool> _guestConnectsFromCache() async {
    final AuthSession? session = _session;
    final NetworkReachability? reachability = _guestReachability;
    final ProtocolPreference preference = effectiveProtocolPreference;
    if (session == null ||
        !session.expiresAt.isAfter(session.serverNow ?? DateTime.now()) ||
        (reachability != NetworkReachability.online &&
            reachability != NetworkReachability.unvalidated) ||
        preference == ProtocolPreference.openVpn) {
      return false;
    }
    final location = selectedLocation;
    if (_preparedGateway != null && location != null && profile != null) {
      return _preparedProfileAvailable(profile!.userId, location, preference);
    }
    return (preference == ProtocolPreference.automatic ||
            preference == ProtocolPreference.stealth) &&
        await _stealthCacheProposable();
  }

  void _guestFailure(Object error, {required String fallback}) {
    _guestMessage = switch (error) {
      ApiFailure(code: 'account_login_required') => 'guest.loginRequired',
      ApiFailure(code: 'email_exists') => 'guest.emailExists',
      PlayBillingException(code: 'cancelled')
          when BillingStore.current == BillingStore.appStore =>
        'billing.cancelled',
      NativeVpnException() => 'guest.secureStorageError',
      ApiFailure(statusCode: 409, code: 'app_store_test_purchase_not_allowed') =>
        'billing.testPurchaseRejected',
      // The receipt's owner opens no account any more (deleted): no retry
      // settles it, only the store's management.
      ApiFailure(statusCode: 409, code: 'app_store_account_mismatch') =>
        BillingController.playExistingReceiptMessageKey,
      ApiFailure(statusCode: 503) => 'guest.serviceUnavailable',
      _ => fallback,
    };
    if (error is ApiFailure &&
        error.statusCode != null &&
        _isTransientFailure(error)) {
      _guestRetryDelay?.timer.cancel();
      final seconds = (error.retryAfterSeconds ?? 5).clamp(1, 60);
      _guestRetryDelay = _GuestRetryDelay(
        DateTime.now().add(Duration(seconds: seconds)),
        Timer(Duration(seconds: seconds), () {
          _guestRetryDelay = null;
          if (!_disposed) notifyListeners();
        }),
      );
    }
  }

  bool _guestCurrent(Object owner, SessionOperation operation) =>
      !_disposed &&
      operation.isCurrent &&
      identical(operation, _sessionOperation) &&
      identical(owner, _guestActionOwner);

  /// The server answered that a guest credential opens no account (deleted or
  /// revoked guest). An account created since then asks for its sign-in.
  static bool _guestCredentialRefused(ApiFailure error) =>
      error.code != 'account_login_required' &&
      const {401, 403, 404, 410}.contains(error.statusCode);

  /// Opens another guest for a purchase, once, after the server refused the
  /// [retained] credential for good. A network filter may answer the same
  /// statuses: the new credential waits in the pending slot, where the next
  /// attempt finds it after a lost answer, and replaces the retained one only
  /// once the server accepted it. Null when the purchase was abandoned.
  Future<GuestSessionResult?> _openReplacementGuest({
    required String retained,
    required GuestCredentialStore store,
    required Future<GuestSessionResult> Function(String credential) open,
    required bool Function() current,
  }) async {
    var credential = await store.readPendingGuestCredential();
    if (!current()) return null;
    if (credential == null || credential == retained) {
      credential = _newGuestCredential();
      await store.writePendingGuestCredential(credential);
      if (!current()) return null;
    }
    final GuestSessionResult result;
    try {
      result = await open(credential);
    } on ApiFailure catch (error) {
      // Refused in its turn: storing the retained credential again frees the
      // pending slot, and the next attempt uses another one.
      if (_guestCredentialRefused(error) && current()) {
        await store.writeGuestCredential(retained);
      }
      rethrow;
    }
    if (!current()) return null;
    await store.writeGuestCredential(credential);
    return current() ? result : null;
  }

  Future<bool> _beginGuestPurchase(PlaySubscriptionPlan plan) async {
    if (_disposed ||
        isGuestActionBusy ||
        isAuthenticating ||
        isInitializing ||
        sessionTermination != null ||
        _billing.isBusy) {
      return false;
    }
    final owner = Object();
    _ensureAnonymousGuestScope();
    _guestActionOwner = owner;
    final operation = _sessionOperation;
    _guestMessage = null;
    notifyListeners();
    try {
      // Discover existing/pending purchases before creating a new principal.
      // The receipt can recover its original guest, never transfer ownership.
      final purchases = await _billing.queryRecoveryPurchases();
      if (!_guestCurrent(owner, operation)) return false;
      if (purchases.isNotEmpty) {
        if (isSignedIn) {
          await _billing.restorePurchases();
          await refreshGuestAccount();
          _guestMessage = _billing.messageKey;
          return false;
        }
        return await _recoverGuestPurchase(purchases, owner, operation);
      }
      if (!isSignedIn) {
        final store = _guestStore;
        final api = _guestApi;
        if (store == null || api == null) {
          _guestMessage = 'guest.serviceUnavailable';
          return false;
        }
        final retained = await store.readGuestCredential();
        if (!_guestCurrent(owner, operation)) return false;
        final credential = retained ?? _newGuestCredential();
        if (retained == null) await store.writeGuestCredential(credential);
        if (!_guestCurrent(owner, operation)) return false;
        // Written before HTTP: a lost response resumes the same owner later.
        await store.writeGuestAutoResume(true);
        if (!_guestCurrent(owner, operation)) return false;
        Future<GuestSessionResult> open(String credential) =>
            api.createGuestSession(
              guestCredential: credential,
              termsAccepted: true,
              privacyAccepted: true,
            );
        GuestSessionResult? result;
        try {
          result = await open(credential);
        } on ApiFailure catch (error) {
          if (retained == null || !_guestCredentialRefused(error)) rethrow;
          if (!_guestCurrent(owner, operation)) return false;
          result = await _openReplacementGuest(
            retained: retained,
            store: store,
            open: open,
            current: () => _guestCurrent(owner, operation),
          );
        }
        if (result == null || !_guestCurrent(owner, operation)) return false;
        if (!await _adoptGuestSession(result, operation)) return false;
      }
      if (!_guestCurrent(owner, operation)) return false;
      // Adopting an account invalidates the anonymous catalogue. Requery and
      // require exactly the price/offer the user selected before launching.
      await _billing.loadPlans();
      if (!_guestCurrent(owner, operation)) return false;
      final matches = _billing.plans.where((p) => p.sameOffer(plan));
      if (matches.isEmpty) {
        _guestMessage = 'billing.storeUnavailable';
        return false;
      }
      await _billing.purchase(matches.first);
      return _guestCurrent(owner, operation);
    } on SessionOperationCancelled {
      return false;
    } catch (error) {
      final Future<String?>? network = _guestNetworkMessage(error);
      final String? networkMessage = network == null ? null : await network;
      if (_guestCurrent(owner, operation)) {
        _guestFailure(
          error,
          fallback: networkMessage ?? 'billing.purchaseError',
        );
      }
      return false;
    } finally {
      if (identical(_guestActionOwner, owner)) {
        _guestActionOwner = null;
        if (!_disposed) notifyListeners();
      }
    }
  }

  Future<bool> _restoreGuestPurchases() async {
    if (_disposed ||
        isGuestActionBusy ||
        isAuthenticating ||
        isInitializing ||
        sessionTermination != null ||
        _billing.isBusy) {
      return false;
    }
    final owner = Object();
    _ensureAnonymousGuestScope();
    final operation = _sessionOperation;
    _guestActionOwner = owner;
    _guestMessage = 'billing.verifying';
    notifyListeners();
    try {
      if (isSignedIn) {
        await _billing.restorePurchases(userInitiated: true);
        if (!_guestCurrent(owner, operation)) return false;
        await refreshGuestAccount();
        _guestMessage = _billing.messageKey;
        return profile?.canUseVpn == true &&
            _billing.subscription?.hasAccess == true;
      }
      final purchases = await _billing.queryRecoveryPurchases(
        userInitiated: true,
      );
      if (!_guestCurrent(owner, operation)) return false;
      return await _recoverGuestPurchase(purchases, owner, operation);
    } on SessionOperationCancelled {
      return false;
    } catch (error) {
      final Future<String?>? network = _guestNetworkMessage(error);
      final String? networkMessage = network == null ? null : await network;
      if (_guestCurrent(owner, operation)) {
        _guestFailure(error, fallback: networkMessage ?? 'guest.restoreError');
      }
      return false;
    } finally {
      if (identical(_guestActionOwner, owner)) {
        _guestActionOwner = null;
        if (!_disposed) notifyListeners();
      }
    }
  }

  Future<bool> _recoverGuestPurchase(
    List<PlayPurchase> purchases,
    Object owner,
    SessionOperation operation,
  ) async {
    if (purchases.isEmpty) {
      _guestMessage = 'billing.restoreEmpty';
      return false;
    }
    final store = _guestStore;
    final api = _guestApi;
    if (store == null || api == null) {
      _guestMessage = 'guest.serviceUnavailable';
      return false;
    }
    // Refuse an ambiguous set of unrelated active owners. Never pick a
    // different owner's receipt silently or bind an existing credential to it.
    final owners = purchases.map((p) => p.obfuscatedAccountId).toSet();
    if (owners.length != 1 || purchases.length != 1) {
      _guestMessage = 'guest.restoreError';
      return false;
    }
    final purchase = purchases.single;
    // A receipt without an account token (an offer code redeemed in the
    // store) belongs to no guest: the service would refuse it, and asking
    // for the account used to buy it would mislead. Its management is
    // offered instead (canManageUnlinkedGuestReceipt).
    if (purchase.obfuscatedAccountId == null) {
      _guestMessage = BillingController.playExistingReceiptMessageKey;
      return false;
    }
    var pending = await store.readPendingGuestCredential();
    if (!_guestCurrent(owner, operation)) return false;
    if (pending == null) {
      // An explicit restore may resume this device's retained credential.
      // Only the server, after checking the receipt, may confirm its owner.
      // Keep a separate pending slot so a lost reply retries the same pair.
      pending = await store.readGuestCredential();
      if (!_guestCurrent(owner, operation)) return false;
      pending ??= _newGuestCredential();
      await store.writePendingGuestCredential(pending);
    }
    if (!_guestCurrent(owner, operation)) return false;
    GuestRestoreResult result;
    try {
      result = await api.restoreGuestSession(
        purchaseToken: purchase.purchaseToken,
        guestCredential: pending,
      );
    } on ApiFailure catch (error) {
      if (error.statusCode != 409 ||
          error.code != 'guest_credential_conflict') {
        rethrow;
      }
      if (!_guestCurrent(owner, operation)) return false;
      // A certain owner conflict never reassigns the retained credential.
      // Persist a fresh recovery credential before the single retry. A 503,
      // lost reply or registered owner leaves the original pending pair intact.
      pending = _newGuestCredential();
      await store.writePendingGuestCredential(pending);
      if (!_guestCurrent(owner, operation)) return false;
      result = await api.restoreGuestSession(
        purchaseToken: purchase.purchaseToken,
        guestCredential: pending,
      );
    }
    if (!_guestCurrent(owner, operation)) return false;
    // Native storage promotes active and removes pending atomically.
    await store.writeGuestCredential(pending);
    if (!_guestCurrent(owner, operation)) return false;
    await store.writeGuestAutoResume(true);
    if (!_guestCurrent(owner, operation)) return false;
    if (!await _adoptGuestSession(result, operation)) return false;
    if (!_guestCurrent(owner, operation)) return false;
    _billing.acceptRecoveredSubscription(
      recovered: result.subscription,
      purchaseStatus: result.purchaseStatus,
      purchase: purchase,
    );
    _guestMessage = result.purchaseStatus == 'pending'
        ? 'billing.pending'
        : _billing.messageKey;
    if (!result.subscription.hasAccess) {
      await _billing.loadPlans();
      if (!_guestCurrent(owner, operation)) return false;
    }
    return result.purchaseStatus == 'verified' &&
        result.subscription.hasAccess &&
        profile?.canUseVpn == true;
  }

  Future<bool> _adoptGuestSession(
    GuestSessionResult result,
    SessionOperation operation, {
    bool Function()? authorizationCurrent,
    void Function()? onSessionWriteSubmitted,
  }) async {
    void check() {
      operation.check();
      if (authorizationCurrent?.call() == false) {
        throw const SessionOperationCancelled();
      }
    }

    check();
    // The server owns the expiry of the session it just delivered: a device
    // clock running ahead must not reject it (its later 401s still count).
    if (!result.isGuest) throw const ApiProtocolException();
    final verified = await _api.me(result.session.accessToken);
    check();
    if (verified.userId != result.userId || !verified.isGuest) {
      throw const ApiProtocolException();
    }
    _withdrawAutomaticDiagnostics();
    await _sessionWrite(operation, () {
      check();
      onSessionWriteSubmitted?.call();
      return _sessionStore.writeSession(result.session, userId: result.userId);
    });
    check();
    // Automatic recovery is blocked, so only an explicit guest action admits
    // a guest now: that choice supersedes the earlier registered intent.
    _guestRecoveryBlocked = false;
    _issuedSession = result.session;
    _session = result.session;
    final restored = await _restoreAccount(
      verificationNeeded: false,
      notify: false,
      expectedUserId: result.userId,
      authorizationCurrent: authorizationCurrent,
    );
    check();
    notifyListeners();
    return restored;
  }

  Future<bool> _refreshGuestAccount() {
    final existing = _guestRefreshTask;
    if (existing != null) {
      _guestRefreshQueued = true;
      return existing;
    }
    final done = Completer<bool>();
    _guestRefreshTask = done.future;
    unawaited(() async {
      var refreshed = false;
      try {
        do {
          _guestRefreshQueued = false;
          refreshed = await _performGuestProfileRefresh();
        } while (_guestRefreshQueued && !_disposed && profile != null);
        done.complete(refreshed);
      } catch (_) {
        done.complete(false);
      } finally {
        if (identical(_guestRefreshTask, done.future)) {
          _guestRefreshTask = null;
          _guestRefreshQueued = false;
        }
      }
    }());
    return done.future;
  }

  Future<bool> _performGuestProfileRefresh() async {
    final before = profile;
    final session = _identityOf(_session);
    if (_disposed || before == null || session == null || _guestRenewing) {
      return false;
    }
    final operation = _sessionOperation;
    // Both kinds of claim replace the profile but keep its user ID and
    // session. A read of the previous profile can no longer publish or end it.
    bool current() =>
        operation.isCurrent &&
        identical(_identityOf(_session), session) &&
        identical(profile, before);
    try {
      final next = await _authorized(_api.me);
      if (!current() || next.userId != before.userId) return false;
      profile = next;
      // The right just read answers the refusal that asked for a subscription.
      if (next.canUseVpn && notice?.messageKey == 'guest.premiumRequired') {
        notice = null;
      }
      // Play also refreshes personal profiles when access changes.
      final confirmed = mayNeedEmailVerification && next.hasVerifiedEmail;
      if (next.profileRedacted || confirmed) mayNeedEmailVerification = false;
      _prepareProfilesInBackground();
      notifyListeners();
      if (confirmed) {
        await _safe<void>(
          _sessionWrite(operation, () async {
            if (!identical(profile, next) || mayNeedEmailVerification) return;
            await _preferences.writeVerificationNeeded(
              userId: next.userId,
              value: false,
            );
          }),
        );
        return operation.isCurrent && identical(profile, next);
      }
      return true;
    } on SessionOperationCancelled {
      return false;
    } on ApiFailure catch (error) {
      if (current()) await _handleSessionFailure(error, operation);
      return false;
    }
  }

  Future<bool> _claimGuestAccount({
    required String email,
    required String password,
    VoidCallback? onCredentialsAccepted,
  }) async {
    final before = profile;
    final activeToken = token;
    final api = _guestApi;
    if (_disposed ||
        api == null ||
        before == null ||
        activeToken == null ||
        !before.canClaimAccount ||
        isGuestActionBusy ||
        isAuthenticating) {
      return false;
    }
    final owner = Object();
    final operation = _sessionOperation;
    _guestActionOwner = owner;
    _guestMessage = null;
    notifyListeners();
    Object? failure;
    try {
      try {
        await api.claimGuestAccount(
          token: activeToken,
          email: email.trim(),
          password: password,
        );
      } catch (error) {
        failure = error;
      }
      if (!_guestCurrent(owner, operation)) return false;
      // A lost response may follow an already committed conversion. The
      // initiator's unchanged token is the sole source of personal permissions.
      final next = await _api.me(activeToken);
      if (!_guestCurrent(owner, operation)) return false;
      if (next.userId != before.userId) throw const ApiProtocolException();
      profile = next;
      if (!next.isGuest &&
          next.canManageAccount &&
          !next.profileRedacted &&
          next.email.trim().toLowerCase() == email.trim().toLowerCase()) {
        // The account holds these credentials: the form offers them now,
        // before this profile, which removes the form, is shown.
        onCredentialsAccepted?.call();
        mayNeedEmailVerification = next.emailVerified != true;
        // Claim never rewrites the session or touches keys/device/tunnel.
        // A cleanup failure cannot undo an already committed conversion.
        await _safe<void>(
          _guestStore?.clearGuestCredentials() ?? Future<void>.value(),
        );
        if (!_guestCurrent(owner, operation)) return false;
        _guestMessage = 'guest.claimSuccess';
        return true;
      }
      if (!next.isGuest || !next.canClaimAccount) {
        _guestMessage = 'guest.loginRequired';
      } else {
        // The API has just answered: its message stays, without a probe.
        _guestFailure(
          failure ?? const ApiProtocolException(),
          fallback: 'guest.claimError',
        );
      }
      return false;
    } on SessionOperationCancelled {
      return false;
    } catch (error) {
      // When the phone's network is the cause, it is said rather than a
      // failed creation.
      final Object cause = failure ?? error;
      final Future<String?>? network = _guestNetworkMessage(cause);
      final String? networkMessage = network == null ? null : await network;
      if (_guestCurrent(owner, operation)) {
        _guestFailure(cause, fallback: networkMessage ?? 'guest.claimError');
      }
      return false;
    } finally {
      if (identical(_guestActionOwner, owner)) {
        _guestActionOwner = null;
        if (!_disposed) notifyListeners();
      }
    }
  }

  void _guestBillingChanged() {
    if (_disposed) return;
    // A restore may have relayed an outstanding payment to the welcome
    // page. Further Play callbacks and signed-in restores go through Billing
    // alone. Retire that relay once its purchase has settled.
    final settledWait =
        (_guestMessage == 'billing.pending' ||
            _guestMessage == 'billing.verifying') &&
        !_billing.isBusy &&
        !_billing.hasUnsettledPurchase;
    if (settledWait) _guestMessage = null;
    if (_syncGuestHomeAdmission() || settledWait) {
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
    }
    final value = profile;
    if (value == null ||
        (!value.isGuest &&
            !value.profileRedacted &&
            value.canUseVpn &&
            _billing.subscription?.managedByLocalStore != true)) {
      _guestObservedAccess = null;
      return;
    }
    final access = _billing.subscription?.hasAccess;
    if (access == null || access == _guestObservedAccess) return;
    _guestObservedAccess = access;
    scheduleMicrotask(() async {
      if (_disposed || await refreshGuestAccount() || _disposed) return;
      // Not read: the next billing event asks for the profile again.
      if (_guestObservedAccess == access) _guestObservedAccess = null;
    });
  }

  void _invalidateGuestResume() {
    // Termination invalidates the session scope first. A new login must not
    // wait for the abandoned lookup; its old callback still owns that scope.
    _guestResumeTask = null;
  }

  Future<_GuestRecovery> _resumeGuestSession(
    SessionOperation operation, {
    AuthSession? previous,
  }) {
    // A registered intent whose opt-out could not be committed yet.
    if (_guestRecoveryBlocked) return Future.value(_GuestRecovery.refused);
    if (isAuthenticating) return Future.value(_GuestRecovery.busy);
    final existing = _guestResumeTask;
    if (existing != null) return existing;
    if (profile?.isGuest == false) return Future.value(_GuestRecovery.refused);
    if (_guestActionOwner != null) return Future.value(_GuestRecovery.busy);
    final done = Completer<_GuestRecovery>();
    _guestResumeTask = done.future;
    _ensureAnonymousGuestScope();
    final activeOperation = operation.isCurrent ? operation : _sessionOperation;
    unawaited(() async {
      try {
        done.complete(
          await _performGuestResume(activeOperation, previous: previous),
        );
      } on SessionOperationCancelled {
        done.complete(_GuestRecovery.refused);
      } catch (_) {
        done.complete(_GuestRecovery.refused);
      } finally {
        if (identical(_guestResumeTask, done.future)) {
          _guestResumeTask = null;
          if (!_disposed) notifyListeners();
        }
      }
    }());
    return done.future;
  }

  Future<_GuestRecovery> _performGuestResume(
    SessionOperation operation, {
    AuthSession? previous,
  }) async {
    final api = _guestApi;
    final store = _guestStore;
    if (api == null || store == null || _disposed || sessionTermination != null) {
      return _GuestRecovery.refused;
    }
    if (isAuthenticating || _guestRenewing) return _GuestRecovery.busy;
    final originalSession = _session;
    final originalUserId = profile?.userId;
    final authenticationGeneration = _authenticationGeneration;
    AuthSession? candidateSession;
    String? candidateUserId;
    var sessionWriteSubmitted = false;
    bool authorizationCurrent() {
      final currentUserId = profile?.userId;
      // Admission may replace its own session and profile, never another one.
      return !_disposed &&
          !isAuthenticating &&
          authenticationGeneration == _authenticationGeneration &&
          sessionTermination == null &&
          identical(operation, _sessionOperation) &&
          operation.isCurrent &&
          (identical(_session, originalSession) ||
              (candidateSession != null &&
                  identical(_session, candidateSession))) &&
          (currentUserId == null ||
              currentUserId == originalUserId ||
              currentUserId == candidateUserId);
    }

    void check() {
      operation.check();
      if (!authorizationCurrent()) throw const SessionOperationCancelled();
    }

    Future<void> reconcileSubmittedWrite() async {
      // A submitted write can commit before cancellation or a late exception.
      // A logout or a newer account owns its own cleanup; never purge it.
      // This abandoned automatic admission only erases what it may have
      // committed: it is neither an expiry nor a logout, so automatic
      // recovery, its message and any Retry-After delay are kept.
      final currentUserId = profile?.userId;
      if (sessionWriteSubmitted &&
          !_disposed &&
          operation.isCurrent &&
          identical(operation, _sessionOperation) &&
          sessionTermination == null &&
          (identical(_session, originalSession) ||
              identical(_session, candidateSession)) &&
          (currentUserId == null ||
              currentUserId == originalUserId ||
              currentUserId == candidateUserId)) {
        await _terminateSession(abandoned: true);
      }
    }

    // A committed candidate whose restoration failed stays pending; anything
    // else (a 401 already ended it) is refused.
    _GuestRecovery restorationOutcome(bool restored) => restored
        ? _GuestRecovery.admitted
        : candidateSession != null &&
              identical(_session, candidateSession) &&
              sessionTermination == null
        ? _GuestRecovery.pending
        : _GuestRecovery.refused;

    check();
    _guestRecoveryDeferral = null;
    try {
      if (!await store.readGuestAutoResume()) return _GuestRecovery.refused;
      check();
      final credential = await store.readGuestCredential();
      check();
      if (credential == null) return _GuestRecovery.refused;
      final result = await api.createGuestSession(guestCredential: credential);
      check();
      candidateSession = result.session;
      candidateUserId = result.userId;
      if (previous != null && _sessionStore is GuestSessionRenewalStore) {
        final next = await _api.me(result.session.accessToken);
        check();
        if (!next.isGuest || next.userId != result.userId) {
          throw const ApiProtocolException();
        }
        await _sessionWrite(operation, () {
          check();
          sessionWriteSubmitted = true;
          return (_sessionStore as GuestSessionRenewalStore)
              .replaceGuestSession(result.session, userId: result.userId);
        });
        check();
        _issuedSession = result.session;
        _session = result.session;
        return restorationOutcome(
          await _restoreAccount(
            notify: false,
            expectedUserId: result.userId,
            authorizationCurrent: authorizationCurrent,
          ),
        );
      }
      return restorationOutcome(
        await _adoptGuestSession(
          result,
          operation,
          authorizationCurrent: authorizationCurrent,
          onSessionWriteSubmitted: () => sessionWriteSubmitted = true,
        ),
      );
    } on SessionOperationCancelled {
      await reconcileSubmittedWrite();
      rethrow;
    } catch (error) {
      final Future<String?>? network = _guestNetworkMessage(error);
      final String? networkMessage = network == null ? null : await network;
      if (!authorizationCurrent()) {
        await reconcileSubmittedWrite();
        return _GuestRecovery.refused;
      }
      // Published first: an abandoned admission's purge keeps this message.
      _guestFailure(
        error,
        fallback: networkMessage ?? 'guest.serviceUnavailable',
      );
      if (!sessionWriteSubmitted && _isTransientFailure(error)) {
        _guestRecoveryDeferral = _GuestRecoveryDeferral(previous);
        return _GuestRecovery.deferred;
      }
      await reconcileSubmittedWrite();
      return _GuestRecovery.refused;
    }
  }

  /// A guest renewal replaces the session operation before activation starts.
  /// Keep the tap bound to its lineage and cancellable through the store write.
  Future<bool> _renewGuestForConnection({required bool allowCache}) async {
    if (isConnecting || isIdentityBusy || isDisconnecting) return false;
    final lineage = _sessionOperation.lineage;
    final epoch = ++_networkAttemptEpoch;
    final owner = _beginConnectionWork();
    _tunnelAttemptOwner = owner;
    bool current() =>
        !_disposed &&
        _sessionOperation.isCurrent &&
        identical(_sessionOperation.lineage, lineage) &&
        _networkAttemptEpoch == epoch;
    notifyListeners();
    try {
      if (!current()) return false;
      final result = await _renewGuestSession(owner: owner);
      if (!current()) return false;
      if (result != _GuestRecovery.admitted) {
        final cached = allowCache && await _guestConnectsFromCache();
        if (!current()) return false;
        if (!cached) {
          notice = AppNotice(
            titleKey: 'billing.title',
            messageKey: _guestNetworkMessageKey ?? 'guest.serviceUnavailable',
          );
          return false;
        }
      }
    } finally {
      if (identical(owner, _connectionOwner)) {
        _releaseConnectionWork();
        notifyListeners();
      }
    }
    return current();
  }

  /// [owner] is the connection or identity work whose request was refused: it
  /// hands its session over to the renewal and is released if it succeeds.
  Future<_GuestRecovery> _renewGuestSession({Object? owner}) {
    final existing = _guestRenewal;
    if (existing != null) return existing.task;
    final done = Completer<_GuestRecovery>();
    final attempt = _GuestRenewal(done.future);
    _guestRenewal = attempt;
    unawaited(() async {
      try {
        done.complete(await _performGuestSessionRenewal(attempt, owner));
      } catch (_) {
        done.complete(_GuestRecovery.refused);
      } finally {
        if (identical(_guestRenewal, attempt)) {
          _guestRenewal = null;
        }
      }
    }());
    return done.future;
  }

  /// [_renewGuestSession], with whether the server explicitly refused the
  /// stored guest credential during that renewal.
  Future<(_GuestRecovery, bool)> _renewGuestSessionReportingRefusal({
    Object? owner,
  }) async {
    final task = _renewGuestSession(owner: owner);
    final attempt = _guestRenewal;
    final result = await task;
    return (
      result,
      attempt != null &&
          identical(attempt.task, task) &&
          attempt.credentialRefused,
    );
  }

  Future<_GuestRecovery> _performGuestSessionRenewal(
    _GuestRenewal attempt,
    Object? owner,
  ) async {
    final before = profile;
    final api = _guestApi;
    final store = _guestStore;
    final renewal = _sessionStore;
    if (_disposed ||
        before?.isGuest != true ||
        api == null ||
        store == null ||
        renewal is! GuestSessionRenewalStore) {
      return _GuestRecovery.refused;
    }
    bool ownedByOther(Object? current) =>
        current != null && !identical(current, owner);
    final deletingOwnGuest =
        owner != null &&
        identical(owner, _deletionOwner) &&
        _ownsAuthentication(owner);
    if ((isAuthenticating && !deletingOwnGuest) ||
        _guestActionOwner != null ||
        ownedByOther(_connectionOwner) ||
        ownedByOther(_identityMutation) ||
        (isConnecting && _connectionOwner == null)) {
      return _GuestRecovery.busy;
    }
    // The server's Retry-After delay owns the next attempt (A13-dart-vpn-02).
    if (_guestRetryDelay != null) return _GuestRecovery.deferred;
    final oldOperation = _sessionOperation;
    attempt.renewing = true;
    try {
      if (!await store.readGuestAutoResume()) return _GuestRecovery.refused;
      oldOperation.check();
      final credential = await store.readGuestCredential();
      oldOperation.check();
      if (credential == null) return _GuestRecovery.refused;
      final GuestSessionResult result;
      try {
        result = await api.createGuestSession(guestCredential: credential);
      } on ApiFailure catch (error) {
        attempt.credentialRefused = const {
          401,
          403,
          404,
          410,
        }.contains(error.statusCode);
        rethrow;
      }
      oldOperation.check();
      final doubt = _currentDeletionDoubt;
      final next = await _api.me(result.session.accessToken);
      oldOperation.check();
      // The server owns the expiry of the session it just delivered.
      if (!next.isGuest ||
          next.userId != before!.userId ||
          result.userId != before.userId) {
        throw const ApiProtocolException();
      }
      _liftDeletionDoubt(doubt);
      final migration = locationMigration;
      // Retire old authorizations before committing the new token. Late 401
      // responses and old writes can no longer end this renewed session. The
      // connection or identity work of the retired operation is released with
      // them: the owner that handed its session over, and any work started
      // meanwhile, which can no longer release itself.
      oldOperation.invalidate();
      _invalidateListRefreshes();
      _resetMigration();
      // Keep Cancel available while the replacement is being stored. A new
      // command admitted after cancellation owns its own progress.
      final retiringOwner = _connectionOwner;
      _identityMutation = null;
      _sessionOperation = SessionOperation(lineage: oldOperation.lineage);
      final operation = _sessionOperation;
      await _sessionWrite(
        operation,
        () => (renewal as GuestSessionRenewalStore).replaceGuestSession(
          result.session,
          userId: before.userId,
        ),
      );
      operation.check();
      _issuedSession = result.session;
      _session = result.session;
      profile = next;
      if (retiringOwner != null && identical(retiringOwner, _connectionOwner)) {
        _releaseConnectionWork();
      }
      _noticeClockAhead(result.session);
      _revocationOperation = _identityScope(currentDeviceId);
      _revocationTask = null;
      final context = _migrationScope();
      context.value = migration;
      // As at the account's restoration: followed only while no tunnel runs
      // (a VPN host kept without one runs none), else by itself once that
      // tunnel no longer runs ([_followMigrationHeldByTunnel]);
      // [resumeLocationMigration] stops one when asked.
      if (migration?.status.isPending == true) {
        if (_noTunnelRunning) {
          unawaited(_followLocationMigration(context, refreshFirst: true));
        } else {
          _holdMigrationFollow(context);
        }
      }
      notifyListeners();
      return _GuestRecovery.admitted;
    } on SessionOperationCancelled {
      return _GuestRecovery.refused;
    } catch (error) {
      final Future<String?>? network = _guestNetworkMessage(error);
      final String? networkMessage = network == null ? null : await network;
      if (_disposed ||
          !_sessionOperation.isCurrent ||
          !identical(oldOperation.lineage, _sessionOperation.lineage)) {
        return _GuestRecovery.refused;
      }
      // The deletion in progress draws this conclusion itself.
      if (attempt.credentialRefused &&
          !deletingOwnGuest &&
          oldOperation.isCurrent &&
          _endGuestProbablyDeleted(before!.userId)) {
        return _GuestRecovery.refused;
      }
      _guestFailure(
        error,
        fallback: networkMessage ?? 'guest.serviceUnavailable',
      );
      if (!oldOperation.isCurrent &&
          _session != null &&
          profile?.userId == before?.userId) {
        await _terminateSession(expired: true);
        return _GuestRecovery.refused;
      }
      // Before the commit point nothing changed: a temporary failure keeps
      // the session, which a later request renews.
      return oldOperation.isCurrent && _isTransientFailure(error)
          ? _GuestRecovery.deferred
          : _GuestRecovery.refused;
    } finally {
      attempt.renewing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> _signInSeparately({
    required String email,
    required String password,
    VoidCallback? onCredentialsAccepted,
  }) async {
    if (_disposed ||
        isAuthenticating ||
        isGuestActionBusy ||
        sessionTermination != null ||
        isIdentityBusy ||
        isConnecting) {
      return false;
    }
    final operation = _sessionOperation;
    final owner = _beginAuthentication();
    notice = null;
    notifyListeners();
    try {
      final candidate = await _api.login(email: email, password: password);
      operation.check();
      if (!_ownsAuthentication(owner)) return false;
      final candidateProfile = await _api.me(candidate.accessToken);
      operation.check();
      if (!_ownsAuthentication(owner)) return false;
      if (candidateProfile.isGuest ||
          candidateProfile.profileRedacted ||
          !candidateProfile.canManageAccount) {
        throw const ApiProtocolException();
      }
      // Accepted: the form offers these credentials while it is still shown.
      // Ending the guest session below replaces the whole screen, the form
      // with it, long before this returns.
      onCredentialsAccepted?.call();
      // Explicit separate login. Validate first so an invalid password never
      // discards the usable guest's purchase or live VPN session.
      await _signOut(authenticationOwner: owner);
      if (!_ownsAuthentication(owner) || sessionTermination != null) {
        return false;
      }
      _sessionOperation.invalidate();
      _openSessionScope();
      final admissionOperation = _sessionOperation;
      try {
        final restored = await _setSession(
          candidate,
          verificationNeeded: false,
          authorizationCurrent: () => _ownsAuthentication(owner),
        );
        if (!_ownsAuthentication(owner) ||
            !admissionOperation.isCurrent ||
            !identical(admissionOperation, _sessionOperation)) {
          return false;
        }
        notifyListeners();
        return restored;
      } on NativeVpnException catch (error) {
        // An interrupted first write can leave candidate material in native
        // storage. Clean it only while this admission still owns the session.
        if (_ownsAuthentication(owner) &&
            admissionOperation.isCurrent &&
            identical(admissionOperation, _sessionOperation)) {
          await _handleInitialSessionWriteFailure(error);
        }
        return false;
      }
    } on SessionOperationCancelled {
      return false;
    } on ApiFailure catch (error) {
      if (_ownsAuthentication(owner)) {
        _setApiFailureNotice(error);
      }
      return false;
    } catch (error) {
      if (_ownsAuthentication(owner)) {
        _guestFailure(error, fallback: 'guest.serviceUnavailable');
      }
      return false;
    } finally {
      if (_ownsAuthentication(owner)) {
        _finishAuthentication(owner);
        notifyListeners();
      }
    }
  }
}
