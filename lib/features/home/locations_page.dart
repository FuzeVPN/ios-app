part of 'home_shell.dart';

/// What the page lists: every location, the user's favorites (a flat list of
/// servers), or only the servers that allow P2P (browsed like every location).
enum _LocationFilter { all, favorites, p2p }

class LocationsPage extends StatefulWidget {
  const LocationsPage({
    super.key,
    required this.controller,
    required this.onLocationSelected,
    this.isActive = true,
  });

  final VpnAppController controller;
  final VoidCallback onLocationSelected;
  final bool isActive;

  @override
  State<LocationsPage> createState() => _LocationsPageState();
}

class _LocationsPageState extends State<LocationsPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _scroll = ScrollController();
  _LocationFilter _filter = _LocationFilter.all;
  bool _confirmingChange = false;
  // The confirmation is open. The rows stay enabled meanwhile: disabling the
  // focused one hands the focus to this page, behind the dialog, and a TV
  // remote then drives the page instead of the dialog.
  bool _askingChange = false;
  // The country being browsed and, once one of them is opened, its city.
  ({String countryCode, String? cityKey})? _browsing;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_catalogueChanged);
  }

  @override
  void didUpdateWidget(LocationsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller)) {
      oldWidget.controller.removeListener(_catalogueChanged);
      widget.controller.addListener(_catalogueChanged);
      _browsing = null;
    }
  }

  bool get _favoritesOnly => _filter == _LocationFilter.favorites;

  bool get _p2pOnly => _filter == _LocationFilter.p2p;

  /// The locations the page browses under the current filter.
  List<Location> _catalogue(VpnAppController controller) => _p2pOnly
      ? controller.locations
            .where((location) => location.p2pAllowed)
            .toList(growable: false)
      : controller.locations;

  void _setFilter(_LocationFilter filter) {
    if (filter == _filter) return;
    if (filter == _LocationFilter.p2p || _filter == _LocationFilter.p2p) {
      // P2P has its own countries and cities: browsing starts again from them.
      _navigate(() {
        _filter = filter;
        _browsing = null;
      });
    } else {
      setState(() => _filter = filter);
    }
  }

  void _catalogueChanged() {
    final browsing = _browsing;
    if (browsing == null) return;
    final country = groupLocations(
      _catalogue(widget.controller),
      languageCode: 'en',
    ).where((group) => group.countryCode == browsing.countryCode).firstOrNull;
    final cityExists =
        country?.cities.any((city) => city.key == browsing.cityKey) ?? false;
    if (country == null || (browsing.cityKey != null && !cityExists)) {
      setState(() {
        _browsing = country == null
            ? null
            : (countryCode: browsing.countryCode, cityKey: null);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_catalogueChanged);
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _clearSearch() => setState(_search.clear);

  void _navigate(VoidCallback change) {
    FocusScope.of(context).unfocus();
    setState(change);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _goBack() => _navigate(() {
    final browsing = _browsing;
    if (_search.text.trim().isNotEmpty) {
      _search.clear();
    } else if (_favoritesOnly) {
      _filter = _LocationFilter.all;
    } else if (browsing != null && browsing.cityKey != null) {
      _browsing = (countryCode: browsing.countryCode, cityKey: null);
    } else if (browsing != null) {
      _browsing = null;
    } else {
      // The P2P countries: back shows every location again.
      _filter = _LocationFilter.all;
    }
  });

  Location? _automaticTarget(List<Location> servers) {
    final controller = widget.controller;
    // A fallback to AmneziaWG leaves Automatic selected. The next location
    // starts with WireGuard again, even while the banner reports AmneziaWG.
    final preference = _displayedProtocolPreference(controller);
    return chooseLocationServer(
      servers,
      selectedProtocol: preference.engine,
      activeLocationId: controller.isTunnelActive
          ? _currentLocationId(controller)
          : null,
      selectedLocationId: controller.selectedLocation?.id,
      accepts: (server) =>
          _locationServesPreference(controller, server, preference),
    );
  }

  Future<void> _confirmLocationChange(Location location) async {
    final controller = widget.controller;
    if (_confirmingChange ||
        _askingChange ||
        !controller.canChangeLocation ||
        _currentLocationId(controller) == location.id) {
      return;
    }
    final account = controller.profile?.userId;
    final sessionIdentity = controller.sessionIdentity;
    final session = controller.locationChangeSessionIdentity;
    final device = controller.currentDeviceId;
    final selected = controller.selectedLocation?.id;
    final current = _currentLocationId(controller);
    final preference = controller.protocolPreference;
    final active = controller.isTunnelActive;
    final requireP2p = _p2pOnly;
    _askingChange = true;
    try {
      var answered = false;
      void answer(BuildContext dialogContext, bool value) {
        if (answered) return;
        answered = true;
        Navigator.of(dialogContext).pop(value);
      }

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('location-change-dialog'),
          scrollable: true,
          icon: Align(
            alignment: AlignmentDirectional.centerStart,
            child: _LocationFlagBadge(countryCode: location.countryCode),
          ),
          title: WholeWords(
            child: Text(dialogContext.copy('locations.changeTitle')),
          ),
          content: WholeWords(
            child: Text(
              dialogContext.copy(
                active ? 'locations.changeActive' : 'locations.changeIdle',
                arguments: {'name': location.displayName},
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('location-change-cancel'),
              onPressed: () => answer(dialogContext, false),
              child: WholeWords(
                child: Text(dialogContext.copy('action.cancel')),
              ),
            ),
            FilledButton(
              key: const ValueKey('location-change-confirm'),
              onPressed: () => answer(dialogContext, true),
              child: WholeWords(
                child: Text(dialogContext.copy('locations.confirmChange')),
              ),
            ),
          ],
        ),
      );
      if (!mounted ||
          confirmed != true ||
          !identical(controller, widget.controller) ||
          !identical(session, controller.locationChangeSessionIdentity) ||
          controller.profile?.userId != account ||
          !identical(controller.sessionIdentity, sessionIdentity) ||
          controller.currentDeviceId != device ||
          controller.protocolPreference != preference ||
          !controller.canChangeLocation) {
        return;
      }
      final target = controller.validateLocationChoice(
        location,
        requireP2p: requireP2p,
      );
      if (target == null ||
          controller.selectedLocation?.id != selected ||
          _currentLocationId(controller) != current) {
        return;
      }
      setState(() => _confirmingChange = true);
      widget.onLocationSelected();
      await controller.changeLocationAndConnect(target, requireP2p: requireP2p);
    } finally {
      _askingChange = false;
      if (mounted) setState(() => _confirmingChange = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final language = Localizations.localeOf(context).toLanguageTag();
      final query = _search.text.trim();
      final catalogue = _catalogue(controller);
      final groups = groupLocations(catalogue, languageCode: language);
      final browsing = _browsing;
      final country = groups
          .where((group) => group.countryCode == browsing?.countryCode)
          .firstOrNull;
      final city = country?.cities
          .where((group) => group.key == browsing?.cityKey)
          .firstOrNull;
      final flat = _favoritesOnly || query.isNotEmpty;
      final hasBack = flat || country != null || _p2pOnly;
      final visible = catalogue
          .where((location) {
            return (!_favoritesOnly ||
                    controller.isFavoriteLocation(location.id)) &&
                locationMatchesQuery(location, query, language);
          })
          .toList(growable: false);
      final scheme = Theme.of(context).colorScheme;
      final unavailable =
          controller.notice?.messageKey == 'connection.locationUnavailable';
      final servers = flat ? visible : city?.servers;
      final resultCount =
          servers?.length ?? country?.cities.length ?? groups.length;
      final countKey = servers != null
          ? 'locations.serverCount'
          : country != null
          ? 'locations.cityCount'
          : 'locations.countryCount';
      return PopScope<void>(
        canPop: !widget.isActive || !hasBack,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop ||
              !widget.isActive ||
              !hasBack ||
              _confirmingChange ||
              _askingChange) {
            return;
          }
          // From Android 16, typing puts this callback above the keyboard's,
          // so back arrives here while the keyboard is shown: it only closes
          // the keyboard, as it does on earlier versions. The Scaffold removes
          // the keyboard inset from MediaQuery, hence View.
          if (_searchFocus.hasFocus && View.of(context).viewInsets.bottom > 0) {
            _searchFocus.unfocus();
            return;
          }
          _goBack();
        },
        child: _PageBody(
          controller: _scroll,
          onRefresh: controller.refreshLocations,
          feedback: unavailable || controller.favoritesSaveFailed
              ? Column(
                  children: [
                    if (controller.favoritesSaveFailed)
                      _FavoriteSaveFailure(controller: controller),
                    if (unavailable)
                      NoticeCard(
                        notice: controller.notice,
                        onDismiss: controller.clearNotice,
                      ),
                  ],
                )
              : null,
          children: [
            FuzePageHeader(
              title: context.copy('nav.locations'),
              description: context.copy('locations.available'),
            ),
            TextField(
              key: const ValueKey('locations-search'),
              controller: _search,
              focusNode: _searchFocus,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
              decoration: InputDecoration(
                labelText: context.copy('locations.searchLabel'),
                prefixIcon: const Icon(Icons.search_rounded, size: 22),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        key: const ValueKey('locations-clear-search'),
                        tooltip: context.copy('locations.clearSearch'),
                        onPressed: _clearSearch,
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  key: const ValueKey('locations-filter-all'),
                  label: Text(context.copy('locations.filterAll')),
                  selected: _filter == _LocationFilter.all,
                  onSelected: (_) => _setFilter(_LocationFilter.all),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  showCheckmark: false,
                  avatar: const Icon(Icons.public_rounded, size: 17),
                ),
                ChoiceChip(
                  key: const ValueKey('locations-filter-favorites'),
                  label: Text(context.copy('locations.filterFavorites')),
                  selected: _favoritesOnly,
                  onSelected: (_) => _setFilter(_LocationFilter.favorites),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  showCheckmark: false,
                  avatar: const Icon(Icons.star_rounded, size: 17),
                ),
                ChoiceChip(
                  key: const ValueKey('locations-filter-p2p'),
                  label: Text(context.copy('locations.filterP2p')),
                  selected: _p2pOnly,
                  onSelected: (_) => _setFilter(_LocationFilter.p2p),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  showCheckmark: false,
                  avatar: const Icon(Icons.swap_horiz_rounded, size: 17),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (hasBack && !flat) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('locations-back'),
                  onPressed: _goBack,
                  icon: const Icon(Icons.arrow_back_rounded),
                  label: Text(
                    context.copy(
                      city != null
                          ? 'locations.backToCities'
                          : 'locations.backToCountries',
                      arguments: {'name': country?.name ?? ''},
                    ),
                  ),
                ),
              ),
            ],
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: scheme.outlineVariant),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      flat
                          ? context.copy(
                              _favoritesOnly
                                  ? 'locations.filterFavorites'
                                  : _p2pOnly
                                  ? 'locations.filterP2p'
                                  : 'locations.allCountries',
                            )
                          : [
                              context.copy(
                                _p2pOnly
                                    ? 'locations.filterP2p'
                                    : 'locations.allCountries',
                              ),
                              if (country != null) country.name,
                              if (city != null) city.name,
                            ].join(' › '),
                      key: const ValueKey('locations-breadcrumb'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (resultCount > 0) ...[
                      const SizedBox(height: 8),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          context.copy(
                            countKey,
                            arguments: {'count': resultCount},
                          ),
                          key: const ValueKey('locations-results-count'),
                          style: FuzeVpnTheme.mono(
                            fontSize: 11,
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            if (controller.notice != null && !unavailable) ...[
              NoticeCard(
                notice: controller.notice,
                onDismiss: controller.clearNotice,
              ),
              const SizedBox(height: 12),
            ],
            if (controller.favoritesLoadFailed) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  context.copy('locations.favoriteLoadFailed'),
                  key: const ValueKey('locations-favorite-load-error'),
                  style: TextStyle(color: scheme.error),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('locations-favorite-retry'),
                  onPressed: () => controller.reloadFavoriteLocations(),
                  icon: const Icon(Icons.refresh),
                  label: Text(context.copy('action.retry')),
                ),
              ),
              const SizedBox(height: 12),
            ] else if (controller.favoritesLoading) ...[
              Text(
                context.copy('locations.favoritesLoading'),
                key: const ValueKey('locations-favorites-loading'),
              ),
              const SizedBox(height: 12),
            ],
            if (!controller.canChangeLocation) ...[
              LockedLocationBanner(controller: controller),
              const SizedBox(height: 16),
            ],
            if (controller.isLoadingLocations) ...[
              const LinearProgressIndicator(
                key: ValueKey('locations-loading'),
                minHeight: 3,
              ),
              const SizedBox(height: 16),
            ],
            if (resultCount > 0) ...[
              if (servers == null)
                for (final group in country == null ? groups : country.cities)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: group is LocationCountryGroup
                        ? _groupRow(
                            id: 'country-${group.countryCode}',
                            name: group.name,
                            countryCode: group.countryCode,
                            servers: group.servers,
                            count: group.cities.length,
                            isCountry: true,
                            onBrowse: () => _navigate(() {
                              _browsing = (
                                countryCode: group.countryCode,
                                cityKey: null,
                              );
                            }),
                          )
                        : _cityRow(group as LocationCityGroup),
                  ),
              for (final location in servers ?? const <Location>[])
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: LocationRow(
                    key: ValueKey('location-${location.id}'),
                    location: location,
                    controller: controller,
                    onSelected: () => _confirmLocationChange(location),
                    selectionEnabled: !_confirmingChange,
                  ),
                ),
            ] else if (!controller.isLoadingLocations)
              _LocationsEmptyState(
                isCatalogEmpty: controller.locations.isEmpty,
                isFavoritesOnly: _favoritesOnly,
                isP2pOnly: _p2pOnly,
                hasQuery: query.isNotEmpty,
                onRefresh: controller.refreshLocations,
                onClearSearch: _clearSearch,
                onShowAll: () => _setFilter(_LocationFilter.all),
              ),
          ],
        ),
      );
    },
  );

  Widget _cityRow(LocationCityGroup city) => _groupRow(
    id: 'city-${city.countryCode}-${city.key}',
    name: city.name,
    countryCode: city.countryCode,
    servers: city.servers,
    count: city.servers.length,
    isCountry: false,
    // A city is only opened inside the country being browsed.
    onBrowse: () => _navigate(() {
      final browsing = _browsing;
      if (browsing != null) {
        _browsing = (countryCode: browsing.countryCode, cityKey: city.key);
      }
    }),
  );

  Widget _groupRow({
    required String id,
    required String name,
    required String countryCode,
    required List<Location> servers,
    required int count,
    required bool isCountry,
    required VoidCallback onBrowse,
  }) {
    final target = _automaticTarget(servers);
    final selected = servers.any(
      (location) => location.id == _currentLocationId(widget.controller),
    );
    return _LocationGroupRow(
      key: ValueKey('location-$id'),
      id: id,
      name: name,
      countryCode: countryCode,
      count: count,
      isCountry: isCountry,
      selected: selected,
      compatible: target != null,
      // The server this row selects (the selected one when it is here).
      p2pAllowed: target?.p2pAllowed ?? false,
      onSelected:
          target == null ||
              _confirmingChange ||
              !widget.controller.canChangeLocation ||
              target.id == _currentLocationId(widget.controller)
          ? null
          : () => _confirmLocationChange(target),
      onBrowse: onBrowse,
    );
  }
}

class _FavoriteSaveFailure extends StatelessWidget {
  const _FavoriteSaveFailure({required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Text(
            context.copy('locations.favoriteSaveFailed'),
            key: const ValueKey('locations-favorite-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ),
      IconButton(
        tooltip: context.copy('notice.close'),
        onPressed: controller.dismissFavoriteSaveFailure,
        icon: const Icon(Icons.close),
      ),
    ],
  );
}

class _LocationGroupRow extends StatelessWidget {
  const _LocationGroupRow({
    super.key,
    required this.id,
    required this.name,
    required this.countryCode,
    required this.count,
    required this.isCountry,
    required this.selected,
    required this.compatible,
    required this.p2pAllowed,
    required this.onSelected,
    required this.onBrowse,
  });

  final String id;
  final String name;
  final String countryCode;
  final int count;
  final bool isCountry;
  final bool selected;
  final bool compatible;
  final bool p2pAllowed;
  final VoidCallback? onSelected;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final action = context.copy(
      isCountry ? 'locations.viewCities' : 'locations.viewServers',
      arguments: {'name': name},
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      color: selected ? scheme.secondaryContainer : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected ? scheme.secondary : scheme.outlineVariant,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const browseWidth = 76.0;
          const browseHorizontalPadding = 8.0;
          final countText = context.copy(
            isCountry ? 'locations.cityCount' : 'locations.serverCount',
            arguments: {'count': count},
          );
          final countStyle = FuzeVpnTheme.mono(
            fontSize: 11,
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w500,
          );
          final textScaler = MediaQuery.textScalerOf(context);
          final countPainter = TextPainter(
            text: TextSpan(
              text: countText,
              style: DefaultTextStyle.of(context).style.merge(countStyle),
            ),
            textDirection: Directionality.of(context),
            textScaler: textScaler,
            locale: Localizations.localeOf(context),
          )..layout();
          // The compact sidebar must fit complete words at the user's scale.
          // Large screens still use a fixed-width card, so screen width alone
          // cannot determine whether the count needs the full-width action.
          final countWouldSplitWord =
              countPainter.minIntrinsicWidth >
              browseWidth - 2 * browseHorizontalPadding;
          countPainter.dispose();
          final stacked =
              countWouldSplitWord ||
              (constraints.maxWidth < 400 && textScaler.scale(12) > 18);
          final selection = Semantics(
            button: true,
            selected: selected,
            enabled: onSelected != null,
            label: context.copy(
              isCountry ? 'locations.chooseCountry' : 'locations.chooseCity',
              arguments: {'name': name},
            ),
            child: InkWell(
              key: ValueKey('select-$id'),
              onTap: onSelected,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 20, 14, 20),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _LocationFlagBadge(countryCode: countryCode),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _NameWithP2pBadge(
                            name: name,
                            style: theme.textTheme.titleMedium,
                            badgeKey: p2pAllowed ? ValueKey('p2p-$id') : null,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            context.copy(
                              compatible
                                  ? 'locations.automaticSelection'
                                  : 'locations.noCompatibleServer',
                            ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          if (selected) ...[
                            const SizedBox(height: 10),
                            const _LocationSelectedLabel(),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          final countLabel = Text(
            countText,
            textAlign: stacked ? TextAlign.start : TextAlign.center,
            style: countStyle,
          );
          final browse = Semantics(
            button: true,
            label: action,
            child: Tooltip(
              message: action,
              child: InkWell(
                key: ValueKey('browse-$id'),
                onTap: onBrowse,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: stacked ? 18 : browseHorizontalPadding,
                    vertical: 16,
                  ),
                  child: stacked
                      ? Row(
                          children: [
                            Expanded(child: countLabel),
                            const Icon(Icons.chevron_right_rounded, size: 20),
                          ],
                        )
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.chevron_right_rounded, size: 20),
                            const SizedBox(height: 8),
                            countLabel,
                          ],
                        ),
                ),
              ),
            ),
          );
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [selection, const Divider(height: 1), browse],
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: selection),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: scheme.outlineVariant,
                ),
                SizedBox(width: browseWidth, child: browse),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _LocationsEmptyState extends StatelessWidget {
  const _LocationsEmptyState({
    required this.isCatalogEmpty,
    required this.isFavoritesOnly,
    required this.isP2pOnly,
    required this.hasQuery,
    required this.onRefresh,
    required this.onClearSearch,
    required this.onShowAll,
  });

  final bool isCatalogEmpty;
  final bool isFavoritesOnly;
  final bool isP2pOnly;
  final bool hasQuery;
  final VoidCallback onRefresh;
  final VoidCallback onClearSearch;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final emptyFavorites = isFavoritesOnly && !hasQuery && !isCatalogEmpty;
    final emptyP2p = isP2pOnly && !hasQuery && !isCatalogEmpty;
    final title = isCatalogEmpty
        ? 'locations.emptyTitle'
        : emptyFavorites
        ? 'locations.noFavorites'
        : emptyP2p
        ? 'locations.noP2p'
        : 'locations.noResults';
    final detail = isCatalogEmpty
        ? 'locations.emptyHint'
        : emptyFavorites
        ? 'locations.noFavoritesHint'
        : emptyP2p
        ? 'locations.noP2pHint'
        : 'locations.noResultsHint';
    return Card(
      key: const ValueKey('locations-empty'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SizedBox(
                width: 64,
                height: 64,
                child: Icon(
                  emptyFavorites
                      ? Icons.star_border_rounded
                      : Icons.travel_explore,
                  size: 30,
                  color: Theme.of(context).colorScheme.secondary,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              context.copy(title),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              context.copy(detail),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              key: const ValueKey('locations-empty-action'),
              onPressed: isCatalogEmpty
                  ? onRefresh
                  : hasQuery
                  ? onClearSearch
                  : onShowAll,
              icon: Icon(isCatalogEmpty ? Icons.refresh : Icons.arrow_forward),
              label: Text(
                context.copy(
                  isCatalogEmpty
                      ? 'action.refresh'
                      : hasQuery
                      ? 'locations.clearSearch'
                      : 'locations.showAll',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocationFlagBadge extends StatelessWidget {
  const _LocationFlagBadge({required this.countryCode});

  final String countryCode;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: CountryFlag(countryCode: countryCode, width: 28, height: 21),
        ),
      ),
    ),
  );
}

/// A location name followed, when [badgeKey] is set, by the gold P2P badge.
class _NameWithP2pBadge extends StatelessWidget {
  const _NameWithP2pBadge({
    required this.name,
    required this.style,
    required this.badgeKey,
  });

  final String name;
  final TextStyle? style;
  final Key? badgeKey;

  @override
  Widget build(BuildContext context) {
    final text = Text(name, style: style);
    final key = badgeKey;
    if (key == null) return text;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        text,
        _P2pBadge(key: key),
      ],
    );
  }
}

/// Small gold « P2P » mark: the node owner allows P2P on this server.
class _P2pBadge extends StatelessWidget {
  const _P2pBadge({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.copy('locations.p2pBadge'),
    child: ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: FuzeVpnTheme.signal,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: FuzeVpnTheme.signalDeep),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          child: Text(
            context.copy('locations.filterP2p'),
            style: FuzeVpnTheme.mono(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: FuzeVpnTheme.ink,
              letterSpacing: 0.4,
            ),
          ),
        ),
      ),
    ),
  );
}

class _LocationSelectedLabel extends StatelessWidget {
  const _LocationSelectedLabel();

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 1),
        child: Icon(
          Icons.check_circle_outline_rounded,
          color: Theme.of(context).colorScheme.secondary,
          size: 15,
        ),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          context.copy('locations.selected'),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.secondary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ],
  );
}

class LocationRow extends StatelessWidget {
  const LocationRow({
    super.key,
    required this.location,
    required this.controller,
    required this.onSelected,
    this.selectionEnabled = true,
  });

  final Location location;
  final VpnAppController controller;
  final VoidCallback onSelected;
  final bool selectionEnabled;

  @override
  Widget build(BuildContext context) {
    final selected = _currentLocationId(controller) == location.id;
    final compatible = _locationServesPreference(
      controller,
      location,
      _displayedProtocolPreference(controller),
    );
    final locked =
        !selectionEnabled || !controller.canChangeLocation || !compatible;
    final favorite = controller.isFavoriteLocation(location.id);
    final country = locationCountryName(
      location,
      Localizations.localeOf(context).toLanguageTag(),
    );
    final city = location.city.trim();
    final displayName = location.displayName.trim();
    final title = displayName.isEmpty ? city : displayName;
    final contextLabel = city.isNotEmpty && city != title
        ? '$city · $country'
        : country;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final information = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _NameWithP2pBadge(
          name: title,
          style: theme.textTheme.titleMedium,
          badgeKey: location.p2pAllowed
              ? ValueKey('p2p-location-${location.id}')
              : null,
        ),
        if (contextLabel.toLowerCase() != title.toLowerCase()) ...[
          const SizedBox(height: 3),
          Text(
            contextLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        if (!compatible) ...[
          const SizedBox(height: 8),
          Text(
            context.copy('locations.noCompatibleServer'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        if (selected) ...[
          const SizedBox(height: 10),
          const _LocationSelectedLabel(),
        ],
      ],
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      color: selected ? scheme.secondaryContainer : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected ? scheme.secondary : scheme.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Semantics(
              button: true,
              enabled: !locked && !selected,
              selected: selected,
              child: InkWell(
                key: ValueKey('select-location-${location.id}'),
                onTap: locked || selected ? null : onSelected,
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 20, 4, 20),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final stacked =
                          constraints.maxWidth < 300 &&
                          MediaQuery.textScalerOf(context).scale(12) > 18;
                      final flag = _LocationFlagBadge(
                        countryCode: location.countryCode,
                      );
                      if (stacked) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            flag,
                            const SizedBox(height: 14),
                            information,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          flag,
                          const SizedBox(width: 14),
                          Expanded(child: information),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(2, 8, 8, 8),
            // Its name says whether it is a favorite. A toggled state would
            // go to the row, which iOS would then present as a switch.
            child: IconButton(
              key: ValueKey('favorite-location-${location.id}'),
              tooltip: context.copy(
                favorite ? 'locations.removeFavorite' : 'locations.addFavorite',
                arguments: {'name': location.displayName},
              ),
              onPressed:
                  controller.favoritesSaving || !controller.canChangeFavorites
                  ? null
                  : () => controller.toggleFavoriteLocation(location),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(
                favorite ? Icons.star_rounded : Icons.star_border_rounded,
                color: favorite ? scheme.secondary : scheme.onSurfaceVariant,
                size: 22,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class LockedLocationBanner extends StatelessWidget {
  const LockedLocationBanner({super.key, required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Icon(
                Icons.lock_outline_rounded,
                size: 20,
                color: Theme.of(context).colorScheme.secondary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(_locationLockMessage(context, controller))),
        ],
      ),
    ),
  );
}

String _locationLockMessage(
  BuildContext context,
  VpnAppController controller,
) => context.copy(
  controller.amneziaRenewalRequired
      ? 'connection.renewAmneziaBody'
      : 'locations.changeBusy',
);

String? _currentLocationId(VpnAppController controller) =>
    controller.isTunnelActive
    ? controller.tunnelState.locationId ??
          controller.activeDeviceLocation?.id ??
          controller.selectedLocation?.id
    : controller.selectedLocation?.id;
