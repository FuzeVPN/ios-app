import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'core/amneziawg.dart';
import 'core/connection_timing.dart';
import 'core/excluded_apps.dart';
import 'core/favorite_locations.dart';
import 'core/guest_accounts.dart';
import 'core/models.dart';
import 'core/platform_features.dart';
import 'core/repositories.dart';
import 'core/stealth.dart';

class NativeVpnException implements Exception {
  const NativeVpnException(this.code);

  final String code;

  @override
  String toString() => 'NativeVpnException($code)';
}

/// A deliberate UI choice, rather than a failed connection or Android denial.
class VpnDisclosureCancelled implements Exception {
  const VpnDisclosureCancelled();
}

/// Typed Android storage boundary. Flutter can request only these business
/// operations; arbitrary native storage keys never cross the method channel.
abstract interface class NativeStorageGateway {
  Future<String?> readStoredSessionPayload();
  Future<void> writePendingSessionPayload(String payload);
  Future<void> writeAccountSessionPayload({
    required String accountId,
    required String payload,
    DateTime? serverTime,
  });
  /// [cause] is sent as "reason"; the expired flag stays for older bridges.
  Future<SessionTerminationResult> clearStoredSession({
    bool expired = false,
    SessionEndCause? cause,
  });

  Future<String?> readStoredCurrentDeviceId({required String accountId});
  Future<void> writeStoredCurrentDeviceId({
    required String accountId,
    required String deviceId,
  });
  Future<void> clearStoredCurrentDeviceId({required String accountId});

  Future<String?> readStoredLocationMigration({
    required String accountId,
    required String deviceId,
  });
  Future<void> writeStoredLocationMigration({
    required String accountId,
    required String deviceId,
    required String payload,
  });
  Future<void> clearStoredLocationMigration({
    required String accountId,
    required String deviceId,
  });

  Future<String?> readStoredThemeMode();
  Future<void> writeStoredThemeMode(String value);
  Future<String?> readStoredLocale();
  Future<void> writeStoredLocale(String? value);
  Future<String?> readStoredProtocol();
  Future<void> writeStoredProtocol(String value);
  Future<String?> readStoredLocation();
  Future<void> writeStoredLocation(String value);
  Future<bool?> readStoredVerificationNeeded({required String accountId});
  Future<void> writeStoredVerificationNeeded({
    required String accountId,
    required bool value,
  });
}

/// Optional guest operations stay separate so existing platform adapters and
/// account-only test doubles cannot silently opt in to credential recovery.
abstract interface class NativeGuestStorageGateway {
  Future<String?> readStoredGuestCredential();
  Future<void> writeStoredGuestCredential(String credential);
  Future<String?> readStoredPendingGuestCredential();
  Future<void> writeStoredPendingGuestCredential(String credential);
  Future<void> clearStoredGuestCredentials();
  Future<bool> readStoredGuestAutoResume();
  Future<void> writeStoredGuestAutoResume(bool enabled);
  Future<void> replaceStoredGuestSession({
    required String accountId,
    required String payload,
    DateTime? serverTime,
  });
}

/// Optional: the mark of an AmneziaWG release and the device write that names
/// the enrolled AmneziaWG key ([AmneziaIdentityStore]).
abstract interface class NativeAmneziaStorageGateway {
  Future<bool> readStoredAmneziaRelease({required String accountId});
  Future<void> writeStoredAmneziaRelease({
    required String accountId,
    required bool pending,
  });
  Future<void> writeStoredAmneziaDeviceId({
    required String accountId,
    required String deviceId,
    required String publicKey,
  });
}

/// Optional: which native slot holds the stored session. "pending" is an
/// explicit admission never bound to its account, "account" is account-bound
/// and null means that no session is stored.
abstract interface class NativeSessionBindingGateway {
  Future<String?> readStoredSessionBinding();
}

/// Optional: the native owner of renewable app sessions. Each call returns
/// the raw channel result, checked by [NativeSecureStore]. A null account id
/// leaves the key out: native code then uses the active account.
abstract interface class NativeSessionRenewalGateway {
  Future<Object?> sessionUpgrade({required String accountId});
  Future<Object?> sessionEnsureFresh({
    String? accountId,
    bool force = false,
    String? refusedAccessToken,
  });
  Future<Object?> sessionLogout({
    String? accountId,
    String? accessToken,
    SessionEndCause? deletion,
  });
}

/// Non-sensitive settings still use the native encrypted store, but are
/// exposed as typed preferences instead of caller-selected key strings.
abstract interface class AppPreferenceStore {
  Future<String?> readThemeMode();
  Future<void> writeThemeMode(String value);
  Future<String?> readLocale();
  Future<void> writeLocale(String? languageCode);
  Future<String?> readSelectedProtocol();
  Future<void> writeSelectedProtocol(String value);
  Future<String?> readSelectedLocation();
  Future<void> writeSelectedLocation(String value);
  Future<bool?> readVerificationNeeded({required String userId});
  Future<void> writeVerificationNeeded({
    required String userId,
    required bool value,
  });
}

/// Optional platform extension, kept separate from business storage and VPN
/// interfaces so unsupported platforms cannot silently opt in.
abstract interface class DiagnosticPreferenceStore {
  Future<bool> readAutomaticDiagnostics({required String userId});

  /// Only the named account consents. Null revokes even without a session.
  Future<void> writeAutomaticDiagnostics(String? userId);
}

abstract interface class FavoriteLocationStore {
  Future<Set<String>> readFavoriteLocations();
  Future<void> writeFavoriteLocations(Set<String> locationIds);
}

/// Google Play's own review card (In-App Review API) and the state, kept in
/// the native encrypted store, that spaces the requests (ReviewPromptState).
/// Optional: a platform without it never asks.
abstract interface class InAppReviewGateway {
  Future<String?> readReviewPromptState();
  Future<void> writeReviewPromptState(String value);

  /// Whether Play launched its review flow. Play alone decides whether the
  /// card is shown, and never says what the user did.
  Future<bool> requestInAppReview();
}

/// Android refused the VPN permission: whether another app's VPN carries this
/// app, as the permanent VPN of another app does (Android then refuses without
/// asking anything). Optional: without it, a refusal is the user's own.
abstract interface class ForeignVpnProbe {
  Future<bool> anotherVpnActive();
}

/// What native code sees of the physical networks (`NOT_VPN` only), without
/// requiring Android's validation. Optional: without it, an unreachable API
/// keeps its current message.
abstract interface class NetworkReachabilityProbe {
  Future<NetworkReachability> networkReachability();
}

/// Independent account key and direct tunnel. Only the public key comes back
/// from Android. A ready profile carries a node secret and is sent only to
/// prepare or connect the selected location.
abstract interface class AmneziaNativeGateway {
  /// Replace the WireGuard key only if the revoked device and its old
  /// public key still match the native identity.
  Future<String> renewRevokedWireGuardKey({
    required String accountId,
    required String deviceId,
    required String publicKey,
  });

  Future<String> getOrCreateAmneziaPublicKey({required String accountId});

  Future<void> connectAmneziaWg({
    required String accountId,
    required AmneziaProfile profile,
    required Location location,
  });

  /// Null targets an unenrolled identity. Android checks the account's
  /// device binding before clearing the key and its encrypted profile.
  Future<void> clearAmneziaIdentity({
    required String accountId,
    required String? deviceId,
  });
}

/// Minimal metadata for the active session when the account API cannot
/// be reached at startup. Keys and tunnel settings stay in native storage.
final class PreparedTarget {
  const PreparedTarget({
    required this.accountId,
    required this.deviceId,
    required this.locationId,
    required this.locationName,
  });

  final String accountId;
  final String deviceId;
  final String locationId;
  final String locationName;
}

abstract interface class OfflinePreparedGateway {
  /// Only returns a target matching the selected location, when supplied.
  Future<PreparedTarget?> readPreparedTarget({
    required ProtocolPreference preference,
    String? locationId,
  });
}

/// Until the first device ID is committed, an enrolment whose answer was
/// lost is identified by its account and the native WireGuard key.
abstract interface class WireGuardRegistrationGateway {
  Future<Location?> readWireGuardRegistration({required String accountId});
  Future<void> rememberWireGuardRegistration({
    required String accountId,
    required String publicKey,
    required Location location,
  });
}

/// Profiles provisioned for a single logical device, independently of the
/// last successful connection used by the quick tile and system resume.
/// Native storage binds each encrypted profile to its own client key. A
/// lookup or a connection only sends identifiers and never returns secrets.
abstract interface class PreparedVpnGateway {
  Future<void> cacheWireGuardProfile({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
    required String publicKey,
  });

  Future<void> cacheAmneziaProfile({
    required String accountId,
    required AmneziaProfile profile,
    required Location location,
    required String publicKey,
  });

  Future<bool> hasCachedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  });

  /// Forget only the rejected profile, leaving the other engine intact.
  Future<void> discardPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  });

  /// OpenVPN uses its own certificate and manual connection path.
  Future<void> connectPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required ProtocolPreference preference,
  });
}

/// Stealth mode (Xray envelope around WireGuard). The entries' bearer values
/// cross the channel once, inside the raw API body of
/// [importStealthEntries]; every answer is metadata only. Optional: a
/// platform without it never offers the mode.
abstract interface class StealthNativeGateway
    implements NetworkReachabilityProbe {
  /// The engine linked in this build, from a build constant.
  Future<StealthEngineStatus> stealthEngine();

  /// Checks and stores [entries] encrypted for the account's current device,
  /// with the location and the WireGuard endpoint ([destination],
  /// `IPv4:51820`) they serve. Refused with `stealth_entries_invalid`.
  Future<StealthCacheStatus> importStealthEntries({
    required String accountId,
    required String locationId,
    required String destination,
    required StealthEntries entries,
  });

  /// The device's cached entries, or null when there are none: their
  /// location and destination (`IPv4:51820`), dates and fingerprint.
  Future<StealthCacheStatus?> stealthStatus({
    required String accountId,
    required String deviceId,
  });

  Future<void> clearStealthEntries({required String accountId});

  /// `connectWireGuard` with its `transport`: [WireGuardTransport.direct]
  /// sends exactly what [VpnTunnelGateway.connectWireGuard] sends.
  Future<void> connectWireGuardTransport({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
    required WireGuardTransport transport,
  });

  /// Starts the last validated WireGuard profile, without the API, when it
  /// matches exactly; refused with `cached_profile_unavailable` otherwise.
  Future<void> connectCachedWireGuard({
    required String accountId,
    required String deviceId,
    required String locationId,
    required WireGuardTransport transport,
  });
}

/// Split tunneling: the apps kept out of the VPN. Native code saves the list
/// and applies it to each new tunnel, whoever starts it (the app, the tile or
/// Android's permanent VPN). Optional: a platform without it offers nothing.
abstract interface class SplitTunnelGateway {
  Future<Set<String>> readExcludedApps();
  Future<void> writeExcludedApps(Set<String> packageNames);

  /// The apps with an icon in the launcher, FuzeVPN left out.
  Future<List<InstalledApp>> launchableApps();

  /// The app's icon, a square PNG of [sizePx] pixels; null when unreadable.
  Future<Uint8List?> appIcon(String packageName, int sizePx);
}

abstract interface class DiagnosticPlatformGateway {
  Future<Map<String, Object?>> diagnosticMetadata();

  /// Reads previously observed native state without polling or repairing a tunnel.
  Future<VpnRuntimeState> diagnosticSnapshot();

  /// True after writing the selected document, false if the user cancelled.
  Future<bool> exportDiagnosticReport(String json);
}

class NativeVpnBridge
    implements
        VpnTunnelGateway,
        VpnSystemProtectionGateway,
        VpnAppRequestGateway,
        VpnNotificationLocaleGateway,
        NativeStorageGateway,
        CorruptStorageRecoveryStore,
        NativeGuestStorageGateway,
        NativeAmneziaStorageGateway,
        NativeSessionBindingGateway,
        NativeSessionRenewalGateway,
        GuestOnboardingStore,
        FavoriteLocationStore,
        DiagnosticPreferenceStore,
        DiagnosticPlatformGateway,
        InAppReviewGateway,
        ForeignVpnProbe,
        SplitTunnelGateway,
        AmneziaNativeGateway,
        WireGuardRegistrationGateway,
        PreparedVpnGateway,
        OfflinePreparedGateway,
        StealthNativeGateway {
  NativeVpnBridge({
    MethodChannel? channel,
    EventChannel? events,
    this.confirmVpnUse,
  }) : _channel = channel ?? const MethodChannel(_channelName),
       _events = events ?? const EventChannel(_eventsName);

  static const String _channelName = 'com.fuzevpn/android_vpn';

  @override
  Future<Set<String>> readFavoriteLocations() async {
    final value = await _invoke<Object?>('storageReadFavoriteLocations');
    if (value == null) return const <String>{};
    try {
      return FavoriteLocations.checked(value);
    } on FormatException {
      throw const NativeVpnException('secure_storage_corrupt');
    }
  }

  @override
  Future<void> writeFavoriteLocations(Set<String> locationIds) =>
      _invoke<void>('storageWriteFavoriteLocations', <String, Object>{
        'value': FavoriteLocations.checked(locationIds).toList()..sort(),
      });
  static const String _eventsName = 'com.fuzevpn/android_vpn/events';

  final MethodChannel _channel;
  final EventChannel _events;
  final Future<bool> Function()? confirmVpnUse;
  Future<bool>? _permissionRequest;

  late final Stream<VpnRuntimeState> _states = _events
      .receiveBroadcastStream()
      .map((Object? value) {
        final Map<Object?, Object?> map = value is Map
            ? value.cast<Object?, Object?>()
            : const <Object?, Object?>{};
        return VpnRuntimeState.fromWire(map);
      })
      .transform(
        StreamTransformer<VpnRuntimeState, VpnRuntimeState>.fromHandlers(
          handleError:
              (Object _, StackTrace _, EventSink<VpnRuntimeState> sink) {
                sink.add(
                  const VpnRuntimeState(
                    phase: VpnRuntimePhase.error,
                    messageCode: 'native_bridge_unavailable',
                  ),
                );
              },
        ),
      )
      .asBroadcastStream();

  @override
  Stream<VpnRuntimeState> get states => _states;

  @override
  Future<VpnRuntimeState> getState() async {
    final Object? value = await _invoke<Object?>('getState');
    final Map<Object?, Object?> map = value is Map
        ? value.cast<Object?, Object?>()
        : const <Object?, Object?>{};
    return VpnRuntimeState.fromWire(map);
  }

  @override
  Future<SystemVpnProtection> getSystemVpnProtection() async {
    final Object? value = await _invoke<Object?>('getSystemVpnProtection');
    final Map<Object?, Object?> map = value is Map
        ? value.cast<Object?, Object?>()
        : const <Object?, Object?>{};
    return SystemVpnProtection.fromWire(map);
  }

  @override
  Future<void> openVpnSettings() => _invoke<void>('openVpnSettings');

  @override
  Future<Map<String, Object?>> diagnosticMetadata() async {
    final value = await _invoke<Object?>('getDiagnosticMetadata');
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw const NativeVpnException('diagnostic_metadata_unavailable');
    }
    return Map<String, Object?>.from(value);
  }

  @override
  Future<VpnRuntimeState> diagnosticSnapshot() async {
    final value = await _invoke<Object?>('getDiagnosticSnapshot');
    if (value is! Map || value['status'] is! String) {
      throw const NativeVpnException('diagnostic_snapshot_unavailable');
    }
    return VpnRuntimeState.fromWire(value.cast<Object?, Object?>());
  }

  @override
  Future<bool> exportDiagnosticReport(String json) async {
    final value = await _invoke<Object?>(
      'exportDiagnosticReport',
      <String, Object>{'json': json},
    );
    if (value is! bool) {
      throw const NativeVpnException('diagnostic_export_failed');
    }
    return value;
  }

  @override
  Future<bool> readAutomaticDiagnostics({required String userId}) async {
    final value = await _invoke<Object?>('storageReadAutomaticDiagnostics', {
      'account_id': userId,
    });
    // Only an explicit native Boolean true is consent.
    if (value == null) return false;
    if (value is! bool) {
      throw const NativeVpnException('secure_storage_corrupt');
    }
    return value;
  }

  @override
  Future<void> writeAutomaticDiagnostics(String? userId) =>
      _invoke<void>('storageWriteAutomaticDiagnostics', <String, Object>{
        'value': userId != null,
        if (userId != null) 'account_id': userId,
      });

  @override
  Future<void> disconnectByUser() => _invoke<void>('disconnectByUser');

  @override
  Future<void> prepareTunnelRequest({required String accountId}) =>
      _invoke<void>('prepareTunnelRequest', {'account_id': accountId});

  @override
  Future<void> setAppRequest({required bool pending}) =>
      _invoke<void>('setAppRequest', {'pending': pending});

  @override
  Future<bool> requestVpnPermission() =>
      _permissionRequest ??= _requestDisclosedVpnPermission().whenComplete(() {
        _permissionRequest = null;
      });

  Future<bool> _requestDisclosedVpnPermission() async {
    final status = await _invoke<Object?>('getVpnDisclosureStatus');
    if (status is! Map ||
        status['accepted'] is! bool ||
        status['android_permission'] is! bool) {
      throw const NativeVpnException('invalid_api_response');
    }
    // iOS keeps one enabled VPN configuration: another app's VPN disables
    // this one without withdrawing the accepted disclosure.
    final needsDisclosure =
        status['accepted'] != true ||
        (!PlatformFeatures.isIos && status['android_permission'] != true);
    if (needsDisclosure) {
      final confirm = confirmVpnUse;
      if (confirm == null || !await confirm()) {
        throw const VpnDisclosureCancelled();
      }
    }
    // Android persists the current disclosure only after permission is granted.
    // It rechecks the session and both permissions before starting any engine.
    return await _invoke<bool>(
          'requestVpnPermission',
          needsDisclosure ? const {'disclosure_accepted': true} : null,
        ) ??
        false;
  }

  @override
  Future<Location?> readWireGuardRegistration({required String accountId}) async {
    final value = await _invoke<Object?>('readWireGuardRegistration', {
      'account_id': accountId,
    });
    if (value == null) return null;
    if (value is Map) {
      try {
        return Location.fromJson({
          'id': value['location_id'],
          'city': value['city'],
          'country_code': value['country_code'],
          'display_name': value['location_name'],
          'supported_protocols': ['wireguard'],
        });
      } on FormatException {
        throw const NativeVpnException('secure_storage_corrupt');
      }
    }
    throw const NativeVpnException('secure_storage_corrupt');
  }

  @override
  Future<void> rememberWireGuardRegistration({
    required String accountId,
    required String publicKey,
    required Location location,
  }) => _invoke<void>('rememberWireGuardRegistration', {
    'account_id': accountId,
    'public_key': publicKey,
    'location_id': location.id,
    'location_name': location.displayName,
    'city': Location.isNativeDisplayName(location.city)
        ? location.city
        : location.displayName,
    'country_code': location.countryCode,
  });

  @override
  Future<String> getOrCreateWireGuardPublicKey({
    required String accountId,
  }) async {
    final value = await _invoke<String>('getOrCreateWireGuardPublicKey', {
      'account_id': accountId,
    });
    if (value == null || value.isEmpty) {
      throw const NativeVpnException('key_generation_failed');
    }
    return value;
  }

  @override
  Future<String> renewRevokedWireGuardKey({
    required String accountId,
    required String deviceId,
    required String publicKey,
  }) async {
    if (!AmneziaProfile.validKey(publicKey)) {
      throw const NativeVpnException('key_generation_failed');
    }
    final value = await _invoke<Object?>('renewRevokedWireGuardKey', {
      'account_id': accountId,
      'device_id': deviceId,
      'public_key': publicKey,
    });
    if (value is! String ||
        value == publicKey ||
        !AmneziaProfile.validKey(value)) {
      throw const NativeVpnException('key_generation_failed');
    }
    return value;
  }

  @override
  Future<String> getOrCreateAmneziaPublicKey({
    required String accountId,
  }) async {
    final value = await _invoke<Object?>('getOrCreateAmneziaPublicKey', {
      'account_id': accountId,
    });
    if (value is! String || !AmneziaProfile.validKey(value)) {
      throw const NativeVpnException('key_generation_failed');
    }
    return value;
  }

  @override
  Future<void> connectAmneziaWg({
    required String accountId,
    required AmneziaProfile profile,
    required Location location,
  }) async {
    await _invoke<void>(
      'connectAmneziaWg',
      _amneziaArguments(accountId, profile, location),
    );
  }

  Map<String, Object> _amneziaArguments(
    String accountId,
    AmneziaProfile profile,
    Location location,
  ) {
    if (!profile.isReady ||
        profile.locationId != location.id ||
        !location.supports(VpnProtocol.amneziaWg)) {
      throw const NativeVpnException('invalid_api_response');
    }
    return <String, Object>{
      ...profile.toWire(),
      'account_id': accountId,
      'location_name': location.displayName,
    };
  }

  @override
  Future<void> clearAmneziaIdentity({
    required String accountId,
    required String? deviceId,
  }) => _invoke<void>('clearAmneziaIdentity', <String, Object?>{
    'account_id': accountId,
    'device_id': deviceId,
  });

  @override
  Future<String> getOrCreateOpenVpnCsr({
    required String accountId,
    required String deviceId,
    bool renewal = false,
    bool replacePending = false,
  }) async {
    final value = await _invoke<String>('getOrCreateOpenVpnCsr', {
      'account_id': accountId,
      'device_id': deviceId,
      'renewal': renewal,
      if (replacePending) 'replace_pending': true,
    });
    if (value == null || value.isEmpty) {
      throw const NativeVpnException('csr_generation_failed');
    }
    return value;
  }

  @override
  Future<OpenVpnCertificateStatus> getOpenVpnCertificateStatus({
    required String accountId,
    required String deviceId,
  }) async {
    final Object? value = await _invoke<Object?>(
      'getOpenVpnCertificateStatus',
      {'account_id': accountId, 'device_id': deviceId},
    );
    final Map<Object?, Object?> map = value is Map
        ? value.cast<Object?, Object?>()
        : const <Object?, Object?>{};
    final String phaseValue = map['status'] as String? ?? 'missing';
    final OpenVpnCertificatePhase phase = switch (phaseValue) {
      'valid' => OpenVpnCertificatePhase.valid,
      'expiring' => OpenVpnCertificatePhase.expiring,
      'expired' => OpenVpnCertificatePhase.expired,
      _ => OpenVpnCertificatePhase.missing,
    };
    final String? notAfterValue = map['not_after'] as String?;
    final Object? retryAfter = map['retry_after_seconds'];
    final release = map['pending_release'];
    return OpenVpnCertificateStatus(
      pendingRelease: release == null ? null : _releaseId(release),
      phase: phase,
      notAfter: notAfterValue == null
          ? null
          : DateTime.tryParse(notAfterValue)?.toUtc(),
      renewalPending: map['renewal_pending'] == true,
      retryAfterSeconds: retryAfter is int && retryAfter > 0
          ? retryAfter.clamp(1, 86400)
          : null,
    );
  }

  @override
  Future<void> deferOpenVpnProfileRequests({
    required String accountId,
    required String deviceId,
    required int retryAfterSeconds,
  }) => _invoke<void>('deferOpenVpnProfileRequests', {
    'account_id': accountId,
    'device_id': deviceId,
    'retry_after_seconds': retryAfterSeconds.clamp(1, 86400),
  });

  @override
  Future<void> connectWireGuard({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
  }) => _invoke<void>(
    'connectWireGuard',
    _wireGuardArguments(accountId, configuration, location),
  );

  @override
  Future<void> connectWireGuardTransport({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
    required WireGuardTransport transport,
  }) => _invoke<void>('connectWireGuard', <String, Object?>{
    ..._wireGuardArguments(accountId, configuration, location),
    // Absent, native code connects directly, as before the stealth mode.
    if (transport != WireGuardTransport.direct)
      'transport': transport.wireValue,
  });

  Map<String, Object?> _wireGuardArguments(
    String accountId,
    DeviceConfiguration configuration,
    Location location,
  ) => <String, Object?>{
    'account_id': accountId,
    'device_id': configuration.deviceId,
    'address': configuration.address,
    'dns': configuration.dns,
    'server_public_key': configuration.serverPublicKey,
    'endpoint': configuration.endpoint,
    'allowed_ips': configuration.allowedIps,
    ...configuration.network.toWire(),
    'location_id': location.id,
    'location_name': location.displayName,
  };

  @override
  Future<void> cacheWireGuardProfile({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
    required String publicKey,
  }) async {
    if (!AmneziaProfile.validKey(publicKey)) {
      throw const NativeVpnException('key_generation_failed');
    }
    if (!location.supports(VpnProtocol.wireGuard)) {
      throw const NativeVpnException('invalid_api_response');
    }
    await _invoke<void>('cacheWireGuardProfile', <String, Object?>{
      ..._wireGuardArguments(accountId, configuration, location),
      'public_key': publicKey,
    });
  }

  @override
  Future<void> cacheAmneziaProfile({
    required String accountId,
    required AmneziaProfile profile,
    required Location location,
    required String publicKey,
  }) async {
    if (!AmneziaProfile.validKey(publicKey)) {
      throw const NativeVpnException('key_generation_failed');
    }
    await _invoke<void>('cacheAmneziaProfile', <String, Object>{
      ..._amneziaArguments(accountId, profile, location),
      'public_key': publicKey,
    });
  }

  @override
  Future<PreparedTarget?> readPreparedTarget({
    required ProtocolPreference preference,
    String? locationId,
  }) async {
    if (preference == ProtocolPreference.openVpn) return null;
    if (locationId != null && !isVpnIdentifier(locationId)) {
      throw const NativeVpnException('invalid_arguments');
    }
    final value = await _invoke<Object?>('readPreparedTarget', <String, Object>{
      'preference': preference.storageValue,
      if (locationId != null) 'location_id': locationId,
    });
    if (value == null) return null;
    if (value is! Map || value.length != 4) {
      throw const NativeVpnException('secure_storage_corrupt');
    }
    final account = value['account_id'];
    final device = value['device_id'];
    final location = value['location_id'];
    final name = value['location_name'];
    if (account is! String ||
        !isVpnIdentifier(account) ||
        device is! String ||
        !isVpnIdentifier(device) ||
        location is! String ||
        !isVpnIdentifier(location) ||
        (locationId != null && location != locationId) ||
        name is! String ||
        !Location.isNativeDisplayName(name)) {
      throw const NativeVpnException('secure_storage_corrupt');
    }
    return PreparedTarget(
      accountId: account,
      deviceId: device,
      locationId: location,
      locationName: name,
    );
  }

  Map<String, Object> _preparedProfileArguments(
    String accountId,
    String deviceId,
    String locationId,
    bool amnezia,
  ) => <String, Object>{
    'account_id': accountId,
    'device_id': deviceId,
    'location_id': locationId,
    'amnezia': amnezia,
  };

  @override
  Future<bool> hasCachedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  }) async {
    final value = await _invoke<Object?>(
      'hasCachedProfile',
      _preparedProfileArguments(accountId, deviceId, locationId, amnezia),
    );
    if (value is! bool) {
      throw const NativeVpnException('secure_storage_corrupt');
    }
    return value;
  }

  @override
  Future<void> discardPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  }) => _invoke<void>(
    'discardPreparedProfile',
    _preparedProfileArguments(accountId, deviceId, locationId, amnezia),
  );

  @override
  Future<void> connectPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required ProtocolPreference preference,
  }) async {
    if (preference == ProtocolPreference.openVpn) {
      throw const NativeVpnException('invalid_arguments');
    }
    await _invoke<void>('connectPreparedProfile', <String, Object>{
      'account_id': accountId,
      'device_id': deviceId,
      'location_id': locationId,
      'preference': preference.storageValue,
    });
  }

  @override
  Future<void> connectCachedWireGuard({
    required String accountId,
    required String deviceId,
    required String locationId,
    required WireGuardTransport transport,
  }) => _invoke<void>('connectCachedWireGuard', <String, Object>{
    'account_id': accountId,
    'device_id': deviceId,
    'location_id': locationId,
    'transport': transport.wireValue,
  });

  @override
  Future<StealthEngineStatus> stealthEngine() async {
    try {
      return StealthEngineStatus.fromWire(
        await _invoke<Object?>('stealthEngine'),
      );
    } on FormatException {
      throw const NativeVpnException('native_operation_failed');
    }
  }

  @override
  Future<StealthCacheStatus> importStealthEntries({
    required String accountId,
    required String locationId,
    required String destination,
    required StealthEntries entries,
  }) async {
    final Object? value =
        await _invoke<Object?>('storageImportStealthEntries', <String, Object>{
          'account_id': accountId,
          'device_id': entries.deviceId,
          'location_id': locationId,
          'destination': destination,
          'payload': entries.payload,
        });
    try {
      return StealthCacheStatus.fromWire(value, withLocation: false);
    } on FormatException {
      throw const NativeVpnException('secure_storage_corrupt');
    }
  }

  @override
  Future<StealthCacheStatus?> stealthStatus({
    required String accountId,
    required String deviceId,
  }) async {
    final Object? value = await _invoke<Object?>(
      'stealthStatus',
      <String, Object>{'account_id': accountId, 'device_id': deviceId},
    );
    if (value == null) return null;
    try {
      return StealthCacheStatus.fromWire(value, withLocation: true);
    } on FormatException {
      throw const NativeVpnException('secure_storage_corrupt');
    }
  }

  @override
  Future<void> clearStealthEntries({required String accountId}) =>
      _invoke<void>('storageClearStealthEntries', <String, Object>{
        'account_id': accountId,
      });

  @override
  Future<NetworkReachability> networkReachability() async =>
      NetworkReachability.fromWire(
        await _invoke<Object?>('networkReachability'),
      );

  @override
  Future<void> connectOpenVpn({
    required String accountId,
    required OpenVpnActivation activation,
    required Location location,
    bool preserveExistingCertificate = false,
    bool renewal = false,
  }) => _invoke<void>('connectOpenVpn', {
    'account_id': accountId,
    'device_id': activation.deviceId,
    'certificate_pem': activation.certificatePem,
    'ca_certificate_pem': activation.caCertificatePem,
    'tls_crypt_v2_client_key': activation.tlsCryptV2ClientKey,
    'endpoint': activation.endpoint,
    'dns': activation.dns,
    'address': activation.address,
    ...activation.network.toWire(),
    'server_name': activation.serverName,
    'remote_cert_tls_server': activation.remoteCertTlsServer,
    'ciphers': activation.ciphers,
    'not_after': activation.notAfter.toUtc().toIso8601String(),
    'preserve_existing_certificate': preserveExistingCertificate,
    'renewal': renewal,
    'location_id': location.id,
    'location_name': location.displayName,
  });

  @override
  Future<void> disconnect() => _invoke<void>('disconnect');

  static String _releaseId(Object? value) {
    if (value is! String ||
        value.length != 64 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
      throw const NativeVpnException('openvpn_identity_store_failed');
    }
    return value;
  }

  @override
  Future<String> markOpenVpnRelease({
    required String accountId,
    required String deviceId,
  }) async => _releaseId(
    await _invoke<Object?>('markOpenVpnRelease', {
      'account_id': accountId,
      'device_id': deviceId,
    }),
  );

  @override
  Future<void> clearReleasedOpenVpnIdentity({
    required String accountId,
    required String deviceId,
    required String releaseId,
  }) => _invoke<void>('clearOpenVpnIdentity', <String, Object>{
    'account_id': accountId,
    'device_id': deviceId,
    'release_id': _releaseId(releaseId),
  });

  @override
  Future<OpenVpnRevocationResult?> getOpenVpnRevocation({
    required String accountId,
    required String deviceId,
  }) async {
    final value = await _invoke<Object?>('getOpenVpnRevocation', {
      'account_id': accountId,
      'device_id': deviceId,
    });
    return value == null ? null : OpenVpnRevocationResult.fromWire(value);
  }

  @override
  Future<OpenVpnRevocationResult> cleanRevokedOpenVpnIdentity({
    required String accountId,
    required String deviceId,
    required String csrSha256,
  }) async => OpenVpnRevocationResult.fromWire(
    await _invoke<Object?>('cleanRevokedOpenVpnIdentity', {
      'account_id': accountId,
      'device_id': deviceId,
      'csr_sha256': csrSha256,
    }),
  );

  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) => _invoke<void>('clearAccountIdentity', {
    'account_id': accountId,
    'expected_device_id': expectedDeviceId,
  });

  /// A null code is explicit: it means "system language" on the native side.
  @override
  Future<void> setNotificationLocale(String? languageCode) => _invoke<void>(
    'setNotificationLocale',
    <String, Object?>{'language_code': languageCode},
  );

  @override
  Future<String?> readStoredSessionPayload() =>
      _invoke<String>('storageReadSession');

  @override
  Future<String?> readStoredSessionBinding() =>
      _invoke<String>('storageReadSessionBinding');

  @override
  Future<void> writePendingSessionPayload(String payload) => _invoke<void>(
    'storageWritePendingSession',
    <String, Object>{'payload': payload},
  );

  @override
  Future<void> writeAccountSessionPayload({
    required String accountId,
    required String payload,
    DateTime? serverTime,
  }) => _invoke<void>('storageWriteAccountSession', <String, Object>{
    'account_id': accountId,
    'payload': payload,
    if (serverTime != null) 'server_time': serverTime.toUtc().toIso8601String(),
  });

  @override
  Future<Object?> sessionUpgrade({required String accountId}) =>
      _invokeSession('sessionUpgrade', accountId);

  @override
  Future<Object?> sessionEnsureFresh({
    String? accountId,
    bool force = false,
    String? refusedAccessToken,
  }) => _invokeSession(
    'sessionEnsureFresh',
    accountId,
    force: force,
    extra: <String, Object>{
      if (force && refusedAccessToken != null)
        'refused_access_token': refusedAccessToken,
    },
  );

  @override
  Future<Object?> sessionLogout({
    String? accountId,
    String? accessToken,
    SessionEndCause? deletion,
  }) => _invokeSession(
    'sessionLogout',
    accountId,
    extra: <String, Object>{
      if (accessToken != null) 'access_token': accessToken,
      if (deletion != null) 'reason': deletion.name,
    },
  );

  Future<Object?> _invokeSession(
    String method,
    String? accountId, {
    bool force = false,
    Map<String, Object> extra = const <String, Object>{},
  }) => _invoke<Object?>(method, <String, Object>{
    if (accountId != null) 'account_id': accountId,
    if (force) 'force': true,
    ...extra,
  });

  /// The renewal codes of the session methods keep their meaning (and a
  /// known Retry-After); any other code stays a [NativeVpnException].
  Exception _platformFailure(String method, PlatformException error) {
    final SessionRenewalError? kind = switch (method) {
      'sessionUpgrade' ||
      'sessionEnsureFresh' ||
      'sessionLogout' => switch (error.code) {
        'session_unauthorized' => SessionRenewalError.unauthorized,
        'session_renewal_unavailable' => SessionRenewalError.unavailable,
        'session_renewal_invalid' => SessionRenewalError.invalid,
        'session_refresh_expired' => SessionRenewalError.refreshExpired,
        _ => null,
      },
      _ => null,
    };
    if (kind == null) {
      return NativeVpnException(_stablePlatformCode(error.code));
    }
    final Object? details = error.details;
    final Object? retryAfter = details is Map
        ? details['retry_after_seconds']
        : null;
    return SessionRenewalFailure(
      kind,
      retryAfterSeconds: retryAfter is int && retryAfter > 0
          ? retryAfter.clamp(1, 86400)
          : null,
    );
  }

  @override
  Future<String?> readStoredGuestCredential() async =>
      _readGuestCredential('storageReadGuestCredential');

  @override
  Future<void> writeStoredGuestCredential(String credential) =>
      _writeGuestCredential('storageWriteGuestCredential', credential);

  @override
  Future<String?> readStoredPendingGuestCredential() async =>
      _readGuestCredential('storageReadPendingGuestCredential');

  @override
  Future<void> writeStoredPendingGuestCredential(String credential) =>
      _writeGuestCredential('storageWritePendingGuestCredential', credential);

  Future<String?> _readGuestCredential(String method) async {
    final value = await _invokeGuest<Object?>(method);
    if (value == null) return null;
    if (value is! String || !_validGuestCredential(value)) {
      throw const NativeVpnException('secure_storage_corrupt');
    }
    return value;
  }

  Future<void> _writeGuestCredential(String method, String credential) async {
    if (!_validGuestCredential(credential)) {
      throw const NativeVpnException('invalid_guest_credential');
    }
    await _invokeGuest<void>(method, <String, Object>{
      'credential': credential,
    });
  }

  @override
  Future<void> clearStoredGuestCredentials() =>
      _invokeGuest<void>('storageClearGuestCredentials');

  @override
  Future<bool> readStoredGuestAutoResume() async {
    final value = await _invokeGuest<Object?>('storageReadGuestAutoResume');
    if (value == null) return false;
    if (value is! bool) {
      throw const NativeVpnException('secure_storage_corrupt');
    }
    return value;
  }

  @override
  Future<void> writeStoredGuestAutoResume(bool enabled) => _invokeGuest<void>(
    'storageWriteGuestAutoResume',
    <String, Object>{'enabled': enabled},
  );

  @override
  Future<bool> readGuestOnboardingCompleted({required String userId}) async {
    _checkGuestOnboardingUserId(userId);
    final value = await _invokeGuest<Object?>(
      'storageReadGuestOnboardingCompleted',
      <String, Object>{'account_id': userId},
    );
    if (value == null) return false;
    if (value is! bool) {
      throw const NativeVpnException('secure_storage_corrupt');
    }
    return value;
  }

  @override
  Future<void> writeGuestOnboardingCompleted({required String userId}) async {
    _checkGuestOnboardingUserId(userId);
    await _invokeGuest<void>(
      'storageWriteGuestOnboardingCompleted',
      <String, Object>{'account_id': userId},
    );
  }

  @override
  Future<void> replaceStoredGuestSession({
    required String accountId,
    required String payload,
    DateTime? serverTime,
  }) => _invokeGuest<void>('storageReplaceGuestSession', <String, Object>{
    'account_id': accountId,
    'payload': payload,
    if (serverTime != null) 'server_time': serverTime.toUtc().toIso8601String(),
  });

  @override
  Future<SessionTerminationResult> clearStoredSession({
    bool expired = false,
    SessionEndCause? cause,
  }) async => SessionTerminationResult.fromWire(
    await _invoke<Object?>('storageClearSession', <String, Object>{
      'session_expired': expired,
      if (cause != null) 'reason': cause.name,
    }),
  );

  @override
  bool get supportsCorruptStorageReset => PlatformFeatures.isIos;

  @override
  Future<SessionTerminationResult> resetCorruptStorage() async {
    if (!supportsCorruptStorageReset) {
      throw const NativeVpnException('native_bridge_unavailable');
    }
    return SessionTerminationResult.fromWire(
      await _invoke<Object?>('storageResetCorruptStore', <String, Object>{
        'confirmed': true,
      }),
    );
  }

  @override
  Future<String?> readStoredCurrentDeviceId({required String accountId}) =>
      _invoke<String>('storageReadCurrentDevice', <String, Object>{
        'account_id': accountId,
      });

  @override
  Future<void> writeStoredCurrentDeviceId({
    required String accountId,
    required String deviceId,
  }) => _invoke<void>('storageWriteCurrentDevice', <String, Object>{
    'account_id': accountId,
    'device_id': deviceId,
  });

  @override
  Future<void> writeStoredAmneziaDeviceId({
    required String accountId,
    required String deviceId,
    required String publicKey,
  }) => _invoke<void>('storageWriteCurrentDevice', <String, Object>{
    'account_id': accountId,
    'device_id': deviceId,
    'amnezia_public_key': publicKey,
  });

  @override
  Future<bool> readStoredAmneziaRelease({required String accountId}) async =>
      await _invoke<bool>('storageReadAmneziaRelease', <String, Object>{
        'account_id': accountId,
      }) ??
      false;

  @override
  Future<void> writeStoredAmneziaRelease({
    required String accountId,
    required bool pending,
  }) => _invoke<void>('storageWriteAmneziaRelease', <String, Object>{
    'account_id': accountId,
    'pending': pending,
  });

  @override
  Future<void> clearStoredCurrentDeviceId({required String accountId}) =>
      _invoke<void>('storageClearCurrentDevice', <String, Object>{
        'account_id': accountId,
      });

  @override
  Future<String?> readStoredLocationMigration({
    required String accountId,
    required String deviceId,
  }) => _invoke<String>('storageReadLocationMigration', <String, Object>{
    'account_id': accountId,
    'device_id': deviceId,
  });

  @override
  Future<void> writeStoredLocationMigration({
    required String accountId,
    required String deviceId,
    required String payload,
  }) => _invoke<void>('storageWriteLocationMigration', <String, Object>{
    'account_id': accountId,
    'device_id': deviceId,
    'payload': payload,
  });

  @override
  Future<void> clearStoredLocationMigration({
    required String accountId,
    required String deviceId,
  }) => _invoke<void>('storageClearLocationMigration', <String, Object>{
    'account_id': accountId,
    'device_id': deviceId,
  });

  @override
  Future<String?> readStoredThemeMode() =>
      _invoke<String>('storageReadThemeMode');

  @override
  Future<void> writeStoredThemeMode(String value) =>
      _invoke<void>('storageWriteThemeMode', <String, Object>{'value': value});

  @override
  Future<String?> readReviewPromptState() =>
      _invoke<String>('storageReadReviewPrompt');

  @override
  Future<void> writeReviewPromptState(String value) => _invoke<void>(
    'storageWriteReviewPrompt',
    <String, Object>{'value': value},
  );

  @override
  Future<bool> requestInAppReview() async =>
      await _invoke<bool>('requestInAppReview') ?? false;

  @override
  Future<bool> anotherVpnActive() async =>
      await _invoke<bool>('anotherVpnActive') ?? false;

  @override
  Future<Set<String>> readExcludedApps() async {
    final Object? value = await _invoke<Object?>('storageReadExcludedApps');
    if (value == null) return const <String>{};
    try {
      if (value is! List) throw const FormatException('excluded_apps');
      return ExcludedApps.checked(value);
    } on FormatException {
      throw const NativeVpnException('secure_storage_corrupt');
    }
  }

  @override
  Future<void> writeExcludedApps(Set<String> packageNames) =>
      _invoke<void>('storageWriteExcludedApps', <String, Object>{
        'value': ExcludedApps.checked(packageNames).toList()..sort(),
      });

  @override
  Future<List<InstalledApp>> launchableApps() async {
    final Object? value = await _invoke<Object?>('listLaunchableApps');
    if (value is! List) return const <InstalledApp>[];
    return value
        .map(InstalledApp.fromWire)
        .whereType<InstalledApp>()
        .toList(growable: false);
  }

  @override
  Future<Uint8List?> appIcon(String packageName, int sizePx) async {
    if (!ExcludedApps.isPackageName(packageName)) return null;
    final Object? value = await _invoke<Object?>('getAppIcon', <String, Object>{
      'package': packageName,
      'size': sizePx.clamp(16, 256),
    });
    return value is Uint8List && value.isNotEmpty ? value : null;
  }

  @override
  Future<String?> readStoredLocale() => _invoke<String>('storageReadLocale');

  @override
  Future<void> writeStoredLocale(String? value) => _invoke<void>(
    'storageWriteLocale',
    value == null
        ? const <String, Object?>{}
        : <String, Object?>{'value': value},
  );

  @override
  Future<String?> readStoredProtocol() =>
      _invoke<String>('storageReadProtocol');

  @override
  Future<void> writeStoredProtocol(String value) =>
      _invoke<void>('storageWriteProtocol', <String, Object>{'value': value});

  @override
  Future<String?> readStoredLocation() =>
      _invoke<String>('storageReadLocation');

  @override
  Future<void> writeStoredLocation(String value) =>
      _invoke<void>('storageWriteLocation', <String, Object>{'value': value});

  @override
  Future<bool?> readStoredVerificationNeeded({required String accountId}) =>
      _invoke<bool>('storageReadVerificationNeeded', <String, Object>{
        'account_id': accountId,
      });

  @override
  Future<void> writeStoredVerificationNeeded({
    required String accountId,
    required bool value,
  }) => _invoke<void>('storageWriteVerificationNeeded', <String, Object>{
    'account_id': accountId,
    'value': value,
  });

  Future<T?> _invoke<T>(String method, [Object? arguments]) =>
      ConnectionTiming.measure(_timingRpcStage(method), () async {
        Object? tracedArguments = arguments;
        final traceId = ConnectionTiming.currentId;
        if (traceId != null && (arguments == null || arguments is Map)) {
          tracedArguments = <Object?, Object?>{
            if (arguments is Map) ...arguments,
            'diagnostic_trace_id': traceId,
            'diagnostic_span_id': ConnectionTiming.currentSpanId,
          };
        }
        try {
          return await _channel.invokeMethod<T>(method, tracedArguments);
        } on PlatformException catch (error) {
          throw _platformFailure(method, error);
        } on MissingPluginException {
          throw const NativeVpnException('native_bridge_unavailable');
        }
      });

  Future<T?> _invokeGuest<T>(String method, [Object? arguments]) async {
    try {
      return await _invoke<T>(method, arguments);
    } on NativeVpnException catch (error) {
      // Even a syntactically valid, lowercase Base64URL credential must never
      // become a displayed platform error code if a plugin response is faulty.
      const allowed = <String>{
        'native_operation_failed',
        'native_bridge_unavailable',
        'invalid_arguments',
        'invalid_account_id',
        'invalid_guest_credential',
        'secure_storage_corrupt',
        'secure_storage_read_failed',
        'secure_storage_write_failed',
        'session_operation_cancelled',
        'session_ending',
        'system_vpn_resume_session_invalid',
        'system_vpn_resume_corrupt',
        'system_vpn_resume_storage_failed',
      };
      throw NativeVpnException(
        allowed.contains(error.code) ? error.code : 'native_operation_failed',
      );
    }
  }

  // This allowlist prevents a future dynamic RPC name becoming a log payload.
  String _timingRpcStage(String method) => switch (method) {
    'getState' ||
    'getSystemVpnProtection' ||
    'getDiagnosticMetadata' ||
    'getDiagnosticSnapshot' ||
    'exportDiagnosticReport' ||
    'openVpnSettings' ||
    'disconnectByUser' ||
    'prepareTunnelRequest' ||
    'setAppRequest' ||
    'requestVpnPermission' ||
    'getOrCreateWireGuardPublicKey' ||
    'readWireGuardRegistration' ||
    'rememberWireGuardRegistration' ||
    'renewRevokedWireGuardKey' ||
    'getOrCreateAmneziaPublicKey' ||
    'connectAmneziaWg' ||
    'clearAmneziaIdentity' ||
    'getOrCreateOpenVpnCsr' ||
    'getOpenVpnCertificateStatus' ||
    'deferOpenVpnProfileRequests' ||
    'connectWireGuard' ||
    'cacheWireGuardProfile' ||
    'cacheAmneziaProfile' ||
    'hasCachedProfile' ||
    'readPreparedTarget' ||
    'discardPreparedProfile' ||
    'connectPreparedProfile' ||
    'connectCachedWireGuard' ||
    'connectOpenVpn' ||
    'disconnect' ||
    'markOpenVpnRelease' ||
    'clearOpenVpnIdentity' ||
    'getOpenVpnRevocation' ||
    'cleanRevokedOpenVpnIdentity' ||
    'clearAccountIdentity' ||
    'setNotificationLocale' ||
    'storageReadSession' ||
    'storageReadSessionBinding' ||
    'storageWritePendingSession' ||
    'storageWriteAccountSession' ||
    'storageReadGuestCredential' ||
    'storageWriteGuestCredential' ||
    'storageReadPendingGuestCredential' ||
    'storageWritePendingGuestCredential' ||
    'storageClearGuestCredentials' ||
    'storageReadGuestAutoResume' ||
    'storageWriteGuestAutoResume' ||
    'storageReadGuestOnboardingCompleted' ||
    'storageWriteGuestOnboardingCompleted' ||
    'storageReplaceGuestSession' ||
    'sessionUpgrade' ||
    'sessionEnsureFresh' ||
    'sessionLogout' ||
    'storageClearSession' ||
    'storageResetCorruptStore' ||
    'storageReadCurrentDevice' ||
    'storageWriteCurrentDevice' ||
    'storageClearCurrentDevice' ||
    'storageReadAmneziaRelease' ||
    'storageWriteAmneziaRelease' ||
    'storageReadLocationMigration' ||
    'storageWriteLocationMigration' ||
    'storageClearLocationMigration' ||
    'storageReadThemeMode' ||
    'storageWriteThemeMode' ||
    'storageReadReviewPrompt' ||
    'storageWriteReviewPrompt' ||
    'requestInAppReview' ||
    'anotherVpnActive' ||
    'storageReadExcludedApps' ||
    'storageWriteExcludedApps' ||
    'listLaunchableApps' ||
    'getAppIcon' ||
    'storageReadLocale' ||
    'storageWriteLocale' ||
    'storageReadProtocol' ||
    'storageWriteProtocol' ||
    'storageReadLocation' ||
    'storageWriteLocation' ||
    'storageReadAutomaticDiagnostics' ||
    'storageWriteAutomaticDiagnostics' ||
    'storageReadVerificationNeeded' ||
    'storageWriteVerificationNeeded' ||
    'stealthEngine' ||
    'storageImportStealthEntries' ||
    'stealthStatus' ||
    'storageClearStealthEntries' ||
    'networkReachability' => 'rpc.$method',
    _ => 'rpc.other',
  };

  String _stablePlatformCode(String value) =>
      RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(value)
      ? value
      : 'native_operation_failed';
}

/// An account-independent adapter around the same Keystore-backed encrypted
/// native store. Session JSON is only a compact envelope for the token and
/// expiry; it is never written into Flutter preferences or logs.
class NativeSecureStore
    implements
        SecureSessionStore,
        AmneziaIdentityStore,
        PendingAdmissionStore,
        SessionEndCauseStore,
        CorruptStorageRecoveryStore,
        SessionRenewalStore,
        GuestCredentialStore,
        GuestSessionRenewalStore,
        GuestOnboardingStore,
        AppPreferenceStore,
        FavoriteLocationStore,
        DiagnosticPreferenceStore {
  NativeSecureStore(this._store);

  // Marks this version's own unscoped writes for bridges without a binding
  // read. Native code treats the pending slot as opaque; bound payloads keep
  // their exact two-key format.
  static const String _admissionKey = 'admission';
  static const String _registeredAdmission = 'registered';

  final NativeStorageGateway _store;

  NativeGuestStorageGateway get _guestStore {
    final store = _store;
    if (store is! NativeGuestStorageGateway) {
      throw const NativeVpnException('native_bridge_unavailable');
    }
    return store as NativeGuestStorageGateway;
  }

  @override
  Future<String?> readGuestCredential() async =>
      _guestStore.readStoredGuestCredential();

  @override
  Future<void> writeGuestCredential(String credential) async {
    if (!_validGuestCredential(credential)) {
      throw const NativeVpnException('invalid_guest_credential');
    }
    await _guestStore.writeStoredGuestCredential(credential);
  }

  @override
  Future<String?> readPendingGuestCredential() async =>
      _guestStore.readStoredPendingGuestCredential();

  @override
  Future<void> writePendingGuestCredential(String credential) async {
    if (!_validGuestCredential(credential)) {
      throw const NativeVpnException('invalid_guest_credential');
    }
    await _guestStore.writeStoredPendingGuestCredential(credential);
  }

  @override
  Future<void> clearGuestCredentials() async =>
      _guestStore.clearStoredGuestCredentials();

  @override
  Future<bool> readGuestAutoResume() async {
    final store = _store;
    if (store is! NativeGuestStorageGateway) return false;
    return (store as NativeGuestStorageGateway).readStoredGuestAutoResume();
  }

  @override
  Future<void> writeGuestAutoResume(bool enabled) async =>
      _guestStore.writeStoredGuestAutoResume(enabled);

  @override
  Future<bool> readGuestOnboardingCompleted({required String userId}) async {
    _checkGuestOnboardingUserId(userId);
    final store = _store;
    if (store is! GuestOnboardingStore) return false;
    return (store as GuestOnboardingStore).readGuestOnboardingCompleted(
      userId: userId,
    );
  }

  @override
  Future<void> writeGuestOnboardingCompleted({required String userId}) async {
    _checkGuestOnboardingUserId(userId);
    final store = _store;
    if (store is! GuestOnboardingStore) {
      throw const NativeVpnException('native_bridge_unavailable');
    }
    await (store as GuestOnboardingStore).writeGuestOnboardingCompleted(
      userId: userId,
    );
  }

  @override
  Future<void> replaceGuestSession(
    AuthSession session, {
    required String userId,
  }) async => _guestStore.replaceStoredGuestSession(
    accountId: userId,
    serverTime: session.serverNow,
    payload: jsonEncode(<String, String>{
      'access_token': session.accessToken,
      'expires_at': session.expiresAt.toUtc().toIso8601String(),
    }),
  );

  @override
  Future<Set<String>> readFavoriteLocations() async {
    final store = _store;
    if (store is! FavoriteLocationStore) return const <String>{};
    return (store as FavoriteLocationStore).readFavoriteLocations();
  }

  @override
  Future<void> writeFavoriteLocations(Set<String> locationIds) async {
    final store = _store;
    if (store is! FavoriteLocationStore) {
      throw const NativeVpnException('native_bridge_unavailable');
    }
    await (store as FavoriteLocationStore).writeFavoriteLocations(locationIds);
  }

  @override
  Future<bool> readAutomaticDiagnostics({required String userId}) async {
    final store = _store;
    return store is DiagnosticPreferenceStore
        ? await (store as DiagnosticPreferenceStore).readAutomaticDiagnostics(
            userId: userId,
          )
        : false;
  }

  @override
  Future<void> writeAutomaticDiagnostics(String? userId) async {
    final store = _store;
    if (store is! DiagnosticPreferenceStore) {
      throw const NativeVpnException('native_bridge_unavailable');
    }
    await (store as DiagnosticPreferenceStore).writeAutomaticDiagnostics(
      userId,
    );
  }

  @override
  Future<AuthSession?> readSession() async {
    final String? raw = await _store.readStoredSessionPayload();
    if (raw == null) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return AuthSession.fromJson(decoded);
    } on FormatException {
      // Let the controller own the shared stop/erase transition and its UI.
      throw const NativeVpnException('secure_storage_corrupt');
    }
  }

  @override
  Future<void> writeSession(AuthSession session, {String? userId}) async {
    final Map<String, String> fields = <String, String>{
      'access_token': session.accessToken,
      'expires_at': session.expiresAt.toUtc().toIso8601String(),
    };
    final String encoded = jsonEncode(fields);
    if (userId == null) {
      await _store.writePendingSessionPayload(
        jsonEncode(<String, String>{
          ...fields,
          _admissionKey: _registeredAdmission,
        }),
      );
      return;
    }
    await _store.writeAccountSessionPayload(
      accountId: userId,
      payload: encoded,
      serverTime: session.serverNow,
    );
  }

  @override
  Future<bool> readStoredSessionIsPendingAdmission() async {
    final store = _store;
    if (store is NativeSessionBindingGateway) {
      try {
        final String? binding = await (store as NativeSessionBindingGateway)
            .readStoredSessionBinding();
        return binding == 'pending';
      } on NativeVpnException catch (error) {
        // A bridge without this read falls back to the marker below.
        if (error.code != 'native_bridge_unavailable') rethrow;
      }
    }
    final String? raw = await _store.readStoredSessionPayload();
    if (raw == null) return false;
    try {
      final Object? decoded = jsonDecode(raw);
      return decoded is Map && decoded[_admissionKey] == _registeredAdmission;
    } on FormatException {
      return false;
    }
  }

  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) =>
      _store.clearStoredSession(expired: expired);

  /// The legacy flag keeps an older bridge's behaviour: true unless voluntary.
  /// Both deletion causes are voluntary ends for it.
  @override
  Future<SessionTerminationResult> clearSessionFor(SessionEndCause cause) =>
      _store.clearStoredSession(
        expired: cause == SessionEndCause.expired ||
            cause == SessionEndCause.abandoned,
        cause: cause,
      );

  @override
  bool get supportsCorruptStorageReset =>
      _store is CorruptStorageRecoveryStore &&
      (_store as CorruptStorageRecoveryStore).supportsCorruptStorageReset;

  @override
  Future<SessionTerminationResult> resetCorruptStorage() async {
    if (!supportsCorruptStorageReset) {
      throw const NativeVpnException('native_bridge_unavailable');
    }
    return (_store as CorruptStorageRecoveryStore).resetCorruptStorage();
  }

  NativeSessionRenewalGateway get _renewalGateway {
    final store = _store;
    if (store is! NativeSessionRenewalGateway) {
      throw const NativeVpnException('native_bridge_unavailable');
    }
    return store as NativeSessionRenewalGateway;
  }

  @override
  Future<SessionRenewal> upgradeSession({required String userId}) async =>
      _storedRenewal(await _renewalGateway.sessionUpgrade(accountId: userId));

  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async => _storedRenewal(
    await _renewalGateway.sessionEnsureFresh(
      accountId: userId,
      force: force,
      refusedAccessToken: refusedAccessToken,
    ),
  );

  /// `{logout: queued}`: written durably, sent by native code until the
  /// server answers. `{logout: unsent}`: nothing written.
  @override
  Future<bool> logoutSession({
    String? userId,
    String? accessToken,
    SessionEndCause? deletion,
  }) async {
    final Object? value = await _renewalGateway.sessionLogout(
      accountId: userId,
      accessToken: accessToken,
      deletion: deletion,
    );
    return switch (value is Map ? value['logout'] : null) {
      'queued' => true,
      'unsent' => false,
      _ => throw const NativeVpnException('native_operation_failed'),
    };
  }

  /// `{state, payload}`: the payload is the stored access, in the format of
  /// [readSession]. Anything else is refused, never adopted as a session.
  SessionRenewal _storedRenewal(Object? value) {
    final Object? state = value is Map ? value['state'] : null;
    final Object? payload = value is Map ? value['payload'] : null;
    if ((state == 'renewable' || state == 'classic') && payload is String) {
      try {
        final Object? decoded = jsonDecode(payload);
        if (decoded is Map<String, dynamic>) {
          return SessionRenewal(
            renewable: state == 'renewable',
            session: AuthSession.fromJson(decoded),
          );
        }
      } on FormatException {
        // Refused below.
      }
    }
    throw const NativeVpnException('native_operation_failed');
  }

  @override
  Future<String?> readCurrentDeviceId({required String userId}) =>
      _store.readStoredCurrentDeviceId(accountId: userId);

  @override
  Future<void> writeCurrentDeviceId({
    required String userId,
    required String deviceId,
  }) =>
      _store.writeStoredCurrentDeviceId(accountId: userId, deviceId: deviceId);

  @override
  Future<void> clearCurrentDeviceId({required String userId}) =>
      _store.clearStoredCurrentDeviceId(accountId: userId);

  NativeAmneziaStorageGateway? get _amneziaStore {
    final store = _store;
    return store is NativeAmneziaStorageGateway
        ? store as NativeAmneziaStorageGateway
        : null;
  }

  @override
  Future<bool> readAmneziaRelease({required String userId}) async =>
      await _amneziaStore?.readStoredAmneziaRelease(accountId: userId) ?? false;

  @override
  Future<void> writeAmneziaRelease({
    required String userId,
    required bool pending,
  }) async => _amneziaStore?.writeStoredAmneziaRelease(
    accountId: userId,
    pending: pending,
  );

  @override
  Future<void> writeAmneziaDeviceId({
    required String userId,
    required String deviceId,
    required String publicKey,
  }) =>
      _amneziaStore?.writeStoredAmneziaDeviceId(
        accountId: userId,
        deviceId: deviceId,
        publicKey: publicKey,
      ) ??
      writeCurrentDeviceId(userId: userId, deviceId: deviceId);

  @override
  Future<DeviceLocationMigration?> readLocationMigration({
    required String userId,
    required String deviceId,
  }) async {
    try {
      final String? raw = await _store.readStoredLocationMigration(
        accountId: userId,
        deviceId: deviceId,
      );
      if (raw == null) return null;
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return DeviceLocationMigration.fromJson(
        decoded,
        expectedDeviceId: deviceId,
      );
    } on FormatException {
      throw const CorruptLocationMigration();
    } on NativeVpnException catch (error) {
      if (error.code == 'secure_storage_corrupt') {
        throw const CorruptLocationMigration();
      }
      rethrow;
    }
  }

  @override
  Future<void> writeLocationMigration({
    required String userId,
    required DeviceLocationMigration migration,
  }) => _store.writeStoredLocationMigration(
    accountId: userId,
    deviceId: migration.deviceId,
    payload: jsonEncode(migration.toStorageJson()),
  );

  @override
  Future<void> clearLocationMigration({
    required String userId,
    required String deviceId,
  }) => _store.clearStoredLocationMigration(
    accountId: userId,
    deviceId: deviceId,
  );

  @override
  Future<String?> readThemeMode() => _store.readStoredThemeMode();

  @override
  Future<void> writeThemeMode(String value) =>
      _store.writeStoredThemeMode(value);

  @override
  Future<String?> readLocale() => _store.readStoredLocale();

  @override
  Future<void> writeLocale(String? languageCode) =>
      _store.writeStoredLocale(languageCode);

  @override
  Future<String?> readSelectedProtocol() => _store.readStoredProtocol();

  @override
  Future<void> writeSelectedProtocol(String value) =>
      _store.writeStoredProtocol(value);

  @override
  Future<String?> readSelectedLocation() => _store.readStoredLocation();

  @override
  Future<void> writeSelectedLocation(String value) =>
      _store.writeStoredLocation(value);

  @override
  Future<bool?> readVerificationNeeded({required String userId}) =>
      _store.readStoredVerificationNeeded(accountId: userId);

  @override
  Future<void> writeVerificationNeeded({
    required String userId,
    required bool value,
  }) => _store.writeStoredVerificationNeeded(accountId: userId, value: value);
}

void _checkGuestOnboardingUserId(String value) {
  if (RegExp(r'^[A-Za-z0-9._-]{1,128}$').stringMatch(value) != value) {
    throw const NativeVpnException('invalid_account_id');
  }
}

bool _validGuestCredential(String value) {
  if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value)) return false;
  try {
    final bytes = base64Url.decode('$value=');
    return bytes.length == 32 &&
        base64Url.encode(bytes).replaceAll('=', '') == value;
  } on FormatException {
    return false;
  }
}
