part of 'app_controller.dart';

extension VpnLocationChange on VpnAppController {
  /// Opaque account-session identity for a confirmation dialog's ABA guard.
  Object get locationChangeSessionIdentity => _sessionOperation;

  bool get isChangingLocation => _locationChangeOperation != null;

  /// The confirmed location change still running, for its progress card.
  LocationChangeProgress? get locationChangeProgress {
    final change = _locationChangeOperation;
    if (change == null || !change.isCurrent) return null;
    return LocationChangeProgress(
      sourceLocationId: change.sourceLocationId,
      targetLocationId: change.targetLocationId,
      protocol: change.preference.engine,
      activating: change.activating,
    );
  }

  /// Whether the connection page shows the location-change card: a server
  /// migration, or any OpenVPN change, with or without one. A WireGuard change
  /// takes under a second and the connection card already states it.
  bool get showsLocationChangeProgress =>
      locationMigration != null ||
      locationChangeProgress?.protocol == VpnProtocol.openVpn;

  /// A server migration is under way and nothing follows it any more: its
  /// follow failed or reached its limit. No tunnel runs either, so that
  /// resuming it is all there is to do, and the main button offers it.
  bool get canResumeLocationMigration =>
      isLocationMigrationPending && _migrationWorkIdle && !isTunnelActive;

  // Following automatically and resuming by hand share the same exclusion
  // rules. Each path still decides which tunnel states allow it to proceed.
  bool get _migrationWorkIdle =>
      !isStartingLocationMigration &&
      _identityWorkIdle &&
      !isDisconnecting;

  // The server reported its new node activating, or ready, during this change:
  // the card never goes back to its preparation step afterwards.
  void _noteLocationChangeActivation() {
    _locationChangeOperation?.activating = true;
  }

  // An AmneziaWG profile no longer holds the device at its location: the
  // move releases it ([_releaseAmneziaForMove]).
  bool get canChangeLocation =>
      _canConnectAtLocation && !amneziaRenewalRequired;

  bool get _canConnectAtLocation =>
      _canChangeVpnSetup &&
      _sessionOperation.isCurrent &&
      isSignedIn &&
      _session != null &&
      sessionTermination == null &&
      openVpnRevocation == null &&
      // Allow an expired guest to renew before any stop.
      (_sessionLive(_session!) ||
          (_guestSessionNearExpiry &&
              _guestApi != null &&
              _guestStore != null &&
              _sessionStore is GuestSessionRenewalStore)) &&
      (!isTunnelActive || isConnected || tunnelState.isReconnecting);

  void _finishLocationChange(_LocationChangeOperation change) {
    change.finished = true;
    _locationChangeOperation = null;
    // Selecting a destination is provisional until the new enrolment is
    // marked. If it never got that far (or a refusal restored the marker),
    // the previous key/location pair still owns the next unattended retry.
    final pending = _firstRegistration;
    if (pending == null ||
        currentDeviceId != null ||
        selectedLocation?.id != change.targetLocationId ||
        pending.at.id == change.targetLocationId) {
      return;
    }
    _firstRegistration = (
      at: pending.at,
      generation: _locationSelectionGeneration,
    );
    selectedLocation = _listed(pending.at.id) ?? _keep(pending.at);
    _preferredLocationId = pending.at.id;
  }

  void _cancelLocationChange() {
    final change = _locationChangeOperation;
    final migration = _migrationContext;
    final saved = migration?.value;
    final held = _heldMigrationFollow;
    change?.invalidate();
    // The abandoned continuation keeps its own object and stops at its next
    // check; controls are released now, not when its request returns.
    if (change != null) _finishLocationChange(change);
    _networkAttemptEpoch++;
    // A cancelled migration may finish server-side, but its stale completion
    // must never continue this connection or replace a newer screen's state.
    _resetMigration();
    _releaseConnectionWork();
    // Keep a known server-side migration visible and locked after cancelling
    // this continuation. Rebind only its record; the old asynchronous owner
    // stays invalid and cannot restart a tunnel.
    if (migration != null && saved != null && migration.isAccountCurrent) {
      final rebound = _migrationScope()..value = saved;
      // A follow a running tunnel held stays held: this stop or cancellation
      // is what may let it start ([_followMigrationHeldByTunnel]).
      if (held != null && identical(held.context, migration)) {
        _heldMigrationFollow = (
          context: rebound,
          migrationId: held.migrationId,
        );
      }
    }
  }

  /// A refresh may have changed the row while the confirmation was open.
  /// Keep the previous tunnel and explain the refusal on the locations tab.
  Location? validateLocationChoice(
    Location location, {
    required bool requireP2p,
  }) {
    return _validateOfferedLocation(location, _listed(location.id), requireP2p);
  }

  Location? _validateOfferedLocation(
    Location location,
    Location? current,
    bool requireP2p,
  ) {
    if (current != null && (!requireP2p || current.p2pAllowed)) return current;
    _refuseLocationChoice(location, p2p: current != null);
    return null;
  }

  void _refuseLocationChoice(Location location, {required bool p2p}) {
    notice = _locationsFailure = AppNotice(
      titleKey: p2p ? 'locations.filterP2p' : 'notice.targetUnavailable.title',
      messageKey: 'connection.locationUnavailable',
      arguments: {'name': location.displayName},
    );
    notifyListeners();
  }

  /// A change starts with the saved choice, even when a native shortcut
  /// started another profile or Automatic fell back to another engine.
  bool locationServesPreference(
    Location location, {
    ProtocolPreference? preference,
  }) {
    final choice = preference ?? protocolPreference;
    return switch (choice) {
      ProtocolPreference.stealth => isStealthLocation(location),
      ProtocolPreference.amneziaWg => _canUseAmneziaAt(location),
      _ => location.supports(choice.engine),
    };
  }

  /// The catalogue can still list WireGuard after Stealth was withdrawn.
  /// Report the refusal without replacing the state of a running tunnel.
  bool validateLocationProtocol(Location location) {
    if (locationServesPreference(location)) return true;
    final code = switch (protocolPreference) {
      ProtocolPreference.stealth when stealthUpdateRequired =>
        'stealth_update_required',
      ProtocolPreference.stealth when !stealthProposable =>
        'stealth_preference_unavailable',
      _ => 'protocol_unavailable_at_location',
    };
    notice = _locationsFailure = _controllerNotice(code);
    notifyListeners();
    return false;
  }

  // Recheck the confirmed destination before a release, a move or a start,
  // including when a new access token lets the request be sent again.
  void _checkLocationChoice() {
    final change = _locationChangeOperation;
    if (change == null) return _checkOrdinaryLocationChoice();
    final target = change.target;
    if (change.connecting && selectedLocation?.id != target.id) {
      _refuseLocationChoice(target, p2p: change.requireP2p);
      throw const SessionOperationCancelled();
    }
    var offered = _listed(target.id);
    // An existing profile can still be used off-list. A new move cannot
    // rely on an omitted target, or on a protocol explicitly withdrawn.
    if (offered == null &&
        !change.requireP2p &&
        _registeredLocation?.id == target.id) {
      offered = target;
    }
    offered = _validateOfferedLocation(target, offered, change.requireP2p);
    if (offered == null ||
        change.preference != protocolPreference ||
        !validateLocationProtocol(offered)) {
      throw const SessionOperationCancelled();
    }
  }

  /// [reconnect]: the target may be where the tunnel already is; it then
  /// reconnects there, as split tunneling does to apply a new list.
  Future<void> changeLocationAndConnect(
    Location location, {
    bool reconnect = false,
    bool requireP2p = false,
  }) async {
    if (!canChangeLocation) return;
    if (_protocolReadPending &&
        (!await _retryConnectionChoices(explicitLocation: true) ||
            !canChangeLocation)) {
      return;
    }
    Location? destination() {
      final current = validateLocationChoice(location, requireP2p: requireP2p);
      return current != null && validateLocationProtocol(current)
          ? current
          : null;
    }

    var target = destination();
    if (target == null) return;
    final active = tunnelState.protocol;
    final preference = protocolPreference;
    final activeLocation =
        tunnelState.locationId ??
        activeDeviceLocation?.id ??
        selectedLocation?.id;
    if (!reconnect && isConnected && activeLocation == target.id) return;
    // Renew a guest token about to expire while the current tunnel still
    // runs: a refused renewal leaves that tunnel untouched, with a notice
    // that names the phone's network when it is the cause.
    if (_guestSessionNearExpiry) {
      if (!await _renewGuestForConnection(allowCache: false)) return;
      if (!canChangeLocation ||
          !_sessionLive(_session!) ||
          protocolPreference != preference) {
        return;
      }
      target = destination();
      if (target == null) return;
      // Renewal may have refreshed the catalogue or replaced the tunnel.
      // A reconnect may only stop the tunnel for the original destination.
      if (reconnect &&
          (!isConnected ||
              tunnelState.locationId != target.id ||
              tunnelState.protocol != active)) {
        return;
      }
    }

    final lineage = _sessionOperation.lineage;
    final account = profile?.userId;
    final device = currentDeviceId;
    final deviceEpoch = _deviceEpoch;
    bool sameAccount() =>
        !_disposed &&
        _sessionOperation.isCurrent &&
        identical(lineage, _sessionOperation.lineage) &&
        profile?.userId == account;
    late final _LocationChangeOperation change;
    // A guest token renewal keeps the account lineage: the confirmed change
    // continues with the new token. Any other session change cancels it.
    change = _LocationChangeOperation(
      sourceLocationId: activeLocation,
      target: target,
      requireP2p: requireP2p,
      preference: preference,
      matches: () =>
          sameAccount() &&
          (change.finished || identical(change, _locationChangeOperation)) &&
          _session != null &&
          _sessionLive(_session!) &&
          (change.connecting ||
              (currentDeviceId == device && _deviceEpoch == deviceEpoch)),
    );
    _locationChangeOperation = change;
    _clearNoticeForAttempt();
    notifyListeners();
    try {
      change.check();
      _checkLocationChoice();
      // Protect a running tunnel before stopping it or saving the new choice.
      // An enrolment delay does not prevent using an existing prepared profile.
      if (isTunnelActive &&
          account != null &&
          _enrollmentRefusal(account, target.id) != null) {
        final prepared = await _preparedProfileAvailable(
          account,
          target,
          preference,
        );
        change.check();
        _checkLocationChoice();
        final refusal = _enrollmentRefusal(account, target.id);
        if (!prepared && refusal != null) {
          _setApiFailureNotice(refusal);
          _locationsFailure = notice;
          return;
        }
      }
      // Error also needs a confirmed native stop: its runtime may still exist.
      if (tunnelState.phase != VpnRuntimePhase.idle) {
        // Told before the stop: once the tunnel is gone, the tile never
        // offers the profile this change replaces (A7).
        _announceAppRequest(true);
        await disconnect(cancelPendingConnection: false);
        change.check();
        if (tunnelState.phase != VpnRuntimePhase.idle) return;
        _checkLocationChoice();
      }
      _resetMigration();
      await _selectLocation(target);
      change.check();
      _checkLocationChoice();
      if (isIdentityBusy ||
          isDisconnecting ||
          selectedLocation?.id != target.id ||
          tunnelState.phase != VpnRuntimePhase.idle) {
        return;
      }
      final preferenceNotice =
          notice?.messageKey == 'notice.preferenceSave.message' ? notice : null;
      // Existing connect owns device creation/migration from this point onward;
      // its identity and network-attempt guards validate those expected changes.
      change.connecting = true;
      await _connectWithRetry(locationChange: change);
      change.check();
      if (notice == null &&
          preferenceNotice != null &&
          (preferenceNotice.arguments['preference'] != 'location' ||
              _locationSaveFailed)) {
        notice = preferenceNotice;
      }
    } on SessionOperationCancelled {
      // Cancellation, a different account or a user stop never schedules a retry.
      // A registered token that expired during the change ends like any expiry
      // the device clock finds, never as a silent stop (A13-dart-vpn-01).
      final AuthSession? current = _session;
      if (sameAccount() &&
          sessionTermination == null &&
          _personalSession &&
          current != null &&
          !_sessionLive(current)) {
        await _terminateSession(expired: true);
      }
    } finally {
      if (identical(_locationChangeOperation, change)) {
        // Only this change may release the announcement made before its start.
        if (!isConnecting) _announceAppRequest(false);
        _finishLocationChange(change);
        notifyListeners();
      }
    }
  }
}

/// Where a confirmed location change goes, with which protocol, and whether
/// the server already reported the new node activating.
class LocationChangeProgress {
  const LocationChangeProgress({
    required this.sourceLocationId,
    required this.targetLocationId,
    required this.protocol,
    this.activating = false,
  });

  final String? sourceLocationId;
  final String targetLocationId;
  final VpnProtocol protocol;
  final bool activating;
}

class _LocationChangeOperation extends SessionOperation {
  _LocationChangeOperation({
    required this.sourceLocationId,
    required this.target,
    required this.requireP2p,
    required this.preference,
    required this.matches,
  });
  final String? sourceLocationId;
  final Location target;
  String get targetLocationId => target.id;
  final bool requireP2p;
  final ProtocolPreference preference;
  final bool Function() matches;
  bool activating = false;
  bool saveLocationOnBinding = false;
  bool connecting = false;
  bool finished = false;

  @override
  bool get isCurrent => super.isCurrent && matches();

  @override
  void check() {
    if (!isCurrent) throw const SessionOperationCancelled();
  }
}
