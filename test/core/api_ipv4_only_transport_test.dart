// SmartDNS: the service authorizes the public IPv4 a request comes from, so
// the owned transport sends these requests over IPv4 only, on connections of
// their own, whatever the other addresses of the API host.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

import '../fixtures/api_transport/synthetic_tls_fixture.dart';

class _Direct extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri uri, Map<String, String>? environment) =>
      'DIRECT';
}

const Map<String, Object?> _smartDns = <String, Object?>{
  'available': true,
  'eligible': true,
  'dns_servers': <String>['51.15.0.10'],
  'ip': null,
  'ip_registered_at': null,
  'current_ip': '81.2.69.160',
  'current_ip_family': 'ipv4',
  'current_ip_matches': false,
  'changes_left': 3,
  'next_change_at': null,
  'choice': 'default',
  'effective_node': null,
  'fallback': false,
  'default_node': null,
  'nodes': <Object?>[],
  'services': <Object?>[],
  'last_used_at': null,
};
const Map<String, Object?> _dnsFilter = <String, Object?>{
  'ad_blocking': false,
  'available': true,
  'updated_at': null,
};

/// A loopback API on one address family; it keeps the request lines it got.
class _Api {
  _Api(this.server) {
    server.listen((HttpRequest request) async {
      final line = '${request.method} ${request.uri}';
      requests.add(line);
      bodies[line] = await utf8.decoder.bind(request).join();
      request.response
        ..headers.set('cache-control', 'no-store')
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode(
            request.uri.path == '/v1/me/dns-filter' ? _dnsFilter : _smartDns,
          ),
        );
      await request.response.close();
    });
  }

  final HttpServer server;
  final List<String> requests = <String>[];
  final Map<String, String> bodies = <String, String>{};

  static Future<_Api> bind(InternetAddress address, int port) async {
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(syntheticCertificatePem))
      ..usePrivateKeyBytes(utf8.encode(syntheticPrivateKeyPem));
    return _Api(
      await HttpServer.bindSecure(address, port, context, v6Only: true),
    );
  }

  Future<void> close() => server.close(force: true);
}

Future<T> _direct<T>(Future<T> Function() action) =>
    HttpOverrides.runWithHttpOverrides(action, _Direct());

void main() {
  setUpAll(() {
    SecurityContext.defaultContext.setTrustedCertificatesBytes(
      utf8.encode(syntheticRootPem),
    );
  });

  /// Both families of `localhost` on one port, or null where this machine
  /// lacks one of them.
  Future<(_Api ipv4, _Api ipv6)?> bothFamilies() async {
    final _Api ipv4 = await _Api.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final _Api ipv6 = await _Api.bind(
        InternetAddress.loopbackIPv6,
        ipv4.server.port,
      );
      final List<InternetAddress> addresses = await InternetAddress.lookup(
        'localhost',
      );
      if (addresses.any((a) => a.type == InternetAddressType.IPv4) &&
          addresses.any((a) => a.type == InternetAddressType.IPv6)) {
        return (ipv4, ipv6);
      }
      await ipv6.close();
    } on SocketException {
      // No IPv6 loopback here, or the port is taken on it.
    }
    await ipv4.close();
    return null;
  }

  test('SmartDNS requests reach the IPv4 addresses of the host only', () async {
    final (_Api, _Api)? peers = await bothFamilies();
    if (peers == null) {
      markTestSkipped('localhost has no dual-stack loopback on this machine');
      return;
    }
    final (_Api ipv4, _Api ipv6) = peers;
    final api = ApiClient(
      baseUri: Uri.parse('https://localhost:${ipv4.server.port}/'),
      transport: IoApiHttpTransport(),
    );
    try {
      await _direct(() async {
        // Another request first: its connection, whatever its family, is
        // kept alive and must not carry the SmartDNS requests.
        await api.dnsFilter('token');
        await api.smartDns('token');
        await api.authorizeSmartDnsIp(
          'token',
          expectedSourceIp: '81.2.69.160',
          expectedIp: '81.2.69.161',
        );
        await api.chooseSmartDnsNode(token: 'token', node: 'default');
        await api.removeSmartDnsIp('token', expectedIp: '81.2.69.160');
        await api.dnsFilter('token');
      });
      const smartDnsRequests = <String>[
        'GET /v1/me/smartdns',
        'PUT /v1/me/smartdns/ip',
        'PUT /v1/me/smartdns/node',
        'DELETE /v1/me/smartdns/ip?conditional=1',
      ];
      expect(jsonDecode(ipv4.bodies[smartDnsRequests[1]]!), {
        'confirm': true,
        'expected_source_ip': '81.2.69.160',
        'expected_ip': '81.2.69.161',
      });
      expect(jsonDecode(ipv4.bodies[smartDnsRequests.last]!), {
        'expected_ip': '81.2.69.160',
      });
      expect(
        ipv4.requests.where((String line) => line.contains('smartdns')),
        smartDnsRequests,
      );
      expect(
        ipv6.requests.where((String line) => line.contains('smartdns')),
        isEmpty,
      );
      // The other requests keep the family the system prefers.
      expect(
        <String>[
          ...ipv4.requests,
          ...ipv6.requests,
        ].where((String line) => line == 'GET /v1/me/dns-filter'),
        hasLength(2),
      );
    } finally {
      api.close();
      await ipv4.close();
      await ipv6.close();
    }
  });

  test('a host without an IPv4 address is never reached in IPv6', () async {
    final _Api ipv6;
    try {
      ipv6 = await _Api.bind(InternetAddress.loopbackIPv6, 0);
    } on SocketException {
      markTestSkipped('no IPv6 loopback on this machine');
      return;
    }
    final api = ApiClient(
      baseUri: Uri.parse('https://[::1]:${ipv6.server.port}/'),
      transport: IoApiHttpTransport(),
    );
    try {
      await _direct(() async {
        await expectLater(
          api.smartDns('token'),
          throwsA(
            isA<ApiNetworkException>()
                .having((e) => e.code, 'code', 'network_unavailable')
                .having((e) => e.stage, 'stage', 'dns'),
          ),
        );
      });
      expect(ipv6.requests, isEmpty);
    } finally {
      api.close();
      await ipv6.close();
    }
  });

  test('an IPv4 address of the host that refuses reports connect over '
      'IPv4', () async {
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final int port = closed.port;
    await closed.close();
    final api = ApiClient(
      baseUri: Uri.parse('https://127.0.0.1:$port/'),
      transport: IoApiHttpTransport(),
    );
    try {
      await _direct(() async {
        await expectLater(
          api.smartDns('token'),
          throwsA(
            isA<ApiNetworkException>()
                .having((e) => e.stage, 'stage', 'connect')
                .having((e) => e.family, 'family', 'ipv4'),
          ),
        );
      });
    } finally {
      api.close();
    }
  });
}
