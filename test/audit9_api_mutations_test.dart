// Real controller, ApiClient and IO transport. IO ends in memory or on loopback.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';
import 'support/http_transport_doubles.dart';

enum _Action { deleteAccount, revokeDevice, resendVerification }

class _Server extends AccountsServer {
  _Server(this.client);
  final ApiClient client;

  @override
  Future<void> deleteAccount(String token, {required String currentPassword}) =>
      client.deleteAccount(token, currentPassword: currentPassword);

  @override
  Future<void> revokeDevice({
    required String token,
    required String deviceId,
  }) => client.revokeDevice(token: token, deviceId: deviceId);

  @override
  Future<void> resendVerification(String token) =>
      client.resendVerification(token);

  @override
  Future<DeviceList> listDevices(String token) async {
    await super.listDevices(token);
    return const DeviceList(limit: 2, devices: [session.registeredDevice]);
  }
}

Future<({VpnAppController app, _Server api, AccountsStore store})> _start(
  ApiClient client, {
  bool verified = true,
}) async {
  final api = _Server(client);
  api.sessions['original'] = UserProfile(
    userId: 'registered-user',
    email: 'account@example.test',
    emailVerified: verified,
    hasPassword: true,
  );
  final store = AccountsStore()
    ..deviceId = null
    ..session = session.session('original');
  final tunnel = session.SessionTunnel();
  final app = VpnAppController(
    api: api,
    sessionStore: store,
    preferences: session.SessionPreferences(),
    tunnel: tunnel,
  );
  addTearDown(() async {
    app.dispose();
    client.close();
    await tunnel.close();
  });
  await app.initialize();
  await pumpEventQueue();
  expect(app.isSignedIn, isTrue);
  return (app: app, api: api, store: store);
}

void main() {
  _loopback();
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final action in _Action.values) {
    for (final logout in [false, true]) {
      test(
        'audit9 transport ${action.name} pending open logout=$logout',
        () async {
          final gate = Completer<void>();
          final opening = Completer<void>();
          final requests = <MemoryHttpRequest>[];
          final client = MemoryHttpClient(() async {
            if (!opening.isCompleted) opening.complete();
            await gate.future;
            final request = MemoryHttpRequest(() async {
              final response = MemoryHttpResponse(statusCode: 409);
              response.controller.add(utf8.encode('{"error":"conflict"}'));
              unawaited(response.controller.close());
              return response;
            });
            requests.add(request);
            return request;
          });
          final h = await _start(
            ApiClient(
              baseUri: Uri.parse('https://fixture.invalid/'),
              transport: IoApiHttpTransport(client: client),
            ),
            verified: action != _Action.resendVerification,
          );
          final app = h.app;
          final Future<void> pending = switch (action) {
            _Action.deleteAccount => app.requestAccountDeletion(
              app.sessionIdentity!,
              password: 'fixture-password',
            ),
            _Action.revokeDevice => app.revokeDevice(session.registeredDevice),
            _Action.resendVerification => app.resendVerification(),
          };
          await opening.future.timeout(const Duration(seconds: 2));
          expect(app.isGuestActionBusy, isFalse);
          expect(requests, isEmpty);
          if (logout) {
            await app.signOut();
            expect(app.isSignedIn, isFalse);
            expect(h.store.causes, [SessionEndCause.voluntary]);
          }
          gate.complete();
          await pending;
          final calls = requests.fold<int>(0, (n, r) => n + r.closeCalls);
          final bytes = requests.fold<int>(0, (n, r) => n + r.bytes.length);
          expect(
            (calls, bytes),
            (
              logout ? 0 : 1,
              !logout && action == _Action.deleteAccount
                  ? utf8
                        .encode('{"current_password":"fixture-password"}')
                        .length
                  : 0,
            ),
            reason: '(close calls, body bytes) after the pending opening',
          );
        },
      );
    }
  }

  for (final body in ['complete', 'cut', 'bad gzip', 'bad UTF-8']) {
    test('audit9 transport accepted deletion 202 body=$body', () async {
      final response = MemoryHttpResponse(statusCode: 202);
      response.headers.set('cache-control', 'no-store');
      switch (body) {
        case 'complete':
          response.controller.add(utf8.encode('{"status":"deletion_pending"}'));
        case 'cut':
          response.controller.add(utf8.encode('{"status":'));
          response.controller.addError(const HttpException('Body interrupted'));
        case 'bad gzip':
          response.controller.addError(
            const FormatException('Bad compressed data'),
          );
        case 'bad UTF-8':
          response.controller.add([0xff]);
      }
      unawaited(response.controller.close());
      // Closed by the actual transport, checked below via closeCalls.
      // ignore: close_sinks
      final outgoing = MemoryHttpRequest(() async => response);
      final h = await _start(
        ApiClient(
          baseUri: Uri.parse('https://fixture.invalid/'),
          transport: IoApiHttpTransport(
            client: MemoryHttpClient(() async => outgoing),
          ),
        ),
      );
      final result = await h.app.requestAccountDeletion(
        h.app.sessionIdentity!,
        password: 'fixture-password',
      );
      expect(outgoing.closeCalls, 1);
      expect(outgoing.bytes, isNotEmpty);
      // The service committed deletion. The other server calls now report
      // expiry, and the native renewal independently reports a refusal.
      if (h.app.isSignedIn) {
        h.api.sessions.clear();
        h.store.refuseRenewal = true;
        await h.app.refreshDevices();
        await pumpEventQueue();
      }
      expect(h.app.isSignedIn, isFalse);
      expect(
        h.store.causes,
        contains(SessionEndCause.deletedAccount),
        reason:
            'response=${result?.messageKey}, purges=${h.store.purges}, '
            'final notice=${h.app.notice?.messageKey}',
      );
      expect(h.store.purges, contains('device:registered-user'));
    });
  }
}

void _loopback() {
  for (final scenario in [
    'ok',
    'gzip',
    'cut gzip',
    'bad gzip',
    'bad UTF-8',
    'logout',
  ]) {
    test('audit9 transport loopback deletion 202 $scenario', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final opening = Completer<void>();
      final gate = Completer<void>();
      final observed = <(String, String, int)>[];
      final http = HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (uri, _, _) async {
          if (!opening.isCompleted) opening.complete();
          await gate.future;
          return Socket.startConnect(InternetAddress.loopbackIPv4, server.port);
        };
      final h = await _start(
        ApiClient(
          baseUri: Uri.parse('http://127.0.0.1:${server.port}/'),
          transport: IoApiHttpTransport(client: http),
        ),
      );
      server.listen((request) async {
        final length = await request.fold<int>(0, (n, data) => n + data.length);
        observed.add((request.method, request.uri.path, length));
        final response = request.response;
        response.statusCode = 202;
        response.headers.set('cache-control', 'no-store');
        final plain = utf8.encode('{"status":"deletion_pending"}');
        if (scenario.contains('gzip')) {
          response.headers.set('content-encoding', 'gzip');
          final bytes = gzip.encode(plain);
          if (scenario == 'bad gzip') bytes[1] = 0;
          response.add(scenario == 'cut gzip' ? bytes.sublist(0, 15) : bytes);
        } else {
          response.add(scenario == 'bad UTF-8' ? [0xff] : plain);
        }
        await response.close();
      });
      final pending = h.app.requestAccountDeletion(
        h.app.sessionIdentity!,
        password: 'fixture-password',
      );
      await opening.future.timeout(const Duration(seconds: 2));
      if (scenario == 'logout') {
        await h.app.signOut();
        expect(h.app.isSignedIn, isFalse);
      }
      expect(observed, isEmpty);
      gate.complete();
      final result = await pending;
      if (scenario == 'logout') {
        expect(observed, isEmpty);
        return;
      }
      expect(observed, [('POST', '/v1/account/delete', 39)]);
      if (h.app.isSignedIn) {
        h.api.sessions.clear();
        h.store.refuseRenewal = true;
        await h.app.refreshDevices();
        await pumpEventQueue();
      }
      expect(h.app.isSignedIn, isFalse);
      expect(
        h.store.causes,
        contains(SessionEndCause.deletedAccount),
        reason:
            'response=${result?.messageKey}, purges=${h.store.purges}, '
            'final notice=${h.app.notice?.messageKey}',
      );
    });
  }
}
