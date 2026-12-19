part of 'home_shell.dart';

String _unknownExclusions(BuildContext context) => context.copy(
  'diagnostics.checkResult',
  arguments: const {'result': 'unknown'},
);

/// The row of the advanced options that opens [SplitTunnelPage].
class _SplitTunnelEntry extends StatelessWidget {
  const _SplitTunnelEntry({required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) {
    final applied = controller.appliedExcludedApps;
    final pending = controller.excludedAppsAwaitReconnect;
    final bool different =
        applied != null &&
        controller.excludedAppsLoaded &&
        !controller.excludedAppsMatchTunnel;
    final int? count =
        controller.noTunnelForExclusions && controller.excludedAppsLoaded
        ? controller.excludedApps.length
        : applied?.length;
    Widget? summary;
    if (different) {
      summary = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${context.copy('connection.title')} · ${applied.length}'),
          Text(
            '${context.copy('nav.settings')} · ${controller.excludedApps.length}',
          ),
          if (pending) Text(context.copy('splitTunnel.reconnectMessage')),
        ],
      );
    } else if (controller.excludedAppsUnknown) {
      summary = Text(_unknownExclusions(context));
    } else if (applied?.isEmpty == true && controller.excludedAppsMatchTunnel) {
      summary = Text(context.copy('splitTunnel.allInVpn'));
    }
    return ListTile(
      key: const ValueKey('split-tunnel-open'),
      contentPadding: EdgeInsets.zero,
      leading: const _ConnectionOptionIcon(icon: Icons.alt_route_rounded),
      title: Text(context.copy('splitTunnel.title')),
      subtitle: summary,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (!different && count != null && count > 0)
            Text(
              '$count',
              key: const ValueKey('split-tunnel-count'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => SplitTunnelPage(controller: controller),
        ),
      ),
    );
  }
}

/// Split tunneling: the launcher's apps, each with a box that keeps it out of
/// the VPN. A change is saved at once and applies to the next tunnel; while a
/// tunnel started with another list is up, the page offers to reconnect.
class SplitTunnelPage extends StatefulWidget {
  const SplitTunnelPage({super.key, required this.controller});

  final VpnAppController controller;

  @override
  State<SplitTunnelPage> createState() => _SplitTunnelPageState();
}

class _SplitTunnelPageState extends State<SplitTunnelPage> {
  final TextEditingController _search = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _requestedReconnect = false;
  bool _reconnecting = false;
  late Future<List<InstalledApp>> _apps;
  // One read per app while the page is open.
  final Map<String, Future<Uint8List?>> _icons = <String, Future<Uint8List?>>{};

  static const double _iconSize = 40;

  @override
  void initState() {
    super.initState();
    _apps = _readApps();
    unawaited(widget.controller.loadExcludedApps());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _reconnect() async {
    if (_reconnecting || !widget.controller.canReconnectToApplyExcludedApps) {
      return;
    }
    FocusScope.of(context).unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _requestedReconnect = true;
      _reconnecting = true;
    });
    try {
      await widget.controller.reconnectToApplyExcludedApps();
    } finally {
      if (mounted) setState(() => _reconnecting = false);
    }
  }

  Future<List<InstalledApp>> _readApps() async {
    final List<InstalledApp> apps = List<InstalledApp>.of(
      await widget.controller.launchableApps(),
    );
    apps.sort(
      (InstalledApp a, InstalledApp b) =>
          a.label.toLowerCase().compareTo(b.label.toLowerCase()),
    );
    return apps;
  }

  void _retry() {
    setState(() {
      _apps = _readApps();
    });
    unawaited(widget.controller.loadExcludedApps());
  }

  Future<Uint8List?> _icon(String packageName, int sizePx) =>
      _icons.putIfAbsent(
        packageName,
        () => widget.controller.appIcon(packageName, sizePx),
      );

  List<InstalledApp> _filtered(List<InstalledApp> apps) {
    final String query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return apps;
    return apps
        .where(
          (InstalledApp app) =>
              app.label.toLowerCase().contains(query) ||
              app.packageName.toLowerCase().contains(query),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (BuildContext context, _) => Scaffold(
      key: const ValueKey('split-tunnel-page'),
      appBar: AppBar(title: Text(context.copy('splitTunnel.title'))),
      body: SafeArea(
        top: false,
        child: FutureBuilder<List<InstalledApp>>(
          future: _apps,
          builder:
              (
                BuildContext context,
                AsyncSnapshot<List<InstalledApp>> snapshot,
              ) => _list(context, snapshot),
        ),
      ),
    ),
  );

  Widget _list(
    BuildContext context,
    AsyncSnapshot<List<InstalledApp>> snapshot,
  ) {
    final VpnAppController controller = widget.controller;
    final ThemeData theme = Theme.of(context);
    final applied = controller.appliedExcludedApps;
    final pending = controller.excludedAppsAwaitReconnect;
    // Both the introduction and the lockdown copy refer to the checkboxes.
    // When the sets differ, identify the actual packages separately.
    final unknown = controller.excludedAppsUnknown;
    final matches =
        controller.noTunnelForExclusions || controller.excludedAppsMatchTunnel;
    final vpnStatus = _statusPresentation(
      context,
      controller.tunnelState,
      controller.presentedTunnelPhase,
    );
    final List<Widget> header = <Widget>[
      if (_requestedReconnect) ...[
        Semantics(
          liveRegion: true,
          child: Text(
            _reconnecting
                ? context.copy('status.reconnecting')
                : vpnStatus.label,
            key: const ValueKey('split-tunnel-status'),
            style: theme.textTheme.titleMedium,
          ),
        ),
        if (_reconnecting) const LinearProgressIndicator(),
        const SizedBox(height: 12),
      ],
      if (controller.notice != null) ...[
        NoticeCard(
          key: const ValueKey('split-tunnel-notice'),
          notice: controller.notice,
          onDismiss: controller.clearNotice,
        ),
        const SizedBox(height: 12),
      ],
      if (matches && !controller.excludedAppsBlockedByLockdown) ...[
        Text(
          context.copy('splitTunnel.intro'),
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
      ],
      if (unknown)
        Text(_unknownExclusions(context))
      else if (!matches && applied != null)
        ExpansionTile(
          key: const ValueKey('split-tunnel-applied'),
          tilePadding: EdgeInsets.zero,
          title: Text(
            '${context.copy('connection.title')} · ${applied.length}',
          ),
          enabled: applied.isNotEmpty,
          children: [
            for (final name in applied)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(name, textDirection: TextDirection.ltr),
              ),
          ],
        ),
      if (controller.excludedAppsBlockedByLockdown)
        _SplitTunnelBanner(
          key: const ValueKey('split-tunnel-lockdown'),
          icon: Icons.block_rounded,
          message: matches
              ? context.copy('splitTunnel.lockdownActive')
              : '${context.copy('protection.guideBlockTitle')} · '
                    '${context.copy('protection.active')}',
          error: true,
          // A TV has no VPN settings to open.
          action: DeviceProfile.of(context).television
              ? null
              : TextButton(
                  key: const ValueKey('split-tunnel-open-settings'),
                  onPressed: controller.openSystemVpnSettings,
                  child: Text(context.copy('protection.openSettings')),
                ),
        )
      else if (matches)
        _SplitTunnelNote(text: context.copy('splitTunnel.lockdownNote')),
      if (pending && !_reconnecting) ...<Widget>[
        const SizedBox(height: 12),
        _SplitTunnelBanner(
          key: const ValueKey('split-tunnel-pending'),
          icon: Icons.sync_rounded,
          message: context.copy('splitTunnel.reconnectMessage'),
          action: FilledButton.tonal(
            key: const ValueKey('split-tunnel-reconnect'),
            onPressed: controller.canReconnectToApplyExcludedApps
                ? _reconnect
                : null,
            child: Text(context.copy('splitTunnel.reconnect')),
          ),
        ),
        if (controller.excludedAppsTargetUnavailable) ...[
          const SizedBox(height: 12),
          _SplitTunnelError(
            key: const ValueKey('split-tunnel-target-unavailable'),
            text: context.copy(
              'notice.api.message',
              arguments: const {'code': 'invalid_location'},
            ),
            onRetry: controller.isLoadingLocations
                ? null
                : controller.refreshLocations,
          ),
        ],
      ],
      if (controller.excludedAppsSaveFailed) ...<Widget>[
        const SizedBox(height: 12),
        _SplitTunnelError(text: context.copy('splitTunnel.saveFailed')),
      ],
      const SizedBox(height: 16),
      if (!matches && controller.excludedAppsLoaded)
        Text(
          '${context.copy('nav.settings')} · ${controller.excludedApps.length}',
        ),
      TextField(
        key: const ValueKey('split-tunnel-search'),
        controller: _search,
        onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => FocusScope.of(context).unfocus(),
        decoration: InputDecoration(
          labelText: context.copy('splitTunnel.search'),
          prefixIcon: const Icon(Icons.search_rounded, size: 22),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  key: const ValueKey('split-tunnel-clear-search'),
                  tooltip: context.copy('locations.clearSearch'),
                  onPressed: () => setState(_search.clear),
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      ),
      const SizedBox(height: 8),
    ];
    final bool failed =
        snapshot.hasError ||
        (controller.excludedAppsLoadFailed && !controller.excludedAppsLoaded);
    final bool loading =
        !failed &&
        (snapshot.connectionState != ConnectionState.done ||
            !controller.excludedAppsLoaded);
    final List<InstalledApp> apps = loading || failed
        ? const <InstalledApp>[]
        : _filtered(snapshot.data ?? const <InstalledApp>[]);
    final Widget? status = failed
        ? _SplitTunnelError(
            key: const ValueKey('split-tunnel-load-failed'),
            text: context.copy('splitTunnel.loadFailed'),
            onRetry: _retry,
          )
        : loading
        ? Row(
            key: const ValueKey('split-tunnel-loading'),
            children: <Widget>[
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(context.copy('splitTunnel.loading'))),
            ],
          )
        : apps.isEmpty
        ? Text(
            context.copy('splitTunnel.noApps'),
            key: const ValueKey('split-tunnel-empty'),
          )
        : null;
    final int iconPx = (_iconSize * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(16, 256);
    final int rows = header.length + (status == null ? apps.length : 1);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double horizontal = constraints.maxWidth > 768
            ? (constraints.maxWidth - 720) / 2
            : constraints.maxWidth < 360
            ? 16
            : 24;
        return ListView.builder(
          key: const ValueKey('split-tunnel-list'),
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 32),
          itemCount: rows,
          itemBuilder: (BuildContext context, int index) {
            if (index < header.length) return header[index];
            if (status != null) return status;
            final InstalledApp app = apps[index - header.length];
            return CheckboxListTile(
              key: ValueKey('split-tunnel-app-${app.packageName}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.trailing,
              secondary: _SplitTunnelAppIcon(
                icon: _icon(app.packageName, iconPx),
                size: _iconSize,
              ),
              title: Text(app.label),
              subtitle: Text(
                app.packageName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
              value: controller.excludedApps.contains(app.packageName),
              onChanged: controller.excludedAppsLoaded
                  ? (bool? excluded) => controller.setAppExcluded(
                      app.packageName,
                      excluded ?? false,
                    )
                  : null,
            );
          },
        );
      },
    );
  }
}

class _SplitTunnelAppIcon extends StatelessWidget {
  const _SplitTunnelAppIcon({required this.icon, required this.size});

  final Future<Uint8List?> icon;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: FutureBuilder<Uint8List?>(
      future: icon,
      builder: (BuildContext context, AsyncSnapshot<Uint8List?> snapshot) {
        final Uint8List? bytes = snapshot.data;
        if (bytes == null) {
          return Icon(
            Icons.apps_rounded,
            size: size * 0.7,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          );
        }
        return Image.memory(
          bytes,
          width: size,
          height: size,
          gaplessPlayback: true,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => Icon(Icons.apps_rounded, size: size * 0.7),
        );
      },
    ),
  );
}

class _SplitTunnelBanner extends StatelessWidget {
  const _SplitTunnelBanner({
    super.key,
    required this.icon,
    required this.message,
    this.action,
    this.error = false,
  });

  final IconData icon;
  final String message;
  final Widget? action;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color foreground = error
        ? scheme.onErrorContainer
        : scheme.onSecondaryContainer;
    return Card(
      margin: EdgeInsets.zero,
      color: error ? scheme.errorContainer : scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(icon, size: 20, color: foreground),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    message,
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(color: foreground),
                  ),
                ),
              ],
            ),
            if (action case final Widget action)
              Align(alignment: AlignmentDirectional.centerEnd, child: action),
          ],
        ),
      ),
    );
  }
}

class _SplitTunnelNote extends StatelessWidget {
  const _SplitTunnelNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      key: const ValueKey('split-tunnel-lockdown-note'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(
          Icons.info_outline_rounded,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _SplitTunnelError extends StatelessWidget {
  const _SplitTunnelError({super.key, required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(text, style: TextStyle(color: scheme.error)),
          if (onRetry != null)
            TextButton(
              key: const ValueKey('split-tunnel-retry'),
              onPressed: onRetry,
              child: Text(context.copy('action.retry')),
            ),
        ],
      ),
    );
  }
}
