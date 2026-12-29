part of 'app_controller.dart';

extension _UiPreferences on VpnAppController {
  bool get _connectionChoicesPending =>
      _protocolReadPending || _locationReadPending;

  Future<String?> _restoreStartupPreferences(SessionOperation operation) async {
    // A missing bridge, partial reply or failed snapshot falls back to the
    // individual reads. They keep separate retry flags for the two choices.
    StartupPreferences? saved;
    if (_preferences case final StartupPreferenceStore store
        when PlatformFeatures.isIos) {
      saved = await _safe<StartupPreferences?>(store.readStartupPreferences());
      operation.check();
    }
    final theme = saved != null
        ? saved.theme
        : await _safe(_preferences.readThemeMode());
    operation.check();
    themeMode = switch (theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final language = saved != null
        ? saved.locale
        : await _safe(_preferences.readLocale());
    operation.check();
    locale = _supportedLocale(language);
    await _syncNotificationLocale();
    operation.check();
    final protocol = saved != null
        ? saved.protocol
        : await _readConnectionChoice(protocol: true);
    operation.check();
    protocolPreference = ProtocolPreference.fromStorage(protocol);
    final location = saved != null
        ? saved.location
        : await _readConnectionChoice(protocol: false);
    operation.check();
    return _preferredLocationId = location;
  }

  Future<String?> _readConnectionChoice({required bool protocol}) async {
    try {
      return await (protocol
          ? _preferences.readSelectedProtocol()
          : _preferences.readSelectedLocation());
    } catch (error) {
      // Unsupported preferences on older bridges still use their defaults.
      if (error is NativeVpnException || error is TimeoutException) {
        if (protocol) {
          _protocolReadPending = true;
        } else {
          _locationReadPending = true;
        }
      }
      return null;
    }
  }

  /// Never register an unbound device at the first catalogue row simply
  /// because storage was unavailable. A newer manual choice wins each read.
  /// A true result means the initiating tap still describes the same choice.
  Future<bool> _retryConnectionChoices({bool explicitLocation = false}) async {
    final operation = _sessionOperation;
    final attempt = _networkAttemptEpoch;
    final shownLocation = selectedLocation?.id;
    final shownProtocol = protocolPreference;
    final protocolEdit = _uiPreferenceEpochs['protocol'];
    bool current() =>
        !_disposed &&
        operation.isCurrent &&
        identical(operation, _sessionOperation) &&
        attempt == _networkAttemptEpoch;
    bool locationPending() => !explicitLocation && _locationReadPending;
    if (_protocolReadPending) {
      try {
        final saved = await _preferences.readSelectedProtocol();
        if (!current()) return false;
        if (_protocolReadPending) {
          protocolPreference = ProtocolPreference.fromStorage(saved);
          _protocolReadPending = false;
          _offlineStart?.preference = protocolPreference;
        }
      } catch (_) {
        // Keep this read pending, but recover the other choice independently.
        if (!current()) return false;
      }
    }
    if (locationPending()) {
      try {
        final saved = await _preferences.readSelectedLocation();
        if (!current()) return false;
        if (_locationReadPending) {
          _preferredLocationId = saved;
          _locationReadPending = false;
          final row = _listed(_firstRegistrationLocation?.id ?? saved);
          if (row != null && !isLocationMigrationLocked) selectedLocation = row;
          _recoveredLocationPending = saved != null && selectedLocation == null;
        }
      } catch (_) {
        // A concurrent manual choice may already have resolved this read.
      }
    }
    if (!current()) return false;
    if (_protocolReadPending || locationPending()) {
      notice = _choiceReadFailure = _nativeNotice('secure_storage_read_failed');
      notifyListeners();
      return false;
    }
    if (_isShown(_choiceReadFailure)) notice = null;
    if (!explicitLocation && _recoveredLocationPending && isSignedIn) {
      // Keep the ID even across repeated catalogue failures. Offline
      // restoration can use it without waiting for a public catalogue.
      if (!isLoadingLocations) {
        await refreshLocations(savedLocation: _preferredLocationId);
      }
      return false;
    }
    notifyListeners();
    return current() &&
        shownProtocol == protocolPreference &&
        protocolEdit == _uiPreferenceEpochs['protocol'] &&
        shownLocation == selectedLocation?.id;
  }

  /// Apply the in-memory choice immediately and serialize durable writes.
  /// A storage error must not trap navigation or throw from a UI callback.
  Future<void> _persistUiPreference(
    String key,
    Future<void> Function() persist,
  ) async {
    final syncAccount = key != 'theme' && key != 'locale';
    final epoch = _uiPreferenceEpochs.update(
      key,
      (n) => n + 1,
      ifAbsent: () => 1,
    );
    _failedPreferences.remove(key);
    if (!_connectionChoicesPending && _isShown(_choiceReadFailure)) {
      notice = null;
    }
    if (notice?.messageKey == 'notice.preferenceSave.message' &&
        notice?.arguments['preference'] == key) {
      notice = null;
    }
    _notifyChanges(syncAccount: syncAccount);
    final write = _uiPreferenceWrites.then((_) async {
      var failed = false;
      try {
        await persist();
      } catch (_) {
        failed = true;
      }
      if (_disposed || epoch != _uiPreferenceEpochs[key]) return;
      if (failed) {
        _failedPreferences.add(key);
        notice = AppNotice(
          titleKey: 'notice.preferenceSave.title',
          messageKey: 'notice.preferenceSave.message',
          arguments: {'preference': key},
        );
      }
      _notifyChanges(syncAccount: syncAccount);
    });
    _uiPreferenceWrites = write;
    await write;
  }
}
