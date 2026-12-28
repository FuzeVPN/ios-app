part of 'app_controller.dart';

/// Stealth mode (stealth-api.md, « Pour les applications »): WireGuard stays
/// the engine, and the native Xray envelope carries it to a stealth entry.
/// The app reads whether the mode is offered (GET /v1/me/stealth), asks for
/// the current device's entries (POST /v1/devices/{id}/stealth) and hands
/// their raw body to native code, which checks it again and keeps it
/// encrypted: only metadata comes back. What is known belongs to one account
/// session (its lineage); the engine linked in the build is read once.
///
/// A failure of these routes is never shown by itself, with two exceptions:
/// an engine too old for the entries, and a connection started while Stealth
/// was the protocol shown, which fails (stealth_entries_unavailable) rather
/// than go on without the entries it needs. Automatic without the mode on
/// offer, and WireGuard, connect exactly as before.
extension VpnStealth on VpnAppController {
  StealthApiRepository? get _stealthApi =>
      _capability<StealthApiRepository>(_api);

  StealthNativeGateway? get _stealthGateway =>
      _capability<StealthNativeGateway>(_tunnel);

  bool get _stealthSupported => _stealthApi != null && _stealthGateway != null;

  /// The current session's state, or null when nothing was read for it.
  _StealthState? get _stealth {
    final _StealthState? state = _stealthState;
    final SessionOperation operation = _sessionOperation;
    return state != null &&
            operation.isCurrent &&
            identical(state.lineage, operation.lineage) &&
            state.accountId == profile?.userId
        ? state
        : null;
  }

  _StealthState? _stealthStateForSession() {
    final _StealthState? current = _stealth;
    if (current != null) return current;
    final String? account = profile?.userId;
    final SessionOperation operation = _sessionOperation;
    if (_disposed || account == null || !operation.isCurrent) return null;
    return _stealthState = _StealthState(operation.lineage, account);
  }

  /// What is known of the offer (contract §0). Refused: this build has no
  /// engine or one the API no longer accepts, or the API refused the mode to
  /// the account or its entries to the device for good. Unknown: neither the
  /// API nor this device's entries said yet, or the API has no entry to give
  /// for now (409 stealth_unavailable); the next connection asks again.
  _StealthOffer get _stealthOffer {
    final StealthEngineStatus? status = _stealthEngineStatus;
    final StealthEngineVersion? engine = status?.version;
    final _StealthState? state = _stealth;
    if (!_stealthSupported ||
        (status != null && engine == null) ||
        state?.loginRequired == true) {
      return _StealthOffer.refused;
    }
    if (engine == null || state == null) return _StealthOffer.unknown;
    final String? device = currentDeviceId;
    // The API also refuses its entries to a device that was removed: the next
    // connection registers another one, even after one that failed.
    final bool removed = _deviceListKnown && currentDevice == null;
    if ((!removed && state.refusedDevices.contains(device)) ||
        state.outdatedEngines[device] == engine ||
        state.engineTooOld(engine)) {
      return _StealthOffer.refused;
    }
    if (_stealthCacheValid(state, device)) return _StealthOffer.made;
    if (state.availability?.available != true) {
      return state.availabilityAnswered
          ? _StealthOffer.refused
          : _StealthOffer.unknown;
    }
    return state.unavailableDevices.contains(device)
        ? _StealthOffer.unknown
        : _StealthOffer.made;
  }

  /// Known to be refused, whatever the location.
  bool get stealthRefused => _stealthOffer == _StealthOffer.refused;

  /// The mode is offered: the API offers it to the account, or the current
  /// device keeps entries still valid. Only then does the app use or suggest
  /// it by itself.
  bool get stealthProposable => _stealthOffer == _StealthOffer.made;

  /// An unavailable manual choice stays selected. Only Automatic can
  /// negotiate a different engine or transport.
  ProtocolPreference get effectiveProtocolPreference => protocolPreference;

  /// The mode needs a newer engine, so a newer app: the API's minimum is
  /// above it, or it refused this device's request with this engine.
  bool get stealthUpdateRequired {
    final StealthEngineVersion? engine = _stealthEngineStatus?.version;
    final _StealthState? state = _stealth;
    if (engine == null || state == null) return false;
    return state.outdatedEngines[currentDeviceId] == engine ||
        (state.availability?.available == true && state.engineTooOld(engine));
  }

  /// A location Stealth may serve (contract §3.2): it offers WireGuard and is
  /// open to a new enrolment with an entry, or it is the device's current
  /// location, or the one its cached entries serve. The entries request
  /// decides, and an offer not read yet refuses no location: the choice stays
  /// open to the user unless it is known to be refused. A tunnel in place is
  /// not given up for what only a connection can tell.
  bool isStealthLocation(Location location) {
    final _StealthOffer offer = _stealthOffer;
    final protectTunnel = isConnected || tunnelState.isReconnecting;
    if (!location.supports(VpnProtocol.wireGuard) ||
        offer == _StealthOffer.refused ||
        (offer == _StealthOffer.unknown && protectTunnel)) {
      return false;
    }
    final _StealthState? state = _stealth;
    if (state == null || (!state.availabilityAnswered && !protectTunnel)) {
      return true;
    }
    // When only a cache offers Stealth, it must serve this location. The
    // device's current location alone cannot supply new entries then.
    final availability = state.availability;
    final _StealthCache? cache = state.cache;
    return (availability != null &&
            availability.available &&
            (availability.locationIds.contains(location.id) ||
                activeDeviceLocation?.id == location.id)) ||
        (cache?.locationId == location.id &&
            _stealthCacheValid(state, currentDeviceId));
  }

  /// The engine of this build (a build constant), read once; null without
  /// one, or while it cannot be read.
  Future<StealthEngineVersion?> _stealthEngineVersion() async {
    if (!_stealthSupported) return null;
    final StealthEngineStatus? known = _stealthEngineStatus;
    if (known != null) return known.version;
    try {
      final StealthEngineStatus status = await _stealthGateway!.stealthEngine();
      _stealthEngineStatus = status;
      return status.version;
    } catch (_) {
      // Read again at the next occasion.
      return null;
    }
  }

  // A prepared gateway can reject a cache if its WireGuard profile is gone.
  bool get _canUseWireGuardCache =>
      _preparedGateway == null ||
      !_deviceListKnown ||
      _activeWireGuard(currentDevice);

  bool _stealthCacheValid(_StealthState state, String? device) =>
      device != null &&
      state.cache?.deviceId == device &&
      _canUseWireGuardCache &&
      state.cache!.status.usableAt(DateTime.now());

  bool _stealthCacheServes(_StealthState state, _StealthTarget target) =>
      _stealthCacheValid(state, target.deviceId) &&
      state.cache!.matches(target);

  bool _stealthDeviceCurrent(_StealthState state, _StealthTarget target) =>
      !_disposed &&
      identical(_stealth, state) &&
      currentDeviceId == target.deviceId &&
      state.accountId == target.accountId;

  bool _stealthTargetCurrent(_StealthState state, _StealthTarget target) =>
      _stealthDeviceCurrent(state, target) &&
      _canUseWireGuardCache &&
      (_preparedGateway == null || selectedLocation?.id == target.locationId) &&
      _stealthRefreshTarget(state) == target;

  // Automatic may load stealth entries directly in the native bridge.
  // Remove entries that this engine has been explicitly forbidden to use.
  // A 409 stealth_unavailable or available:false is not such a refusal.
  Future<void> _discardBlockedEntries(_StealthState state) async {
    if (_preparedGateway == null || !identical(_stealth, state)) return;
    state.cache = null;
    await _stealthGateway!.clearStealthEntries(accountId: state.accountId);
  }

  /// GET /v1/me/stealth. A 404 is an API older than the mode; 409
  /// account_login_required keeps the mode from this session; any other
  /// failure (429, 409 account_changed_concurrently, 500, the network) keeps
  /// what was known.
  Future<void> _readStealthAvailability(_StealthState state) async {
    final StealthApiRepository api = _stealthApi!;
    try {
      final StealthAvailability answer = await _authorized(
        api.stealthAvailability,
      );
      if (!identical(_stealth, state)) return;
      state
        ..availability = answer
        ..availabilityAnswered = true
        ..loginRequired = false;
      final StealthEngineVersion? minimum = answer.engineMinVersion;
      if (minimum != null) {
        state.engineMinimum = minimum;
        final engine = _stealthEngineStatus?.version;
        if (engine != null && !engine.isAtLeast(minimum)) {
          await _discardBlockedEntries(state);
        }
      }
    } on ApiFailure catch (error) {
      if (!identical(_stealth, state)) return;
      _schedulePreparationRetry(error);
      if (error is ApiException && error.statusCode == 404) {
        state
          ..availability = null
          ..availabilityAnswered = true;
      } else if (error.code == 'account_login_required') {
        state
          ..loginRequired = true
          ..availabilityAnswered = true;
        await _discardBlockedEntries(state);
      }
    }
  }

  /// [_readStealthAvailability], one at a time per session: an occasion
  /// that comes while a read is under way shares it. It never fails: what
  /// was known stays (the session that ended meanwhile is checked by the
  /// caller).
  Future<void> _readStealthAvailabilityOnce(_StealthState state) =>
      state.availabilityRead ??= _readStealthAvailability(state)
          .then<void>((_) {}, onError: (Object _, StackTrace _) {})
          .whenComplete(() => state.availabilityRead = null);

  /// What native code keeps for [device]: metadata only, with the location
  /// and the destination (`IPv4:51820`) the entries serve.
  Future<void> _readStealthCache(
    _StealthState state,
    String accountId,
    String device,
  ) async {
    final StealthCacheStatus? status;
    try {
      status = await _stealthGateway!.stealthStatus(
        accountId: accountId,
        deviceId: device,
      );
    } catch (_) {
      // Unknown: what was known stays.
      return;
    }
    if (!identical(_stealth, state) || currentDeviceId != device) return;
    if (status == null) {
      if (state.cache?.deviceId == device) state.cache = null;
      return;
    }
    state.cache = _StealthCache(
      deviceId: device,
      locationId: status.locationId,
      destination: status.destination,
      status: status,
    );
  }

  /// Whether to ask for [target]'s entries now: the mode is offered to an
  /// engine this recent, the device's entries were not refused, nothing
  /// holds the request back (Retry-After, a location change in progress,
  /// the same entries handed out after a failure), and the cache does not
  /// serve the target or is due. [occasion]: a connection, which asks again
  /// after stealth_unavailable. [afterFailure]: every candidate failed.
  bool _stealthEntriesWanted(
    _StealthState state,
    _StealthTarget target,
    StealthEngineVersion engine, {
    required bool occasion,
    bool afterFailure = false,
  }) {
    final DateTime now = DateTime.now();
    final String device = target.deviceId;
    final same = state.sameEntries;
    final bool serves = _stealthCacheServes(state, target);
    if (state.loginRequired ||
        state.availability?.acceptsEngine(engine) != true ||
        state.refusedDevices.contains(device) ||
        state.outdatedEngines[device] == engine ||
        state.rejectedRequests.contains('$device/$engine') ||
        (!occasion && state.unavailableDevices.contains(device)) ||
        state.notBefore?.isAfter(now) == true ||
        isLocationMigrationPending ||
        (same != null &&
            serves &&
            same.matches(target) &&
            same.status.fingerprint == state.cache!.status.fingerprint &&
            now.isBefore(same.status.refreshAfter))) {
      return false;
    }
    if (afterFailure) return true;
    return !serves || state.cache!.status.refreshDueAt(now);
  }

  /// POST /v1/devices/{id}/stealth, then the raw body to native code. Each
  /// refusal follows the contract; none is shown here, an engine too old
  /// aside: the connection that needed the entries says what it does
  /// without them ([_stealthTransport]).
  Future<void> _requestStealthEntries(
    _StealthState state,
    _StealthTarget target,
    StealthEngineVersion engine, {
    bool afterFailure = false,
  }) async {
    final StealthApiRepository api = _stealthApi!;
    final StealthNativeGateway gateway = _stealthGateway!;
    bool blocked() =>
        _preparedGateway != null &&
        (state.loginRequired || stealthUpdateRequired);
    final previous = state.cache;
    for (var attempt = 0; ; attempt++) {
      try {
        final StealthEntries entries = await _authorized(
          (String token) => api.stealthEntries(
            token: token,
            deviceId: target.deviceId,
            transports: stealthKnownTransports,
            engineVersion: engine,
          ),
        );
        if (!_stealthTargetCurrent(state, target) || blocked()) return;
        final StealthCacheStatus status = await gateway.importStealthEntries(
          accountId: target.accountId,
          locationId: target.locationId,
          destination: target.destination,
          entries: entries,
        );
        if (!_stealthTargetCurrent(state, target)) return;
        if (blocked()) {
          await _discardBlockedEntries(state);
          return;
        }
        state.cache = _StealthCache(
          deviceId: target.deviceId,
          locationId: target.locationId,
          destination: target.destination,
          status: status,
        );
        state.unavailableDevices.remove(target.deviceId);
        // Suppress repeats only while the identical entries are still
        // cached for this device, location and WireGuard endpoint.
        state.sameEntries =
            afterFailure &&
                previous?.matches(target) == true &&
                previous!.status.fingerprint == status.fingerprint
            ? state.cache
            : null;
        return;
      } on ApiFailure catch (error) {
        // A new destination cancels the old request's retry and local
        // unavailability. Device refusals and Retry-After still apply.
        if (!_stealthDeviceCurrent(state, target)) return;
        if (error.code == 'account_changed_concurrently' && attempt == 0) {
          if (!_stealthTargetCurrent(state, target)) return;
          continue;
        }
        await _noteStealthRefusal(state, target, engine, error);
        return;
      } on NativeVpnException {
        // stealth_entries_invalid, or storage: the cache stays as it was.
        return;
      }
    }
  }

  Future<void> _noteStealthRefusal(
    _StealthState state,
    _StealthTarget target,
    StealthEngineVersion engine,
    ApiFailure error,
  ) async {
    final String device = target.deviceId;
    _schedulePreparationRetry(error);
    switch (error) {
      case ApiException(statusCode: 404) ||
          ApiFailure(code: 'device_not_wireguard'):
        // Never asked again for this device, whose entries are dropped.
        state
          ..refusedDevices.add(device)
          ..cache = null;
        await _safe<void>(
          _stealthGateway!.clearStealthEntries(accountId: target.accountId),
        );
        // The API does not know the device, or its WireGuard profile, as
        // this session does.
        if (_stealthDeviceCurrent(state, target)) {
          _doubtDevices();
          _prepareProfilesInBackground();
        }
      case ApiFailure(code: 'stealth_unavailable'):
        // Nothing new: the cache serves while valid; without it, no stealth
        // for this device until the next connection or location change.
        if (_stealthTargetCurrent(state, target) &&
            !_stealthCacheValid(state, device)) {
          state.unavailableDevices.add(device);
        }
      case ApiFailure(code: 'stealth_engine_outdated'):
        state.outdatedEngines[device] = engine;
        notice ??= _controllerNotice('stealth_update_required');
        await _discardBlockedEntries(state);
      case ApiFailure(code: 'account_login_required'):
        state.loginRequired = true;
        await _discardBlockedEntries(state);
      case ApiFailure(code: 'invalid_json' || 'invalid_stealth_request'):
        // A defect of this app: the same request is never sent again.
        state.rejectedRequests.add('$device/$engine');
      case ApiFailure(statusCode: 429, :final int? retryAfterSeconds):
        state.notBefore = DateTime.now().add(
          Duration(seconds: retryAfterSeconds ?? 60),
        );
      default:
        // 500, the network, a session or account refusal: the cache stays
        // usable while valid, and a later occasion asks again.
        break;
    }
  }

  /// Automatic waits at most this long for the mode: the read of an
  /// availability still unknown, and background work that holds the queue.
  /// Stealth waits for both, since it needs the entries they allow.
  static const Duration _stealthConnectionWait = Duration(seconds: 2);

  // Only these two choices can use the native envelope, online or offline.
  WireGuardTransport? get _requestedEnvelope => const {
    ProtocolPreference.stealth: WireGuardTransport.stealth,
    ProtocolPreference.automatic: WireGuardTransport.auto,
  }[protocolPreference];

  /// Manual Stealth must not downgrade. Automatic may proceed directly.
  Future<WireGuardTransport?> _stealthTransport({
    required _StealthTarget target,
    required void Function() check,
  }) async {
    final transport = _requestedEnvelope;
    if (transport == null) return null;
    final automatic = transport == WireGuardTransport.auto;
    WireGuardTransport? missing() {
      if (!automatic) _refuseStealth();
      return null;
    }

    if (!_stealthSupported) return missing();
    final engine = await _stealthEngineVersion();
    check();
    final state = _stealthStateForSession();
    if (engine == null || state == null) return missing();

    WireGuardTransport? availableTransport() =>
        stealthProposable && _stealthCacheServes(state, target)
        ? transport
        : missing();

    return ConnectionTiming.measure('prepare.stealth', () async {
      // One bound for every wait below, started by the first one.
      Future<void>? bound;
      Future<void> limit() => bound ??= _stealthDelay(_stealthConnectionWait);
      // A late shared read can still serve the next connection.
      if (!state.availabilityAnswered && !state.loginRequired) {
        final Future<void> read = _readStealthAvailabilityOnce(state);
        await (automatic
            ? Future.any<void>(<Future<void>>[read, limit()])
            : read);
        check();
      }
      if (automatic && state.pending > 0) {
        final bool idle = await Future.any<bool>(<Future<bool>>[
          state.idle.then((_) => true),
          limit().then((_) => false),
        ]);
        check();
        if (!idle) {
          // Nothing is read or asked outside the queue: the cache as known
          // decides, and the direct connection is made without it.
          return availableTransport();
        }
      }
      return state.serial(() async {
        check();
        // A connection is an occasion to ask again.
        state.unavailableDevices.remove(target.deviceId);
        await _readStealthCache(state, target.accountId, target.deviceId);
        check();
        if (_stealthEntriesWanted(state, target, engine, occasion: true)) {
          await _requestStealthEntries(state, target, engine);
          check();
        }
        return availableTransport();
      });
    });
  }

  /// Stealth is the protocol shown and nothing serves it: the attempt ends
  /// as native code ends a Stealth start without entries (the tile, the
  /// permanent VPN), before anything is asked of it, never as a direct
  /// connection.
  Never _refuseStealth() =>
      throw const NativeVpnException('stealth_entries_unavailable');

  /// Cached fallback needs a reachable network, a known device and a mode
  /// offered by its cache. A manual Stealth request never becomes Automatic.
  Future<bool> _connectCachedWireGuard({
    required ApiFailure failure,
    required NetworkReachability? reachability,
    required String accountId,
    required Location location,
    required void Function() check,
  }) async {
    final StealthNativeGateway? gateway = _stealthGateway;
    final String? device = currentDeviceId;
    final transport = _requestedEnvelope;
    if (failure is! ApiNetworkException ||
        (reachability != NetworkReachability.online &&
            reachability != NetworkReachability.unvalidated) ||
        gateway == null ||
        device == null ||
        transport == null) {
      return false;
    }
    final bool proposable = await _stealthCacheProposable();
    check();
    if (!proposable || _stealth == null) return false;
    return ConnectionTiming.measure('wireguard.cached_connect', () async {
      await _stopActiveTunnelBeforeChange();
      check();
      await _requestVpnPermission(check);
      check();
      final _StealthTarget? cached = _cachedStealthTarget(
        accountId,
        device,
        location.id,
      );
      _checkLocationChoice();
      try {
        await gateway.connectCachedWireGuard(
          accountId: accountId,
          deviceId: device,
          locationId: location.id,
          transport: transport,
        );
      } on NativeVpnException catch (error) {
        check();
        if (error.code == 'cached_profile_unavailable') return false;
        // Native code verified this profile and tried all its candidates.
        // Refresh its entries once, never restart or change transport.
        if (error.code == 'stealth_handshake_timeout' && cached != null) {
          _stealth?.target = cached;
          _requestStealthAfterFailure();
        }
        rethrow;
      }
      check();
      _stealth?.target = cached;
      return true;
    });
  }

  /// Recover the native destination only for the same device and node.
  _StealthTarget? _cachedStealthTarget(
    String accountId,
    String? device,
    String? locationId, {
    _StealthState? state,
  }) {
    final cache = (state ?? _stealth)?.cache;
    final String? destination = cache?.destination;
    if (cache == null ||
        locationId == null ||
        destination == null ||
        cache.deviceId != device ||
        cache.locationId != locationId) {
      return null;
    }
    return (
      accountId: accountId,
      deviceId: cache.deviceId,
      locationId: locationId,
      destination: destination,
    );
  }

  /// The mode is offered from the entries this device keeps, read again
  /// from native code: the path of a connection without the API.
  Future<bool> _stealthCacheProposable() async {
    final String? account = profile?.userId;
    final String? device = currentDeviceId;
    if (_stealthGateway == null || account == null || device == null) {
      return false;
    }
    if (await _stealthEngineVersion() == null) return false;
    final state = _stealthStateForSession();
    if (state == null) return false;
    await _readStealthCache(state, account, device);
    return stealthProposable && _stealthCacheValid(state, device);
  }

  /// A connection asks for its own entries. Refresh the last target on
  /// admission, on foregrounding or through its matching active tunnel.
  void _refreshStealthInBackground({bool resumed = false}) {
    if (_disposed || !_stealthSupported || !isSignedIn) return;
    final _StealthState? state = _stealthStateForSession();
    // A connection under way asks itself, and its end asks again
    // (_releaseConnectionWork): nothing is queued meanwhile.
    if (state == null || isConnecting) return;
    if (state.refreshing != null || state.pending > 0) {
      // The in-flight entries may belong to the offer before suspension.
      // After they settle, recheck once for the same foreground session.
      if (resumed && state.pending > 0) {
        unawaited(
          (state.refreshing ?? state.idle).then((_) {
            if (!_appInBackground && identical(_stealth, state)) {
              _refreshStealthInBackground();
            }
          }),
        );
      }
      return;
    }
    bool current() => !isConnecting && identical(_stealth, state);
    Future<void> refresh() async {
      final StealthEngineVersion? engine = await _stealthEngineVersion();
      if (engine == null || !current()) return;
      // Outside the queue: a connection that starts meanwhile never waits
      // behind this read on the network.
      await _readStealthAvailabilityOnce(state);
      if (!current()) return;
      await state.serial(() async {
        final String? device = currentDeviceId;
        if (device != null && identical(_stealth, state)) {
          await _readStealthCache(state, state.accountId, device);
        }
        final _StealthTarget? target = _stealthRefreshTarget(state);
        if (target != null &&
            _stealthTargetCurrent(state, target) &&
            !isConnecting &&
            !isDisconnecting &&
            (!isTunnelActive || tunnelState.locationId == target.locationId) &&
            _stealthEntriesWanted(state, target, engine, occasion: false)) {
          await _requestStealthEntries(state, target, engine);
        }
      });
    }

    state.refreshing = refresh()
        .whenComplete(() => state.refreshing = null)
        .then<void>(
          (_) {
            if (!_disposed) notifyListeners();
          },
          onError: (Object _, StackTrace _) {
            // A background read changes nothing it could not finish.
          },
        );
  }

  /// The target of a background request: the last one this app connected,
  /// or else, while a WireGuard tunnel runs at the location of the cached
  /// entries (started by native code alone, or before this process), those
  /// entries' own device, location and destination.
  _StealthTarget? _stealthRefreshTarget(_StealthState state) {
    final target = state.target;
    if (_preparedGateway == null) {
      if (protocolPreference == ProtocolPreference.amneziaWg) return null;
      // A legacy gateway without an envelope can only refresh its last cache.
      if (target != null &&
          _requestedEnvelope == null &&
          state.cache?.matches(target) != true) {
        return null;
      }
    }
    if (target != null) return target;
    if (!isTunnelActive || tunnelState.protocol != VpnProtocol.wireGuard) {
      return null;
    }
    return _cachedStealthTarget(
      state.accountId,
      currentDeviceId,
      tunnelState.locationId,
      state: state,
    );
  }

  /// A tunnel is proven: entries past their refresh date are asked again.
  void _refreshStealthAfterConnection() {
    final state = _stealth;
    final cache = state?.cache;
    if (_preparedGateway != null && !isConnecting && !isDisconnecting) {
      // A manual first activation, a completed migration, or a network
      // blocked before the tunnel came up can leave a sibling missing.
      if (!_activeWireGuard(currentDevice) ||
          (amneziaProposable && !hasAmneziaProfile)) {
        _prepareProfilesInBackground(afterRegistration: true);
      }
      if (state != null &&
          state.target != null &&
          !_stealthCacheServes(state, state.target!) &&
          !state.unavailableDevices.contains(currentDeviceId)) {
        _refreshStealthInBackground();
        return;
      }
    }
    if (cache != null &&
        cache.deviceId == currentDeviceId &&
        cache.status.refreshDueAt(DateTime.now())) {
      _refreshStealthInBackground();
    }
  }

  /// Every stealth candidate failed (stealth_handshake_timeout): the entries
  /// are asked once more, directly since no tunnel runs, once per failure.
  void _requestStealthAfterFailure() {
    final _StealthState? state = _stealth;
    final _StealthTarget? target = state?.target;
    final StealthEngineVersion? engine = _stealthEngineStatus?.version;
    if (state == null ||
        target == null ||
        engine == null ||
        !_stealthTargetCurrent(state, target)) {
      return;
    }
    state.serial(() async {
      if (_stealthTargetCurrent(state, target) &&
          _stealthEntriesWanted(
            state,
            target,
            engine,
            occasion: true,
            afterFailure: true,
          )) {
        await _requestStealthEntries(state, target, engine, afterFailure: true);
      }
    }).ignore();
  }
}

/// See [VpnStealth._stealthOffer].
enum _StealthOffer { refused, unknown, made }

/// What this app knows of the stealth mode during one account session.
class _StealthState {
  _StealthState(this.lineage, this.accountId);

  final Object lineage;
  final String accountId;

  /// The last answer of GET /v1/me/stealth; null until one is read, or once
  /// the API answered 404 (older than the mode).
  StealthAvailability? availability;

  /// The API answered GET /v1/me/stealth for this session: the mode, 404 or
  /// 409 account_login_required. Until then the availability is unknown,
  /// and a connection reads it, briefly.
  bool availabilityAnswered = false;

  /// The read of GET /v1/me/stealth under way, shared.
  Future<void>? availabilityRead;

  /// A background refresh is under way (its read, then its queued work).
  Future<void>? refreshing;

  /// The engine minimum of the last answer that offered the mode.
  StealthEngineVersion? engineMinimum;

  bool engineTooOld(StealthEngineVersion engine) =>
      engineMinimum != null && !engine.isAtLeast(engineMinimum!);

  /// 409 account_login_required: the mode is not offered to this session.
  bool loginRequired = false;

  /// The current device's entries, as native code keeps them.
  _StealthCache? cache;

  /// The device and location of this app's last WireGuard configuration,
  /// with its destination: the only target entries are imported for.
  _StealthTarget? target;

  /// 404 and 409 device_not_wireguard: never asked again for these devices.
  final Set<String> refusedDevices = <String>{};

  /// 409 stealth_engine_outdated: the engine refused, per device.
  final Map<String, StealthEngineVersion> outdatedEngines =
      <String, StealthEngineVersion>{};

  /// 409 stealth_unavailable without valid entries: until the next
  /// connection or location change.
  final Set<String> unavailableDevices = <String>{};

  /// 400: requests (device/engine) never sent again.
  final Set<String> rejectedRequests = <String>{};

  /// 429: no request before this time.
  DateTime? notBefore;

  /// The same entries handed out again after a failure.
  _StealthCache? sameEntries;

  /// Work on the mode runs one step after the other, so that two occasions
  /// never send the same request twice.
  Future<void> _queue = Future<void>.value();
  int pending = 0;

  /// Completes once the work queued so far is done; never fails.
  Future<void> get idle => _queue;

  Future<T> serial<T>(Future<T> Function() action) {
    pending++;
    final Future<T> result = _queue.then((_) => action()).whenComplete(() {
      pending--;
    });
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

/// A device's cached entries: native metadata, with the location and the
/// destination they serve (null only for an answer that does not name it,
/// which then serves no target).
class _StealthCache {
  const _StealthCache({
    required this.deviceId,
    required this.locationId,
    required this.status,
    this.destination,
  });

  final String deviceId;
  final String? locationId;
  final String? destination;
  final StealthCacheStatus status;

  bool matches(_StealthTarget target) =>
      deviceId == target.deviceId &&
      locationId == target.locationId &&
      destination == target.destination;
}

/// Two registrations for the same device may have different locations or
/// WireGuard endpoints. Compare the whole target, including on late replies.
typedef _StealthTarget = ({
  String accountId,
  String deviceId,
  String locationId,
  String destination,
});
