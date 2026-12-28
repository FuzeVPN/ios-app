part of 'app_controller.dart';

/// The account's ad blocker (DNS filter contract v1): one choice kept by the
/// server for every device of the account, applied by the nodes' resolver
/// within seconds. Nothing is stored on the device or sent to native code,
/// and the tunnel never reconnects. What is known belongs to one account
/// session (its lineage): another admission reads the choice again, and so
/// does each return to the account screen ([refreshAdBlocker]).
extension VpnAdBlocker on VpnAppController {
  DnsFilterApiRepository? get _dnsFilterApi =>
      _capability<DnsFilterApiRepository>(_api);

  /// The current session's state, or null when nothing was read for it.
  _AdBlockerState? get _adBlocker =>
      _ownsAccountSetting(_adBlockerState?.lineage) ? _adBlockerState : null;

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

  bool get adBlockerBusy => _adBlocker?.busy ?? false;

  // Successive failures can have the same message, even in the same frame.
  Object? get adBlockerLoadFailureId => _adBlocker?.loadFailureId;
  Object? get adBlockerSaveFailureId => _adBlocker?.saveFailureId;
  bool get adBlockerLoadFailed => adBlockerLoadFailureId != null;
  bool get adBlockerSaveFailed => adBlockerSaveFailureId != null;

  /// Nothing was read yet for the current session.
  bool get adBlockerNeedsLoad => supportsAdBlocker && _adBlocker == null;

  /// Returning to Account queues a single read behind an active request.
  Future<void> refreshAdBlocker() async {
    final state = _adBlocker;
    if (state == null || !supportsAdBlocker) return;
    if (state.busy) {
      state.refreshQueued = true;
      return;
    }
    await loadAdBlocker();
  }

  Future<void> loadAdBlocker() => _syncAdBlocker();

  /// The optimistic choice is visible until the write, including any
  /// reconciliation after a lost response, finishes.
  Future<void> setAdBlocking(bool enabled) => _syncAdBlocker(save: enabled);

  /// A refresh queued before a write failed must keep that failure unless
  /// the account now has the requested choice, e.g. from another device.
  Future<void> _syncAdBlocker({bool? save, bool? recheck}) async {
    final api = _dnsFilterApi;
    final operation = _sessionOperation;
    if (_disposed || api == null || !operation.isCurrent) return;
    final current = _adBlocker;
    if (save == null) {
      if (token == null) return;
    } else {
      final saved = current?.settings;
      if (saved == null || saved.adBlocking == save) return;
    }
    final state =
        current ?? (_adBlockerState = _AdBlockerState(operation.lineage));
    if (state.absent || state.busy) return;
    state
      ..busy = true
      ..pending = save
      ..loadFailureId = null;
    if (save != null) state.saveFailureId = null;
    notifyListeners();
    try {
      var answer = await _accountSettingRequest<DnsFilterSettings>(
        operation,
        save == null
            ? api.dnsFilter
            : (token) => api.updateDnsFilter(token: token, adBlocking: save),
      );
      // After an uncertain write, a successful GET is authoritative. A
      // second failure hides both choices until a new read succeeds.
      final reconcile = save != null && answer.unconfirmed;
      if (reconcile) {
        if (!_ownsAccountSetting(state.lineage)) return;
        answer = await _accountSettingRequest(_sessionOperation, api.dnsFilter);
      }
      if (answer.value case final settings?) {
        state.accept(settings, save ?? recheck);
      } else if (answer.absent) {
        state
          ..absent = true
          ..saveFailureId = null;
      } else if (save == null || reconcile) {
        if (reconcile) state.settings = null;
        state.loadFailureId = Object();
      } else {
        state.saveFailureId = Object();
      }
    } finally {
      state
        ..busy = false
        ..pending = null;
      if (!_disposed &&
          state.refreshQueued &&
          identical(state, _adBlocker) &&
          supportsAdBlocker) {
        state.refreshQueued = false;
        final failed =
            state.saveFailureId != null || state.loadFailureId != null;
        unawaited(_syncAdBlocker(recheck: failed ? save : null));
      } else {
        notifyListeners();
      }
    }
  }
}

extension _AccountSettings on VpnAppController {
  bool _ownsAccountSetting(Object? lineage) =>
      _sessionOperation.isCurrent &&
      identical(_sessionOperation.lineage, lineage);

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
    ApiFailure? failure;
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
        renewed = _accessRefused(error);
      }
      if (!renewed) return _AccountSettingAnswer.failed(error);
      failure = error;
    } on SessionOperationCancelled {
      // Another request may have renewed the token before this one was sent.
    }
    if (!afterGuestRenewal) {
      final next = await _renewedSettingOperation(operation);
      if (next != null) {
        return _accountSettingRequest(next, request, afterGuestRenewal: true);
      }
    }
    return _AccountSettingAnswer.failed(failure);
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
            _ownsAccountSetting(operation.lineage)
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
  bool busy = false;
  bool refreshQueued = false;
  Object? loadFailureId;
  Object? saveFailureId;

  /// The server has no such route: nothing is offered for this session.
  bool absent = false;

  void accept(DnsFilterSettings value, bool? requested) {
    settings = value;
    if (requested == null || value.adBlocking == requested) {
      saveFailureId = null;
    } else {
      saveFailureId ??= Object();
    }
  }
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
  bool get unconfirmed => _writeUnconfirmed(failure);
}
