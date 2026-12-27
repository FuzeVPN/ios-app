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

/// The account's SmartDNS (contract v1): the state the server keeps for the
/// account, its authorized home address, and the server it chooses. The
/// service takes the address from the connection of the request, so it is
/// authorized on the home network with the VPN off. Nothing is stored on the
/// device or sent to native code. What is known belongs to one account
/// session (its lineage), as for the ad blocker; guests are not offered it.
extension VpnSmartDns on VpnAppController {
  SmartDnsApiRepository? get _smartDnsApi =>
      _api is SmartDnsApiRepository ? _api as SmartDnsApiRepository : null;

  /// The current session's state, or null when nothing was read for it.
  _SmartDnsState? get _smartDns {
    final _SmartDnsState? state = _smartDnsState;
    final SessionOperation operation = _sessionOperation;
    return state != null &&
            operation.isCurrent &&
            identical(state.lineage, operation.lineage)
        ? state
        : null;
  }

  /// A limited session (a guest) has no access to it, and a server without
  /// the route (404) does not offer it to this session.
  bool get _smartDnsSupported =>
      _smartDnsApi != null &&
      token != null &&
      profile?.canManageAccount == true &&
      _smartDns?.absent != true;

  /// The server's last answer; null until read.
  SmartDnsStatus? get smartDns => _smartDns?.status;

  /// The choice being saved, else the account's; null until read.
  String? get smartDnsChoice {
    final _SmartDnsState? state = _smartDns;
    return state?.pendingChoice ?? state?.status?.choice;
  }

  bool get smartDnsBusy => _smartDns?.busy ?? false;

  bool get smartDnsLoadFailed => _smartDns?.loadFailed ?? false;

  /// Set by a change that was not made, until the next one or the next
  /// successful read of the state.
  SmartDnsFailure? get smartDnsFailure => _smartDns?.failure;

  /// The originating operation owns its message even when another tap is
  /// ignored or the page is opened again.
  bool get smartDnsNodeFailed => _smartDns?.nodeFailed ?? false;

  /// A tunnel is up or on its way: a request may leave through a server of
  /// the service, whose address is not the home's. On iOS, an error whose
  /// stop is not confirmed may keep the tunnel ([needsStopConfirmation]):
  /// a state read meanwhile is read again once its stop is confirmed.
  bool get smartDnsThroughVpn => isTunnelActive;

  /// The address an authorization would save, read outside the VPN; null
  /// while it is not known.
  String? get smartDnsCurrentIp {
    final _SmartDnsState? state = _smartDns;
    return state == null || state.readThroughVpn || smartDnsThroughVpn
        ? null
        : state.status?.currentIp;
  }

  /// Nothing was read yet for the current session, or the state was read
  /// through the VPN, which has stopped since: its address was a server's.
  bool get smartDnsNeedsLoad {
    if (!supportsSmartDns) return false;
    final _SmartDnsState? state = _smartDns;
    return state == null ||
        (state.readThroughVpn &&
            !smartDnsThroughVpn &&
            !state.busy &&
            !state.loadFailed);
  }

  /// Reads the state again once it was read for this session: the account
  /// screen is shown again, or the app returns to the foreground on it. A
  /// change made elsewhere, or another network, then shows here.
  Future<void> refreshSmartDns() async {
    if (!supportsSmartDns || _smartDns == null) return;
    await loadSmartDns();
  }

  /// Reads the account's state; a failed read can be retried.
  Future<void> loadSmartDns() async {
    final SmartDnsApiRepository? api = _smartDnsApi;
    final SessionOperation operation = _sessionOperation;
    if (_disposed || api == null || !supportsSmartDns || !operation.isCurrent) {
      return;
    }
    final _SmartDnsState state =
        _smartDns ?? (_smartDnsState = _SmartDnsState(operation.lineage));
    if (state.absent || state.busy) return;
    final Completer<void> reading = Completer<void>();
    state.reading = reading.future;
    state.loadFailed = false;
    notifyListeners();
    try {
      await _readSmartDns(state, api, operation, keepOnFailure: true);
      // The refusal of an earlier change says nothing of the state just read.
      if (!state.loadFailed) {
        state.failure = null;
        state.nodeFailed = false;
      }
    } finally {
      state.reading = null;
      reading.complete();
      if (!_disposed) notifyListeners();
    }
  }

  /// Authorizes the current network only for the state the user saw. The
  /// account may have acquired or lost an address since the last frame,
  /// even when the network is unchanged.
  Future<void> authorizeSmartDnsIp({SmartDnsStatus? displayed}) async {
    final SmartDnsStatus? view = displayed ?? smartDns;
    final String? shown = view?.currentIp;
    if (view == null ||
        shown == null ||
        shown != smartDnsCurrentIp ||
        shown == view.ip ||
        view.ip != smartDns?.ip) {
      return;
    }
    final SessionOperation operation = _sessionOperation;
    await _changeSmartDns(
      (SmartDnsApiRepository api, String token) async {
        final SmartDnsStatus fresh = await api.smartDns(token);
        // A sign-out or new admission can complete while the GET is pending.
        // Check before the second request, including after a token renewal.
        operation.check();
        if (!identical(operation, _sessionOperation) || !supportsSmartDns) {
          throw const SessionOperationCancelled();
        }
        if (fresh.currentIp != shown ||
            fresh.ip != view.ip ||
            smartDnsThroughVpn) {
          return fresh;
        }
        return api.authorizeSmartDnsIp(
          token,
          expectedSourceIp: shown,
          expectedIp: view.ip,
        );
      },
      begin: (_SmartDnsState state) => state.authorizingIp = true,
      applied: (SmartDnsStatus status) => status.ip == shown,
    );
  }

  /// Withdraws the authorized home address; the chosen server is kept.
  Future<void> removeSmartDnsIp({String? confirmedIp}) async {
    final String? address = confirmedIp ?? _smartDns?.status?.ip;
    if (address == null) return;
    await _changeSmartDns(
      (SmartDnsApiRepository api, String token) =>
          api.removeSmartDnsIp(token, expectedIp: address),
      begin: (_SmartDnsState state) => state.removingIp = address,
      applied: (SmartDnsStatus status) => status.ip == null,
    );
  }

  /// Saves [node] ([SmartDnsStatus.defaultChoice] or a server identifier) as
  /// the account's server. The choice shows at once; a refusal puts back the
  /// account's and says so.
  Future<void> chooseSmartDnsNode(String node) async {
    if (_smartDns?.status?.choice == node) return;
    await _changeSmartDns(
      (SmartDnsApiRepository api, String token) =>
          api.chooseSmartDnsNode(token: token, node: node),
      begin: (_SmartDnsState state) => state.pendingChoice = node,
      applied: (SmartDnsStatus status) => status.choice == node,
    );
  }

  /// One change at a time, on a state that was read. A read under way ends
  /// first: a return to the app starts one, also behind a confirmation. When
  /// the answer of the change is lost, the server may hold it: the state is
  /// read again instead.
  Future<void> _changeSmartDns(
    Future<SmartDnsStatus> Function(SmartDnsApiRepository api, String token)
    request, {
    required void Function(_SmartDnsState state) begin,
    required bool Function(SmartDnsStatus status) applied,
  }) async {
    final SmartDnsApiRepository? api = _smartDnsApi;
    final _SmartDnsState? state = _smartDns;
    if (_disposed ||
        api == null ||
        !supportsSmartDns ||
        state == null ||
        state.status == null ||
        state.absent ||
        state.saving) {
      return;
    }
    begin(state);
    state.nodeFailed = false;
    state.failure = null;
    notifyListeners();
    try {
      while (state.reading != null) {
        await state.reading;
      }
      // The session may have ended with that read, or the state it read may
      // already be the one asked for.
      final SmartDnsStatus? current = state.status;
      if (_disposed ||
          !identical(state, _smartDns) ||
          !supportsSmartDns ||
          current == null ||
          applied(current)) {
        return;
      }
      // The confirmation concerned the previous address. A replacement
      // needs its own confirmation, even when the session is unchanged.
      if (state.removingIp != null && state.removingIp != current.ip) {
        state.failure = SmartDnsFailure.save;
        return;
      }
      final bool throughVpn = smartDnsThroughVpn;
      final SessionOperation operation = _sessionOperation;
      void checkWrite() {
        operation.check();
        if (_disposed ||
            !identical(operation, _sessionOperation) ||
            !identical(state, _smartDns) ||
            !supportsSmartDns ||
            !state.saving) {
          throw const SessionOperationCancelled();
        }
        if (state.authorizingIp && smartDnsThroughVpn) {
          // Read the home network again after the tunnel has stopped.
          state.readThroughVpn = true;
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
        state
          ..status = status
          ..readThroughVpn = throughVpn || smartDnsThroughVpn
          ..loadFailed = false;
        if (!applied(status)) state.failure = SmartDnsFailure.save;
      } else if (answer.smartDnsAbsent) {
        state.markAbsent();
      } else if (answer.unconfirmed ||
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
        if (status != null && !applied(status)) {
          state.failure = SmartDnsFailure.save;
        }
      } else if (answer.failure case final ApiFailure failure) {
        await _refuseSmartDnsChange(state, api, failure);
      }
    } finally {
      state
        ..nodeFailed = state.pendingChoice != null && state.failure != null
        ..pendingChoice = null
        ..authorizingIp = false
        ..removingIp = null;
      if (!_disposed) notifyListeners();
    }
  }

  /// A change the server refused: the state shown is the one it kept, with
  /// what the refusal says of the account.
  Future<void> _refuseSmartDnsChange(
    _SmartDnsState state,
    SmartDnsApiRepository api,
    ApiFailure failure,
  ) async {
    switch (failure.code) {
      case 'smartdns_node_unavailable':
        // The servers on offer have changed: they are read again.
        await _readSmartDns(state, api, _sessionOperation, keepOnFailure: true);
        if (!state.absent) state.failure = SmartDnsFailure.nodeUnavailable;
      case 'smartdns_unavailable':
        state
          ..status = state.status?.copyWith(available: false)
          ..failure = SmartDnsFailure.save;
      case 'subscription_required':
        // The card says that no subscription is active.
        state.status = state.status?.copyWith(eligible: false);
      case 'smartdns_ip_change_limited':
        final int? wait = failure.retryAfterSeconds;
        state
          ..status = state.status?.copyWith(
            changesLeft: 0,
            nextChangeAt: wait == null
                ? null
                : DateTime.now().toUtc().add(Duration(seconds: wait)),
          )
          ..failure = SmartDnsFailure.changeLimited;
      case 'smartdns_ip_is_vpn':
        state.failure = SmartDnsFailure.vpn;
      case 'smartdns_ipv4_required':
        state.failure = SmartDnsFailure.ipv4Required;
      case 'smartdns_ip_not_public':
        state.failure = SmartDnsFailure.notPublic;
      case 'smartdns_ip_taken':
        state.failure = SmartDnsFailure.taken;
      case 'smartdns_ip_unverified':
        state.failure = SmartDnsFailure.temporarilyUnavailable;
      default:
        state.failure = failure.statusCode == 429
            ? SmartDnsFailure.rateLimited
            : SmartDnsFailure.save;
    }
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
    final bool throughVpn = smartDnsThroughVpn;
    final _AccountSettingAnswer<SmartDnsStatus> answer =
        await _accountSettingRequest(operation, api.smartDns);
    if (answer.value case final SmartDnsStatus status) {
      state
        ..status = status
        ..readThroughVpn = throughVpn || smartDnsThroughVpn
        ..loadFailed = false;
    } else if (answer.smartDnsAbsent) {
      state.markAbsent();
    } else {
      if (!keepOnFailure) state.status = null;
      state.loadFailed = true;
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

  /// [status] was read while a tunnel could carry the request: its current
  /// address may be a server's.
  bool readThroughVpn = false;

  /// The server choice being saved.
  String? pendingChoice;
  bool authorizingIp = false;
  String? removingIp;

  /// The read under way.
  Future<void>? reading;
  bool loadFailed = false;
  SmartDnsFailure? failure;
  bool nodeFailed = false;

  /// The server does not offer it to this session.
  bool absent = false;

  void markAbsent() {
    absent = true;
    status = null;
    loadFailed = false;
    failure = null;
    nodeFailed = false;
  }

  bool get saving =>
      pendingChoice != null || authorizingIp || removingIp != null;

  bool get busy => reading != null || saving;
}
