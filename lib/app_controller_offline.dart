part of 'app_controller.dart';

/// Local access to one prepared tunnel while /me is unreachable. This never
/// admits an account or supplies a user profile to the rest of the app.
class _OfflineStart {
  _OfflineStart(this.identity, this.preference);

  final _SessionIdentity identity;
  final ProtocolPreference preference;
  PreparedTarget? target;
}

extension OfflineTunnel on VpnAppController {
  bool _ownsOfflineStart(_OfflineStart start) {
    final session = _session;
    return !_disposed &&
        identical(start, _offlineStart) &&
        _sessionOperation.isCurrent &&
        sessionTermination == null &&
        session != null &&
        identical(_identityOf(session), start.identity) &&
        session.expiresAt.isAfter(DateTime.now()) &&
        protocolPreference == start.preference &&
        profile == null;
  }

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

  /// Distinguish a transport failure of /me itself from an explicit refusal
  /// followed by a failed session renewal. Only the former offers this path.
  Future<UserProfile> _restoreProfileOrFindTunnel(void Function() check) async {
    final start = _offlineStart;
    if (start == null) return _authorized(_api.me);
    final expectedAccount = start.target?.accountId;
    start.target = null;
    final result = await _authorized((token) async {
      try {
        return await _api.me(token);
      } on ApiNetworkException {
        check();
        if (_ownsOfflineStart(start)) {
          // A system restore can hold the native tunnel lock for a whole
          // round. Keep the retry and disconnect actions reachable.
          start.target = await _readOfflineTarget(
            start,
          ).timeout(const Duration(seconds: 3), onTimeout: () => null);
        }
        rethrow;
      } on ApiFailure {
        check();
        _offlineStart = null;
        rethrow;
      }
    });
    check();
    _offlineStart = null;
    if (expectedAccount != null && result.userId != expectedAccount) {
      throw const NativeVpnException('invalid_arguments');
    }
    return result;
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
