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
      _api is StealthApiRepository ? _api as StealthApiRepository : null;

  StealthNativeGateway? get _stealthGateway =>
      _tunnel is StealthNativeGateway ? _tunnel as StealthNativeGateway : null;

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
    if (_stealthApi == null ||
        _stealthGateway == null ||
        (status != null && engine == null) ||
        (state?.loginRequired ?? false)) {
      return _StealthOffer.refused;
    }
    if (engine == null || state == null) return _StealthOffer.unknown;
    final String? device = currentDeviceId;
    // The API also refuses its entries to a device that was removed: the next
    // connection registers another one, even after one that failed.
    final bool removed = _deviceListKnown && currentDevice == null;
    if (device != null &&
        (!removed && state.refusedDevices.contains(device) ||
            state.outdatedEngines[device] == engine)) {
      return _StealthOffer.refused;
    }
    final StealthEngineVersion? minimum = state.engineMinimum;
    if (minimum != null && !engine.isAtLeast(minimum)) {
      return _StealthOffer.refused;
    }
    if (_stealthCacheValid(state, device)) return _StealthOffer.made;
    if (state.availability?.available != true) {
      return state.availabilityAnswered
          ? _StealthOffer.refused
          : _StealthOffer.unknown;
    }
    return device != null && state.unavailableDevices.contains(device)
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
    final String? device = currentDeviceId;
    if (device != null && state.outdatedEngines[device] == engine) return true;
    final StealthEngineVersion? minimum = state.engineMinimum;
    return state.availability?.available == true &&
        minimum != null &&
        !engine.isAtLeast(minimum);
  }

  /// A location Stealth may serve (contract §3.2): it offers WireGuard and is
  /// open to a new enrolment with an entry, or it is the device's current
  /// location, or the one its cached entries serve. The entries request
  /// decides, and an offer not read yet refuses no location: the choice stays
  /// open to the user unless it is known to be refused. A tunnel in place is
  /// not given up for what only a connection can tell.
  bool isStealthLocation(Location location) {
    final _StealthOffer offer = _stealthOffer;
    if (!location.supports(VpnProtocol.wireGuard) ||
        offer == _StealthOffer.refused ||
        (offer == _StealthOffer.unknown && isConnected)) {
      return false;
    }
    final _StealthState? state = _stealth;
    if (state == null || (!state.availabilityAnswered && !isConnected)) {
      return true;
    }
    final _StealthCache? cache = state.cache;
    return (state.availability?.locationIds.contains(location.id) ?? false) ||
        activeDeviceLocation?.id == location.id ||
        (cache != null &&
            _stealthCacheValid(state, currentDeviceId) &&
            cache.locationId == location.id);
  }

  /// The engine of this build (a build constant), read once; null without
  /// one, or while it cannot be read.
  Future<StealthEngineVersion?> _stealthEngineVersion() async {
    final StealthNativeGateway? gateway = _stealthGateway;
    if (gateway == null || _stealthApi == null) return null;
    final StealthEngineStatus? known = _stealthEngineStatus;
    if (known != null) return known.version;
    try {
      final StealthEngineStatus status = await gateway.stealthEngine();
      _stealthEngineStatus = status;
      return status.version;
    } catch (_) {
      // Read again at the next occasion.
      return null;
    }
  }

  bool _stealthCacheValid(_StealthState state, String? device) {
    final _StealthCache? cache = state.cache;
    return device != null &&
        (_preparedGateway == null ||
            !_deviceListKnown ||
            _activeWireGuard(currentDevice)) &&
        cache != null &&
        cache.deviceId == device &&
        cache.status.usableAt(DateTime.now());
  }

  /// The cache serves [target]: same device, location and destination, and
  /// entries still valid (native code checks it again).
  bool _stealthCacheServes(_StealthState state, _StealthTarget target) {
    final _StealthCache? cache = state.cache;
    return _stealthCacheValid(state, target.deviceId) && cache!.matches(target);
  }

  bool _stealthDeviceCurrent(_StealthState state, _StealthTarget target) =>
      !_disposed &&
      identical(_stealth, state) &&
      currentDeviceId == target.deviceId &&
      profile?.userId == target.accountId;

  bool _stealthTargetCurrent(_StealthState state, _StealthTarget target) =>
      _stealthDeviceCurrent(state, target) &&
      (_preparedGateway == null ||
          (selectedLocation?.id == target.locationId &&
              (!_deviceListKnown || _activeWireGuard(currentDevice)))) &&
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
    final StealthAvailability? availability = state.availability;
    final _StealthCache? same = state.sameEntries;
    final bool serves = _stealthCacheServes(state, target);
    if (availability == null ||
        state.loginRequired ||
        !availability.acceptsEngine(engine) ||
        state.refusedDevices.contains(device) ||
        state.outdatedEngines[device] == engine ||
        state.rejectedRequests.contains('$device/$engine') ||
        (!occasion && state.unavailableDevices.contains(device)) ||
        (state.notBefore?.isAfter(now) ?? false) ||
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
    final _StealthCache? previous = state.cache;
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
        if (!_stealthTargetCurrent(state, target) ||
            (_preparedGateway != null &&
                (state.loginRequired || stealthUpdateRequired))) {
          return;
        }
        final StealthCacheStatus status = await gateway.importStealthEntries(
          accountId: target.accountId,
          locationId: target.locationId,
          destination: target.destination,
          entries: entries,
        );
        if (!_stealthTargetCurrent(state, target)) return;
        if (_preparedGateway != null &&
            (state.loginRequired || stealthUpdateRequired)) {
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
                previous != null &&
                previous.matches(target) &&
                previous.status.fingerprint == status.fingerprint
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

  /// A manual request always needs valid entries for this exact target.
  /// Automatic can still negotiate direct engines when no entries are ready.
  Future<WireGuardTransport?> _stealthTransport({
    required _StealthTarget target,
    required void Function() check,
  }) async {
    final ProtocolPreference preference = protocolPreference;
    if (preference != ProtocolPreference.automatic &&
        preference != ProtocolPreference.stealth) {
      return null;
    }
    if (_stealthApi == null || _stealthGateway == null) {
      if (preference == ProtocolPreference.stealth) _refuseStealth();
      return null;
    }
    final StealthEngineVersion? engine = await _stealthEngineVersion();
    check();
    final _StealthState? state = _stealthStateForSession();
    if (engine == null || state == null) {
      if (preference == ProtocolPreference.stealth) _refuseStealth();
      return null;
    }
    return ConnectionTiming.measure('prepare.stealth', () async {
      // One bound for every wait below, started by the first one.
      Future<void>? bound;
      Future<void> limit() => bound ??= _stealthDelay(_stealthConnectionWait);
      // Unknown (the read at startup or at the return failed): one read,
      // shared with a background one under way. Automatic never waits for
      // it longer than the bound, and its answer, even late, is kept for
      // the next time. Stealth, which needs the entries this answer allows,
      // waits for it.
      if (!state.availabilityAnswered && !state.loginRequired) {
        final Future<void> read = _readStealthAvailabilityOnce(state);
        await (preference == ProtocolPreference.automatic
            ? Future.any<void>(<Future<void>>[read, limit()])
            : read);
        check();
      }
      if (preference == ProtocolPreference.automatic && state.pending > 0) {
        final bool idle = await Future.any<bool>(<Future<bool>>[
          state.idle.then((_) => true),
          limit().then((_) => false),
        ]);
        check();
        if (!idle) {
          // Nothing is read or asked outside the queue: the cache as known
          // decides, and the direct connection is made without it.
          return stealthProposable && _stealthCacheServes(state, target)
              ? WireGuardTransport.auto
              : null;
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
        if (!stealthProposable || !_stealthCacheServes(state, target)) {
          if (preference == ProtocolPreference.stealth) _refuseStealth();
          return null;
        }
        return preference == ProtocolPreference.stealth
            ? WireGuardTransport.stealth
            : WireGuardTransport.auto;
      });
    });
  }

  /// Stealth is the protocol shown and nothing serves it: the attempt ends
  /// as native code ends a Stealth start without entries (the tile, the
  /// permanent VPN), before anything is asked of it, never as a direct
  /// connection.
  Never _refuseStealth() =>
      throw const NativeVpnException('stealth_entries_unavailable');

  /// The API cannot be reached while a network is present (online, or
  /// without Android's validation, which censored networks often block):
  /// Automatic and Stealth start this device's last validated WireGuard
  /// profile for [location], without the API, when the mode is offered.
  /// False when this does not apply or native code holds no such profile
  /// (cached_profile_unavailable): [failure] is then shown. Stealth asks
  /// for Stealth whatever location its entries serve: native code decides,
  /// and its refusal (stealth_entries_unavailable) ends the attempt; the
  /// profile is never started as Automatic instead. Once started, the
  /// entries are renewed through the tunnel like after a connection with
  /// the API.
  Future<bool> _connectCachedWireGuard({
    required ApiFailure failure,
    required NetworkReachability? reachability,
    required String accountId,
    required Location location,
    required void Function() check,
  }) async {
    final StealthNativeGateway? gateway = _stealthGateway;
    final String? device = currentDeviceId;
    final ProtocolPreference preference = protocolPreference;
    if (failure is! ApiNetworkException ||
        (reachability != NetworkReachability.online &&
            reachability != NetworkReachability.unvalidated) ||
        gateway == null ||
        device == null ||
        (preference != ProtocolPreference.automatic &&
            preference != ProtocolPreference.stealth) ||
        selectedProtocol != VpnProtocol.wireGuard) {
      return false;
    }
    final bool proposable = await _stealthCacheProposable();
    check();
    if (!proposable || _stealth == null) return false;
    // The mode is offered here, so the screen shows the saved choice.
    final WireGuardTransport transport =
        preference == ProtocolPreference.stealth
        ? WireGuardTransport.stealth
        : WireGuardTransport.auto;
    return ConnectionTiming.measure('wireguard.cached_connect', () async {
      await _stopActiveTunnelBeforeChange();
      check();
      final bool granted = await ConnectionTiming.measure(
        'permission.android',
        _tunnel.requestVpnPermission,
      );
      check();
      if (!granted) throw _ControllerFailure(await _vpnPermissionRefusal());
      final _StealthTarget? cached = _cachedStealthTarget(
        accountId,
        device,
        location.id,
      );
      _checkP2pChoice();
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

  /// A start without the API: the entries kept for [device] at [locationId]
  /// become the target of the next requests, through the tunnel, as POST
  /// /v1/devices sets it. Their destination is the one native code keeps
  /// them for; it checks it again at each start.
  _StealthTarget? _cachedStealthTarget(
    String accountId,
    String device,
    String locationId,
  ) {
    final _StealthCache? cache = _stealth?.cache;
    final String? destination = cache?.destination;
    if (cache == null ||
        destination == null ||
        cache.deviceId != device ||
        cache.locationId != locationId) {
      return null;
    }
    return (
      accountId: accountId,
      deviceId: device,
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
    final _StealthState? state = _stealthStateForSession();
    if (state == null) return false;
    await _readStealthCache(state, account, device);
    return stealthProposable && _stealthCacheValid(state, device);
  }

  /// An admitted session (startup included), a return to the foreground, a
  /// connection proven while the entries are due: the mode is read again,
  /// and the entries of the last device and location this app connected (or
  /// of the tunnel running at the cached entries' location) are asked when
  /// wanted, through the tunnel when it runs. Never during a connection,
  /// which asks itself, nor during a disconnection.
  void _refreshStealthInBackground() {
    if (_disposed ||
        _stealthApi == null ||
        _stealthGateway == null ||
        !isSignedIn) {
      return;
    }
    final _StealthState? state = _stealthStateForSession();
    // A connection under way asks itself, and its end asks again
    // (_releaseConnectionWork): nothing is queued meanwhile.
    if (state == null ||
        state.refreshing ||
        state.pending > 0 ||
        isConnecting) {
      return;
    }
    state.refreshing = true;
    Future<void> refresh() async {
      final StealthEngineVersion? engine = await _stealthEngineVersion();
      if (engine == null || !identical(_stealth, state) || isConnecting) {
        return;
      }
      // Outside the queue: a connection that starts meanwhile never waits
      // behind this read on the network.
      await _readStealthAvailabilityOnce(state);
      if (!identical(_stealth, state) || isConnecting) return;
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

    unawaited(
      refresh()
          .whenComplete(() => state.refreshing = false)
          .then<void>(
            (_) {
              if (!_disposed) notifyListeners();
            },
            onError: (Object _, StackTrace _) {
              // A background read changes nothing it could not finish.
            },
          ),
    );
  }

  /// The target of a background request: the last one this app connected,
  /// or else, while a WireGuard tunnel runs at the location of the cached
  /// entries (started by native code alone, or before this process), those
  /// entries' own device, location and destination.
  _StealthTarget? _stealthRefreshTarget(_StealthState state) {
    if (_preparedGateway == null &&
        protocolPreference == ProtocolPreference.amneziaWg) {
      return null;
    }
    final _StealthTarget? target = state.target;
    final _StealthCache? cache = state.cache;
    if (target != null) {
      // Prepared entries belong to the device, independently of the
      // selected protocol. An older gateway can only refresh its last cache.
      if (_preparedGateway == null &&
          (protocolPreference == ProtocolPreference.wireGuard ||
              protocolPreference == ProtocolPreference.openVpn) &&
          cache?.matches(target) != true) {
        return null;
      }
      return target;
    }
    final String? location = cache?.locationId;
    final String? destination = cache?.destination;
    if (cache == null ||
        location == null ||
        destination == null ||
        cache.deviceId != currentDeviceId ||
        !isTunnelActive ||
        tunnelState.protocol != VpnProtocol.wireGuard ||
        tunnelState.locationId != location) {
      return null;
    }
    return (
      accountId: state.accountId,
      deviceId: cache.deviceId,
      locationId: location,
      destination: destination,
    );
  }

  /// A tunnel is proven: entries past their refresh date are asked again.
  void _refreshStealthAfterConnection() {
    final _StealthState? state = _stealth;
    final _StealthCache? cache = state?.cache;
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
    if (state != null &&
        cache != null &&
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
    unawaited(
      state
          .serial(() async {
            if (!_stealthTargetCurrent(state, target) ||
                !_stealthEntriesWanted(
                  state,
                  target,
                  engine,
                  occasion: true,
                  afterFailure: true,
                )) {
              return;
            }
            await _requestStealthEntries(
              state,
              target,
              engine,
              afterFailure: true,
            );
          })
          .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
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
  bool refreshing = false;

  /// The engine minimum of the last answer that offered the mode.
  StealthEngineVersion? engineMinimum;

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
