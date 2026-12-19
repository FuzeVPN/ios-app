import 'dart:convert';

import 'models.dart';

/// A separate capability so existing repositories never have to synthesize
/// an AmneziaWG profile. Both protocols share a logical device and its quota.
abstract interface class AmneziaApiRepository {
  Future<AmneziaProfile> createAmneziaDevice({
    required String token,
    required String name,
    required String locationId,
    required String publicKey,
    bool requestIpv6 = false,
  });

  Future<AmneziaProfile> attachAmneziaProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  });

  Future<AmneziaProfile> getAmneziaProfile({
    required String token,
    required String deviceId,
  });

  Future<void> revokeAmneziaProfile({
    required String token,
    required String deviceId,
  });

  Future<DeviceConfiguration> attachWireGuardProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  });
}

/// A profile in flight between the authenticated API and the native gateway.
/// Only the gateway may persist the ready payload, which contains a node key.
final class AmneziaProfile {
  const AmneziaProfile._({
    required this.deviceId,
    required this.locationId,
    required this.retryAfterSeconds,
    this.dualStack = false,
    this._payload,
  });

  final String deviceId;
  final String locationId;
  final int? retryAfterSeconds;
  final bool dualStack;
  final Map<String, Object>? _payload;

  bool get isReady => _payload != null;
  String get state => isReady ? 'ready' : 'activating';

  static const _identity = {
    'schema_version',
    'protocol',
    'protocol_version',
    'device_id',
    'location_id',
    'state',
  };

  static const _ready = {
    ..._identity,
    'endpoint',
    'server_public_key',
    'ip_families',
    'addresses',
    'allowed_ips',
    'dns',
    'mtu',
    'persistent_keepalive_seconds',
    'parameters',
  };

  // Closed set for FuzeVPN schema 1. Never forward a new engine setting
  // or accept a value whose type differs from the one on the wire.
  static const _settings = <String, Object>{
    'S1': 16,
    'S2': 16,
    'S3': 16,
    'S4': 16,
    'H1': '1',
    'H2': '2',
    'H3': '3',
    'H4': '4',
    'RandomTrailers': true,
    'DisableCookies': false,
  };

  factory AmneziaProfile.fromJson(
    Map<String, dynamic> json, {
    int? retryAfterSeconds,
  }) {
    final deviceId = json['device_id'];
    final locationId = json['location_id'];
    final ready = json['state'] == 'ready';
    final fields = ready ? _ready : _identity;
    if (json.keys.length != fields.length ||
        !json.keys.every(fields.contains) ||
        json['schema_version'] is! int ||
        json['schema_version'] != 1 ||
        json['protocol'] != VpnProtocol.amneziaWg.apiValue ||
        json['protocol_version'] != amneziaProtocolVersion ||
        deviceId is! String ||
        !isVpnIdentifier(deviceId) ||
        locationId is! String ||
        !isVpnIdentifier(locationId) ||
        (!ready && json['state'] != 'activating')) {
      _invalid();
    }
    if (!ready) {
      return AmneziaProfile._(
        deviceId: deviceId,
        locationId: locationId,
        retryAfterSeconds: retryAfterSeconds,
      );
    }

    final endpoint = json['endpoint'];
    final serverKey = json['server_public_key'];
    final addresses = json['addresses'];
    final dns = json['dns'];
    final settings = json['parameters'];
    if (endpoint is! String ||
        !endpoint.endsWith(':51821') ||
        !_unicast(endpoint.substring(0, endpoint.length - 6)) ||
        serverKey is! String ||
        !validKey(serverKey) ||
        addresses is! List ||
        addresses.isEmpty ||
        addresses.length > 2 ||
        dns is! List ||
        dns.isEmpty ||
        dns.length > 8 ||
        !dns.every((ip) => ip is String && _unicast(ip)) ||
        json['mtu'] is! int ||
        json['mtu'] != 1280 ||
        json['persistent_keepalive_seconds'] is! int ||
        json['persistent_keepalive_seconds'] != 25 ||
        settings is! Map ||
        settings.length != _settings.length + 1 ||
        !_settings.entries.every((e) {
          final value = settings[e.key];
          return value == e.value && (e.value is! int || value is int);
        })) {
      _invalid();
    }
    final headerKey = settings['HeaderProtectionKey'];
    if (headerKey is! String || !validKey(headerKey)) _invalid();

    // This profile omits the legacy singular address. Normalize it only
    // inside the existing network validator, never on the native wire.
    final v4 = addresses.whereType<String>().where((s) => !s.contains(':'));
    if (v4.length != 1) _invalid();
    final network = VpnNetworkConfiguration.fromJson({
      ...json,
      'address': v4.single,
    });
    final octets = network.addresses.first.split('.');
    final second = int.parse(octets[1]);
    if (!(octets[0] == '10' ||
        (octets[0] == '172' && second >= 16 && second <= 31) ||
        (octets[0] == '192' && second == 168))) {
      _invalid();
    }

    return AmneziaProfile._(
      deviceId: deviceId,
      locationId: locationId,
      retryAfterSeconds: retryAfterSeconds,
      dualStack: network.dualStack,
      payload: Map<String, Object>.unmodifiable({
        'schema_version': 1,
        'protocol': VpnProtocol.amneziaWg.apiValue,
        'protocol_version': amneziaProtocolVersion,
        'device_id': deviceId,
        'location_id': locationId,
        'state': 'ready',
        'endpoint': endpoint,
        'server_public_key': serverKey,
        ...network.toWire(),
        'dns': List<String>.unmodifiable(dns),
        'mtu': 1280,
        'persistent_keepalive_seconds': 25,
        'parameters': Map<String, Object>.unmodifiable({
          ..._settings,
          'HeaderProtectionKey': headerKey,
        }),
      }),
    );
  }

  /// Send only a validated configuration to the native gateway.
  Map<String, Object> toWire() =>
      _payload ?? (throw StateError('AmneziaWG profile still activating'));

  static bool _unicast(String ip) {
    if (!VpnNetworkConfiguration.isCanonicalIpv4Address(ip)) return false;
    final first = int.parse(ip.split('.').first);
    return first > 0 && first != 127 && first < 224;
  }

  /// Only canonical standard base64 is accepted. A decode error with a
  /// source string must never escape the parser.
  static bool validKey(String key) {
    if (key.length != 44 || !key.endsWith('=')) return false;
    try {
      final bytes = base64Decode(key);
      return bytes.length == 32 &&
          bytes.any((value) => value != 0) &&
          base64Encode(bytes) == key;
    } on FormatException {
      return false;
    }
  }

  static Never _invalid() =>
      throw const FormatException('Profil AmneziaWG invalide.');

  @override
  String toString() => 'AmneziaProfile(state: $state, redacted: true)';
}
