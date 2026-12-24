import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat, Intl;

import '../../app_controller.dart';
import '../../app_theme.dart';
import '../../core/device_profile.dart';
import '../../core/diagnostics.dart';
import '../../core/excluded_apps.dart';
import '../../core/location_grouping.dart';
import '../../core/location_presentation.dart';
import '../../core/models.dart';
import '../../core/platform_features.dart';
import '../../core/public_links.dart';
import '../../core/repositories.dart';
import '../../core/smart_dns.dart';
import '../../l10n/app_copy.dart';
import '../../l10n/app_formats.dart';
import '../../widgets/account_deletion_dialog.dart';
import '../../widgets/copy_outcome.dart';
import '../../widgets/country_flag.dart';
import '../../widgets/external_link.dart';
import '../../widgets/failure_dialog.dart';
import '../../widgets/fuze_brand.dart';
import '../../widgets/fuze_design.dart';
import '../../widgets/language_settings.dart';
import '../../widgets/licenses_title.dart';
import '../../widgets/notice_card.dart';
import '../../widgets/third_party_notices.dart';
import '../../widgets/whole_words.dart';
import '../auth/auth_page.dart';
import '../auth/guest_claim_page.dart';
import '../billing/subscription_card.dart';

part 'account_page.dart';
part 'amnezia_profile.dart';
part 'connection_components.dart';
part 'connection_page.dart';
part 'diagnostics_page.dart';
part 'home_components.dart';
part 'locations_page.dart';
part 'smart_dns_page.dart';
part 'split_tunnel_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final VpnAppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  final _connectionScroll = ScrollController();
  // Crossing 720 dp (rotation, multi-window, unfolding) swaps the rail and the
  // bar. The pages keep their identity so search, navigation and a pending
  // location-change confirmation survive the new layout.
  final _contentKey = GlobalKey(debugLabel: 'home-shell-content');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectionScroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back in the foreground on the account tab: the account's ad blocker
    // choice may have changed meanwhile, on another device or by the service,
    // and SmartDNS may now see another network.
    if (state == AppLifecycleState.resumed && _index == 2) {
      unawaited(widget.controller.refreshAdBlocker());
      unawaited(widget.controller.refreshSmartDns());
    }
  }

  void _showConnectionProgress() {
    _selectDestination(0);
    if (_connectionScroll.hasClients) _connectionScroll.jumpTo(0);
  }

  void _selectDestination(int index) {
    if (_index == index) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _index = index);
    if (index == 2) {
      unawaited(widget.controller.billing.refreshSubscriptionIfStale());
      unawaited(widget.controller.refreshAdBlocker());
      unawaited(widget.controller.refreshSmartDns());
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<_HomeDestination> destinations = <_HomeDestination>[
      _HomeDestination(
        icon: Icons.shield_outlined,
        selectedIcon: Icons.shield,
        label: context.copy('nav.connection'),
      ),
      _HomeDestination(
        icon: Icons.location_on_outlined,
        selectedIcon: Icons.location_on,
        label: context.copy('nav.locations'),
      ),
      _HomeDestination(
        icon: Icons.person_outline,
        selectedIcon: Icons.person,
        label: context.copy('nav.account'),
      ),
    ];
    final List<Widget> pages = <Widget>[
      ConnectionPage(
        controller: widget.controller,
        scrollController: _connectionScroll,
        onBrowseLocations: () => _selectDestination(1),
      ),
      LocationsPage(
        controller: widget.controller,
        onLocationSelected: _showConnectionProgress,
        isActive: _index == 1,
      ),
      AccountPage(controller: widget.controller),
    ];
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool useRail = constraints.maxWidth >= 720;
        final Widget content = SafeArea(
          key: _contentKey,
          top: false,
          child: IndexedStack(index: _index, children: pages),
        );
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 20,
            title: const FuzeBrand(emblemSize: 32),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          body: useRail
              ? Row(
                  children: <Widget>[
                    NavigationRail(
                      // On TV the keyboard reserves half the screen. Short
                      // windows and enlarged labels also need a scrollable
                      // rail. Leave the page as the only scrollable otherwise.
                      scrollable:
                          MediaQuery.viewInsetsOf(context).bottom > 0 ||
                          constraints.maxHeight -
                                  MediaQuery.paddingOf(context).vertical <
                              320 +
                                  destinations.length *
                                      MediaQuery.textScalerOf(
                                        context,
                                      ).scale(16),
                      selectedIndex: _index,
                      groupAlignment: -0.85,
                      minWidth: 104,
                      labelType: NavigationRailLabelType.all,
                      onDestinationSelected: _selectDestination,
                      destinations: destinations
                          .map(
                            (_HomeDestination destination) =>
                                NavigationRailDestination(
                                  icon: Icon(destination.icon),
                                  selectedIcon: Icon(destination.selectedIcon),
                                  label: Text(destination.label),
                                ),
                          )
                          .toList(growable: false),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: content),
                  ],
                )
              : content,
          bottomNavigationBar: useRail
              ? null
              : DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                  child: NavigationBar(
                    height: MediaQuery.textScalerOf(context).scale(12) > 18
                        ? 96
                        : 78,
                    selectedIndex: _index,
                    destinations: destinations
                        .map(
                          (_HomeDestination destination) =>
                              DefaultTextStyle.merge(
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                softWrap: false,
                                child: NavigationDestination(
                                  icon: Icon(destination.icon),
                                  selectedIcon: Icon(destination.selectedIcon),
                                  label: destination.label,
                                ),
                              ),
                        )
                        .toList(growable: false),
                    onDestinationSelected: _selectDestination,
                  ),
                ),
        );
      },
    );
  }
}
