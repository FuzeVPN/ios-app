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

class _Api extends AccountsServer {
  ApiClient? viaClient;
  bool useListClient = false;
  @override
  Future<DeviceList> listDevices(String token) {
    if (useListClient) return viaClient!.listDevices(token);
    return super.listDevices(token);
  }

  @override
  Future<void> deleteAccount(String token, {required String currentPassword}) {
    if (viaClient != null && !useListClient) {
      return viaClient!.deleteAccount(token, currentPassword: currentPassword);
    }
    return super.deleteAccount(token, currentPassword: currentPassword);
  }
}

class _Classic extends AccountsStore {
  @override
  Future<SessionRenewal> upgradeSession({required String userId}) async =>
      SessionRenewal(session: this.session!, renewable: false);
}

Future<({VpnAppController c, _Api api, AccountsStore store})> _start({
  bool classic = false,
}) async {
  final api = _Api();
  api.sessions['A'] = const UserProfile(
    userId: 'registered-user',
    email: 'account@example.test',
    emailVerified: true,
    hasPassword: true,
  );
  final store = (classic ? _Classic() : AccountsStore())
    ..deviceId = null
    ..session = session.session('A');
  final tunnel = session.SessionTunnel();
  final c = VpnAppController(
    api: api,
    sessionStore: store,
    preferences: session.SessionPreferences(),
    tunnel: tunnel,
  );
  addTearDown(() async {
    c.dispose();
    api.viaClient?.close();
    await tunnel.close();
  });
  await c.initialize();
  await pumpEventQueue();
  expect(c.canRequestAccountDeletion, isTrue);
  return (c: c, api: api, store: store);
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('audit10 suppression', () {
    for (final (cut, classic) in [(true, true), (true, false), (false, true)]) {
      test('loopback 202 then expiry, cut=$cut classic=$classic', () async {
        final h = await _start(classic: classic);
        final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => local.close(force: true));
        final posts = <String>[];
        local.listen((req) async {
          await req.drain<void>();
          posts.add('${req.method} ${req.uri.path}');
          final socket = await req.response.detachSocket(writeHeaders: false);
          const body = '{"status":"deletion_pending"}';
          socket.write(
            'HTTP/1.1 202 Accepted\r\nCache-Control: no-store\r\n'
            'Content-Length: ${body.length}\r\nConnection: close\r\n\r\n',
          );
          socket.write(cut ? body.substring(0, 10) : body);
          await socket.flush();
          await socket.close();
        });
        h.api.viaClient = ApiClient(
          baseUri: Uri.parse('http://127.0.0.1:${local.port}/'),
          transport: IoApiHttpTransport(
            client: HttpClient()..findProxy = (_) => 'DIRECT',
          ),
        );
        final error = await h.c.requestAccountDeletion(
          h.c.sessionIdentity!,
          password: 'fixture',
        );
        expect(posts, ['POST /v1/account/delete']);
        h.api.sessions.clear();
        h.store.refuseRenewal = true;
        await h.c.refreshDevices();
        await pumpEventQueue();
        expect(h.c.isSignedIn, isFalse);
        expect(
          h.store.causes,
          contains(SessionEndCause.deletedAccount),
          reason:
              'initial=${error?.messageKey}, final=${h.c.notice?.messageKey}, purges=${h.store.purges}',
        );
      });
    }
    for (final order in ['old', 'only-open', 'new']) {
      test('503 and proof on wire = $order', () async {
        final h = await _start();
        final open = Completer<void>();
        final written = Completer<void>();
        final allowWrite = Completer<void>();
        final allowRead = Completer<void>();
        final trace = <String>[];
        h.api.useListClient = true;
        h.api.viaClient = ApiClient(
          baseUri: Uri.parse('https://fixture.invalid/'),
          transport: IoApiHttpTransport(
            client: MemoryHttpClient(() async {
              if (!open.isCompleted) {
                trace.add('opening');
                open.complete();
              }
              await allowWrite.future;
              return MemoryHttpRequest(() async {
                trace.add('GET sent');
                if (!written.isCompleted) written.complete();
                await allowRead.future;
                final response = MemoryHttpResponse();
                response.headers.set('cache-control', 'no-store');
                response.controller.add(
                  utf8.encode('{"limit":3,"devices":[]}'),
                );
                unawaited(response.controller.close());
                trace.add('GET 200');
                return response;
              });
            }),
          ),
        );
        Future<void>? devices;
        if (order != 'new') {
          devices = h.c.refreshDevices();
          await open.future.timeout(const Duration(seconds: 3));
        }
        if (order == 'old') {
          allowWrite.complete();
          await written.future.timeout(const Duration(seconds: 3));
        }
        h.api.down['deletion'] = refusal(503);
        final problem = await h.c.requestAccountDeletion(
          h.c.sessionIdentity!,
          password: 'fixture',
        );
        expect(problem?.messageKey, 'account.deletionFailed');
        trace.add('POST 503');
        devices ??= h.c.refreshDevices();
        if (order != 'old') allowWrite.complete();
        await written.future.timeout(const Duration(seconds: 3));
        allowRead.complete();
        await devices;
        expect(h.c.deviceList.limit, 3);
        expect(h.c.isSignedIn, isTrue);
        expect(
          trace,
          order == 'old'
              ? ['opening', 'GET sent', 'POST 503', 'GET 200']
              : (order == 'new'
                    ? ['POST 503', 'opening', 'GET sent', 'GET 200']
                    : ['opening', 'POST 503', 'GET sent', 'GET 200']),
        );
        h.api.useListClient = false;
        h.api.sessions.clear();
        h.store.refuseRenewal = true;
        await h.c.refreshDevices();
        await pumpEventQueue();
        expect(h.c.isSignedIn, isFalse);
        expect(
          h.store.causes,
          order == 'old'
              ? [SessionEndCause.deletedAccount, SessionEndCause.voluntary]
              : [SessionEndCause.expired],
          reason:
              '$trace, notice=${h.c.notice?.messageKey}, purges=${h.store.purges}',
        );
      });
    }

    for (final body in [
      'valid',
      'utf8',
      'dropped',
      'wait',
      'without-headers',
    ]) {
      test('accepted at 202, body = $body', () async {
        final h = await _start();
        final response = MemoryHttpResponse(statusCode: 202);
        response.headers.set('cache-control', 'no-store');
        switch (body) {
          case 'valid':
            response.controller.add(
              utf8.encode('{"status":"deletion_pending"}'),
            );
          case 'utf8':
            response.controller.add([0xff]);
          case 'dropped':
            response.controller.add(utf8.encode('{"status":'));
            response.controller.addError(
              const HttpException('Body interrupted'),
            );
          case 'wait':
            response.controller.add(utf8.encode('{"status":'));
        }
        if (body != 'wait') unawaited(response.controller.close());
        int posts = 0;
        h.api.viaClient = ApiClient(
          baseUri: Uri.parse('https://fixture.invalid/'),
          transport: IoApiHttpTransport(
            requestTimeout: const Duration(milliseconds: 600),
            client: MemoryHttpClient(
              () async => MemoryHttpRequest(() async {
                posts++;
                if (body == 'without-headers') {
                  throw const HttpException('No answer');
                }
                return response;
              }),
            ),
          ),
        );
        final error = await h.c.requestAccountDeletion(
          h.c.sessionIdentity!,
          password: 'fixture',
        );
        if (body == 'wait') unawaited(response.controller.close());
        expect(posts, 1);
        await pumpEventQueue();
        if (body == 'without-headers') {
          expect(error?.messageKey, 'account.deletionFailed');
          expect(h.store.causes, isEmpty);
          expect(h.c.isSignedIn, isTrue);
          return;
        }
        expect(
          (error?.messageKey, h.c.isSignedIn, h.c.notice?.messageKey),
          (null, false, 'account.deletionAccepted'),
          reason: 'causes=${h.store.causes}, purges=${h.store.purges}',
        );
        expect(h.store.causes, contains(SessionEndCause.deletedAccount));
      });
    }
  });
}
