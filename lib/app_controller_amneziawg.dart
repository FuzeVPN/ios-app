part of 'app_controller.dart';

bool _hasAmnezia(VpnDevice? device) =>
    device?.profiles.any(
      (profile) =>
          profile.protocol == VpnProtocol.amneziaWg &&
          profile.status == 'active',
    ) ??
    false;

extension VpnAmneziaWg on VpnAppController {
  /// The catalogue row of the selected location, or what is known of it once
  /// the catalogue leaves it out: the server then answers for itself.
  Location? get _amneziaLocation =>
      _listed(selectedLocation?.id) ?? selectedLocation;

  bool get amneziaProposable =>
      _api is AmneziaApiRepository &&
      _tunnel is AmneziaNativeGateway &&
      (_amneziaLocation?.supports(VpnProtocol.amneziaWg) ?? false);

  bool get hasAmneziaProfile => _hasAmnezia(currentDevice);

  bool get amneziaOnlyProfile =>
      hasAmneziaProfile &&
      !currentDevice!.profiles.any(
        (profile) =>
            profile.protocol != VpnProtocol.amneziaWg &&
            profile.status == 'active',
      );

  // A token renewal keeps the lineage. A new sign-in, even with the same
  // account, never inherits an earlier confirmation dialog.
  bool get _amneziaKeyRevoked =>
      identical(_amneziaRenewalLineage, _sessionOperation.lineage);

  bool get amneziaRenewalRequired =>
      selectedProtocol == VpnProtocol.amneziaWg && _amneziaKeyRevoked;

  bool get canRevokeAmneziaProfile =>
      isSignedIn &&
      _sessionOperation.isCurrent &&
      canSelectProtocol &&
      _noTunnelRunning &&
      hasAmneziaProfile &&
      _api is AmneziaApiRepository &&
      _tunnel is AmneziaNativeGateway;

  Future<bool> revokeAmneziaProfile() async {
    if (!canRevokeAmneziaProfile) return false;
    return _revokeDeviceById(currentDeviceId!, amneziaOnly: true);
  }

  /// Called only after the user has confirmed replacement of a revoked key.
  /// A 409 alone never deletes a key or any other profile on this device.
  Future<void> confirmAmneziaRenewal() async {
    if (!amneziaRenewalRequired ||
        !amneziaProposable ||
        !canSelectProtocol ||
        !isSignedIn ||
        !_noTunnelRunning) {
      return;
    }
    final userId = profile!.userId;
    final deviceId = currentDeviceId;
    final target = _identityScope(deviceId);
    final operation = _sessionOperation;
    final location = selectedLocation?.id;
    final owner = _IdentityMutation();
    _identityMutation = owner;
    notifyListeners();
    try {
      target.check();
      // The server might have removed the logical device along with its last
      // profile. Preserve a surviving WireGuard or OpenVPN binding.
      final devices = deviceId == null
          ? null
          : await _refreshDevicesForConnection();
      target.check();
      if (location != selectedLocation?.id || !amneziaRenewalRequired) return;
      // Without its device, every key of this account is refused alike. With
      // no device stored, the refused key was the first one presented.
      final removed = devices == null
          ? _registersBeforeAmnezia(selectedLocation)
          : _deviceFromSnapshot(devices, deviceId) == null;
      if (removed) {
        await _tunnel.clearAccountIdentity(
          accountId: userId,
          expectedDeviceId: deviceId,
        );
      } else {
        await (_tunnel as AmneziaNativeGateway).clearAmneziaIdentity(
          accountId: userId,
          deviceId: deviceId,
        );
      }
      target.check();
      if (deviceId != null && removed) {
        await _sessionWrite(
          operation,
          () => _sessionStore.clearLocationMigration(
            userId: userId,
            deviceId: deviceId,
          ),
          identityContext: target,
        );
        target.check();
        await _sessionWrite(
          operation,
          () => _sessionStore.clearCurrentDeviceId(userId: userId),
          identityContext: target,
        );
        target.check();
        currentDeviceId = null;
      }
      _amneziaRenewalLineage = null;
      if (location != selectedLocation?.id ||
          !identical(owner, _identityMutation)) {
        return;
      }
      _identityMutation = null;
      await connect();
    } on SessionOperationCancelled {
      return;
    } on ApiFailure catch (error) {
      if (target.isCurrent) {
        try {
          await _handleSessionFailure(error, operation, owner: owner);
          if (target.isCurrent) _setApiFailureNotice(error);
        } on SessionOperationCancelled {
          return;
        }
      }
    } catch (_) {
      if (target.isCurrent) {
        notice = _controllerNotice(
          'identity_renewal_unexpected',
          diagnosticCode: 'APP-IDENTITY · identity_renewal_unexpected',
        );
      }
    } finally {
      if (identical(_identityMutation, owner)) {
        _identityMutation = null;
        if (operation.isCurrent) notifyListeners();
      }
    }
  }

  /// The server has reserved the slot already, including on 202. Publish
  /// metadata only: no endpoint, keys, parameters or IP configuration.
  void _updateProfiles(
    String deviceId,
    Location? location,
    List<VpnProfile> profiles,
  ) {
    final previous = _deviceFromSnapshot(deviceList, deviceId);
    final updated = VpnDevice(
      deviceId: deviceId,
      name: previous?.name ?? PlatformFeatures.deviceName,
      createdAt: previous?.createdAt,
      location: location ?? previous?.location,
      profiles: List.unmodifiable(profiles),
    );
    // Older GET requests must not erase the just-confirmed mutation.
    _devicesRefreshGeneration++;
    isLoadingDevices = false;
    deviceList = DeviceList(
      limit: deviceList.limit,
      devices: List.unmodifiable([
        for (final item in deviceList.devices)
          item.deviceId == deviceId ? updated : item,
        if (previous == null) updated,
      ]),
    );
  }

  /// The API ties an AmneziaWG profile to its node and refuses to move a
  /// device that carries one (409 device_location_locked); it has no
  /// migration for that profile. A move to another location therefore
  /// releases the profile itself, with no action asked of the user: the
  /// tunnel is stopped, the API revokes the profile and its key is erased.
  /// The preparation that follows the move attaches a new one at the new
  /// node. Whether the device remains: false when that profile was its only
  /// one, which the API removes with it; the connection then registers this
  /// device again at the new location.
  Future<bool> _releaseAmneziaForMove(
    _MigrationContext context,
    UserProfile activeProfile,
    VpnDevice device,
    IpActivationAttempt networkAttempt,
  ) async {
    final String deviceId = device.deviceId;
    final bool lastProfile = !device.profiles.any(
      (profile) =>
          profile.protocol != VpnProtocol.amneziaWg &&
          profile.status == 'active',
    );
    void checkRelease() {
      context.check();
      networkAttempt.check();
      _checkP2pChoice();
    }

    checkRelease();
    _cancelProfilePreparation();
    await _stopActiveTunnelBeforeChange();
    checkRelease();
    // As the tunnel stops, Android destroys the sockets of the VPN's network,
    // and for a moment a new connection still leaves by it: the first request
    // after the stop can die before it reaches the API, which left the user
    // disconnected (VM campaign of 14/12, D3). The release is idempotent: it
    // is sent again once the network has settled. A profile the API no
    // longer knows was released by an attempt whose answer was lost.
    const pauses = VpnAppController._resendPauses;
    await _markAmneziaRelease(
      context.session,
      activeProfile.userId,
      migrationContext: context,
      networkAttempt: networkAttempt,
    );
    checkRelease();
    for (var sent = 0; ; sent++) {
      try {
        await _changingDevice(
          () => _authorizedLocationMutation(
            (access) => (_api as AmneziaApiRepository).revokeAmneziaProfile(
              token: access,
              deviceId: deviceId,
            ),
            check: checkRelease,
          ),
        );
        break;
      } on ApiNetworkException catch (error) {
        context.check();
        networkAttempt.check();
        if (sent == pauses.length ||
            error.code == 'network_timeout' ||
            error.stage == 'client') {
          rethrow;
        }
        await _migrationDelay(pauses[sent]);
      } on ApiFailure catch (error) {
        context.check();
        networkAttempt.check();
        if (sent == 0 || error.statusCode != 404) rethrow;
        break;
      }
    }
    context.check();
    networkAttempt.check();
    if (lastProfile) {
      await _replaceRevokedLocalIdentity(
        activeProfile.userId,
        migrationContext: context,
        networkAttempt: networkAttempt,
      );
      return false;
    }
    await (_tunnel as AmneziaNativeGateway).clearAmneziaIdentity(
      accountId: activeProfile.userId,
      deviceId: deviceId,
    );
    context.check();
    networkAttempt.check();
    _removeAmneziaMetadata(deviceId);
    return true;
  }

  AmneziaIdentityStore? get _amneziaIdentityStore {
    final store = _sessionStore;
    return store is AmneziaIdentityStore ? store as AmneziaIdentityStore : null;
  }

  /// Written before the API is asked to revoke the AmneziaWG profile, or once
  /// it refused the key of a device without that profile, and erased with the
  /// key. The next launch would otherwise present that revoked key again
  /// ([_settleAmneziaRelease]).
  Future<void> _markAmneziaRelease(
    SessionOperation operation,
    String userId, {
    _MigrationContext? migrationContext,
    _IdentityOperation? identityContext,
    IpActivationAttempt? networkAttempt,
  }) async {
    final store = _amneziaIdentityStore;
    if (store == null) return;
    await _sessionWrite(
      operation,
      () => store.writeAmneziaRelease(userId: userId, pending: true),
      migrationContext: migrationContext,
      identityContext: identityContext,
      networkAttempt: networkAttempt,
    );
  }

  /// The API refused the AmneziaWG key for good: this session asks before it
  /// is replaced. A device without that profile, often registered again just
  /// now, has nothing left with that key: unless its replacement is confirmed
  /// before, the next launch erases it.
  Future<void> _noteAmneziaKeyRevoked(
    SessionOperation operation,
    String userId, {
    _MigrationContext? migrationContext,
    required IpActivationAttempt networkAttempt,
  }) async {
    _amneziaRenewalLineage = operation.lineage;
    if (currentDevice == null || hasAmneziaProfile) return;
    await _markAmneziaRelease(
      operation,
      userId,
      migrationContext: migrationContext,
      networkAttempt: networkAttempt,
    );
  }

  /// A release was sent and its key never erased: only the device list tells
  /// whether the API processed it. A connection has just read that list.
  Future<void> _settleAmneziaRelease(
    String userId, {
    required SessionOperation? preparation,
    required void Function() check,
  }) async {
    final store = _amneziaIdentityStore;
    if (store == null || !await store.readAmneziaRelease(userId: userId)) {
      return;
    }
    check();
    if (preparation != null) {
      // Erasing the key would stop a tunnel nobody asked to stop.
      if (!_noTunnelRunning && tunnelState.protocol == VpnProtocol.amneziaWg) {
        throw const SessionOperationCancelled();
      }
      await _refreshDevicesForConnection();
      check();
      if (currentDevice == null) throw const SessionOperationCancelled();
    }
    if (hasAmneziaProfile) {
      await _sessionWrite(
        _sessionOperation,
        () => store.writeAmneziaRelease(userId: userId, pending: false),
      );
    } else {
      await (_tunnel as AmneziaNativeGateway).clearAmneziaIdentity(
        accountId: userId,
        deviceId: currentDeviceId,
      );
    }
  }

  /// [amneziaKey]: the key this device was or is about to be enrolled with.
  /// Native code erases any other one with the device being replaced.
  Future<void> _writeCurrentDevice(
    String userId,
    String deviceId,
    String? amneziaKey,
  ) {
    final store = _amneziaIdentityStore;
    return store == null || amneziaKey == null
        ? _sessionStore.writeCurrentDeviceId(userId: userId, deviceId: deviceId)
        : store.writeAmneziaDeviceId(
            userId: userId,
            deviceId: deviceId,
            publicKey: amneziaKey,
          );
  }

  bool _registersBeforeAmnezia(Location? location) =>
      location?.supports(VpnProtocol.wireGuard) ?? false;

  void _removeAmneziaMetadata(String deviceId) {
    final device = currentDevice;
    if (device == null || device.deviceId != deviceId) return;
    _updateProfiles(deviceId, device.location, [
      for (final profile in device.profiles)
        if (profile.protocol != VpnProtocol.amneziaWg) profile,
    ]);
  }

  Future<({DeviceConfiguration configuration, String publicKey})>
  _wireGuardConfiguration(
    IpActivationAttempt attempt,
    VpnDevice? amneziaDevice,
    String publicKey,
    Location location, {
    bool renewRevokedKey = true,
    bool mayGiveUpIpv6 = true,
    String? removedDeviceId,
  }) async {
    final registration = _tunnel;
    if (amneziaDevice == null &&
        attempt.deviceId == null &&
        registration is WireGuardRegistrationGateway) {
      // The response can be lost, including during background preparation.
      // Commit the intended location under this key before any request.
      attempt.check();
      final account = profile!.userId;
      await _sessionWrite(
        _sessionOperation,
        () => (registration as WireGuardRegistrationGateway)
            .rememberWireGuardRegistration(
              accountId: account,
              publicKey: publicKey,
              location: location,
            ),
        networkAttempt: attempt,
      );
      attempt.check();
      _firstRegistration = (
        at: location,
        generation: _locationSelectionGeneration,
      );
    }
    final ipv4Api = mayGiveUpIpv6 && _api is Ipv4EnrollmentRepository
        ? _api as Ipv4EnrollmentRepository
        : null;
    // [ipv4Only]: through [ipv4Api], once the API refused IPv6 there.
    Future<DeviceConfiguration> send(
      String key, {
      bool ipv6 = false,
      bool ipv4Only = false,
    }) => _authorizedLocationMutation((access) {
      if (amneziaDevice != null) {
        if (_api is! AmneziaApiRepository) {
          throw const _ControllerFailure('protocol_unavailable_at_location');
        }
        return ipv4Only
            ? ipv4Api!.attachIpv4WireGuardProfile(
                token: access,
                deviceId: amneziaDevice.deviceId,
                publicKey: key,
              )
            : (_api as AmneziaApiRepository).attachWireGuardProfile(
                token: access,
                deviceId: amneziaDevice.deviceId,
                publicKey: key,
                requestIpv6: ipv6,
              );
      }
      Future<DeviceConfiguration> register() => ipv4Only
          ? ipv4Api!.registerIpv4Device(
              token: access,
              name: PlatformFeatures.deviceName,
              publicKey: key,
              locationId: location.id,
            )
          : _api.registerDevice(
              token: access,
              name: PlatformFeatures.deviceName,
              publicKey: key,
              locationId: location.id,
              requestIpv6: ipv6,
            );
      return currentDevice?.location?.id == location.id
          ? register()
          : _changingDevice(register);
    }, check: attempt.check);
    Future<DeviceConfiguration> request(String key) => attempt.request(
      (ipv6) => send(key, ipv6: ipv6),
      sendIpv4: ipv4Api == null ? null : () => send(key, ipv4Only: true),
    );
    late final DeviceConfiguration configuration;
    Future<DeviceConfiguration> enroll() => amneziaDevice == null
        ? _registeringDevice(() => request(publicKey))
        : request(publicKey);
    try {
      configuration = await enroll();
    } on ApiFailure catch (error) {
      attempt.check();
      final holder = amneziaDevice?.deviceId ?? removedDeviceId;
      if (!renewRevokedKey ||
          holder == null ||
          error.statusCode != 409 ||
          error.code != 'device_identity_revoked' ||
          _tunnel is! AmneziaNativeGateway) {
        rethrow;
      }
      // Only the WireGuard key was rejected. Native code checks the account,
      // device and previous public key before changing that slot.
      final replacement = await (_tunnel as AmneziaNativeGateway)
          .renewRevokedWireGuardKey(
            accountId: profile!.userId,
            deviceId: holder,
            publicKey: publicKey,
          );
      attempt.check();
      if (replacement.isEmpty || replacement == publicKey) {
        throw const NativeVpnException('key_generation_failed');
      }
      // A second refusal propagates without replacing the device or its
      // AmneziaWG identity, even when the account is at quota.
      publicKey = replacement;
      configuration = await enroll();
    }
    attempt.check();
    if (amneziaDevice != null) {
      if (configuration.deviceId != amneziaDevice.deviceId) {
        throw const _ControllerFailure('location_migration_device_changed');
      }
      if (!amneziaDevice.profiles.any(
        (item) =>
            item.protocol == VpnProtocol.wireGuard && item.status == 'active',
      )) {
        _updateProfiles(amneziaDevice.deviceId, location, [
          for (final item in amneziaDevice.profiles)
            if (item.protocol != VpnProtocol.wireGuard) item,
          const VpnProfile(protocol: VpnProtocol.wireGuard, status: 'active'),
        ]);
      }
    }
    return (configuration: configuration, publicKey: publicKey);
  }

  /// Registers this device with its WireGuard key, the first one a manual
  /// AmneziaWG connection presents where both are offered: the API knows it
  /// when the answer to an earlier registration was lost, so that no second
  /// device takes another place. AmneziaWG is then attached to that device.
  Future<String> _registerBeforeAmnezia(
    UserProfile account,
    IpActivationAttempt attempt,
    _MigrationContext? migration,
    Location location,
    String amneziaKey,
  ) async {
    final publicKey = await _tunnel.getOrCreateWireGuardPublicKey(
      accountId: account.userId,
    );
    attempt.check();
    final amneziaIpv6 = attempt.requestIpv6;
    attempt.requestIpv6 = location.supportsIpv6;
    final registration = await _wireGuardConfiguration(
      attempt,
      null,
      publicKey,
      location,
      // The key of a device removed from the account is renewed here, without
      // the confirmation kept for the AmneziaWG key.
      removedDeviceId: currentDeviceId,
    );
    // The location just refused IPv6: asking for it again would fail alike.
    attempt.requestIpv6 = amneziaIpv6 && !attempt.fellBack;
    await _rememberDevice(
      account.userId,
      registration.configuration,
      location,
      publicKey: registration.publicKey,
      networkAttempt: attempt,
      migrationContext: migration,
      amneziaKey: amneziaKey,
    );
    return registration.configuration.deviceId;
  }

  /// The same enrolment, validation and 202 polling for a manual connection
  /// and for a background attachment. Only the former may create a device.
  Future<void> _activateAmnezia(
    UserProfile account,
    IpActivationAttempt attempt,
    _MigrationContext? migration, {
    required bool missingDevice,
    bool registersFirst = false,
    SessionOperation? preparation,
  }) async {
    final operation = _sessionOperation;
    final gateway = _tunnel as AmneziaNativeGateway;
    final api = _api as AmneziaApiRepository;
    // Only the successful, complete device listing of this attempt may
    // supersede a stored binding. An API error never reaches this method.
    // Re-present the same native key after a remote removal: a revoked
    // identity still needs confirmation before any replacement.
    var bound = missingDevice && currentDevice == null ? null : currentDeviceId;
    if (preparation != null && bound == null) {
      throw const SessionOperationCancelled();
    }
    final location = _amneziaLocation;
    if (location == null || !location.supports(VpnProtocol.amneziaWg)) {
      throw const _ControllerFailure('protocol_unavailable_at_location');
    }
    void check() {
      preparation?.check();
      operation.check();
      attempt.check();
      migration?.check();
      if (_amneziaKeyRevoked) throw const SessionOperationCancelled();
      if (!_sessionLive(_session!)) {
        throw const ApiException(statusCode: 401, errorCode: 'unauthorized');
      }
    }

    check();
    await _settleAmneziaRelease(
      account.userId,
      preparation: preparation,
      check: check,
    );
    check();
    final key = await gateway.getOrCreateAmneziaPublicKey(
      accountId: account.userId,
    );
    check();
    // Also the move of a device to this location, when nothing else holds it
    // where it is.
    if (registersFirst ||
        (bound == null && _registersBeforeAmnezia(location))) {
      bound = await _registerBeforeAmnezia(
        account,
        attempt,
        migration,
        location,
        key,
      );
      check();
    }
    final device = bound;
    var requireDual = attempt.requestIpv6;
    Future<AmneziaProfile> read(String id) => _authorized((token) {
      check();
      return api.getAmneziaProfile(token: token, deviceId: id);
    });

    AmneziaProfile result;
    try {
      result = await _authorizedLocationMutation((token) {
        return device == null
            ? _registeringDevice(
                () => api.createAmneziaDevice(
                  token: token,
                  name: PlatformFeatures.deviceName,
                  locationId: location.id,
                  publicKey: key,
                  requestIpv6: requireDual,
                ),
              )
            : api.attachAmneziaProfile(
                token: token,
                deviceId: device,
                publicKey: key,
                requestIpv6: requireDual,
              );
      }, check: check);
    } on ApiFailure catch (error) {
      check();
      if (device == null ||
          error.statusCode != 409 ||
          error.code != 'amneziawg_ipv6_profile_locked') {
        rethrow;
      }
      requireDual = true;
      result = await read(device);
    }
    check();
    final id = device ?? result.deviceId;
    void validate() {
      if (result.deviceId != id ||
          result.locationId != location.id ||
          (result.isReady && requireDual && !result.dualStack)) {
        throw const _ControllerFailure('amneziawg_configuration_invalid');
      }
    }

    validate();
    _guestRefusal = null;
    currentDeviceId = id;
    attempt.deviceId = id;
    attempt.deviceEpoch = _deviceEpoch;
    _updateProfiles(id, location, [
      for (final item in currentDevice?.profiles ?? const <VpnProfile>[])
        if (item.protocol != VpnProtocol.amneziaWg) item,
      const VpnProfile(protocol: VpnProtocol.amneziaWg, status: 'active'),
    ]);
    if (preparation == null) {
      await _sessionWrite(
        operation,
        () => _writeCurrentDevice(account.userId, id, key),
        migrationContext: migration,
        networkAttempt: attempt,
      );
      check();
    }
    if (!result.isReady) {
      final wait = preparation ?? SessionOperation();
      if (preparation == null) _amneziaActivation = wait;
      notifyListeners();
      for (var poll = 0; !result.isReady; poll++) {
        check();
        if (poll >= _migrationMaxPollAttempts) {
          throw const _ControllerFailure('amneziawg_activating');
        }
        final seconds = (result.retryAfterSeconds ?? 2).clamp(
          1,
          ApiRetryAfter.maximumSeconds,
        );
        await operation.wait(
          wait.wait(_migrationDelay(Duration(seconds: seconds))),
        );
        check();
        result = await _readThroughFailures(
          () => read(id),
          wait: (pending) => operation.wait(wait.wait(pending)),
          check: check,
        );
        check();
        validate();
      }
    }
    final prepared = _preparedGateway;
    if (prepared != null) {
      await _sessionWrite(
        operation,
        () => prepared.cacheAmneziaProfile(
          accountId: account.userId,
          profile: result,
          location: location,
          publicKey: key,
        ),
        migrationContext: migration,
        networkAttempt: attempt,
      );
      check();
    }
    if (preparation != null) return;
    await _settleVerificationReminder(
      operation,
      account.userId,
      migrationContext: migration,
      networkAttempt: attempt,
    );
    check();
    _showIpv4Fallback(attempt, dualStack: result.dualStack);
    _checkP2pChoice();
    await gateway.connectAmneziaWg(
      accountId: account.userId,
      profile: result,
      location: location,
    );
  }

  void _checkAmneziaRetry() {
    final retry = _amneziaRetry;
    if (retry != null &&
        identical(retry.lineage, _sessionOperation.lineage) &&
        retry.deadline.isAfter(DateTime.now())) {
      throw retry.error;
    }
    _amneziaRetry = null;
  }

  AppNotice _amneziaNotice(String key) =>
      AppNotice(titleKey: 'connection.protocol', messageKey: key);

  void _explainAmneziaFailure(ApiFailure failure, {required bool amnezia}) {
    final shown = notice;
    if (shown == null) return;
    if (failure.code == 'device_limit') {
      notice = AppNotice(
        titleKey: 'devices.used',
        messageKey: shown.messageKey,
        arguments: {
          ...shown.arguments,
          'count': deviceList.devices.length,
          'limit': deviceList.limit,
        },
        diagnosticCode: shown.diagnosticCode,
      );
      return;
    }
    if (failure is ApiException && failure.statusCode == 500) {
      notice = AppNotice(
        titleKey: shown.titleKey,
        messageKey: shown.messageKey,
        arguments: shown.arguments,
        diagnosticCode: shown.diagnosticCode,
        requestId: failure.requestId,
      );
      return;
    }
    final seconds = failure.retryAfterSeconds;
    if (amnezia &&
        (failure.statusCode == 429 || failure.statusCode == 503) &&
        seconds != null &&
        seconds > 0) {
      if (!identical(_amneziaRetry?.error, failure)) {
        _amneziaRetry = (
          lineage: _sessionOperation.lineage,
          deadline: DateTime.now().add(Duration(seconds: seconds)),
          error: failure,
        );
      }
      final remaining = _amneziaRetry!.deadline.difference(DateTime.now());
      notice = AppNotice(
        titleKey: shown.titleKey,
        messageKey: 'notice.retryAfter',
        arguments: {
          ...shown.arguments,
          'seconds': max(1, (remaining.inMilliseconds + 999) ~/ 1000),
        },
        diagnosticCode: shown.diagnosticCode,
      );
      return;
    }
    final key = switch (failure.code) {
      'amneziawg_profile_exists' => 'connection.amneziaConflict',
      'device_exists' when amnezia => 'connection.amneziaConflict',
      'device_identity_revoked' when amnezia => 'connection.renewAmneziaBody',
      _ => null,
    };
    if (key == null) return;
    notice = AppNotice(
      titleKey: shown.titleKey,
      messageKey: key,
      arguments: shown.arguments,
      diagnosticCode: shown.diagnosticCode,
    );
  }
}
