part of 'app_controller.dart';

extension _LocationMigrations on VpnAppController {
  void _resetMigration() {
    final _MigrationContext? previous = _migrationContext;
    previous?.invalidate();
    _migrationContext = null;
    _heldMigrationFollow = null;
    if (previous?.connectionOwner != null &&
        identical(previous!.connectionOwner, _connectionOwner)) {
      _releaseConnectionWork();
    }
  }

  _MigrationContext _migrationScope() {
    _sessionOperation.check();
    final String? userId = profile?.userId;
    final _SessionIdentity? identity = _identityOf(_session);
    if (userId == null || identity == null) {
      throw const SessionOperationCancelled();
    }
    final _MigrationContext? existing = _migrationContext;
    if (existing != null && existing.isCurrent) return existing;
    _resetMigration();
    final String? deviceId = currentDeviceId;
    final int deviceEpoch = _deviceEpoch;
    final SessionOperation session = _sessionOperation;
    final locationChange = _locationChangeOperation?.isCurrent == true
        ? _locationChangeOperation
        : null;
    return _migrationContext = _MigrationContext(
      session: _sessionOperation,
      userId: userId,
      identity: identity,
      deviceId: deviceId,
      matchesAccount: () =>
          !_disposed &&
          identical(session, _sessionOperation) &&
          _identityIs(userId, identity, deviceId, deviceEpoch),
      // isCurrent also checks matchesAccount, including the device epoch.
      matches: () => locationChange?.isCurrent ?? true,
    );
  }

  // Admission and connection validate the same record. Each clears a broken
  // binding under its own session and device checks.
  Future<DeviceLocationMigration?> _readLocationMigration(
    String userId,
    String deviceId,
    Future<void> Function() clear,
  ) async {
    try {
      final saved = await _sessionStore.readLocationMigration(
        userId: userId,
        deviceId: deviceId,
      );
      if (saved == null || saved.deviceId == deviceId) return saved;
    } on CorruptLocationMigration {
      // As for a mismatched device below. Transient errors propagate.
    }
    await clear();
    return null;
  }

  Future<void> _followLocationMigration(
    _MigrationContext context, {
    required bool refreshFirst,
  }) async {
    Object? owner;
    try {
      context.check();
      final DeviceLocationMigration? saved = context.value;
      if (saved == null || isIdentityBusy) return;
      // Asked for or started here, this follow replaces the one a running
      // tunnel held ([_followMigrationHeldByTunnel]).
      _heldMigrationFollow = null;
      owner = _beginConnectionWork();
      context.connectionOwner = owner;
      notice = null;
      notifyListeners();
      try {
        // A ready record only needs the device list. The migration endpoint
        // may have retired it already and no running tunnel needs to stop.
        final ready = saved.status == LocationMigrationStatus.ready;
        if (!ready) {
          // Removed from the account meanwhile, the device has no migration
          // left to follow, and its record would keep every selector locked.
          if (refreshFirst || (_deviceListKnown && currentDevice == null)) {
            await _refreshDevicesForConnection(migrationContext: context);
            context.check();
            final devices = _migrationDevices();
            if (_deviceFromSnapshot(devices, saved.deviceId) == null) {
              await _abandonMigration(context);
            }
          }
          await _stopActiveTunnelBeforeChange();
          context.check();
        }
        final DeviceLocationMigration current = refreshFirst && !ready
            ? await _pollLocationMigration(context, saved)
            : saved;
        context.check();
        await _waitForLocationMigration(context, current);
        context.check();
      } on SessionOperationCancelled {
        rethrow;
      } on ApiFailure catch (error) {
        context.check();
        await _handleSessionFailure(error, context.session, owner: owner);
        context.check();
        _setApiFailureNotice(error);
        await _refreshAfterCapacityFailure(
          error,
          saved.targetLocationId,
          check: context.check,
        );
      } on _ControllerFailure catch (failure) {
        context.check();
        notice = _controllerFailureNotice(failure);
      } on NativeVpnException catch (error) {
        context.check();
        notice = _nativeNotice(error.code);
      } catch (_) {
        context.check();
        notice = _controllerFailureNotice(
          const _ControllerFailure('location_migration_verification_failed'),
        );
      }
    } on SessionOperationCancelled {
      // The replacing account/device owns the UI and further requests.
    } finally {
      if (owner != null &&
          context.isCurrent &&
          identical(owner, _connectionOwner)) {
        _releaseConnectionWork();
        context.connectionOwner = null;
        _syncTunnelMetricsTimer();
        // A startup catalogue can still show the source while the move
        // drains. Once unlocked, follow the confirmed device even off-list.
        if (context.value == null) {
          _followRegisteredLocation();
          _tellDeviceRemoved();
        }
        notifyListeners();
      }
    }
  }

  /// Holds the follow of [context]'s pending migration while a tunnel runs
  /// ([_followMigrationHeldByTunnel]).
  void _holdMigrationFollow(_MigrationContext context) {
    final DeviceLocationMigration? migration = context.value;
    if (migration == null) return;
    _heldMigrationFollow = (
      context: context,
      migrationId: migration.migrationId,
    );
  }

  // Auto-follow only the pending move held for this device. A running
  // tunnel or other work defers it to the next state or end of a stop.
  void _followMigrationHeldByTunnel() {
    final held = _heldMigrationFollow;
    if (held == null) return;
    final _MigrationContext context = held.context;
    final DeviceLocationMigration? migration = context.value;
    if (!context.isCurrent ||
        migration == null ||
        migration.migrationId != held.migrationId ||
        !migration.status.isPending) {
      _heldMigrationFollow = null;
      return;
    }
    if (!_noTunnelRunning || !_migrationWorkIdle) return;
    _heldMigrationFollow = null;
    unawaited(_followLocationMigration(context, refreshFirst: true));
  }

  Future<_LocationPreparation> _prepareLocationForConnection({
    required UserProfile activeProfile,
    required _SessionIdentity session,
    required Location location,
    required VpnProtocol protocol,
    required IpActivationAttempt networkAttempt,
  }) => ConnectionTiming.measure('prepare.location', () async {
    final _MigrationContext context = _migrationScope();
    context.check();
    if (context.userId != activeProfile.userId ||
        !identical(context.identity, session)) {
      throw const SessionOperationCancelled();
    }
    context.connectionOwner = _connectionOwner;
    try {
      final DeviceList snapshot = await _refreshDevicesForConnection(
        migrationContext: context,
      );
      context.check();
      networkAttempt.check();
      _checkLocationChoice();
      final deviceId = context.deviceId;
      if (deviceId == null) {
        if (_firstRegistrationLocation case final pending?
            when pending.id != location.id) {
          throw _RegisteredElsewhere(pending);
        }
        return const _LocationPreparation.ready();
      }
      VpnDevice? device = _deviceFromSnapshot(snapshot, deviceId);
      if (context.value == null) {
        // A default choice made before the device list arrived must not move it.
        if (_registrationOf(device) case final registered?
            when registered.id != location.id && !_isLastChoice(location)) {
          throw _RegisteredElsewhere(registered);
        }
      }
      if (device case final row?
          when _hasAmnezia(row) &&
              row.location?.id != location.id &&
              _hasAmneziaSupport) {
        // The device moves: its AmneziaWG profile, which the API keeps at
        // its node, is released first, without asking the user for it.
        if (!await _releaseAmneziaForMove(
          context,
          activeProfile,
          row,
          networkAttempt,
          targetLocationId: location.id,
        )) {
          return const _LocationPreparation.ready();
        }
        final DeviceList released = await _refreshDevicesForConnection(
          migrationContext: context,
        );
        context.check();
        device = _deviceFromSnapshot(released, deviceId);
      }
      final saved =
          context.value ??
          await _readLocationMigration(
            context.userId,
            deviceId,
            () => _clearStoredMigration(context),
          );
      context.check();
      context.value = saved;
      if (device == null) {
        // The migration left with its device, which is registered again.
        if (saved != null) await _clearStoredMigration(context);
        return const _LocationPreparation.ready(missingDevice: true);
      }
      final amneziaDevice = _hasAmnezia(device) ? device : null;
      final deviceWithoutOpenVpn = _deviceWithoutOpenVpn(device);
      if (saved != null) {
        _validateMigration(context, saved);
        if (saved.targetLocationId == location.id) {
          await _stopActiveTunnelBeforeChange();
          context.check();
          final DeviceLocationMigration current =
              saved.status == LocationMigrationStatus.blocked
              ? await _pollLocationMigration(context, saved)
              : saved;
          context.check();
          final bool ready = await _waitForLocationMigration(context, current);
          context.check();
          return _LocationPreparation.afterMigration(
            ready,
            context,
            amneziaDevice: amneziaDevice,
            deviceWithoutOpenVpn: deviceWithoutOpenVpn,
          );
        }
        if (saved.status != LocationMigrationStatus.ready) {
          throw _ControllerFailure(
            'location_migration_pending',
            arguments: {'target': _migrationTargetLabel()},
          );
        }
      }
      final sourceLocationId = device.location?.id;
      if (sourceLocationId == null || sourceLocationId == location.id) {
        return _LocationPreparation.ready(
          // Existing profiles are attached idempotently by device ID. This
          // includes a WG-only device when resuming an incomplete prefetch.
          amneziaDevice:
              _preparedGateway != null &&
                  _api is AmneziaApiRepository &&
                  sourceLocationId == location.id
              ? device
              : amneziaDevice,
          deviceWithoutOpenVpn: deviceWithoutOpenVpn,
        );
      }
      // WireGuard keeps its direct device registration contract.
      if (protocol == VpnProtocol.wireGuard) {
        return const _LocationPreparation.ready();
      }
      // The other protocols can use it too: the API moves a device at once
      // when its WireGuard key is registered elsewhere, without waiting for
      // the node it leaves, unless an OpenVPN profile holds it there.
      final bool canRegister =
          _activeWireGuard(device) && location.supports(VpnProtocol.wireGuard);
      final VpnProfile? openVpn = _activeOpenVpn(device);
      Future<_LocationPreparation> register() async {
        await _stopActiveTunnelBeforeChange();
        context.check();
        if (openVpn != null) {
          await _releaseOpenVpnForWireGuard(
            activeProfile: activeProfile,
            targetLocationId: location.id,
            networkAttempt: networkAttempt,
            migrationContext: context,
          );
        }
        if (context.value != null) await _clearStoredMigration(context);
        context.check();
        return _LocationPreparation.ready(
          registersFirst: true,
          deviceWithoutOpenVpn: deviceWithoutOpenVpn,
        );
      }

      if (canRegister &&
          (openVpn == null
              ? protocol == VpnProtocol.amneziaWg
              : _expiresBeforeMoveEnds(openVpn))) {
        return await register();
      }
      final bool ready;
      try {
        ready = await _migrateCurrentDeviceTo(
          context,
          location,
          deviceId,
          networkAttempt,
          clearPrevious: saved != null,
        );
      } on ApiFailure catch (error) {
        context.check();
        // Refused, with nothing recorded, because the node the device leaves
        // must confirm the move, and it left the catalogue: it may never
        // answer. Still offered, it only has to catch up.
        if (!canRegister ||
            error.code != 'target_unavailable' ||
            context.value != null ||
            _listed(sourceLocationId) != null) {
          rethrow;
        }
        return await register();
      }
      context.check();
      return _LocationPreparation.afterMigration(
        ready,
        context,
        deviceWithoutOpenVpn: deviceWithoutOpenVpn,
      );
    } catch (_) {
      context.check();
      rethrow;
    } finally {
      if (context.isCurrent) context.connectionOwner = null;
    }
  });

  VpnProfile? _activeOpenVpn(VpnDevice? device) => device?.profiles
      .where((p) => p.protocol == VpnProtocol.openVpn && p.status == 'active')
      .firstOrNull;

  /// The id of [device] when the list just read shows it without any OpenVPN
  /// profile.
  String? _deviceWithoutOpenVpn(VpnDevice device) =>
      device.profiles.isNotEmpty &&
          !device.profiles.any(
            (profile) => profile.protocol == VpnProtocol.openVpn,
          )
      ? device.deviceId
      : null;

  /// The API refuses to move a device whose OpenVPN certificate has less than
  /// five minutes left. It checks once more when the old node lets the device
  /// go: the move would then stay blocked for good. As much is added for the
  /// time the move takes.
  static const Duration _moveCertificateMargin = Duration(minutes: 10);

  bool _expiresBeforeMoveEnds(VpnProfile openVpn) {
    final DateTime? expiresAt = openVpn.expiresAt;
    if (expiresAt == null) return false;
    final DateTime now = _session?.serverNow ?? DateTime.now();
    return !expiresAt.isAfter(now.add(_moveCertificateMargin));
  }

  bool _confirmsMigration(
    DeviceList snapshot,
    DeviceLocationMigration record,
  ) =>
      _deviceFromSnapshot(snapshot, record.deviceId)?.location?.id ==
      record.targetLocationId;

  // Unlike ordinary admission, a migration commits a durable result. A
  // refresh that superseded the verification read owns that decision too.
  DeviceList _migrationDevices() {
    if (!_migrationDevicesCurrent) {
      throw const _ControllerFailure('location_migration_verification_failed');
    }
    return deviceList;
  }

  bool get _migrationDevicesCurrent =>
      _deviceListKnown &&
      !isLoadingDevices &&
      !deviceListMayBeOutdated &&
      !_devicesDoubtful;

  bool _migrationConfirmed(DeviceLocationMigration migration) =>
      _migrationDevicesCurrent && _confirmsMigration(deviceList, migration);

  // A verified move supersedes the older preference, including a failed
  // attempt to save the destination before the POST. Keep the ready record
  // until the new selection is durable so a restart can repeat this check.
  Future<bool> _adoptMigratedLocation(
    DeviceList snapshot,
    DeviceLocationMigration record, {
    _MigrationContext? context,
  }) async {
    final device = _deviceFromSnapshot(snapshot, record.deviceId)!;
    final location = _registrationOf(device) ?? device.location!;
    if (_preferredLocationId != location.id ||
        _locationReadPending ||
        _locationSaveFailed) {
      // Another preference can be waiting on storage. Do not write a
      // superseded confirmation when the queued write finally starts.
      final operation = _sessionOperation;
      final devices = _devicesRefreshGeneration;
      final selection = _locationSelectionGeneration;
      final previous = _preferredLocationId ?? selectedLocation?.id;
      bool ownsChoice() =>
          operation.isCurrent &&
          (context?.isCurrent ?? true) &&
          selection == _locationSelectionGeneration;
      bool current() =>
          ownsChoice() &&
          (devices == _devicesRefreshGeneration ||
              (context != null && _migrationConfirmed(record)));
      await _persistUiPreference('location', () async {
        if (!current()) return;
        await _preferences.writeSelectedLocation(location.id);
        // Compensate a stale confirmation in the same preference queue.
        if (previous != null && ownsChoice() && !current()) {
          await _preferences.writeSelectedLocation(previous);
        }
      });
      if (!current()) return false;
    }
    _locationReadPending = false;
    _recoveredLocationPending = false;
    _preferredLocationId = location.id;
    _locationSelectionGeneration++;
    selectedLocation = _listed(location.id) ?? _keep(location);
    return !_locationSaveFailed;
  }

  /// The catalogue, target or requested connection can change during an
  /// access rotation or while the transport opens its socket. Check on each
  /// send and again before HTTP writes the first byte of this mutation.
  Future<T> _authorizedLocationMutation<T>(
    Future<T> Function(String) send, {
    required void Function() check,
  }) {
    void beforeWrite() {
      check();
      _checkLocationChoice();
    }

    return _authorized(
      (token) => ApiRequestDeadline.guarded(
        () => send(token),
        beforeWrite: beforeWrite,
      ),
      check: beforeWrite,
    );
  }

  Future<bool> _migrateCurrentDeviceTo(
    _MigrationContext context,
    Location location,
    String deviceId,
    IpActivationAttempt networkAttempt, {
    required bool clearPrevious,
  }) async {
    void checkMove() {
      context.check();
      networkAttempt.check();
      _checkEnrollment(context.userId, location.id);
    }

    checkMove();
    await _stopActiveTunnelBeforeChange();
    checkMove();
    // An existing move to this target took the follow path. Only a
    // completed move elsewhere can reach this point with a saved record.
    if (clearPrevious) {
      await _clearStoredMigration(context);
      context.check();
    }
    final DeviceLocationMigration migration;
    // The POST can be accepted after the local connection is cancelled.
    // Keep its account/device ownership separate from the continuation.
    _migrationStartRequest = context;
    notifyListeners();
    try {
      // The API answers a repeated request with the move it already began.
      migration = await _changingDevice(
        () => _resendLostAnswer(
          () => _authorizedLocationMutation(
            (access) => _api.startLocationMigration(
              token: access,
              deviceId: deviceId,
              locationId: location.id,
            ),
            check: checkMove,
          ),
          wait: context.wait,
          check: checkMove,
        ),
      );
      await _retainAcceptedMigration(context, migration, location.id);
    } finally {
      if (identical(_migrationStartRequest, context)) {
        _migrationStartRequest = null;
        notifyListeners();
      }
    }
    _validateMigration(context, migration, targetLocationId: location.id);
    return _waitForLocationMigration(context, migration, recordStored: true);
  }

  /// Executes the documented WireGuard transition for a logical device whose
  /// OpenVPN profile locks its location: registering its WireGuard key at the
  /// new location can then move it. Server revocation is completed first;
  /// only then is the matching local OpenVPN identity removed. The WireGuard
  /// key, logical device id and account session are deliberately untouched.
  Future<void> _releaseOpenVpnForWireGuard({
    required UserProfile activeProfile,
    required String targetLocationId,
    required IpActivationAttempt networkAttempt,
    _MigrationContext? migrationContext,
  }) async {
    final SessionOperation operation = _sessionOperation;
    void check() {
      VpnAppController._checkAttempt(
        operation,
        networkAttempt,
        migrationContext,
      );
      _checkLocationChoice();
      _checkEnrollment(activeProfile.userId, targetLocationId);
    }

    check();
    final String? deviceId = currentDeviceId;
    if (deviceId == null) {
      throw const _ControllerFailure('invalid_device');
    }
    // The device binding outlives a cancelled move but never a replacement
    // device, even if an old device ID is selected again in the meantime.
    final target = _identityScope(deviceId);
    // Record the exact identity before sending DELETE. The server may finish
    // the release even when this move is cancelled or the app is closed.
    final releaseId = await _tunnel.markOpenVpnRelease(
      accountId: activeProfile.userId,
      deviceId: deviceId,
    );
    check();
    // The release is idempotent. Sent again when its answer is lost: the API
    // may have revoked the certificate, whose key must then be erased here.
    await _resendLostAnswer(
      () => _authorizedLocationMutation(
        (access) =>
            _api.revokeOpenVpnProfile(token: access, deviceId: deviceId),
        check: check,
      ),
      wait: migrationContext?.wait ?? operation.wait,
      check: check,
    );
    // A cancelled move must still retire the released key. Native code
    // checks the binding and both generations before stopping any tunnel.
    target.check();
    await _tunnel.clearReleasedOpenVpnIdentity(
      accountId: activeProfile.userId,
      deviceId: deviceId,
      releaseId: releaseId,
    );
    check();
  }

  void _validateMigration(
    _MigrationContext context,
    DeviceLocationMigration value, {
    DeviceLocationMigration? expected,
    String? targetLocationId,
    bool checkContinuation = true,
  }) {
    if (checkContinuation) {
      context.check();
    } else {
      context.checkAccount();
    }
    if (value.deviceId != context.deviceId ||
        (targetLocationId != null &&
            value.targetLocationId != targetLocationId) ||
        (expected != null &&
            (value.migrationId != expected.migrationId ||
                value.targetLocationId != expected.targetLocationId ||
                value.sourceLocationId != expected.sourceLocationId))) {
      throw const _ControllerFailure('location_migration_conflict');
    }
  }

  Future<void> _retainAcceptedMigration(
    _MigrationContext context,
    DeviceLocationMigration migration,
    String targetLocationId,
  ) async {
    _validateMigration(
      context,
      migration,
      targetLocationId: targetLocationId,
      checkContinuation: false,
    );
    // Publish before writing so a storage failure still leaves a resumable
    // record in this session. Rebinding never revives the cancelled owner.
    final record = context.isCurrent ? context : _migrationScope();
    record.value = migration;
    notifyListeners();
    await _sessionWrite(context.session, () {
      context.checkAccount();
      return _sessionStore.writeLocationMigration(
        userId: context.userId,
        migration: migration,
      );
    });
    context.checkAccount();
  }

  Future<DeviceLocationMigration> _pollLocationMigration(
    _MigrationContext context,
    DeviceLocationMigration previous,
  ) async {
    _validateMigration(context, previous);
    final retry = _migrationRetry;
    if (retry != null &&
        retry.user == context.userId &&
        retry.id == previous.migrationId) {
      final remaining = retry.until.difference(DateTime.now());
      if (remaining > Duration.zero) {
        await context.wait(_migrationDelay(remaining));
      }
      context.check();
      _migrationRetry = null;
    }
    // Both reads share the retry budget. Once retired, only the device
    // list can settle the outcome, even if its first read fails.
    var retired = false;
    final current = await _readThroughFailures(
      () async {
        if (!retired) {
          _migrationRetry = null;
          try {
            return await _authorized(
              (access) => _api.getLocationMigration(
                token: access,
                deviceId: previous.deviceId,
                migrationId: previous.migrationId,
              ),
            );
          } on ApiFailure catch (error) {
            context.check();
            if (error.statusCode != 404 && error.statusCode != 410) {
              if (error.retryAfterSeconds case final seconds?) {
                _deferMigration(context, previous, seconds);
              }
              rethrow;
            }
            retired = true;
          }
        }
        await _refreshDevicesForConnection(migrationContext: context);
        context.check();
        final snapshot = _migrationDevices();
        if (!_confirmsMigration(snapshot, previous)) {
          await _abandonMigration(context);
        }
        return DeviceLocationMigration(
          migrationId: previous.migrationId,
          deviceId: previous.deviceId,
          sourceLocationId: previous.sourceLocationId,
          targetLocationId: previous.targetLocationId,
          status: LocationMigrationStatus.ready,
        );
      },
      wait: context.wait,
      check: context.check,
    );
    _validateMigration(context, current, expected: previous);
    if (current.status == LocationMigrationStatus.ready) {
      // On restart a fresh list must suffice if the final check was interrupted.
      await _storeLocationMigration(context, current);
    }
    return current;
  }

  /// The device list just read shows a migration that cannot complete. Its
  /// record goes, so that both selectors and the next connection are free.
  Future<Never> _abandonMigration(_MigrationContext context) async {
    await _clearStoredMigration(context);
    throw const _ControllerFailure('location_migration_conflict');
  }

  Future<void> _clearStoredMigration(
    _MigrationContext context, {
    DeviceLocationMigration? confirmed,
  }) async {
    context.check();
    final String? deviceId = context.deviceId;
    if (deviceId == null) return;
    try {
      await _sessionWrite(context.session, () async {
        context.check();
        if (confirmed != null && !_migrationConfirmed(confirmed)) {
          throw const _ControllerFailure(
            'location_migration_verification_failed',
          );
        }
        await _sessionStore.clearLocationMigration(
          userId: context.userId,
          deviceId: deviceId,
        );
        context.check();
        if (confirmed != null && !_migrationConfirmed(confirmed)) {
          await _sessionStore.writeLocationMigration(
            userId: context.userId,
            migration: confirmed,
          );
          throw const _ControllerFailure(
            'location_migration_verification_failed',
          );
        }
      });
    } finally {
      context.check();
    }
    context.value = null;
  }

  // A 503 may be a specific refusal (capacity, target, IP family...). Surface
  // that decision, including its catalogue refresh, on the very first read.
  bool _retryableProgressRead(ApiFailure error) =>
      error is ApiNetworkException ||
      error.statusCode == 429 ||
      ((error.statusCode ?? 0) >= 500 &&
          const {
            'api_error',
            'internal_error',
            'server_error',
            'service_unavailable',
          }.contains(error.code));

  /// The server can continue a change while the tunnel is stopped. Retry a
  /// transient read after the delay it names, or two seconds. A fourth failure
  /// in a row, or a longer delay, is thrown.
  Future<T> _readThroughFailures<T>(
    Future<T> Function() read, {
    required Future<void> Function(Future<void> pending) wait,
    required void Function() check,
  }) async {
    for (var failures = 1; ; failures++) {
      try {
        return await read();
      } on ApiFailure catch (error) {
        check();
        final int seconds = error.retryAfterSeconds ?? 2;
        if (failures > 3 || seconds > 30 || !_retryableProgressRead(error)) {
          rethrow;
        }
        await wait(_migrationDelay(Duration(seconds: seconds)));
        check();
      }
    }
  }

  void _deferMigration(
    _MigrationContext context,
    DeviceLocationMigration value,
    int seconds,
  ) {
    _migrationRetry = (
      user: context.userId,
      id: value.migrationId,
      until: DateTime.now().add(Duration(seconds: seconds)),
    );
  }

  /// [recordStored]: [migration] was just written successfully (the accepted
  /// POST), so its first pending cycle need not write it again.
  Future<bool> _waitForLocationMigration(
    _MigrationContext context,
    DeviceLocationMigration migration, {
    bool recordStored = false,
  }) => ConnectionTiming.measure('migration.total', () async {
    _validateMigration(context, migration);
    DeviceLocationMigration current = migration;
    // The record this loop knows to be stored. A poll that repeats it is not
    // written again: each write is an encrypted record and a full-file commit.
    Map<String, Object?>? written = recordStored
        ? migration.toStorageJson()
        : null;
    int unhintedWaits = 0;
    for (int attempt = 0; ; attempt++) {
      context.check();
      if (current.status == LocationMigrationStatus.activating ||
          current.status == LocationMigrationStatus.ready) {
        _noteLocationChangeActivation();
      }
      if (current.status == LocationMigrationStatus.blocked) {
        await _storeLocationMigration(context, current);
        context.check();
        notice = _controllerNotice('location_migration_blocked');
        notifyListeners();
        return false;
      }
      if (current.status == LocationMigrationStatus.ready) {
        await _readThroughFailures(
          () => _refreshDevicesForConnection(migrationContext: context),
          wait: context.wait,
          check: context.check,
        );
        context.check();
        final snapshot = _migrationDevices();
        if (_deviceFromSnapshot(snapshot, current.deviceId) == null) {
          await _abandonMigration(context);
        }
        if (!_confirmsMigration(snapshot, current)) {
          throw const _ControllerFailure(
            'location_migration_verification_failed',
          );
        }
        // A follow can finish without a new registration. The old
        // location no longer describes the device's WireGuard endpoint.
        if (_stealth?.target?.locationId != current.targetLocationId) {
          _stealth?.target = null;
        }
        if (!await _adoptMigratedLocation(
          snapshot,
          current,
          context: context,
        )) {
          return false;
        }
        context.check();
        await _clearStoredMigration(context, confirmed: current);
        context.check();
        notifyListeners();
        return true;
      }
      if (attempt >= _migrationMaxPollAttempts) break;
      final Map<String, Object?> record = current.toStorageJson();
      if (mapEquals(written, record)) {
        _validateMigration(context, current);
        context.value = current;
      } else {
        await _storeLocationMigration(context, current);
        written = record;
      }
      context.check();
      notifyListeners();
      // A server hint is always honoured. Without one, check again after
      // 0.5 s and 1 s before settling on 2 s, so a migration that finishes
      // quickly does not hold the change for whole periods.
      final int? hint = current.retryAfterSeconds;
      if (hint != null) _deferMigration(context, current, hint);
      final Duration wait = hint != null
          ? Duration(seconds: hint)
          : switch (unhintedWaits++) {
              0 => const Duration(milliseconds: 500),
              1 => const Duration(seconds: 1),
              _ => const Duration(seconds: 2),
            };
      await ConnectionTiming.measure(
        'migration.retry_wait',
        () => context.wait(_migrationDelay(wait)),
      );
      context.check();
      _migrationRetry = null;
      current = await _pollLocationMigration(context, current);
      context.check();
    }
    await _storeLocationMigration(context, current);
    context.check();
    notice = _controllerNotice(
      'location_migration_slow',
      arguments: <String, Object?>{
        'target': _migrationTargetLabel(current.targetLocationId),
      },
    );
    notifyListeners();
    return false;
  });

  Future<void> _storeLocationMigration(
    _MigrationContext context,
    DeviceLocationMigration migration,
  ) async {
    _validateMigration(context, migration);
    // Keep an accepted poll available for a retry even if storage fails.
    context.value = migration;
    await _sessionWrite(context.session, () {
      _validateMigration(context, migration);
      return _sessionStore.writeLocationMigration(
        userId: context.userId,
        migration: migration,
      );
    });
    context.check();
  }
}

class _LocationPreparation {
  const _LocationPreparation.afterMigration(
    this.ready,
    _MigrationContext owner, {
    this.amneziaDevice,
    this.deviceWithoutOpenVpn,
  }) : context = ready ? owner : null,
       missingDevice = false,
       registersFirst = false;

  final VpnDevice? amneziaDevice;
  final bool missingDevice;

  /// The device moves by registering its WireGuard key at the new location.
  final bool registersFirst;

  /// The current device, when the API lists it without any OpenVPN profile.
  final String? deviceWithoutOpenVpn;

  const _LocationPreparation.ready({
    this.amneziaDevice,
    this.missingDevice = false,
    this.registersFirst = false,
    this.deviceWithoutOpenVpn,
  }) : ready = true,
       context = null;

  final bool ready;
  final _MigrationContext? context;
}

/// Ephemeral ownership only; the encrypted migration wire format is unchanged.
class _MigrationContext extends SessionOperation {
  _MigrationContext({
    required this.session,
    required this.userId,
    required this.identity,
    required this.deviceId,
    required this.matchesAccount,
    required this.matches,
  });
  final SessionOperation session;
  final String userId;
  // Its requests send the session's current access token.
  final _SessionIdentity identity;
  final String? deviceId;
  final bool Function() matchesAccount;
  final bool Function() matches;
  DeviceLocationMigration? value;
  Object? connectionOwner;

  bool get isAccountCurrent => session.isCurrent && matchesAccount();

  void checkAccount() {
    if (!isAccountCurrent) throw const SessionOperationCancelled();
  }

  @override
  bool get isCurrent => super.isCurrent && isAccountCurrent && matches();

  @override
  void check() {
    if (!isCurrent) throw const SessionOperationCancelled();
  }

  @override
  Future<void> wait(Future<void> pending) => session.wait(super.wait(pending));
}
