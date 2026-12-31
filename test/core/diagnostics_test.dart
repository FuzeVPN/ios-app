import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/diagnostic_codes.dart';
import 'package:fuzevpn_ios/core/diagnostic_schema.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';

class _Clock {
  int milliseconds = 0;
  DateTime now() =>
      DateTime.utc(2026, 9, 23).add(Duration(milliseconds: milliseconds));
  void advance(Duration duration) => milliseconds += duration.inMilliseconds;
}

class _Transport extends ApiHttpTransport {
  final requests = <ApiHttpRequest>[];
  FutureOr<ApiHttpResponse> Function(ApiHttpRequest)? respond;
  bool closed = false;
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    return await (respond?.call(request) ?? _received(request));
  }

  @override
  void close() => closed = true;
}

ApiHttpResponse _received(ApiHttpRequest request, {bool duplicate = false}) {
  final body = jsonDecode(request.body!) as Map<String, dynamic>;
  return ApiHttpResponse(
    statusCode: duplicate ? 200 : 201,
    headers: const {},
    body: jsonEncode({
      'status': 'received',
      'duplicate': duplicate,
      'report_id': 'a1000000-0000-4000-8000-000000000099',
      'client_report_id': body['report_id'],
      'received_at': '2026-09-23T00:00:00Z',
      'expires_at': '2026-10-23T00:00:00Z',
    }),
  );
}

ApiHttpResponse _failure(int status, String code, {String? retryAfter}) =>
    ApiHttpResponse(
      statusCode: status,
      headers: {if (retryAfter != null) 'Retry-After': retryAfter},
      body: jsonEncode({
        'error': code,
        'message': 'private raw exception and token',
      }),
    );

DiagnosticService _service(
  _Transport transport,
  _Clock clock, {
  bool session = true,
  bool scheduleRetries = false,
}) {
  final service = DiagnosticService(
    transport: transport,
    baseUri: Uri.parse('https://api.example.test/'),
    now: clock.now,
    monotonicMilliseconds: () => clock.milliseconds,
    scheduleRetries: scheduleRetries,
  );
  addTearDown(service.dispose);
  service.setMetadata({
    'app_version': '1.2.3-beta.2',
    'app_build': 98765,
    'environment': {
      'os_family': 'android',
      'android_sdk': 36,
      'architecture': 'arm64',
      'build_mode': 'release',
      'network_type': 'wifi',
    },
  });
  if (session) {
    service.setSession(
      accountId: 'private-account-a',
      token: 'private-token-a',
      expiresAt: clock.now().add(const Duration(days: 2)),
    );
  }
  return service;
}

DiagnosticReport _full(DiagnosticService service) => service.prepareFull(
  snapshot: const {'always_on': false, 'bytes_sent': 0},
  state: 'error',
  protocol: 'openvpn',
);

void main() {
  test(
    'allowlist drops raw private input and preserves unknown versus false',
    () {
      final service = _service(_Transport(), _Clock());
      service.recordError(
        'secret-user@example.test',
        operation: 'https://private.test',
        stage: '/private/path',
        domain: 'private-domain',
        httpStatus: 999,
      );
      service.recordEvent(
        source: 'private-host',
        stage: 'raw-stack',
        event: 'raw-message',
        code: 'secret-token',
        spanId: 50000,
      );
      final report = service.prepareFull(
        state: 'raw-state',
        protocol: 'private-host',
        snapshot: {
          'always_on': false,
          'lockdown': null,
          'bytes_sent': 0,
          'bytes_received': -1,
          'ip_families': ['ipv4', 'private-ip'],
          'email': 'secret-user@example.test',
          'url': 'https://private.test',
        },
        checks: [
          {
            'id': 'private-check',
            'result': 'raw-result',
            'message': 'secret-token',
            'code': 'secret-token',
            'duration_ms': -1,
          },
        ],
      );
      final json = report.toJson();
      final snapshot = json['snapshot']! as Map<String, dynamic>;
      expect(snapshot, {'always_on': false, 'bytes_sent': 0});
      expect(json['app_version'], '1.2.3-beta.2');
      expect(json['app_build'], 98765);
      expect((json['error']! as Map)['code'], 'unknown_error');
      expect(json['state'], 'unknown');
      for (final secret in [
        'secret-',
        'private-',
        'raw-',
        'https://',
        '@example',
      ]) {
        expect(report.json, isNot(contains(secret)));
      }
      expect(
        report.reportId,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      final frozen = report.json;
      snapshot['always_on'] = true;
      expect(report.json, frozen);
    },
  );

  test(
    'v1 reports keep AmneziaWG profiles private and use existing categories',
    () async {
      final transport = _Transport();
      final service = _service(transport, _Clock());
      final protocol = VpnProtocol.amneziaWg.apiValue;
      const profile = {
        'device_id': 'private-device',
        'location_id': 'private-location',
        'endpoint': '192.0.2.1:51820',
        'addresses': ['192.0.2.2/32'],
        'dns': ['192.0.2.3'],
        'server_public_key': 'private-server-key',
        'parameters': {'HeaderProtectionKey': 'private-header-key', 'S1': 16},
      };
      service.setMetadata({'app_version': '1.3.0', ...profile});
      service.setAutomaticConsent(true);
      service.recordError(
        'amneziawg_configuration_invalid',
        protocol: protocol,
        operation: 'connect',
        domain: 'client',
      );
      await service.retryPending();
      final full = service.prepareFull(
        state: 'error',
        protocol: protocol,
        snapshot: {
          ...profile,
          'ip_families': ['ipv4'],
        },
        checks: [
          {'id': 'tunnel_connection', 'result': 'failed', ...profile},
        ],
      );
      expect(full.toJson()['snapshot'], {
        'ip_families': ['ipv4'],
      });
      for (final body in [full.json, transport.requests.single.body!]) {
        final report = jsonDecode(body) as Map<String, dynamic>;
        expect(report['protocol'], 'unknown');
        expect((report['error'] as Map)['code'], 'invalid_configuration');
        for (final value in [
          ...profile.keys,
          'HeaderProtectionKey',
          'private-',
          '192.0.2.',
          protocol,
        ]) {
          expect(body, isNot(contains(value)));
        }
      }
    },
  );

  test(
    'full collection works offline but cannot send or transfer after login',
    () async {
      final transport = _Transport();
      final service = _service(transport, _Clock(), session: false);
      final report = _full(service);
      await service.sendManual(report);
      expect(service.lastFailure?.code, 'session_required');
      expect(service.status, DiagnosticStatus.authenticationRequired);
      expect(transport.requests, isEmpty);
      service.setSession(
        accountId: 'private-account-a',
        token: 'private-token-a',
      );
      expect(service.preparedReport, isNull);
      await service.sendManual(report);
      expect(service.lastFailure?.code, 'report_account_changed');
      expect(transport.requests, isEmpty);
    },
  );

  test(
    'missing or invalid real app metadata is not replaced with a fake version',
    () {
      final service = _service(_Transport(), _Clock());
      for (final version in [
        null,
        'Product 1.2.3',
        '1.2.3\n',
        '1.02.3',
        'user@example.test',
      ]) {
        service.setMetadata({'app_version': version});
        expect(
          () => _full(service),
          throwsA(
            isA<DiagnosticFailure>().having(
              (error) => error.code,
              'code',
              'metadata_unavailable',
            ),
          ),
        );
      }
    },
  );

  test(
    'opt out still records manual observations without any automatic request',
    () async {
      final transport = _Transport();
      final service = _service(transport, _Clock());
      service.recordError(
        'openvpn_core_unavailable',
        domain: 'tunnel',
        operation: 'connect',
      );
      await service.retryPending();
      expect(transport.requests, isEmpty);
      expect(
        (_full(service).toJson()['error']! as Map)['code'],
        'openvpn_core_unavailable',
      );
    },
  );

  test(
    'only important auto errors send and never overwrite the manual UI',
    () async {
      final transport = _Transport();
      final clock = _Clock();
      final service = _service(transport, clock);
      final manual = _full(service);
      service.setAutomaticConsent(true);
      for (final code in [
        'network_unavailable',
        'network_timeout',
        'unauthorized',
        'invalid_credentials',
        'permission_denied',
        'openvpn_operation_pending',
      ]) {
        service.recordError(code);
      }
      await service.retryPending();
      expect(transport.requests, isEmpty);
      service.recordError(
        'tls_handshake_failed',
        operation: 'connect',
        domain: 'tunnel',
      );
      await service.retryPending();
      expect(transport.requests, hasLength(1));
      final body =
          jsonDecode(transport.requests.single.body!) as Map<String, dynamic>;
      expect(body['report_type'], 'simple');
      expect(body['consent'], {
        'mode': 'automatic_opt_in',
        'notice_version': 1,
      });
      expect(
        (body['environment']! as Map).containsKey('network_type'),
        isFalse,
      );
      expect(body.containsKey('events'), isFalse);
      expect(body['truncated'], isFalse);
      expect(body['dropped_events'], 0);
      expect(service.preparedReport, same(manual));
      expect(service.status, DiagnosticStatus.prepared);
      expect(service.lastReceipt, isNull);
    },
  );

  test(
    'retry preserves exact frozen report and duplicate success validates both IDs',
    () async {
      final transport = _Transport();
      final clock = _Clock();
      final service = _service(transport, clock);
      transport.respond = (_) =>
          throw StateError('private transport credentials');
      final report = _full(service);
      await service.sendManual(report);
      expect(service.status, DiagnosticStatus.queued);
      expect(transport.requests.single.body, report.json);
      expect(report.byteLength, utf8.encode(report.json).length);
      expect(service.pendingBytes, report.byteLength);
      expect(service.lastFailure.toString(), isNot(contains('private')));
      clock.advance(const Duration(minutes: 2));
      transport.respond = (request) => _received(request, duplicate: true);
      await service.retryManual();
      expect(transport.requests, hasLength(2));
      expect(transport.requests[0].body, transport.requests[1].body);
      expect(service.lastReceipt?.clientReportId, report.reportId);
      expect(service.lastReceipt?.serverReportId, isNot(report.reportId));
      expect(service.lastReceipt?.duplicate, isTrue);
      expect(service.status, DiagnosticStatus.sent);
      expect(
        transport.requests
            .singleWhere((request) => request == transport.requests.first)
            .uri,
        Uri.parse('https://api.example.test/v1/diagnostics'),
      );
      expect(
        transport.requests.first.headers['Authorization'],
        'Bearer private-token-a',
      );
      expect(report.json, isNot(contains('private-account')));
      expect(report.json, isNot(contains('private-token')));
    },
  );

  test(
    'automatic consent follows a token rotation but never a new account',
    () async {
      final transport = _Transport();
      final service = _service(transport, _Clock());
      service.setAutomaticConsent(true);
      service.setSession(accountId: 'private-account-a', token: 'new-token-a');
      expect(service.automaticConsent, isTrue);
      service.setSession(accountId: 'private-account-b', token: 'token-b');
      expect(service.automaticConsent, isFalse);
      service.recordError('vpn_host_destroyed');
      await service.retryPending();
      expect(transport.requests, isEmpty);
      service.setAutomaticConsent(true);
      service.recordError('vpn_host_destroyed');
      await service.retryPending();
      expect(transport.requests, hasLength(1));
    },
  );

  test('the last Retry-After also holds the next diagnostic', () async {
    final transport = _Transport()
      ..respond = (_) => _failure(503, 'diagnostics_unavailable');
    final clock = _Clock();
    final service = _service(transport, clock);
    final report = _full(service);
    await service.sendManual(report);
    clock.advance(const Duration(minutes: 3));
    await service.retryPending();
    clock.advance(const Duration(minutes: 3));
    transport.respond = (_) =>
        _failure(429, 'rate_limited', retryAfter: '3600');
    await service.retryPending();
    expect(transport.requests, hasLength(3));
    expect(service.lastFailure?.retryAfterSeconds, 3600);
    expect(service.status, DiagnosticStatus.failed);
    expect(service.pendingCount, 0);

    transport.respond = _received;
    final next = _full(service);
    await service.sendManual(next);
    expect(service.pendingCount, 1);
    clock.advance(const Duration(seconds: 3599));
    await service.retryPending();
    expect(transport.requests, hasLength(3));
    clock.advance(const Duration(seconds: 1));
    await service.retryPending();
    expect(transport.requests, hasLength(4));
    expect(service.lastReceipt?.clientReportId, next.reportId);
    expect(service.pendingCount, 0);
  });

  for (final automatic in [false, true]) {
    final action = automatic ? 'consent withdrawal' : 'manual cancellation';
    test('a late 429 after $action still delays the queue', () async {
      final reply = Completer<ApiHttpResponse>();
      final transport = _Transport()..respond = (_) => reply.future;
      final clock = _Clock();
      final service = _service(transport, clock);
      final Future<void> sending;
      if (automatic) {
        service.setAutomaticConsent(true);
        service.recordError('vpn_host_destroyed');
        sending = service.retryPending();
      } else {
        sending = service.sendManual(_full(service));
      }
      await Future<void>.delayed(Duration.zero);
      expect(transport.requests, hasLength(1));
      if (automatic) {
        service.setAutomaticConsent(false);
      } else {
        service.cancelManual();
      }
      reply.complete(_failure(429, 'rate_limited', retryAfter: '3600'));
      await sending;
      expect(service.pendingCount, 0);
      expect(service.lastFailure, isNull);
      expect(
        service.status,
        automatic ? DiagnosticStatus.idle : DiagnosticStatus.prepared,
      );

      transport.respond = _received;
      final next = _full(service);
      await service.sendManual(next);
      expect(service.pendingCount, 1);
      clock.advance(const Duration(seconds: 3599));
      await service.retryPending();
      expect(transport.requests, hasLength(1));
      clock.advance(const Duration(seconds: 1));
      await service.retryPending();
      expect(transport.requests, hasLength(2));
      expect(service.lastReceipt?.clientReportId, next.reportId);
      expect(service.pendingCount, 0);
    });
  }

  test('a late 429 from a previous login cannot delay a new session', () async {
    final reply = Completer<ApiHttpResponse>();
    final transport = _Transport()..respond = (_) => reply.future;
    final service = _service(transport, _Clock());
    final sending = service.sendManual(_full(service));
    await Future<void>.delayed(Duration.zero);
    expect(transport.requests, hasLength(1));
    service.setSession();
    service.setSession(accountId: 'private-account-a', token: 'new-token-a');
    reply.complete(_failure(429, 'rate_limited', retryAfter: '3600'));
    await sending;
    transport.respond = _received;
    final next = _full(service);
    await service.sendManual(next);
    expect(transport.requests, hasLength(2));
    expect(service.lastReceipt?.clientReportId, next.reportId);
  });

  test(
    'the hourly quota counts authenticated attempts and excludes 401',
    () async {
      final transport = _Transport()
        ..respond = (_) => _failure(401, 'unauthorized');
      final clock = _Clock();
      final service = _service(transport, clock);
      await service.sendManual(_full(service));
      transport.respond = _received;
      service.setSession(accountId: 'private-account-a', token: 'new-token');
      await service.retryPending();
      for (var i = 1; i < 30; i++) {
        await service.sendManual(_full(service));
      }
      expect(transport.requests, hasLength(31));
      final held = _full(service);
      await service.sendManual(held);
      clock.advance(const Duration(minutes: 59, seconds: 59));
      await service.retryPending();
      expect(transport.requests, hasLength(31));
      clock.advance(const Duration(seconds: 1));
      await service.retryPending();
      expect(transport.requests, hasLength(32));
      expect(transport.requests.last.body, held.json);
    },
  );

  test(
    'Retry-After uses the server clock even when the phone is ahead',
    () async {
      final transport = _Transport()
        ..respond = (_) => ApiHttpResponse(
          statusCode: 503,
          headers: const {
            'Date': 'Wed, 23 Sep 2026 00:00:00 GMT',
            'Retry-After': 'Wed, 23 Sep 2026 00:01:00 GMT',
          },
          body: '{"error":"diagnostics_unavailable"}',
        );
      final clock = _Clock()..advance(const Duration(minutes: 5));
      final service = _service(transport, clock);
      await service.sendManual(_full(service));
      expect(service.lastFailure?.retryAfterSeconds, 60);
      clock.advance(const Duration(seconds: 59));
      await service.retryPending();
      expect(transport.requests, hasLength(1));
      clock.advance(const Duration(seconds: 1));
      transport.respond = _received;
      await service.retryPending();
      expect(transport.requests, hasLength(2));
      expect(transport.requests.last.body, transport.requests.first.body);
    },
  );

  test('Retry-After is enforced across manual retry clicks', () async {
    final transport = _Transport()
      ..respond = (_) => _failure(429, 'rate_limited', retryAfter: '3600');
    final clock = _Clock();
    final service = _service(transport, clock);
    await service.sendManual(_full(service));
    expect(service.lastFailure?.retryAfterSeconds, 3600);
    await service.retryManual();
    clock.advance(const Duration(seconds: 3599));
    await service.retryManual();
    expect(transport.requests, hasLength(1));
    clock.advance(const Duration(seconds: 1));
    transport.respond = _received;
    await service.retryManual();
    expect(transport.requests, hasLength(2));
  });

  test(
    '401 is isolated and waits for a new token of the same account',
    () async {
      final transport = _Transport()
        ..respond = (_) => _failure(401, 'unauthorized');
      final clock = _Clock();
      final service = _service(transport, clock);
      final report = _full(service);
      await service.sendManual(report);
      expect(service.status, DiagnosticStatus.authenticationRequired);
      expect(transport.closed, isFalse);
      clock.advance(const Duration(minutes: 5));
      await service.retryPending();
      service.setSession(
        accountId: 'private-account-a',
        token: 'private-token-a',
      );
      await service.retryPending();
      expect(transport.requests, hasLength(1));
      expect(service.preparedReport, same(report));
      transport.respond = _received;
      service.setSession(
        accountId: 'private-account-a',
        token: 'refreshed-token',
      );
      await service.retryPending();
      expect(transport.requests, hasLength(2));
      expect(transport.requests[1].body, transport.requests[0].body);
      expect(service.status, DiagnosticStatus.sent);
    },
  );

  for (final entry in {
    400: 'invalid_diagnostic',
    404: 'not_found',
    409: 'diagnostic_conflict',
    413: 'diagnostic_too_large',
    415: 'invalid_diagnostic',
    503: 'diagnostic_content_unavailable',
  }.entries) {
    test(
      '${entry.key}/${entry.value} is terminal without changing report ID',
      () async {
        final transport = _Transport()
          ..respond = (_) => _failure(entry.key, entry.value);
        final clock = _Clock();
        final service = _service(transport, clock);
        final report = _full(service);
        await service.sendManual(report);
        clock.advance(const Duration(hours: 2));
        await service.sendManual(report);
        await service.retryPending();
        expect(transport.requests, hasLength(1));
        expect(service.pendingCount, 0);
        expect(service.canRetry, isFalse);
        expect(service.lastFailure?.code, entry.value);
        expect(service.lastReceipt, isNull);
      },
    );
  }

  test(
    'account switch rejects late results and drops old observations and content',
    () async {
      final reply = Completer<ApiHttpResponse>();
      final transport = _Transport()..respond = (_) => reply.future;
      final service = _service(transport, _Clock());
      service.recordError('secure_storage_corrupt');
      final report = _full(service);
      final sending = service.sendManual(report);
      await Future<void>.delayed(Duration.zero);
      service.setSession(
        accountId: 'private-account-b',
        token: 'private-token-b',
      );
      reply.complete(_received(transport.requests.single));
      await sending;
      expect(service.lastReceipt, isNull);
      expect(service.pendingCount, 0);
      expect(service.preparedReport, isNull);
      await service.sendManual(report);
      expect(service.lastFailure?.code, 'report_account_changed');
      expect(transport.requests, hasLength(1));
      final fresh = _full(service).toJson();
      expect(fresh.containsKey('error'), isFalse);
      expect(fresh.containsKey('events'), isFalse);
    },
  );

  test(
    'revoking automatic consent drops queued auto reports and ignores late results',
    () async {
      final reply = Completer<ApiHttpResponse>();
      final transport = _Transport()..respond = (_) => reply.future;
      final clock = _Clock();
      final service = _service(transport, clock);
      service.setAutomaticConsent(true);
      service.recordError('secure_storage_corrupt');
      final sending = service.retryPending();
      await Future<void>.delayed(Duration.zero);
      service.setAutomaticConsent(false);
      reply.complete(_failure(503, 'diagnostics_unavailable'));
      await sending;
      clock.advance(const Duration(hours: 1));
      await service.retryPending();
      expect(service.pendingCount, 0);
      expect(transport.requests, hasLength(1));
      expect(service.status, DiagnosticStatus.idle);
      expect(service.lastFailure, isNull);
      expect((_full(service).toJson()['events']), isNull);
    },
  );

  test(
    'manual consent withdrawn synchronously before transport sends nothing',
    () async {
      final transport = _Transport();
      final service = _service(transport, _Clock());
      final report = _full(service);
      service.addListener(() {
        if (service.status == DiagnosticStatus.sending) service.cancelManual();
      });
      await service.sendManual(report);
      expect(transport.requests, isEmpty);
      expect(service.pendingCount, 0);
      expect(service.preparedReport, same(report));
    },
  );

  test(
    'three attempts maximum and 24 hour TTL cannot be reset by manual retry',
    () async {
      final transport = _Transport()
        ..respond = (_) => _failure(503, 'diagnostics_unavailable');
      final clock = _Clock();
      final service = _service(transport, clock);
      final report = _full(service);
      await service.sendManual(report);
      for (var i = 0; i < 4; i++) {
        clock.advance(const Duration(minutes: 3));
        await service.sendManual(report);
      }
      expect(transport.requests, hasLength(3));
      expect(service.pendingCount, 0);
      final next = _full(service);
      transport.respond = (_) =>
          _failure(429, 'rate_limited', retryAfter: '9999999');
      await service.sendManual(next);
      expect(service.lastFailure?.retryAfterSeconds, 86400);
      final count = transport.requests.length;
      var expiryNotifications = 0;
      service.addListener(() {
        if (service.lastFailure?.code == 'report_expired') {
          expiryNotifications++;
        }
      });
      clock.advance(const Duration(hours: 24));
      await service.retryPending();
      expect(service.status, DiagnosticStatus.failed);
      expect(service.lastFailure?.code, 'report_expired');
      expect(expiryNotifications, 1);
      await service.sendManual(next);
      expect(transport.requests, hasLength(count));
      expect(service.lastFailure?.code, 'report_expired');
      expect(service.pendingCount, 0);
    },
  );

  test(
    'a prepared report expired by a getter is announced after that read',
    () async {
      final clock = _Clock();
      final service = _service(_Transport(), clock);
      final report = _full(service);
      var notifications = 0;
      service.addListener(() => notifications++);
      clock.advance(
        const Duration(hours: 24) - const Duration(milliseconds: 1),
      );
      expect(service.preparedReport, same(report));
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 0);
      clock.advance(const Duration(milliseconds: 1));
      // The getter may run during a build: nothing is notified inside it.
      expect(service.preparedReport, isNull);
      expect(service.status, DiagnosticStatus.idle);
      expect(notifications, 0);
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 1);
      // A later read changes nothing and announces nothing.
      expect(service.preparedReport, isNull);
      expect(service.pendingCount, 0);
      expect(service.pendingBytes, 0);
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 1);
    },
  );

  test(
    'a queued manual report expired by a getter is announced exactly once',
    () async {
      final transport = _Transport()
        ..respond = (_) => _failure(503, 'diagnostics_unavailable');
      final clock = _Clock();
      final service = _service(transport, clock);
      await service.sendManual(_full(service));
      expect(service.status, DiagnosticStatus.queued);
      expect(service.pendingCount, 1);
      var expiryNotifications = 0;
      service.addListener(() {
        if (service.lastFailure?.code == 'report_expired') {
          expiryNotifications++;
        }
      });
      clock.advance(const Duration(hours: 24));
      expect(service.pendingCount, 0);
      expect(service.status, DiagnosticStatus.failed);
      expect(service.lastFailure?.code, 'report_expired');
      await Future<void>.delayed(Duration.zero);
      expect(expiryNotifications, 1);
      // The queue drain finds nothing left to expire or to announce.
      await service.retryPending();
      await Future<void>.delayed(Duration.zero);
      expect(expiryNotifications, 1);
      expect(transport.requests, hasLength(1));
    },
  );

  test(
    'a sent report expired by a drain that sends nothing is announced',
    () async {
      final transport = _Transport();
      final clock = _Clock();
      final service = _service(transport, clock);
      final report = _full(service);
      await service.sendManual(report);
      expect(service.status, DiagnosticStatus.sent);
      expect(service.preparedReport, same(report));
      final seen = <DiagnosticReport?>[];
      service.addListener(() => seen.add(service.preparedReport));
      clock.advance(const Duration(hours: 24));
      // The drain expires the report before any getter is read again.
      await service.retryPending();
      await Future<void>.delayed(Duration.zero);
      expect(seen, [null]);
      expect(service.preparedReport, isNull);
      expect(service.status, DiagnosticStatus.sent);
      await Future<void>.delayed(Duration.zero);
      expect(seen, hasLength(1));
      expect(transport.requests, hasLength(1));
    },
  );

  test(
    'a prepared report expired while rescheduling is announced after it',
    () async {
      final clock = _Clock();
      final service = _service(_Transport(), clock, scheduleRetries: true);
      _full(service);
      final seen = <DiagnosticReport?>[];
      service.addListener(() => seen.add(service.preparedReport));
      clock.advance(const Duration(hours: 24));
      // An unchanged session still reschedules, which expires the report.
      service.setSession(
        accountId: 'private-account-a',
        token: 'private-token-a',
        expiresAt: clock.now().add(const Duration(days: 2)),
      );
      expect(seen, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(seen, [null]);
      expect(service.status, DiagnosticStatus.idle);
      await Future<void>.delayed(Duration.zero);
      expect(seen, hasLength(1));
    },
  );

  test('ring is capped at 1000 events and ten monotonic minutes', () {
    final clock = _Clock();
    final service = _service(_Transport(), clock);
    for (var i = 0; i < 1005; i++) {
      clock.advance(const Duration(milliseconds: 1));
      service.recordEvent(stage: 'handshake', event: 'waiting');
    }
    final first = _full(service);
    expect(first.eventCount, 1000);
    expect(first.byteLength, utf8.encode(first.json).length);
    expect(first.toJson()['dropped_events'], 5);
    expect(first.toJson()['truncated'], isTrue);
    final events = first.toJson()['events']! as List<dynamic>;
    expect((events.first as Map)['offset_ms'], 6);
    service.recordError('tls_handshake_failed');
    clock.advance(const Duration(minutes: 10, milliseconds: 1));
    final expired = _full(service);
    expect(expired.eventCount, 0);
    expect(expired.toJson().containsKey('error'), isFalse);
    expect(expired.byteLength, lessThanOrEqualTo(524288));
  });

  // The capped queue alone keeps a full report under the server's limit:
  // this fails if the fields of an event ever outgrow it.
  test('a full report of the longest events and checks fits its limit', () {
    String longest(Set<String> values) =>
        values.reduce((a, b) => b.length > a.length ? b : a);
    final clock = _Clock()
      ..advance(const Duration(milliseconds: DiagnosticService.eventWindowMs));
    final service = _service(_Transport(), clock);
    for (var i = 0; i < DiagnosticService.maxEvents; i++) {
      service.recordEvent(
        source: longest(diagnosticSources),
        stage: longest(diagnosticStages),
        event: longest(diagnosticEvents),
        code: longest(diagnosticCodes),
        httpStatus: 599,
        durationMs: diagnosticDurationLimit,
      );
    }
    final report = service.prepareFull(
      snapshot: const {'bytes_sent': 9007199254740991},
      state: longest(diagnosticStates),
      protocol: longest(diagnosticProtocols),
      checks: [
        for (var i = 0; i < 64; i++)
          {
            'id': 'tunnel_configuration',
            'result': 'unknown',
            'code': longest(diagnosticCodes),
            'duration_ms': diagnosticDurationLimit,
            'age_ms': diagnosticDurationLimit,
          },
      ],
    );
    final json = report.toJson();
    expect((json['events']! as List).last, {
      'source': longest(diagnosticSources),
      'stage': longest(diagnosticStages),
      'event': longest(diagnosticEvents),
      'offset_ms': DiagnosticService.eventWindowMs,
      'code': longest(diagnosticCodes),
      'http_status': 599,
      'duration_ms': diagnosticDurationLimit,
    });
    expect(report.eventCount, DiagnosticService.maxEvents);
    expect(json['dropped_events'], 0);
    expect(json['truncated'], isFalse);
    expect(report.checks, hasLength(64));
    expect(report.byteLength, lessThanOrEqualTo(512 * 1024));
  });

  test('the previewed checks are those of the report, decoded once', () {
    final service = _service(_Transport(), _Clock());
    expect(_full(service).checks, isEmpty);
    final report = service.prepareFull(
      snapshot: const {},
      state: 'connected',
      checks: const [
        {'id': 'dns', 'result': 'passed'},
        {'id': 'routing', 'result': 'failed', 'duration_ms': 12},
      ],
    );
    expect(report.checks, hasLength(2));
    expect(report.checks, report.toJson()['checks']);
    expect(report.checks, same(report.checks));
    expect(() => report.checks.clear(), throwsUnsupportedError);
    // Any other reader still gets a copy of its own.
    expect(report.toJson(), isNot(same(report.toJson())));
  });

  test('a session expired while queued cannot send via retry', () async {
    final clock = _Clock();
    final transport = _Transport()
      ..respond = (_) => _failure(503, 'diagnostics_unavailable');
    final service = _service(transport, clock);
    service.setSession(
      accountId: 'private-account-a',
      token: 'private-token-a',
      expiresAt: clock.now().add(const Duration(seconds: 20)),
    );
    await service.sendManual(_full(service));
    clock.advance(const Duration(minutes: 1));
    await service.retryPending();
    expect(transport.requests, hasLength(1));
    expect(service.status, DiagnosticStatus.authenticationRequired);
    expect(service.lastFailure?.code, 'session_required');
  });

  test('incompatible success response is never reported as received', () async {
    final transport = _Transport()
      ..respond = (_) => ApiHttpResponse(
        statusCode: 201,
        headers: const {},
        body: jsonEncode({
          'status': 'received',
          'duplicate': false,
          'report_id': 'a1000000-0000-4000-8000-000000000099',
          'client_report_id': 'foreign-report',
          'received_at': '2026-02-30T00:00:00Z',
          'expires_at': '2026-03-30T00:00:00Z',
        }),
      );
    final service = _service(transport, _Clock());
    await service.sendManual(_full(service));
    expect(service.lastReceipt, isNull);
    expect(service.lastFailure?.code, 'invalid_diagnostic_response');
  });
}
