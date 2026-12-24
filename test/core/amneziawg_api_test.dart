import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

import 'amneziawg_fixtures.dart';

const _device = 'dev-test-01';
const _profile = '/v1/devices/$_device/profiles/amneziawg';
const _token = 'session-test';
final _publicKey = base64Encode(List<int>.filled(32, 7));

class _Transport extends ApiHttpTransport {
  final requests = <ApiHttpRequest>[];
  late ApiHttpResponse response;

  void reply(
    int status, [
    Map<String, dynamic>? json,
    Map<String, String> headers = const {},
  ]) {
    response = ApiHttpResponse(
      statusCode: status,
      body: json == null ? '' : jsonEncode(json),
      headers: {'cache-control': 'no-store', ...headers},
    );
  }

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    return response;
  }

  void check(String method, String path, [Map<String, Object>? body]) {
    final request = requests.single;
    expect(request.method, method);
    expect(request.uri.path, path);
    expect(request.uri.hasQuery, isFalse);
    expect(request.headers['authorization'], 'Bearer $_token');
    expect(request.headers['cache-control'], 'no-store');
    expect(request.body == null ? null : jsonDecode(request.body!), body);
    requests.clear();
  }
}

void main() {
  group('AmneziaWG API', _apiTests);
}

void _apiTests() {
  late _Transport http;
  late ApiClient api;
  setUp(() {
    http = _Transport();
    api = ApiClient(transport: http);
  });

  Future<AmneziaProfile> create() => api.createAmneziaDevice(
    token: _token,
    name: 'Android',
    locationId: 'test-01',
    publicKey: _publicKey,
    requestIpv6: true,
  );

  Future<AmneziaProfile> read() =>
      api.getAmneziaProfile(token: _token, deviceId: _device);

  test('création et répétition renvoient le même profil double pile', () async {
    for (final status in [201, 200]) {
      http.reply(status, readyProfile(dual: true));
      expect((await create()).dualStack, isTrue);
      http.check('POST', '/v1/devices', {
        'name': 'Android',
        'location_id': 'test-01',
        'protocol': 'amneziawg',
        'protocol_version': '3.1',
        'public_key': _publicKey,
        'ip_families': ['ipv4', 'ipv6'],
      });
    }
  });

  test('rattachement, attente puis lecture sans renvoyer la clé', () async {
    http.reply(202, activatingProfile(), {
      'Location': _profile,
      'Retry-After': '2',
    });
    final pending = await api.attachAmneziaProfile(
      token: _token,
      deviceId: _device,
      publicKey: _publicKey,
    );
    expect(pending.isReady, isFalse);
    expect(pending.retryAfterSeconds, 2);
    http.check('POST', _profile, {
      'protocol_version': '3.1',
      'public_key': _publicKey,
      'ip_families': ['ipv4'],
    });
    http.reply(200, activatingProfile());
    expect((await read()).isReady, isFalse);
    http.check('GET', _profile);
    http.reply(200, readyProfile());
    expect((await read()).isReady, isTrue);
    http.check('GET', _profile);
  });

  test('la révocation cible ce seul profil', () async {
    http.reply(204);
    await api.revokeAmneziaProfile(token: _token, deviceId: _device);
    http.check('DELETE', _profile);
  });

  test('rattachement WireGuard sur le même appareil logique', () async {
    final wireGuard = {
      'device_id': _device,
      'address': '10.20.0.2/32',
      'dns': ['10.20.0.1'],
      'server_public_key': serverKey,
      'endpoint': '192.0.2.9:51820',
      'allowed_ips': ['0.0.0.0/0'],
    };
    Future<DeviceConfiguration> attach() => api.attachWireGuardProfile(
      token: _token,
      deviceId: _device,
      publicKey: _publicKey,
    );
    // Sans familles, l'API garde celles de l'appareil.
    for (final status in [200, 201]) {
      http.reply(status, wireGuard);
      expect((await attach()).deviceId, _device);
      http.check('POST', '/v1/devices/$_device/profiles/wireguard', {
        'public_key': _publicKey,
      });
    }
    // Les nommer lui retire son IPv6.
    http.reply(200, wireGuard);
    await api.attachIpv4WireGuardProfile(
      token: _token,
      deviceId: _device,
      publicKey: _publicKey,
    );
    http.check('POST', '/v1/devices/$_device/profiles/wireguard', {
      'public_key': _publicKey,
      'ip_families': ['ipv4'],
    });
    http.reply(201, wireGuard);
    await api.registerIpv4Device(
      token: _token,
      name: 'iPhone',
      publicKey: _publicKey,
      locationId: 'paris-01',
    );
    http.check('POST', '/v1/devices', {
      'name': 'iPhone',
      'public_key': _publicKey,
      'location_id': 'paris-01',
      'ip_families': ['ipv4'],
    });
    http.reply(200, {...wireGuard, 'device_id': 'other-device'});
    await expectLater(attach(), throwsA(isA<ApiProtocolException>()));
  });

  test('identifiant et clé invalides rejetés avant tout envoi', () async {
    await expectLater(
      api.revokeAmneziaProfile(token: _token, deviceId: '../other'),
      throwsA(isA<ApiProtocolException>()),
    );
    await expectLater(
      api.attachAmneziaProfile(
        token: _token,
        deviceId: _device,
        publicKey: 'invalid',
      ),
      throwsA(isA<ApiProtocolException>()),
    );
    expect(http.requests, isEmpty);
  });

  test('refus des réponses incohérentes et des redirections', () async {
    final invalid = throwsA(isA<ApiProtocolException>());
    http.reply(200, readyProfile(), {'cache-control': 'public'});
    await expectLater(read(), invalid);
    http.reply(200, readyProfile()..['device_id'] = 'other-device');
    await expectLater(read(), invalid);
    http.reply(202, activatingProfile(), {'location': 'https://other.invalid'});
    await expectLater(create(), invalid);
    http.reply(201, activatingProfile());
    await expectLater(create(), invalid);
    http.reply(202, readyProfile(dual: true));
    await expectLater(create(), invalid);
    http.reply(201, readyProfile(dual: true)..['location_id'] = 'test-02');
    await expectLater(create(), invalid);
    http.reply(201, readyProfile());
    await expectLater(create(), invalid);
    expect(http.requests, hasLength(7));
  });

  test('conservation des codes et délais sans réessai implicite', () async {
    for (final (status, error, retry) in [
      (409, 'amneziawg_ipv6_profile_locked', null),
      (429, 'rate_limited', 8),
      (503, 'node_unavailable', 2),
    ]) {
      http.reply(
        status,
        {'error': error},
        {if (retry != null) 'retry-after': '$retry'},
      );
      await expectLater(
        create(),
        throwsA(
          isA<ApiException>()
              .having((e) => e.code, 'code', error)
              .having((e) => e.retryAfterSeconds, 'Retry-After', retry),
        ),
      );
    }
    expect(http.requests, hasLength(3));
  });

  test('référence de support disponible uniquement hors des traces', () async {
    http.reply(500, {
      'error': 'internal_error',
      'request_id': 'req-test-01',
      'message': _token,
    });
    await expectLater(
      read(),
      throwsA(
        isA<ApiException>()
            .having((e) => e.requestId, 'request_id', 'req-test-01')
            .having(
              (e) => e.toString(),
              'diagnostic',
              isNot(anyOf(contains('req-test-01'), contains(_token))),
            ),
      ),
    );
  });
}
