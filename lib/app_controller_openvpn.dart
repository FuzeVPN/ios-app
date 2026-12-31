part of 'app_controller.dart';

extension _OpenVpnCertificates on VpnAppController {
  /// Reads the certificate again after anything that can replace it. A failed
  /// read shows nothing; an answer for a previous account or device is dropped.
  Future<OpenVpnCertificateStatus?> _refreshOpenVpnCertificate({
    bool retryRead = false,
  }) async {
    final read = ++_certificateReads;
    bool current() => !_disposed && read == _certificateReads;
    final String? account = profile?.userId;
    final String? device = currentDeviceId;
    OpenVpnCertificateStatus? status;
    if (account != null && device != null) {
      try {
        status = await _tunnel.getOpenVpnCertificateStatus(
          accountId: account,
          deviceId: device,
        );
      } catch (_) {
        if (retryRead && current()) return _refreshOpenVpnCertificate();
      }
    }
    if (!current()) return null;
    if (status?.notAfter == null) status = null;
    // The delay and release marker are used by the caller, not displayed.
    (OpenVpnCertificatePhase?, DateTime?, bool?) displayed(
      OpenVpnCertificateStatus? s,
    ) => (s?.phase, s?.notAfter, s?.renewalPending);
    if (displayed(openVpnCertificate) == displayed(status)) return status;
    openVpnCertificate = status;
    notifyListeners();
    return status;
  }

  /// The device list names a device's location without its protocols: only
  /// the catalogue row tells whether OpenVPN is offered there. A location the
  /// loaded catalogue does not list is left to the server, which refuses the
  /// renewal with its own notice.
  bool get _renewalLocationOffersOpenVpn {
    final Location? device = activeDeviceLocation;
    final Location? location = device ?? selectedLocation;
    if (location == null) return false;
    return _listed(location.id)?.supports(VpnProtocol.openVpn) ??
        (device != null || location.supports(VpnProtocol.openVpn));
  }

  /// The extension cannot renew a certificate. On startup and foreground
  /// return the app checks a connected OpenVPN tunnel for expiry within seven
  /// days. The API can drop the old session before it answers. A renewal
  /// interrupted after stopping the tunnel therefore resumes on the next
  /// return, unless a user choice or another connection superseded it.
  ///
  /// Beside a live tunnel, space retries of the same certificate by an hour.
  /// A new short-lived one may already be due on receipt: wait at least half
  /// its lifetime since the last attempt, unless it has expired.
  Future<void> _renewDueOpenVpnCertificate() async {
    // A renewal stops when the selected location changes: a late startup
    // catalogue selects it first.
    if (_startupCatalogue case final expected?) await expected;
    if (_disposed || _appInBackground) return;
    _renewalChecked = _timesHidden;
    final interrupted = _interruptedRenewal;
    bool eligible() => isConnected
        ? tunnelState.protocol == VpnProtocol.openVpn
        : interrupted != null &&
              identical(interrupted, _interruptedRenewal) &&
              interrupted.locationId == selectedLocation?.id &&
              interrupted.preference == protocolPreference &&
              VpnAppController._settledTunnelPhase(tunnelState.phase);
    if (!eligible()) return;
    final SessionOperation operation = _sessionOperation;
    final String? account = profile?.userId;
    final String? device = currentDeviceId;
    if (account == null || device == null) return;
    // Use the same fresh read for the display and the renewal decision.
    // Retry a transient read failure once, never an obsolete result.
    final run = _tunnelSession;
    final certificate = await _refreshOpenVpnCertificate(retryRead: true);
    if (certificate == null || run != _tunnelSession) return;
    final notAfter = certificate.notAfter;
    if (notAfter == null ||
        _appInBackground ||
        !operation.isCurrent ||
        (account, device) != (profile?.userId, currentDeviceId) ||
        !eligible() ||
        !isSignedIn ||
        sessionTermination != null ||
        !canRenewOpenVpnCertificate ||
        certificate.retryAfterSeconds != null ||
        !const {
          OpenVpnCertificatePhase.expiring,
          OpenVpnCertificatePhase.expired,
        }.contains(certificate.phase)) {
      return;
    }
    final String scope = '$account/$device';
    final DateTime now = DateTime.now();
    final last = _automaticRenewal;
    if (isConnected && last != null && last.scope == scope) {
      if (notAfter == last.notAfter) {
        if (now.difference(last.started) < const Duration(hours: 1)) return;
      } else if (certificate.phase != OpenVpnCertificatePhase.expired &&
          notAfter.difference(now) * 2 > notAfter.difference(last.started)) {
        return;
      }
    }
    _automaticRenewal = (scope: scope, notAfter: notAfter, started: now);
    final int hidden = _timesHidden;
    await _renewOpenVpnProfile(
      automatic: true,
      resumed: isConnected ? null : interrupted,
    );
    // The app was hidden, then came back while this work kept it from
    // starting any: that return is served now.
    if (_renewalChecked > hidden) await _renewDueOpenVpnCertificate();
  }

  /// No request reached the API, or it was refused before a failed
  /// access rotation. Neither case could have replaced the certificate.
  static bool _neverSent(ApiFailure error) =>
      error is ApiNetworkException &&
      (error.definitelyNotSent ||
          const <String>{
            'dns',
            'connect',
            'tls',
            'client',
          }.contains(error.stage));

  /// Ask before stopping the connected tunnel: a refusal leaves it intact.
  /// If the node drops the session before its answer can cross the tunnel,
  /// stop and replay the same CSR. iOS grants this work limited background time.
  ///
  /// Automatic requests defer before writing if the app leaves the foreground.
  /// They never restart a tunnel stopped elsewhere and keep an existing notice
  /// unless the failure costs the tunnel. A resumed renewal has no live tunnel.
  Future<void> _renewOpenVpnProfile({
    bool automatic = false,
    _InterruptedRenewal? resumed,
  }) => ConnectionTiming.run('renewal', () async {
    final SessionOperation operation = _sessionOperation;
    final deviceId = currentDeviceId;
    if (!_canMutateIdentity || openVpnRevocation != null || deviceId == null) {
      return;
    }
    try {
      final accountId = profile!.userId;
      final context = _identityScope(deviceId);
      final owner = _tunnelAttemptOwner = _beginConnectionWork();
      final networkAttempt = _networkAttempt();
      void check() =>
          VpnAppController._checkAttempt(operation, networkAttempt, context);

      String? boundId;
      AppNotice? shown(AppNotice? source) => _isShown(source) ? notice : null;
      final interruption = shown(resumed?.notice);
      if (!automatic || interruption != null) notice = null;
      final foundNotice = notice;
      AppNotice? keptNotice;
      final hidden = _timesHidden;
      final originalRun = _tunnelSession;
      bool wasHidden() => automatic && _timesHidden != hidden;
      bool inBackground() => automatic && _appInBackground;
      var requested = false;
      ApiFailure? unanswered;
      var afterPending = resumed?.afterPending == true;
      var replacing = resumed != null; // Already stopped or asked to stop.
      var interrupted = replacing;

      // Diagnostics are recorded even when the previous notice must survive.
      void tell(void Function() show) {
        final before = notice;
        show();
        if (wasHidden() && (!replacing || isConnected)) notice = before;
      }

      Future<String> csr() => _tunnel.getOrCreateOpenVpnCsr(
        accountId: accountId,
        deviceId: deviceId,
        renewal: true,
      );

      notifyListeners();
      try {
        // A stop while access rotates must cancel the subsequent restart.
        networkAttempt.check();
        if (_accessDueForRenewal) {
          if (!await _renewAccessForOperation()) return;
          networkAttempt.check();
        }
        final location = await _openVpnRenewalTarget(
          accountId,
          deviceId,
          check,
          csr,
        );
        check();
        boundId = location.id;
        await _prepareTunnelRequest(accountId);
        check();
        await _refreshIpCapability(networkAttempt, location.id);
        networkAttempt.check();
        // A missing catalogue row leaves the decision to the service.
        void checkOffer() {
          if (_listed(location.id)?.supports(VpnProtocol.openVpn) == false) {
            throw const _ControllerFailure('protocol_unavailable_at_location');
          }
        }

        // A stop outside this renewal, including iOS Settings, wins.
        bool stopped() =>
            tunnelState.phase == VpnRuntimePhase.idle ||
            tunnelState.phase == VpnRuntimePhase.disconnecting;
        bool stoppedMeanwhile() =>
            automatic &&
            (_tunnelSession != originalRun ||
                _attemptStarted ||
                (!replacing && stopped()));
        bool defer() => inBackground() || stoppedMeanwhile();
        void checkRunning() {
          if (stoppedMeanwhile()) throw const SessionOperationCancelled();
        }

        checkOffer();
        if (defer()) return;
        // Stop an uncertain tunnel before asking. On a working tunnel the
        // same stop is only needed after losing a possible renewal response.
        Future<void> stopTunnel() async {
          replacing = true;
          interrupted = automatic;
          keptNotice = shown(foundNotice);
          await _stopActiveTunnelBeforeChange();
          check();
        }

        if (tunnelState.phase == VpnRuntimePhase.error) await stopTunnel();
        await _requestVpnPermission(
          check,
          beforeRequest: () {
            check();
            if (defer()) throw const SessionOperationCancelled();
          },
        );
        check();
        if (defer()) return;

        // A socket or a token rotation can outlive the foreground.
        void checkRenewal() {
          checkRunning();
          checkOffer();
          if (!replacing && inBackground()) {
            requested = false;
            throw const SessionOperationCancelled();
          }
        }

        // A single budget for the actual POSTs after losing an answer,
        // including a retry with a new access, IP family or CSR.
        final retries = _RenewalRetries();
        Future<void> beforeRenewal() async {
          checkRunning();
          if (unanswered case final ApiFailure lost) {
            if (retries.exhausted) throw lost;
            if (retries.pause > Duration.zero) {
              await _migrationDelay(retries.pause);
              check();
              checkRenewal();
            }
            retries.recordResend();
          }
          requested = true;
        }

        // Native code keeps the same key until renewed. Only a new key
        // invalidates the acknowledgment. Once sent, recovery can run hidden.
        late final OpenVpnActivation activation;
        while (true) {
          try {
            final key = await csr();
            check();
            if (!requested && inBackground()) return;
            final reply = await _requestOpenVpnActivation(
              context: context,
              accountId: accountId,
              deviceId: deviceId,
              csr: key,
              renewal: true,
              networkAttempt: networkAttempt,
              answerWait: replacing ? null : _RenewalRetries.answerWait,
              beforeRenewal: beforeRenewal,
              checkRenewal: checkRenewal,
              onReplacePending: () => afterPending = false,
            );
            activation = reply.activation;
            break;
          } on ApiFailure catch (error) {
            if (!VpnAppController._renewalUnderWay(
              error,
              afterPending: afterPending,
            )) {
              rethrow;
            }
            final pending = error.statusCode == 409;
            afterPending = afterPending || pending;
            unanswered = error;
            check();
            checkRunning();
            final retryAfter = error.retryAfterSeconds ?? 0;
            if (!replacing) {
              if (_neverSent(error) || stopped()) rethrow;
              await stopTunnel();
              // Immediately replay only a lost answer without a deadline.
              if (!pending && retryAfter <= 0) continue;
            }
            if (!retries.schedule(pending: pending, retryAfter: retryAfter)) {
              rethrow;
            }
          }
        }
        unanswered = null;
        interrupted = false;
        check();
        checkRunning();
        final dualStack = activation.network.dualStack;
        tell(() => _showIpv4Fallback(networkAttempt, dualStack: dualStack));
        replacing = true;
        await _tunnel.connectOpenVpn(
          accountId: accountId,
          activation: activation,
          location: location,
          renewal: true,
        );
        check();
      } on _OpenVpnRevocationHandled {
        // A new connection is explicit, after confirmed cleanup.
        interrupted = false;
      } on SessionOperationCancelled {
        interrupted = false;
      } on ApiFailure catch (error) {
        check();
        // A transient failure of a prerequisite says nothing about an
        // already pending renewal. A definitive renewal refusal ends it.
        interrupted =
            interrupted &&
            ((!requested && _isTransientFailure(error)) ||
                identical(error, unanswered) ||
                VpnAppController._renewalUnderWay(error));
        await _handleSessionFailure(error, operation, owner: owner);
        check();
        tell(() => _setApiFailureNotice(error));
        if (boundId == null) return;
        await _refreshAfterCapacityFailure(error, boundId, check: check);
      } on VpnDisclosureCancelled {
        check();
      } on _ControllerFailure catch (failure) {
        check();
        tell(() => notice = _controllerFailureNotice(failure));
      } on NativeVpnException catch (error) {
        check();
        if (_startStoppedOutside(error.code)) return;
        // Refused before the stop: the tunnel still runs the certificate
        // just replaced, which the next return asks for again.
        if (automatic &&
            replacing &&
            (isConnected ||
                (tunnelState.isReconnecting &&
                    _tunnelSession == originalRun))) {
          _automaticRenewal = null;
        }
        const protocol = VpnProtocol.openVpn;
        tell(() => notice = _startFailureNotice(error.code, protocol));
      } catch (_) {
        check();
        tell(
          () => notice = _controllerNotice(
            'openvpn_renewal_unexpected',
            diagnosticCode: 'APP-OVPN-RENEW · renewal_unexpected',
          ),
        );
      } finally {
        if (operation.isCurrent && identical(owner, _connectionOwner)) {
          // Only a deferred or unanswered automatic request bypasses cooldown.
          if ((wasHidden() && !requested) ||
              (automatic && unanswered != null)) {
            _automaticRenewal = null;
          }
          notice ??= keptNotice;
          _releaseConnectionWork();
          if (interrupted && !isConnected) {
            notice ??= interruption;
            _interruptedRenewal = _InterruptedRenewal(
              locationId: selectedLocation?.id,
              preference: protocolPreference,
              notice: notice,
              afterPending: afterPending,
            );
          }
          notifyListeners();
        }
        // Refusals have no tunnel event to announce a pending request.
        unawaited(_refreshOpenVpnCertificate());
      }
    } on SessionOperationCancelled {
      return;
    }
  });

  // A renewal targets the bound device, never the destination of a failed
  // move. Only an offline lookup with no live tunnel may leave a pending CSR.
  Future<Location> _openVpnRenewalTarget(
    String accountId,
    String deviceId,
    void Function() check,
    Future<String> Function() csr,
  ) async {
    final certificate = await _tunnel.getOpenVpnCertificateStatus(
      accountId: accountId,
      deviceId: deviceId,
    );
    check();
    if (certificate.retryAfterSeconds case final int wait) {
      throw VpnAppController._openVpnRequestsHeld(wait);
    }
    try {
      final devices = await _refreshDevicesForConnection();
      check();
      return _deviceFromSnapshot(devices, deviceId)?.location ??
          (throw const _ControllerFailure('openvpn_renewal_unexpected'));
    } on ApiNetworkException {
      check();
      if (tunnelState.phase
          case VpnRuntimePhase.idle || VpnRuntimePhase.error) {
        await _safe(Future.sync(csr));
        check();
      }
      rethrow;
    }
  }
}

/// One budget per renewal, including retries with a new access, IP family
/// or CSR. Only a resend that passed the cancellation checks counts.
final class _RenewalRetries {
  // The API waits up to eight seconds for the node to answer.
  static const answerWait = Duration(seconds: 10);
  static const _queueWait = Duration(seconds: 30);
  static const _firstQueueRetry = Duration(seconds: 15);
  static const _spacing = Duration(seconds: 2);
  static const _limit = 3;

  final _pendingTime = Stopwatch();
  int _resends = 0;
  int _shortReplies = 0;
  Duration _pause = Duration.zero;

  bool get exhausted => _resends >= _limit;
  Duration get pause => _pause;

  void recordResend() {
    _resends++;
    _pause = _spacing;
  }

  bool schedule({required bool pending, required int retryAfter}) {
    final limit = pending ? _queueWait : answerWait;
    if (exhausted || retryAfter > limit.inSeconds) return false;
    _pause = Duration(seconds: max(retryAfter, _spacing.inSeconds));
    if (!pending || _pause != _spacing) {
      _shortReplies = 0;
      _pendingTime
        ..stop()
        ..reset();
      return true;
    }

    // Repeated short 409s reserve the last resend for the first queue retry.
    // Count both elapsed HTTP time and pauses already requested.
    _pendingTime.start();
    if (++_shortReplies == _limit) {
      final waited = max(
        _pendingTime.elapsedMicroseconds,
        _spacing.inMicroseconds * _resends,
      );
      final left = _firstQueueRetry.inMicroseconds - waited;
      _pause = Duration(microseconds: max(_spacing.inMicroseconds, left));
    }
    return true;
  }
}

/// See [VpnAppController._interruptedRenewal]: the choices it was made under,
/// and the notice it left.
class _InterruptedRenewal {
  const _InterruptedRenewal({
    required this.locationId,
    required this.preference,
    required this.notice,
    required this.afterPending,
  });

  final String? locationId;
  final ProtocolPreference preference;
  final AppNotice? notice;
  final bool afterPending;
}
