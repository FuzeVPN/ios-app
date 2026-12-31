// A connection opened through a tunnel has no address left once it stops. iOS
// may leave it silent: the next request then waits for its whole timeout.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';

import 'fixtures/api_transport/synthetic_tls_fixture.dart';

class _Direct extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri uri, Map<String, String>? environment) =>
      'DIRECT';
}

/// A loopback API that numbers its connections and can leave them silent, as
/// the ones of a stopped tunnel: nothing is answered, nothing is closed.
class _Server {
  _Server(this.origin, Stream<Socket> connections, this._close) {
    connections.listen((Socket socket) {
      final int id = ++opened;
      final List<int> received = <int>[];
      socket.listen(
        (List<int> data) async {
          received.addAll(data);
          final String text = latin1.decode(received);
          if (!text.contains('\r\n\r\n')) return;
          received.clear();
          // The end of a chunked body is not a request of its own.
          if (!text.contains(' HTTP/1.1\r\n')) return;
          requests.add('$id ${text.split(' ')[1]}');
          final Completer<void>? held = holding;
          if (held != null) await held.future;
          if (silent.contains(id)) return;
          socket.write('HTTP/1.1 200 OK\r\ncontent-length: 2\r\n\r\n{}');
        },
        onError: (Object _) {},
        onDone: () {
          closed.add(id);
          socket.destroy();
        },
      );
      unawaited(socket.done.then<void>((Object? _) {}, onError: (Object _) {}));
    }, onError: (Object _) {});
  }

  static Future<_Server> bind({required bool secure}) async {
    if (!secure) {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      return _Server('http://127.0.0.1:${server.port}', server, server.close);
    }
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(syntheticCertificatePem))
      ..usePrivateKeyBytes(utf8.encode(syntheticPrivateKeyPem));
    final server = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    return _Server('https://localhost:${server.port}', server, server.close);
  }

  final String origin;
  final Future<void> Function() _close;
  int opened = 0;
  final Set<int> silent = <int>{};
  final Set<int> closed = <int>{};
  final List<String> requests = <String>[];
  Completer<void>? holding;

  /// The tunnel stopped: every connection opened until now goes silent.
  void tunnelStopped() =>
      silent.addAll(List<int>.generate(opened, (index) => index + 1));

  Future<void> close() => _close();
}

void main() {
  setUpAll(() {
    SecurityContext.defaultContext.setTrustedCertificatesBytes(
      utf8.encode(syntheticRootPem),
    );
  });

  Future<void> scenario(
    bool secure,
    Future<void> Function(
      _Server server,
      IoApiHttpTransport transport,
      Future<int> Function(String path) get,
    )
    body,
  ) => HttpOverrides.runWithHttpOverrides(() async {
    final server = await _Server.bind(secure: secure);
    final transport = IoApiHttpTransport(
      requestTimeout: const Duration(seconds: 2),
    );
    try {
      await body(server, transport, (String path) async {
        final response = await transport.send(
          ApiHttpRequest(
            method: 'GET',
            uri: Uri.parse('${server.origin}$path'),
            headers: const <String, String>{},
          ),
        );
        return response.statusCode;
      });
    } finally {
      transport.close();
      await server.close();
    }
  }, _Direct());

  Future<void> until(bool Function() condition) async {
    for (var wait = 0; wait < 200 && !condition(); wait++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(condition(), isTrue);
  }

  for (final secure in <bool>[false, true]) {
    final String scheme = secure ? 'https' : 'http';

    test('$scheme: a silent connection of the stopped tunnel is not taken '
        'again', () async {
      await scenario(secure, (server, transport, get) async {
        expect(await get('/before'), 200);
        expect(await get('/again'), 200);
        server.tunnelStopped();
        // At once: not even a turn of the event loop separates them.
        transport.dropIdleConnections();
        final watch = Stopwatch()..start();
        expect(await get('/after'), 200);
        expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
        expect(server.requests, ['1 /before', '1 /again', '2 /after']);
        // The next requests share the new connection as usual.
        expect(await get('/next'), 200);
        expect(server.requests.last, '2 /next');
        await until(() => server.closed.contains(1));
        expect(server.closed, {1});
      });
    });

    test('$scheme: a request in flight ends on its connection, which no other '
        'request takes', () async {
      await scenario(secure, (server, transport, get) async {
        final held = server.holding = Completer<void>();
        final Future<int> flying = get('/flying');
        await until(() => server.requests.isNotEmpty);
        server.holding = null;
        transport.dropIdleConnections();
        transport.dropIdleConnections();
        held.complete();
        expect(await flying, 200);
        expect(await get('/after'), 200);
        expect(server.requests, ['1 /flying', '2 /after']);
        await until(() => server.closed.contains(1));
      });
    });
  }

  test('the API client passes the request on to its transport', () async {
    await scenario(false, (server, transport, get) async {
      final ApiConnectionReuse api = ApiClient(
        baseUri: Uri.parse('https://api.example.test/'),
        transport: transport,
      );
      expect(await get('/before'), 200);
      api.dropIdleConnections();
      expect(await get('/after'), 200);
      expect(server.requests, ['1 /before', '2 /after']);
    });
  });

  test('a diagnostic report sharing the API transport leaves the connections '
      'of a stopped tunnel with it', () async {
    await scenario(false, (server, transport, get) async {
      final api = ApiClient(
        baseUri: Uri.parse('${server.origin}/'),
        transport: transport,
      );
      final diagnostics = DiagnosticService(
        transport: transport,
        baseUri: api.baseUri,
        scheduleRetries: false,
      );
      addTearDown(diagnostics.dispose);
      diagnostics
        ..setMetadata(const {'app_version': '1.2.3'})
        ..setSession(accountId: 'account', token: 'token');
      Future<void> report() => diagnostics.sendManual(
        diagnostics.prepareFull(snapshot: const {}, state: 'disconnected'),
      );
      expect(await get('/v1/locations'), 200);
      server.tunnelStopped();
      api.dropIdleConnections();
      await report();
      // The server answered: only its body is not a receipt.
      expect(diagnostics.lastFailure?.code, 'invalid_diagnostic_response');
      expect(server.requests, ['1 /v1/locations', '2 /v1/diagnostics']);
    });
  });

  test(
    'closing after entry and exit ends a request from before entry',
    () async {
      await scenario(false, (server, transport, get) async {
        final held = server.holding = Completer<void>();
        final flying = get('/before-entry');
        final ended = expectLater(flying, throwsA(isA<ApiNetworkException>()));
        try {
          await until(() => server.requests.isNotEmpty);
          server.holding = null;
          transport.dropIdleConnections();
          expect(await get('/vpn'), 200);
          transport.dropIdleConnections();
          expect(await get('/after-exit'), 200);
          expect(server.requests, [
            '1 /before-entry',
            '2 /vpn',
            '3 /after-exit',
          ]);
          transport.close();
          await ended.timeout(const Duration(seconds: 1));
        } finally {
          server.silent.add(1);
          held.complete();
        }
      });
    },
  );

  test('closing the transport also ends a request left on a replaced '
      'connection', () async {
    await scenario(false, (server, transport, get) async {
      server.holding = Completer<void>();
      final Future<int> flying = get('/flying');
      final Future<void> ended = expectLater(
        flying,
        throwsA(isA<ApiNetworkException>()),
      );
      await until(() => server.requests.isNotEmpty);
      transport.dropIdleConnections();
      final watch = Stopwatch()..start();
      transport.close();
      await ended;
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });
  });
}
