part of 'app_controller.dart';

extension _AccountRestoration on VpnAppController {
  /// Reads and restores the stored session, at startup or when a retry follows
  /// a transient Keystore read. Returns false while it stays unreadable.
  Future<bool> _restoreStoredSession(SessionOperation operation) async {
    bool unreadable(String code) {
      _storedSessionUnreadable = true;
      notice = _nativeNotice(code);
      return false;
    }

    AuthSession? savedSession;
    try {
      savedSession = await _sessionStore.readSession();
    } catch (error) {
      operation.check();
      // A deferred logout still owns its cleanup. A transient failure
      // revokes nothing. Only confirmed corruption abandons the session.
      if (error is NativeVpnException) {
        if (error.code == 'session_logout_pending') {
          await _terminateSession();
          return true;
        }
        if (_isTransientNativeFailure(error)) return unreadable(error.code);
      }
      _storedSessionUnreadable = false;
      await _terminateSession(abandoned: true);
      return true;
    }
    operation.check();
    _storedSessionUnreadable = false;
    if (savedSession == null) {
      await _resumeGuestSession(operation);
      operation.check();
      // Stop an orphaned tunnel without revoking guest recovery.
      if (_session == null && isTunnelActive) {
        await _terminateSession(abandoned: true);
      }
      return true;
    }

    // Unknown admission cannot authorize a guest or discard a session.
    final registered = await _storedSessionIsRegistered();
    operation.check();
    if (registered == null) return unreadable('secure_storage_read_failed');
    if (registered) _registeredSession = savedSession;

    // Native renewal can outlive the one-hour access. An unbound admission
    // has no native owner and must never resume another guest.
    var renewalRefused = false;
    if (!identical(savedSession, _registeredSession) &&
        _renewalStore != null &&
        _needsAccessRotation(savedSession)) {
      final _SessionIdentity identity = _identityOf(savedSession)!;
      final (outcome, renewal) = await _askRenewal(
        identity,
        upgrade: false,
        wanted: () => !_disposed,
      );
      operation.check();
      if (renewal != null) {
        _sessionIdentities[renewal.session] = identity;
        savedSession = renewal.session;
      }
      if (outcome == _Freshness.unavailable &&
          !savedSession.expiresAt.isAfter(DateTime.now())) {
        // A temporary failure keeps the session pending, with a retry.
        _session = savedSession;
        _beginOfflineStart(savedSession);
        await _findTunnelWithoutRenewal();
        operation.check();
        _noticeRenewalUnavailable();
        return true;
      }
      renewalRefused = outcome == _Freshness.refused;
    }
    // Once native code reported it renewable, the device clock never ends it:
    // the server's dates prevail (_sessionLive).
    if (!renewalRefused && _sessionLive(savedSession)) {
      _session = savedSession;
      _beginOfflineStart(savedSession);
      await _restoreAccount(notify: false);
    } else if (identical(savedSession, _registeredSession)) {
      // Keep the expired admission until its durable opt-out succeeds.
      final optedOut = await _confirmGuestOptOut(operation);
      operation.check();
      if (optedOut) {
        await _terminateSession(expired: true);
      } else {
        _session = savedSession;
      }
    } else {
      await _recoverPreviousSession(operation, savedSession);
    }
    return true;
  }

  /// Only a refused recovery ends the previous session. A pending
  /// admission already owns the new session, even before its profile loads.
  Future<bool> _recoverPreviousSession(
    SessionOperation operation,
    AuthSession previous,
  ) async {
    final recovery = await _resumeGuestSession(operation, previous: previous);
    switch (recovery) {
      case _GuestRecovery.admitted || _GuestRecovery.pending:
        return recovery == _GuestRecovery.admitted;
      case _GuestRecovery.deferred:
        operation.check();
        _session = previous;
        _noticeGuestUnavailable();
      case _GuestRecovery.busy || _GuestRecovery.refused:
        operation.check();
        await _terminateSession(expired: true);
    }
    return false;
  }

  // A transient marker read never authorizes guest recovery. For a corrupt
  // binding err on the side of registration. An unreadable guest flag alone
  // is never proof of consent to resume.
  Future<bool?> _readAdmissionFlag(
    Future<bool> Function() read, {
    required bool registration,
  }) async {
    try {
      return await read();
    } on NativeVpnException catch (error) {
      return _isTransientNativeFailure(error) ? null : registration;
    } catch (_) {
      return registration ? null : false;
    }
  }

  Future<bool?> _storedSessionIsRegistered() {
    final store = _sessionStore;
    if (store is! PendingAdmissionStore) return Future.value(false);
    return _readAdmissionFlag(
      (store as PendingAdmissionStore).readStoredSessionIsPendingAdmission,
      registration: true,
    );
  }

  /// Ending a registered session never resumes the guest behind it: a recovery
  /// still enabled is revoked again first. While that write fails, automatic
  /// guest admission stays blocked, with a notice, and nothing is purged.
  Future<bool> _confirmGuestOptOut(SessionOperation operation) async {
    final guestStore = _guestStore;
    if (guestStore == null) return true;
    try {
      if (await guestStore.readGuestAutoResume()) {
        operation.check();
        await _sessionWrite(
          operation,
          () => guestStore.writeGuestAutoResume(false),
        );
      }
      operation.check();
      _guestRecoveryBlocked = false;
      return true;
    } on NativeVpnException catch (error) {
      operation.check();
      _guestRecoveryBlocked = true;
      notice = _nativeNotice(error.code);
      return false;
    }
  }

  Future<bool> _restoreAccount({
    bool? verificationNeeded,
    bool notify = true,
    String? expectedUserId,
    bool Function()? authorizationCurrent,
  }) async {
    final operation = _sessionOperation;
    operation.check();
    final initial = _session;
    if (initial == null || _accountRestorationOwner != null) return false;

    // One owner spans renewal and admission. Renewal may replace the access,
    // but returns true only for the same, still-current session.
    final owner = _accountRestorationOwner = Object();
    var published = false;
    try {
      if (!_sessionLive(initial)) {
        if (notify) notifyListeners();
        if (!await _renewExpiredAccess(initial, operation)) return false;
        // A logout between futures can have released both owner and session.
        if (!identical(_accountRestorationOwner, owner)) return false;
      }
      final session = _session!;
      final identity = _identityOf(session)!;
      final deviceEpoch = _deviceEpoch;
      final selectionGeneration = _locationSelectionGeneration;
      _cancelProfilePreparation();
      profile = null;
      _resetMigration();
      if (notify) notifyListeners();
      void check() {
        operation.check();
        if (!identical(_accountRestorationOwner, owner) ||
            authorizationCurrent?.call() == false ||
            !identical(_identityOf(_session), identity) ||
            _deviceEpoch != deviceEpoch) {
          throw const SessionOperationCancelled();
        }
      }

      // Check at queue acquisition as well as after each durable write.
      Future<void> save(Future<void> Function() write) =>
          _sessionWrite(operation, () {
            check();
            return write();
          });

      Future<bool?> readResume(GuestCredentialStore store) =>
          _readAdmissionFlag(store.readGuestAutoResume, registration: false);

      final guestStore = _guestStore;
      final offline = _offlineStart;
      String? offlineAccount;
      try {
        final account = await _restoreProfileOrFindTunnel(check);
        check();
        final store = _sessionStore;
        final userId = account.userId;
        if (expectedUserId != null && userId != expectedUserId) {
          throw const NativeVpnException('invalid_arguments');
        }
        final personal = GuestAccountsController._isPersonal(account);
        if (personal && guestStore != null) {
          await save(() async {
            // A bound guest converted to a personal account no longer needs
            // recovery. A pending sign-in may belong to another guest.
            if (!identical(session, _registeredSession)) {
              final resume = await readResume(guestStore);
              check();
              if (resume == null) {
                throw const NativeVpnException('secure_storage_read_failed');
              }
              if (resume) return _clearConvertedGuest(guestStore, identity);
            }
            return guestStore.writeGuestAutoResume(false);
          });
          check();
        }
        if (account.canUseVpn) offlineAccount = userId;
        // A renewable session is already bound to its account and native code
        // owns its stored access: writing an older one would end its renewal.
        if (identity.renewal != _AccessRenewal.renewable) {
          await save(() => store.writeSession(session, userId: userId));
          check();
        }
        final binding = await _restoreDeviceBinding(userId, check, save);
        check();
        final restoredDevice = binding.deviceId;

        // An explicit choice or a verified address supersedes the saved hint.
        final explicit = _unconfirmedAddress(account)
            ? true
            : verificationNeeded;
        final reminder =
            explicit ??
            await _safe(_preferences.readVerificationNeeded(userId: userId)) ==
                true;
        check();
        final restoredVerification = reminder && !account.hasVerifiedEmail;
        if (explicit != null || reminder != restoredVerification) {
          final write = save(
            () => _preferences.writeVerificationNeeded(
              userId: userId,
              value: restoredVerification,
            ),
          );
          await identity.saveReminder(write);
          check();
        }
        DeviceList? restoredDevices;
        final ownsList = _beginDeviceRead(operation);
        try {
          if (!_delayDevices) {
            restoredDevices = await _authorized(_api.listDevices);
          }
          check();
        } on ApiFailure catch (error) {
          check();
          // The profile is not published yet. Let this restoration decide
          // whether to recover the guest, exactly as for the profile read.
          if (_accessRefused(error)) rethrow;
          if (ownsList()) {
            _delayListRetry(error, devices: true);
            _devicesFailure = _showListFailure(error);
          }
        } finally {
          _finishDeviceRead(ownsList, notify: false);
        }
        final migration = restoredDevice == null
            ? null
            : await _restoreMigration(
                userId,
                restoredDevice,
                devices: restoredDevices,
                ownsList: ownsList,
                selectionGeneration: selectionGeneration,
                check: check,
                save: save,
              );
        check();
        final history = _capability<GuestOnboardingStore>(store);
        final previouslyActivated =
            account.isGuest &&
            history != null &&
            await _safe(history.readGuestOnboardingCompleted(userId: userId)) ==
                true;
        check();
        // Publish only after all local admission records are settled.
        profile = account;
        if (personal) _retireGuestLoginRequest();
        // Signed in again, whichever way: that expiry is over.
        if (_isShown(_expiryNotice)) notice = null;
        if (previouslyActivated) _guestHomeUserId = userId;
        currentDeviceId = restoredDevice;
        _pendingMove = binding.pendingMove;
        if (binding.firstLocation case final firstLocation?) {
          _firstRegistration = (
            at: firstLocation,
            generation: _locationSelectionGeneration,
          );
        }
        if (ownsList()) _publishDeviceList(restoredDevices);
        mayNeedEmailVerification = restoredVerification;
        _pendingVerificationNeeded = null;
        if (identity.verificationEmailUnsent && restoredVerification) {
          notice = _controllerNotice('account_created_email_unavailable');
        }
        identity.verificationEmailUnsent = false;
        if (restoredDevice != null) {
          _revocationOperation = _identityScope(restoredDevice);
          final revocation = binding.revocation;
          _revocationResult = switch (revocation) {
            OpenVpnRevocationResult(isComplete: false, stale: false) =>
              revocation,
            _ => null,
          };
        }
        final context = _migrationScope()..value = migration;
        _followRegisteredLocation();
        // Keep a running tunnel until an explicit follow or its own stop.
        if (migration?.status.isPending == true && !isIdentityBusy) {
          if (_noTunnelRunning) {
            unawaited(_followLocationMigration(context, refreshFirst: false));
          } else {
            _holdMigrationFollow(context);
          }
        }
        _noticeClockAhead(session);
        _tellDeviceRemoved();
        // Every account publication ends here: a catalogue missed before it
        // (offline start, failed reload) is loaded now, in the background.
        _reloadCatalogueIfMissing();
        unawaited(_refreshOpenVpnCertificate());
        _scheduleSessionUpgrade();
        published = true;
        return true;
      } on ApiFailure catch (error) {
        check();
        // Only the refused session may replace its account with a recovered
        // guest. A registered admission first revokes this recovery durably.
        if (expectedUserId == null && _accessRefused(error)) {
          final refused = _session!;
          if (identical(refused, _registeredSession)) {
            if (!await _confirmGuestOptOut(operation)) return false;
            check();
          } else if (!_guestResuming && guestStore != null) {
            final resume = await readResume(guestStore);
            if (resume == null) {
              check();
              notice = _nativeNotice('secure_storage_read_failed');
              return false;
            }
            if (resume) {
              operation.check();
              // The recovered account will acquire its own restoration owner.
              _accountRestorationOwner = null;
              return await _recoverPreviousSession(operation, refused);
            }
          }
        }
        await _handleSessionFailure(error, operation);
        check();
        _setApiFailureNotice(error);
        return false;
      } on NativeVpnException catch (error) {
        check();
        // A transient failure after /me keeps the original startup binding.
        // A future offline attempt still checks storage, migration and revocation.
        if (offlineAccount != null &&
            offline != null &&
            identical(offline.identity, identity) &&
            (_isTransientNativeFailure(error) ||
                error.code == 'secure_storage_write_failed')) {
          offline.accountId = offlineAccount;
          _offlineStart = offline;
        }
        notice = _nativeNotice(error.code);
        return false;
      }
    } finally {
      if (identical(_accountRestorationOwner, owner)) {
        _accountRestorationOwner = null;
        if (published) _prepareAdmittedProfiles(operation);
        if (operation.isCurrent && notify) notifyListeners();
      }
    }
  }

  /// Before a device ID exists, only a pending WireGuard registration can
  /// bind the destination. A known device instead owns its OpenVPN cleanup.
  Future<_RestoredDeviceBinding> _restoreDeviceBinding(
    String userId,
    void Function() check,
    _RestorationWrite save,
  ) async {
    String? deviceId;
    try {
      deviceId = await _sessionStore.readCurrentDeviceId(userId: userId);
    } on TimeoutException {
      throw const NativeVpnException('secure_storage_read_failed');
    } on NativeVpnException catch (failure) {
      if (failure.code != 'secure_storage_corrupt') rethrow;
      check();
      await save(() => _sessionStore.clearCurrentDeviceId(userId: userId));
    }
    check();
    Location? firstLocation;
    String? pendingMove;
    OpenVpnRevocationResult? revocation;
    if (deviceId != null) {
      revocation = await _tunnel.getOpenVpnRevocation(
        accountId: userId,
        deviceId: deviceId,
      );
    } else if (_tunnel case final WireGuardRegistrationGateway gateway) {
      (firstLocation, pendingMove) = await _enrollment.recover(
        gateway,
        _tunnel,
        userId,
        check,
        save,
      );
    }
    check();
    if (revocation != null &&
        (revocation.accountId, revocation.deviceId) != (userId, deviceId)) {
      throw const NativeVpnException('invalid_arguments');
    }
    return (
      deviceId: deviceId,
      firstLocation: firstLocation,
      pendingMove: pendingMove,
      revocation: revocation,
    );
  }

  /// Keep an unfinished move until the latest device list confirms it.
  /// A more recent user choice takes precedence over a confirmed move.
  Future<DeviceLocationMigration?> _restoreMigration(
    String userId,
    String deviceId, {
    required DeviceList? devices,
    required bool Function() ownsList,
    required int selectionGeneration,
    required void Function() check,
    required _RestorationWrite save,
  }) async {
    Future<void> clearMigration() => save(
      () => _sessionStore.clearLocationMigration(
        userId: userId,
        deviceId: deviceId,
      ),
    );

    final migration = await _readLocationMigration(
      userId,
      deviceId,
      clearMigration,
    );
    check();
    if (migration == null ||
        migration.status != LocationMigrationStatus.ready ||
        !ownsList() ||
        devices == null ||
        !_confirmsMigration(devices, migration)) {
      return migration;
    }
    if (selectionGeneration == _locationSelectionGeneration &&
        !await _adoptMigratedLocation(devices, migration)) {
      return migration;
    }
    try {
      await clearMigration();
      return null;
    } on NativeVpnException catch (error) {
      // Keep the retry action without denying sign-in.
      check();
      notice = _nativeNotice(error.code);
      return migration;
    }
  }

  // Only the last owner to release the restoration sees an admitted account.
  // A retry of storage still owns it when the profile read completes.
  void _prepareAdmittedProfiles(SessionOperation operation) {
    if (_disposed || !operation.isCurrent || !isSignedIn) return;
    _refreshStealthInBackground();
    _prepareProfilesInBackground();
  }
}

typedef _RestorationWrite =
    Future<void> Function(Future<void> Function() write);

typedef _RestoredDeviceBinding = ({
  String? deviceId,
  Location? firstLocation,
  String? pendingMove,
  OpenVpnRevocationResult? revocation,
});
