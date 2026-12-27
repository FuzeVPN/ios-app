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
  late final Future<void> done;
  bool firstWireGuard;
  String? boundId;
  int? boundEpoch;
}

bool _activeWireGuard(VpnDevice? device) =>
    device?.profiles.any(
      (profile) =>
          profile.protocol == VpnProtocol.wireGuard &&
          profile.status == 'active',
    ) ??
    false;

extension _PreparedProfiles on VpnAppController {
  PreparedVpnGateway? get _preparedGateway =>
      _tunnel is PreparedVpnGateway ? _tunnel as PreparedVpnGateway : null;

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
    _devicesRefreshGeneration++;
    isLoadingDevices = false;
  }

  /// The API removed [deviceId]: the list drops it at once, and one already
  /// asked for, which may still hold it, is not used.
  void _removeFromDevices(String deviceId) {
    _devicesRefreshGeneration++;
    isLoadingDevices = false;
    deviceList = DeviceList(
      limit: deviceList.limit,
      devices: List<VpnDevice>.unmodifiable([
        for (final device in deviceList.devices)
          if (device.deviceId != deviceId) device,
      ]),
    );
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
  void _tellDeviceRemoved() {
    if (!_deviceGone || isIdentityBusy) return;
    final guest = profile?.isGuest == true;
    if (guest) _noteGuestRefusal('guest.deviceRemoved');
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
  void _prepareProfilesInBackground({bool afterRegistration = false}) {
    final gateway = _preparedGateway;
    final operation = _sessionOperation;
    final account = profile;
    final listed = _listed(selectedLocation?.id);
    final location = listed ?? (_keepsLocation ? selectedLocation : null);
    if (gateway == null ||
        _api is! AmneziaApiRepository ||
        _disposed ||
        !operation.isCurrent ||
        _preparationRetryRequired ||
        !isSignedIn ||
        account == null ||
        !account.canUseVpn ||
        _unconfirmedAddress(account) ||
        !_sessionLive(_session!) ||
        !_deviceListKnown ||
        location == null ||
        !(listed?.supports(VpnProtocol.wireGuard) ?? true) ||
        identical(_deviceRemovedIn, operation.lineage) ||
        (!afterRegistration && (isIdentityBusy || isChangingLocation)) ||
        isDisconnecting ||
        isLocationMigrationLocked ||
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
    final pending = _firstRegistrationLocation;
    if (pending != null && pending.id != location.id) return;
    final running = _profilePreparation;
    if (running?.session == operation && running?.locationId == location.id) {
      return;
    }
    _cancelProfilePreparation();
    final device = currentDevice;
    if (currentDeviceId == null &&
        deviceList.devices.length >= deviceList.limit) {
      return;
    }
    final job = _ProfilePreparation(operation, location.id, afterRegistration);
    _profilePreparation = job;
    final identity = _identityOf(_session);
    final attempt = IpActivationAttempt(
      deviceId: currentDeviceId,
      deviceEpoch: _deviceEpoch,
      matches: (attempt) =>
          !_disposed &&
          operation.isCurrent &&
          job.scope.isCurrent &&
          identical(job, _profilePreparation) &&
          _identityMutation == null &&
          !isDisconnecting &&
          !isLocationMigrationLocked &&
          selectedLocation?.id == location.id &&
          profile?.canUseVpn == true &&
          _identityIs(
            account.userId,
            identity,
            attempt.deviceId,
            attempt.deviceEpoch,
          ),
    )..requestIpv6 = location.supportsIpv6;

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
          _schedulePreparationRetry(error);
        } on SessionOperationCancelled {
          // A replacement session owns its own preparation.
        }
      } catch (_) {
        // A locked Keystore or a partial response leaves the existing cache
        // intact. The next foreground event can safely retry.
      } finally {
        if (!job.binding.isCompleted) job.binding.complete();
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
        (!unsubscribed &&
            failure is! ApiNetworkException &&
            failure.statusCode != 429 &&
            (failure.statusCode ?? 0) < 500)) {
      return;
    }
    // The right this profile shows ended since: the profile is read again.
    // Should it still show that right, the next preparation waits for the
    // delay below rather than be refused at once.
    if (unsubscribed) unawaited(refreshGuestAccount());
    final mandatory =
        unsubscribed ||
        failure.retryAfterSeconds != null ||
        failure.statusCode == 429;
    if (_preparationRetryRequired && !mandatory) return;
    final seconds =
        failure.retryAfterSeconds ??
        (unsubscribed || failure.statusCode == 429 ? 60 : 30);
    _preparationRetry?.cancel();
    _preparationRetryRequired = mandatory;
    _preparationRetry = Timer(Duration(seconds: max(1, seconds)), () {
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
    if (bound != null && device?.location?.id != location.id) {
      // A confirmed removal invalidates both slots. A different selected
      // location has to go through the explicit migration path.
      if (device == null) {
        for (final amnezia in [false, true]) {
          attempt.check();
          await gateway.discardPreparedProfile(
            accountId: account.userId,
            deviceId: bound,
            locationId: location.id,
            amnezia: amnezia,
          );
        }
        attempt.check();
        _stealth?.target = null;
        _stealth?.cache = null;
      }
      return;
    }

    Future<bool> cached(bool amnezia) async {
      final id = currentDeviceId;
      if (id == null) return false;
      final found = await gateway.hasCachedProfile(
        accountId: account.userId,
        deviceId: id,
        locationId: location.id,
        amnezia: amnezia,
      );
      attempt.check();
      if (!found) return false;
      final active = amnezia
          ? _hasAmnezia(currentDevice) &&
                amneziaProposable &&
                !_amneziaKeyRevoked
          : _activeWireGuard(currentDevice);
      if (active) return true;
      await gateway.discardPreparedProfile(
        accountId: account.userId,
        deviceId: id,
        locationId: location.id,
        amnezia: amnezia,
      );
      attempt.check();
      if (!amnezia) {
        _stealth?.target = null;
        _stealth?.cache = null;
      }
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
        previous != null &&
        previous.deviceId == bound &&
        previous.locationId == location.id;
    // Asked for again after it found no peer: the node may have another
    // address or key. It is replaced only by an answer of the API.
    final silent = bound != null && _silentProfile == (bound, location.id);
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
    }
    job.boundId = attempt.deviceId;
    job.boundEpoch = attempt.deviceEpoch;
    job.binding.complete();
    notifyListeners();
    attempt.check();

    // The two attachments are independent once WireGuard is active. The
    // stealth POST does not wait behind an AmneziaWG 202 and its polls.
    final entries = _prepareStealthEntries(attempt);
    try {
      // At a location left out of the catalogue, only a profile that this
      // device already has is asked for again.
      if ((hasAmnezia ? silent : _listed(location.id) != null) &&
          amneziaProposable &&
          !_amneziaKeyRevoked &&
          _removedAmneziaAt != (job.session.lineage, location.id)) {
        _checkAmneziaRetry();
        attempt.requestIpv6 = location.supportsAmneziaIpv6;
        try {
          await _activateAmnezia(
            account,
            attempt,
            null,
            missingDevice: false,
            preparation: job.scope,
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
          if ((error.statusCode == 429 || error.statusCode == 503) &&
              error.retryAfterSeconds != null) {
            _amneziaRetry = (
              lineage: job.session.lineage,
              deadline: DateTime.now().add(
                Duration(seconds: error.retryAfterSeconds!),
              ),
              error: error,
            );
          }
          rethrow;
        }
      }
      if (silent) _silentProfile = null;
    } finally {
      await entries;
    }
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
    final job = _profilePreparation;
    if (job == null ||
        job.session != _sessionOperation ||
        job.locationId != location.id) {
      return;
    }
    // Existing caches have priority over a blocked API. The initial
    // registration owns the only slot and must be shared, including by
    // an OpenVPN tap.
    final preference = protocolPreference;
    if (attempt.deviceId != null &&
        await _preparedProfileAvailable(
          profile!.userId,
          location,
          preference,
        )) {
      attempt.check();
      if (!job.firstWireGuard ||
          preference == ProtocolPreference.wireGuard ||
          preference == ProtocolPreference.amneziaWg ||
          (preference == ProtocolPreference.stealth &&
              await _stealthCacheProposable()) ||
          (preference == ProtocolPreference.automatic &&
              (!amneziaProposable ||
                  await _preparedProfileAvailable(
                    profile!.userId,
                    location,
                    ProtocolPreference.amneziaWg,
                  )))) {
        attempt.check();
        return;
      }
    }
    if (attempt.deviceId == null || !job.binding.isCompleted) {
      await job.session.wait(job.scope.wait(job.binding.future));
      if (attempt.deviceId == null &&
          job.boundId != null &&
          job.boundId == currentDeviceId &&
          job.boundEpoch == _deviceEpoch) {
        attempt.deviceId = job.boundId;
        attempt.deviceEpoch = _deviceEpoch;
      }
      attempt.check();
    }
    if (preference == ProtocolPreference.openVpn ||
        preference == ProtocolPreference.wireGuard) {
      return;
    }
    final duration = preference == ProtocolPreference.amneziaWg
        ? const Duration(seconds: 30)
        : const Duration(seconds: 10);
    await job.session.wait(
      job.scope.wait(
        job.done.timeout(
          duration,
          onTimeout: () {
            if (preference == ProtocolPreference.amneziaWg) {
              throw const _ControllerFailure('amneziawg_activating');
            }
          },
        ),
      ),
    );
    attempt.check();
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
      if (amnezia && (!amneziaProposable || _amneziaKeyRevoked)) return false;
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
        await _profilePreparation?.done;
      }
    }

    await settle().timeout(_settleWait, onTimeout: () {});
    attempt.check();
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
        final cachedTarget = _cachedStealthTarget(
          account.userId,
          device,
          location.id,
        );
        if (state.target?.locationId != location.id ||
            state.target?.deviceId != device) {
          state.target = cachedTarget;
        }
        final target = state.target;
        if (preference == ProtocolPreference.automatic &&
            target != null &&
            !_stealthCacheServes(state, target) &&
            state.availability?.available == true) {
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
            target.locationId != location.id ||
            !_stealthCacheServes(state, target) ||
            !stealthProposable) {
          if (target == null || target.locationId != location.id) return false;
          await _stealthTransport(target: target, check: attempt.check);
          attempt.check();
        }
      }
    }
    await _stopActiveTunnelBeforeChange();
    attempt.check();
    final granted = await ConnectionTiming.measure(
      'permission.android',
      _tunnel.requestVpnPermission,
    );
    attempt.check();
    if (!granted) throw _ControllerFailure(await _vpnPermissionRefusal());
    _checkP2pChoice();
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
}
