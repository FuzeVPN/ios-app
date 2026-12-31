part of 'app_controller.dart';

/// Local access to one prepared tunnel while the API cannot tell whose
/// session this is: no answer, a limit (429), an outage (5xx). This never
/// admits an account or supplies a user profile to the rest of the app.
class _OfflineStart {
  _OfflineStart(this.identity, this.preference);

  final _SessionIdentity identity;
  // A preference unreadable at startup is resolved before any target lookup.
  ProtocolPreference preference;
  String? accountId;
  PreparedTarget? target;
}

extension OfflineTunnel on VpnAppController {
  /// Only a session read back at startup, already bound to its account, may
  /// use a prepared tunnel before /me.
  void _beginOfflineStart(AuthSession session) {
    final identity = _identityOf(session)!;
    if (!identity.registered &&
        _tunnel is OfflinePreparedGateway &&
        _preparedGateway != null &&
        (_protocolReadPending ||
            protocolPreference != ProtocolPreference.openVpn)) {
      _offlineStart = _OfflineStart(identity, protocolPreference);
    }
  }

  bool _ownsOfflineStart(_OfflineStart start) {
    final session = _session;
    return !_disposed &&
        identical(start, _offlineStart) &&
        _sessionOperation.isCurrent &&
        sessionTermination == null &&
        session != null &&
        identical(_identityOf(session), start.identity) &&
        (session.expiresAt.isAfter(DateTime.now()) ||
            _mayOutliveItsAccess(start.identity)) &&
        !_connectionChoicesPending &&
        protocolPreference != ProtocolPreference.openVpn &&
        protocolPreference == start.preference &&
        profile == null;
  }

  /// A renewable session outlives its one-hour access. Before the first
  /// answer to a renewal, only native code knows whether this one is
  /// renewable: it refuses the prepared target of a session that ended.
  bool _mayOutliveItsAccess(_SessionIdentity identity) =>
      _renewalStore != null && identity.renewal != _AccessRenewal.classic;

  PreparedTarget? get offlinePreparedTarget {
    final start = _offlineStart;
    if (start == null ||
        !_ownsOfflineStart(start) ||
        !canSelectProtocol ||
        isGuestActionBusy ||
        !VpnAppController._leavesNoTunnel(tunnelState) ||
        canStopHostWithoutTunnel ||
        openVpnRevocation != null) {
      return null;
    }
    return start.target;
  }

  /// Distinguish a failure of /me that decides nothing from an explicit
  /// refusal, even one followed by a failed session renewal. Only the former
  /// offers this path.
  Future<UserProfile> _restoreProfileOrFindTunnel(void Function() check) async {
    final start = _offlineStart;
    if (start == null) return _authorized(_api.me);
    final expectedAccount = start.accountId;
    start.target = null;
    // A 401 can reject only the old access. If native code renews it, the
    // second /me decides. A failed renewal alone never undoes a refusal.
    bool refused = false;
    Future<UserProfile> read(String token) async {
      try {
        return await _api.me(token);
      } on ApiFailure catch (error) {
        check();
        refused = _refusesOfflineStart(error);
        if (!refused) await _findOfflineTarget(start);
        rethrow;
      }
    }

    final UserProfile result;
    try {
      result = await _authorized(read, check: check);
    } on ApiFailure {
      if (refused && identical(start, _offlineStart)) _offlineStart = null;
      rethrow;
    }
    check();
    _offlineStart = null;
    if (expectedAccount != null && result.userId != expectedAccount) {
      throw const NativeVpnException('invalid_arguments');
    }
    return result;
  }

  /// The service answered this request and refused it. A limit, an outage or
  /// an answer that is not the API's says nothing of the account.
  bool _refusesOfflineStart(ApiFailure failure) {
    return failure is ApiException &&
        (failure.statusCode ?? 0) >= 400 &&
        !_isTransientFailure(failure);
  }

  /// The same when /me could not even be asked: the access expired and its
  /// renewal failed for now. Native code reports a silent network, a 429 and
  /// a 5xx alike; a refused renewal ends the session instead.
  Future<void> _findTunnelWithoutRenewal() async {
    final start = _offlineStart;
    if (start != null) await _findOfflineTarget(start);
  }

  /// A system restore can hold the native tunnel lock for a whole round: the
  /// wait is bounded to keep the retry and disconnect actions reachable.
  Future<void> _findOfflineTarget(_OfflineStart start) async {
    if (!_ownsOfflineStart(start)) return;
    start.target = await _readOfflineTarget(start)
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
    start.accountId ??= start.target?.accountId;
  }

  Future<PreparedTarget?> _readOfflineTarget(_OfflineStart start) async {
    // Both callers check ownership synchronously before entering.
    final session = _session!;
    try {
      final target = await (_tunnel as OfflinePreparedGateway)
          .readPreparedTarget(
            preference: start.preference,
            locationId: _preferredLocationId,
          );
      if (target == null ||
          (start.accountId != null && target.accountId != start.accountId) ||
          (_preferredLocationId != null &&
              target.locationId != _preferredLocationId) ||
          !_ownsOfflineStart(start)) {
        return null;
      }
      final account = target.accountId;
      final device = target.deviceId;
      final stored = await _sessionStore.readSession();
      if (stored == null ||
          stored.accessToken != session.accessToken ||
          !stored.expiresAt.isAtSameMomentAs(session.expiresAt) ||
          await _storedSessionIsRegistered() != false ||
          await _sessionStore.readCurrentDeviceId(userId: account) != device ||
          await _sessionStore.readLocationMigration(
                userId: account,
                deviceId: device,
              ) !=
              null ||
          await _tunnel.getOpenVpnRevocation(
                accountId: account,
                deviceId: device,
              ) !=
              null ||
          !_ownsOfflineStart(start)) {
        return null;
      }
      return target;
    } catch (_) {
      // Unreadable identity, migration or profile: keep the ordinary retry.
      return null;
    }
  }

  Future<void> connectOfflinePrepared() => ConnectionTiming.run(
    'connection',
    () async {
      final start = _offlineStart;
      final target = offlinePreparedTarget;
      if (start == null || target == null) return;

      final owner = _beginConnectionWork();
      _tunnelAttemptOwner = owner;
      _clearNoticeForAttempt();
      notifyListeners();
      bool current() =>
          identical(owner, _connectionOwner) &&
          _ownsOfflineStart(start) &&
          !isRestoringAccount;
      void check() {
        if (!current()) throw const SessionOperationCancelled();
      }

      try {
        check();
        await _prepareTunnelRequest(target.accountId);
        check();
        await _requestVpnPermission(check);
        check();
        // The settings dialog can outlive a session change or a user stop.
        final now = await _readOfflineTarget(start);
        check();
        if (isConnected || tunnelState.isReconnecting) return;
        if (now?.accountId != target.accountId ||
            now?.deviceId != target.deviceId ||
            now?.locationId != target.locationId) {
          start.target = null;
          throw const NativeVpnException('cached_profile_unavailable');
        }
        await _preparedGateway!.connectPreparedProfile(
          accountId: target.accountId,
          deviceId: target.deviceId,
          locationId: target.locationId,
          preference: start.preference,
        );
        check();
      } catch (failure) {
        if (current()) {
          _reportStartFailure(failure, start.preference.engine, offline: true);
        }
        return;
      } finally {
        if (identical(owner, _connectionOwner)) {
          _releaseConnectionWork();
          _syncTunnelMetricsTimer();
          notifyListeners();
        }
      }
      // A successful RPC means the expected peer completed a handshake.
      if (_ownsOfflineStart(start)) await retryAccountRestoration();
    },
  );
}
