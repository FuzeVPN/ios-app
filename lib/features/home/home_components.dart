part of 'home_shell.dart';

class _HomeDestination {
  const _HomeDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

class _PageBody extends StatelessWidget {
  const _PageBody({
    required this.children,
    this.onRefresh,
    this.feedback,
    this.controller,
    this.primary,
  });

  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final Widget? feedback;
  final ScrollController? controller;

  /// False: a tap on the iOS status bar does not scroll this page to its top.
  final bool? primary;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints constraints) {
      final double horizontal = constraints.maxWidth > 768
          ? (constraints.maxWidth - 720) / 2
          : constraints.maxWidth < 360
          ? 16
          : 24;
      final Widget list = ListView(
        controller: controller,
        primary: primary,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 32),
        children: children,
      );
      // These tabs have long, lazy lists. A failed action must be visible
      // even when its row (e.g. a removed favorite) has left the tree.
      // Keep the list and its scroll position as the last child.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (feedback != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
              child: SingleChildScrollView(
                primary: false,
                padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
                child: feedback,
              ),
            ),
          Expanded(
            child: onRefresh == null
                ? list
                : RefreshIndicator(onRefresh: onRefresh!, child: list),
          ),
        ],
      );
    },
  );
}

/// Scrolls the page just enough to show [child] when [value] becomes another
/// one: a message set after the control that caused it may be off screen.
/// Stays in place without a value, so that the first one also counts.
class _RevealOnChange extends StatefulWidget {
  const _RevealOnChange({required this.value, required this.child});

  final Object? value;
  final Widget child;

  @override
  State<_RevealOnChange> createState() => _RevealOnChangeState();
}

class _RevealOnChangeState extends State<_RevealOnChange> {
  @override
  void didUpdateWidget(_RevealOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != null && widget.value != oldWidget.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
  }

  void _reveal() {
    if (!mounted) return;
    final RenderObject target = context.findRenderObject()!;
    final RenderAbstractViewport? viewport = RenderAbstractViewport.maybeOf(
      target,
    );
    final ScrollPosition? position = Scrollable.maybeOf(context)?.position;
    if (viewport == null || position == null) return;
    // The offsets that put it at the top and at the bottom of the page: in
    // full between them, from its start when it is taller than the page.
    final double top = viewport.getOffsetToReveal(target, 0).offset;
    final double bottom = viewport.getOffsetToReveal(target, 1).offset;
    final double offset =
        (bottom > top ? top : position.pixels.clamp(bottom, top)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
    if (offset == position.pixels) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(offset);
      return;
    }
    unawaited(
      position.animateTo(
        offset,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _StatusPresentation {
  const _StatusPresentation({
    required this.label,
    required this.detail,
    required this.icon,
    this.protectionGuide = false,
  });

  final String label;
  final String detail;
  final IconData icon;

  /// Traffic may leave outside the VPN: the status links to Android's protection guide.
  final bool protectionGuide;
}

/// The label and detail keys of a connecting tunnel: waiting for a network,
/// reconnecting (with or without a retained interface), restoring (no
/// interface yet: the traffic is not protected unless Android blocks it), or
/// connecting for the first time. A restore waiting for a network says so, as
/// the notification and the tile do; unless Android blocks traffic, its
/// detail still says the traffic is not protected.
({String label, String detail}) _connectingStatusKeys(VpnRuntimeState state) =>
    state.isWaitingForNetwork
    ? (
        label: 'status.waitingNetwork',
        detail: state.isSystemRestore && state.systemProtection.lockdown != true
            ? 'status.unprotectedDetail'
            : 'status.waitingNetworkDetail',
      )
    : state.isReconnecting && state.messageCode == 'openvpn_reconnecting'
    ? (
        label: 'status.reconnecting',
        detail: switch (state.openVpnInterfaceHeld) {
          true => 'status.reconnectingDetail',
          false when state.systemProtection.lockdown != true =>
            'status.unprotectedDetail',
          _ => 'status.connectingDetail',
        },
      )
    : state.isSystemRestore
    ? (
        label: 'status.reconnecting',
        detail: state.systemProtection.lockdown == true
            ? 'status.connectingDetail'
            : 'status.unprotectedDetail',
      )
    : state.isWireGuardRecovery
    ? (label: 'status.reconnecting', detail: 'status.reconnectingDetail')
    : (label: 'status.connecting', detail: 'status.connectingDetail');

_StatusPresentation _statusPresentation(
  BuildContext context,
  VpnRuntimeState state, [
  VpnRuntimePhase? phase,
]) {
  return switch (phase ?? state.phase) {
    VpnRuntimePhase.authorizing => _StatusPresentation(
      label: context.copy('status.authorizing'),
      detail: context.copy('status.authorizingDetail'),
      icon: Icons.admin_panel_settings_outlined,
    ),
    VpnRuntimePhase.preparing => _StatusPresentation(
      label: context.copy('status.preparing'),
      detail: context.copy('status.preparingDetail'),
      icon: Icons.settings_suggest_outlined,
    ),
    VpnRuntimePhase.connecting when state.isTunnelStatusUnknown =>
      _StatusPresentation(
        label: context.copy('diagnostics.running'),
        detail: context.copy(
          'diagnostics.checkResult',
          arguments: const {'result': 'unknown'},
        ),
        icon: Icons.sync,
      ),
    VpnRuntimePhase.connecting => _StatusPresentation(
      label: context.copy(_connectingStatusKeys(state).label),
      detail: context.copy(_connectingStatusKeys(state).detail),
      icon: Icons.sync,
      protectionGuide:
          _connectingStatusKeys(state).detail == 'status.unprotectedDetail',
    ),
    VpnRuntimePhase.connected => _StatusPresentation(
      label: context.copy('status.connected'),
      detail: context.copy('status.connectedDetail'),
      icon: Icons.verified_user,
    ),
    VpnRuntimePhase.disconnecting => _StatusPresentation(
      label: context.copy('status.disconnecting'),
      detail: context.copy('status.disconnectingDetail'),
      icon: Icons.link_off,
    ),
    VpnRuntimePhase.error => _StatusPresentation(
      label: context.copy('status.error'),
      detail: context.copy(_errorDetailKey(state)),
      icon: Icons.error_outline,
      protectionGuide: _errorDetailKey(state) == 'status.unprotectedDetail',
    ),
    VpnRuntimePhase.idle => _StatusPresentation(
      label: context.copy('status.idle'),
      detail: context.copy('status.idleDetail'),
      icon: Icons.shield_outlined,
    ),
  };
}

/// Two stops whose cause Android gives: another VPN took the place (or the VPN
/// was stopped in Android's settings), and another app's VPN kept Android from
/// granting the permission. The general detail would hide them (20/11/2026).
/// Any other error says the traffic is not protected only when it is known to
/// have left no tunnel ([VpnRuntimeState.noTunnelLeft]) and Android does not
/// block traffic outside the VPN. An unconfirmed stop (native, or the app's
/// own), a refused stop, or a failure before the previous tunnel's stop may
/// leave it running: the general detail claims nothing.
String _errorDetailKey(VpnRuntimeState state) => switch (state.messageCode) {
  'tun_permission_revoked' => 'status.vpnRevokedDetail',
  'vpn_permission_other_vpn' => 'status.otherVpnDetail',
  'wireguard_stop_timeout' ||
  'openvpn_stop_timeout' ||
  'tunnel_stop_timeout' ||
  'tunnel_stop_failed' ||
  'flutter_disconnect_unexpected' => 'status.errorDetail',
  _ when !state.noTunnelLeft => 'status.errorDetail',
  _ when state.systemProtection.lockdown == true => 'status.errorDetail',
  _ => 'status.unprotectedDetail',
};

String _protocolLabel(VpnProtocol protocol) => switch (protocol) {
  VpnProtocol.wireGuard => 'WireGuard',
  VpnProtocol.openVpn => 'OpenVPN',
  VpnProtocol.amneziaWg => 'AmneziaWG',
};

/// The protocol in effect: the running tunnel's while one is active, the
/// selected one otherwise.
VpnProtocol _effectiveProtocol(VpnAppController controller) =>
    controller.isTunnelActive
    ? controller.tunnelState.protocol ?? controller.selectedProtocol
    : controller.selectedProtocol;

String _protocolPreferenceLabel(
  BuildContext context,
  ProtocolPreference preference,
) => switch (preference) {
  ProtocolPreference.automatic => context.copy('connection.protocolAutomatic'),
  ProtocolPreference.wireGuard => _protocolLabel(VpnProtocol.wireGuard),
  ProtocolPreference.openVpn => _protocolLabel(VpnProtocol.openVpn),
  ProtocolPreference.amneziaWg => _protocolLabel(VpnProtocol.amneziaWg),
  ProtocolPreference.stealth => context.copy('connection.protocolStealth'),
};

/// Keep an explicit choice visible when its capability disappears. The user
/// must be able to pick another option before starting a different protocol.
bool _manualSelectionUnavailable(VpnAppController controller) {
  if (controller.isTunnelActive) return false;
  final location = controller.selectedLocation;
  return switch (controller.protocolPreference) {
    // Without a location, only the catalogue is missing: a tap reads it.
    ProtocolPreference.amneziaWg =>
      location != null && !controller.amneziaProposable,
    ProtocolPreference.stealth =>
      location == null
          ? controller.stealthRefused
          : !controller.isStealthLocation(location),
    _ => false,
  };
}

/// The protocol shown in the banner and the subtitles: the running tunnel's
/// (Stealth when it goes through the Stealth envelope) while one is active,
/// the choice the next connection follows otherwise.
String _effectiveProtocolLabel(
  BuildContext context,
  VpnAppController controller,
) {
  if (!controller.isTunnelActive) {
    final label = _protocolPreferenceLabel(
      context,
      controller.effectiveProtocolPreference,
    );
    return _manualSelectionUnavailable(controller)
        ? context.copy('connection.unavailable', arguments: {'protocol': label})
        : label;
  }
  final VpnProtocol protocol = _effectiveProtocol(controller);
  return protocol == VpnProtocol.wireGuard &&
          controller.tunnelState.transport == VpnTransport.stealth
      ? _protocolPreferenceLabel(context, ProtocolPreference.stealth)
      : _protocolLabel(protocol);
}

/// Automatic remains selected across every fallback, while the banner names
/// the actual tunnel. A running OpenVPN tunnel is always a manual choice.
ProtocolPreference _displayedProtocolPreference(VpnAppController controller) {
  final ProtocolPreference preference = controller.effectiveProtocolPreference;
  final VpnProtocol protocol = _effectiveProtocol(controller);
  if (preference == ProtocolPreference.automatic &&
      protocol == VpnProtocol.amneziaWg) {
    return preference;
  }
  return protocol == preference.engine
      ? preference
      : ProtocolPreference.ofEngine(protocol);
}

/// [location] can serve [preference]: Automatic needs WireGuard, Stealth also
/// needs a location open to the device's Stealth entries (the entries request
/// decides in the end).
bool _locationServesPreference(
  VpnAppController controller,
  Location location,
  ProtocolPreference preference,
) => preference == ProtocolPreference.stealth
    ? controller.isStealthLocation(location)
    : location.supports(preference.engine);

String _themeLabel(BuildContext context, ThemeMode mode) => switch (mode) {
  ThemeMode.system => context.copy('theme.system'),
  ThemeMode.light => context.copy('theme.light'),
  ThemeMode.dark => context.copy('theme.dark'),
};

String _formatDate(BuildContext context, DateTime date) =>
    AppFormats.date(context, date);

/// The API may omit a device name; the fallback follows the interface language.
String _deviceName(BuildContext context, String? name) =>
    name == null || name.trim().isEmpty
    ? context.copy('devices.unnamed')
    : name;

/// Reads the device list again for the button above it. The notice of a
/// failure is at the top of the page, often off screen: it is also said here,
/// unless another page or tab was opened meanwhile.
Future<void> _refreshDeviceList(
  BuildContext context,
  VpnAppController controller,
) async {
  final NavigatorState navigator = Navigator.of(context, rootNavigator: true);
  final String? account = controller.profile?.userId;
  bool shown() =>
      context.mounted &&
      Visibility.of(context) &&
      (ModalRoute.isCurrentOf(context) ?? true);
  while (true) {
    final AppNotice? before = controller.deviceListFailure;
    await controller.refreshDevices();
    final AppNotice? failure = controller.deviceListFailure;
    // Read, or overtaken by another read or by the end of the session.
    if (failure == null ||
        identical(failure, before) ||
        !shown() ||
        !navigator.mounted ||
        controller.profile?.userId != account) {
      return;
    }
    final bool retry = await showFailureDialog(
      navigator.context,
      key: const ValueKey('refresh-devices-failure'),
      notice: failure,
    );
    if (!retry || controller.profile?.userId != account) return;
  }
}

/// Opens the creation of an account for this guest, which gets past what the
/// API refuses a guest's device.
Future<void> _openGuestClaim(
  NavigatorState navigator,
  VpnAppController controller,
) => navigator.push<void>(
  MaterialPageRoute<void>(
    builder: (_) => GuestClaimPage(controller: controller),
  ),
);

Future<void> _confirmRevocation(
  BuildContext context,
  VpnAppController controller,
  VpnDevice device,
) async {
  // The notice at the top of the page moves this row, which also leaves the
  // tree while the list is read again: the navigator stays.
  final NavigatorState navigator = Navigator.of(context, rootNavigator: true);
  final bool current = device.deviceId == controller.currentDeviceId;
  // Once its device is removed, the API registers no other for a guest.
  final bool guest = controller.profile?.isGuest == true;
  bool createAccount = false;
  final bool? confirm = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      scrollable: true,
      icon: Icon(
        Icons.devices_other,
        color: Theme.of(context).colorScheme.error,
      ),
      title: WholeWords(child: Text(context.copy('dialog.removeDevice'))),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          WholeWords(
            child: Text(
              current
                  ? context.copy('dialog.removeCurrent')
                  : context.copy(
                      'dialog.removeOther',
                      arguments: <String, Object?>{
                        'name': _deviceName(context, device.name),
                      },
                    ),
            ),
          ),
          if (!current) _DeviceDetails(device: device),
          if (guest) ...<Widget>[
            const SizedBox(height: 12),
            WholeWords(child: Text(context.copy('guest.removeDeviceWarning'))),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: WholeWords(child: Text(context.copy('action.cancel'))),
        ),
        if (guest && controller.canSubmitGuestClaim)
          TextButton(
            key: const ValueKey('remove-device-create-account'),
            onPressed: () {
              createAccount = true;
              Navigator.of(context).pop(false);
            },
            child: WholeWords(
              child: Text(context.copy('action.createMyAccount')),
            ),
          ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: WholeWords(child: Text(context.copy('action.remove'))),
        ),
      ],
    ),
  );
  if (createAccount) {
    if (navigator.mounted) await _openGuestClaim(navigator, controller);
    return;
  }
  if (confirm != true) return;
  final String? account = controller.profile?.userId;
  bool signedIn() =>
      controller.sessionIdentity != null &&
      controller.profile?.userId == account;
  while (true) {
    final AppNotice? before = controller.notice;
    if (await controller.revokeDevice(device)) return;
    if (!signedIn() || !navigator.mounted) return;
    AppNotice? failure = controller.notice;
    if (failure == null || identical(failure, before)) {
      // Refused without a word: nothing was sent while a connection or a
      // location change runs. Anything else ended this removal by itself.
      if (!controller.isConnecting && !controller.isChangingLocation) return;
      failure = const AppNotice(
        titleKey: 'status.connecting',
        messageKey: 'google.rateLimited',
      );
    }
    final bool retry = await showFailureDialog(
      navigator.context,
      key: const ValueKey('remove-device-failure'),
      notice: failure,
    );
    if (!retry || !signedIn()) return;
  }
}

Future<void> _confirmSignOut(
  BuildContext context,
  VpnAppController controller,
) async {
  final bool? confirm = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      scrollable: true,
      icon: Icon(Icons.logout, color: Theme.of(context).colorScheme.secondary),
      title: WholeWords(child: Text(context.copy('dialog.signOut'))),
      content: WholeWords(child: Text(context.copy('dialog.signOutMessage'))),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: WholeWords(child: Text(context.copy('action.cancel'))),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: WholeWords(child: Text(context.copy('action.signOut'))),
        ),
      ],
    ),
  );
  if (confirm == true) await controller.signOut();
}
