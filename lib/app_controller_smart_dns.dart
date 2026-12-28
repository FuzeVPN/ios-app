part of 'app_controller.dart';

/// Why the last SmartDNS change was not made.
enum SmartDnsFailure {
  /// Refused, or its answer and the state read after it were lost; also an
  /// address that changed between its display and its authorization.
  save,

  /// The service could not establish the address: nothing can be authorized
  /// for the moment.
  temporarilyUnavailable,

  /// The chosen server no longer offers SmartDNS.
  nodeUnavailable,

  /// Too many changes in a minute.
  rateLimited,

  /// The request left through one of the service's servers: the VPN is on.
  vpn,

  /// The request left in IPv6.
  ipv4Required,

  /// A private, shared or reserved address.
  notPublic,

  /// Another subscribed account has authorized this address.
  taken,

  /// Three address changes were made in 24 hours.
  changeLimited,
}

extension SmartDnsActions on SmartDnsStatus {
  bool get canChooseRelay => available && eligible;
  bool get canAuthorizeIp =>
      canChooseRelay && changesLeft > 0 && !currentIpIsPrivate;

  // Even a fresh sample may be a local or carrier-shared IPv4 address.
  bool get currentIpIsPrivate =>
      switch (currentIp?.split('.').map(int.parse).toList()) {
        [0 || 10 || 127, ...] ||
        [100, >= 64 && <= 127, ...] ||
        [169, 254, ...] ||
        [172, >= 16 && <= 31, ...] ||
        [192, 168, ...] => true,
        _ => false,
      };
}

enum _SmartDnsAction { authorize, remove, choose }

// Keep the target and the identity of the gesture, even if a queued read
// is the first reply that confirms or contradicts the change.
final class _SmartDnsChange {
  _SmartDnsChange(this.action, this.target)
    : attemptedWrite = action != _SmartDnsAction.authorize;

  final _SmartDnsAction action;
  final String target;
  // Authorization first reads a fresh address. Losing that GET alone
  // never warrants reconciling an uncertain write.
  bool attemptedWrite;

  bool applied(SmartDnsStatus status) => switch (action) {
    _SmartDnsAction.authorize => status.ip == target,
    _SmartDnsAction.remove => status.ip == null,
    _SmartDnsAction.choose => status.choice == target,
  };

  bool stillRefused(SmartDnsStatus status) =>
      !applied(status) &&
      (action != _SmartDnsAction.authorize || status.currentIp == target);
}

typedef _SmartDnsRefusal = ({_SmartDnsChange change, SmartDnsFailure failure});

/// The account's SmartDNS (contract v1): the state the server keeps for the
/// account, its authorized home address, and the server it chooses. The
/// service takes the address from the connection of the request, so it is
/// authorized on the home network with the VPN off. Nothing is stored on the
/// device or sent to native code. What is known belongs to one account
/// session (its lineage), as for the ad blocker; guests are not offered it.
extension VpnSmartDns on VpnAppController {
  /// One capability gate for reads, writes and their continuations.
  SmartDnsApiRepository? get _smartDnsApi {
    final Object api = _api;
    if (api is SmartDnsApiRepository &&
        token != null &&
        profile?.canManageAccount == true &&
        _smartDns?.absent != true) {
      return api;
    }
    return null;
  }

  /// The current session's state, or null when nothing was read for it.
  _SmartDnsState? get _smartDns =>
      _ownsAccountSetting(_smartDnsState?.lineage) ? _smartDnsState : null;

  /// A limited session (a guest) has no access to it, and a server without
  /// the route (404) does not offer it to this session.
  bool get _smartDnsSupported => _smartDnsApi != null;

  _SmartDnsState? get _activeSmartDns =>
      !_disposed && supportsSmartDns ? _smartDns : null;

  /// The server's last answer; null until read.
  SmartDnsStatus? get smartDns => _smartDns?.status;

  /// The choice being saved, else the account's; null until read.
  String? get smartDnsChoice {
    final _SmartDnsState? state = _smartDns;
    return state?.pendingChoice ?? state?.status?.choice;
  }

  bool get smartDnsBusy => _smartDns?.busy ?? false;

  Object? get smartDnsLoadFailureId => _smartDns?.loadFailureId;
  bool get smartDnsLoadFailed => smartDnsLoadFailureId != null;

  /// Set by a change that was not made, until the next one or a successful
  /// read requested after the refusal.
  SmartDnsFailure? get smartDnsFailure => _smartDns?.refusal?.failure;
  Object? get smartDnsFailureId => _smartDns?.refusal?.change;

  /// The originating operation owns its message even when another tap is
  /// ignored or the page is opened again.
  bool get smartDnsNodeFailed =>
      _smartDns?.refusal?.change.action == _SmartDnsAction.choose;

  /// A tunnel is up or on its way: a request may leave through a server of
  /// the service, whose address is not the home's. On iOS, an error whose
  /// stop is not confirmed may keep the tunnel ([needsStopConfirmation]):
  /// a state read meanwhile is read again once its stop is confirmed.
  bool get smartDnsThroughVpn => isTunnelActive;

  // Both the address and its family belong to the network of the request.
  // A stale answer may still describe the account's authorized address.
  SmartDnsStatus? get _smartDnsNetwork {
    final _SmartDnsState? state = _smartDns;
    return state == null || state.staleAddress || smartDnsThroughVpn
        ? null
        : state.status;
  }

  String? get smartDnsCurrentIp => _smartDnsNetwork?.currentIp;
  bool get smartDnsCurrentIpIsIpv6 =>
      _smartDnsNetwork?.currentIpIsIpv6 ?? false;

  /// Nothing was read for this session, or the network needs a fresh sample
  /// after the tunnel stopped. A failed read waits for an explicit retry.
  bool get smartDnsNeedsLoad {
    if (!supportsSmartDns) return false;
    final _SmartDnsState? state = _smartDns;
    return state == null ||
        (state.staleAddress &&
            !smartDnsThroughVpn &&
            !state.busy &&
            !state.loadFailed);
  }

  /// Reads the state again once it was read for this session: the account
  /// screen is shown again, or the app returns to the foreground on it. A
  /// change made elsewhere, or another network, then shows here.
  Future<void> refreshSmartDns() async {
    final state = _activeSmartDns;
    if (state == null) return;
    if (state.busy) {
      state.refreshQueued = true;
      if (!state.staleAddress) {
        state.staleAddress = true;
        notifyListeners();
      }
      return;
    }
    await loadSmartDns();
  }

  // A change can already be waiting for this read. Finish it first, then
  // reconcile the account once, provided it still owns the request.
  void _smartDnsSettled(_SmartDnsState state, {_SmartDnsRefusal? recheck}) {
    if (_disposed) return;
    if (state.refreshQueued &&
        !state.busy &&
        identical(state, _activeSmartDns)) {
      state.refreshQueued = false;
      unawaited(_loadSmartDns(recheck: recheck));
    } else {
      notifyListeners();
    }
  }

  /// Reads the account's state; a failed read can be retried.
  Future<void> loadSmartDns() =>
      _loadSmartDns(recheck: smartDnsNeedsLoad ? _smartDns?.refusal : null);

  Future<void> _loadSmartDns({_SmartDnsRefusal? recheck}) async {
    final SmartDnsApiRepository? api = _smartDnsApi;
    final SessionOperation operation = _sessionOperation;
    if (_disposed || api == null || !operation.isCurrent) {
      return;
    }
    final _SmartDnsState state =
        _smartDns ?? (_smartDnsState = _SmartDnsState(operation.lineage));
    if (state.busy) return;
    final Completer<void> reading = Completer<void>();
    state
      ..reading = reading.future
      ..staleAddress = true
      ..loadFailureId = null;
    notifyListeners();
    try {
      await _readSmartDns(state, api, operation, keepOnFailure: true);
      // A new decision waiting for this read already owns the feedback.
      if (!state.loadFailed && !state.saving) {
        final status = state.status;
        state.refusal =
            status != null && recheck?.change.stillRefused(status) == true
            ? recheck
            : null;
      }
    } finally {
      state.reading = null;
      reading.complete();
      _smartDnsSettled(state);
    }
  }

  /// Authorizes the current network only for the state the user saw. The
  /// account may have acquired or lost an address since the last frame,
  /// even when the network is unchanged.
  Future<void> authorizeSmartDnsIp({SmartDnsStatus? displayed}) async {
    final view = displayed ?? smartDns;
    if (view == null) return;
    final shown = view.currentIp;
    if (shown == null || shown == view.ip || !view.canAuthorizeIp) return;
    bool sameAddress(SmartDnsStatus? status) =>
        status?.currentIp == shown && status?.ip == view.ip;
    if (!sameAddress(_smartDnsNetwork)) return;
    final SessionOperation operation = _sessionOperation;
    final displayedRun = _tunnelRun;
    final change = _SmartDnsChange(_SmartDnsAction.authorize, shown);
    await _changeSmartDns(change, (api, token) async {
      change.attemptedWrite = false;
      final SmartDnsStatus fresh = await api.smartDns(token);
      // A sign-out or new admission can complete while the GET is pending.
      // Check before the second request, including after a token renewal.
      operation.check();
      if (!identical(operation, _sessionOperation) || !supportsSmartDns) {
        throw const SessionOperationCancelled();
      }
      if (!fresh.canAuthorizeIp ||
          !sameAddress(fresh) ||
          displayedRun != _smartDnsNetworkRun) {
        return fresh;
      }
      change.attemptedWrite = true;
      return api.authorizeSmartDnsIp(
        token,
        expectedSourceIp: shown,
        expectedIp: view.ip,
      );
    });
  }

  /// Withdraws the authorized home address; the chosen server is kept.
  Future<void> removeSmartDnsIp({String? confirmedIp}) async {
    final String? address = confirmedIp ?? _smartDns?.status?.ip;
    if (address == null) return;
    await _changeSmartDns(
      _SmartDnsChange(_SmartDnsAction.remove, address),
      (api, token) => api.removeSmartDnsIp(token, expectedIp: address),
    );
  }

  /// Saves [node] ([SmartDnsStatus.defaultChoice] or a server identifier) as
  /// the account's server. The choice shows at once; a refusal puts back the
  /// account's and says so.
  Future<void> chooseSmartDnsNode(String node) async {
    if (smartDns?.choice == node) return;
    await _changeSmartDns(
      _SmartDnsChange(_SmartDnsAction.choose, node),
      (api, token) => api.chooseSmartDnsNode(token: token, node: node),
    );
  }

  /// One change at a time, on a state that was read. A read under way ends
  /// first: a return to the app starts one, also behind a confirmation. When
  /// the answer of the change is lost, the server may hold it: the state is
  /// read again instead.
  Future<void> _changeSmartDns(
    _SmartDnsChange change,
    Future<SmartDnsStatus> Function(SmartDnsApiRepository api, String token)
    request,
  ) async {
    final SmartDnsApiRepository? api = _smartDnsApi;
    final _SmartDnsState? state = _smartDns;
    if (_disposed ||
        api == null ||
        state == null ||
        state.status == null ||
        state.saving) {
      return;
    }
    state
      ..pending = change
      ..refusal = null;
    SmartDnsFailure? failure;
    notifyListeners();
    try {
      while (state.reading != null) {
        await state.reading;
      }
      // The session may have ended with that read, or the state it read may
      // already be the one asked for.
      final SmartDnsStatus? current = state.status;
      if (!identical(state, _activeSmartDns) ||
          current == null ||
          change.applied(current)) {
        return;
      }
      // Recheck the latest account state. A removal concerns exactly the
      // address confirmed, even when the subscription has since changed.
      switch (change.action) {
        case _SmartDnsAction.remove:
          if (change.target != current.ip) {
            failure = SmartDnsFailure.save;
            return;
          }
        case _SmartDnsAction.choose:
          if (!current.canChooseRelay) return;
        case _SmartDnsAction.authorize:
          if (!current.canAuthorizeIp) return;
      }
      final network = _smartDnsNetworkRun;
      final SessionOperation operation = _sessionOperation;
      void checkWrite() {
        operation.check();
        if (!identical(operation, _sessionOperation) ||
            !identical(state, _activeSmartDns) ||
            !identical(state.pending, change)) {
          throw const SessionOperationCancelled();
        }
        if (change.action == _SmartDnsAction.authorize &&
            !_sameHomeNetwork(network)) {
          // Read the home network again after the tunnel has stopped.
          state.staleAddress = true;
          throw const SessionOperationCancelled();
        }
      }

      final _AccountSettingAnswer<SmartDnsStatus> answer =
          await _accountSettingRequest(operation, (String token) {
            checkWrite();
            // Opening the connection can outlive the session or a network
            // change. Recheck at the transport's first write as well.
            return ApiRequestDeadline.guarded(
              () => request(api, token),
              beforeWrite: checkWrite,
            );
          });
      if (answer.value case final SmartDnsStatus status) {
        _acceptSmartDns(state, status, network);
        if (!change.applied(status)) failure = SmartDnsFailure.save;
      } else if (answer.smartDnsAbsent) {
        state.markAbsent();
      } else if ((answer.unconfirmed && change.attemptedWrite) ||
          answer.failure?.code == 'smartdns_ip_changed') {
        // The server also compares addresses atomically. Never retry a
        // conflict with a different address: show it for a new decision.
        await _readSmartDns(
          state,
          api,
          _sessionOperation,
          keepOnFailure: false,
        );
        final SmartDnsStatus? status = state.status;
        if (status != null && !change.applied(status)) {
          failure = SmartDnsFailure.save;
        }
      } else if (answer.failure case final ApiFailure reason) {
        failure = await _refuseSmartDnsChange(state, api, reason);
      }
    } finally {
      state
        ..pending = null
        ..refusal = failure == null ? null : (change: change, failure: failure);
      // A lost confirmation may still be resolved by a queued read.
      _smartDnsSettled(
        state,
        recheck:
            state.refusal ??
            (state.loadFailed && state.status == null
                ? (change: change, failure: SmartDnsFailure.save)
                : null),
      );
    }
  }

  /// A change the server refused: the state shown is the one it kept, with
  /// what the refusal says of the account.
  Future<SmartDnsFailure?> _refuseSmartDnsChange(
    _SmartDnsState state,
    SmartDnsApiRepository api,
    ApiFailure failure,
  ) async {
    switch (failure.code) {
      case 'smartdns_node_unavailable':
        // The servers on offer have changed: they are read again.
        await _readSmartDns(state, api, _sessionOperation, keepOnFailure: true);
        return state.absent || state.status?.choice == state.pendingChoice
            ? null
            : SmartDnsFailure.nodeUnavailable;
      case 'smartdns_unavailable':
        state.status = state.status?.copyWith(available: false);
        return SmartDnsFailure.save;
      case 'subscription_required':
        // The card says that no subscription is active.
        state.status = state.status?.copyWith(eligible: false);
        return null;
      case 'smartdns_ip_change_limited':
        final int? wait = failure.retryAfterSeconds;
        state.status = state.status?.copyWith(
          changesLeft: 0,
          nextChangeAt: wait == null
              ? null
              : DateTime.now().toUtc().add(Duration(seconds: wait)),
        );
        return SmartDnsFailure.changeLimited;
      default:
        // The specific code takes precedence, including for a 429 response.
        const addressErrors = {
          'smartdns_ip_is_vpn': SmartDnsFailure.vpn,
          'smartdns_ipv4_required': SmartDnsFailure.ipv4Required,
          'smartdns_ip_not_public': SmartDnsFailure.notPublic,
          'smartdns_ip_taken': SmartDnsFailure.taken,
          'smartdns_ip_unverified': SmartDnsFailure.temporarilyUnavailable,
        };
        final reason = addressErrors[failure.code];
        if (reason == SmartDnsFailure.ipv4Required ||
            reason == SmartDnsFailure.notPublic) {
          // Refresh the contradicted network sample without repeating the PUT.
          state.staleAddress = true;
        }
        return reason ??
            (failure.statusCode == 429
                ? SmartDnsFailure.rateLimited
                : SmartDnsFailure.save);
    }
  }

  // Only a sample taken outside the VPN with no intervening tunnel is valid.
  int? get _smartDnsNetworkRun => smartDnsThroughVpn ? null : _tunnelRun;

  bool _sameHomeNetwork(int? run) => run != null && run == _smartDnsNetworkRun;

  void _acceptSmartDns(_SmartDnsState state, SmartDnsStatus status, int? run) {
    state
      ..status = status
      ..staleAddress = !_sameHomeNetwork(run)
      ..loadFailureId = null;
  }

  /// Reads the server's state into [state]. Unreadable after a change whose
  /// outcome is unknown ([keepOnFailure] false), no state is shown: the card
  /// waits for a read that succeeds.
  Future<void> _readSmartDns(
    _SmartDnsState state,
    SmartDnsApiRepository api,
    SessionOperation operation, {
    required bool keepOnFailure,
  }) async {
    if (!operation.isCurrent || !identical(operation.lineage, state.lineage)) {
      return;
    }
    final network = _smartDnsNetworkRun;
    final _AccountSettingAnswer<SmartDnsStatus> answer =
        await _accountSettingRequest(operation, api.smartDns);
    if (answer.value case final SmartDnsStatus status) {
      _acceptSmartDns(state, status, network);
    } else if (answer.smartDnsAbsent) {
      state.markAbsent();
    } else {
      if (!keepOnFailure) state.status = null;
      state.loadFailureId = Object();
    }
  }
}

extension on _AccountSettingAnswer<SmartDnsStatus> {
  /// No route on this server, a closed account, or a session the service
  /// limits (a guest's): SmartDNS is not offered.
  bool get smartDnsAbsent =>
      absent ||
      (failure is ApiException && failure?.code == 'account_login_required');
}

/// What this app knows of SmartDNS during one account session.
class _SmartDnsState {
  _SmartDnsState(this.lineage);

  final Object lineage;

  /// The server's last answer.
  SmartDnsStatus? status;

  /// The network may have changed, or a tunnel may have carried the request.
  bool staleAddress = false;

  _SmartDnsChange? pending;
  String? get pendingChoice =>
      pending?.action == _SmartDnsAction.choose ? pending?.target : null;

  /// The read under way.
  Future<void>? reading;
  bool refreshQueued = false;
  Object? loadFailureId;
  bool get loadFailed => loadFailureId != null;
  _SmartDnsRefusal? refusal;

  /// The server does not offer it to this session.
  bool absent = false;

  void markAbsent() {
    absent = true;
    status = null;
    loadFailureId = null;
    refusal = null;
  }

  bool get saving => pending != null;

  bool get busy => reading != null || saving;
}
