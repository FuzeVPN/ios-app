part of 'app_controller.dart';

/// Split tunneling: the apps kept out of the VPN. A change is saved at once;
/// native code applies the saved list to each new tunnel, whoever starts it.
/// A tunnel already up keeps the list it started with until it reconnects,
/// which [reconnectToApplyExcludedApps] offers.
extension VpnSplitTunnel on VpnAppController {
  SplitTunnelGateway? get _splitTunnelGateway =>
      PlatformFeatures.supportsSplitTunnel
      ? _capability<SplitTunnelGateway>(_tunnel)
      : null;

  bool get supportsSplitTunneling => _splitTunnelGateway != null;

  /// The apps saved as excluded; empty until read.
  Set<String> get excludedApps => _exclusions.value;
  bool get excludedAppsLoaded => _exclusions.loaded;
  bool get excludedAppsSaving => _exclusions.saving;

  /// Only a connected tunnel with a native snapshot can say which apps it
  /// excludes. Losing a launcher icon does not change an existing interface.
  List<String>? get appliedExcludedApps =>
      tunnelState.isConnected ? tunnelState.excludedApps : null;

  bool get noTunnelForExclusions =>
      tunnelState.phase == VpnRuntimePhase.idle ||
      (tunnelState.phase == VpnRuntimePhase.error && tunnelState.noTunnelLeft);

  /// Recoveries may hold a TUN with its original exclusions. Until native
  /// code reports the list again, the saved preferences say nothing about it.
  bool get excludedAppsUnknown =>
      !noTunnelForExclusions && appliedExcludedApps == null;

  /// True only when the checkboxes describe the current tunnel exactly.
  bool get excludedAppsMatchTunnel {
    final applied = appliedExcludedApps;
    return applied != null &&
        excludedAppsLoaded &&
        applied.length == excludedApps.length &&
        excludedApps.containsAll(applied);
  }

  /// Ignore a saved package skipped at startup until the launcher offers it
  /// again. Never filter the applied list through the current launcher.
  bool get excludedAppsAwaitReconnect {
    final List<String>? applied = appliedExcludedApps;
    if (!excludedAppsLoaded || applied == null) return false;
    final Set<String> skipped = tunnelState.skippedExclusions.toSet();
    final requested = excludedApps.where(
      (app) => !skipped.contains(app) || _launcherApps?.contains(app) == true,
    );
    return !setEquals(applied.toSet(), requested.toSet());
  }

  /// Android's « Block connections without VPN » is on: Android then cuts the
  /// network of every excluded app. Known only while this app's VPN is up:
  /// without it, Android 12+ tell a lockdown whichever app the permanent VPN
  /// is, and another app's never applies this list (its apps keep its VPN).
  bool get excludedAppsBlockedByLockdown =>
      appliedExcludedApps?.isNotEmpty == true &&
      systemProtection.lockdown == true;

  Future<void> loadExcludedApps() async {
    final gateway = _splitTunnelGateway;
    if (gateway != null) await _exclusions.load(gateway.readExcludedApps);
  }

  Future<void> setAppExcluded(String packageName, bool excluded) async {
    final gateway = _splitTunnelGateway;
    if (gateway == null || !_exclusions.canEdit) return;
    final next = Set.of(excludedApps);
    if (excluded) {
      next.add(packageName);
    } else {
      next.remove(packageName);
    }
    await _exclusions.update(next, gateway.writeExcludedApps);
  }

  /// The apps the screen offers: those with an icon in the launcher. The
  /// saved list then forgets the apps no longer among them.
  Future<List<InstalledApp>> launchableApps() async {
    final SplitTunnelGateway? gateway = _splitTunnelGateway;
    if (gateway == null) return const <InstalledApp>[];
    final List<InstalledApp> apps = await gateway.launchableApps();
    unawaited(_forgetUninstalledExcludedApps(gateway, apps));
    return apps;
  }

  /// Removes from the saved list the apps that [offered] no longer contains
  /// (uninstalled, disabled or without a launcher icon): the screen has no
  /// row for them, Android refuses to exclude an unknown package, and an app
  /// installed later under the same name must not inherit the choice. An
  /// empty answer proves nothing.
  Future<void> _forgetUninstalledExcludedApps(
    SplitTunnelGateway gateway,
    List<InstalledApp> offered,
  ) async {
    if (offered.isEmpty) return;
    final Set<String> installed = <String>{
      for (final InstalledApp app in offered) app.packageName,
    };
    if (!setEquals(installed, _launcherApps)) {
      _launcherApps = installed;
      if (!_disposed) notifyListeners();
    }
    await loadExcludedApps();
    await _exclusions.update(
      excludedApps.intersection(installed),
      gateway.writeExcludedApps,
    );
  }

  Future<Uint8List?> appIcon(String packageName, int sizePx) async {
    try {
      return await _splitTunnelGateway?.appIcon(packageName, sizePx);
    } catch (_) {
      return null;
    }
  }

  /// Reconnecting must never switch to a different, merely selected server.
  Location? get _excludedAppsTarget {
    final id = tunnelState.locationId;
    final protocol = tunnelState.protocol;
    if (id == null || protocol == null) return null;
    return locations
        .where((location) => location.id == id && location.supports(protocol))
        .firstOrNull;
  }

  bool get excludedAppsTargetUnavailable =>
      excludedAppsAwaitReconnect && _excludedAppsTarget == null;

  bool get canReconnectToApplyExcludedApps =>
      excludedAppsAwaitReconnect &&
      !excludedAppsSaving &&
      _canConnectAtLocation &&
      !amneziaRenewalRequired &&
      _excludedAppsTarget != null;

  /// Reconnects the current tunnel at its location, with its protocol, so
  /// that the saved list applies now. Android only applies a list when it
  /// establishes a VPN interface: the traffic stops for a moment.
  Future<void> reconnectToApplyExcludedApps() async {
    if (!canReconnectToApplyExcludedApps) return;
    await changeLocationAndConnect(_excludedAppsTarget!, reconnect: true);
  }
}
