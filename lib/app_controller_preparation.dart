part of 'app_controller.dart';

/// No configuration or secret is retained in the controller. A job owns
/// one admission and one node. A tap can join it while the first device's
/// binding is being persisted, without issuing a second registration.
class _ProfilePreparation {
  _ProfilePreparation(this.session, this.locationId, this.firstWireGuard);

  final SessionOperation session;
  final String locationId;
  final scope = SessionOperation();
  final binding = Completer<void>();
  final amnezia = Completer<void>();
  final stealth = Completer<void>();
  late final Future<void> done;
  bool firstWireGuard;
  bool ipv4Fallback = false;
  bool amneziaDualStack = false;
  String? boundId;
  int? boundEpoch;
  Exception? bindingFailure;

  // Completion means the cache or the refusal can now be checked. Only
  // Automatic needs to wait for both optional profiles.
  Future<void> completedFor(ProtocolPreference preference) =>
      switch (preference) {
        ProtocolPreference.amneziaWg => amnezia.future,
        ProtocolPreference.stealth => stealth.future,
        ProtocolPreference.automatic => done,
        _ => binding.future,
      };
}

bool _activeWireGuard(VpnDevice? device) =>
    device?.profiles.any(
      (profile) =>
          profile.protocol == VpnProtocol.wireGuard &&
          profile.status == 'active',
    ) ==
    true;

/// A confirmed device DELETE is final. A failed local write may be retried
/// without sending another DELETE or erasing an identity that replaced it.
class _DeviceCleanup {
  _DeviceCleanup(this.lineage, this.deviceId);

  static const notice = AppNotice(
    titleKey: 'notice.controller.title',
    messageKey: 'session.retryCleanup',
    arguments: {'code': 'device_revoked'},
    diagnosticCode: 'APP-DEVICE · cleanup_pending',
  );

  final Object lineage;
  final String deviceId;
  bool identityCleared = false;
  bool migrationCleared = false;

  /// Runs in the same queue as the original binding write. That write may
  /// have failed before committing, or only lost its acknowledgement.
  Future<void> clear({
    required String userId,
    required SecureSessionStore store,
    required VpnTunnelGateway tunnel,
    required _IdentityOperation binding,
  }) async {
    Future<String?> readBinding() async {
      final stored = await store.readCurrentDeviceId(userId: userId);
      binding.check();
      if (stored != null && stored != deviceId) {
        throw const NativeVpnException('session_operation_cancelled');
      }
      return stored;
    }

    if (!identityCleared) {
      final expected = await readBinding();
      binding.check();
      // Native code compares this exact value (including null) again at
      // commit. A replacement must never become the target of the purge.
      await tunnel.clearAccountIdentity(
        accountId: userId,
        expectedDeviceId: expected,
      );
      binding.check();
      identityCleared = true;
    }
    if (!migrationCleared) {
      await store.clearLocationMigration(userId: userId, deviceId: deviceId);
      binding.check();
      migrationCleared = true;
    }
    // On retry the final clear may already have succeeded. Do not clear a
    // newer binding installed while local cleanup was pending.
    final stored = await readBinding();
    binding.check();
    if (stored != null) await store.clearCurrentDeviceId(userId: userId);
  }
}

extension _PreparedProfiles on VpnAppController {
  _ProfilePreparation? _preparationFor(Location location) {
    final job = _profilePreparation;
    return job?.session == _sessionOperation && job?.locationId == location.id
        ? job
        : null;
  }

  PreparedVpnGateway? get _preparedGateway =>
      _capability<PreparedVpnGateway>(_tunnel);

  void _cancelProfilePreparation() {
    _profilePreparation?.scope.invalidate();
    _profilePreparation = null;
    _preparationRetry?.cancel();
    _preparationRetry = null;
    _preparationRetryRequired = false;
  }

  /// The device may have been moved or removed without this app knowing. The
  /// prepared profiles stay, since the API may be out of reach, but the next
  /// device list decides before they are used again. A list already asked for
  /// may predate that change.
  void _doubtDevices() {
    if (_disposed || currentDeviceId == null) return;
    _devicesDoubtful = true;
    _invalidateDeviceRead();
  }

  /// Retain the last rows for reference, but hide the count until a fresh
  /// read. A list already requested can predate the change.
  void _markDeviceListOutdated() {
    _invalidateDeviceRead();
    deviceListMayBeOutdated = true;
  }

  /// The API removed [deviceId]: the list drops it at once, and one already
  /// asked for, which may still hold it, is not used.
  void _removeFromDevices(String deviceId) {
    _applyDeviceChange([
      for (final device in deviceList.devices)
        if (device.deviceId != deviceId) device,
    ]);
  }

  /// The account's list, read again, no longer holds this device: it was
  /// removed elsewhere, and only a connection registers it again.
  bool get _deviceGone =>
      _deviceListKnown &&
      !_devicesDoubtful &&
      currentDeviceId != null &&
      currentDevice == null;

  /// Tells once that this device was removed elsewhere, in place of the
  /// failure of the prepared start it explains. Any other message keeps its
  /// place and work under way says its own: the next list may then tell it.
  void _tellDeviceRemoved({bool cancelledStart = false}) {
    if (!_deviceGone || (isIdentityBusy && !cancelledStart)) return;
    final guest = profile?.isGuest == true;
    if (guest) _noteGuestRefusal('guest.deviceRemoved');
    if (deviceSignInRequired) {
      _noteGuestRefusal('guest.profileUnavailable');
    }
    if (_removedDeviceTold == _deviceEpoch) return;
    final shown = notice;
    if (shown != null &&
        !(shown.titleKey == 'notice.native.title' &&
            '${shown.arguments['code']}'.endsWith('_handshake_timeout'))) {
      return;
    }
    _removedDeviceTold = _deviceEpoch;
    notice = AppNotice(
      titleKey: 'notice.controller.title',
      messageKey: guest
          ? 'guest.deviceRemoved'
          : deviceSignInRequired
          ? 'guest.profileUnavailable'
          : isTunnelActive
          ? 'devices.removedVpnOn'
          : 'devices.removed',
      arguments: const {'code': 'device_revoked'},
    );
  }

  /// Sends a request that moves this device or removes something from it. Its
  /// answer may be lost, or come after the attempt that asked was cancelled.
  Future<T> _changingDevice<T>(Future<T> Function() send) async {
    final epoch = _deviceEpoch;
    _doubtDevices();
    try {
      return await send();
    } finally {
      if (epoch == _deviceEpoch) _doubtDevices();
    }
  }

  /// Triggered by successful account, catalogue and device reads, and on
  /// foreground return. It never requests VPN permission or moves a device.
  /// At a location the catalogue leaves out, a device kept there is checked as
  /// elsewhere, and only a profile that met no answer is asked for again.
  void _prepareProfilesInBackground({
    bool afterRegistration = false,
    bool ipv4Fallback = false,
  }) {
    final gateway = _preparedGateway;
    final operation = _sessionOperation;
    bool eligible() =>
        !_disposed &&
        operation.isCurrent &&
        !isDisconnecting &&
        !isLocationMigrationLocked &&
        profile?.canUseVpn == true;
    final listed = _listed(selectedLocation?.id);
    final location = listed ?? (_keepsLocation ? selectedLocation : null);
    if (_connectionChoicesPending ||
        _pendingMove != null ||
        _enrollment.unreadable ||
        gateway == null ||
        _api is! AmneziaApiRepository ||
        !eligible() ||
        _preparationRetryRequired ||
        !isSignedIn ||
        _unconfirmedAddress(profile!) ||
        !_sessionLive(_session!) ||
        !_deviceListKnown ||
        location == null ||
        listed?.supports(VpnProtocol.wireGuard) == false ||
        identical(_deviceRemovedIn, operation.lineage) ||
        (!afterRegistration && !_identityWorkIdle) ||
        openVpnRevocation != null ||
        (isTunnelActive && tunnelState.locationId != location.id)) {
      return;
    }
    if (_devicesDoubtful) {
      // Once per occasion, and back here with the list. A failure waits for
      // the next occasion.
      if (!isLoadingDevices) unawaited(_refreshDevices(quiet: true));
      return;
    }
    if (listed == null &&
        (!location.supports(VpnProtocol.wireGuard) ||
            _silentProfile != (currentDeviceId, location.id))) {
      return;
    }
    // Even a newer manual selection only authorizes its own connection.
    // Recheck after waiting for an earlier enrolment of the same key.
    bool keepsRegistration() {
      final pending = _firstRegistration;
      return pending == null || pending.at.id == location.id;
    }

    if (!keepsRegistration() || _preparationFor(location) != null) return;
    _cancelProfilePreparation();
    final device = currentDevice;
    if (currentDeviceId == null &&
        deviceList.devices.length >= deviceList.limit) {
      return;
    }
    final account = profile!;
    final job = _ProfilePreparation(operation, location.id, afterRegistration)
      ..ipv4Fallback = ipv4Fallback;
    _profilePreparation = job;
    final identity = _identityOf(_session);
    final attempt = IpActivationAttempt(
      deviceId: currentDeviceId,
      deviceEpoch: _deviceEpoch,
      matches: (attempt) =>
          eligible() &&
          identical(job, _profilePreparation) &&
          _identityMutation == null &&
          selectedLocation?.id == location.id &&
          keepsRegistration() &&
          _identityIs(
            account.userId,
            identity,
            attempt.deviceId,
            attempt.deviceEpoch,
          ),
    )..requestIpv6 = location.supportsIpv6 && !ipv4Fallback;

    job.done = ConnectionTiming.unobserved(() async {
      try {
        await _prepareDeviceProfiles(
          job,
          attempt,
          gateway,
          account,
          location,
          device,
        );
      } on SessionOperationCancelled {
        // A superseded response must not bind or activate a new identity.
      } on ApiFailure catch (error) {
        try {
          attempt.check();
          await _handleSessionFailure(error, operation);
          attempt.check();
          final capacity = _capacityRefused(error);
          if (capacity) {
            await _refreshAfterCapacityFailure(
              error,
              location.id,
              check: attempt.check,
            );
          } else {
            _schedulePreparationRetry(error);
          }
          if (!job.binding.isCompleted &&
              attempt.deviceId == null &&
              (capacity || error is _EnrollmentRefusal)) {
            // A tap already waiting for this binding shares its refusal.
            job.bindingFailure = error;
          }
        } on SessionOperationCancelled {
          // A replacement session owns its own preparation.
        }
      } catch (error) {
        // The first binding changes the local device epoch before the
        // native writes finish. A joined tap needs that epoch to report a
        // failed write without mistaking it for a change of identity.
        if (!job.binding.isCompleted &&
            device == null &&
            attempt.deviceId != null &&
            attempt.matches(attempt)) {
          job.boundId = attempt.deviceId;
          job.boundEpoch = attempt.deviceEpoch;
          job.bindingFailure = error is NativeVpnException
              ? error
              : const NativeVpnException('secure_storage_write_failed');
        }
      } finally {
        if (!job.binding.isCompleted) job.binding.complete();
        job.amnezia.complete();
        // A failure before binding starts neither optional request.
        if (!job.stealth.isCompleted) job.stealth.complete();
        await job.stealth.future;
        if (identical(_profilePreparation, job)) {
          _profilePreparation = null;
          if (!_disposed && operation.isCurrent) notifyListeners();
        }
      }
    });
  }

  void _schedulePreparationRetry(ApiFailure failure) {
    final unsubscribed = failure.code == 'subscription_required';
    if (_preparedGateway == null ||
        _disposed ||
        !_sessionOperation.isCurrent ||
        (!unsubscribed && !_isTransientFailure(failure))) {
      return;
    }
    // The right this profile shows ended since: the profile is read again.
    // Should it still show that right, the next preparation waits for the
    // delay below rather than be refused at once.
    if (unsubscribed) unawaited(refreshGuestAccount());
    final limited = unsubscribed || failure.statusCode == 429;
    final mandatory = limited || failure.retryAfterSeconds != null;
    if (_preparationRetryRequired && !mandatory) return;
    final seconds = failure.retryAfterSeconds ?? (limited ? 60 : 30);
    _preparationRetry?.cancel();
    _preparationRetryRequired = mandatory;
    final wait = failure is _EnrollmentRefusal
        ? failure.remaining
        : Duration(seconds: max(1, seconds));
    _preparationRetry = Timer(wait, () {
      _preparationRetry = null;
      _preparationRetryRequired = false;
      if (!_appInBackground) _prepareProfilesInBackground();
    });
  }

  Future<void> _prepareDeviceProfiles(
    _ProfilePreparation job,
    IpActivationAttempt attempt,
    PreparedVpnGateway gateway,
    UserProfile account,
    Location location,
    VpnDevice? device,
  ) async {
    attempt.check();
    final bound = currentDeviceId;
    Future<void> discard(bool amnezia) => gateway.discardPreparedProfile(
      accountId: account.userId,
      deviceId: bound!,
      locationId: location.id,
      amnezia: amnezia,
    );
    void forgetStealth() {
      _stealth?.target = null;
      _stealth?.cache = null;
    }

    if (bound != null && device?.location?.id != location.id) {
      // A confirmed removal invalidates both slots. A different selected
      // location has to go through the explicit migration path.
      if (device == null) {
        await discard(false);
        attempt.check();
        await discard(true);
        attempt.check();
        forgetStealth();
      }
      return;
    }

    Future<bool> cached(bool amnezia) async {
      if (bound == null) return false;
      final found = await gateway.hasCachedProfile(
        accountId: account.userId,
        deviceId: bound,
        locationId: location.id,
        amnezia: amnezia,
      );
      attempt.check();
      if (!found) return false;
      if (amnezia
          ? hasAmneziaProfile && _canAttachAmnezia
          : _activeWireGuard(currentDevice)) {
        return true;
      }
      await discard(amnezia);
      attempt.check();
      if (!amnezia) forgetStealth();
      return false;
    }

    final hasWireGuard = await cached(false);
    attempt.check();
    final hasAmnezia = await cached(true);
    attempt.check();
    job.firstWireGuard |= !hasWireGuard;
    if (hasWireGuard && bound != null && _stealthGateway != null) {
      final state = _stealthStateForSession();
      if (state != null && state.target == null) {
        await _readStealthCache(state, account.userId, bound);
        attempt.check();
        state.target ??= _cachedStealthTarget(
          account.userId,
          bound,
          location.id,
        );
      }
    }
    final previous = _stealth?.target;
    final previousMatches =
        previous?.locationId == location.id && previous?.deviceId == bound;
    // Asked for again after it found no peer: the node may have another
    // address or key. It is replaced only by an answer of the API.
    final silent = _silentProfile == (bound, location.id);
    if (!hasWireGuard || !previousMatches || silent) {
      final key = await _tunnel.getOrCreateWireGuardPublicKey(
        accountId: account.userId,
      );
      attempt.check();
      final registration = await _wireGuardConfiguration(
        attempt,
        device,
        key,
        location,
        renewRevokedKey: false,
        // Nobody asked for it, and another protocol may run with that IPv6.
        mayGiveUpIpv6: false,
      );
      attempt.check();
      if (bound != null && registration.configuration.deviceId != bound) {
        throw const SessionOperationCancelled();
      }
      await _rememberDevice(
        account.userId,
        registration.configuration,
        location,
        publicKey: registration.publicKey,
        networkAttempt: attempt,
      );
      attempt.check();
      job.ipv4Fallback =
          attempt.fellBack && !registration.configuration.network.dualStack;
    }
    job.boundId = attempt.deviceId;
    job.boundEpoch = attempt.deviceEpoch;
    job.binding.complete();
    notifyListeners();
    attempt.check();

    // The two attachments are independent once WireGuard is active. The
    // stealth POST does not wait behind an AmneziaWG 202 and its polls.
    job.stealth.complete(_prepareStealthEntries(attempt));
    // At a location left out of the catalogue, only a profile that this
    // device already has is asked for again.
    if ((hasAmnezia ? silent : _listed(location.id) != null) &&
        _canAttachAmnezia &&
        _removedAmneziaAt != (job.session.lineage, location.id)) {
      _checkAmneziaRetry();
      attempt.requestIpv6 = location.supportsAmneziaIpv6 && !job.ipv4Fallback;
      try {
        await _activateAmnezia(
          account,
          attempt,
          null,
          missingDevice: false,
          job: job,
        );
      } on ApiFailure catch (error) {
        attempt.check();
        if (error.code == 'device_identity_revoked') {
          await _noteAmneziaKeyRevoked(
            job.session,
            account.userId,
            networkAttempt: attempt,
          );
        }
        _recordAmneziaRetry(error, preparation: job.session);
        rethrow;
      }
    }
    if (silent) _silentProfile = null;
  }

  Future<void> _prepareStealthEntries(IpActivationAttempt attempt) async {
    try {
      final state = _stealth;
      final target = state?.target;
      if (state == null || target == null || !_activeWireGuard(currentDevice)) {
        return;
      }
      final engine = await _stealthEngineVersion();
      attempt.check();
      if (engine == null) return;
      if (!state.availabilityAnswered) {
        await _readStealthAvailabilityOnce(state);
      }
      attempt.check();
      await state.serial(() async {
        attempt.check();
        if (!_stealthTargetCurrent(state, target)) return;
        await _readStealthCache(state, target.accountId, target.deviceId);
        attempt.check();
        if (_stealthTargetCurrent(state, target) &&
            _stealthEntriesWanted(state, target, engine, occasion: false)) {
          await _requestStealthEntries(state, target, engine);
        }
      });
    } catch (_) {
      // Stealth is optional and its refusals follow the cache contract.
    }
  }

  /// When the tap races the first registration, adopt only that job's
  /// binding. Once WireGuard is available, bound the wait for secondary
  /// profiles so a slow node cannot hold the direct connection indefinitely.
  Future<void> _joinProfilePreparation(
    IpActivationAttempt attempt,
    Location location,
  ) async {
    final job = _preparationFor(location);
    if (job == null) return;
    // Existing caches have priority over a blocked API. The initial
    // registration owns the only slot and must be shared, including by
    // an OpenVPN tap.
    final preference = protocolPreference;
    final tap = _connectionOwner!;
    Future<void> wait(Future<void> pending) async {
      tap.check();
      job.session.check();
      try {
        await tap.wait(job.session.wait(job.scope.wait(pending)));
      } on SessionOperationCancelled {
        // A fresh device list can retire the background job while this tap
        // still owns the button. Explain that change to the waiting user.
        tap.check();
        job.session.check();
        attempt.check();
        if (!job.scope.isCurrent && job.boundId != null && _deviceListKnown) {
          if (_deviceGone) {
            _tellDeviceRemoved(cancelledStart: true);
          } else if (currentDevice?.location?.id != location.id ||
              (preference == ProtocolPreference.amneziaWg &&
                  !hasAmneziaProfile)) {
            throw const _ControllerFailure('location_migration_device_changed');
          }
        }
        rethrow;
      }
    }

    if (attempt.deviceId != null &&
        await _preparedProfileAvailable(
          profile!.userId,
          location,
          preference,
        ) &&
        !job.ipv4Fallback) {
      attempt.check();
      // Only a first WireGuard profile can still lack a sibling.
      if (!job.firstWireGuard) return;
      final ready = switch (preference) {
        ProtocolPreference.stealth => await _stealthCacheProposable(),
        // A pre-existing AmneziaWG slot can start during a blocked
        // registration. A new binding waits for both optional preparations.
        ProtocolPreference.automatic =>
          !job.binding.isCompleted &&
              await _preparedProfileAvailable(
                profile!.userId,
                location,
                ProtocolPreference.amneziaWg,
              ),
        _ => true,
      };
      if (ready) {
        attempt.check();
        return;
      }
    }
    if (attempt.deviceId == null || !job.binding.isCompleted) {
      await wait(job.binding.future);
      if (attempt.deviceId == null &&
          job.boundId != null &&
          job.boundId == currentDeviceId &&
          job.boundEpoch == _deviceEpoch) {
        attempt.deviceId = job.boundId;
        attempt.deviceEpoch = _deviceEpoch;
      }
    }
    attempt.check();
    final failure = job.bindingFailure;
    if (failure != null &&
        (failure is! _EnrollmentRefusal || failure.remaining > Duration.zero)) {
      throw failure;
    }
    if (preference != ProtocolPreference.openVpn &&
        preference != ProtocolPreference.wireGuard) {
      final duration = preference == ProtocolPreference.amneziaWg
          ? const Duration(seconds: 30)
          : const Duration(seconds: 10);
      await wait(job.completedFor(preference)).timeout(
        duration,
        onTimeout: () {
          if (preference == ProtocolPreference.amneziaWg) {
            throw const _ControllerFailure('amneziawg_activating');
          }
        },
      );
      attempt.check();
    }
    // The attachment may have returned an existing dual-stack profile.
    if (job.ipv4Fallback &&
        job.boundId == attempt.deviceId &&
        job.boundEpoch == attempt.deviceEpoch &&
        !(preference == ProtocolPreference.amneziaWg && job.amneziaDualStack)) {
      attempt.fellBack = true;
      attempt.requestIpv6 = false;
    }
  }

  Future<bool> _preparedProfileAvailable(
    String accountId,
    Location location,
    ProtocolPreference preference,
  ) async {
    final gateway = _preparedGateway;
    final id = currentDeviceId;
    if (gateway == null ||
        id == null ||
        preference == ProtocolPreference.openVpn ||
        isLocationMigrationLocked ||
        (_deviceListKnown && currentDevice?.location?.id != location.id)) {
      return false;
    }
    Future<bool> has(bool amnezia) async {
      if (amnezia &&
          (!_canUseAmneziaAt(_listed(location.id) ?? location) ||
              _amneziaKeyRevoked)) {
        return false;
      }
      if (_deviceListKnown &&
          !(amnezia ? hasAmneziaProfile : _activeWireGuard(currentDevice))) {
        return false;
      }
      return await _safe<bool>(
            gateway.hasCachedProfile(
              accountId: accountId,
              deviceId: id,
              locationId: location.id,
              amnezia: amnezia,
            ),
          ) ??
          false;
    }

    if (preference == ProtocolPreference.amneziaWg) return has(true);
    if (await has(false)) return true;
    return preference == ProtocolPreference.automatic && await has(true);
  }

  static const Duration _settleWait = Duration(seconds: 4);

  /// Settles what a prepared start would take for granted: where the device is
  /// and, after a start without an answer, the profile itself. An API out of
  /// reach or too slow leaves the prepared profile as it was.
  Future<void> _settlePreparedProfile(
    String device,
    Location location,
    IpActivationAttempt attempt,
  ) async {
    Future<void> settle() async {
      if (_devicesDoubtful) {
        try {
          await _refreshDevicesForConnection();
        } on ApiFailure catch (error) {
          if (error.statusCode == 401) rethrow;
          return;
        }
        attempt.check();
      }
      if (_silentProfile == (device, location.id)) {
        // Allowed beside this connection, as after its own registration.
        _prepareProfilesInBackground(afterRegistration: true);
        await _profilePreparation?.completedFor(protocolPreference);
      }
    }

    await settle().timeout(_settleWait, onTimeout: () {});
    attempt.check();
  }

  // A read during permission, binding or preparation can supersede the
  // original device row. Recheck just before a start, without a new request.
  VpnDevice? _checkStartTarget(Location location) {
    _checkLocationChoice();
    _checkVpnAccess();
    if (!_deviceListKnown) return null;
    final row = currentDevice;
    if (row == null) {
      _tellDeviceRemoved(cancelledStart: true);
      throw const SessionOperationCancelled();
    }
    if (row.location?.id != location.id) {
      throw const _ControllerFailure('location_migration_device_changed');
    }
    return row;
  }

  /// A valid prepared start does not depend on the API. Only missing or
  /// expired entries may need a refresh. Android validates the session,
  /// binding, location, key fingerprint and stealth expiry again at use time.
  Future<bool> _connectPrepared(
    UserProfile account,
    Location location,
    IpActivationAttempt attempt,
  ) async {
    final preference = protocolPreference;
    Future<bool> available() =>
        _preparedProfileAvailable(account.userId, location, preference);
    final initialDevice = currentDevice;
    var ready = await available();
    attempt.check();
    if (!ready) return false;
    final device = currentDeviceId!;
    if (_devicesDoubtful || _silentProfile == (device, location.id)) {
      await _settlePreparedProfile(device, location, attempt);
      ready = await available();
      attempt.check();
      if (!ready) return false;
      // Nothing prepares a location without WireGuard: with an API that
      // answers, the ordinary connection asks for its profile again.
      if (!_devicesDoubtful &&
          _silentProfile == (device, location.id) &&
          !location.supports(VpnProtocol.wireGuard)) {
        _silentProfile = null;
        return false;
      }
    }
    if (preference == ProtocolPreference.stealth ||
        preference == ProtocolPreference.automatic) {
      final state = _stealthStateForSession();
      if (state != null && _stealthGateway != null) {
        await _readStealthCache(state, account.userId, device);
        attempt.check();
        if (state.loginRequired ||
            stealthUpdateRequired ||
            state.refusedDevices.contains(device)) {
          await _discardBlockedEntries(state);
          attempt.check();
        }
        if (state.target?.locationId != location.id ||
            state.target?.deviceId != device) {
          state.target = _cachedStealthTarget(
            account.userId,
            device,
            location.id,
          );
        }
        final target = state.target;
        if (preference == ProtocolPreference.automatic &&
            target != null &&
            !_stealthCacheServes(state, target) &&
            !stealthRefused &&
            (state.availabilityAnswered || !_preparationRetryRequired)) {
          // A connection is the next allowed occasion after a 409. Bound
          // the wait for new entries if the API is currently blocked.
          state.unavailableDevices.remove(device);
          await _prepareStealthEntries(
            attempt,
          ).timeout(VpnStealth._stealthConnectionWait, onTimeout: () {});
          attempt.check();
        }
      }
      if (preference == ProtocolPreference.stealth) {
        final target = state?.target;
        if (state == null ||
            target == null ||
            target.locationId != location.id) {
          return false;
        }
        if (!_stealthCacheServes(state, target) || !stealthProposable) {
          await _stealthTransport(target: target, check: attempt.check);
          attempt.check();
        }
      }
    }
    await _stopActiveTunnelBeforeChange();
    attempt.check();
    await _requestVpnPermission(attempt.check);
    attempt.check();
    if (_discardWithdrawnAmnezia(account.userId, device, location)
        case final discard?) {
      await discard;
      attempt.check();
    }
    final row = _checkStartTarget(location);
    if (row != null) {
      final wireGuard = _activeWireGuard(row);
      final amnezia = _hasAmnezia(row) && _canAttachAmnezia;
      final compatible = switch (preference) {
        ProtocolPreference.amneziaWg => amnezia,
        ProtocolPreference.automatic =>
          (wireGuard || amnezia) &&
              (!_activeWireGuard(initialDevice) || wireGuard) &&
              (!_hasAmnezia(initialDevice) || _hasAmnezia(row)),
        _ => wireGuard,
      };
      if (!compatible) {
        throw const _ControllerFailure('location_migration_device_changed');
      }
    }
    _showIpv4Fallback(attempt, dualStack: false);
    try {
      await _preparedGateway!.connectPreparedProfile(
        accountId: account.userId,
        deviceId: device,
        locationId: location.id,
        preference: preference,
      );
    } on NativeVpnException catch (error) {
      attempt.check();
      if (error.code == 'cached_profile_unavailable') return false;
      if (error.code.endsWith('_handshake_timeout')) {
        // A blocked network looks the same as a device removed elsewhere or a
        // node that changed.
        _doubtDevices();
        _silentProfile = (device, location.id);
      }
      rethrow;
    }
    attempt.check();
    _silentProfile = null;
    return true;
  }

  // The native automatic plan also reads the secondary cache. Retire only
  // an explicitly incompatible slot, keeping off-catalogue profiles usable.
  Future<void>? _discardWithdrawnAmnezia(
    String accountId,
    String deviceId,
    Location location,
  ) {
    if (protocolPreference == ProtocolPreference.automatic &&
        _listed(location.id)?.supports(VpnProtocol.amneziaWg) == false) {
      return _preparedGateway!.discardPreparedProfile(
        accountId: accountId,
        deviceId: deviceId,
        locationId: location.id,
        amnezia: true,
      );
    }
    return null;
  }
}
