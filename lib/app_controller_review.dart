part of 'app_controller.dart';

/// The platform review card, asked for after a stop the
/// user requested, once enough connections succeeded, then spaced out as
/// [ReviewPromptState] says. Optional and silent: a platform without it, a
/// storage failure or the store's refusal shows nothing and never touches the VPN.
extension _ReviewPrompt on VpnAppController {
  InAppReviewGateway? get _reviewGateway =>
      _tunnel is InAppReviewGateway ? _tunnel as InAppReviewGateway : null;

  /// A tunnel that comes up counts once; the recovery or the restore of a
  /// connection already counted does not count again.
  void _noteTunnelForReview(VpnRuntimeState previous, VpnRuntimeState state) {
    // An unproven attempt recovered by iOS has no start time until the
    // extension confirms it. A proven tunnel retains its time throughout.
    final firstProof =
        previous.isTunnelStatusUnknown &&
        previous.connectedAt == null &&
        state.connectedAt != null;
    if (state.phase != VpnRuntimePhase.connected ||
        previous.phase == VpnRuntimePhase.connected ||
        (previous.isReconnecting && !firstProof)) {
      return;
    }
    final restoring = isInitializing && previous.phase == VpnRuntimePhase.idle;
    _updateReviewPrompt((ReviewPromptState current) async {
      final next = current.withConnection(
        connectedAt: state.connectedAt,
        restoring: restoring,
      );
      return identical(next, current) ? null : next;
    });
  }

  /// The user's own stop has left the tunnel stopped, without an error.
  void _afterUserStop() {
    if (_disposed ||
        tunnelState.phase != VpnRuntimePhase.idle ||
        tunnelState.messageCode != null) {
      return;
    }
    _updateReviewPrompt((ReviewPromptState current) async {
      final DateTime now = DateTime.now();
      final InAppReviewGateway? gateway = _reviewGateway;
      if (gateway == null ||
          _disposed ||
          _appInBackground ||
          !current.isDue(now)) {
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

  void _updateReviewPrompt(
    Future<ReviewPromptState?> Function(ReviewPromptState current) change,
  ) {
    final InAppReviewGateway? gateway = _reviewGateway;
    if (gateway == null) return;
    _reviewPromptWrites = _reviewPromptWrites.then((_) async {
      try {
        final ReviewPromptState current = ReviewPromptState.decode(
          await gateway.readReviewPromptState(),
        );
        final ReviewPromptState? next = await change(current);
        if (next != null) await gateway.writeReviewPromptState(next.encode());
      } catch (_) {
        // Optional: a storage or Play failure is never shown or retried.
      }
    });
  }
}
