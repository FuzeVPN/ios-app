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

  /// A 401 on this access, including one that joined a preventive renewal.
  bool accessRefused = false;

  /// Only a network probe made for this renewal may permit a cached start.
  NetworkReachability? reachability;
}

/// Automatic guest recovery waiting for a retry or the end of a live VPN,
/// for [session] only (null: it was attempted without any session).
class _GuestRecoveryDeferral {
  const _GuestRecoveryDeferral(this.session, {this.loginRequired = false});
  final AuthSession? session;
  // A converted guest can only finish opting out locally. No new request.
  final bool loginRequired;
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
  _GuestPurchaseAction(this.operation, {this.preparation});
  SessionOperation operation;
  // Only a purchase is abandoned when the offers page closes. An explicit
  // restore and an admission already sent keep their own outcome.
  final int? preparation;
}

/// This form alone knows if the submitted credentials were accepted.
class _GuestClaimAction {}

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

  GuestApiRepository? get _guestApi => _capability<GuestApiRepository>(_api);
  GuestCredentialStore? get _guestStore =>
      _capability<GuestCredentialStore>(_sessionStore);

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

  // The API may be unreachable even on a present, unvalidated network.
  // A store failure never implies an API outage; absent a probe, only the
  // store's own network verdict is authoritative.
  Future<String?>? _guestNetworkMessage(
    Object error, {
    _GuestRenewal? renewal,
  }) {
    final store = error is PlayBillingException ? error : null;
    final unanswered = store?.code == 'network' ? 'guest.networkOffline' : null;
    final probe = store != null
        ? _networkReachability()
        : error is ApiFailure
        ? _reachabilityProbe(error)
        : null;
    if (probe == null) {
      return unanswered == null ? null : Future<String?>.value(unanswered);
    }
    return probe.then((reachability) {
      if (store == null) renewal?.reachability = reachability;
      return switch (reachability) {
        NetworkReachability.offline => 'guest.networkOffline',
        NetworkReachability.captive => 'guest.captivePortal',
        NetworkReachability.online || NetworkReachability.unvalidated =>
          store == null ? 'guest.apiUnreachable' : null,
        _ => unanswered,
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
  Future<bool> _guestConnectsFromCache(_GuestRenewal renewal) async {
    final AuthSession? session = _session;
    final NetworkReachability? reachability = renewal.reachability;
    final ProtocolPreference preference = effectiveProtocolPreference;
    if (renewal.accessRefused ||
        renewal.credentialRefused ||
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
      messageKey: _identityOf(_session)?.guestLoginRequired == true
          ? 'guest.loginRequired'
          : _guestNetworkMessageKey ?? 'guest.serviceUnavailable',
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

  /// A personal profile satisfies this request even while its purchase is
  /// pending. Leave the receipt status and unrelated notices in place.
  void _retireGuestLoginRequest() {
    // The personal session's StoreKit reconciliation verifies its receipts.
    _unclaimedPurchase = null;
    _freshRecoveryKey = null;
    if (_guestMessage == 'guest.loginRequired' ||
        _guestMessage == 'guest.purchaseUnclaimed' ||
        _guestMessage == 'guest.credentialRejected' ||
        _guestMessage == BillingController.appleAccountMismatchMessageKey) {
      _guestMessage = null;
    }
    if (_guestRecoveryNotice?.messageKey == 'guest.loginRequired') {
      if (_isShown(_guestRecoveryNotice)) notice = null;
      _guestRecoveryNotice = null;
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

  bool _appleCancelled(PlayBillingException error) =>
      error.code == 'cancelled' &&
      BillingStore.current == BillingStore.appStore;

  /// [source]: what alone may withdraw this message later, if anything.
  void _guestFailure(
    Object error, {
    required String fallback,
    _GuestMessageSource? source,
  }) {
    _guestMessage = switch (error) {
      ApiException(statusCode: 409, code: 'account_login_required') =>
        'guest.loginRequired',
      ApiFailure(code: 'email_exists') => 'guest.emailExists',
      ApiFailure(statusCode: 400, code: 'invalid_guest_claim')
          when source == _GuestMessageSource.claim =>
        'notice.invalidCredentials.message',
      PlayBillingException() when _appleCancelled(error) => 'billing.cancelled',
      NativeVpnException() => 'guest.secureStorageError',
      ApiFailure(
        statusCode: 409,
        code: 'app_store_test_purchase_not_allowed',
      ) =>
        'billing.testPurchaseRejected',
      ApiFailure(statusCode: 409, code: 'app_store_account_mismatch') =>
        _billing.hasUnlinkedGuestReceipt
            ? BillingController.playExistingReceiptMessageKey
            : BillingController.appleAccountMismatchMessageKey,
      ApiFailure(statusCode: 503) => 'guest.serviceUnavailable',
      _ => fallback,
    };
    _guestMessageSource = source;
    if (error is ApiFailure &&
        error.statusCode != null &&
        _isTransientFailure(error)) {
      _guestRetryDelay?.timer.cancel();
      final seconds =
          error.statusCode == 429 &&
              BillingStore.current == BillingStore.appStore &&
              _guestActionOwner is _GuestPurchaseAction
          ? 60
          : (error.retryAfterSeconds ?? 5).clamp(
              1,
              ApiRetryAfter.maximumSeconds,
            );
      _guestRetryDelay = _GuestRetryDelay(
        DateTime.now().add(Duration(seconds: seconds)),
        Timer(Duration(seconds: seconds), () {
          _guestRetryDelay = null;
          if (!_disposed) notifyListeners();
        }),
      );
    }
  }

  void _startGuestAction(Object owner, String? message) {
    _guestActionOwner = owner;
    _guestMessage = message;
    notifyListeners();
  }

  void _endGuestAction(Object owner) {
    if (!identical(_guestActionOwner, owner)) return;
    _guestActionOwner = null;
    if (!_disposed) notifyListeners();
  }

  bool _guestOperationCurrent(SessionOperation operation) =>
      !_disposed &&
      operation.isCurrent &&
      identical(operation, _sessionOperation);

  bool _guestCurrent(Object owner, SessionOperation operation) =>
      _guestOperationCurrent(operation) && identical(owner, _guestActionOwner);

  bool _guestAdmissionWanted(_GuestPurchaseAction owner) =>
      _guestCurrent(owner, owner.operation) &&
      (owner.preparation == null ||
          owner.preparation == _billing.purchasePreparation);

  void _checkGuestAction(Object owner, SessionOperation operation) {
    if (!_guestCurrent(owner, operation)) {
      throw const SessionOperationCancelled();
    }
  }

  void _checkGuestAdmission(_GuestPurchaseAction owner) {
    if (!_guestAdmissionWanted(owner)) throw const SessionOperationCancelled();
  }

  /// The server answered that a guest credential opens no account (deleted or
  /// revoked guest). An account created since then asks for its sign-in.
  static bool _guestCredentialRefused(ApiFailure error) =>
      error.code != 'account_login_required' &&
      const {401, 403, 404, 410}.contains(error.statusCode);

  // Only from POST /auth/guest. A refused access token elsewhere can be
  // renewable and says nothing about the underlying guest credential.
  static bool _guestSecretRejected(Object error) =>
      BillingStore.current == BillingStore.appStore &&
      error is ApiFailure &&
      error.statusCode == 401 &&
      error.code != 'account_login_required';

  /// Opens another guest for a purchase, once, after the server refused the
  /// [retained] credential for good. A network filter may answer the same
  /// statuses: the new credential waits in the pending slot, where the next
  /// attempt finds it after a lost answer, and replaces the retained one only
  /// once the server accepted it. Null when the purchase was abandoned.
  Future<GuestSessionResult?> _openReplacementGuest({
    required String retained,
    required GuestCredentialStore store,
    required Future<GuestSessionResult> Function(String credential) open,
    required _GuestPurchaseAction owner,
  }) async {
    bool current() => _guestCurrent(owner, owner.operation);
    var credential = await store.readPendingGuestCredential();
    if (!_guestAdmissionWanted(owner)) return null;
    if (credential == null || credential == retained) {
      credential = _newGuestCredential();
      await store.writePendingGuestCredential(credential);
      if (!_guestAdmissionWanted(owner)) return null;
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

  bool get _guestActionBlocked =>
      _disposed || isGuestActionBusy || isAuthenticating;

  Future<bool> _beginGuestPurchase(PlaySubscriptionPlan plan) =>
      _guestCheckout(plan);

  Future<bool> _restoreGuestPurchases() => _guestCheckout(null);

  /// Login remains available until this explicit, consented choice. In
  /// particular a restore request alone cannot reserve the purchase.
  Future<bool> continueAsGuest({
    required bool termsAccepted,
    required bool privacyAccepted,
  }) async {
    if (!needsGuestChoice || !termsAccepted || !privacyAccepted) return false;
    return _guestCheckout(null, guestChosen: true);
  }

  Future<bool> restoreWithFreshGuestCredential() async {
    if (!canRestoreWithFreshGuestCredential) return false;
    return _guestCheckout(null, freshRestore: true);
  }

  // Only an explicit restore may open the store prompt. Only a purchase
  // is abandoned on leaving the offers page.
  Future<bool> _guestCheckout(
    PlaySubscriptionPlan? plan, {
    bool guestChosen = false,
    bool freshRestore = false,
  }) async {
    if (_guestActionBlocked ||
        isInitializing ||
        sessionTermination != null ||
        _billing.isBusy ||
        (plan != null &&
            (needsGuestChoice || canRestoreWithFreshGuestCredential)) ||
        (freshRestore && isSignedIn && !_canSwitchForRestore)) {
      return false;
    }
    _ensureAnonymousGuestScope();
    final operation = _sessionOperation;
    final restoring = plan == null;
    final replace = guestChosen && _guestMessage == 'guest.credentialRejected';
    final unclaimed = guestChosen ? _unclaimedPurchase : null;
    final owner = _GuestPurchaseAction(
      operation,
      preparation: restoring ? null : _billing.purchasePreparation,
    );
    _startGuestAction(owner, restoring ? 'billing.verifying' : null);
    try {
      if (restoring && isSignedIn && !freshRestore) {
        return await _restoreSignedInPurchases(owner, userInitiated: true);
      }
      // Recover existing purchases before creating any new guest. The
      // receipt can recover its original owner, never transfer ownership.
      if (!guestChosen) {
        final purchases = await _billing.queryRecoveryPurchases(
          userInitiated: restoring,
        );
        _checkGuestAdmission(owner);
        if (plan == null || purchases.isNotEmpty) {
          return isSignedIn && !freshRestore
              ? await _restoreSignedInPurchases(owner)
              : await _recoverGuestPurchase(
                  purchases,
                  owner,
                  fresh: freshRestore,
                );
        }
      }
      if (!isSignedIn) {
        final store = _guestStore;
        final api = _guestApi;
        if (store == null || api == null) {
          _guestMessage = 'guest.serviceUnavailable';
          return false;
        }
        final retained = await store.readGuestCredential();
        _checkGuestAdmission(owner);
        final pending = unclaimed == null
            ? null
            : await store.readPendingGuestCredential();
        _checkGuestAdmission(owner);
        final credential = retained ?? pending ?? _newGuestCredential();
        if (retained == null) {
          await store.writeGuestCredential(credential);
          _checkGuestAdmission(owner);
        }
        // Persist the recovery intent before HTTP, but do not arm it for a
        // purchase abandoned during that write.
        final resumed = await store.readGuestAutoResume();
        _checkGuestAdmission(owner);
        if (!resumed) {
          await store.writeGuestAutoResume(true);
          if (!_guestAdmissionWanted(owner)) {
            if (_guestCurrent(owner, operation)) {
              await store.writeGuestAutoResume(false);
            }
            return false;
          }
        }
        Future<GuestSessionResult> open(String credential) =>
            api.createGuestSession(
              guestCredential: credential,
              termsAccepted: true,
              privacyAccepted: true,
            );
        GuestSessionResult? result;
        try {
          result = replace && retained != null
              ? await _openReplacementGuest(
                  retained: retained,
                  store: store,
                  open: open,
                  owner: owner,
                )
              : await open(credential);
        } on ApiFailure catch (error) {
          if (!_guestCredentialRefused(error)) rethrow;
          if (_guestSecretRejected(error)) {
            if (!_guestCurrent(owner, operation)) return false;
            _guestMessage = 'guest.credentialRejected';
          } else if (retained != null && _guestAdmissionWanted(owner)) {
            result = await _openReplacementGuest(
              retained: retained,
              store: store,
              open: open,
              owner: owner,
            );
          } else if (retained == null) {
            rethrow;
          }
          if (result == null && !resumed && _guestCurrent(owner, operation)) {
            await store.writeGuestAutoResume(false);
          }
        }
        if (result == null || !_guestCurrent(owner, operation)) return false;
        if (!await _adoptGuestSession(result, operation)) return false;
      }
      _checkGuestAdmission(owner);
      if (guestChosen) {
        _unclaimedPurchase = null;
        if (unclaimed == null) {
          _guestMessage = null;
          return true;
        }
        return await _verifyGuestReceipt(unclaimed, owner);
      }
      if (plan == null) return false;
      // Adopting an account invalidates the anonymous catalogue. Requery and
      // require exactly the price/offer the user selected before launching.
      await _billing.loadPlans();
      _checkGuestAdmission(owner);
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
      if (!_guestCurrent(owner, owner.operation)) return false;
      if (restoring && error is PlayBillingException) {
        // A missing network explains even a cancelled prompt. Dismissing a
        // restore prompt on its own does not cancel a purchase.
        if (networkMessage != null || _appleCancelled(error)) {
          _guestMessage = networkMessage;
          return false;
        }
        if (error.code == 'network') {
          _guestFailure(error, fallback: 'billing.restoreError');
          return false;
        }
      }
      _guestFailure(
        error,
        fallback:
            networkMessage ??
            (restoring ? 'guest.restoreError' : 'billing.purchaseError'),
      );
      return false;
    } finally {
      _endGuestAction(owner);
    }
  }

  /// An activated guest also needs the guest reservation to renew its
  /// access. A personal session rotates its token inside the billing API.
  Future<void> restoreAccountPurchases() async {
    if (profile?.isGuest == true) {
      await restoreGuestPurchases();
    } else {
      await billing.restorePurchases(userInitiated: true);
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
    var refused = false;
    Future<void> restore() => _billing.restorePurchases(
      userInitiated: userInitiated,
      onAccessRefused: () => refused = true,
    );

    await restore();
    _checkGuestAction(owner, owner.operation);
    if (refused && profile?.isGuest == true && !awaitingClaimedProfile) {
      _checkGuestAdmission(owner);
      final previous = token;
      // Renewal verifies the guest's ID and retires the old operation.
      // Follow only this action through that renewal, never a new login.
      final renewal = await _renewGuestSession(
        owner: owner,
        accessRefused: true,
      );
      if (!identical(owner.operation.lineage, _sessionOperation.lineage)) {
        return false;
      }
      owner.operation = _sessionOperation;
      _checkGuestAdmission(owner);
      if (renewal == _GuestRecovery.admitted && token != previous) {
        refused = false;
        await restore();
        _checkGuestAction(owner, owner.operation);
      }
      if (refused) {
        if (_guestMessageSource != _GuestMessageSource.recovery) {
          _guestMessage = _billing.messageKey ?? 'guest.serviceUnavailable';
        }
        return false;
      }
    }
    if (_billing.storeAccountMismatch) {
      _guestMessage = _billing.hasUnsettledPurchase
          ? 'billing.pending'
          : BillingController.appleAccountMismatchMessageKey;
      return false;
    }
    if (_isTechnicalGuest) {
      _checkGuestAdmission(owner);
      final purchases = await _billing.queryRecoveryPurchases();
      if (!_guestAdmissionWanted(owner) || !_isTechnicalGuest) return false;
      return _recoverGuestPurchase(purchases, owner);
    }
    await refreshGuestAccount();
    _checkGuestAction(owner, owner.operation);
    _guestMessage = _billing.messageKey;
    return profile?.canUseVpn == true &&
        _billing.subscription?.hasAccess == true;
  }

  bool get _canSwitchForRestore =>
      _guestMayEnd &&
      !isIdentityBusy &&
      !_billing.hasUnsettledPurchase &&
      (canShowHome || profile?.isGuest == false || _isTechnicalGuest);

  /// Never trade a usable session for a failed lookup. Only the explicit
  /// switch to an identified guest can sign out a real account.
  Future<SessionOperation?> _leaveSessionForRestore(
    _GuestPurchaseAction owner,
  ) async {
    if (_isTechnicalGuest) {
      await _terminateSession(abandoned: true);
      if (_terminationVoluntary) return null;
    } else {
      final authentication = _beginAuthentication();
      try {
        await _signOut(authenticationOwner: authentication);
        if (!_ownsAuthentication(authentication)) return null;
      } finally {
        _finishAuthentication(authentication, notify: true);
      }
    }
    if (_guestActionBlocked || _session != null) return null;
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

  Future<bool> _verifyGuestReceipt(
    PlayPurchase purchase,
    _GuestPurchaseAction owner,
  ) async {
    await _billing.submitUnclaimedPurchase(purchase);
    _checkGuestAction(owner, owner.operation);
    _guestMessage = _billing.messageKey;
    return _billing.subscription?.hasAccess == true;
  }

  Future<bool> _recoverGuestPurchase(
    List<PlayPurchase> purchases,
    _GuestPurchaseAction owner, {
    bool fresh = false,
  }) async {
    var operation = owner.operation;
    if (purchases.isEmpty) {
      _freshRecoveryKey = null;
      _unclaimedPurchase = null;
      _billing.rememberUnclaimedPurchase(null);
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
    if (purchases.length != 1) {
      _guestMessage = 'guest.restoreError';
      return false;
    }
    final purchase = purchases.single;
    // StoreKit offer codes can lack an account token. Only the API can
    // distinguish an existing guest from a transaction awaiting consent.
    final apple = BillingStore.current == BillingStore.appStore;
    if (!apple && purchase.obfuscatedAccountId == null) {
      _billing.rememberUnlinkedGuestReceipt(purchase);
      _guestMessage = BillingController.playExistingReceiptMessageKey;
      return false;
    }
    final switchingAccount = fresh && !_isTechnicalGuest;
    bool mayLeave() =>
        switchingAccount ? _canSwitchForRestore : _isTechnicalGuest;
    void checkReceiptOwner() {
      _checkGuestAdmission(owner);
      if (isSignedIn && !mayLeave()) {
        throw const SessionOperationCancelled();
      }
    }

    // A lost response or a temporary refusal retries the same pair. A fresh
    // recovery never submits the credential of the current account first.
    final key = purchase.verificationKey;
    final saved = await store.readPendingGuestCredential();
    checkReceiptOwner();
    String pending;
    if (saved != null && (!fresh || _freshRecoveryKey == key)) {
      pending = saved;
    } else {
      final retained = fresh ? null : await store.readGuestCredential();
      checkReceiptOwner();
      pending = retained ?? _newGuestCredential();
      await store.writePendingGuestCredential(pending);
      checkReceiptOwner();
      if (fresh) _freshRecoveryKey = key;
    }

    GuestRestoreResult result;
    var retriedConflict = false;
    while (true) {
      try {
        result = await api.restoreGuestSession(
          purchaseToken: purchase.purchaseToken,
          guestCredential: pending,
        );
        break;
      } on ApiFailure catch (error) {
        if (error.statusCode != 409) rethrow;
        checkReceiptOwner();
        if (error.code == 'guest_credential_conflict' && !retriedConflict) {
          retriedConflict = true;
          pending = _newGuestCredential();
          await store.writePendingGuestCredential(pending);
          checkReceiptOwner();
          continue;
        }
        _freshRecoveryKey = null;
        if (apple && error.code == 'app_store_purchase_unclaimed') {
          if (isSignedIn) return _verifyGuestReceipt(purchase, owner);
          _unclaimedPurchase = purchase;
          _billing.rememberUnclaimedPurchase(purchase);
          _guestMessage = 'guest.purchaseUnclaimed';
          return false;
        }
        if (error.code == 'app_store_account_mismatch' && fresh) {
          _billing.rememberUnlinkedGuestReceipt(purchase);
        }
        rethrow;
      }
    }
    _checkGuestAction(owner, operation);
    // Resolve the identity with the candidate's access token before ending
    // a usable account or replacing its retained credential.
    final verified = await _verifiedGuest(result);
    _checkGuestAction(owner, operation);
    _unclaimedPurchase = null;
    _billing.rememberUnclaimedPurchase(null);
    _freshRecoveryKey = null;
    if (isSignedIn) {
      // Its own payment or a tunnel may have arrived while the server
      // answered: it is kept, and so is the credential still pending.
      if (!mayLeave()) {
        _guestMessage = _billing.messageKey;
        return false;
      }
      final next = await _leaveSessionForRestore(owner);
      if (next == null) return false;
      operation = next;
    }
    // Native storage promotes active and removes pending atomically.
    await store.writeGuestCredential(pending);
    _checkGuestAction(owner, operation);
    await store.writeGuestAutoResume(true);
    _checkGuestAction(owner, operation);
    if (!await _adoptGuestSession(result, operation, verified: verified)) {
      return false;
    }
    _checkGuestAction(owner, operation);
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
      _checkGuestAction(owner, operation);
    }
    return result.purchaseStatus == 'verified' &&
        result.subscription.hasAccess &&
        profile?.canUseVpn == true;
  }

  Future<UserProfile> _verifiedGuest(GuestSessionResult result) async {
    if (!result.isGuest) throw const ApiProtocolException();
    final verified = await _api.me(result.session.accessToken);
    if (verified.userId != result.userId || !verified.isGuest) {
      throw const ApiProtocolException();
    }
    return verified;
  }

  Future<bool> _adoptGuestSession(
    GuestSessionResult result,
    SessionOperation operation, {
    UserProfile? verified,
    bool Function()? authorizationCurrent,
    void Function()? onSessionWriteSubmitted,
    GuestSessionRenewalStore? replacement,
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
    if (verified == null) await _verifiedGuest(result);
    check();
    // A replacement keeps the current diagnostic consent and reminder.
    if (replacement == null) _withdrawAutomaticDiagnostics();
    await _sessionWrite(operation, () {
      check();
      onSessionWriteSubmitted?.call();
      return replacement == null
          ? _sessionStore.writeSession(result.session, userId: result.userId)
          : replacement.replaceGuestSession(
              result.session,
              userId: result.userId,
            );
    });
    check();
    // Automatic recovery is blocked, so only an explicit guest action admits
    // a guest now: that choice supersedes the earlier registered intent.
    if (replacement == null) _guestRecoveryBlocked = false;
    _publishGuestSession(result.session);
    final restored = await _restoreAccount(
      verificationNeeded: replacement == null ? false : null,
      notify: false,
      expectedUserId: result.userId,
      authorizationCurrent: authorizationCurrent,
    );
    // On replacement the caller owns the final notification and checks
    // whether an unsuccessful restoration left a candidate pending.
    if (replacement != null) return restored;
    check();
    notifyListeners();
    return restored;
  }

  void _publishGuestSession(AuthSession session) {
    _issuedSession = session;
    _session = session;
    _forgetGuestRecoveryFailure();
  }

  bool get _paidProfilePending =>
      profile?.canUseVpn == false && _billing.subscription?.hasAccess == true;

  bool _sameGuestSession(_SessionIdentity session) =>
      !_disposed && identical(session, sessionIdentity);

  /// A confirmed subscription and the profile's VPN permission can arrive
  /// separately. One gesture owns both the profile read and, if still needed,
  /// the subscription check. Join an existing read without queuing a repeat.
  Future<void> _refreshPaidAccess() async {
    final session = _identityOf(_session);
    if (_disposed ||
        session == null ||
        isGuestActionBusy ||
        !isSignedIn ||
        !_paidProfilePending ||
        (!_billing.canRefreshSubscription && !_billing.isLoadingCatalog)) {
      return;
    }
    session.paidAccessRefreshing = true;
    session.profileReadFailed = false;
    bool current() => _sameGuestSession(session);
    try {
      if (BillingController.endedByAnswer(_billing.messageKey)) {
        _billing.messageKey = null;
      }
      if (BillingController.endedByAnswer(_guestMessage)) {
        _dismissGuestOutcome();
      }
      notifyListeners();
      if (!current()) return;
      await (session.profileRefresh ?? _refreshGuestAccount());
      if (current() && _paidProfilePending && _billing.canRefreshSubscription) {
        await _billing.refreshSubscription();
      }
    } finally {
      session.paidAccessRefreshing = false;
      if (current()) notifyListeners();
    }
  }

  Future<bool> _refreshGuestAccount() {
    final session = _identityOf(_session);
    if (_disposed || session == null || profile == null) {
      return Future.value(false);
    }
    final existing = session.profileRefresh;
    if (existing != null) {
      session.profileRefreshQueued = true;
      return existing;
    }
    final done = Completer<bool>();
    session.profileRefresh = done.future;
    unawaited(() async {
      var refreshed = false;
      try {
        do {
          session.profileRefreshQueued = false;
          refreshed = await _performGuestProfileRefresh();
        } while (session.profileRefreshQueued &&
            _sameGuestSession(session) &&
            profile != null &&
            identical(session.profileRefresh, done.future));
        done.complete(refreshed);
      } catch (_) {
        done.complete(false);
      } finally {
        if (identical(session.profileRefresh, done.future)) {
          session.profileRefresh = null;
          session.profileRefreshQueued = false;
          final failed = !refreshed;
          if (_sameGuestSession(session) &&
              session.profileReadFailed != failed) {
            session.profileReadFailed = failed;
            if (_paidProfilePending) {
              notifyListeners();
            }
          }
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
    bool sameSession() =>
        operation.isCurrent && identical(_identityOf(_session), session);
    bool current() => sameSession() && identical(profile, before);
    try {
      // The server already converted this guest. Its obsolete credential
      // cannot renew the access. Use the same expiry path as restoration.
      if (awaitingClaimedProfile && _guestExpiresWithin(Duration.zero)) {
        final renewed = await _renewExpiredAccess(_session!, operation);
        if (!renewed || !current()) return false;
      }
      final read = _beginGuestProfileRead();
      final response = await _authorized(_api.me);
      if (!sameSession() || response.userId != before.userId) return false;
      final shown = profile;
      final UserProfile next;
      // The form may have shown the converted account during this read.
      // Both paths reconcile concurrent evidence of email verification.
      if (identical(shown, before)) {
        next = response;
      } else {
        if (shown == null || !_isPersonal(shown)) return false;
        // An untrusted response yields the existing personal profile.
        next = _resolveClaimProfile(read, response)!;
        if (identical(next, shown)) return false;
      }
      if (shown?.isGuest == true && _isPersonal(next)) {
        // The first proof of a conversion whose own answers were lost.
        final bool announced = awaitingClaimedProfile;
        _publishClaimedProfile(next, byEmail: announced);
        if (!announced && _guestActionOwner is! _GuestClaimAction) {
          _announceClaimedAccount();
        }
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
              (_isShown(_verificationFailure?.target) ||
                  notice?.messageKey == 'verification.requestReceived' ||
                  const {
                    'email_verification_required',
                    'verification_email_sent',
                    'account_created_email_unavailable',
                  }.contains(notice?.arguments['code']))) {
        notice = null;
      }
      if (shown != null && !_isPersonal(shown)) _liftGuestLimits();
      // Play also refreshes personal profiles when access changes.
      final previousReminder = mayNeedEmailVerification;
      if (next.profileRedacted || next.hasVerifiedEmail) {
        mayNeedEmailVerification = false;
      } else if (_unconfirmedAddress(next)) {
        mayNeedEmailVerification = true;
      }
      final reminder = mayNeedEmailVerification;
      _prepareProfilesInBackground();
      notifyListeners();
      if ((previousReminder != reminder || session.reminderWritePending) &&
          _isPersonal(next)) {
        await session.saveReminder(
          _sessionWrite(operation, () async {
            if (!identical(profile, next) ||
                mayNeedEmailVerification != reminder) {
              return;
            }
            await _preferences.writeVerificationNeeded(
              userId: next.userId,
              value: reminder,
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

  Object _beginGuestProfileRead() =>
      _identityOf(_session)!.latestGuestProfileRead = Object();

  /// The caller checks the session and user after the read. Request order
  /// alone cannot tell which concurrent read saw the confirmation first.
  /// Prefer proof for that same address only. A later independent refresh
  /// remains free to report a new address or a change of status.
  UserProfile? _resolveClaimProfile(Object read, UserProfile? next) {
    final shown = profile;
    if (shown == null || !_isPersonal(shown)) return next;
    if (next == null || !_isPersonal(next)) return shown;
    return identical(_identityOf(_session)?.latestGuestProfileRead, read)
        ? next.withConcurrentVerificationFrom(shown)
        : shown.withConcurrentVerificationFrom(next);
  }

  /// A conversion on another phone does not grant this session management
  /// of every device on the account.
  bool get deviceSignInRequired {
    final value = profile;
    return value != null && !value.isGuest && !_isPersonal(value);
  }

  /// A cached guest profile can outlive an accepted conversion.
  bool get canSubmitGuestClaim {
    if (profile?.isGuest != true ||
        profile?.canClaimAccount != true ||
        awaitingClaimedProfile) {
      return false;
    }
    final identity = sessionIdentity;
    return identity is! _SessionIdentity || !identity.guestLoginRequired;
  }

  /// Ends the conversion of a guest on its first personal profile, whichever
  /// read brings it. The session, the device and the tunnel are unchanged.
  /// [byEmail]: the address given here stays to be confirmed unless the
  /// profile says otherwise.
  void _publishClaimedProfile(UserProfile next, {required bool byEmail}) {
    _claimedIdentity = null;
    final before = profile;
    profile = next;
    if (before == null || !_isPersonal(before)) _liftGuestLimits();
    mayNeedEmailVerification = byEmail
        ? next.emailVerified != true
        : next.emailVerified == false;
    // The failure this account just contradicted.
    if (_guestMessageSource == _GuestMessageSource.claim) {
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
    if (_disposed ||
        _guestMessage == null ||
        _guestMessageSource != null ||
        needsGuestChoice ||
        canRestoreWithFreshGuestCredential) {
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

  bool _claimAccessRefused(Object? error) =>
      error is ApiException &&
      error.statusCode == 401 &&
      error.code == 'unauthorized';

  Future<bool> _claimGuestAccount({
    required String email,
    required String password,
    VoidCallback? onCredentialsAccepted,
  }) async {
    final before = profile;
    var activeToken = token;
    final api = _guestApi;
    if (_guestActionBlocked ||
        api == null ||
        before == null ||
        activeToken == null ||
        !canSubmitGuestClaim) {
      return false;
    }
    if (!validGuestClaimEmail(email)) {
      _guestMessage = 'validation.email';
      _guestMessageSource = _GuestMessageSource.claim;
      notifyListeners();
      return false;
    }
    final owner = _GuestClaimAction();
    var operation = _sessionOperation;
    _startGuestAction(owner, null);
    GuestClaimResult? accepted;
    Object? failure;
    try {
      // The form can remain on screen across the guest's expiry. Keep this
      // submission locked while switching to the same guest's new operation.
      final expired = _guestExpiresWithin(Duration.zero);
      if (expired) {
        final renewal = await _renewGuestSession(owner: owner);
        if (!identical(operation.lineage, _sessionOperation.lineage)) {
          return false;
        }
        operation = _sessionOperation;
        if (!_guestCurrent(owner, operation) || !canSubmitGuestClaim) {
          return false;
        }
        activeToken = token;
        if (renewal != _GuestRecovery.admitted || activeToken == null) {
          _guestMessage ??= 'guest.serviceUnavailable';
          return false;
        }
      }
      try {
        final access = activeToken;
        accepted = await _withDeletionProof(
          () => api.claimGuestAccount(
            token: access,
            email: email.trim(),
            password: password,
          ),
        );
      } catch (error) {
        failure = error;
      }
      _checkGuestAction(owner, operation);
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
        _checkGuestAction(owner, operation);
      }
      final bool emailUnsent =
          accepted != null &&
          !accepted.verificationEmailSent &&
          !accepted.emailVerified;
      // A lost response may follow an already committed conversion. The
      // initiator's unchanged token is the sole source of personal permissions.
      UserProfile? next;
      Object? unread;
      final read = _beginGuestProfileRead();
      try {
        next = await _authorized(_api.me);
      } catch (error) {
        unread = error;
      }
      _checkGuestAction(owner, operation);
      if (next != null && next.userId != before.userId) {
        throw const ApiProtocolException();
      }
      // Another read may have shown the account meanwhile: this older answer,
      // or its failure, never undoes it.
      next = _resolveClaimProfile(read, next);
      if (next != null && _isPersonal(next)) {
        // A previous submission may have succeeded before both answers were
        // lost. Its account is ours even if this different form was refused.
        final refused = switch (failure) {
          ApiException(statusCode: final int status)
              when status >= 400 && status < 500 =>
            true,
          ApiNetworkException(definitelyNotSent: true) => true,
          _ => false,
        };
        final matches =
            accepted != null ||
            (!refused &&
                next.email.trim().toLowerCase() == email.trim().toLowerCase());
        // A personal profile can confirm the account, never the password
        // submitted by this form. Only an explicit acceptance offers it.
        _publishClaimedProfile(next, byEmail: true);
        if (matches) {
          _announceClaimedAccount(
            emailUnsent: emailUnsent && mayNeedEmailVerification,
          );
        } else {
          notice = const AppNotice(
            titleKey: 'settings.account',
            messageKey: 'guest.claimRecovered',
          );
        }
        // Claim never rewrites the session or touches keys/device/tunnel.
        await _forgetClaimedGuest(operation);
        return matches && _guestCurrent(owner, operation);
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
      if (next == null) {
        // The server can reject an access before the local clock does.
        // Renew on a certain refusal, leaving resubmission to the user.
        // Never repeat a conversion whose response may have been lost.
        if (!expired &&
            _claimAccessRefused(failure) &&
            _claimAccessRefused(unread)) {
          final renewal = await _renewGuestSession(
            owner: owner,
            accessRefused: true,
          );
          if (renewal == _GuestRecovery.admitted &&
              identical(owner, _guestActionOwner)) {
            _guestMessage = 'guest.claimError';
            _guestMessageSource = _GuestMessageSource.claim;
          }
          return false;
        }
        throw unread!;
      }
      profile = next;
      _liftGuestLimits();
      if (!next.isGuest || !next.canClaimAccount) {
        _guestMessage = 'guest.loginRequired';
        _guestMessageSource = _GuestMessageSource.claim;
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
      _endGuestAction(owner);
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
      if (!identical(lineage, _sessionOperation.lineage)) rethrow;
      final removed = error.statusCode == 404 && error.code == 'not_found';
      // The first registration can have reached the server even before a
      // local binding exists. A refused retry of an earlier POST sent nothing.
      if ((_writeUnconfirmed(error) &&
              !(error is _EnrollmentRefusal && error.deferred)) ||
          (error.code == 'device_limit' &&
              knownDeviceUsage != null &&
              deviceList.devices.length < deviceList.limit)) {
        _markDeviceListOutdated();
      }
      if ((removed || error.code == 'device_limit') &&
          (profile?.isGuest == true || deviceSignInRequired)) {
        _noteGuestRefusal(
          deviceSignInRequired
              ? 'guest.profileUnavailable'
              : removed
              ? 'guest.deviceRemoved'
              : 'guest.deviceLimit',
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
    if (refusal.messageKey == 'guest.deviceLimit' && knownDeviceLimit == null) {
      // The API failure is accurate. The default list's quota is not.
      return true;
    }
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
    if (deviceSignInRequired) {
      if (_guestRefusal != null) {
        _noteGuestRefusal('guest.profileUnavailable', _guestRefusal?.failure);
      }
      if (const {
        'guest.deviceLimit',
        'guest.deviceRemoved',
      }.contains(notice?.messageKey)) {
        notice = const AppNotice(
          titleKey: 'settings.account',
          messageKey: 'guest.profileUnavailable',
        );
      }
      return;
    }
    _retireGuestLoginRequest();
    if (_guestRefusal?.failure != null) _deviceRemovedIn = null;
    _guestRefusal = null;
    if (const {
      'guest.deviceLimit',
      'guest.deviceRemoved',
      'guest.profileUnavailable',
    }.contains(notice?.messageKey)) {
      notice = null;
    }
    // The guest's projection does not become an account-wide inventory when
    // permissions change. This also invalidates a guest GET still in flight.
    _markDeviceListOutdated();
    // Once the caller is done with this profile: the form that created the
    // account hands its credentials over before it is shown.
    scheduleMicrotask(() => _refreshDevices(quiet: true));
  }

  void _guestBillingChanged() {
    if (_disposed) return;
    // A purchase or a restore may have relayed its outcome to the welcome
    // page. Further Play callbacks and signed-in restores go through Billing
    // alone. Retire that relay once the state it describes is over.
    final hasAccess = _billing.subscription?.hasAccess == true;
    // The service answered since: a failure to reach it is over.
    final answered = hasAccess || _billing.answersRead != _guestMessageAnswers;
    final relayOver =
        !_billing.isBusy &&
        switch (_guestMessage) {
          final message when _billing.receiptMessageEnded(message) => true,
          'billing.managementError' => !_billing.hasUnlinkedGuestReceipt,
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
    final access = _billing.subscription?.hasAccess;
    final session = _identityOf(_session);
    if (access == null || session == null) return;
    final revision = _billing.subscriptionRevision;
    // A purchase fallback records the revision without asking for the
    // same read twice. In other cases an unobserved payment update may
    // have preceded the answer of the refresh it requires.
    final ownRefresh = session.paidAccessRefreshing && !value.canUseVpn;
    final missed =
        ((access && !value.canUseVpn) || session.profileReadFailed) &&
        _billing.canRefreshSubscription &&
        revision != _guestProfileReadFor;
    if (access == _guestObservedAccess && !missed && !ownRefresh) return;
    _guestObservedAccess = access;
    _guestProfileReadFor = revision;
    if (ownRefresh) return;
    scheduleMicrotask(() {
      if (!_sameGuestSession(session) ||
          session.paidAccessRefreshing ||
          _guestProfileReadFor != revision) {
        return;
      }
      unawaited(refreshGuestAccount());
    });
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

  // An unreadable success or an inconsistent profile cannot authorize a
  // replacement. Neither is a refusal of the guest's existing recovery.
  bool _canRetryGuestRecovery(Object error) => switch (error) {
    ApiProtocolException(statusCode: null) => true,
    ApiFailure(:final int statusCode)
        when statusCode >= 200 && statusCode < 300 =>
      true,
    _ => _isTransientFailure(error),
  };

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
    GuestSessionResult? candidate;
    var sessionWriteSubmitted = false;

    // Admission may replace its own session and profile, never another
    // account. A newer authentication also prevents further work, but
    // need not prevent cleanup of this action's already submitted write.
    bool ownsStorage() {
      final currentUserId = profile?.userId;
      return _guestOperationCurrent(operation) &&
          sessionTermination == null &&
          (identical(_session, originalSession) ||
              candidate != null && identical(_session, candidate.session)) &&
          (currentUserId == null ||
              currentUserId == originalUserId ||
              currentUserId == candidate?.userId);
    }

    bool authorizationCurrent() =>
        !isAuthenticating &&
        authenticationGeneration == _authenticationGeneration &&
        ownsStorage();

    void check() {
      if (!authorizationCurrent()) throw const SessionOperationCancelled();
    }

    Future<void> reconcileSubmittedWrite() async {
      if (sessionWriteSubmitted && ownsStorage()) {
        await _terminateSession(abandoned: true);
      }
    }

    // At startup a refused or expired stored session may not yet be in
    // _session. Let its caller keep Disconnect while the VPN is running and
    // end the session only once the local opt-out has been committed.
    Future<_GuestRecovery> requireLogin() async {
      check();
      _markGuestLoginRequired(_identityOf(previous));
      bool canFinish() =>
          previous == null || (_noTunnelRunning && !isDisconnecting);
      if (canFinish()) {
        try {
          await _sessionWrite(operation, () {
            check();
            return store.writeGuestAutoResume(false);
          });
          check();
          if (canFinish()) return _GuestRecovery.refused;
        } on NativeVpnException catch (error) {
          check();
          notice = _nativeNotice(error.code);
        }
      }
      _guestRecoveryDeferral = _GuestRecoveryDeferral(
        previous,
        loginRequired: true,
      );
      return _GuestRecovery.deferred;
    }

    check();
    final finishOptOut =
        _guestRecoveryDeferredHere && _guestRecoveryDeferral!.loginRequired;
    _guestRecoveryDeferral = null;
    if (finishOptOut) return requireLogin();
    try {
      if (!await store.readGuestAutoResume()) return _GuestRecovery.refused;
      check();
      final credential = await store.readGuestCredential();
      check();
      if (credential == null) return _GuestRecovery.refused;
      final GuestSessionResult result;
      try {
        result = await api.createGuestSession(guestCredential: credential);
      } on ApiException catch (error) {
        if (_guestLoginRequired(error)) return await requireLogin();
        rethrow;
      }
      check();
      candidate = result;
      final storeToReplace = _sessionStore;
      final restored = await _adoptGuestSession(
        result,
        operation,
        authorizationCurrent: authorizationCurrent,
        onSessionWriteSubmitted: () => sessionWriteSubmitted = true,
        replacement:
            previous != null && storeToReplace is GuestSessionRenewalStore
            ? storeToReplace as GuestSessionRenewalStore
            : null,
      );
      if (restored) return _GuestRecovery.admitted;
      // A 401 can end even the newly committed candidate.
      return identical(_session, result.session) && sessionTermination == null
          ? _GuestRecovery.pending
          : _GuestRecovery.refused;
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
      if (candidate == null && _guestSecretRejected(error)) {
        _guestMessage = 'guest.credentialRejected';
        _guestMessageSource = _GuestMessageSource.recovery;
        return _GuestRecovery.refused;
      }
      if (previous == null && candidate == null && _opensNoGuest(error)) {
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
      if (!sessionWriteSubmitted && _canRetryGuestRecovery(error)) {
        _guestRecoveryDeferral = _GuestRecoveryDeferral(previous);
        return _GuestRecovery.deferred;
      }
      await reconcileSubmittedWrite();
      return _GuestRecovery.refused;
    }
  }

  /// Attempts again the recovery a temporary failure deferred for the current
  /// session. End a refused recovery only after an explicit retry or a
  /// confirmed conversion, and never while its VPN is still running.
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
    if ((asked || _identityOf(previous)?.guestLoginRequired == true) &&
        _noTunnelRunning) {
      return _terminateSession(expired: true);
    }
    _guestRecoveryDeferral = _GuestRecoveryDeferral(previous);
    _showSessionExpiredNotice();
  }

  bool _liveGuestLineage(Object lineage) =>
      !_disposed &&
      _sessionOperation.isCurrent &&
      identical(_sessionOperation.lineage, lineage);

  /// A guest renewal replaces the session operation before activation starts.
  /// Keep the tap bound to its lineage and cancellable through the store write.
  Future<bool> _renewGuestForConnection({required bool allowCache}) async {
    if (isIdentityBusy || isDisconnecting) return false;
    final lineage = _sessionOperation.lineage;
    final epoch = ++_networkAttemptEpoch;
    final owner = _beginConnectionWork();
    _tunnelAttemptOwner = owner;
    bool current() =>
        _liveGuestLineage(lineage) && _networkAttemptEpoch == epoch;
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
  Future<_GuestRecovery> _renewGuestSession({
    Object? owner,
    bool accessRefused = false,
  }) => _startGuestRenewal(owner: owner, accessRefused: accessRefused).task;

  _GuestRenewal _startGuestRenewal({
    Object? owner,
    bool accessRefused = false,
  }) {
    final existing = _guestRenewal;
    if (existing != null) {
      existing.accessRefused |= accessRefused;
      return existing;
    }
    final done = Completer<_GuestRecovery>();
    final attempt = _GuestRenewal(done.future)..accessRefused = accessRefused;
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

  static bool _guestLoginRequired(Object error) =>
      error is ApiException &&
      error.statusCode == 409 &&
      error.code == 'account_login_required';

  void _markGuestLoginRequired(_SessionIdentity? identity) {
    identity?.guestLoginRequired = true;
    _guestMessage = 'guest.loginRequired';
    _guestMessageSource = _GuestMessageSource.recovery;
  }

  // A live guest VPN still needs its Disconnect button.
  bool get _guestMayEnd =>
      _noTunnelRunning && !isDisconnecting && !isAuthenticating;

  Future<_GuestRecovery> _requireGuestLogin(SessionOperation operation) async {
    operation.check();
    final identity = _identityOf(_session)!;
    _markGuestLoginRequired(identity);
    if (_guestMayEnd) {
      if (!await _confirmGuestOptOut(operation)) return _GuestRecovery.deferred;
      operation.check();
      if (_guestMayEnd &&
          identical(identity, _identityOf(_session)) &&
          profile?.isGuest == true) {
        await _terminateSession(expired: true);
        return _GuestRecovery.refused;
      }
    }
    // A caller reconciling a 401 must not end the live VPN either.
    _noticeGuestUnavailable();
    return _GuestRecovery.deferred;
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
        ownedByOther(_guestActionOwner) ||
        ownedByOther(_connectionOwner) ||
        ownedByOther(_identityMutation)) {
      return _GuestRecovery.busy;
    }
    // The server's Retry-After delay owns the next attempt (A13-dart-vpn-02).
    if (_guestRetryDelay != null) return _GuestRecovery.deferred;
    final oldOperation = _sessionOperation;
    attempt.renewing = true;
    try {
      if (_identityOf(_session)?.guestLoginRequired == true) {
        return await _requireGuestLogin(oldOperation);
      }
      if (!await store.readGuestAutoResume()) return _GuestRecovery.refused;
      oldOperation.check();
      final credential = await store.readGuestCredential();
      oldOperation.check();
      if (credential == null) return _GuestRecovery.refused;
      final GuestSessionResult result;
      try {
        result = await api.createGuestSession(guestCredential: credential);
      } on ApiFailure catch (error) {
        oldOperation.check();
        // A 401 is authoritative even when the device clock lags behind.
        // A preventive renewal alone cannot retire a still usable access.
        if (_guestLoginRequired(error) &&
            !deletingOwnGuest &&
            profile?.isGuest == true &&
            (attempt.accessRefused || _guestExpiresWithin(Duration.zero))) {
          return await _requireGuestLogin(oldOperation);
        }
        attempt.credentialRefused = const {
          401,
          403,
          404,
          410,
        }.contains(error.statusCode);
        rethrow;
      }
      oldOperation.check();
      if (!result.isGuest) throw const ApiProtocolException();
      final next = await _withDeletionProof(
        () => _api.me(result.session.accessToken),
        stillCurrent: () => result.userId == before?.userId,
      );
      oldOperation.check();
      // The server owns the expiry of the session it just delivered.
      if (!next.isGuest ||
          next.userId != before!.userId ||
          result.userId != before.userId) {
        throw const ApiProtocolException();
      }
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
      _publishGuestSession(result.session);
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
      if (!_liveGuestLineage(oldOperation.lineage)) {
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
            (_guestExpiresWithin(Duration.zero) ||
                (attempt.accessRefused && _guestSecretRejected(error))) &&
            _guestMayEnd) {
          if (_guestSecretRejected(error)) {
            _guestMessage = 'guest.credentialRejected';
            _guestMessageSource = _GuestMessageSource.recovery;
          }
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
      return oldOperation.isCurrent && _canRetryGuestRecovery(error)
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
    if (_guestActionBlocked || sessionTermination != null || isIdentityBusy) {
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
      if (!_isPersonal(candidateProfile)) throw const ApiProtocolException();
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
      bool admissionCurrent() =>
          _ownsAuthentication(owner) &&
          _guestOperationCurrent(admissionOperation);
      try {
        final restored = await _setSession(
          candidate,
          verificationNeeded: false,
          authorizationCurrent: () => _ownsAuthentication(owner),
        );
        if (!admissionCurrent()) {
          return false;
        }
        notifyListeners();
        return restored;
      } on NativeVpnException catch (error) {
        // An interrupted first write can leave candidate material in native
        // storage. Clean it only while this admission still owns the session.
        if (admissionCurrent()) {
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
      _finishAuthentication(owner, notify: true);
    }
  }
}
