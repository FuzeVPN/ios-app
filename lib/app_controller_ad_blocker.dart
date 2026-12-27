part of 'app_controller.dart';

/// The account's ad blocker (DNS filter contract v1): one choice kept by the
/// server for every device of the account, applied by the nodes' resolver
/// within seconds. Nothing is stored on the device or sent to native code,
/// and the tunnel never reconnects. What is known belongs to one account
/// session (its lineage): another admission reads the choice again, and so
/// does each return to the account screen ([refreshAdBlocker]).
extension VpnAdBlocker on VpnAppController {
  DnsFilterApiRepository? get _dnsFilterApi =>
      _api is DnsFilterApiRepository ? _api as DnsFilterApiRepository : null;

  /// The current session's state, or null when nothing was read for it.
  _AdBlockerState? get _adBlocker {
    final _AdBlockerState? state = _adBlockerState;
    final SessionOperation operation = _sessionOperation;
    return state != null &&
            operation.isCurrent &&
            identical(state.lineage, operation.lineage)
        ? state
        : null;
  }

  /// A server without the route (404) does not offer it to this session.
  bool get _adBlockerSupported =>
      _dnsFilterApi != null && token != null && _adBlocker?.absent != true;

  /// The switch: the choice being saved, else the account's; null until read.
  bool? get adBlocking {
    final _AdBlockerState? state = _adBlocker;
    return state?.pending ?? state?.settings?.adBlocking;
  }

  /// False while the service has turned the blocker off for everyone.
  bool get adBlockerAvailable => _adBlocker?.settings?.available ?? true;

  bool get adBlockerBusy {
    final _AdBlockerState? state = _adBlocker;
    return state != null && (state.loading || state.pending != null);
  }

  bool get adBlockerLoadFailed => _adBlocker?.loadFailed ?? false;
  bool get adBlockerSaveFailed => _adBlocker?.saveFailed ?? false;

  /// Nothing was read yet for the current session.
  bool get adBlockerNeedsLoad => supportsAdBlocker && _adBlocker == null;

  /// Reads the choice again once it was read for this session: the account
  /// screen is shown again, or the app returns to the foreground on it. A
  /// change made on another device, or by the service, then shows here.
  Future<void> refreshAdBlocker() async {
    if (!supportsAdBlocker || _adBlocker == null) return;
    await loadAdBlocker();
  }

  /// Reads the account's choice; a failed read can be retried.
  Future<void> loadAdBlocker() async {
    final DnsFilterApiRepository? api = _dnsFilterApi;
    final SessionOperation operation = _sessionOperation;
    if (_disposed || api == null || token == null || !operation.isCurrent) {
      return;
    }
    final _AdBlockerState state =
        _adBlocker ?? (_adBlockerState = _AdBlockerState(operation.lineage));
    if (state.absent || state.loading || state.pending != null) return;
    state.loading = true;
    state.loadFailed = false;
    notifyListeners();
    try {
      final _AccountSettingAnswer<DnsFilterSettings> answer =
          await _accountSettingRequest(operation, api.dnsFilter);
      if (answer.value case final DnsFilterSettings settings) {
        state
          ..settings = settings
          ..saveFailed = false;
      } else if (answer.absent) {
        state.absent = true;
      } else {
        state.loadFailed = true;
      }
    } finally {
      state.loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Saves [enabled] for the account. The switch shows it at once; a refusal
  /// puts back the account's choice and says so. When the answer is lost,
  /// the server may hold the new choice: it is read again instead.
  Future<void> setAdBlocking(bool enabled) async {
    final DnsFilterApiRepository? api = _dnsFilterApi;
    final SessionOperation operation = _sessionOperation;
    final _AdBlockerState? state = _adBlocker;
    final DnsFilterSettings? saved = state?.settings;
    if (_disposed ||
        api == null ||
        state == null ||
        saved == null ||
        state.loading ||
        state.pending != null ||
        saved.adBlocking == enabled) {
      return;
    }
    state.pending = enabled;
    state.saveFailed = false;
    notifyListeners();
    try {
      final _AccountSettingAnswer<DnsFilterSettings> answer =
          await _accountSettingRequest(
            operation,
            (String token) =>
                api.updateDnsFilter(token: token, adBlocking: enabled),
          );
      if (answer.value case final DnsFilterSettings settings) {
        state
          ..settings = settings
          ..loadFailed = false;
      } else if (answer.absent) {
        state.absent = true;
      } else if (answer.unconfirmed) {
        await _readAfterUnconfirmedSave(state, api, enabled);
      } else {
        state.saveFailed = true;
      }
    } finally {
      state.pending = null;
      if (!_disposed) notifyListeners();
    }
  }

  /// The server's choice after a save whose answer was lost. Unreadable too,
  /// neither choice is shown: the switch waits for a read that succeeds.
  Future<void> _readAfterUnconfirmedSave(
    _AdBlockerState state,
    DnsFilterApiRepository api,
    bool requested,
  ) async {
    // A guest token renewal may have replaced the operation, not the lineage.
    final SessionOperation operation = _sessionOperation;
    if (!operation.isCurrent || !identical(operation.lineage, state.lineage)) {
      return;
    }
    final _AccountSettingAnswer<DnsFilterSettings> answer =
        await _accountSettingRequest(operation, api.dnsFilter);
    if (answer.value case final DnsFilterSettings settings) {
      state
        ..settings = settings
        ..loadFailed = false
        ..saveFailed = settings.adBlocking != requested;
    } else if (answer.absent) {
      state.absent = true;
    } else {
      state
        ..settings = null
        ..loadFailed = true;
    }
  }

  /// [request] for an account setting (this blocker, or SmartDNS in
  /// app_controller_smart_dns.dart) with the session's access, renewed first
  /// when it expires soon. A refused access ends the session as for any
  /// account request, except a guest's: its token is renewed and the request
  /// sent once more, also when another request renewed it first. An ended or
  /// replaced session answers nothing.
  Future<_AccountSettingAnswer<T>> _accountSettingRequest<T extends Object>(
    SessionOperation operation,
    Future<T> Function(String token) request, {
    bool afterGuestRenewal = false,
  }) async {
    try {
      if (_accessDueForRenewal && !await _renewAccessForOperation()) {
        return const _AccountSettingAnswer.failed(null);
      }
      operation.check();
      // A connection can open after sign-out. Each retry, including a guest
      // renewal, must use the operation that authorized this particular send.
      final T value = await _authorized(
        (token) => ApiRequestDeadline.guarded(
          () => request(token),
          beforeWrite: operation.check,
        ),
      );
      // A guest token renewed meanwhile keeps the account: the answer holds.
      if (_settingRenewal(operation) == null) operation.check();
      return _AccountSettingAnswer.value(value);
    } on ApiFailure catch (error) {
      var renewed = false;
      try {
        renewed = await _handleSessionFailure(
          error,
          operation,
          allowGuestRenewal: !afterGuestRenewal,
        );
      } on SessionOperationCancelled {
        // The session ended or was replaced meanwhile, or another request
        // renewed the guest token this one was refused with.
        renewed = error.code == 'unauthorized' || error.statusCode == 401;
      }
      if (renewed && !afterGuestRenewal) {
        final SessionOperation? next = await _renewedSettingOperation(
          operation,
        );
        if (next != null) {
          return _accountSettingRequest(
            next,
            request,
            afterGuestRenewal: true,
          );
        }
      }
      return _AccountSettingAnswer.failed(error);
    } on SessionOperationCancelled {
      // Another request renewed the guest token before this one was sent.
      final SessionOperation? next = afterGuestRenewal
          ? null
          : await _renewedSettingOperation(operation);
      if (next != null) {
        return _accountSettingRequest(next, request, afterGuestRenewal: true);
      }
      return const _AccountSettingAnswer.failed(null);
    }
  }

  /// [_settingRenewal] once the renewal under way, if any, has ended: it
  /// retires the old operation before it stores and adopts the new token.
  Future<SessionOperation?> _renewedSettingOperation(
    SessionOperation operation,
  ) async {
    if (operation.isCurrent) return null;
    final _GuestRenewal? renewal = _guestRenewal;
    if (renewal != null) await renewal.task;
    return _settingRenewal(operation);
  }

  /// The operation a guest token renewal put in place of [operation], whose
  /// account session goes on; null while [operation] is current, or once its
  /// session ended or was replaced.
  SessionOperation? _settingRenewal(SessionOperation operation) {
    final SessionOperation current = _sessionOperation;
    return !identical(current, operation) &&
            current.isCurrent &&
            identical(current.lineage, operation.lineage)
        ? current
        : null;
  }
}

/// What this app knows of the ad blocker during one account session.
class _AdBlockerState {
  _AdBlockerState(this.lineage);

  final Object lineage;

  /// The server's last answer.
  DnsFilterSettings? settings;

  /// The choice being saved.
  bool? pending;
  bool loading = false;
  bool loadFailed = false;
  bool saveFailed = false;

  /// The server has no such route: nothing is offered for this session.
  bool absent = false;
}

/// One request's outcome: the server's answer, or the failure without one
/// (null when no answer can be read from it: a session ended or replaced, an
/// access that could not be renewed).
class _AccountSettingAnswer<T extends Object> {
  const _AccountSettingAnswer.value(T this.value) : failure = null;

  const _AccountSettingAnswer.failed(this.failure) : value = null;

  final T? value;
  final ApiFailure? failure;

  bool get absent => failure is ApiException && failure?.statusCode == 404;

  /// No answer, one this app refused, a success outside the contract or a
  /// server error: a write may have been applied all the same.
  bool get unconfirmed => switch (failure) {
    ApiNetworkException() || ApiProtocolException() => true,
    ApiFailure(:final int statusCode) => statusCode < 300 || statusCode >= 500,
    _ => false,
  };
}
