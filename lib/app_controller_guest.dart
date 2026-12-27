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

  /// Only a network probe made for this renewal may permit a cached start.
  NetworkReachability? reachability;
}

/// Automatic guest recovery deferred by a temporary failure, for [session]
/// only (null: it was attempted without any session).
class _GuestRecoveryDeferral {
  const _GuestRecoveryDeferral(this.session);
  final AuthSession? session;
}

/// The guest messages withdrawn by what published them.
enum _GuestMessageSource {
  /// An automatic recovery or renewal, until a guest session is delivered.
  recovery,

  /// An account creation, until its page is left.
  claim,
}

/// A guest Retry-After delay in force: [timer] ends it at [deadline].
class _GuestRetryDelay {
  const _GuestRetryDelay(this.deadline, this.timer);
  final DateTime deadline;
  final Timer timer;
}

/// A purchase or a restoration asked by the user. [operation] follows its
/// session when it leaves a technical guest for the one that paid.
class _GuestPurchaseAction {
  _GuestPurchaseAction(this.operation);
  SessionOperation operation;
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
  /// keeps its message, at once as before.
  Future<String?>? _guestNetworkMessage(
    Object error, {
    _GuestRenewal? renewal,
  }) {
    if (error is PlayBillingException) return _guestStoreNetworkMessage(error);
    if (error is! ApiFailure) return null;
    final Future<NetworkReachability?>? probe = _reachabilityProbe(error);
    if (probe == null) return null;
    return probe.then((NetworkReachability? reachability) {
      renewal?.reachability = reachability;
      return switch (reachability) {
        NetworkReachability.online ||
        NetworkReachability.unvalidated => 'guest.apiUnreachable',
        NetworkReachability.offline => 'guest.networkOffline',
        NetworkReachability.captive => 'guest.captivePortal',
        _ => null,
      };
    });
  }

  /// The same for a failure of the store, which says nothing of the API: only
  /// a missing network explains it. Without an answer from native code, the
  /// store's own word is taken.
  Future<String?>? _guestStoreNetworkMessage(PlayBillingException error) {
    final String? unanswered = error.code == 'network'
        ? 'guest.networkOffline'
        : null;
    final Future<NetworkReachability?>? probe = _networkReachability();
    if (probe == null) {
      return unanswered == null ? null : Future<String?>.value(unanswered);
    }
    return probe.then(
      (NetworkReachability? reachability) => switch (reachability) {
        NetworkReachability.offline => 'guest.networkOffline',
        NetworkReachability.captive => 'guest.captivePortal',
        NetworkReachability.online || NetworkReachability.unvalidated => null,
        NetworkReachability.unknown || null => unanswered,
      },
    );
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
  Future<bool> _guestConnectsFromCache(_GuestRenewal renewal) async {
    final AuthSession? session = _session;
    final NetworkReachability? reachability = renewal.reachability;
    final ProtocolPreference preference = effectiveProtocolPreference;
    if (renewal.credentialRefused ||
        session == null ||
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

  /// Says that the guest session could not be recovered or renewed now.
  void _noticeGuestUnavailable() {
    notice = _guestRecoveryNotice = AppNotice(
      titleKey: 'billing.title',
      messageKey: _guestNetworkMessageKey ?? 'guest.serviceUnavailable',
    );
  }

  /// A guest session was delivered: what an earlier automatic attempt met no
  /// longer holds. Any other notice or message stays.
  void _forgetGuestRecoveryFailure() {
    if (_isShown(_guestRecoveryNotice)) notice = null;
    _guestRecoveryNotice = null;
    if (_guestMessageSource == _GuestMessageSource.recovery) {
      _guestMessage = null;
    }
  }

  /// The API's own answer that a stored credential opens no guest: one it
  /// never created (the request of a first purchase never reached it), or a
  /// guest it closed since.
  static bool _opensNoGuest(Object error) => switch (error) {
    ApiException(statusCode: 400, errorCode: 'invalid_guest_request') ||
    ApiException(statusCode: 401, errorCode: 'unauthorized') => true,
    _ => false,
  };

  /// [source]: what alone may withdraw this message later, if anything.
  void _guestFailure(
    Object error, {
    required String fallback,
    _GuestMessageSource? source,
  }) {
    _guestMessage = switch (error) {
      ApiFailure(code: 'account_login_required') => 'guest.loginRequired',
      ApiFailure(code: 'email_exists') => 'guest.emailExists',
      PlayBillingException(code: 'cancelled')
          when BillingStore.current == BillingStore.appStore =>
        'billing.cancelled',
      NativeVpnException() => 'guest.secureStorageError',
      ApiFailure(
        statusCode: 409,
        code: 'app_store_test_purchase_not_allowed',
      ) =>
        'billing.testPurchaseRejected',
      // The receipt's owner opens no account any more (deleted): no retry
      // settles it, only the store's management.
      ApiFailure(statusCode: 409, code: 'app_store_account_mismatch') =>
        BillingController.playExistingReceiptMessageKey,
      ApiFailure(statusCode: 503) => 'guest.serviceUnavailable',
      _ => fallback,
    };
    _guestMessageSource = source;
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
    _ensureAnonymousGuestScope();
    final operation = _sessionOperation;
    final owner = _GuestPurchaseAction(operation);
    _guestActionOwner = owner;
    final preparation = _billing.purchasePreparation;
    // Leaving the offers gives up the purchase: no guest is created for it and
    // no payment sheet opens. A guest already requested is still adopted.
    bool purchaseCurrent() =>
        _guestCurrent(owner, operation) &&
        preparation == _billing.purchasePreparation;
    _guestMessage = null;
    notifyListeners();
    try {
      // Discover existing/pending purchases before creating a new principal.
      // The receipt can recover its original guest, never transfer ownership.
      final purchases = await _billing.queryRecoveryPurchases();
      if (!_guestCurrent(owner, operation)) return false;
      if (purchases.isNotEmpty) {
        return isSignedIn
            ? await _restoreSignedInPurchases(owner)
            : await _recoverGuestPurchase(purchases, owner);
      }
      if (!purchaseCurrent()) return false;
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
        if (!purchaseCurrent()) return false;
        // Written before HTTP: a lost response resumes the same owner later.
        // From here on this guest is requested, even if the user leaves.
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
      if (!purchaseCurrent()) return false;
      final matches = _billing.plans.where((p) => p.sameOffer(plan));
      if (matches.isEmpty) {
        // Another price, or no trial any more: the plans just read again are
        // shown. Only a catalogue that failed says why, with its own message.
        _guestMessage = _billing.plans.isEmpty
            ? _billing.messageKey ?? 'billing.storeUnavailable'
            : 'billing.offerChanged';
        return false;
      }
      await _billing.purchase(matches.first);
      return _guestCurrent(owner, operation);
    } on SessionOperationCancelled {
      return false;
    } catch (error) {
      final Future<String?>? network = _guestNetworkMessage(error);
      final String? networkMessage = network == null ? null : await network;
      if (_guestCurrent(owner, owner.operation)) {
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
    _ensureAnonymousGuestScope();
    final operation = _sessionOperation;
    final owner = _GuestPurchaseAction(operation);
    _guestActionOwner = owner;
    _guestMessage = 'billing.verifying';
    notifyListeners();
    try {
      if (isSignedIn) {
        return await _restoreSignedInPurchases(owner, userInitiated: true);
      }
      final purchases = await _billing.queryRecoveryPurchases(
        userInitiated: true,
      );
      if (!_guestCurrent(owner, operation)) return false;
      return await _recoverGuestPurchase(purchases, owner);
    } on SessionOperationCancelled {
      return false;
    } catch (error) {
      final Future<String?>? network = _guestNetworkMessage(error);
      final String? networkMessage = network == null ? null : await network;
      if (_guestCurrent(owner, owner.operation)) {
        if (error is PlayBillingException && networkMessage != null) {
          // Even a closed prompt: without a network, it could not succeed.
          _guestMessage = networkMessage;
        } else if (error is PlayBillingException &&
            error.code == 'cancelled' &&
            BillingStore.current == BillingStore.appStore) {
          // Dismissing the restore prompt never cancels a purchase.
          _guestMessage = null;
        } else {
          _guestFailure(
            error,
            // The App Store did not answer: the Apple Account is not at fault.
            fallback: error is PlayBillingException && error.code == 'network'
                ? 'billing.restoreError'
                : networkMessage ?? 'guest.restoreError',
          );
        }
      }
      return false;
    } finally {
      if (identical(_guestActionOwner, owner)) {
        _guestActionOwner = null;
        if (!_disposed) notifyListeners();
      }
    }
  }

  /// The signed-in guest of a checkout left before paying, never activated
  /// (the app still shows its welcome page): nothing of it would be lost. A
  /// right, a past subscription or a payment that may still be confirmed makes
  /// it a guest like any other.
  bool get _isTechnicalGuest =>
      isSignedIn &&
      !canShowHome &&
      profile?.canUseVpn != true &&
      _noTunnelRunning &&
      !isConnecting &&
      _billing.subscription?.hasAccess == false &&
      _billing.subscription?.status == 'inactive' &&
      _billing.holdsOnlyForeignReceipts;

  /// The receipts of an activated guest or an account are only restored to
  /// itself. A technical guest must not hide the subscription another guest
  /// paid: the server then checks that receipt, as without any session.
  Future<bool> _restoreSignedInPurchases(
    _GuestPurchaseAction owner, {
    bool userInitiated = false,
  }) async {
    final operation = owner.operation;
    await _billing.restorePurchases(userInitiated: userInitiated);
    if (!_guestCurrent(owner, operation)) return false;
    if (_isTechnicalGuest) {
      final purchases = await _billing.queryRecoveryPurchases();
      if (!_guestCurrent(owner, operation)) return false;
      return _recoverGuestPurchase(purchases, owner);
    }
    await refreshGuestAccount();
    if (!_guestCurrent(owner, operation)) return false;
    _guestMessage = _billing.messageKey;
    return profile?.canUseVpn == true &&
        _billing.subscription?.hasAccess == true;
  }

  /// Ends the technical guest [owner] acts for, now that the server has
  /// handed over the guest that paid. As an abandoned admission: neither an
  /// expiry nor a logout, and automatic recovery stays. Null when something
  /// else owns the session since: a logout, a sign-in, an unconfirmed end. The
  /// credential still pending then lets the next restoration finish.
  Future<SessionOperation?> _leaveTechnicalGuest(
    _GuestPurchaseAction owner,
  ) async {
    await _terminateSession(abandoned: true);
    if (_disposed) return null;
    if (_terminationVoluntary ||
        _session != null ||
        isAuthenticating ||
        isGuestActionBusy) {
      return null;
    }
    if (sessionTermination != null) {
      _guestMessage = 'guest.restoreError';
      notifyListeners();
      return null;
    }
    _ensureAnonymousGuestScope();
    // Owned again before anything is published: billing restores nothing by
    // itself behind this action.
    _guestActionOwner = owner;
    return owner.operation = _sessionOperation;
  }

  Future<bool> _recoverGuestPurchase(
    List<PlayPurchase> purchases,
    _GuestPurchaseAction owner,
  ) async {
    var operation = owner.operation;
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
    if (isSignedIn) {
      // Its own payment or a tunnel may have arrived while the server
      // answered: it is kept, and so is the credential still pending.
      if (!_isTechnicalGuest) {
        _guestMessage = _billing.messageKey;
        return false;
      }
      final next = await _leaveTechnicalGuest(owner);
      if (next == null) return false;
      operation = next;
    }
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
    _forgetGuestRecoveryFailure();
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
      // The server already converted this guest. Its obsolete credential
      // cannot renew the access. Use the same expiry path as restoration.
      if (awaitingClaimedProfile && _guestExpiresWithin(Duration.zero)) {
        final renewed = await _renewExpiredAccess(_session!, operation);
        if (!renewed || !current()) return false;
      }
      final next = await _authorized(_api.me);
      if (!current() || next.userId != before.userId) return false;
      if (before.isGuest && _isPersonal(next)) {
        // The first proof of a conversion whose own answers were lost.
        final bool announced = awaitingClaimedProfile;
        _publishClaimedProfile(next, byEmail: announced);
        if (!announced) _announceClaimedAccount();
        _prepareProfilesInBackground();
        notifyListeners();
        await _forgetClaimedGuest(operation);
        return operation.isCurrent && identical(profile, next);
      }
      profile = next;
      // What was just read answers the refusal, or the reminder, that asked
      // for a subscription or for a confirmed address.
      if (next.canUseVpn && notice?.messageKey == 'guest.premiumRequired' ||
          next.hasVerifiedEmail &&
              (notice?.messageKey == 'verification.requestReceived' ||
                  const {
                    'email_verification_required',
                    'verification_email_sent',
                    'account_created_email_unavailable',
                  }.contains(notice?.arguments['code']))) {
        notice = null;
      }
      if (before.isGuest) _liftGuestLimits();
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

  /// A profile that proves an account's personal permissions. A redacted one
  /// proves nothing.
  static bool _isPersonal(UserProfile value) =>
      !value.isGuest && value.canManageAccount && !value.profileRedacted;

  /// A cached guest profile can outlive an accepted conversion.
  bool get canSubmitGuestClaim =>
      profile?.isGuest == true &&
      profile?.canClaimAccount == true &&
      !awaitingClaimedProfile;

  /// Ends the conversion of a guest on its first personal profile, whichever
  /// read brings it. The session, the device and the tunnel are unchanged.
  /// [byEmail]: the address given here stays to be confirmed unless the
  /// profile says otherwise.
  void _publishClaimedProfile(UserProfile next, {required bool byEmail}) {
    _claimedIdentity = null;
    profile = next;
    _liftGuestLimits();
    mayNeedEmailVerification = byEmail
        ? next.emailVerified != true
        : next.emailVerified == false;
    // The failure this account just contradicted.
    if (_guestMessageSource == _GuestMessageSource.claim ||
        _guestMessage == 'guest.loginRequired') {
      _guestMessage = null;
    }
  }

  /// Says once that the account exists, on the page its creation returns to.
  void _announceClaimedAccount({bool emailUnsent = false}) {
    notice = emailUnsent
        ? _controllerNotice('account_created_email_unavailable')
        : const AppNotice(
            titleKey: 'settings.account',
            messageKey: 'guest.claimSuccess',
          );
  }

  /// Always called inside the session write queue. A Google intent resuming
  /// after restoration and a concurrent profile read can prove the same
  /// conversion. Only failed cleanups should be repeated.
  Future<void> _clearConvertedGuest(
    GuestCredentialStore store,
    _SessionIdentity identity,
  ) async {
    if (identity.guestCredentialsCleared) return;
    await store.clearGuestCredentials();
    identity.guestCredentialsCleared = true;
  }

  /// A cleanup failure cannot undo an already committed conversion.
  Future<void> _forgetClaimedGuest(SessionOperation operation) async {
    final store = _guestStore;
    final identity = _identityOf(_session);
    if (store == null || identity == null) return;
    await _safe<void>(
      _sessionWrite(operation, () async {
        if (!identical(_identityOf(_session), identity)) return;
        await _clearConvertedGuest(store, identity);
      }),
    );
  }

  /// A new action of the offers page replaces the outcome of the last one.
  void _dismissGuestOutcome() {
    if (_disposed || _guestMessage == null || _guestMessageSource != null) {
      return;
    }
    _guestMessage = null;
    notifyListeners();
  }

  void _leaveGuestClaim() {
    if (_disposed || _guestMessageSource != _GuestMessageSource.claim) return;
    _guestMessage = null;
    notifyListeners();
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
        !canSubmitGuestClaim ||
        isGuestActionBusy ||
        isAuthenticating) {
      return false;
    }
    final owner = Object();
    final operation = _sessionOperation;
    _guestActionOwner = owner;
    _guestMessage = null;
    notifyListeners();
    GuestClaimResult? accepted;
    Object? failure;
    try {
      try {
        accepted = await api.claimGuestAccount(
          token: activeToken,
          email: email.trim(),
          password: password,
        );
      } catch (error) {
        failure = error;
      }
      if (!_guestCurrent(owner, operation)) return false;
      final webConflict = switch (failure) {
        ApiFailure(statusCode: 409, code: 'guest_claim_pending') =>
          'guest.webClaimPending',
        ApiFailure(statusCode: 409, code: 'guest_checkout_pending') =>
          'guest.webCheckoutPending',
        _ => null,
      };
      if (webConflict != null) {
        // The website has reserved this address. Neither guest changed.
        // Only a completed payment can lead to a recovery link.
        _guestMessage = webConflict;
        _guestMessageSource = _GuestMessageSource.claim;
        return false;
      }
      if (accepted != null) {
        _claimedIdentity = _identityOf(_session);
        // The account holds these credentials: the form offers them now,
        // before the profile, which removes the form, is shown.
        onCredentialsAccepted?.call();
        // The service committed the conversion. Do not retain the guest
        // credential through a failed profile read or an intervening restart.
        await _forgetClaimedGuest(operation);
        if (!_guestCurrent(owner, operation)) return false;
      }
      final bool emailUnsent =
          accepted != null &&
          !accepted.verificationEmailSent &&
          !accepted.emailVerified;
      // A lost response may follow an already committed conversion. The
      // initiator's unchanged token is the sole source of personal permissions.
      UserProfile? next;
      Object? unread;
      try {
        next = await _api.me(activeToken);
      } catch (error) {
        unread = error;
      }
      if (!_guestCurrent(owner, operation)) return false;
      if (next != null && next.userId != before.userId) {
        throw const ApiProtocolException();
      }
      // Another read may have shown the account meanwhile: this older answer,
      // or its failure, never undoes it.
      if (next == null || !_isPersonal(next)) {
        final UserProfile? shown = profile;
        if (shown != null && _isPersonal(shown)) next = shown;
      }
      if (next != null &&
          _isPersonal(next) &&
          (accepted != null ||
              next.email.trim().toLowerCase() == email.trim().toLowerCase())) {
        // A personal profile can confirm the account, never the password
        // submitted by this form. Only an explicit acceptance offers it.
        _publishClaimedProfile(next, byEmail: true);
        _announceClaimedAccount(
          emailUnsent: emailUnsent && mayNeedEmailVerification,
        );
        // Claim never rewrites the session or touches keys/device/tunnel.
        await _forgetClaimedGuest(operation);
        return _guestCurrent(owner, operation);
      }
      if (awaitingClaimedProfile) {
        // The account exists, whatever became of this read. Its permissions
        // come with its first personal profile: read again now, then as any
        // guest's at each return.
        if (accepted?.emailVerified == false) mayNeedEmailVerification = true;
        _announceClaimedAccount(emailUnsent: emailUnsent);
        scheduleMicrotask(() {
          if (!_disposed) unawaited(refreshGuestAccount());
        });
        return true;
      }
      if (next == null) throw unread!;
      profile = next;
      _liftGuestLimits();
      if (!next.isGuest || !next.canClaimAccount) {
        _guestMessage = 'guest.loginRequired';
      } else {
        // The API has just answered: its message stays, without a probe.
        _guestFailure(
          failure ?? const ApiProtocolException(),
          fallback: 'guest.claimError',
          source: _GuestMessageSource.claim,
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
        _guestFailure(
          cause,
          fallback: networkMessage ?? 'guest.claimError',
          source: _GuestMessageSource.claim,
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

  /// Sends a registration of this device. The API ties a guest to its first
  /// device for good: once that one is removed, it answers 404 to any other.
  /// At the limit, a guest is not told of the devices it could remove. Only
  /// an account gets past either ([_explainGuestRefusal]).
  Future<T> _registeringDevice<T>(Future<T> Function() send) async {
    final lineage = _sessionOperation.lineage;
    try {
      return await send();
    } on ApiFailure catch (error) {
      final removed = error.statusCode == 404 && error.code == 'not_found';
      if ((removed || error.code == 'device_limit') &&
          profile?.isGuest == true &&
          identical(lineage, _sessionOperation.lineage)) {
        _noteGuestRefusal(
          removed ? 'guest.deviceRemoved' : 'guest.deviceLimit',
          error,
        );
        // The same answer would meet every preparation in the background.
        if (removed) _deviceRemovedIn = lineage;
      }
      rethrow;
    }
  }

  void _noteGuestRefusal(String messageKey, [ApiFailure? failure]) =>
      _guestRefusal = (
        lineage: _sessionOperation.lineage,
        failure: failure,
        messageKey: messageKey,
      );

  /// Says in the notice just set for [error] what a guest can do about it.
  /// False when [error] is not the refusal of its registration.
  bool _explainGuestRefusal(ApiFailure error) {
    final shown = notice;
    final refusal = _guestRefusal;
    if (shown == null || !identical(refusal?.failure, error)) return false;
    final removed = refusal!.messageKey == 'guest.deviceRemoved';
    notice = AppNotice(
      titleKey: removed ? 'notice.controller.title' : shown.titleKey,
      messageKey: refusal.messageKey,
      arguments: removed
          ? const {'code': 'device_revoked'}
          : {...shown.arguments, 'limit': deviceList.limit},
      diagnosticCode: shown.diagnosticCode,
    );
    return true;
  }

  /// Why the API no longer registers this guest's device, as this session
  /// knows it; null otherwise, and for an account.
  String? get guestDeviceRefusal {
    if (profile?.isGuest != true) return null;
    final refusal = _guestRefusal;
    return identical(refusal?.lineage, _sessionOperation.lineage)
        ? refusal?.messageKey
        : null;
  }

  /// The account now created gets past what only a guest is refused: the
  /// registration it asked for may be prepared again. Its list also holds the
  /// devices that a guest is not told of.
  void _liftGuestLimits() {
    if (profile?.isGuest != false) return;
    if (_guestRefusal?.failure != null) _deviceRemovedIn = null;
    _guestRefusal = null;
    if (const {
      'guest.deviceLimit',
      'guest.deviceRemoved',
    }.contains(notice?.messageKey)) {
      notice = null;
    }
    // Once the caller is done with this profile: the form that created the
    // account hands its credentials over before it is shown.
    scheduleMicrotask(() => _refreshDevices(quiet: true));
  }

  void _guestBillingChanged() {
    if (_disposed) return;
    // A purchase or a restore may have relayed its outcome to the welcome
    // page. Further Play callbacks and signed-in restores go through Billing
    // alone. Retire that relay once the state it describes is over. A receipt
    // message shown without an account stays: Billing knows nothing of it.
    final hasAccess = _billing.subscription?.hasAccess == true;
    // The service answered since: a failure to reach it is over.
    final answered = hasAccess || _billing.answersRead != _guestMessageAnswers;
    final relayOver =
        !_billing.isBusy &&
        switch (_guestMessage) {
          final message when _billing.receiptMessageEnded(message) => true,
          'billing.catalogError' ||
          'billing.storeUnavailable' ||
          'billing.unavailable' => _billing.plans.isNotEmpty || hasAccess,
          'billing.restored' ||
          'billing.success' => _billing.subscription?.hasAccess == false,
          // An account creation or an automatic recovery may have failed in
          // the same words: only its own source withdraws that message.
          'billing.cancelled' ||
          'guest.loginRequired' ||
          'guest.restoreError' => _guestMessageSource == null && hasAccess,
          'guest.apiUnreachable' ||
          'guest.captivePortal' ||
          'guest.networkOffline' => _guestMessageSource == null && answered,
          final message when BillingController.endedByAnswer(message) =>
            _guestMessageSource == null && answered,
          final message =>
            BillingController.endedByAccess(message) && hasAccess,
        };
    if (relayOver) _guestMessage = null;
    if (_syncGuestHomeAdmission() || relayOver) {
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
    }
    final value = profile;
    if (value == null ||
        (!value.isGuest &&
            !value.profileRedacted &&
            value.canUseVpn &&
            _billing.subscription?.managedByLocalStore != true &&
            // One bought elsewhere that ended closes the right just as well.
            _billing.subscription?.hasAccess != false)) {
      _guestObservedAccess = null;
      _guestProfileReadFor = null;
      return;
    }
    final subscription = _billing.subscription;
    final access = subscription?.hasAccess;
    if (access == null) return;
    // On a return to the app, the profile is read before the receipt that
    // renews the right: the access is then the same before and after.
    final missed =
        access &&
        !value.canUseVpn &&
        !_billing.isBusy &&
        !identical(subscription, _guestProfileReadFor);
    if (access == _guestObservedAccess && !missed) return;
    _guestObservedAccess = access;
    _guestProfileReadFor = subscription;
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
    if (api == null ||
        store == null ||
        _disposed ||
        sessionTermination != null) {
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
        _forgetGuestRecoveryFailure();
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
      if (previous == null &&
          candidateSession == null &&
          _opensNoGuest(error)) {
        // Nobody to bring back, and the service works: nothing is announced.
        // The credential stays for the next purchase, and so does automatic
        // recovery: a filter may have answered instead of the API.
        _forgetGuestRecoveryFailure();
        return _GuestRecovery.refused;
      }
      // Published first: an abandoned admission's purge keeps this message.
      _guestFailure(
        error,
        fallback: networkMessage ?? 'guest.serviceUnavailable',
        source: _GuestMessageSource.recovery,
      );
      if (!sessionWriteSubmitted && _isTransientFailure(error)) {
        _guestRecoveryDeferral = _GuestRecoveryDeferral(previous);
        return _GuestRecovery.deferred;
      }
      await reconcileSubmittedWrite();
      return _GuestRecovery.refused;
    }
  }

  /// Attempts again the recovery a temporary failure deferred for the current
  /// session, and says what this attempt met. Only the user's own retry
  /// ([asked]) ends a session whose recovery is refused, and never the tunnel
  /// still running behind it: the page keeps Disconnect and that retry.
  Future<void> _retryGuestRecovery({required bool asked}) async {
    final SessionOperation operation = _sessionOperation;
    final AuthSession? previous = _session;
    final _GuestRecovery recovery = await _resumeGuestSession(
      operation,
      previous: previous,
    );
    // Admitted, or replaced by a sign-in or an end: it speaks for itself.
    if (_disposed ||
        previous == null ||
        isAuthenticating ||
        !identical(_session, previous) ||
        !operation.isCurrent) {
      return;
    }
    if (recovery != _GuestRecovery.refused) {
      _noticeGuestUnavailable();
      return;
    }
    if (asked && _noTunnelRunning) return _terminateSession(expired: true);
    _guestRecoveryDeferral = _GuestRecoveryDeferral(previous);
    _showSessionExpiredNotice();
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
      if (awaitingClaimedProfile) {
        await refreshGuestAccount();
        if (!current()) return false;
        if (awaitingClaimedProfile && _guestExpiresWithin(Duration.zero)) {
          _noticeGuestUnavailable();
          return false;
        }
        return isSignedIn;
      }
      final attempt = _startGuestRenewal(owner: owner);
      final result = await attempt.task;
      if (!current()) return false;
      if (result != _GuestRecovery.admitted) {
        final cached = allowCache && await _guestConnectsFromCache(attempt);
        if (!current()) return false;
        if (!cached) {
          _noticeGuestUnavailable();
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
  Future<_GuestRecovery> _renewGuestSession({Object? owner}) =>
      _startGuestRenewal(owner: owner).task;

  _GuestRenewal _startGuestRenewal({Object? owner}) {
    final existing = _guestRenewal;
    if (existing != null) return existing;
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
    return attempt;
  }

  /// [_renewGuestSession], with whether the server explicitly refused the
  /// stored guest credential during that renewal.
  Future<(_GuestRecovery, bool)> _renewGuestSessionReportingRefusal({
    Object? owner,
  }) async {
    final attempt = _startGuestRenewal(owner: owner);
    return (await attempt.task, attempt.credentialRefused);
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
        awaitingClaimedProfile ||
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
      _forgetGuestRecoveryFailure();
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
      final Future<String?>? network = _guestNetworkMessage(
        error,
        renewal: attempt,
      );
      final String? networkMessage = network == null ? null : await network;
      if (_disposed ||
          !_sessionOperation.isCurrent ||
          !identical(oldOperation.lineage, _sessionOperation.lineage)) {
        return _GuestRecovery.refused;
      }
      // The deletion in progress draws this conclusion itself.
      if (attempt.credentialRefused &&
          !deletingOwnGuest &&
          oldOperation.isCurrent) {
        if (_endGuestProbablyDeleted(before!.userId)) {
          return _GuestRecovery.refused;
        }
        // A guest cannot sign out from Home. Once both ways back have
        // failed, offer admission again without stopping a live tunnel.
        if (error is ApiException &&
            _guestCredentialRefused(error) &&
            profile?.isGuest == true &&
            _guestExpiresWithin(Duration.zero) &&
            _noTunnelRunning &&
            !isDisconnecting &&
            !isAuthenticating) {
          await _terminateSession(expired: true);
          return _GuestRecovery.refused;
        }
      }
      _guestFailure(
        error,
        fallback: networkMessage ?? 'guest.serviceUnavailable',
        source: _GuestMessageSource.recovery,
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
    Future<String> Function()? confirmChallenge,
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
      final candidate = await _emailLogin(
        email: email,
        password: password,
        confirm: confirmChallenge,
        owner: owner,
        operation: operation,
      );
      operation.check();
      if (candidate == null || !_ownsAuthentication(owner)) return false;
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
