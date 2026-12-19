import 'dart:convert';

final String serverKey = base64Encode(List<int>.filled(32, 13));
final String headerKey = base64Encode(List<int>.filled(32, 29));

Map<String, dynamic> awgParameters() => <String, dynamic>{
  for (var i = 1; i <= 4; i++) 'S$i': 16,
  for (var i = 1; i <= 4; i++) 'H$i': '$i',
  'HeaderProtectionKey': headerKey,
  'RandomTrailers': true,
  'DisableCookies': false,
};

Map<String, dynamic> activatingProfile() => <String, dynamic>{
  'schema_version': 1,
  'protocol': 'amneziawg',
  'protocol_version': '3.1',
  'device_id': 'dev-test-01',
  'location_id': 'test-01',
  'state': 'activating',
};

Map<String, dynamic> readyProfile({bool dual = false}) => <String, dynamic>{
  ...activatingProfile(),
  'state': 'ready',
  'endpoint': '192.0.2.10:51821',
  'server_public_key': serverKey,
  'ip_families': ['ipv4', if (dual) 'ipv6'],
  'addresses': ['10.240.0.2/32', if (dual) 'fd0d:295d:995b:1234::2/128'],
  'allowed_ips': ['0.0.0.0/0', if (dual) '::/0'],
  'dns': ['10.240.0.1'],
  'mtu': 1280,
  'persistent_keepalive_seconds': 25,
  'parameters': awgParameters(),
};
