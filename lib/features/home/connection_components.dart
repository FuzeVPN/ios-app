part of 'home_shell.dart';

class VerificationBanner extends StatelessWidget {
  const VerificationBanner({
    super.key,
    required this.controller,
    this.onResend,
  });

  final VpnAppController controller;

  /// For a page that shows itself what the resend answers.
  final VoidCallback? onResend;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    Icons.mark_email_unread_outlined,
                    color: scheme.onSecondaryContainer,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.copy('verification.title'),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              context.copy('verification.message'),
              style: TextStyle(color: scheme.onSecondaryContainer),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: controller.isResendingVerification
                  ? null
                  : onResend ?? controller.resendVerification,
              icon: const Icon(Icons.send_outlined),
              label: Text(context.copy('verification.resend')),
            ),
          ],
        ),
      ),
    );
  }
}

class TunnelHero extends StatelessWidget {
  const TunnelHero({
    super.key,
    required this.controller,
    this.onBrowseLocations,
  });

  final VpnAppController controller;
  final VoidCallback? onBrowseLocations;

  @override
  Widget build(BuildContext context) {
    final bool compact = _compactConnectionLayout(context);
    final VpnRuntimePhase phase = controller.presentedTunnelPhase;
    final _StatusPresentation presentation = _statusPresentation(
      context,
      controller.tunnelState,
      phase,
    );
    final Color statusColor = switch (phase) {
      VpnRuntimePhase.connected => FuzeVpnTheme.successDark,
      VpnRuntimePhase.error => FuzeVpnTheme.errorDark,
      VpnRuntimePhase.authorizing ||
      VpnRuntimePhase.preparing ||
      VpnRuntimePhase.connecting => FuzeVpnTheme.signal,
      VpnRuntimePhase.idle ||
      VpnRuntimePhase.disconnecting => const Color(0xFFC6BEB2),
    };
    return Card(
      color: const Color(0xFF17242C),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: FuzeVpnTheme.paper.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          CustomPaint(
            painter: const _ConnectionGridPainter(),
            child: Padding(
              padding: compact
                  ? const EdgeInsets.fromLTRB(16, 14, 16, 18)
                  : const EdgeInsets.fromLTRB(22, 18, 22, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    '${context.copy('connection.protocol')} · '
                    '${_effectiveProtocolLabel(context, controller)}',
                    textAlign: TextAlign.center,
                    style: FuzeVpnTheme.mono(
                      fontSize: 11,
                      color: const Color(0xFFC6BEB2),
                      fontWeight: FontWeight.w400,
                      letterSpacing: 0.4,
                    ),
                  ),
                  SizedBox(height: compact ? 8 : 10),
                  ExcludeSemantics(
                    child: _ConnectionSignal(
                      color: statusColor,
                      icon: presentation.icon,
                      compact: compact,
                    ),
                  ),
                  SizedBox(height: compact ? 8 : 10),
                  Semantics(
                    container: true,
                    liveRegion: true,
                    child: Column(
                      children: <Widget>[
                        FuzeAdaptiveText(
                          presentation.label,
                          key: const ValueKey('tunnel-status'),
                          minimumFontSize: 14,
                          textAlign: TextAlign.center,
                          style:
                              (compact
                                      ? Theme.of(
                                          context,
                                        ).textTheme.headlineSmall
                                      : Theme.of(
                                          context,
                                        ).textTheme.headlineMedium)
                                  ?.copyWith(color: FuzeVpnTheme.paper),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          presentation.detail,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: const Color(0xFFC6BEB2)),
                        ),
                      ],
                    ),
                  ),
                  // The guide sends to Android's VPN settings, which a TV
                  // does not have: its "not protected" detail stays.
                  if (presentation.protectionGuide &&
                      DeviceProfile.of(context).showSystemProtection)
                    Center(
                      child: TextButton.icon(
                        key: const ValueKey('tunnel-protection-guide'),
                        style: TextButton.styleFrom(
                          foregroundColor: FuzeVpnTheme.paper,
                        ),
                        onPressed: () =>
                            _NetworkProtectionCard._showSystemProtectionHelp(
                              context,
                              controller,
                            ),
                        icon: const Icon(Icons.shield_outlined),
                        label: Text(
                          context.copy('protection.learnMore'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  SizedBox(height: compact ? 16 : 22),
                  PrimaryVpnAction(controller: controller),
                ],
              ),
            ),
          ),
          if (onBrowseLocations != null)
            ConnectionLocationSelector(
              controller: controller,
              onPressed: onBrowseLocations!,
              embedded: true,
            ),
        ],
      ),
    );
  }
}

/// A restrained echo of the official website's network diagram. Its grid is
/// decorative: only the connection state controls the status and its colour.
class _ConnectionGridPainter extends CustomPainter {
  const _ConnectionGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final Paint grid = Paint()
      ..color = FuzeVpnTheme.paper.withValues(alpha: 0.035)
      ..strokeWidth = 1;
    for (double x = 0; x <= size.width; x += 32) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (double y = 0; y <= size.height; y += 32) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
  }

  @override
  bool shouldRepaint(_ConnectionGridPainter oldDelegate) => false;
}

class _ConnectionSignal extends StatelessWidget {
  const _ConnectionSignal({
    required this.color,
    required this.icon,
    required this.compact,
  });

  final Color color;
  final IconData icon;
  final bool compact;

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox.square(
      dimension: compact ? 90 : 132,
      child: CustomPaint(
        painter: _ConnectionOrbitPainter(color: color),
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Container(
              width: compact ? 56 : 76,
              height: compact ? 56 : 76,
              decoration: BoxDecoration(
                color: const Color(0xFF17242C),
                shape: BoxShape.circle,
                border: Border.all(color: color.withValues(alpha: 0.5)),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: color.withValues(alpha: 0.10),
                    blurRadius: 28,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: Center(
                child: FuzeEmblem(
                  size: compact ? 30 : 38,
                  color: FuzeVpnTheme.signal,
                ),
              ),
            ),
            Positioned(
              right: compact ? 12 : 23,
              bottom: compact ? 12 : 24,
              child: Container(
                width: compact ? 24 : 28,
                height: compact ? 24 : 28,
                decoration: BoxDecoration(
                  color: const Color(0xFF17242C),
                  shape: BoxShape.circle,
                  border: Border.all(color: color.withValues(alpha: 0.5)),
                ),
                child: Icon(icon, color: color, size: 16),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ConnectionOrbitPainter extends CustomPainter {
  const _ConnectionOrbitPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double radius = size.shortestSide / 2 - 8;
    final Paint orbit = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color.withValues(alpha: 0.18);
    canvas.drawCircle(center, radius, orbit);
    canvas.drawOval(
      Rect.fromCenter(center: center, width: radius * 1.28, height: radius * 2),
      orbit,
    );
    canvas.drawOval(
      Rect.fromCenter(center: center, width: radius * 2, height: radius * 0.69),
      orbit,
    );
    final Paint marker = Paint()..color = color.withValues(alpha: 0.65);
    canvas.drawCircle(Offset(center.dx, center.dy - radius), 2.5, marker);
    canvas.drawCircle(Offset(center.dx - radius, center.dy), 2.5, marker);
    canvas.drawCircle(Offset(center.dx + radius, center.dy), 2.5, marker);
  }

  @override
  bool shouldRepaint(_ConnectionOrbitPainter oldDelegate) =>
      oldDelegate.color != color;
}

class ConnectionLocationSelector extends StatelessWidget {
  const ConnectionLocationSelector({
    super.key,
    required this.controller,
    required this.onPressed,
    this.embedded = false,
  });

  final VpnAppController controller;
  final VoidCallback onPressed;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final currentId = _currentLocationId(controller);
    final Location? location = controller.locations
        .cast<Location?>()
        .firstWhere(
          (location) => location?.id == currentId,
          orElse: () => controller.activeDeviceLocation?.id == currentId
              ? controller.activeDeviceLocation
              : controller.selectedLocation?.id == currentId
              ? controller.selectedLocation
              : null,
        );
    final bool locked = !controller.canChangeLocation;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final String country = location == null
        ? ''
        : locationCountryName(
            location,
            Localizations.localeOf(context).toLanguageTag(),
          );
    final Widget content = Semantics(
      container: true,
      button: true,
      enabled: !locked,
      label: context.copy('connection.location'),
      value: location == null
          ? context.copy('connection.chooseLocation')
          : '${location.city}, $country',
      child: InkWell(
        onTap: locked ? null : onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 104),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final bool stacked =
                    constraints.maxWidth < 360 &&
                    MediaQuery.textScalerOf(context).scale(14) > 20;
                final Widget flag = Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: location == null
                      ? Icon(Icons.public, size: 24, color: scheme.onSurface)
                      : CountryFlag(
                          countryCode: location.countryCode,
                          width: 30,
                          height: 22,
                        ),
                );
                // The label and the value above already say these texts.
                final Widget eyebrow = ExcludeSemantics(
                  child: Text(
                    context.copy('connection.location'),
                    style: FuzeVpnTheme.mono(
                      fontSize: 10,
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w400,
                      letterSpacing: 0.3,
                    ),
                  ),
                );
                final Widget arrow = Icon(
                  locked ? Icons.lock_outline : Icons.arrow_forward,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                );
                final Widget details = Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (!stacked) ...<Widget>[
                      eyebrow,
                      const SizedBox(height: 2),
                    ],
                    ExcludeSemantics(
                      child: WholeWords(
                        child: Text(
                          location == null
                              ? context.copy('connection.chooseLocation')
                              : location.city,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                    ),
                    if (location != null) ...<Widget>[
                      const SizedBox(height: 2),
                      ExcludeSemantics(
                        child: Text(
                          country,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                    if (locked) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        _locationLockMessage(context, controller),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ] else ...<Widget>[
                      if (location != null &&
                          !controller.isTunnelActive &&
                          controller.selectedLocationUnlisted) ...<Widget>[
                        const SizedBox(height: 3),
                        Text(
                          context.copy(
                            'connection.locationUnavailable',
                            arguments: <String, Object?>{
                              'name': location.displayName,
                            },
                          ),
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: scheme.error),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        context.copy('connection.changeLocation'),
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: scheme.onSurface),
                      ),
                    ],
                  ],
                );
                if (stacked) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          flag,
                          const SizedBox(width: 14),
                          Expanded(child: eyebrow),
                          const SizedBox(width: 8),
                          arrow,
                        ],
                      ),
                      const SizedBox(height: 14),
                      details,
                    ],
                  );
                }
                return Row(
                  children: <Widget>[
                    flag,
                    const SizedBox(width: 14),
                    Expanded(child: details),
                    const SizedBox(width: 8),
                    arrow,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    if (embedded) {
      return Material(color: scheme.surface, child: content);
    }
    return Card(clipBehavior: Clip.antiAlias, child: content);
  }
}

class TunnelMetricsCard extends StatelessWidget {
  const TunnelMetricsCard({super.key, required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      key: const PageStorageKey<String>('connection-details'),
      leading: const _ConnectionOptionIcon(icon: Icons.insights_outlined),
      title: WholeWords(child: Text(context.copy('connection.details'))),
      subtitle: Text(
        _effectiveProtocolLabel(context, controller),
        style: FuzeVpnTheme.mono(
          fontSize: 11,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w400,
        ),
      ),
      childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      children: <Widget>[
        if (controller.tunnelState.connectedIpFamilies.isNotEmpty) ...<Widget>[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Chip(
              avatar: const Icon(Icons.language, size: 18),
              label: Text(
                context.copy(
                  controller.tunnelState.connectedIpFamilies.length == 2
                      ? 'network.dualStack'
                      : 'network.ipv4',
                ),
                key: const ValueKey('tunnel-ip-families'),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        // Rebuilt on every sample: counter-only samples do not notify the
        // controller's listeners.
        ValueListenableBuilder<VpnRuntimeState?>(
          valueListenable: controller.tunnelSamples,
          builder: (BuildContext context, VpnRuntimeState? sample, Widget? _) =>
              _TunnelMetrics(
                state: controller.tunnelState,
                fallbackLocation:
                    controller.activeDeviceLocation?.displayName ??
                    controller.selectedLocation?.displayName,
              ),
        ),
      ],
    ),
  );
}

class _TunnelMetrics extends StatelessWidget {
  const _TunnelMetrics({required this.state, this.fallbackLocation});

  final VpnRuntimeState state;
  final String? fallbackLocation;

  @override
  Widget build(BuildContext context) {
    final String location = state.locationName ?? fallbackLocation ?? '—';
    final DateTime now = DateTime.now();
    final Duration? connectedFor = state.connectedAt == null
        ? null
        : now.difference(state.connectedAt!).isNegative
        ? Duration.zero
        : now.difference(state.connectedAt!);
    final Duration? handshakeAgo = state.latestHandshake == null
        ? null
        : now.difference(state.latestHandshake!).isNegative
        ? Duration.zero
        : now.difference(state.latestHandshake!);
    final List<_MetricValue> metrics = <_MetricValue>[
      _MetricValue(
        Icons.location_on_outlined,
        context.copy('connection.activeLocation'),
        location,
      ),
      _MetricValue(
        Icons.timer_outlined,
        context.copy('connection.duration'),
        connectedFor == null ? '—' : _formatDuration(connectedFor),
      ),
      _MetricValue(
        Icons.south_west,
        context.copy('connection.received'),
        state.receivedBytes == null ? '—' : _formatBytes(state.receivedBytes!),
      ),
      _MetricValue(
        Icons.north_east,
        context.copy('connection.sent'),
        state.sentBytes == null ? '—' : _formatBytes(state.sentBytes!),
      ),
      if (state.protocol == VpnProtocol.wireGuard ||
          state.protocol == VpnProtocol.amneziaWg)
        _MetricValue(
          Icons.sync_lock_outlined,
          context.copy('connection.lastHandshake'),
          handshakeAgo == null
              ? '—'
              : context.copy(
                  'connection.handshakeAgo',
                  arguments: <String, Object?>{
                    'duration': _formatDuration(handshakeAgo),
                  },
                ),
        ),
    ];
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool useSingleColumn =
            constraints.maxWidth < 360 ||
            MediaQuery.textScalerOf(context).scale(14) > 20;
        final double width = useSingleColumn
            ? constraints.maxWidth
            : (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: metrics
              .map(
                (_MetricValue metric) => SizedBox(
                  width: width,
                  child: Semantics(
                    container: true,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerLow,
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                metric.icon,
                                size: 16,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  metric.label,
                                  style: Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            metric.value,
                            style: FuzeVpnTheme.mono(
                              fontSize: 14,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
              .toList(growable: false),
        );
      },
    );
  }
}

class _MetricValue {
  const _MetricValue(this.icon, this.label, this.value);

  final IconData icon;
  final String label;
  final String value;
}

String _formatDuration(Duration value) {
  final int totalHours = value.inHours;
  final String minutes = (value.inMinutes % 60).toString().padLeft(2, '0');
  final String seconds = (value.inSeconds % 60).toString().padLeft(2, '0');
  return '${totalHours.toString().padLeft(2, '0')}:$minutes:$seconds';
}

String _formatBytes(int value) {
  const List<String> units = <String>['B', 'KiB', 'MiB', 'GiB', 'TiB'];
  double amount = value < 0 ? 0 : value.toDouble();
  int unit = 0;
  while (amount >= 1024 && unit < units.length - 1) {
    amount /= 1024;
    unit++;
  }
  final String formatted = unit == 0
      ? amount.toStringAsFixed(0)
      : amount >= 100
      ? amount.toStringAsFixed(0)
      : amount.toStringAsFixed(1);
  return '$formatted ${units[unit]}';
}

class LocationMigrationBanner extends StatelessWidget {
  const LocationMigrationBanner({super.key, required this.controller});

  final VpnAppController controller;

  String _locationName(String id) =>
      controller.locations
          .cast<Location?>()
          .firstWhere(
            (Location? location) => location?.id == id,
            orElse: () => null,
          )
          ?.displayName ??
      (controller.activeDeviceLocation?.id == id
          ? controller.activeDeviceLocation!.displayName
          : id);

  @override
  Widget build(BuildContext context) {
    // A server migration shows its own record. Without one (before it, after
    // it, or an OpenVPN change to where the device already is), the card shows
    // the step the change is at, never going back once the server reported
    // its new node activating: preparation, activation, then done once native
    // code reports the tunnel (before the change itself returns).
    final DeviceLocationMigration? migration = controller.locationMigration;
    final LocationChangeProgress? change = controller.locationChangeProgress;
    // Read once: a lazily rebuilt list child can outlive the check its page
    // made, for instance when a session expires without a notification.
    if (migration == null && change == null) return const SizedBox.shrink();
    final VpnRuntimePhase phase = controller.presentedTunnelPhase;
    // During a change, a server 'ready' only ends the migration: the change
    // is done once native code reports the tunnel.
    final bool serverStatus =
        migration != null &&
        (change == null || migration.status != LocationMigrationStatus.ready);
    // Outside a change, a saved 'ready' still on screen awaits confirmation
    // from the device list. Do not claim success before that check.
    final bool awaitingConfirmation =
        change == null && migration?.status == LocationMigrationStatus.ready;
    final LocationMigrationStatus status = serverStatus
        ? migration.status
        : switch (phase) {
            VpnRuntimePhase.connected => LocationMigrationStatus.ready,
            VpnRuntimePhase.connecting => LocationMigrationStatus.activating,
            _ =>
              (change?.activating ?? false) || migration != null
                  ? LocationMigrationStatus.activating
                  : LocationMigrationStatus.draining,
          };
    final String? sourceId =
        migration?.sourceLocationId ?? change?.sourceLocationId;
    final String targetId =
        migration?.targetLocationId ?? change!.targetLocationId;
    final String target = _locationName(targetId);
    final String route = sourceId == null || sourceId == targetId
        ? target
        : '${_locationName(sourceId)} → $target';
    final String message =
        migration == null && phase == VpnRuntimePhase.authorizing
        ? context.copy('status.authorizingDetail')
        : switch (status) {
            LocationMigrationStatus.draining => context.copy(
              'migration.draining',
            ),
            LocationMigrationStatus.activating => context.copy(
              'migration.activating',
            ),
            LocationMigrationStatus.ready when awaitingConfirmation =>
              context.copy(
                'notice.controller.title',
                arguments: const {
                  'code': 'location_migration_verification_failed',
                },
              ),
            LocationMigrationStatus.ready => context.copy('migration.ready'),
            LocationMigrationStatus.blocked => context.copy(
              'migration.blocked',
            ),
          };
    final bool pending = status.isPending;
    final bool activelyChecking =
        (pending || awaitingConfirmation) &&
        (controller.isConnecting || migration == null);
    final double progress = switch (status) {
      LocationMigrationStatus.draining => 0.35,
      LocationMigrationStatus.activating => 0.75,
      LocationMigrationStatus.ready => 1,
      LocationMigrationStatus.blocked => 0,
    };
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Card(
      color: status == LocationMigrationStatus.blocked
          ? scheme.errorContainer
          : pending
          ? scheme.secondaryContainer
          : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: status == LocationMigrationStatus.blocked
              ? scheme.error.withValues(alpha: 0.45)
              : scheme.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            activelyChecking
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(switch (status) {
                    LocationMigrationStatus.draining =>
                      Icons.hourglass_top_rounded,
                    LocationMigrationStatus.activating => Icons.sync,
                    LocationMigrationStatus.ready when awaitingConfirmation =>
                      Icons.sync,
                    LocationMigrationStatus.ready => Icons.check_circle_outline,
                    LocationMigrationStatus.blocked => Icons.error_outline,
                  }),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    context.copy('migration.title'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    route,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(message),
                  if (status != LocationMigrationStatus.blocked &&
                      !awaitingConfirmation) ...<Widget>[
                    const SizedBox(height: 12),
                    Semantics(
                      label: context.copy('migration.progress'),
                      value: message,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                        ),
                      ),
                    ),
                  ],
                  if (migration?.retryAfterSeconds != null &&
                      pending) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      context.copy(
                        'migration.retryDelay',
                        arguments: <String, Object?>{
                          'seconds': migration!.retryAfterSeconds,
                        },
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  // The main button offers it when nothing else is left to do.
                  if (migration != null &&
                      !controller.canResumeLocationMigration &&
                      !controller.needsStopConfirmation &&
                      !controller.isDisconnecting &&
                      !controller.isConnecting &&
                      !controller.isStartingLocationMigration &&
                      !controller.isChangingLocation) ...<Widget>[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: controller.resumeLocationMigration,
                      icon: const Icon(Icons.refresh),
                      label: Text(context.copy('migration.resume')),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ProtocolOptions extends StatelessWidget {
  const ProtocolOptions({
    super.key,
    required this.controller,
    this.showAlternatives = false,
  });

  final VpnAppController controller;
  final bool showAlternatives;

  /// The five choices, always listed in this order: the one that needs no
  /// decision, the two everyone knows, then the two that get through where
  /// those are blocked. One that the location or the account does not offer
  /// is shown as unavailable rather than hidden.
  static const List<ProtocolPreference> order = <ProtocolPreference>[
    ProtocolPreference.automatic,
    ProtocolPreference.wireGuard,
    ProtocolPreference.openVpn,
    ProtocolPreference.amneziaWg,
    ProtocolPreference.stealth,
  ];

  bool get _amneziaAvailable =>
      controller.amneziaProposable ||
      (controller.isTunnelActive &&
          controller.tunnelState.protocol == VpnProtocol.amneziaWg);

  @override
  Widget build(BuildContext context) {
    final Location? selected = controller.selectedLocation;
    final ProtocolPreference displayed = _displayedProtocolPreference(
      controller,
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        // A collapsed normal panel must not hide alternatives after a direct
        // connection fails. Keep the two expansion states independent.
        key: PageStorageKey<String>(
          showAlternatives ? 'connection-options-failed' : 'connection-options',
        ),
        initiallyExpanded: showAlternatives,
        leading: const _ConnectionOptionIcon(icon: Icons.tune_outlined),
        title: WholeWords(
          child: Text(context.copy('connection.advancedOptions')),
        ),
        subtitle: Text(
          '${context.copy('connection.protocol')} · '
          '${_effectiveProtocolLabel(context, controller)}',
          style: FuzeVpnTheme.mono(
            fontSize: 11,
            fontWeight: FontWeight.w400,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        children: <Widget>[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              context.copy('connection.protocol'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          // None can be chosen while a tunnel runs.
          if (controller.isTunnelActive) ...<Widget>[
            const SizedBox(height: 4),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                context.copy('connection.protocolLocked'),
                key: const ValueKey('protocol-locked'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Semantics(
            container: true,
            explicitChildNodes: true,
            label: context.copy('connection.protocol'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (final ProtocolPreference preference in order)
                  _protocolOption(context, preference, selected, displayed),
              ],
            ),
          ),
          if (controller.stealthUpdateRequired) ...<Widget>[
            const SizedBox(height: 12),
            const _StealthUpdate(),
          ],
          if (controller.supportsSplitTunneling) ...<Widget>[
            const SizedBox(height: 12),
            _SplitTunnelEntry(controller: controller),
          ],
        ],
      ),
    );
  }

  Widget _protocolOption(
    BuildContext context,
    ProtocolPreference preference,
    Location? location,
    ProtocolPreference displayed,
  ) {
    final bool available = preference == ProtocolPreference.amneziaWg
        ? _amneziaAvailable
        : location != null &&
              _locationServesPreference(controller, location, preference);
    final String label = _protocolPreferenceLabel(context, preference);
    return ProtocolOptionTile(
      key: ValueKey<String>('protocol-option-${preference.storageValue}'),
      label: available
          ? label
          : context.copy(
              'connection.unavailable',
              arguments: <String, Object?>{'protocol': label},
            ),
      description: context.copy(switch (preference) {
        ProtocolPreference.automatic => 'connection.protocolAutomaticHint',
        ProtocolPreference.wireGuard => 'connection.protocolWireGuardHint',
        ProtocolPreference.openVpn => 'connection.protocolOpenVpnHint',
        ProtocolPreference.amneziaWg => 'connection.protocolAmneziaWgHint',
        ProtocolPreference.stealth => 'connection.protocolStealthHint',
      }),
      selected: displayed == preference,
      onSelected: !controller.canSelectProtocol || !available
          ? null
          : () {
              if (controller.protocolPreference != preference ||
                  controller.protocolSaveFailed) {
                controller.selectProtocolPreference(preference);
              }
            },
    );
  }
}

/// One protocol of the single-choice list: its name, and below it what it is
/// for. The whole row is the target; its text wraps with large fonts and
/// follows the reading direction.
class ProtocolOptionTile extends StatelessWidget {
  const ProtocolOptionTile({
    super.key,
    required this.label,
    required this.description,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final String description;
  final bool selected;

  /// Null while the protocol cannot be chosen: a connection is under way, or
  /// the selected location does not offer it.
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool enabled = onSelected != null;
    final Color foreground = enabled || selected
        ? scheme.onSurface
        : scheme.onSurface.withValues(alpha: 0.5);
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        button: true,
        enabled: enabled,
        child: InkWell(
          onTap: onSelected,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(4, 10, 8, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  ExcludeSemantics(
                    child: Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 22,
                      color: selected ? scheme.secondary : foreground,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          label,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: foreground,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          description,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: enabled || selected
                                ? scheme.onSurfaceVariant
                                : scheme.onSurfaceVariant.withValues(
                                    alpha: 0.6,
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Only store installs get store-specific update instructions.
class _StealthUpdate extends StatelessWidget {
  const _StealthUpdate();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      Text(
        context.copy(
          DeviceProfile.of(context).updatesViaStore
              ? 'notice.controller.message'
              : 'notice.controller.title',
          arguments: const <String, Object?>{'code': 'stealth_update_required'},
        ),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      TextButton.icon(
        key: const ValueKey('stealth-update'),
        onPressed: () => _openAppUpdate(context),
        icon: const Icon(Icons.open_in_new),
        label: Text(context.copy('action.update')),
      ),
    ],
  );
}

Future<void> _openAppUpdate(BuildContext context) => openExternalLink(
  context,
  PublicLinks.appUpdate(
    DeviceProfile.of(context),
    Localizations.localeOf(context),
  ),
);

class _ConnectionOptionIcon extends StatelessWidget {
  const _ConnectionOptionIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 38,
    height: 38,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Icon(icon, size: 20, color: Theme.of(context).colorScheme.onSurface),
  );
}

/// What the main button of the connection card offers.
enum _PrimaryVpnMode {
  /// An attempt that is not connected yet can be cancelled.
  cancel,

  /// The tunnel is stopping: disabled, with a progress indicator.
  stopping,

  /// The tunnel is connected or a previous stop remains unconfirmed.
  disconnect,

  /// A location change or its migration is under way: disabled.
  changingLocation,

  /// A migration is under way that nothing follows any more: it is resumed.
  resumeChange,

  /// Other connection work is under way: disabled.
  connecting,

  /// Nothing is under way: a connection can be started.
  connect,
}

_PrimaryVpnMode _primaryVpnMode(VpnAppController controller) {
  final VpnRuntimePhase phase = controller.tunnelState.phase;
  if (controller.canCancelConnectionAttempt && !controller.isConnected) {
    return _PrimaryVpnMode.cancel;
  }
  if (controller.isConnected ||
      controller.needsStopConfirmation ||
      controller.isDisconnecting ||
      phase == VpnRuntimePhase.disconnecting) {
    return controller.isDisconnecting || phase == VpnRuntimePhase.disconnecting
        ? _PrimaryVpnMode.stopping
        : _PrimaryVpnMode.disconnect;
  }
  if (controller.canResumeLocationMigration) {
    return _PrimaryVpnMode.resumeChange;
  }
  if (controller.isChangingLocation || controller.isLocationMigrationPending) {
    return _PrimaryVpnMode.changingLocation;
  }
  // Nothing is stopping or changing location here.
  final bool busy =
      controller.isConnecting ||
      controller.isStartingLocationMigration ||
      phase == VpnRuntimePhase.authorizing ||
      phase == VpnRuntimePhase.preparing ||
      phase == VpnRuntimePhase.connecting;
  return busy ? _PrimaryVpnMode.connecting : _PrimaryVpnMode.connect;
}

class PrimaryVpnAction extends StatelessWidget {
  const PrimaryVpnAction({super.key, required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) {
    final _PrimaryVpnMode mode = _primaryVpnMode(controller);
    // On a TV the main action takes the focus each time it changes, so the
    // remote's OK button acts on it at once.
    final bool autofocus = DeviceProfile.of(context).television;
    final ButtonStyle actionStyle = FilledButton.styleFrom(
      minimumSize: const Size(double.infinity, 60),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      backgroundColor: FuzeVpnTheme.signal,
      foregroundColor: FuzeVpnTheme.ink,
      disabledBackgroundColor: const Color(0xFF354149),
      disabledForegroundColor: const Color(0xFFC6BEB2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      textStyle: Theme.of(context).textTheme.titleMedium,
    );
    switch (mode) {
      case _PrimaryVpnMode.cancel:
        return FilledButton.icon(
          style: actionStyle,
          autofocus: autofocus,
          onPressed: controller.tunnelState.isReconnecting
              ? controller.requestUserDisconnect
              : controller.cancelConnectionAttempt,
          icon: const Icon(Icons.close),
          label: WholeWords(
            child: Text(
              context.copy('action.cancel'),
              textAlign: TextAlign.center,
            ),
          ),
        );
      case _PrimaryVpnMode.stopping:
      case _PrimaryVpnMode.disconnect:
        final bool isStopping = mode == _PrimaryVpnMode.stopping;
        final Widget action = FilledButton.icon(
          autofocus: autofocus,
          style: actionStyle.copyWith(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? const Color(0xFF354149)
                  : FuzeVpnTheme.paper,
            ),
          ),
          // A native CONNECTED event is sufficient proof to let the user stop
          // immediately. Do not keep this safety action disabled because an
          // unrelated controller future has not returned yet.
          onPressed: isStopping ? null : controller.requestUserDisconnect,
          icon: isStopping
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFFC6BEB2),
                  ),
                )
              : const Icon(Icons.power_settings_new, size: 26),
          label: WholeWords(
            child: Text(
              context.copy(
                isStopping
                    ? 'connection.disconnecting'
                    : controller.needsStopConfirmation
                    ? 'session.retryStop'
                    : 'connection.disconnect',
              ),
              textAlign: TextAlign.center,
            ),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            action,
            // Not once Android's VPN settings failed to open in this run: no
            // settings open, and the stop is made in the app.
            if (controller.supportsSystemProtectionSettings &&
                !DeviceProfile.of(context).television &&
                !controller.vpnSettingsUnavailable &&
                controller.systemProtection.alwaysOn != false) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                context.copy('connection.androidDisconnectHint'),
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: const Color(0xFFC6BEB2)),
              ),
            ],
          ],
        );
      case _PrimaryVpnMode.resumeChange:
        return FilledButton.icon(
          style: actionStyle,
          autofocus: autofocus,
          onPressed: controller.resumeLocationMigration,
          icon: const Icon(Icons.refresh, size: 26),
          label: WholeWords(
            child: Text(
              context.copy('migration.resume'),
              textAlign: TextAlign.center,
            ),
          ),
        );
      case _PrimaryVpnMode.changingLocation:
      case _PrimaryVpnMode.connecting:
      case _PrimaryVpnMode.connect:
        final bool busy = mode != _PrimaryVpnMode.connect;
        final Widget connect = FilledButton.icon(
          style: actionStyle,
          autofocus: autofocus,
          onPressed:
              busy ||
                  controller.isIdentityBusy ||
                  _manualSelectionUnavailable(controller)
              ? null
              : controller.selectedProtocol == VpnProtocol.amneziaWg &&
                    controller.amneziaRenewalRequired
              ? () => _confirmAmneziaRenewal(context, controller)
              : controller.connect,
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFFC6BEB2),
                  ),
                )
              : const Icon(Icons.power_settings_new, size: 26),
          label: WholeWords(
            child: Text(
              mode == _PrimaryVpnMode.changingLocation
                  ? context.copy('connection.locationChange')
                  : busy
                  ? context.copy('connection.connecting')
                  : context.copy('connection.connect'),
              textAlign: TextAlign.center,
            ),
          ),
        );
        // An error that keeps a VPN host of this app without a tunnel (the
        // permanent VPN's host after a restore without a ready state): that
        // host can be stopped too, as native code decides.
        if (mode != _PrimaryVpnMode.connect ||
            !controller.canStopHostWithoutTunnel) {
          return connect;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            connect,
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('host-without-tunnel-disconnect'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 52),
                foregroundColor: FuzeVpnTheme.paper,
                side: BorderSide(
                  color: FuzeVpnTheme.paper.withValues(alpha: 0.5),
                ),
              ),
              onPressed: controller.isDisconnecting
                  ? null
                  : controller.requestUserDisconnect,
              icon: const Icon(Icons.link_off),
              label: WholeWords(
                child: Text(
                  context.copy('connection.disconnect'),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        );
    }
  }
}

class TunnelTrustNote extends StatelessWidget {
  const TunnelTrustNote({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(
          Icons.info_outline,
          size: 18,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            context.copy('trust.note'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    ),
  );
}
