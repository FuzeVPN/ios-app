part of 'app_controller.dart';

/// Device enrolment and both profile attachments share one API quota per
/// account. A busy node defers only requests for that node. A new preparation
/// or tap must not restart the server's waiting period.
final class _EnrollmentRefusal extends ApiException {
  _EnrollmentRefusal(ApiException error, {Duration? restored})
    : deferred = error is _EnrollmentRefusal,
      _delay = error is _EnrollmentRefusal
          ? error.remaining
          : restored ?? Duration(seconds: error.retryAfterSeconds ?? 60),
      super(
        statusCode: error.statusCode,
        errorCode: error.code,
        retryAfterSeconds: error.retryAfterSeconds,
        requestId: error.requestId,
      );

  /// A replay stopped the new request before its first byte, even if the
  /// original HTTP response left the outcome of that earlier POST unknown.
  final bool deferred;
  final Stopwatch _elapsed = Stopwatch()..start();
  final Duration _delay;
  Duration get remaining => _delay - _elapsed.elapsed;

  // With no header, the local backoff makes no promise about the service.
  @override
  int? get retryAfterSeconds => super.retryAfterSeconds == null
      ? null
      : max(1, (remaining.inMicroseconds + 999999) ~/ 1000000);
}

// Do not persist tokens, request IDs, or the account/key pair.
String _enrollmentScope(List<String?> parts) =>
    sha256.convert(utf8.encode(jsonEncode(parts))).toString();

/// One cache per local store across controller replacements. Its encrypted
/// backing store additionally survives termination of the process.
final class _EnrollmentState {
  _EnrollmentState(this._store);
  static final _states = Expando<_EnrollmentState>();
  static _EnrollmentState forStore(AppPreferenceStore store) =>
      _states[store] ??= _EnrollmentState(
        _capability<EnrollmentStateStore>(store),
      );

  final EnrollmentStateStore? _store;
  final refusals = <String, _EnrollmentRefusal>{};
  final moves = <String, ({Location previous, String? rollback})>{};
  bool unreadable = false;
  Future<void>? _loading;
  Future<void> _writes = Future.value();

  Future<void> load() => _loading ??= _read();

  // An interrupted move always needs confirmation before enrolling again.
  Future<(Location?, String?)> recover(
    WireGuardRegistrationGateway gateway,
    VpnTunnelGateway tunnel,
    String userId,
    void Function() check,
    Future<void> Function(Future<void> Function()) write,
  ) async {
    final at = await gateway.readWireGuardRegistration(accountId: userId);
    if (at == null || moves.isEmpty) return (at, null);
    check();
    final key = await tunnel.getOrCreateWireGuardPublicKey(accountId: userId);
    final scope = _enrollmentScope([userId, key, at.id]);
    check();
    final move = moves[scope];
    if (move == null) {
      // The marker is already repaired. Still wait for an explicit connection.
      for (final entry in moves.entries) {
        if (entry.value.rollback == scope) return (at, entry.key);
      }
      return (at, null);
    }
    // A crash during a POST leaves its outcome unknown. Only a definite
    // refusal authorizes rewriting the marker, for this account and key.
    final previous = move.previous;
    if (move.rollback == _enrollmentScope([userId, key, previous.id])) {
      try {
        await write(
          () => gateway.rememberWireGuardRegistration(
            accountId: userId,
            publicKey: key,
            location: previous,
          ),
        );
      } on NativeVpnException catch (error) {
        if (error.code != 'secure_storage_write_failed') rethrow;
        // The journal survives a further outage. Retry on the next launch.
      }
    }
    return (previous, scope);
  }

  Future<void> _read() async {
    try {
      final raw = await _store?.readEnrollmentState();
      if (raw == null) return;
      final records = jsonDecode(raw);
      if (records is! Map<String, dynamic>) throw const FormatException();
      final now = DateTime.now().microsecondsSinceEpoch;
      const maximum = Duration(seconds: ApiRetryAfter.maximumSeconds);
      for (final entry in records.entries) {
        if (entry.value case {
          'until': final int until,
          'status': final int status,
          'code': final String code,
          'explicit': final bool explicit,
        }) {
          if (until <= now ||
              until > now + maximum.inMicroseconds ||
              (status != 429 && status != 503) ||
              !RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(code)) {
            continue;
          }
          final left = Duration(microseconds: until - now);
          refusals[entry.key] = _EnrollmentRefusal(
            ApiException(
              statusCode: status,
              errorCode: code,
              retryAfterSeconds: explicit
                  ? (left.inMicroseconds + 999999) ~/ 1000000
                  : null,
            ),
            restored: left,
          );
        } else if (entry.value case {
          'previous': final Map<String, dynamic> prior,
        }) {
          final rollback = entry.value['rollback'];
          moves[entry.key] = (
            previous: Location.fromJson(prior),
            rollback: rollback is String ? rollback : null,
          );
        }
      }
    } on FormatException {
      unreadable = true;
    } on NativeVpnException {
      // A missing marker could allow an unattended enrolment on the wrong node.
      unreadable = true;
    }
  }

  Future<void> save() {
    final store = _store;
    if (store == null) return Future.value();
    if (unreadable) {
      return Future.error(
        const NativeVpnException('secure_storage_unavailable'),
      );
    }
    final write = _writes.then((_) {
      final now = DateTime.now().microsecondsSinceEpoch;
      return store.writeEnrollmentState(
        jsonEncode({
          for (final MapEntry(key: scope, value: error) in refusals.entries)
            if (error.remaining > Duration.zero)
              scope: {
                'until': now + error.remaining.inMicroseconds,
                'status': error.statusCode,
                'code': error.code,
                'explicit': error.retryAfterSeconds != null,
              },
          for (final MapEntry(
                key: scope,
                value: (previous: at, rollback: rollback),
              )
              in moves.entries)
            scope: {
              'rollback': ?rollback,
              'previous': {
                'id': at.id,
                'city': at.city,
                'country_code': at.countryCode,
                'display_name': at.displayName,
                'supported_protocols': ['wireguard'],
              },
            },
        }),
      );
    });
    _writes = write.catchError((Object _) {});
    return write;
  }
}

bool _hasAmnezia(VpnDevice? device) =>
    device?.profiles.any(
      (profile) =>
          profile.protocol == VpnProtocol.amneziaWg &&
          profile.status == 'active',
    ) ??
    false;

bool _hasActiveProfileBesidesAmnezia(VpnDevice device) => device.profiles.any(
  (profile) =>
      profile.protocol != VpnProtocol.amneziaWg && profile.status == 'active',
);

extension VpnAmneziaWg on VpnAppController {
  /// The catalogue row of the selected location, or what is known of it once
  /// the catalogue leaves it out: the server then answers for itself.
  Location? get _amneziaLocation =>
      _listed(selectedLocation?.id) ?? selectedLocation;

  bool get amneziaProposable => _canUseAmneziaAt(_amneziaLocation);

  bool get _hasAmneziaSupport =>
      _api is AmneziaApiRepository && _tunnel is AmneziaNativeGateway;

  bool _canUseAmneziaAt(Location? location) =>
      _hasAmneziaSupport && location?.supports(VpnProtocol.amneziaWg) == true;

  bool get _canAttachAmnezia => amneziaProposable && !_amneziaKeyRevoked;

  bool get hasAmneziaProfile => _hasAmnezia(currentDevice);

  bool get amneziaOnlyProfile =>
      hasAmneziaProfile && !_hasActiveProfileBesidesAmnezia(currentDevice!);

  // A token renewal keeps the lineage. A new sign-in, even with the same
  // account, never inherits an earlier confirmation dialog.
  bool get _amneziaKeyRevoked =>
      identical(_amneziaRenewalLineage, _sessionOperation.lineage);

  bool get amneziaRenewalRequired =>
      selectedProtocol == VpnProtocol.amneziaWg && _amneziaKeyRevoked;

  bool get _canChangeAmneziaIdentity =>
      isSignedIn && canSelectProtocol && _noTunnelRunning;

  bool get canRevokeAmneziaProfile =>
      _canChangeAmneziaIdentity &&
      _sessionOperation.isCurrent &&
      hasAmneziaProfile &&
      _hasAmneziaSupport;

  Future<bool> revokeAmneziaProfile() async {
    if (!canRevokeAmneziaProfile) return false;
    return _revokeDeviceById(currentDeviceId!, amneziaOnly: true);
  }

  /// Called only after the user has confirmed replacement of a revoked key.
  /// A 409 alone never deletes a key or any other profile on this device.
  Future<void> confirmAmneziaRenewal() async {
    if (!amneziaRenewalRequired ||
        !amneziaProposable ||
        !_canChangeAmneziaIdentity) {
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
      if (location != selectedLocation?.id || !_releaseIdentity(owner)) return;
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
      if (_releaseIdentity(owner) && operation.isCurrent) notifyListeners();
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
    _applyDeviceChange([
      for (final item in deviceList.devices)
        item.deviceId == deviceId ? updated : item,
      if (previous == null) updated,
    ]);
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
    IpActivationAttempt networkAttempt, {
    required String targetLocationId,
  }) async {
    final deviceId = device.deviceId;
    final lastProfile = !_hasActiveProfileBesidesAmnezia(device);
    void check() {
      context.check();
      networkAttempt.check();
    }

    void checkRelease() {
      check();
      _checkLocationChoice();
      _checkEnrollment(activeProfile.userId, targetLocationId);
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
        check();
        if (sent == pauses.length ||
            error.code == 'network_timeout' ||
            error.stage == 'client') {
          rethrow;
        }
        await _migrationDelay(pauses[sent]);
      } on ApiFailure catch (error) {
        check();
        if (sent == 0 || error.statusCode != 404) rethrow;
        break;
      }
    }
    check();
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
    check();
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

  _EnrollmentRefusal? _enrollmentRefusal(String account, String node) {
    _enrollment.refusals.removeWhere(
      (_, refusal) => refusal.remaining <= Duration.zero,
    );
    final entries = _enrollment.refusals;
    if (entries.isEmpty) return null;
    return entries[_enrollmentScope([account, null])] ??
        entries[_enrollmentScope([account, node])];
  }

  void _checkEnrollment(String account, String node) {
    final refusal = _enrollmentRefusal(account, node);
    if (refusal != null) throw _EnrollmentRefusal(refusal);
  }

  /// Observe the actual POST, before a cancelled operation can discard its
  /// answer or a storage write can fail while restoring the previous node.
  Future<T> _sendEnrollment<T>(
    String account,
    String node,
    Future<T> Function() send,
  ) async {
    _checkEnrollment(account, node);
    try {
      return await send();
    } on ApiException catch (error) {
      final busyNode =
          error.statusCode == 503 &&
          error.retryAfterSeconds != null &&
          error.code != 'ipv6_unavailable';
      if (error is _EnrollmentRefusal ||
          error.retryAfterSeconds == 0 ||
          (error.statusCode != 429 && !busyNode)) {
        rethrow;
      }
      final scope = _enrollmentScope([account, busyNode ? node : null]);
      final refusal = _EnrollmentRefusal(error);
      final previous = _enrollment.refusals[scope];
      if (previous == null || previous.remaining < refusal.remaining) {
        _enrollment.refusals[scope] = refusal;
        // A storage fault must not mask a refusal or restart its timer.
        await _safe(_enrollment.save());
      }
      throw refusal;
    }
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
    // An abandoned request may already be on the wire. The same key can
    // move the device, so finish the previous request and its location
    // bookkeeping before allowing the next one to write anything.
    final previous = _wireGuardEnrollments[publicKey];
    final done = Completer<void>();
    _wireGuardEnrollments[publicKey] = done.future;
    try {
      if (previous != null) await previous;
      attempt.check();
      return await _wireGuardConfigurationNow(
        attempt,
        amneziaDevice,
        publicKey,
        location,
        renewRevokedKey: renewRevokedKey,
        mayGiveUpIpv6: mayGiveUpIpv6,
        removedDeviceId: removedDeviceId,
      );
    } finally {
      if (identical(_wireGuardEnrollments[publicKey], done.future)) {
        unawaited(_wireGuardEnrollments.remove(publicKey));
      }
      done.complete();
    }
  }

  /// The preceding registration may have succeeded without a reply. Preserve
  /// its location on an unsent or definitively refused move. Run inside the
  /// per-key queue, before an obsolete attempt can mask the API reply.
  Future<DeviceConfiguration> _rememberAndRegister(
    WireGuardRegistrationGateway gateway,
    IpActivationAttempt attempt,
    String key,
    Location location,
    Future<DeviceConfiguration> Function() register,
  ) async {
    attempt.check();
    final operation = _sessionOperation;
    final account = profile!.userId;
    final epoch = _deviceEpoch;
    final generation = _locationSelectionGeneration;
    final previous = _firstRegistration;
    final move = previous == null || previous.at.id == location.id
        ? null
        : _enrollmentScope([account, key, location.id]);
    Future<void> remember(Location at) => gateway.rememberWireGuardRegistration(
      accountId: account,
      publicKey: key,
      location: at,
    );
    bool ownsKey() =>
        operation.isCurrent &&
        _deviceEpoch == epoch &&
        currentDeviceId == null &&
        profile?.userId == account;
    var marked = false;
    var unresolved = false;
    Future<void> restore() async {
      unresolved = marked;
      if (previous == null || previous.at.id == location.id || !ownsKey()) {
        return;
      }
      await _sessionWrite(operation, () async {
        if (!ownsKey()) return;
        // Keep this session on the old node even if the native write fails.
        _firstRegistration = (at: previous.at, generation: generation);
        // Native storage also checks the public key and the unbound slot.
        if (marked) {
          _pendingMove = move;
          try {
            await remember(previous.at);
          } on NativeVpnException {
            _enrollment.moves[move!] = (
              previous: previous.at,
              rollback: _enrollmentScope([account, key, previous.at.id]),
            );
            await _safe(_enrollment.save());
            rethrow;
          }
          if (ownsKey()) _pendingMove = null;
        }
        unresolved = false;
      });
    }

    Future<void> mark() async {
      if (move != null) {
        // If restoring A after a refusal of B fails, a relaunch must
        // never turn B into an unattended registration.
        _enrollment.moves[move] = (previous: previous!.at, rollback: null);
        await _enrollment.save();
      }
      await _sessionWrite(
        operation,
        () => remember(location),
        networkAttempt: attempt,
      );
      marked = true;
      if (ownsKey()) {
        _firstRegistration = (at: location, generation: generation);
      }
      attempt.check();
      _checkLocationChoice();
    }

    try {
      return await ApiRequestDeadline.prepareBeforeWrite(
        _api,
        () => _changingDevice(register),
        prepare: mark,
      );
    } on SessionOperationCancelled {
      // The HTTP write guard rejected the opened request.
      await restore();
      rethrow;
    } on ApiNetworkException catch (error) {
      if (error.definitelyNotSent) await restore();
      rethrow;
    } on ApiException catch (error) {
      // These enrolment refusals leave the device untouched. A lost answer
      // or a generic server error can follow a commit: retain the new node
      // in that case, so a retry cannot undo the user's move.
      final refused = switch (error.statusCode) {
        400 || 401 || 403 || 404 || 409 || 429 => true,
        503 => const {
          'node_unavailable',
          'capacity_unavailable',
          'ipv6_unavailable',
        }.contains(error.code),
        _ => false,
      };
      if (refused || (error is _EnrollmentRefusal && error.deferred)) {
        await restore();
      }
      rethrow;
    } finally {
      if (move != null &&
          !unresolved &&
          _enrollment.moves.remove(move) != null) {
        await _safe(_enrollment.save());
      }
    }
  }

  Future<({DeviceConfiguration configuration, String publicKey})>
  _wireGuardConfigurationNow(
    IpActivationAttempt attempt,
    VpnDevice? amneziaDevice,
    String publicKey,
    Location location, {
    required bool renewRevokedKey,
    required bool mayGiveUpIpv6,
    required String? removedDeviceId,
  }) async {
    final account = profile!.userId;
    void checkEnrollment() {
      attempt.check();
      _checkEnrollment(account, location.id);
    }

    final ipv4Api = mayGiveUpIpv6
        ? _capability<Ipv4EnrollmentRepository>(_api)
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
        Future<DeviceConfiguration> attach() => ipv4Only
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
        return _sendEnrollment(account, location.id, attach);
      }
      Future<DeviceConfiguration> post() => ipv4Only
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
      Future<DeviceConfiguration> register() =>
          _sendEnrollment(account, location.id, post);
      if (currentDevice?.location?.id == location.id) return register();
      final gateway = _tunnel;
      if (attempt.deviceId == null && gateway is WireGuardRegistrationGateway) {
        return _rememberAndRegister(
          gateway as WireGuardRegistrationGateway,
          attempt,
          key,
          location,
          register,
        );
      }
      return _changingDevice(register);
    }, check: checkEnrollment);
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
      if (!_activeWireGuard(amneziaDevice)) {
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
    bool hadProfile = false,
    bool registersFirst = false,
    _ProfilePreparation? job,
  }) async {
    final preparation = job?.scope;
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
    // A first attachment can legitimately start from a WireGuard-only row.
    // Once reserved (even on 202), a new list must still confirm that slot.
    var expectDevice = bound != null && !registersFirst;
    var expectProfile = expectDevice && (hadProfile || hasAmneziaProfile);
    bool deviceChanged() {
      if (!expectDevice || !_deviceListKnown) return false;
      final row = currentDevice;
      return row == null ||
          (row.location != null && row.location!.id != location.id) ||
          (expectProfile && !_hasAmnezia(row));
    }

    // Omission from the catalogue preserves the last advertised capability.
    bool withdrawn() =>
        !(_listed(location.id) ?? _catalogueRows[location.id] ?? location)
            .supports(VpnProtocol.amneziaWg);

    void check() {
      preparation?.check();
      VpnAppController._checkAttempt(operation, attempt, migration);
      if (_amneziaKeyRevoked) throw const SessionOperationCancelled();
      if (!_sessionLive(_session!)) {
        throw const ApiException(statusCode: 401, errorCode: 'unauthorized');
      }
      if (profile?.canUseVpn != true) {
        if (preparation == null) _noticeSubscriptionRequired();
        throw const SessionOperationCancelled();
      }
      if (withdrawn()) {
        throw const _ControllerFailure('protocol_unavailable_at_location');
      }
      if (deviceChanged()) {
        if (_deviceGone && preparation == null) {
          _tellDeviceRemoved(cancelledStart: true);
          if (notice != null) throw const SessionOperationCancelled();
        }
        throw const _ControllerFailure('location_migration_device_changed');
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
      expectDevice = true;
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
      result = await _authorizedLocationMutation(
        (token) {
          Future<AmneziaProfile> post() => device == null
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
          return _sendEnrollment(account.userId, location.id, post);
        },
        check: () {
          check();
          _checkEnrollment(account.userId, location.id);
        },
      );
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
    expectDevice = true;
    expectProfile = true;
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
      final wait = preparation ?? _connectionOwner!;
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
        () async {
          // A device, account or catalogue refresh can finish in the queue.
          check();
          await prepared.cacheAmneziaProfile(
            accountId: account.userId,
            profile: result,
            location: location,
            publicKey: key,
          );
          // If the refresh won during the native write, retire just this
          // slot before the next queued write can replace it.
          if (operation.isCurrent &&
              currentDeviceId == id &&
              (deviceChanged() || withdrawn() || profile?.canUseVpn == false)) {
            await _safe<void>(
              prepared.discardPreparedProfile(
                accountId: account.userId,
                deviceId: id,
                locationId: location.id,
                amnezia: true,
              ),
            );
          }
        },
        migrationContext: migration,
        networkAttempt: attempt,
      );
      check();
    }
    if (job != null) {
      job.amneziaDualStack = result.dualStack;
      return;
    }
    await _settleVerificationReminder(
      operation,
      account.userId,
      migrationContext: migration,
      networkAttempt: attempt,
    );
    check();
    _showIpv4Fallback(attempt, dualStack: result.dualStack);
    _checkLocationChoice();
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

  // A preparation can set a fresh deadline. An explicit tap showing the
  // same failure must instead show the time left, never restart the delay.
  Duration? _recordAmneziaRetry(
    ApiFailure failure, {
    SessionOperation? preparation,
  }) {
    final seconds = failure.retryAfterSeconds;
    if (seconds == null || !const {429, 503}.contains(failure.statusCode)) {
      return null;
    }
    if (preparation == null && seconds <= 0) return null;
    if (failure is _EnrollmentRefusal) return failure.remaining;
    if (preparation != null || !identical(_amneziaRetry?.error, failure)) {
      _amneziaRetry = (
        lineage: (preparation ?? _sessionOperation).lineage,
        deadline: DateTime.now().add(Duration(seconds: seconds)),
        error: failure,
      );
    }
    return _amneziaRetry!.deadline.difference(DateTime.now());
  }

  void _explainAmneziaFailure(ApiFailure failure, {required bool amnezia}) {
    final shown = notice;
    if (shown == null) return;
    var title = shown.titleKey;
    var message = shown.messageKey;
    var arguments = shown.arguments;
    String? requestId;
    if (failure.code == 'device_limit') {
      if (knownDeviceLimit == null) return;
      title = 'devices.used';
      arguments = {
        ...arguments,
        'count': knownDeviceUsage ?? '—',
        'limit': knownDeviceLimit,
      };
    } else if (failure is ApiException && failure.statusCode == 500) {
      requestId = failure.requestId;
    } else {
      final remaining = amnezia ? _recordAmneziaRetry(failure) : null;
      if (remaining != null) {
        message = 'notice.retryAfter';
        arguments = {
          ...arguments,
          'seconds': max(1, (remaining.inMilliseconds + 999) ~/ 1000),
        };
      } else {
        switch (failure.code) {
          case 'amneziawg_profile_exists':
          case 'device_exists' when amnezia:
            message = 'connection.amneziaConflict';
          case 'device_identity_revoked' when amnezia:
            message = 'connection.renewAmneziaBody';
          default:
            return;
        }
      }
    }
    notice = AppNotice(
      titleKey: title,
      messageKey: message,
      arguments: arguments,
      requestId: requestId,
      diagnosticCode: shown.diagnosticCode,
    );
  }
}
