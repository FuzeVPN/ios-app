import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/hedged_http_open.dart';

void main() {
  test('selection cancels only the pending losing opening', () async {
    final primary = Completer<String>();
    var cancelledPrimary = 0;
    var cancelledAlternate = 0;
    final result = const HedgedHttpOpen(hedgeDelay: Duration(milliseconds: 1))
        .open<String>(
          primary: () => primary.future,
          alternate: () async => 'selected',
          abort: (_) {},
          timeout: const Duration(seconds: 1),
          cancelPrimary: () => cancelledPrimary++,
          cancelAlternate: () => cancelledAlternate++,
        );
    expect(await result, 'selected');
    expect(cancelledPrimary, 1);
    expect(cancelledAlternate, 0);
    primary.completeError(const SocketException('cancelled losing opening'));
  });

  test(
    'deadline cancels both pending openings and tolerates cleanup errors',
    () async {
      final primary = Completer<String>();
      final alternate = Completer<String>();
      var alternateCancelled = false;
      final result = const HedgedHttpOpen(hedgeDelay: Duration(milliseconds: 1))
          .open<String>(
            primary: () => primary.future,
            alternate: () => alternate.future,
            abort: (_) {},
            timeout: const Duration(milliseconds: 20),
            cancelPrimary: () => throw StateError('synthetic cleanup error'),
            cancelAlternate: () => alternateCancelled = true,
          );
      await expectLater(result, throwsA(isA<TimeoutException>()));
      expect(alternateCancelled, isTrue);
      primary.completeError(const SocketException('cancelled primary'));
      alternate.completeError(const SocketException('cancelled alternate'));
    },
  );

  test('une ouverture primaire rapide ne lance pas la seconde', () async {
    var primaryCalls = 0;
    var alternateCalls = 0;
    final String value =
        await const HedgedHttpOpen(
          hedgeDelay: Duration(milliseconds: 2),
        ).open<String>(
          primary: () async {
            primaryCalls++;
            return 'ipv4';
          },
          alternate: () async {
            alternateCalls++;
            return 'ipv6';
          },
          abort: (_) {},
          timeout: const Duration(seconds: 1),
        );

    expect(value, 'ipv4');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(primaryCalls, 1);
    expect(alternateCalls, 0);
  });

  test(
    'une seconde ouverture peut gagner et le premier socket est abandonné',
    () async {
      final Completer<String> primary = Completer<String>();
      final List<String> abandoned = <String>[];
      var alternateCalls = 0;
      final Future<String> result =
          const HedgedHttpOpen(
            hedgeDelay: Duration(milliseconds: 1),
          ).open<String>(
            primary: () => primary.future,
            alternate: () async {
              alternateCalls++;
              return 'ipv6';
            },
            abort: abandoned.add,
            timeout: const Duration(seconds: 1),
          );

      expect(await result, 'ipv6');
      expect(alternateCalls, 1);
      primary.complete('ipv4');
      await Future<void>.delayed(Duration.zero);
      expect(abandoned, <String>['ipv4']);
    },
  );

  test('un seul chemin disponible reste utilisable', () async {
    final Completer<String> unavailable = Completer<String>();
    final String value =
        await const HedgedHttpOpen(
          hedgeDelay: Duration(milliseconds: 1),
        ).open<String>(
          primary: () => unavailable.future,
          alternate: () async => 'ipv6-only',
          abort: (_) {},
          timeout: const Duration(seconds: 1),
        );

    expect(value, 'ipv6-only');
    unavailable.completeError(StateError('unused IPv4 connection'));
  });

  test('deux échecs conservent l erreur de l ouverture primaire', () async {
    final Completer<String> primary = Completer<String>();
    final Completer<String> alternate = Completer<String>();
    final Future<String> result =
        const HedgedHttpOpen(
          hedgeDelay: Duration(milliseconds: 1),
        ).open<String>(
          primary: () => primary.future,
          alternate: () => alternate.future,
          abort: (_) {},
          timeout: const Duration(seconds: 1),
        );

    await Future<void>.delayed(const Duration(milliseconds: 5));
    alternate.completeError(StateError('alternate failure'));
    primary.completeError(StateError('primary failure'));
    await expectLater(
      result,
      throwsA(
        isA<StateError>().having(
          (StateError error) => error.message,
          'message',
          'primary failure',
        ),
      ),
    );
  });

  test('a primary failure before the hedge delay is reported at once and '
      'never starts the alternate', () async {
    var alternateCalls = 0;
    var cancelledAlternate = 0;
    final Future<String> result =
        const HedgedHttpOpen(hedgeDelay: Duration(seconds: 30)).open<String>(
          primary: () async => throw StateError('primary failure'),
          alternate: () async {
            alternateCalls++;
            return 'unused';
          },
          abort: (_) {},
          timeout: const Duration(seconds: 60),
          cancelAlternate: () => cancelledAlternate++,
        );
    await expectLater(
      result,
      throwsA(
        isA<StateError>().having(
          (StateError error) => error.message,
          'message',
          'primary failure',
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(alternateCalls, 0);
    expect(cancelledAlternate, 1);
  });

  test('a primary failure after the alternate started waits for the '
      'alternate, which can still win', () async {
    final Completer<String> primary = Completer<String>();
    final Completer<String> alternate = Completer<String>();
    var settled = false;
    final Future<String> result =
        const HedgedHttpOpen(
          hedgeDelay: Duration(milliseconds: 1),
        ).open<String>(
          primary: () => primary.future,
          alternate: () => alternate.future,
          abort: (_) {},
          timeout: const Duration(seconds: 5),
        );
    unawaited(
      result.then<void>(
        (_) => settled = true,
        onError: (Object _) {
          settled = true;
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    primary.completeError(StateError('primary failure'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(settled, isFalse);
    alternate.complete('ipv6');
    expect(await result, 'ipv6');
  });

  for (final alternateRank in [1, 2]) {
    test('two failures, primary first: the alternate error is reported only '
        'when ranked higher (alternate rank $alternateRank)', () async {
      final Completer<String> primary = Completer<String>();
      final Completer<String> alternate = Completer<String>();
      final Future<String> result =
          const HedgedHttpOpen(
            hedgeDelay: Duration(milliseconds: 1),
          ).open<String>(
            primary: () => primary.future,
            alternate: () => alternate.future,
            abort: (_) {},
            timeout: const Duration(seconds: 5),
            errorRank: (Object error) =>
                (error as StateError).message == 'alternate failure'
                ? alternateRank
                : 1,
          );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      primary.completeError(StateError('primary failure'));
      await Future<void>.delayed(Duration.zero);
      alternate.completeError(StateError('alternate failure'));
      await expectLater(
        result,
        throwsA(
          isA<StateError>().having(
            (StateError error) => error.message,
            'message',
            alternateRank > 1 ? 'alternate failure' : 'primary failure',
          ),
        ),
      );
    });
  }

  test('the selected opening failure retains its own stack trace', () async {
    final primary = Completer<String>();
    final alternate = Completer<String>();
    final started = Completer<void>();
    final selected = StateError('alternate');
    final trace = StackTrace.fromString('alternate trace');
    final result = const HedgedHttpOpen(hedgeDelay: Duration.zero).open<String>(
      primary: () => primary.future,
      alternate: () {
        started.complete();
        return alternate.future;
      },
      abort: (_) {},
      timeout: const Duration(seconds: 5),
      errorRank: (error) => identical(error, selected) ? 2 : 1,
    );
    await started.future;
    alternate.completeError(selected, trace);
    primary.completeError(StateError('primary'));
    try {
      await result;
      fail('both openings failed');
    } catch (error, stackTrace) {
      expect(error, same(selected));
      expect(stackTrace, same(trace));
    }
  });

  test('le délai global abandonne les ouvertures qui arrivent tard', () async {
    final Completer<String> primary = Completer<String>();
    final Completer<String> alternate = Completer<String>();
    final List<String> abandoned = <String>[];
    final Future<String> result =
        const HedgedHttpOpen(
          hedgeDelay: Duration(milliseconds: 1),
        ).open<String>(
          primary: () => primary.future,
          alternate: () => alternate.future,
          abort: abandoned.add,
          timeout: const Duration(milliseconds: 20),
        );

    await expectLater(result, throwsA(isA<TimeoutException>()));
    primary.complete('primary late');
    alternate.complete('alternate late');
    await Future<void>.delayed(Duration.zero);
    expect(abandoned, containsAll(<String>['primary late', 'alternate late']));
  });

  test(
    'seule l ouverture sélectionnée envoie en-têtes et corps HTTP',
    () async {
      final HttpServer server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => server.close(force: true));
      final Completer<void> firstSocketConnected = Completer<void>();
      final Completer<void> releaseFirstSocket = Completer<void>();
      var factoryCalls = 0;
      final HttpClient client = HttpClient()
        ..connectionFactory = (Uri _, String? proxyHost, int? proxyPort) async {
          expect(proxyHost, isNull);
          expect(proxyPort, isNull);
          final bool delaySocket = factoryCalls++ == 0;
          final ConnectionTask<Socket> task = await Socket.startConnect(
            InternetAddress.loopbackIPv4,
            server.port,
          );
          final Future<Socket> socket = task.socket.then((Socket value) async {
            if (delaySocket) {
              firstSocketConnected.complete();
              await releaseFirstSocket.future;
            }
            return value;
          });
          return ConnectionTask.fromSocket<Socket>(socket, task.cancel);
        };
      final IoApiHttpTransport transport = IoApiHttpTransport(
        client: client,
        opener: const HedgedHttpOpen(hedgeDelay: Duration(milliseconds: 2)),
        requestTimeout: const Duration(seconds: 1),
      );
      addTearDown(transport.close);
      final List<HttpRequest> requests = <HttpRequest>[];
      final Future<void> served = server.listen((HttpRequest request) async {
        requests.add(request);
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer secret',
        );
        expect(await utf8.decoder.bind(request).join(), '{"safe":true}');
        request.response.statusCode = HttpStatus.ok;
        request.response.write('ok');
        await request.response.close();
      }).asFuture<void>();

      final Future<ApiHttpResponse> response = transport.send(
        ApiHttpRequest(
          method: 'POST',
          uri: Uri.parse('http://example.test:${server.port}/v1/locations'),
          headers: const <String, String>{
            'authorization': 'Bearer secret',
            'content-type': 'application/json',
          },
          body: '{"safe":true}',
        ),
      );

      await firstSocketConnected.future;
      final ApiHttpResponse received = await response;
      expect(received.statusCode, HttpStatus.ok);
      expect(received.body, 'ok');
      expect(factoryCalls, 2);
      expect(requests, hasLength(1));
      releaseFirstSocket.complete();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(requests, hasLength(1));
      await server.close(force: true);
      await served;
    },
  );
}
