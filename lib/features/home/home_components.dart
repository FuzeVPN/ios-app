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

// A terminal error can take the place of a dismissed banner while the list
// is far below its first item. Keep the error visible on the active tab.
bool _hasTunnelFailure(VpnAppController controller) =>
    controller.tunnelState.phase == VpnRuntimePhase.error &&
    controller.notice?.titleKey == 'notice.native.title';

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
    VpnRuntimePhase.connecting
        when state.isTunnelStatusUnknown || state.isConnected =>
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
  // Without a location, a tap reads the missing catalogue.
  if (location == null) {
    return controller.protocolPreference == ProtocolPreference.stealth &&
        controller.stealthRefused;
  }
  return !controller.locationServesPreference(location);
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
  final protocol = controller.tunnelState.protocol;
  if (protocol == null) {
    return context.copy(
      'diagnostics.checkResult',
      arguments: const {'result': 'unknown'},
    );
  }
  return protocol == VpnProtocol.wireGuard &&
          controller.tunnelState.transport == VpnTransport.stealth
      ? _protocolPreferenceLabel(context, ProtocolPreference.stealth)
      : _protocolLabel(protocol);
}

/// Automatic remains selected across every fallback, while the banner names
/// the actual tunnel. A running OpenVPN tunnel is always a manual choice.
ProtocolPreference _displayedProtocolPreference(VpnAppController controller) {
  final ProtocolPreference preference = controller.effectiveProtocolPreference;
  final protocol = controller.isTunnelActive
      ? controller.tunnelState.protocol
      : controller.selectedProtocol;
  if (protocol == null ||
      (preference == ProtocolPreference.automatic &&
          protocol == VpnProtocol.amneziaWg)) {
    return preference;
  }
  return protocol == preference.engine
      ? preference
      : ProtocolPreference.ofEngine(protocol);
}

String _themeLabel(BuildContext context, ThemeMode mode) => switch (mode) {
  ThemeMode.system => context.copy('theme.system'),
  ThemeMode.light => context.copy('theme.light'),
  ThemeMode.dark => context.copy('theme.dark'),
};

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
  final session = controller.sessionIdentity;
  final stillVisiting = _captureHomeVisit(context);
  bool shown() =>
      stillVisiting() &&
      context.mounted &&
      Visibility.of(context) &&
      controller.profile?.userId == account &&
      identical(session, controller.sessionIdentity);
  while (true) {
    final AppNotice? before = controller.deviceListFailure;
    await controller.refreshDevices();
    final AppNotice? failure = controller.deviceListFailure;
    // Read, or overtaken by another read or by the end of the session.
    if (failure == null ||
        identical(failure, before) ||
        !navigator.mounted ||
        !shown()) {
      return;
    }
    final bool retry = await showFailureDialog(
      navigator.context,
      key: const ValueKey('refresh-devices-failure'),
      notice: failure,
    );
    if (!retry || !shown()) return;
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

/// Extra detail only where the normal row would be ambiguous. A short
/// reference keeps the two confirmations distinct even for equal timestamps.
String? _deviceReference(
  BuildContext context,
  VpnDevice device,
  List<VpnDevice> devices,
) {
  String? day(VpnDevice item) =>
      item.createdAt == null ? null : AppFormats.date(context, item.createdAt!);
  String label(VpnDevice item) => unicodeNfd(_deviceName(context, item.name));
  String city(VpnDevice item) => unicodeNfd(item.location?.city ?? '');
  final duplicate = devices.any(
    (other) =>
        other.deviceId != device.deviceId &&
        label(other) == label(device) &&
        city(other) == city(device) &&
        other.location?.countryCode == device.location?.countryCode &&
        day(other) == day(device),
  );
  if (!duplicate) return null;
  final hash = sha256.convert(utf8.encode(device.deviceId)).toString();
  final reference = '#${hash.substring(0, 8).toUpperCase()}';
  final created = device.createdAt;
  if (created == null) return reference;
  final time = TimeOfDay.fromDateTime(created.toLocal()).format(context);
  return '$time · $reference';
}

Future<void> _confirmRevocation(
  BuildContext context,
  VpnAppController controller,
  VpnDevice device,
  String? reference,
) async {
  // The notice at the top of the page moves this row, which also leaves the
  // tree while the list is read again: the navigator stays.
  final NavigatorState navigator = Navigator.of(context, rootNavigator: true);
  final bool current = device.deviceId == controller.currentDeviceId;
  // Once its device is removed, the API registers no other for a guest.
  final bool guest = controller.profile?.isGuest == true;
  final bool restricted = controller.deviceSignInRequired;
  final account = controller.profile?.userId;
  final session = account == null ? null : controller.sessionIdentity;
  final stillVisiting = _captureHomeVisit(context);
  Widget target(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      WholeWords(
        child: Text(
          current
              ? context.copy('dialog.removeCurrent')
              : context.copy(
                  'dialog.removeOther',
                  arguments: {'name': _deviceName(context, device.name)},
                ),
        ),
      ),
      if (!current || reference != null)
        _DeviceDetails(device: device, reference: reference),
    ],
  );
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
          target(context),
          if (restricted) ...<Widget>[
            const SizedBox(height: 12),
            WholeWords(child: Text(context.copy('guest.profileUnavailable'))),
          ],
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
  if (!stillVisiting() ||
      controller.profile?.userId != account ||
      (account != null && !identical(session, controller.sessionIdentity)) ||
      restricted != controller.deviceSignInRequired ||
      guest != (controller.profile?.isGuest == true) ||
      current != (device.deviceId == controller.currentDeviceId)) {
    return;
  }
  if (createAccount) {
    if (navigator.mounted) await _openGuestClaim(navigator, controller);
    return;
  }
  if (confirm != true) return;
  bool canRetry() =>
      stillVisiting() &&
      controller.sessionIdentity != null &&
      identical(session, controller.sessionIdentity) &&
      controller.profile?.userId == account &&
      current == (device.deviceId == controller.currentDeviceId);
  while (true) {
    final AppNotice? before = controller.notice;
    if (await controller.revokeDevice(device)) return;
    if (!navigator.mounted || !canRetry()) return;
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
      retryDetails: Builder(builder: target),
    );
    if (!retry || !canRetry()) return;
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
