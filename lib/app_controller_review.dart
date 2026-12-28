part of 'app_controller.dart';

/// The platform review card, asked for after a stop the
/// user requested, once enough connections succeeded, then spaced out as
/// [ReviewPromptState] says. Optional and silent: a platform without it, a
/// storage failure or the store's refusal shows nothing and never touches the VPN.
extension _ReviewPrompt on VpnAppController {
  /// A tunnel that comes up counts once; the recovery or the restore of a
  /// connection already counted does not count again.
  void _noteTunnelForReview(VpnRuntimeState previous, VpnRuntimeState state) {
    // The startup check can outlive initialization.
    if (state.isReconnecting) {
      _restoringReviewTunnel |= isInitializing;
      return;
    }
    final restoring = previous.isReconnecting
        ? _restoringReviewTunnel
        : isInitializing && previous.phase == VpnRuntimePhase.idle;
    _restoringReviewTunnel = false;
    // A recovery can carry a start time before the first confirmation.
    // Compare the confirmed time to the persisted one, not the recovery.
    if (state.phase != VpnRuntimePhase.connected ||
        previous.phase == VpnRuntimePhase.connected ||
        (previous.isReconnecting && state.connectedAt == null)) {
      return;
    }
    _updateReviewPrompt((current, _) async {
      final next = current.withConnection(
        connectedAt: state.connectedAt,
        restoring: restoring,
      );
      return identical(next, current) ? null : next;
    });
  }

  /// The user's own stop has left the tunnel stopped, without an error.
  void _afterUserStop() {
    final run = _tunnelRun;
    bool stillStopped() =>
        !_disposed &&
        !_startingTunnel &&
        run == _tunnelRun &&
        tunnelState.phase == VpnRuntimePhase.idle &&
        tunnelState.messageCode == null;
    if (!stillStopped()) return;
    _updateReviewPrompt((current, gateway) async {
      // The serialized read can finish after a new start or a late failure.
      final now = DateTime.now();
      if (!stillStopped() || _appInBackground || !current.isDue(now)) {
        return null;
      }
      return await gateway.requestInAppReview() ? current.requested(now) : null;
    });
  }

  /// Where the stop goes through Android's VPN settings (Android 8 and 9, a
  /// permanent VPN), the request waits for the return to the app, and only
  /// follows a tunnel actually stopped there.
  void _afterReturnFromVpnSettings() {
    if (!_reviewAfterStopInSettings) return;
    _reviewAfterStopInSettings = false;
    _afterUserStop();
  }

  void _updateReviewPrompt([
    Future<ReviewPromptState?> Function(ReviewPromptState, InAppReviewGateway)?
    change,
  ]) {
    final Object gateway = _tunnel;
    if (gateway is! InAppReviewGateway) return;
    _reviewPromptWrites = _reviewPromptWrites.then((_) async {
      try {
        final saved = ReviewPromptState.decode(
          await gateway.readReviewPromptState(),
        );
        // A launched prompt counts even if its write failed. Fold it into
        // the next write, unless storage already records as many requests.
        final pending = _unsavedReviewPrompt;
        if (pending != null && pending.requests <= saved.requests) {
          _unsavedReviewPrompt = null;
        }
        final next =
            await change?.call(_unsavedReviewPrompt ?? saved, gateway) ??
            _unsavedReviewPrompt;
        if (next == null) return;
        if (next.requests > saved.requests) _unsavedReviewPrompt = next;
        await gateway.writeReviewPromptState(next.encode());
        _unsavedReviewPrompt = null;
      } catch (_) {
        // A storage or platform failure never interrupts the VPN.
      }
    });
  }
}
