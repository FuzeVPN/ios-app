part of 'app_controller.dart';

/// Both device-local selections have the same ordering rules. Each owns
/// its read, durable snapshot and write queue, independent of the account.
final class _StoredSelection {
  _StoredSelection(this.owner, this.checked, {required this.syncAccount});

  final VpnAppController owner;
  final Set<String> Function(Set<String>) checked;
  final bool syncAccount;
  Set<String> value = const {};
  Set<String> _saved = const {};
  Future<void>? _read;
  Future<void> _writes = Future.value();
  int _revision = 0;
  int _writing = 0;
  bool loaded = false;
  bool loadFailed = false;
  bool saveFailed = false;

  bool get saving => _writing > 0;
  bool get canEdit => loaded && !owner._disposed;

  void _notify() => owner._notifyChanges(syncAccount: syncAccount);

  Future<void> load(Future<Set<String>> Function() read) async {
    if (loaded || owner._disposed) return;
    final task = _read ??= Future<void>.microtask(() async {
      try {
        final saved = checked(await read());
        if (owner._disposed) return;
        _saved = value = saved;
        loaded = true;
        loadFailed = false;
      } catch (_) {
        if (!owner._disposed) loadFailed = true;
      } finally {
        _read = null;
        _notify();
      }
    });
    loadFailed = false;
    _notify();
    // Bound startup without abandoning the read. A retry while the
    // Keystore is slow shares the original result, even after a timeout.
    await task.timeout(
      const Duration(seconds: 4),
      onTimeout: () {
        if (!loaded && !owner._disposed) {
          loadFailed = true;
          _notify();
        }
      },
    );
  }

  /// Display changes immediately. Only the newest action can roll back,
  /// and always to the last successful write, even if it arrived late.
  Future<void> update(
    Set<String> next,
    Future<void> Function(Set<String>) write,
  ) async {
    if (!canEdit) return;
    try {
      next = checked(next);
    } catch (_) {
      saveFailed = true;
      _notify();
      return;
    }
    if (setEquals(value, next)) return;
    final revision = ++_revision;
    value = next;
    _writing++;
    saveFailed = false;
    _notify();
    // No timeout: an earlier write could otherwise finish after a later one.
    final task = _writes.then((_) async {
      var failed = false;
      try {
        await write(next);
        _saved = next;
      } catch (_) {
        failed = true;
      }
      if (!owner._disposed && revision == _revision) {
        if (failed) value = _saved;
        saveFailed = failed;
      }
      _writing--;
      _notify();
    });
    _writes = task;
    await task;
  }
}

extension VpnFavorites on VpnAppController {
  Set<String> get favoriteLocationIds => _favorites.value;
  bool get favoritesFull => favoriteLocationIds.length >= FavoriteLocations.maximumCount;
  int get favoriteLimit => FavoriteLocations.maximumCount;
  bool get favoritesSaving => _favorites.saving;
  bool get favoritesLoading => _favorites._read != null;
  bool get canChangeFavorites => _favorites.canEdit;
  bool isFavoriteLocation(String id) => favoriteLocationIds.contains(id);

  void dismissFavoriteSaveFailure() {
    if (_disposed || !favoritesSaveFailed) return;
    _favorites.saveFailed = false;
    _favorites._notify();
  }

  Future<void> reloadFavoriteLocations() async {
    final Object store = _preferences;
    if (store is FavoriteLocationStore) {
      await _favorites.load(store.readFavoriteLocations);
    }
  }

  Future<void> toggleFavoriteLocation(Location location) async {
    if (!canChangeFavorites) return;
    final next = Set.of(favoriteLocationIds);
    if (!next.remove(location.id)) next.add(location.id);
    await _saveFavorites(next);
  }

  Future<void> removeUnavailableFavorite(String id) async {
    if (favoritesSaving || _listed(id) != null || !isFavoriteLocation(id)) return;
    await _saveFavorites(Set.of(favoriteLocationIds)..remove(id));
  }

  Future<void> _saveFavorites(Set<String> next) async {
    // Only the same immutable preferences gateway could have loaded it.
    final store = _preferences as FavoriteLocationStore;
    await _favorites.update(next, store.writeFavoriteLocations);
  }
}
