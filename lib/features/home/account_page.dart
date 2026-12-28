part of 'home_shell.dart';

class AccountPage extends StatelessWidget {
  const AccountPage({super.key, required this.controller});

  final VpnAppController controller;

  bool get _pinNotice =>
      _hasTunnelFailure(controller) ||
      controller.notice?.messageKey == 'notice.preferenceSave.message' &&
          const {
            'theme',
            'locale',
          }.contains(controller.notice?.arguments['preference']);

  @override
  Widget build(BuildContext context) => PageBody(
    // iOS may also take a touch on the Back button of a page above this one
    // for a tap on the status bar, which would scroll this list to its top.
    primary: false,
    onRefresh: controller.refreshDevices,
    pinnedNotice: _pinNotice ? NoticeCard.fromController(controller) : null,
    children: <Widget>[
      FuzePageHeader(
        title: context.copy('settings.title'),
        description: context.copy('settings.subtitle'),
      ),
      if (!_pinNotice && controller.notice != null) ...<Widget>[
        NoticeCard.fromController(controller),
        const SizedBox(height: 12),
      ],
      _AccountProfileCard(controller: controller),
      const SizedBox(height: 20),
      SubscriptionCard(
        appController: controller,
        onUseVpn: context
            .findAncestorStateOfType<_HomeShellState>()
            ?._showConnectionProgress,
      ),
      const SizedBox(height: 28),
      _AccountSectionLabel(
        label: context.copy('devices.title'),
        icon: Icons.devices_outlined,
      ),
      Card(
        key: const ValueKey('account-devices'),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          key: const PageStorageKey('account-devices-expansion'),
          internalAddSemanticForOnTap: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: MediaQuery.textScalerOf(context).scale(16) > 24
              ? null
              : const AccountIcon(icon: Icons.devices_outlined),
          title: Text(context.copy('devices.manage')),
          subtitle: controller.knownDeviceLimit == null
              ? null
              : Text(
                  context.copy(
                    'devices.used',
                    arguments: <String, Object?>{
                      'count': controller.knownDeviceUsage ?? '—',
                      'limit': controller.knownDeviceLimit,
                    },
                  ),
                ),
          childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          children: <Widget>[
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                ),
                key: const ValueKey('refresh-devices'),
                onPressed: controller.isLoadingDevices
                    ? null
                    : () => _refreshDeviceList(context, controller),
                icon: MediaQuery.textScalerOf(context).scale(16) > 24
                    ? null
                    : const Icon(Icons.refresh),
                label: Text(
                  context.copy('devices.refresh'),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            if (controller.deviceListMayBeOutdated)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                child: Text(
                  context.copy('devices.outdated'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (controller.deviceCleanupPending)
              TextButton(
                key: const ValueKey('retry-device-cleanup'),
                onPressed: controller.isIdentityBusy
                    ? null
                    : controller.retryDeviceCleanup,
                child: Text(context.copy('session.retryCleanup')),
              ),
            if (controller.isLoadingDevices)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (controller.deviceList.devices.isEmpty &&
                controller.knownDeviceLimit != null &&
                !controller.deviceCleanupPending)
              EmptyDevicesCard(controller: controller)
            else
              ...controller.deviceList.devices.map(
                (VpnDevice device) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: DeviceRow(
                    device: device,
                    controller: controller,
                    reference: _deviceReference(
                      context,
                      device,
                      controller.deviceList.devices,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 28),
      _AccountSectionLabel(
        label: context.copy('settings.personalization'),
        icon: Icons.tune,
      ),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: <Widget>[
            _AppearanceCard(controller: controller),
            Divider(
              height: 1,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            LanguageSettings(
              key: const ValueKey('language-settings'),
              locale: controller.locale,
              onChanged: controller.setLocale,
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      if (DeviceProfile.of(context).showSystemProtection ||
          controller.supportsAdBlocker ||
          controller.supportsSmartDns)
        _AccountSectionLabel(
          label: context.copy('settings.safety'),
          icon: Icons.shield_outlined,
        ),
      // A TV has no VPN settings to open: its permanent VPN is not the user's.
      if (DeviceProfile.of(context).showSystemProtection)
        _NetworkProtectionCard(controller: controller),
      if (controller.supportsAdBlocker) ...<Widget>[
        if (DeviceProfile.of(context).showSystemProtection)
          const SizedBox(height: 12),
        _AdBlockerCard(controller: controller),
      ],
      if (controller.supportsSmartDns) ...<Widget>[
        if (DeviceProfile.of(context).showSystemProtection ||
            controller.supportsAdBlocker)
          const SizedBox(height: 12),
        _SmartDnsCard(controller: controller),
      ],
      const SizedBox(height: 24),
      _AccountSectionLabel(
        label: context.copy('settings.help'),
        icon: Icons.support_agent,
      ),
      DiagnosticsSettingsCard(controller: controller),
      const SizedBox(height: 12),
      const _SupportCard(),
      const SizedBox(height: 24),
      _AccountSectionLabel(
        label: context.copy('settings.about'),
        icon: Icons.info_outline,
      ),
      _LegalCard(key: const ValueKey('account-legal'), controller: controller),
      const SizedBox(height: 16),
      const _BackgroundNote(),
    ],
  );
}

class _AccountProfileCard extends StatelessWidget {
  const _AccountProfileCard({required this.controller});
  final VpnAppController controller;

  @override
  Widget build(BuildContext context) {
    final foreground = FuzeVpnTheme.paper;
    final profile = controller.profile;
    final awaitingProfile =
        profile?.isGuest == true && controller.awaitingClaimedProfile;
    final hiddenIdentity =
        profile?.isGuest == true || profile?.profileRedacted == true;
    final nameParts = [
      hiddenIdentity ? '' : profile?.firstName.trim() ?? '',
      hiddenIdentity ? '' : profile?.lastName.trim() ?? '',
    ].where((part) => part.isNotEmpty).toList(growable: false);
    final name = nameParts.join(' ');
    final email = hiddenIdentity ? '' : profile?.email ?? '';
    final initial = nameParts.isNotEmpty
        ? nameParts.map((part) => part.characters.first.toUpperCase()).join()
        : email.isNotEmpty
        ? email.characters.first.toUpperCase()
        : null;
    return Card(
      key: const ValueKey('account-profile'),
      color: FuzeVpnTheme.ink,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Container(
                    width: 56,
                    height: 56,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: FuzeVpnTheme.signal,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: initial == null
                        ? Icon(
                            Icons.person_outline,
                            color: FuzeVpnTheme.ink,
                            size: 26,
                          )
                        : Text(
                            initial,
                            textScaler: TextScaler.noScaling,
                            style: FuzeVpnTheme.mono(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: FuzeVpnTheme.ink,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!awaitingProfile) ...[
                        FuzeEyebrow(
                          context.copy('settings.account'),
                          color: foreground.withValues(alpha: .75),
                        ),
                        const SizedBox(height: 6),
                      ],
                      Text(
                        hiddenIdentity
                            ? context.copy(
                                profile?.isGuest == true && !awaitingProfile
                                    ? 'guest.accountTitle'
                                    : 'settings.account',
                              )
                            : name.isEmpty
                            ? email
                            : name,
                        textDirection: !hiddenIdentity && name.isEmpty
                            ? TextDirection.ltr
                            : null,
                        style: Theme.of(
                          context,
                        ).textTheme.titleLarge?.copyWith(color: foreground),
                      ),
                      if (name.isNotEmpty && email.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          email,
                          textDirection: TextDirection.ltr,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: foreground.withValues(alpha: .8),
                              ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (hiddenIdentity) ...[
              if (!awaitingProfile ||
                  controller.notice?.messageKey != 'guest.claimSuccess') ...[
                const SizedBox(height: 16),
                Text(
                  context.copy(
                    awaitingProfile
                        ? 'guest.claimSuccess'
                        : profile?.isGuest == true
                        ? 'guest.accountDescription'
                        : 'guest.profileUnavailable',
                  ),
                  key: const ValueKey('guest-profile-description'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: foreground.withValues(alpha: .85),
                  ),
                ),
              ],
              if (awaitingProfile) ...[
                const SizedBox(height: 20),
                _RefreshClaimedProfile(controller: controller),
              ] else if (profile?.isGuest == true) ...[
                if (controller.canSubmitGuestClaim) ...[
                  const SizedBox(height: 20),
                  FilledButton(
                    key: const ValueKey('guest-create-account'),
                    onPressed: controller.isGuestActionBusy
                        ? null
                        : () => Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  GuestClaimPage(controller: controller),
                            ),
                          ),
                    child: Text(
                      context.copy('action.createMyAccount'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
                SizedBox(height: controller.canSubmitGuestClaim ? 8 : 20),
                TextButton(
                  key: const ValueKey('guest-existing-subscriber-sign-in'),
                  style: TextButton.styleFrom(foregroundColor: foreground),
                  onPressed:
                      controller.isGuestActionBusy ||
                          controller.isAuthenticating ||
                          controller.isIdentityBusy ||
                          controller.isConnecting
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          barrierDismissible: false,
                          builder: (_) =>
                              AuthenticationDialog(controller: controller),
                        ),
                  child: Text(
                    context.copy('guest.existingSubscriberSignIn'),
                    textAlign: TextAlign.center,
                  ),
                ),
              ] else if (controller.deviceSignInRequired) ...[
                const SizedBox(height: 20),
                FilledButton(
                  key: const ValueKey('redacted-sign-in'),
                  onPressed: () => openFuzeSignIn(context, controller),
                  child: Text(
                    context.copy('action.login'),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ],
            if (profile?.isGuest != true) ...[
              const SizedBox(height: 18),
              Divider(height: 1, color: foreground.withValues(alpha: .16)),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  key: const ValueKey('account-sign-out'),
                  style: TextButton.styleFrom(
                    foregroundColor: foreground,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                  onPressed: controller.isGuestActionBusy
                      ? null
                      : () => _confirmSignOut(context, controller),
                  icon: const Icon(Icons.logout, size: 18),
                  label: Text(context.copy('settings.signOut')),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The account exists. Only its profile can be requested again.
class _RefreshClaimedProfile extends StatefulWidget {
  const _RefreshClaimedProfile({required this.controller});
  final VpnAppController controller;

  @override
  State<_RefreshClaimedProfile> createState() => _RefreshClaimedProfileState();
}

class _RefreshClaimedProfileState extends State<_RefreshClaimedProfile> {
  bool _refreshing = false;
  bool _failed = false;

  Future<void> _refresh() async {
    if (_refreshing || !widget.controller.awaitingClaimedProfile) return;
    setState(() {
      _refreshing = true;
      _failed = false;
    });
    await widget.controller.refreshGuestAccount();
    if (!mounted) return;
    setState(() {
      _refreshing = false;
      _failed = widget.controller.awaitingClaimedProfile;
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FilledButton(
        key: const ValueKey('guest-claim-refresh-profile'),
        onPressed: _refreshing || widget.controller.isGuestActionBusy
            ? null
            : _refresh,
        child: _refreshing
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(context.copy('action.refresh'), textAlign: TextAlign.center),
      ),
      if (_failed) ...[
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          child: Text(
            context.copy('guest.serviceUnavailable'),
            style: const TextStyle(color: FuzeVpnTheme.paper),
          ),
        ),
      ],
    ],
  );
}

class EmptyDevicesCard extends StatelessWidget {
  const EmptyDevicesCard({super.key, required this.controller});
  final VpnAppController controller;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        children: <Widget>[
          const AccountIcon(icon: Icons.devices_other_outlined, size: 48),
          const SizedBox(height: 14),
          Text(
            context.copy(
              controller.knownDeviceUsage == 0
                  ? 'devices.empty'
                  : 'devices.thisDevice',
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Text(
            // The next connection adds this device, unless the API said no.
            context.copy(
              controller.deviceSignInRequired
                  ? 'guest.profileUnavailable'
                  : controller.guestDeviceRefusal ?? 'devices.firstConnection',
              arguments: <String, Object?>{
                'limit': controller.deviceList.limit,
              },
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}

class DeviceRow extends StatelessWidget {
  const DeviceRow({
    super.key,
    required this.device,
    required this.controller,
    this.reference,
  });

  final String? reference;
  final VpnDevice device;
  final VpnAppController controller;

  @override
  Widget build(BuildContext context) {
    final bool current = controller.currentDeviceId == device.deviceId;
    final bool largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
    final ThemeData theme = Theme.of(context);
    final Widget icon = AccountIcon(
      icon: !current
          ? Icons.devices_other
          : PlatformFeatures.isIos
          ? Icons.phone_iphone
          : Icons.phone_android,
      size: 36,
    );
    final deviceName = _deviceName(context, device.name);
    final Widget name = Text(deviceName, style: theme.textTheme.titleMedium);
    final remove = context.copy('action.remove');
    final Widget? currentLabel = current
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              context.copy('devices.thisDevice'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSecondaryContainer,
              ),
            ),
          )
        : null;
    return Card(
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (largeText) ...<Widget>[
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  icon,
                  if (currentLabel != null) currentLabel,
                ],
              ),
              const SizedBox(height: 12),
              name,
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  icon,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        name,
                        if (currentLabel != null) ...<Widget>[
                          const SizedBox(height: 8),
                          currentLabel,
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            _DeviceDetails(device: device, reference: reference),
            Divider(height: 24, color: theme.colorScheme.outlineVariant),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: SizedBox(
                width: largeText ? double.infinity : null,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                  ),
                  onPressed: controller.isRevoking
                      ? null
                      : () => _confirmRevocation(
                          context,
                          controller,
                          device,
                          reference,
                        ),
                  icon: largeText ? null : const Icon(Icons.delete_outline),
                  label: Text(
                    remove,
                    // Button-only navigation skips the rest of the row.
                    semanticsLabel: [
                      remove,
                      deviceName,
                      if (current) context.copy('devices.thisDevice'),
                      if (reference != null)
                        reference!
                      else ...[
                        if (device.location case final location?)
                          _deviceLocationLabel(context, location),
                        if (device.createdAt case final created?)
                          AppFormats.date(context, created),
                      ],
                    ].join(', '),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _deviceLocationLabel(BuildContext context, Location location) {
  final country = locationCountryName(
    location,
    Localizations.localeOf(context).toLanguageTag(),
  );
  return '${location.city}, $country';
}

/// Where a device is and since when it is listed: several may share a name.
class _DeviceDetails extends StatelessWidget {
  const _DeviceDetails({required this.device, this.reference});
  final VpnDevice device;
  final String? reference;

  @override
  Widget build(BuildContext context) {
    final Location? location = device.location;
    final TextStyle? style = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (location != null) ...<Widget>[
          const SizedBox(height: 10),
          Text(_deviceLocationLabel(context, location), style: style),
        ],
        if (reference != null) ...<Widget>[
          const SizedBox(height: 2),
          Text(reference!, style: style),
        ],
        if (device.createdAt != null) ...<Widget>[
          SizedBox(height: location == null ? 10 : 2),
          Text(
            context.copy(
              'devices.added',
              arguments: <String, Object?>{
                'date': AppFormats.date(context, device.createdAt!),
              },
            ),
            style: style,
          ),
        ],
      ],
    );
  }
}

class _AccountSectionLabel extends StatelessWidget {
  const _AccountSectionLabel({required this.label, required this.icon});
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 4, bottom: 12),
    child: Row(
      children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.secondary),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(label, style: Theme.of(context).textTheme.titleSmall),
          ),
        ),
      ],
    ),
  );
}

class _AppearanceCard extends StatelessWidget {
  const _AppearanceCard({required this.controller});
  final VpnAppController controller;

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('appearance-settings'),
    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
    minVerticalPadding: 16,
    leading: const AccountIcon(icon: Icons.palette_outlined),
    title: Text(context.copy('settings.appearance')),
    subtitle: Text(_themeLabel(context, controller.themeMode)),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => showPreferenceSheet<ThemeMode>(
      context,
      onChanged: controller.setThemeMode,
      children: (sheet, choose) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(
            sheet.copy('settings.appearance'),
            style: Theme.of(sheet).textTheme.headlineSmall,
          ),
        ),
        for (final mode in ThemeMode.values)
          ListTile(
            key: ValueKey('theme-${mode.name}'),
            minVerticalPadding: 14,
            leading: Icon(switch (mode) {
              ThemeMode.light => Icons.light_mode_outlined,
              ThemeMode.dark => Icons.dark_mode_outlined,
              ThemeMode.system => Icons.brightness_auto_outlined,
            }),
            title: Text(_themeLabel(sheet, mode)),
            trailing: controller.themeMode == mode
                ? const Icon(Icons.check_circle)
                : null,
            selected: controller.themeMode == mode,
            onTap: () => choose(mode),
          ),
      ],
    ),
  );
}

/// The account's ad blocker: one switch, read when it first shows in a
/// session, then again at each return to this screen (HomeShell).
class _AdBlockerCard extends StatelessWidget {
  const _AdBlockerCard({required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) {
    if (controller.adBlockerNeedsLoad) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => controller.loadAdBlocker(),
      );
    }
    final ThemeData theme = Theme.of(context);
    final bool? enabled = controller.adBlocking;
    final saveFailure = controller.adBlockerSaveFailureId;
    final loadFailure = controller.adBlockerLoadFailureId;

    // SwitchListTile merges its descendants into the switch label.
    // Give each failure its own node, even on an immediate retry.
    Widget failure(Object? id, String messageKey, String textKey) =>
        RevealOnChange(
          value: id,
          child: id == null
              ? const SizedBox.shrink()
              : Semantics(
                  key: ObjectKey(id),
                  container: true,
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: Text(
                      context.copy(messageKey),
                      key: ValueKey(textKey),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
        );

    return Card(
      key: const ValueKey('ad-blocker'),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SwitchListTile(
            key: const ValueKey('ad-blocker-switch'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 6,
            ),
            secondary: MediaQuery.textScalerOf(context).scale(16) > 24
                ? null
                : const AccountIcon(icon: Icons.block),
            title: Text(context.copy('adBlocker.title')),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(context.copy('adBlocker.description')),
                if (!controller.adBlockerAvailable)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      context.copy('adBlocker.unavailable'),
                      key: const ValueKey('ad-blocker-availability'),
                    ),
                  ),
              ],
            ),
            value: enabled ?? false,
            onChanged: enabled == null || controller.adBlockerBusy
                ? null
                : controller.setAdBlocking,
          ),
          failure(saveFailure, 'adBlocker.saveFailed', 'ad-blocker-status'),
          failure(
            loadFailure,
            'adBlocker.loadFailed',
            saveFailure == null
                ? 'ad-blocker-status'
                : 'ad-blocker-load-status',
          ),
          if (loadFailure != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12, bottom: 8),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const ValueKey('ad-blocker-retry'),
                  onPressed: controller.loadAdBlocker,
                  child: Text(context.copy('action.retry')),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NetworkProtectionCard extends StatelessWidget {
  const _NetworkProtectionCard({required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) {
    final SystemVpnProtection protection = controller.systemProtection;
    final String statusKey = protection.isActive
        ? 'protection.active'
        : protection.alwaysOn == true && protection.lockdown == false
        ? 'protection.alwaysOnOnly'
        : protection.alwaysOn == false || protection.lockdown == false
        ? 'protection.inactive'
        : 'protection.unknown';
    final IconData icon = protection.isActive
        ? Icons.verified_user_outlined
        : Icons.shield_outlined;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const AccountIcon(icon: Icons.shield_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    context.copy('protection.title'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  key: const ValueKey('protection-guide-info'),
                  tooltip: context.copy('protection.learnMore'),
                  onPressed: () =>
                      _showSystemProtectionHelp(context, controller),
                  icon: const Icon(Icons.info_outline),
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(context.copy('protection.subtitle')),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(icon, size: 20),
                  const SizedBox(width: 10),
                  Expanded(child: Text(context.copy(statusKey))),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: const ValueKey('protection-open-settings'),
                onPressed: controller.openSystemVpnSettings,
                icon: const Icon(Icons.open_in_new),
                label: Text(context.copy('protection.openSettings')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Also opened from the connection status when traffic may leave outside the VPN.
  static Future<void> _showSystemProtectionHelp(
    BuildContext context,
    VpnAppController controller,
  ) async {
    final bool? open = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .85,
          ),
          child: SingleChildScrollView(
            key: const ValueKey('protection-guide-scroll'),
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          sheetContext.copy('protection.dialogTitle'),
                          style: Theme.of(sheetContext).textTheme.headlineSmall,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('protection-guide-close'),
                      tooltip: sheetContext.copy('action.close'),
                      onPressed: () => Navigator.of(sheetContext).pop(false),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(sheetContext.copy('protection.guideWhy')),
                const SizedBox(height: 24),
                _ProtectionGuideSection(
                  title: sheetContext.copy('protection.guideAlwaysOnTitle'),
                  body: sheetContext.copy('protection.guideAlwaysOn'),
                ),
                _ProtectionGuideSection(
                  title: sheetContext.copy('protection.guideBlockTitle'),
                  body: sheetContext.copy('protection.guideBlock'),
                ),
                Container(
                  key: const ValueKey('protection-guide-warning'),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      sheetContext,
                    ).colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    sheetContext.copy('protection.guideWarning'),
                    style: TextStyle(
                      color: Theme.of(
                        sheetContext,
                      ).colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  sheetContext.copy('protection.guideStepsTitle'),
                  style: Theme.of(sheetContext).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                for (var step = 1; step <= 3; step++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '$step.',
                          style: Theme.of(sheetContext).textTheme.titleSmall,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            sheetContext.copy('protection.guideStep$step'),
                          ),
                        ),
                      ],
                    ),
                  ),
                Text(
                  sheetContext.copy('protection.guideManufacturers'),
                  style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
                    color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                _ProtectionGuideSection(
                  title: sheetContext.copy('protection.guideDisableTitle'),
                  body: sheetContext.copy('protection.guideDisable'),
                ),
                Text(
                  sheetContext.copy('protection.guideManual'),
                  style: Theme.of(sheetContext).textTheme.bodySmall,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  key: const ValueKey('protection-guide-open-settings'),
                  onPressed: () => Navigator.of(sheetContext).pop(true),
                  icon: const Icon(Icons.open_in_new),
                  label: Text(
                    sheetContext.copy('protection.dialogOpen'),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (open == true) await controller.openSystemVpnSettings();
  }
}

class _ProtectionGuideSection extends StatelessWidget {
  const _ProtectionGuideSection({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(body),
      ],
    ),
  );
}

class _SupportCard extends StatelessWidget {
  const _SupportCard();

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      key: const ValueKey('contact-support'),
      leading: const AccountIcon(icon: Icons.mail_outline, size: 36),
      title: Text(context.copy('settings.contactSupport')),
      trailing: const Icon(Icons.open_in_new),
      onTap: () => _openHomeLink(context, PublicLinks.support),
    ),
  );
}

class _LegalCard extends StatefulWidget {
  const _LegalCard({super.key, required this.controller});
  final VpnAppController controller;

  @override
  State<_LegalCard> createState() => _LegalCardState();
}

class _LegalCardState extends State<_LegalCard> {
  VpnAppController get controller => widget.controller;
  bool _openingLicenses = false;

  Future<void> _openLicenses() async {
    if (_openingLicenses) return;
    final owner = controller;
    final sameOwner = owner.captureDiagnosticOwner();
    final stillVisiting = _captureHomeVisit(context);
    setState(() => _openingLicenses = true);
    try {
      final version = await owner.installedVersionLabel();
      if (!mounted ||
          !identical(owner, controller) ||
          !sameOwner() ||
          !stillVisiting()) {
        return;
      }
      await Navigator.of(context).push<void>(_licensesRoute(version));
    } finally {
      if (mounted) setState(() => _openingLicenses = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: <Widget>[
        ListTile(
          leading: const AccountIcon(
            icon: Icons.privacy_tip_outlined,
            size: 36,
          ),
          title: Text(context.copy('settings.privacy')),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => _openHomeLink(
            context,
            PublicLinks.privacy(Localizations.localeOf(context)),
          ),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const AccountIcon(icon: Icons.article_outlined, size: 36),
          title: Text(context.copy('settings.terms')),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => _openHomeLink(
            context,
            PublicLinks.terms(Localizations.localeOf(context)),
          ),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const AccountIcon(icon: Icons.security_outlined, size: 36),
          title: Text(context.copy('settings.security')),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => _openHomeLink(
            context,
            PublicLinks.security(Localizations.localeOf(context)),
          ),
        ),
        const Divider(height: 1),
        if (PlatformFeatures.isIos
            ? controller.canRequestAccountDeletion
            : controller.profile?.canManageAccount == true &&
                  controller.profile?.isGuest != true &&
                  controller.profile?.profileRedacted != true) ...[
          ListTile(
            key: const ValueKey('delete-account'),
            leading: const AccountIcon(
              icon: Icons.person_remove_outlined,
              size: 36,
            ),
            title: Text(context.copy('settings.deleteAccount')),
            subtitle: PlatformFeatures.isIos
                ? null
                : Text(context.copy('settings.deleteAccountDetail')),
            trailing: Icon(
              PlatformFeatures.isIos ? Icons.chevron_right : Icons.open_in_new,
            ),
            onTap: controller.deletingAccount
                ? null
                : () => showAccountDeletionRequest(context, controller),
          ),
          const Divider(height: 1),
        ],
        ListTile(
          key: const ValueKey('account-licenses'),
          leading: const AccountIcon(icon: Icons.info_outline, size: 36),
          title: Text(context.copy('settings.licenses')),
          subtitle: Text(context.copy('settings.licensesDetail')),
          trailing: const Icon(Icons.chevron_right),
          enabled: !_openingLicenses,
          onTap: _openingLicenses ? null : _openLicenses,
        ),
      ],
    ),
  );
}

/// MPL-2.0 components require telling recipients where the corresponding
/// source is available: the `ios-v<version>-<build>` tag of the installed
/// build when both are known, otherwise the repository itself.
MaterialPageRoute<void> _licensesRoute(String? version) {
  // LicensePage moves its header from a column to the first list item.
  // Keep the source actions and their pending results for this route.
  final source = installedSourceCodeUrl(version);
  final sourceKey = GlobalKey();
  return MaterialPageRoute<void>(
    // Read in the page's own context: a language change while it is open
    // updates the title and the legalese with the rest of the page.
    builder: (pageContext) => LicensesTitle(
      title: pageContext.copy('settings.licenses'),
      child: LicensePage(
        applicationName: 'FuzeVPN',
        applicationVersion: version,
        applicationIcon: PlatformFeatures.isIos
            ? _LicenseSource(
                key: sourceKey,
                source: source,
                route: ModalRoute.of(pageContext)!,
              )
            : null,
        applicationLegalese: PlatformFeatures.isIos
            ? null
            : pageContext.copy(
                'settings.licensesLegalese',
                arguments: <String, Object?>{'url': source},
              ),
      ),
    ),
  );
}

class _LicenseSource extends StatefulWidget {
  const _LicenseSource({super.key, required this.source, required this.route});

  final String source;
  final ModalRoute<Object?> route;

  @override
  State<_LicenseSource> createState() => _LicenseSourceState();
}

class _LicenseSourceState extends State<_LicenseSource> {
  bool _copying = false;
  bool? _copied;
  int _copyCount = 0;

  Future<void> _open() => openExternalLink(
    context,
    Uri.parse(widget.source),
    stillVisiting: () => widget.route.isCurrent,
  );

  Future<void> _copy() async {
    if (_copying) return;
    setState(() => _copying = true);
    final success = await copyToClipboard(widget.source);
    if (!mounted || !widget.route.isActive) return;
    setState(() {
      _copying = false;
      _copied = success;
      _copyCount++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final actions = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton.icon(
          key: const ValueKey('open-license-source'),
          icon: const Icon(Icons.open_in_new),
          label: Text(
            context.copy(
              'settings.licensesLegalese',
              arguments: {'url': widget.source},
            ),
            textAlign: TextAlign.center,
          ),
          onPressed: _open,
        ),
        TextButton.icon(
          key: const ValueKey('copy-license-source'),
          onPressed: _copying ? null : _copy,
          icon: const Icon(Icons.copy_outlined),
          label: Text(context.copy('externalLink.copy')),
        ),
        RevealOnChange(
          value: _copyCount,
          child: CopyOutcome(
            key: ValueKey(_copyCount),
            copied: _copied,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ],
    );
    if (Scrollable.maybeOf(context) != null) return actions;
    // Before the list exists, leave room for the name, attribution and spinner.
    final media = MediaQuery.of(context);
    final toolbar =
        Theme.of(context).appBarTheme.toolbarHeight ?? kToolbarHeight;
    final available = media.size.height - media.viewPadding.vertical - toolbar;
    final reserved =
        120 + media.textScaler.scale(media.size.width < 600 ? 120 : 78);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: (available - reserved).clamp(0.0, media.size.height),
      ),
      child: SingleChildScrollView(primary: false, child: actions),
    );
  }
}

class _BackgroundNote extends StatelessWidget {
  const _BackgroundNote();

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              context.copy('settings.background'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
