part of 'home_shell.dart';

void _loadSmartDnsAfterFrame(VpnAppController controller) {
  if (!controller.smartDnsNeedsLoad) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (controller.smartDnsNeedsLoad) unawaited(controller.loadSmartDns());
  });
}

/// The account's SmartDNS, under the ad blocker: what the account has
/// authorized, and the way to [SmartDnsPage]. Read when it first shows in a
/// session, then again at each return to the account screen (HomeShell).
class _SmartDnsCard extends StatelessWidget {
  const _SmartDnsCard({required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) {
    _loadSmartDnsAfterFrame(controller);
    final ThemeData theme = Theme.of(context);
    final SmartDnsStatus? state = controller.smartDns;
    final bool failed = controller.smartDnsLoadFailed;
    final String? status = failed
        ? context.copy('adBlocker.loadFailed')
        : state == null
        ? null
        : !state.available
        ? context.copy('adBlocker.unavailable')
        : !state.eligible
        ? context.copy('billing.inactive')
        : state.ip == null
        ? context.copy('smartDns.noIp')
        : '${context.copy('smartDns.authorized')} · ${state.ip}';
    return Card(
      key: const ValueKey('smart-dns'),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        key: const ValueKey('smart-dns-open'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        minVerticalPadding: 16,
        leading: MediaQuery.textScalerOf(context).scale(16) > 24
            ? null
            : const AccountIcon(icon: Icons.dns_outlined),
        title: Text(context.copy('smartDns.title')),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(context.copy('smartDns.description')),
            if (status != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  status,
                  key: const ValueKey('smart-dns-status'),
                  style: failed
                      ? TextStyle(color: theme.colorScheme.error)
                      : null,
                ),
              ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          if (ModalRoute.isCurrentOf(context) == false) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => SmartDnsPage(controller: controller),
            ),
          );
          if (context.mounted) await controller.refreshAdBlocker();
        },
      ),
    );
  }
}

/// SmartDNS for the home's devices that cannot run a VPN: the address the
/// account authorizes, the DNS addresses to enter on those devices, and the
/// server that answers them. The service authorizes the address a request
/// comes from, so this is done on the home network with the VPN off.
class SmartDnsPage extends StatefulWidget {
  const SmartDnsPage({super.key, required this.controller});

  final VpnAppController controller;

  @override
  State<SmartDnsPage> createState() => _SmartDnsPageState();
}

class _SmartDnsPageState extends State<SmartDnsPage> {
  // Waits for the moment the service allows another change of address.
  Timer? _nextChange;
  DateTime? _nextChangeAt;

  @override
  void initState() {
    super.initState();
    // The first load is scheduled by build. On later visits request a fresh
    // network sample even when the account screen has a request in flight.
    if (widget.controller.smartDnsNeedsLoad) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.controller.refreshSmartDns());
    });
  }

  @override
  void dispose() {
    _nextChange?.cancel();
    super.dispose();
  }

  /// With no change left, reads the state again once the next one is allowed:
  /// the button then comes back by itself. Still none by this device's clock,
  /// which may be ahead, it asks again every minute. A read that failed is
  /// left to its own button.
  void _awaitNextChange(SmartDnsStatus? state) {
    final DateTime? at =
        state?.changesLeft == 0 && !widget.controller.smartDnsLoadFailed
        ? state?.nextChangeAt
        : null;
    if (at == _nextChangeAt && (_nextChange?.isActive ?? at == null)) return;
    _nextChange?.cancel();
    _nextChange = null;
    _nextChangeAt = at;
    if (at == null) return;
    final Duration left = at.difference(DateTime.now());
    _nextChange = Timer(
      left.isNegative
          ? const Duration(minutes: 1)
          : left + const Duration(seconds: 1),
      () {
        // Not behind another app: the return reads it, and waits again.
        final AppLifecycleState? app = WidgetsBinding.instance.lifecycleState;
        if (app == AppLifecycleState.hidden ||
            app == AppLifecycleState.paused) {
          return;
        }
        unawaited(widget.controller.loadSmartDns());
      },
    );
  }

  Future<void> _remove(String? address) async {
    if (address == null) return;
    final controller = widget.controller;
    final userId = controller.profile?.userId;
    bool stillOffered() =>
        controller.supportsSmartDns &&
        controller.profile?.userId == userId &&
        controller.smartDns?.ip == address;
    if (!stillOffered()) return;
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => AlertDialog(
          key: const ValueKey('smart-dns-remove-dialog'),
          scrollable: true,
          icon: Icon(
            Icons.dns_outlined,
            color: Theme.of(context).colorScheme.error,
          ),
          title: WholeWords(child: Text(context.copy('smartDns.title'))),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SmartDnsValue(address),
              const SizedBox(height: 8),
              WholeWords(
                child: Text(
                  stillOffered()
                      ? context.copy('smartDns.removeConfirm')
                      : _unavailable(context),
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: WholeWords(child: Text(context.copy('action.cancel'))),
            ),
            FilledButton(
              key: const ValueKey('smart-dns-remove-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: stillOffered()
                  ? () => Navigator.of(context).pop(true)
                  : null,
              child: WholeWords(child: Text(context.copy('action.remove'))),
            ),
          ],
        ),
      ),
    );
    if (confirm != true || !mounted || controller.profile?.userId != userId) {
      return;
    }
    await controller.removeSmartDnsIp(confirmedIp: address);
  }

  String _unavailable(BuildContext context) => context.copy(
    'notice.api.message',
    arguments: const {'code': 'not_found'},
  );

  String? _failure(BuildContext context) =>
      switch (widget.controller.smartDnsFailure) {
        null => null,
        SmartDnsFailure.save => context.copy('adBlocker.saveFailed'),
        SmartDnsFailure.temporarilyUnavailable ||
        SmartDnsFailure.rateLimited => context.copy('notice.retryLater'),
        SmartDnsFailure.nodeUnavailable => context.copy(
          'smartDns.nodeUnavailable',
        ),
        SmartDnsFailure.vpn => context.copy('smartDns.vpnOn'),
        SmartDnsFailure.ipv4Required => context.copy('smartDns.ipv4Required'),
        SmartDnsFailure.notPublic => context.copy('smartDns.notPublic'),
        SmartDnsFailure.taken => context.copy('smartDns.taken'),
        SmartDnsFailure.changeLimited => context.copy('smartDns.changeLimited'),
      };

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (BuildContext context, _) {
      final VpnAppController controller = widget.controller;
      _loadSmartDnsAfterFrame(controller);
      final SmartDnsStatus? state = controller.supportsSmartDns
          ? controller.smartDns
          : null;
      _awaitNextChange(state);
      final String? failure = _failure(context);
      final String? nodeFailure = controller.smartDnsNodeFailed
          ? failure
          : null;
      return Scaffold(
        key: const ValueKey('smart-dns-page'),
        appBar: AppBar(
          title: Text(context.copy('smartDns.title')),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(4),
            child: controller.smartDnsBusy
                ? const LinearProgressIndicator(
                    key: ValueKey('smart-dns-progress'),
                  )
                : const SizedBox(height: 4),
          ),
        ),
        body: SafeArea(
          top: false,
          child: PageBody(
            children: <Widget>[
              _SmartDnsRemoteStop(
                key: const ValueKey('smart-dns-description'),
                child: Text(
                  context.copy('smartDns.description'),
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              const SizedBox(height: 16),
              if (!controller.supportsSmartDns)
                _SmartDnsError(
                  key: const ValueKey('smart-dns-unavailable'),
                  text: _unavailable(context),
                )
              else if (controller.smartDnsLoadFailed) ...<Widget>[
                _SmartDnsError(
                  key: const ValueKey('smart-dns-load-failed'),
                  failureId: controller.smartDnsLoadFailureId,
                  text: context.copy('adBlocker.loadFailed'),
                  action: TextButton(
                    key: const ValueKey('smart-dns-retry'),
                    onPressed: controller.loadSmartDns,
                    child: Text(context.copy('action.retry')),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (state == null) ...<Widget>[
                if (controller.smartDnsBusy)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
              ] else ...<Widget>[
                if (!state.canChooseRelay) ...<Widget>[
                  _SmartDnsNote(
                    key: const ValueKey('smart-dns-inactive'),
                    icon: Icons.info_outline,
                    text: context.copy(
                      state.available
                          ? 'billing.inactive'
                          : 'adBlocker.unavailable',
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                _SmartDnsAddressCard(
                  controller: controller,
                  state: state,
                  failure: controller.smartDnsNodeFailed ? null : failure,
                  onAuthorize: () =>
                      controller.authorizeSmartDnsIp(displayed: state),
                  onRemove: () => _remove(state.ip),
                ),
                if (state.dnsServers.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  _SmartDnsRemoteStop(
                    key: const ValueKey('smart-dns-servers-stop'),
                    child: _SmartDnsServersCard(servers: state.dnsServers),
                  ),
                ],
                if (state.nodes.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  _SmartDnsNodeCard(
                    controller: controller,
                    state: state,
                    failure: nodeFailure,
                    onChoose: controller.chooseSmartDnsNode,
                  ),
                ] else if (nodeFailure != null) ...<Widget>[
                  const SizedBox(height: 12),
                  _SmartDnsError(
                    key: const ValueKey('smart-dns-node-failure'),
                    text:
                        controller.smartDnsFailure ==
                            SmartDnsFailure.nodeUnavailable
                        ? context.copy('locations.noCompatibleServer')
                        : nodeFailure,
                  ),
                ],
                if (state.nodes.isEmpty &&
                    state.canChooseRelay &&
                    state.effectiveNode == null &&
                    controller.smartDnsFailure !=
                        SmartDnsFailure.nodeUnavailable) ...<Widget>[
                  const SizedBox(height: 12),
                  _SmartDnsNote(
                    key: const ValueKey('smart-dns-no-relay'),
                    icon: Icons.info_outline,
                    text: context.copy('locations.noCompatibleServer'),
                  ),
                ],
                if (state.services.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  _SmartDnsRemoteStop(
                    key: const ValueKey('smart-dns-services-stop'),
                    child: _SmartDnsServicesCard(services: state.services),
                  ),
                ],
              ],
            ],
          ),
        ),
      );
    },
  );
}

/// The authorized home address, and the one of the network in use.
class _SmartDnsAddressCard extends StatelessWidget {
  const _SmartDnsAddressCard({
    required this.controller,
    required this.state,
    required this.failure,
    required this.onAuthorize,
    required this.onRemove,
  });

  final VpnAppController controller;
  final SmartDnsStatus state;
  final String? failure;
  final VoidCallback onAuthorize;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? authorized = state.ip;
    final String? current = controller.smartDnsCurrentIp;
    final bool enabled = state.canAuthorizeIp && !controller.smartDnsBusy;
    final bool limited = state.changesLeft == 0;
    final DateTime? nextChangeAt = state.nextChangeAt;
    return Card(
      key: const ValueKey('smart-dns-address'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _SmartDnsLabel(context.copy('smartDns.authorized')),
            if (authorized == null)
              Text(
                context.copy('smartDns.noIp'),
                key: const ValueKey('smart-dns-no-ip'),
                style: theme.textTheme.titleMedium,
              )
            else
              _SmartDnsValue(
                authorized,
                key: const ValueKey('smart-dns-authorized-ip'),
              ),
            const SizedBox(height: 16),
            if (controller.smartDnsThroughVpn)
              _SmartDnsNote(
                key: const ValueKey('smart-dns-vpn-on'),
                icon: Icons.vpn_lock_outlined,
                text: context.copy('smartDns.vpnOn'),
              )
            else if (controller.smartDnsCurrentIpIsIpv6)
              _SmartDnsNote(
                key: const ValueKey('smart-dns-ipv6'),
                icon: Icons.info_outline,
                text: context.copy('smartDns.ipv4Required'),
              )
            else if (current != null && state.currentIpIsPrivate)
              _SmartDnsNote(
                icon: Icons.info_outline,
                text: context.copy('smartDns.notPublic'),
              )
            else if (current == null) ...<Widget>[
              // Being read again once the tunnel has stopped, or the service
              // could not establish the address for the moment.
              if (!controller.smartDnsBusy && !controller.smartDnsLoadFailed)
                _SmartDnsNote(
                  key: const ValueKey('smart-dns-current-unknown'),
                  icon: Icons.info_outline,
                  text: context.copy('adBlocker.unavailable'),
                ),
            ] else if (current == authorized)
              _SmartDnsNote(
                key: const ValueKey('smart-dns-matches'),
                icon: Icons.check_circle_outline,
                text: context.copy('smartDns.matches'),
              )
            else ...<Widget>[
              _SmartDnsLabel(context.copy('smartDns.current')),
              _SmartDnsValue(
                current,
                key: const ValueKey('smart-dns-current-ip'),
              ),
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('smart-dns-authorize'),
                onPressed: enabled ? onAuthorize : null,
                child: WholeWords(
                  child: Text(
                    context.copy(
                      authorized == null
                          ? 'smartDns.allow'
                          : 'smartDns.replace',
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              // A refused change already says that the limit is reached.
              if (controller.smartDnsFailure !=
                  SmartDnsFailure.changeLimited) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  context.copy(
                    limited ? 'smartDns.changeLimited' : 'smartDns.homeHint',
                  ),
                  key: ValueKey(
                    limited ? 'smart-dns-limited' : 'smart-dns-home-hint',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
            RevealOnChange(
              value: failure == null ? null : controller.smartDnsFailureId,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (failure != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _SmartDnsError(
                        key: const ValueKey('smart-dns-address-failure'),
                        failureId: controller.smartDnsFailureId,
                        text: failure!,
                      ),
                    ),
                  if (limited &&
                      current != null &&
                      current != authorized &&
                      nextChangeAt != null &&
                      nextChangeAt.isAfter(DateTime.now()))
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        context.copy(
                          'smartDns.nextChange',
                          arguments: <String, Object?>{
                            'date': _formatDayAndTime(context, nextChangeAt),
                          },
                        ),
                        key: const ValueKey('smart-dns-next-change'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (authorized != null) ...<Widget>[
              Divider(height: 32, color: theme.colorScheme.outlineVariant),
              // As wide as the other controls of the page: a remote's down
              // arrow goes to the nearest control on the same vertical line,
              // and would skip a button set to one side.
              OutlinedButton.icon(
                key: const ValueKey('smart-dns-remove'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                ),
                onPressed: controller.smartDnsBusy ? null : onRemove,
                icon: MediaQuery.textScalerOf(context).scale(16) > 24
                    ? null
                    : const Icon(Icons.delete_outline),
                label: Text(
                  context.copy('action.remove'),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// An instant of the coming hours: its day and its time, on the clock (12 or
/// 24 hours) of the language or of the device's settings.
String _formatDayAndTime(BuildContext context, DateTime value) {
  // As in AppFormats: Flutter has no date patterns for a few app languages.
  final String locale = Intl.verifiedLocale(
    AppFormats.localeOf(context).toString(),
    DateFormat.localeExists,
    onFailure: (_) => 'en_GB',
  )!;
  final DateFormat day = DateFormat.MMMMd(locale);
  return (MediaQuery.alwaysUse24HourFormatOf(context)
          ? day.add_Hm()
          : day.add_jm())
      .format(value.toLocal());
}

/// The DNS addresses to enter on the home's devices.
class _SmartDnsServersCard extends StatelessWidget {
  const _SmartDnsServersCard({required this.servers});

  final List<String> servers;

  @override
  Widget build(BuildContext context) => Card(
    key: const ValueKey('smart-dns-servers'),
    child: Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 20, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12, bottom: 8),
            child: Text(context.copy('smartDns.setup')),
          ),
          for (final (index, server) in servers.indexed)
            _SmartDnsServer(server, key: ValueKey((index, server))),
        ],
      ),
    ),
  );
}

class _SmartDnsServer extends StatefulWidget {
  const _SmartDnsServer(this.address, {required super.key});

  final String address;

  @override
  State<_SmartDnsServer> createState() => _SmartDnsServerState();
}

class _SmartDnsServerState extends State<_SmartDnsServer> {
  bool? _copied;
  int _copies = 0;

  // Without a clipboard, the address stays on screen to be typed.
  Future<void> _copy() async {
    final bool copied = await copyToClipboard(widget.address);
    if (!mounted) return;
    setState(() {
      _copied = copied;
      _copies++;
    });
  }

  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _SmartDnsValue(
              widget.address,
              key: ValueKey('smart-dns-server-${widget.address}'),
            ),
            CopyOutcome(
              key: ValueKey<int>(_copies),
              copied: _copied,
              color: _copied == false
                  ? Theme.of(context).colorScheme.error
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
      // A TV has nowhere to paste it; the row keeps the height of a button.
      if (DeviceProfile.of(context).television)
        const SizedBox(height: 48, width: 12)
      else
        IconButton(
          key: ValueKey('smart-dns-copy-${widget.address}'),
          tooltip: '${context.copy('action.copy')} ${widget.address}',
          onPressed: _copy,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: Icon(_copied == true ? Icons.check : Icons.copy_outlined),
        ),
    ],
  );
}

/// The server that answers the home's devices: the service's own choice, or
/// one of those on offer.
class _SmartDnsNodeCard extends StatelessWidget {
  const _SmartDnsNodeCard({
    required this.controller,
    required this.state,
    required this.failure,
    required this.onChoose,
  });

  final VpnAppController controller;
  final SmartDnsStatus state;
  final String? failure;
  final ValueChanged<String> onChoose;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? choice = controller.smartDnsChoice;
    final bool active = state.canChooseRelay;
    final bool enabled = active && !controller.smartDnsBusy;
    // Automatic can lose its relay without the service reporting a fallback.
    final String? relayNotice = !active
        ? null
        : state.effectiveNode == null
        ? context.copy('smartDns.nodeUnavailable')
        : state.fallback
        ? context.copy('smartDns.fallback')
        : null;
    Widget option({
      required String id,
      required Widget leading,
      required String title,
      String? subtitle,
    }) => Semantics(
      inMutuallyExclusiveGroup: true,
      checked: choice == id,
      child: ListTile(
        key: ValueKey('smart-dns-node-$id'),
        contentPadding: EdgeInsets.zero,
        minVerticalPadding: 14,
        leading: SizedBox(width: 32, child: Center(child: leading)),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: choice == id ? const Icon(Icons.check_circle) : null,
        selected: choice == id,
        enabled: enabled,
        onTap: () => onChoose(id),
      ),
    );
    // The rows keep the card's inner margin, as the buttons of the address
    // card do: the remote then reaches every control from top to bottom.
    return Card(
      key: const ValueKey('smart-dns-nodes'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(
                header: true,
                child: Text(
                  context.copy('locations.servers'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ),
            option(
              id: SmartDnsStatus.defaultChoice,
              leading: const Icon(Icons.auto_awesome_outlined),
              title: context.copy('connection.protocolAutomatic'),
              subtitle: state.defaultNode?.displayName,
            ),
            for (final SmartDnsNode node in state.nodes)
              option(
                id: node.id,
                leading: CountryFlag(countryCode: node.countryCode),
                title: node.displayName,
              ),
            RevealOnChange(
              value: failure != null
                  ? controller.smartDnsFailureId
                  : state.effectiveNode == null
                  ? relayNotice
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (failure != null) ...<Widget>[
                    const SizedBox(height: 8),
                    _SmartDnsError(
                      key: const ValueKey('smart-dns-node-failure'),
                      failureId: controller.smartDnsFailureId,
                      text: failure!,
                    ),
                  ],
                  if (relayNotice != null &&
                      relayNotice != failure) ...<Widget>[
                    const SizedBox(height: 8),
                    _SmartDnsNote(
                      key: const ValueKey('smart-dns-fallback'),
                      icon: Icons.info_outline,
                      text: relayNotice,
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

class _SmartDnsServicesCard extends StatelessWidget {
  const _SmartDnsServicesCard({required this.services});

  final List<String> services;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      key: const ValueKey('smart-dns-services'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(
              header: true,
              child: Text(
                context.copy('smartDns.services'),
                style: theme.textTheme.titleSmall,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final String service in services)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                    child: Text(service, style: theme.textTheme.labelLarge),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A block with nothing to press. A TV scrolls only to what takes the focus,
/// and the remote only reaches what the list has laid out around the screen:
/// it stops on each such block, so the top of the page comes back and what
/// follows the last server shows.
class _SmartDnsRemoteStop extends StatelessWidget {
  const _SmartDnsRemoteStop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      DeviceProfile.of(context).television ? Focus(child: child) : child;
}

class _SmartDnsLabel extends StatelessWidget {
  const _SmartDnsLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

/// An IP address: left to right in every language.
class _SmartDnsValue extends StatelessWidget {
  const _SmartDnsValue(this.address, {super.key});

  final String address;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: Text(
      address,
      textDirection: TextDirection.ltr,
      style: FuzeVpnTheme.mono(
        fontSize: Theme.of(context).textTheme.titleMedium?.fontSize,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    ),
  );
}

class _SmartDnsNote extends StatelessWidget {
  const _SmartDnsNote({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
      ],
    );
  }
}

class _SmartDnsError extends StatelessWidget {
  const _SmartDnsError({
    super.key,
    required this.text,
    this.failureId,
    this.action,
  });

  final String text;
  final Object? failureId;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Semantics(
    // Its own node: merged into the card's, the whole card would be read.
    key: ObjectKey(failureId),
    container: true,
    liveRegion: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          text,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        ?action,
      ],
    ),
  );
}
