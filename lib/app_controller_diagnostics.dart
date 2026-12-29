part of 'app_controller.dart';

/// Diagnostics observe the application. No method here mutates VPN state,
/// restores credentials, probes a remote host or weakens system protection.
extension VpnDiagnostics on VpnAppController {
  bool get automaticDiagnostics => _diagnostics?.automaticConsent ?? false;

  /// The API refuses the report of a session that cannot manage its account,
  /// such as a guest's, before reading it.
  bool get canSendDiagnosticReport =>
      PlatformFeatures.supportsDiagnosticUpload &&
      isSignedIn &&
      profile?.canManageAccount == true;
  bool get diagnosticsBusy =>
      _diagnosticsCollecting ||
      _diagnosticsPreferenceSaving ||
      (_diagnostics?.isSending ?? false);
  DiagnosticReport? get diagnosticReport => _diagnostics?.preparedReport;
  DiagnosticStatus get diagnosticStatus =>
      _diagnostics?.status ?? DiagnosticStatus.idle;
  DiagnosticReceipt? get diagnosticReceipt => _diagnostics?.lastReceipt;
  bool get diagnosticCanRetry => _diagnostics?.canRetry ?? false;
  bool get diagnosticNeedsSupport =>
      _diagnostics?.lastFailure?.code == 'diagnostic_content_unavailable';
  DiagnosticPlatformGateway? get _diagnosticPlatform {
    final Object tunnel = _tunnel;
    return tunnel is DiagnosticPlatformGateway ? tunnel : null;
  }

  bool get canExportDiagnosticReport =>
      diagnosticReport != null && _diagnosticPlatform != null;

  /// The native picker accepts one export at a time; a second request is
  /// ignored until the first one has completed.
  bool get diagnosticExporting => _diagnosticExportEpoch != null;

  void _syncDiagnosticSession() {
    // The server owns the expiry of a session it delivered here: a device
    // clock running ahead must not take its account and token away (C4-04).
    final AuthSession? session = isSignedIn && sessionTermination == null
        ? _session
        : null;
    final bool valid = session != null && _sessionLive(session);
    final owner = valid ? profile!.userId : null;
    if (owner != _diagnosticOwner) {
      _diagnosticOwner = owner;
      _resetDiagnosticCollection();
    }
    _diagnostics?.setSession(
      accountId: owner,
      token: valid ? token : null,
      // That clock cannot judge a session it already places in the past,
      // nor a renewable one, whose access is renewed before each send.
      expiresAt:
          valid &&
              !identical(session, _clockAheadSession) &&
              _identityOf(session)!.renewal != _AccessRenewal.renewable
          ? session.expiresAt
          : null,
    );
    if (!valid || _diagnostics == null) return;
    if (!canSendDiagnosticReport) {
      _diagnostics.setAutomaticConsent(false);
      return;
    }
    // At startup wait for the account verified by /me. A new admission or
    // explicit toggle advances the epoch and never loads an old opt-in.
    if (_diagnosticPreferenceEpoch == 0) {
      unawaited(_restoreAutomaticDiagnostics(profile!.userId));
    }
  }

  bool _ownsDiagnosticPreference(
    int epoch,
    SessionOperation operation,
    String? account,
  ) =>
      !_disposed &&
      epoch == _diagnosticPreferenceEpoch &&
      operation.isCurrent &&
      isSignedIn &&
      profile?.userId == account;

  Future<void> _restoreAutomaticDiagnostics(String userId) async {
    final epoch = ++_diagnosticPreferenceEpoch;
    final operation = _sessionOperation;
    final Object preferences = _preferences;
    if (preferences is! DiagnosticPreferenceStore) return;
    try {
      final enabled = await preferences
          .readAutomaticDiagnostics(userId: userId)
          .timeout(const Duration(seconds: 2));
      if (_ownsDiagnosticPreference(epoch, operation, userId) &&
          canSendDiagnosticReport) {
        _diagnostics?.setAutomaticConsent(enabled);
      }
    } catch (_) {
      // An unavailable or unrecognized consent leaves reporting off.
    }
  }

  Future<void> _initializeDiagnostics() async {
    if (_diagnostics == null) return;
    try {
      await _loadDiagnosticMetadata();
    } catch (_) {
      // Missing observations disable preparation, never application startup.
    }
  }

  Future<void> _loadDiagnosticMetadata() async {
    final platform = _diagnosticPlatform;
    if (platform == null) return;
    final metadata = await platform.diagnosticMetadata().timeout(
      const Duration(seconds: 3),
    );
    if (!_disposed) _diagnostics?.setMetadata(metadata);
  }

  /// The installed version as the license page shows it, read from the native
  /// diagnostic metadata (versionName, versionCode): `<version> (<build>)`, the
  /// version alone, or null when it is unknown. Never throws.
  Future<String?> installedVersionLabel() async {
    final platform = _diagnosticPlatform;
    if (platform == null) return null;
    try {
      final metadata = DiagnosticMetadata.fromJson(
        await platform.diagnosticMetadata().timeout(const Duration(seconds: 2)),
      );
      final version = metadata.appVersion;
      if (version == null) return null;
      final build = metadata.appBuild;
      return build == null ? version : '$version ($build)';
    } catch (_) {
      return null;
    }
  }

  Future<void> setAutomaticDiagnostics(bool enabled) async {
    if (_disposed || _diagnostics == null) return;
    final userId = isSignedIn ? profile?.userId : null;
    final operation = _sessionOperation;
    if (enabled && (!canSendDiagnosticReport || !operation.isCurrent)) {
      diagnosticsPreferenceFailed = true;
      notifyListeners();
      return;
    }
    _diagnosticsPreferenceSaving = true;
    final epoch = ++_diagnosticPreferenceEpoch;
    diagnosticsPreferenceFailed = false;
    // Revocation takes effect immediately, even if persisting the setting fails.
    if (!enabled) _diagnostics.setAutomaticConsent(false);
    notifyListeners();
    try {
      final Object preferences = _preferences;
      if (preferences is! DiagnosticPreferenceStore) {
        throw StateError('diagnostics_preference_unavailable');
      }
      await _writeDiagnosticConsent(preferences, enabled ? userId : null);
      if (_ownsDiagnosticPreference(epoch, operation, userId)) {
        _diagnostics.setAutomaticConsent(enabled);
      }
    } catch (_) {
      if (!_disposed && epoch == _diagnosticPreferenceEpoch) {
        diagnosticsPreferenceFailed = true;
      }
    } finally {
      if (epoch == _diagnosticPreferenceEpoch) {
        _diagnosticsPreferenceSaving = false;
      }
      if (!_disposed) notifyListeners();
    }
  }

  /// The automatic consent belongs to the account session it was given in:
  /// a new admission starts without it, at once in memory and then in
  /// storage, so another account never sends reports on that consent.
  void _withdrawAutomaticDiagnostics() {
    final service = _diagnostics;
    if (_disposed || service == null) return;
    // A read or a save still in flight belongs to the previous session.
    ++_diagnosticPreferenceEpoch;
    _diagnosticsPreferenceSaving = false;
    diagnosticsPreferenceFailed = false;
    service.setAutomaticConsent(false);
    final Object preferences = _preferences;
    if (preferences is! DiagnosticPreferenceStore) return;
    unawaited(_writeDiagnosticConsent(preferences, null));
  }

  // Keep the native writes ordered even after a failure. Only the caller
  // awaiting this specific change needs to report its error.
  Future<void> _writeDiagnosticConsent(
    DiagnosticPreferenceStore store,
    String? userId,
  ) {
    final write = _diagnosticPreferenceWrites.then(
      (_) => store.writeAutomaticDiagnostics(userId),
    );
    _diagnosticPreferenceWrites = write.then<void>(
      (_) {},
      onError: (Object _) {},
    );
    return write;
  }

  /// Untimed initial states can be displayed, never used as measurements.
  /// After resume even the display needs a new, timed observation.
  bool _freshTunnelSample(
    DateTime? measured,
    DateTime now, {
    bool display = false,
  }) {
    final resumed = _diagnosticResumeAt;
    if (measured == null) return display && resumed == null;
    final age = now.difference(measured);
    return !age.isNegative &&
        age <= const Duration(seconds: 3) &&
        (resumed == null || measured.isAfter(resumed));
  }

  /// Suspend the claim of connection without stopping the native session.
  bool _updateTunnelPresentation() {
    final checking =
        PlatformFeatures.isIos &&
        tunnelState.isConnected &&
        (_diagnosticReconciliation != null ||
            !_freshTunnelSample(
              tunnelState.observedAt,
              DateTime.now(),
              display: true,
            ));
    if (checking == _checkingTunnelSample) return false;
    _checkingTunnelSample = checking;
    return true;
  }

  /// Check ownership after an asynchronous metadata read. Guest renewal
  /// replaces the access operation within the same visit. Logout cancels an
  /// existing read but still permits a new signed-out report.
  bool Function() captureDiagnosticOwner() {
    final lineage = _sessionOperation.lineage;
    final termination = _terminationGeneration;
    final account = profile?.userId;
    return () =>
        !_disposed &&
        termination == _terminationGeneration &&
        identical(lineage, _sessionOperation.lineage) &&
        profile?.userId == account;
  }

  Future<void> runDiagnostics({required bool sendReport}) async {
    final service = _diagnostics;
    if (_disposed || service == null || diagnosticsBusy) return;
    _syncDiagnosticSession();
    final epoch = ++_diagnosticCollectionEpoch;
    final consentEpoch = ++_diagnosticManualConsentEpoch;
    final sameOwner = captureDiagnosticOwner();
    final revision = _tunnelStateRevision;
    final before = tunnelState;
    bool current() => epoch == _diagnosticCollectionEpoch && sameOwner();
    _diagnosticsCollecting = true;
    diagnosticsPreparationFailed = false;
    diagnosticExportFailed = false;
    notifyListeners();
    try {
      await _loadDiagnosticMetadata();
      if (!current()) return;
      VpnRuntimeState? observed;
      const timeout = Duration(seconds: 3);
      if (_diagnosticPlatform case final platform?) {
        try {
          observed = await platform.diagnosticSnapshot().timeout(timeout);
        } catch (_) {
          // A missing observation stays unknown.
        }
        if (!current()) return;
      }
      SystemVpnProtection? settings;
      final Object tunnel = _tunnel;
      if (tunnel is VpnSystemProtectionGateway) {
        try {
          settings = await tunnel.getSystemVpnProtection().timeout(timeout);
        } catch (_) {
          // Retain independently observed settings.
        }
        if (!current()) return;
      }
      // iOS can publish a newer observation while either channel is awaited.
      // Use that entire sample (including a simple counter update) or report
      // uncertainty if a local transition superseded the native observation.
      final changed =
          revision != _tunnelStateRevision || !identical(before, tunnelState);
      if (PlatformFeatures.isIos && (changed || _stoppingTunnel)) {
        final latest = _tunnelSamples.value;
        observed = sessionTermination == null && identical(latest, tunnelState)
            ? latest
            : null;
        settings = null;
      }
      final protection =
          settings ?? observed?.systemProtection ?? const SystemVpnProtection();
      final now = DateTime.now();
      final measured = observed?.observedAt;
      if (PlatformFeatures.isIos && observed != null) {
        // The iOS bridge reads a passive cache. Even getState can hand back
        // that cache on timeout. A connected provider normally reports every
        // second. Allow three seconds, but never cross a foreground boundary.
        if (_appInBackground ||
            _diagnosticReconciliation != null ||
            observed.isTunnelStatusUnknown ||
            (observed.isConnected && !_freshTunnelSample(measured, now))) {
          observed = null;
        }
      }
      // Only a live iOS connection owns its counters. A failed stop may
      // retain the preceding connection's traffic, but still reports its error.
      final connection = observed?.isConnected == true ? observed : null;
      final metrics = PlatformFeatures.isIos ? connection : observed;
      final (phase, state, result) = _diagnosticReading(observed);
      final termination = sessionTermination;
      final snapshot = <String, Object?>{
        'phase': phase,
        if (measured != null && !measured.isAfter(now))
          'freshness_ms': now.difference(measured).inMilliseconds,
        if (metrics != null) ...{
          if (metrics.ipFamilies.isNotEmpty) 'ip_families': metrics.ipFamilies,
          if (metrics.latestHandshake case final time?)
            'handshake_age_ms': now.difference(time).inMilliseconds,
          'bytes_sent': ?metrics.sentBytes,
          'bytes_received': ?metrics.receivedBytes,
        },
        if (PlatformFeatures.supportsSystemProtection) ...{
          'always_on': ?protection.alwaysOn,
          'lockdown': ?protection.lockdown,
        },
        if (connection?.connectedAt case final started?)
          'connection_duration_ms': now.difference(started).inMilliseconds,
        'recovery_state': switch (protection.resumeState) {
          SystemProtectionResumeState.waitingNetwork => 'pending',
          SystemProtectionResumeState.restoring => 'retrying',
          SystemProtectionResumeState.blocked => 'failed',
          _ => 'unknown',
        },
        if (termination != null)
          'cleanup_state': termination.isComplete
              ? 'completed'
              : termination.inProgress
              ? 'pending'
              : 'failed',
      };
      final checks = <Map<String, Object?>>[
        {
          'id': 'tunnel_connection',
          'result': result,
          if (observed?.phase == VpnRuntimePhase.error)
            'code': ?observed!.messageCode,
        },
        {'id': 'handshake', 'result': 'unknown'},
        {'id': 'certificate', 'result': 'skipped'},
        // Settings do not prove that traffic is blocked or routed correctly.
        {'id': 'kill_switch', 'result': 'unknown'},
        {'id': 'connectivity', 'result': 'skipped'},
        {'id': 'api_reachability', 'result': 'skipped'},
        {'id': 'secure_storage', 'result': 'skipped'},
      ];
      final report = service.prepareFull(
        snapshot: snapshot,
        checks: checks,
        state: state,
        protocol:
            ((observed ?? tunnelState).protocol ?? selectedProtocol).apiValue,
      );
      // Signed out, the service answers that an account is required.
      if (sendReport &&
          PlatformFeatures.supportsDiagnosticUpload &&
          profile?.canManageAccount != false &&
          current() &&
          consentEpoch == _diagnosticManualConsentEpoch) {
        _syncDiagnosticSession();
        await service.sendManual(report);
      }
    } catch (_) {
      if (current()) diagnosticsPreparationFailed = true;
    } finally {
      if (epoch == _diagnosticCollectionEpoch) _diagnosticsCollecting = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> retryDiagnosticReport() async {
    if (_disposed || diagnosticsBusy) return;
    _syncDiagnosticSession();
    await _diagnostics?.retryManual();
  }

  Future<void> exportDiagnosticReport({DiagnosticReport? displayed}) async {
    final report = diagnosticReport;
    final platform = _diagnosticPlatform;
    if (_disposed ||
        report == null ||
        (displayed != null && !identical(displayed, report)) ||
        platform == null ||
        diagnosticExporting) {
      return;
    }
    final epoch = _diagnosticCollectionEpoch;
    _diagnosticExportEpoch = epoch;
    diagnosticExportFailed = false;
    notifyListeners();
    var failed = false;
    try {
      await platform.exportDiagnosticReport(report.json);
    } on NativeVpnException catch (error) {
      // Another export still owns the picker: this request did not fail.
      failed = error.code != 'diagnostic_export_in_progress';
    } catch (_) {
      failed = true;
    } finally {
      _diagnosticExportEpoch = null;
    }
    if (_disposed) return;
    // A new run or a cleared report supersedes the outcome of this export.
    if (failed && epoch == _diagnosticCollectionEpoch) {
      diagnosticExportFailed = true;
    }
    notifyListeners();
  }

  void _resetDiagnosticCollection() {
    _diagnosticManualConsentEpoch++;
    _diagnosticCollectionEpoch++;
    _diagnosticsCollecting = false;
    diagnosticsPreparationFailed = false;
    diagnosticExportFailed = false;
  }

  void clearDiagnosticReport() {
    _resetDiagnosticCollection();
    _diagnostics?.clearPrepared();
    if (!_disposed) notifyListeners();
  }

  void cancelDiagnosticSending() {
    _diagnosticManualConsentEpoch++;
    _diagnostics?.cancelManual();
  }

  void _recordDiagnosticError(
    String code, {
    String domain = 'tunnel',
    VpnProtocol? protocol,
    int? httpStatus,
  }) {
    if (_disposed || _diagnostics == null) return;
    try {
      _syncDiagnosticSession();
      final (stage, operation) = _diagnosticError(code, domain);
      _diagnostics.recordError(
        code,
        domain: domain,
        stage: stage,
        operation: operation,
        protocol:
            (protocol ?? tunnelState.protocol ?? selectedProtocol).apiValue,
        state: 'error',
        httpStatus: httpStatus,
      );
    } catch (_) {
      /* Diagnostics cannot replace a business error. */
    }
  }

  void _recordDiagnosticState(VpnRuntimeState state) {
    if (state.phase == tunnelState.phase &&
        state.messageCode == tunnelState.messageCode) {
      return;
    }
    try {
      _syncDiagnosticSession();
      final (stage, _, _) = _diagnosticReading(state);
      final failed = state.phase == VpnRuntimePhase.error;
      final code = failed ? state.messageCode : null;
      _diagnostics?.recordEvent(
        source: 'native',
        stage: stage,
        event: failed ? 'error' : 'info',
        code: code,
      );
      if (code != null) _recordDiagnosticError(code, protocol: state.protocol);
    } catch (_) {
      /* Observation must not influence state handling. */
    }
  }

  void _recordDiagnosticTiming(
    String stage,
    String event,
    int duration,
    int? status,
  ) {
    if (_disposed) return;
    _syncDiagnosticSession();
    _diagnostics?.recordEvent(
      source: 'flutter',
      stage: _diagnosticTimingStage(stage),
      event: event == 'event' ? 'info' : event,
      durationMs: duration,
      httpStatus: status,
    );
  }
}

// The event, snapshot and connection check use the same phase projection.
(String, String, String) _diagnosticReading(
  VpnRuntimeState? sample,
) => switch (sample?.phase) {
  null => ('unknown', 'unknown', 'unknown'),
  VpnRuntimePhase.idle => ('completed', 'disconnected', 'skipped'),
  VpnRuntimePhase.authorizing => ('authentication', 'connecting', 'skipped'),
  VpnRuntimePhase.preparing => ('enrollment', 'connecting', 'skipped'),
  VpnRuntimePhase.connecting => (
    'handshake',
    sample!.isReconnecting ? 'recovering' : 'connecting',
    'skipped',
  ),
  VpnRuntimePhase.connected => ('completed', 'connected', 'passed'),
  VpnRuntimePhase.disconnecting => ('disconnect', 'disconnecting', 'skipped'),
  VpnRuntimePhase.error => ('unknown', 'error', 'failed'),
};

// Keep the first matching stage and its operation together. An API error
// uses 'refresh' unless it names a more specific interrupted operation.
(String, String) _diagnosticError(String code, String domain) {
  final api = domain == 'api';
  final fallback = api ? 'refresh' : 'connect';
  if (code.contains('storage')) return ('storage', fallback);
  if (_marksDisconnect(code)) return ('disconnect', 'disconnect');
  if (code.contains('cleanup') || code.contains('clear_failed')) {
    return ('cleanup', 'disconnect');
  }
  if (code.contains('resume') || code.contains('recovery')) {
    return ('recovery', 'restore');
  }
  if (code.contains('renew')) return ('certificate_renewal', 'renew');
  if (code.startsWith('tls_') || code.contains('handshake')) {
    return ('handshake', fallback);
  }
  if (code.contains('certificate')) return ('certificate', fallback);
  if (code.startsWith('tun_')) return ('adapter_create', fallback);
  if (code.contains('service')) return ('service_start', fallback);
  return (api ? 'api_response' : 'tunnel_start', fallback);
}

bool _marksDisconnect(String value) =>
    value.contains('disconnect') || value.contains('stop');

String _diagnosticTimingStage(String stage) {
  const storage = {
    'rpc.cacheWireGuardProfile',
    'rpc.cacheAmneziaProfile',
    'rpc.discardPreparedProfile',
    'rpc.readPreparedTarget',
    'rpc.hasCachedProfile',
  };
  if (stage.startsWith('storage.') ||
      stage.startsWith('rpc.storage') ||
      storage.contains(stage)) {
    return 'storage';
  }
  if (stage == 'rpc.renewRevokedWireGuardKey') return 'enrollment';
  if (stage == 'rpc.getOpenVpnCertificateStatus' ||
      stage == 'rpc.getOrCreateOpenVpnCsr') {
    return 'certificate';
  }
  if (stage == 'http.open') return 'api_request';
  if (stage.startsWith('http.')) return 'api_response';
  if (_marksDisconnect(stage)) return 'disconnect';
  if (stage.contains('renew')) return 'certificate_renewal';
  if (stage.contains('revoke')) return 'profile_revoke';
  if (stage.contains('csr') || stage.contains('certificate')) {
    return 'certificate';
  }
  if (stage.startsWith('prepare.')) return 'enrollment';
  if (stage.contains('handshake')) return 'handshake';
  if (stage.contains('connect')) return 'tunnel_start';
  return 'unknown';
}
