// Stealth mode, API contract v1 (stealth-api.md): WireGuard stays the
// engine, the native Xray envelope carries its packets to a stealth entry.
// Flutter reads only metadata. The entries' bearer values (uuid, short_id,
// REALITY public key, XHTTP path) stay in the raw response body, handed
// unchanged to native code, which checks it again and keeps it encrypted.

import 'dart:io';

import 'network_configuration.dart';

/// The transports this client knows, in the order an entry lists them. The
/// API never hands out a transport the request did not name.
const List<String> stealthKnownTransports = <String>[
  'vless-reality-raw',
  'vless-reality-xhttp',
];

/// A transport name as the API writes one (`^[a-z0-9][a-z0-9-]{0,39}$`).
final RegExp _transportName = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');

final RegExp _identifier = RegExp(r'^[A-Za-z0-9_-]{3,128}$');

/// A version of the Xray engine: three numbers of 1 to 3 digits, compared
/// number by number (26.11.10 is newer than 26.11.9).
class StealthEngineVersion implements Comparable<StealthEngineVersion> {
  const StealthEngineVersion._(this.major, this.minor, this.patch);

  static final RegExp _form = RegExp(
    r'^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$',
  );

  /// Null for anything that is not of that form.
  static StealthEngineVersion? tryParse(Object? value) {
    if (value is! String) return null;
    final RegExpMatch? match = _form.firstMatch(value);
    if (match == null) return null;
    return StealthEngineVersion._(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    );
  }

  final int major;
  final int minor;
  final int patch;

  @override
  int compareTo(StealthEngineVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool isAtLeast(StealthEngineVersion minimum) => compareTo(minimum) >= 0;

  @override
  bool operator ==(Object other) =>
      other is StealthEngineVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

/// `GET /v1/me/stealth`: whether the mode is offered to this account.
class StealthAvailability {
  const StealthAvailability.unavailable()
    : available = false,
      locationIds = const <String>[],
      transports = const <String>[],
      engineMinVersion = null;

  const StealthAvailability._({
    required this.locationIds,
    required this.transports,
    required StealthEngineVersion this.engineMinVersion,
  }) : available = true;

  /// `{"available":false}` has exactly that one member. An offered mode names
  /// its locations, its transports and the `xray-core` minimum version.
  factory StealthAvailability.fromJson(Map<String, dynamic> json) {
    final Object? available = json['available'];
    if (available == false) {
      if (json.length != 1) throw const FormatException('invalid_stealth');
      return const StealthAvailability.unavailable();
    }
    if (available != true) throw const FormatException('invalid_stealth');
    final Object? locations = json['location_ids'];
    final Object? transports = json['transports'];
    final Object? engine = json['engine'];
    if (locations is! List ||
        !locations.every(
          (Object? item) => item is String && _identifier.hasMatch(item),
        ) ||
        locations.toSet().length != locations.length ||
        transports is! List ||
        !transports.every(
          (Object? item) => item is String && _transportName.hasMatch(item),
        ) ||
        transports.toSet().length != transports.length ||
        engine is! Map<String, dynamic> ||
        engine['name'] != 'xray-core') {
      throw const FormatException('invalid_stealth');
    }
    final StealthEngineVersion? minimum = StealthEngineVersion.tryParse(
      engine['min_version'],
    );
    if (minimum == null) throw const FormatException('invalid_stealth');
    return StealthAvailability._(
      locationIds: List<String>.unmodifiable(locations.cast<String>()),
      transports: List<String>.unmodifiable(transports.cast<String>()),
      engineMinVersion: minimum,
    );
  }

  final bool available;

  /// Catalogue locations with an entry for this account and open to a new
  /// enrolment now. Only a hint: for an enrolled device, the entries request
  /// decides.
  final List<String> locationIds;

  /// What the available entries offer, known to this client or not.
  final List<String> transports;

  /// Null when the mode is not offered.
  final StealthEngineVersion? engineMinVersion;

  /// Whether an engine of [version] may ask for entries: the mode is offered
  /// and the version is not below its minimum.
  bool acceptsEngine(StealthEngineVersion version) =>
      available && version.isAtLeast(engineMinVersion!);

  @override
  String toString() =>
      'StealthAvailability(available: $available, '
      'locations: ${locationIds.length}, transports: $transports, '
      'engineMinVersion: $engineMinVersion)';
}

/// `POST /v1/devices/{id}/stealth`: the device's entries, checked against
/// the contract. [payload] is the raw body, the only copy of the bearer
/// values on the Flutter side: pass it to native code
/// (`storageImportStealthEntries`) and drop it. Everything else is
/// metadata.
class StealthEntries {
  const StealthEntries._({
    required this.deviceId,
    required this.payload,
    required this.entryCount,
    required this.transports,
    required this.refreshAfter,
    required this.validUntil,
  });

  /// Checks [payload], the body the API answered, and keeps it unchanged.
  factory StealthEntries.parse(String payload, Map<String, dynamic> json) {
    final Object? deviceId = json['device_id'];
    final Object? wireguard = json['wireguard'];
    final Object? entries = json['entries'];
    final Object? policy = json['policy'];
    if (deviceId is! String ||
        !_identifier.hasMatch(deviceId) ||
        wireguard is! Map<String, dynamic> ||
        !_isInt(wireguard['persistent_keepalive'], 1, 65535) ||
        entries is! List ||
        entries.isEmpty ||
        entries.length > 3 ||
        policy is! Map<String, dynamic> ||
        !_isInt(policy['max_parallel_connections'], 1, 3) ||
        policy['order'] != 'as_listed') {
      throw const FormatException('invalid_stealth_entries');
    }
    final DateTime refreshAfter = _instant(json['refresh_after']);
    final DateTime validUntil = _instant(json['valid_until']);
    if (refreshAfter.isAfter(validUntil)) {
      throw const FormatException('invalid_stealth_entries');
    }
    final Set<String> entryIds = <String>{};
    final Set<String> offered = <String>{};
    var usable = 0;
    for (final Object? entry in entries) {
      final Set<String> known = _entryTransports(entry);
      if (!entryIds.add(
        (entry as Map<String, dynamic>)['entry_id'] as String,
      )) {
        throw const FormatException('invalid_stealth_entries');
      }
      // An entry without any known transport is skipped, as native code does.
      if (known.isEmpty) continue;
      usable++;
      offered.addAll(known);
    }
    if (usable == 0) throw const FormatException('invalid_stealth_entries');
    return StealthEntries._(
      deviceId: deviceId,
      payload: payload,
      entryCount: usable,
      transports: List<String>.unmodifiable(
        stealthKnownTransports.where(offered.contains),
      ),
      refreshAfter: refreshAfter,
      validUntil: validUntil,
    );
  }

  final String deviceId;

  /// The raw response body. Never logged, stored or shown by Flutter.
  final String payload;

  /// Entries with at least one transport this client knows.
  final int entryCount;

  /// The known transports the entries offer, in the contract's order.
  final List<String> transports;

  /// After it, ask again (through the tunnel when connected).
  final DateTime refreshAfter;

  /// After it, the entries are never tried again.
  final DateTime validUntil;

  @override
  String toString() =>
      'StealthEntries(entries: $entryCount, transports: $transports, '
      'redacted: true)';
}

/// The known transports of one entry; a [FormatException] for anything
/// that breaks the contract, a well-formed unknown transport aside.
Set<String> _entryTransports(Object? entry) {
  if (entry is! Map<String, dynamic>) _invalidEntries();
  final Object? entryId = entry['entry_id'];
  final Object? address = entry['address'];
  final Object? addressIpv6 = entry['address_ipv6'];
  final Object? transports = entry['transports'];
  if (entryId is! String ||
      !_identifier.hasMatch(entryId) ||
      address is! String ||
      !VpnNetworkConfiguration.isCanonicalIpv4Address(address) ||
      (entry.containsKey('address_ipv6') && !_isIpv6Address(addressIpv6)) ||
      !_isInt(entry['port'], 1, 65535) ||
      transports is! List ||
      transports.isEmpty) {
    _invalidEntries();
  }
  final Set<String> types = <String>{};
  final Set<String> known = <String>{};
  for (final Object? transport in transports) {
    if (transport is! Map<String, dynamic>) _invalidEntries();
    final Object? type = transport['type'];
    if (type is! String || !_transportName.hasMatch(type) || !types.add(type)) {
      _invalidEntries();
    }
    if (!stealthKnownTransports.contains(type)) continue;
    _checkKnownTransport(type, transport);
    known.add(type);
  }
  return known;
}

void _checkKnownTransport(String type, Map<String, dynamic> transport) {
  final bool xhttp = type == 'vless-reality-xhttp';
  final Object? path = transport['path'];
  if (!_isUuid(transport['uuid']) ||
      !_isServerName(transport['server_name']) ||
      !_isRealityPublicKey(transport['public_key']) ||
      !_isShortId(transport['short_id']) ||
      transport['fingerprint'] != 'chrome' ||
      (xhttp
          ? path is! String ||
                !RegExp(r'^/[A-Za-z0-9/_-]{1,64}$').hasMatch(path) ||
                transport['mode'] != 'auto'
          : transport.containsKey('path') || transport.containsKey('mode'))) {
    _invalidEntries();
  }
}

Never _invalidEntries() =>
    throw const FormatException('invalid_stealth_entries');

bool _isInt(Object? value, int minimum, int maximum) =>
    value is int && value >= minimum && value <= maximum;

/// RFC 3339, in UTC, to the second, as the API writes it.
DateTime _instant(Object? value) {
  if (value is! String ||
      !RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$').hasMatch(value)) {
    _invalidEntries();
  }
  final DateTime? parsed = DateTime.tryParse(value);
  if (parsed == null) _invalidEntries();
  return parsed.toUtc();
}

bool _isIpv6Address(Object? value) {
  if (value is! String ||
      value.length > 45 ||
      value.contains('%') ||
      value.contains('/')) {
    return false;
  }
  return InternetAddress.tryParse(value)?.type == InternetAddressType.IPv6;
}

/// Canonical lowercase form (8-4-4-4-12), never the nil UUID.
bool _isUuid(Object? value) =>
    value is String &&
    RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    ).hasMatch(value) &&
    value != '00000000-0000-0000-0000-000000000000';

/// A lowercase domain name of 4 to 253 characters and two labels at least,
/// never an address nor an all-digit name.
bool _isServerName(Object? value) =>
    value is String &&
    value.length >= 4 &&
    value.length <= 253 &&
    RegExp(
      r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+'
      r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$',
    ).hasMatch(value) &&
    !RegExp(r'^[0-9.]+$').hasMatch(value);

/// The 43 base64url characters Xray prints, 32 bytes once decoded.
bool _isRealityPublicKey(Object? value) =>
    value is String &&
    RegExp(r'^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$').hasMatch(value);

/// 0 to 16 lowercase hexadecimal digits, an even number of them.
bool _isShortId(Object? value) =>
    value is String &&
    value.length.isEven &&
    RegExp(r'^[0-9a-f]{0,16}$').hasMatch(value);

/// `GET /v1/me/stealth` and `POST /v1/devices/{id}/stealth`, with the
/// session's access token. Optional: an API without it never offers the
/// mode.
abstract interface class StealthApiRepository {
  Future<StealthAvailability> stealthAvailability(String token);

  /// [transports]: what this client can use, 1 to 8 well-formed names
  /// without duplicate. [engineVersion]: the linked engine's version.
  Future<StealthEntries> stealthEntries({
    required String token,
    required String deviceId,
    required List<String> transports,
    required StealthEngineVersion engineVersion,
  });
}

/// The `transport` of a WireGuard connection request: the user's choice,
/// never the transport that won.
enum WireGuardTransport {
  direct('direct'),
  stealth('stealth'),
  auto('auto');

  const WireGuardTransport(this.wireValue);

  final String wireValue;
}

/// What native code sees of the physical networks (`NOT_VPN` only), for
/// the offline and unreachable API messages.
enum NetworkReachability {
  offline('offline'),
  captive('captive'),
  unvalidated('unvalidated'),
  online('online'),

  /// Android 11 fallback without access to the capabilities.
  unknown('unknown');

  const NetworkReachability(this.wireValue);

  final String wireValue;

  /// Any other answer is [unknown].
  static NetworkReachability fromWire(Object? value) =>
      NetworkReachability.values.firstWhere(
        (NetworkReachability item) => item.wireValue == value,
        orElse: () => NetworkReachability.unknown,
      );
}

/// The engine linked in this build (a build constant on the native side).
class StealthEngineStatus {
  const StealthEngineStatus.unavailable() : version = null;

  const StealthEngineStatus._(StealthEngineVersion this.version);

  /// `{"available": bool, "version": "26.11.9" | null}`; a
  /// [FormatException] for any other shape.
  factory StealthEngineStatus.fromWire(Object? value) {
    if (value is! Map) throw const FormatException('invalid_stealth_engine');
    final Object? available = value['available'];
    final Object? version = value['version'];
    if (available == false && version == null) {
      return const StealthEngineStatus.unavailable();
    }
    final StealthEngineVersion? parsed = StealthEngineVersion.tryParse(version);
    if (available != true || parsed == null) {
      throw const FormatException('invalid_stealth_engine');
    }
    return StealthEngineStatus._(parsed);
  }

  /// Null when this build has no engine.
  final StealthEngineVersion? version;

  bool get available => version != null;

  @override
  String toString() => 'StealthEngineStatus(version: $version)';
}

/// What native code says of the device's cached entries: metadata only.
class StealthCacheStatus {
  const StealthCacheStatus({
    required this.refreshAfter,
    required this.validUntil,
    required this.fingerprint,
    this.locationId,
    this.destination,
  });

  /// The answer of `storageImportStealthEntries` (3 members, no location) or
  /// of `stealthStatus` (exactly 5: with the location and the destination
  /// the entries serve); a [FormatException] for any other shape, a member
  /// that could carry an entry's secret included.
  factory StealthCacheStatus.fromWire(
    Object? value, {
    required bool withLocation,
  }) {
    if (value is! Map) throw const FormatException('invalid_stealth_cache');
    final Object? refreshAfter = value['refresh_after'];
    final Object? validUntil = value['valid_until'];
    final Object? fingerprint = value['fingerprint'];
    final Object? locationId = value['location_id'];
    final Object? destination = value['destination'];
    if (value.length != (withLocation ? 5 : 3) ||
        refreshAfter is! int ||
        validUntil is! int ||
        refreshAfter <= 0 ||
        refreshAfter > validUntil ||
        fingerprint is! String ||
        !RegExp(r'^[0-9a-f]{16}$').hasMatch(fingerprint) ||
        (withLocation &&
            (locationId is! String ||
                !_identifier.hasMatch(locationId) ||
                destination is! String ||
                !isStealthDestination(destination)))) {
      throw const FormatException('invalid_stealth_cache');
    }
    return StealthCacheStatus(
      refreshAfter: DateTime.fromMillisecondsSinceEpoch(
        refreshAfter,
        isUtc: true,
      ),
      validUntil: DateTime.fromMillisecondsSinceEpoch(validUntil, isUtc: true),
      fingerprint: fingerprint,
      locationId: withLocation ? locationId as String : null,
      destination: withLocation ? destination as String : null,
    );
  }

  /// A node's WireGuard endpoint as the entries serve it: a canonical IPv4
  /// address and port 51820 (`IPv4:51820`), as native code checks it.
  static bool isStealthDestination(String value) {
    const String port = ':51820';
    return value.endsWith(port) &&
        VpnNetworkConfiguration.isCanonicalIpv4Address(
          value.substring(0, value.length - port.length),
        );
  }

  final DateTime refreshAfter;
  final DateTime validUntil;

  /// Native digest of the entries and their credentials: equal fingerprints
  /// mean the API handed out the same entries again.
  final String fingerprint;

  /// The location the entries were stored for (`stealthStatus` only).
  final String? locationId;

  /// The WireGuard endpoint (`IPv4:51820`) the entries were stored for
  /// (`stealthStatus` only). Not a secret: the node's public address.
  final String? destination;

  bool usableAt(DateTime now) => now.isBefore(validUntil);

  bool refreshDueAt(DateTime now) => !now.isBefore(refreshAfter);

  @override
  String toString() =>
      'StealthCacheStatus(locationId: $locationId, '
      'destination: $destination, '
      'validUntil: ${validUntil.toIso8601String()})';
}
