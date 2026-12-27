part of 'app_controller.dart';

/// Local access to one prepared tunnel while the API cannot tell whose
/// session this is: no answer, a limit (429), an outage (5xx). This never
/// admits an account or supplies a user profile to the rest of the app.
class _OfflineStart {
  _OfflineStart(this.identity, this.preference);

  final _SessionIdentity identity;
  final ProtocolPreference preference;
  PreparedTarget? target;
}

extension OfflineTunnel on VpnAppController {
  /// Only a session read back at startup, already bound to its account, may
  /// use a prepared tunnel before /me.
  void _beginOfflineStart(AuthSession session) {
    if (!identical(session, _registeredSession) &&
        _tunnel is OfflinePreparedGateway &&
        _preparedGateway != null &&
        protocolPreference != ProtocolPreference.openVpn) {
      _offlineStart = _OfflineStart(_identityOf(session)!, protocolPreference);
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
    final expectedAccount = start.target?.accountId;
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
  static bool _refusesOfflineStart(ApiFailure failure) {
    final int? status = failure.statusCode;
    return failure is ApiException &&
        status != null &&
        status >= 400 &&
        status < 500 &&
        status != 429;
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
    start.target = await _readOfflineTarget(
      start,
    ).timeout(const Duration(seconds: 3), onTimeout: () => null);
  }

  Future<PreparedTarget?> _readOfflineTarget(_OfflineStart start) async {
    final session = _session;
    if (!_ownsOfflineStart(start) || session == null) return null;
    try {
      final target = await (_tunnel as OfflinePreparedGateway)
          .readPreparedTarget(
            preference: start.preference,
            locationId: _preferredLocationId,
          );
      if (target == null ||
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
      final gateway = _preparedGateway;
      if (start == null || target == null || gateway == null) return;

      final owner = _beginConnectionWork();
      _tunnelAttemptOwner = owner;
      _clearNoticeForAttempt();
      notifyListeners();
      bool current() =>
          identical(owner, _connectionOwner) &&
          _ownsOfflineStart(start) &&
          !isRestoringAccount;
      try {
        if (!current()) return;
        await _prepareTunnelRequest(target.accountId);
        if (!current()) return;
        final granted = await ConnectionTiming.measure(
          'permission.android',
          _tunnel.requestVpnPermission,
        );
        if (!current()) return;
        if (!granted) throw _ControllerFailure(await _vpnPermissionRefusal());
        // The settings dialog can outlive a session change or a user stop.
        final now = await _readOfflineTarget(start);
        if (!current()) return;
        if (isConnected || tunnelState.isReconnecting) return;
        if (now == null ||
            now.accountId != target.accountId ||
            now.deviceId != target.deviceId ||
            now.locationId != target.locationId) {
          start.target = null;
          throw const NativeVpnException('cached_profile_unavailable');
        }
        await gateway.connectPreparedProfile(
          accountId: target.accountId,
          deviceId: target.deviceId,
          locationId: target.locationId,
          preference: start.preference,
        );
        if (!current()) return;
      } on VpnDisclosureCancelled {
        return;
      } on SessionOperationCancelled {
        return;
      } on _ControllerFailure catch (failure) {
        if (current()) {
          _publishStartFailure(failure.code, _controllerFailureNotice(failure));
        }
        return;
      } on NativeVpnException catch (error) {
        if (current() && !_startStoppedOutside(error.code)) {
          _publishStartFailure(
            error.code,
            _startFailureNotice(error.code, start.preference.engine),
          );
        }
        return;
      } catch (_) {
        if (current()) {
          _publishStartFailure(
            'tunnel_start_failed',
            _controllerNotice('tunnel_start_unexpected'),
          );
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
