import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

const Map<String, Object?> _london = <String, Object?>{
  'node_id': 'london-01',
  'display_name': 'Londres',
  'city': 'London',
  'country_code': 'GB',
};
const Map<String, Object?> _philadelphia = <String, Object?>{
  'node_id': 'philadelphia-01',
  'display_name': 'Philadelphie',
  'city': 'Philadelphia',
  'country_code': 'US',
};

/// The example of the contract.
Map<String, Object?> _answer([Map<String, Object?> changes = const {}]) =>
    <String, Object?>{
      'available': true,
      'eligible': true,
      'dns_servers': <String>['51.15.0.10', '51.15.0.11'],
      'ip': '81.2.69.160',
      'ip_registered_at': '2026-11-30T10:00:00Z',
      'current_ip': '81.2.69.160',
      'current_ip_family': 'ipv4',
      'current_ip_matches': true,
      'changes_left': 2,
      'next_change_at': null,
      'choice': 'default',
      'effective_node': _london,
      'fallback': false,
      'default_node': _london,
      'nodes': <Object?>[_london, _philadelphia],
      'services': <Object?>[
        <String, Object?>{'name': 'Netflix'},
        <String, Object?>{'name': 'BBC iPlayer'},
      ],
      'last_used_at': '2026-11-30T20:15:00Z',
      ...changes,
    };

class _Transport extends ApiHttpTransport {
  int statusCode = 200;
  Object response = _answer();
  Map<String, String> headers = <String, String>{'cache-control': 'no-store'};
  final List<ApiHttpRequest> requests = <ApiHttpRequest>[];

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest value) async {
    requests.add(value);
    return ApiHttpResponse(
      statusCode: statusCode,
      headers: headers,
      body: jsonEncode(response),
    );
  }
}

void main() {
  late _Transport transport;
  late ApiClient client;

  const SmartDnsNode london = SmartDnsNode(
    id: 'london-01',
    displayName: 'Londres',
    countryCode: 'GB',
  );
  const SmartDnsNode philadelphia = SmartDnsNode(
    id: 'philadelphia-01',
    displayName: 'Philadelphie',
    countryCode: 'US',
  );

  setUp(() {
    transport = _Transport();
    client = ApiClient(transport: transport);
  });

  tearDown(() => client.close());

  test('reads the account state with the session token', () async {
    final SmartDnsStatus status = await client.smartDns('session-token');

    expect(
      status,
      SmartDnsStatus(
        available: true,
        eligible: true,
        dnsServers: const <String>['51.15.0.10', '51.15.0.11'],
        ip: '81.2.69.160',
        currentIp: '81.2.69.160',
        changesLeft: 2,
        effectiveNode: london,
        defaultNode: london,
        nodes: const <SmartDnsNode>[london, philadelphia],
        services: const <String>['Netflix', 'BBC iPlayer'],
      ),
    );
    expect(status.currentIpMatches, isTrue);
    final ApiHttpRequest request = transport.requests.single;
    expect(request.method, 'GET');
    expect(request.uri.path, '/v1/me/smartdns');
    expect(request.uri.query, isEmpty);
    expect(request.headers['authorization'], 'Bearer session-token');
    expect(request.body, isNull);
    expect(request.ipv4Only, isTrue);
  });

  test('reads the address of a request that left elsewhere', () async {
    transport.response = _answer(const <String, Object?>{
      'current_ip': '81.2.69.161',
      'current_ip_matches': false,
      'changes_left': 0,
      'next_change_at': '2026-12-01T10:00:00Z',
    });
    SmartDnsStatus status = await client.smartDns('session-token');
    expect(status.currentIp, '81.2.69.161');
    expect(status.currentIpIsIpv6, isFalse);
    expect(status.currentIpMatches, isFalse);
    expect(status.changesLeft, 0);
    expect(status.nextChangeAt, DateTime.utc(2026, 12, 1, 10));

    // In IPv6, the service gives no address to authorize.
    transport.response = _answer(const <String, Object?>{
      'current_ip': null,
      'current_ip_family': 'ipv6',
      'current_ip_matches': false,
    });
    status = await client.smartDns('session-token');
    expect(status.currentIp, isNull);
    expect(status.currentIpIsIpv6, isTrue);
    expect(status.currentIpMatches, isFalse);

    // An address the service could not establish.
    transport.response = _answer(const <String, Object?>{
      'current_ip': null,
      'current_ip_family': null,
      'current_ip_matches': false,
    });
    status = await client.smartDns('session-token');
    expect(status.currentIp, isNull);
    expect(status.currentIpIsIpv6, isFalse);
  });

  test('authorizes the address of the request with the exact body of the '
      'contract, in IPv4', () async {
    final SmartDnsStatus status = await client.authorizeSmartDnsIp(
      'session-token',
      expectedSourceIp: '81.2.69.160',
      expectedIp: null,
    );

    expect(status.ip, '81.2.69.160');
    final ApiHttpRequest request = transport.requests.single;
    expect(request.method, 'PUT');
    expect(request.uri.path, '/v1/me/smartdns/ip');
    expect(request.uri.query, isEmpty);
    expect(request.headers['authorization'], 'Bearer session-token');
    expect(jsonDecode(request.body!), <String, Object?>{
      'confirm': true,
      'expected_source_ip': '81.2.69.160',
      'expected_ip': '',
    });
    expect(request.ipv4Only, isTrue);
  });

  test('every other request leaves the choice of the family to the '
      'transport', () async {
    transport.response = const <String, Object?>{
      'ad_blocking': false,
      'available': true,
      'updated_at': null,
    };
    await client.dnsFilter('session-token');
    expect(transport.requests.single.ipv4Only, isFalse);
  });

  test('reads a state where nothing is set or served', () async {
    transport.response = _answer(const <String, Object?>{
      'available': false,
      'eligible': false,
      'dns_servers': <String>[],
      'ip': null,
      'ip_registered_at': null,
      'current_ip': null,
      'current_ip_family': null,
      'current_ip_matches': false,
      'changes_left': 3,
      'choice': 'philadelphia-01',
      'effective_node': null,
      'fallback': true,
      'default_node': null,
      'nodes': <Object?>[],
      'services': <Object?>[],
      'last_used_at': null,
    });

    final SmartDnsStatus status = await client.smartDns('session-token');

    expect(
      status,
      SmartDnsStatus(
        available: false,
        eligible: false,
        changesLeft: 3,
        choice: 'philadelphia-01',
        fallback: true,
      ),
    );
    expect(status.ip, isNull);
    expect(status.dnsServers, isEmpty);
    expect(status.effectiveNode, isNull);
    expect(status.defaultNode, isNull);
  });

  test('saves the chosen server with the exact body of the contract', () async {
    transport.response = _answer(const <String, Object?>{
      'choice': 'philadelphia-01',
      'effective_node': _philadelphia,
    });

    final SmartDnsStatus status = await client.chooseSmartDnsNode(
      token: 'session-token',
      node: 'philadelphia-01',
    );

    expect(status.choice, 'philadelphia-01');
    expect(status.effectiveNode, philadelphia);
    final ApiHttpRequest request = transport.requests.single;
    expect(request.method, 'PUT');
    expect(request.uri.path, '/v1/me/smartdns/node');
    expect(request.headers['authorization'], 'Bearer session-token');
    expect(jsonDecode(request.body!), <String, Object?>{
      'node': 'philadelphia-01',
    });
    expect(request.ipv4Only, isTrue);

    await client.chooseSmartDnsNode(token: 'session-token', node: 'default');
    expect(jsonDecode(transport.requests.last.body!), <String, Object?>{
      'node': 'default',
    });
  });

  test('never sends a server the API would refuse', () async {
    for (final String node in <String>['', 'n' * 129]) {
      expect(
        () => client.chooseSmartDnsNode(token: 'session-token', node: node),
        throwsArgumentError,
        reason: node,
      );
    }
    expect(transport.requests, isEmpty);
  });

  test('withdraws only the authorized address the user confirmed', () async {
    transport.response = _answer(const <String, Object?>{
      'ip': null,
      'ip_registered_at': null,
    });

    final SmartDnsStatus status = await client.removeSmartDnsIp(
      'session-token',
      expectedIp: '81.2.69.160',
    );

    expect(status.ip, isNull);
    final ApiHttpRequest request = transport.requests.single;
    expect(request.method, 'DELETE');
    expect(request.uri.path, '/v1/me/smartdns/ip');
    expect(request.uri.query, 'conditional=1');
    expect(request.headers['authorization'], 'Bearer session-token');
    expect(jsonDecode(request.body!), <String, Object?>{
      'expected_ip': '81.2.69.160',
    });
    expect(request.ipv4Only, isTrue);
  });

  test('refuses an answer that does not follow the contract', () async {
    for (final Object response in <Object>[
      _answer(const <String, Object?>{'available': 'true'}),
      _answer()..remove('eligible'),
      _answer(const <String, Object?>{'dns_servers': '51.15.0.10'}),
      _answer(const <String, Object?>{
        'dns_servers': <String>['51.15.0.10', '51.15.0.11', '51.15.0.12'],
      }),
      _answer(const <String, Object?>{
        'dns_servers': <String>['2001:db8::1'],
      }),
      _answer(const <String, Object?>{
        'dns_servers': <String>['dns.example.test'],
      }),
      _answer(const <String, Object?>{
        'dns_servers': <String>['51.15.0.256'],
      }),
      _answer(const <String, Object?>{'ip': 81}),
      _answer(const <String, Object?>{'ip': '81.2.69.160 '}),
      _answer(const <String, Object?>{'current_ip': '2001:db8::1'}),
      _answer(const <String, Object?>{'current_ip': null}),
      _answer(const <String, Object?>{'current_ip_family': 'ipv6'}),
      _answer(const <String, Object?>{'current_ip_family': 'other'}),
      _answer(const <String, Object?>{'current_ip_matches': null}),
      _answer(const <String, Object?>{'changes_left': '2'}),
      _answer(const <String, Object?>{'changes_left': -1}),
      _answer(const <String, Object?>{'next_change_at': 1764583200}),
      _answer(const <String, Object?>{'next_change_at': 'tomorrow'}),
      _answer(const <String, Object?>{'choice': null}),
      _answer(const <String, Object?>{'choice': ''}),
      _answer(const <String, Object?>{'fallback': null}),
      _answer(const <String, Object?>{'effective_node': 'london-01'}),
      _answer(const <String, Object?>{
        'default_node': <String, Object?>{'node_id': 'london-01'},
      }),
      _answer(const <String, Object?>{
        'nodes': <Object?>[_london, _london],
      }),
      _answer(const <String, Object?>{
        'nodes': <Object?>[
          <String, Object?>{
            'node_id': 'default',
            'display_name': 'Londres',
            'country_code': 'GB',
          },
        ],
      }),
      _answer(const <String, Object?>{
        'services': <Object?>['Netflix'],
      }),
      const <Object?>[true],
    ]) {
      transport.response = response;
      await expectLater(
        client.smartDns('session-token'),
        throwsA(isA<ApiProtocolException>()),
        reason: '$response',
      );
    }
  });

  test('reads the same IPv4 addresses as the tunnel configuration', () {
    for (final (String address, bool valid) in <(String, bool)>[
      ('0.0.0.0', true),
      ('255.255.255.255', true),
      ('10.20.30.249', true),
      ('256.1.1.1', false),
      ('1.1.1.999', false),
      ('01.2.3.4', false),
      ('1.2.3.00', false),
      ('1.2.3', false),
      ('1.2.3.4.5', false),
      ('1.2.3.', false),
      ('+1.2.3.4', false),
      (' 1.2.3.4', false),
      ('1.2.3.4 ', false),
      ('1.2.3.4\n', false),
      ('::1', false),
      ('', false),
    ]) {
      expect(
        VpnNetworkConfiguration.isCanonicalIpv4Address(address),
        valid,
        reason: jsonEncode(address),
      );
      SmartDnsStatus read() => SmartDnsStatus.fromJson(
        _answer(<String, Object?>{
          'dns_servers': <String>[address],
          'ip': address,
          'current_ip': address,
        }),
      );
      expect(
        read,
        valid ? returnsNormally : throwsFormatException,
        reason: jsonEncode(address),
      );
    }
  });

  test('refuses an answer that a cache may keep', () async {
    transport.headers = const <String, String>{};

    for (final Future<SmartDnsStatus> Function() request
        in <Future<SmartDnsStatus> Function()>[
          () => client.smartDns('session-token'),
          () => client.authorizeSmartDnsIp(
            'session-token',
            expectedSourceIp: '81.2.69.160',
            expectedIp: null,
          ),
          () => client.removeSmartDnsIp(
            'session-token',
            expectedIp: '81.2.69.160',
          ),
          () => client.chooseSmartDnsNode(
            token: 'session-token',
            node: 'default',
          ),
        ]) {
      await expectLater(request(), throwsA(isA<ApiProtocolException>()));
    }
  });

  test('reports the refusals of the contract with their code', () async {
    for (final (int statusCode, String code) in <(int, String)>[
      (409, 'smartdns_ip_unverified'),
      (409, 'smartdns_ipv4_required'),
      (409, 'smartdns_ip_not_public'),
      (409, 'smartdns_ip_is_vpn'),
      (409, 'smartdns_ip_taken'),
      (409, 'smartdns_ip_changed'),
      (409, 'smartdns_unavailable'),
      (409, 'smartdns_node_unavailable'),
      (409, 'account_login_required'),
      (403, 'subscription_required'),
      (404, 'not_found'),
    ]) {
      transport
        ..statusCode = statusCode
        ..response = <String, Object?>{'error': code};

      await expectLater(
        client.authorizeSmartDnsIp(
          'session-token',
          expectedSourceIp: '81.2.69.160',
          expectedIp: null,
        ),
        throwsA(
          isA<ApiException>()
              .having(
                (ApiException e) => e.statusCode,
                'statusCode',
                statusCode,
              )
              .having((ApiException e) => e.code, 'code', code),
        ),
      );
    }
  });

  test('reports the limits with the wait the server asks for', () async {
    for (final String code in <String>[
      'rate_limited',
      'smartdns_ip_change_limited',
    ]) {
      transport
        ..statusCode = 429
        ..headers = const <String, String>{
          'cache-control': 'no-store',
          'retry-after': '30',
        }
        ..response = <String, Object?>{'error': code};

      await expectLater(
        client.authorizeSmartDnsIp(
          'session-token',
          expectedSourceIp: '81.2.69.160',
          expectedIp: null,
        ),
        throwsA(
          isA<ApiFailure>()
              .having((ApiFailure e) => e.statusCode, 'statusCode', 429)
              .having((ApiFailure e) => e.code, 'code', code)
              .having(
                (ApiFailure e) => e.retryAfterSeconds,
                'retryAfterSeconds',
                30,
              ),
        ),
      );
    }
  });
}
