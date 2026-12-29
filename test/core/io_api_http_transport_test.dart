// In-memory request doubles are closed by the transport; every response
// controller is closed in the owning test's finally block.
// ignore_for_file: close_sinks

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

import '../support/http_transport_doubles.dart';

final Matcher _timeout = throwsA(
  isA<ApiNetworkException>().having((e) => e.code, 'code', 'network_timeout'),
);

Matcher _timedOut({required bool definitelyNotSent}) => throwsA(
  isA<ApiNetworkException>()
      .having((e) => e.code, 'code', 'network_timeout')
      .having(
        (e) => e.definitelyNotSent,
        'definitelyNotSent',
        definitelyNotSent,
      ),
);

ApiHttpRequest _post() => ApiHttpRequest(
  method: 'POST',
  uri: Uri.parse('https://fixture.invalid/v1/example'),
  headers: const {'Content-Type': 'application/json'},
  body: '{"value":"été🔒"}',
);

void main() {
  test('continuous chunks cannot extend the total deadline', () async {
    final response = MemoryHttpResponse();
    final outgoing = MemoryHttpRequest(() async => response);
    final client = MemoryHttpClient(() async => outgoing);
    final transport = IoApiHttpTransport(
      client: client,
      requestTimeout: const Duration(milliseconds: 180),
    );
    final chunks = Timer.periodic(const Duration(milliseconds: 25), (_) {
      response.controller.add([32]);
    });
    final watch = Stopwatch()..start();
    try {
      await expectLater(transport.send(_post()), _timeout);
      expect(watch.elapsedMilliseconds, lessThan(700));
      expect(response.cancelled, isTrue);
      expect(outgoing.closeCalls, 1);
      expect(utf8.decode(outgoing.bytes), _post().body);
      expect(client.closed, isFalse);
    } finally {
      chunks.cancel();
      await response.controller.close();
      transport.close();
    }
  });

  test('opening, headers and body share the same deadline', () async {
    final response = MemoryHttpResponse();
    final outgoing = MemoryHttpRequest(() async {
      await Future<void>.delayed(const Duration(milliseconds: 70));
      return response;
    });
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async {
        await Future<void>.delayed(const Duration(milliseconds: 70));
        return outgoing;
      }),
      requestTimeout: const Duration(milliseconds: 200),
    );
    final finish = Timer(const Duration(milliseconds: 280), () {
      unawaited(response.controller.close());
    });
    try {
      await expectLater(transport.send(_post()), _timeout);
      expect(response.cancelled, isTrue);
      expect(outgoing.closeCalls, 1);
    } finally {
      finish.cancel();
      await response.controller.close();
      transport.close();
    }
  });

  test('late opening is aborted before any HTTP write', () async {
    final opening = Completer<HttpClientRequest>();
    final outgoing = MemoryHttpRequest(() => throw StateError('must not send'));
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() => opening.future),
      requestTimeout: const Duration(milliseconds: 40),
    );
    try {
      await expectLater(
        transport.send(_post()),
        _timedOut(definitelyNotSent: true),
      );
      opening.complete(outgoing);
      await Future<void>.delayed(Duration.zero);
      expect(outgoing.aborts, greaterThan(0));
      expect(outgoing.headers.values, isEmpty);
      expect(outgoing.bytes, isEmpty);
      expect(outgoing.closeCalls, 0);
    } finally {
      transport.close();
    }
  });

  test('late headers still cause the body stream to be cancelled', () async {
    final headers = Completer<HttpClientResponse>();
    final response = MemoryHttpResponse();
    final outgoing = MemoryHttpRequest(() => headers.future);
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async => outgoing),
      requestTimeout: const Duration(milliseconds: 40),
    );
    try {
      await expectLater(
        transport.send(_post()),
        _timedOut(definitelyNotSent: false),
      );
      expect(outgoing.aborts, greaterThan(0));
      headers.complete(response);
      await Future<void>.delayed(Duration.zero);
      expect(response.cancelled, isTrue);
      expect(outgoing.closeCalls, 1);
    } finally {
      await response.controller.close();
      transport.close();
    }
  });

  test(
    'an opening that reports its own timeout never sent a request',
    () async {
      final transport = IoApiHttpTransport(
        client: MemoryHttpClient(
          () async => throw const ApiNetworkException(code: 'network_timeout'),
        ),
      );
      addTearDown(transport.close);
      await expectLater(
        transport.send(_post()),
        _timedOut(definitelyNotSent: true),
      );
    },
  );

  test('a bodyless request may have been sent once close starts', () async {
    final outgoing = MemoryHttpRequest(
      () async => throw TimeoutException('response'),
    );
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async => outgoing),
    );
    addTearDown(transport.close);
    await expectLater(
      transport.send(
        ApiHttpRequest(method: 'DELETE', uri: _post().uri, headers: const {}),
      ),
      _timedOut(definitelyNotSent: false),
    );
    expect(outgoing.closeCalls, 1);
  });

  test(
    'an invalidated POST aborts before add, leaving another alone',
    () async {
      final operation = SessionOperation();
      final pending = DelayedHttpOpening();
      final other = DelayedHttpOpening();
      final cancelled = expectLater(
        ApiRequestDeadline.run(
          const Duration(seconds: 10),
          pending.send,
          beforeWrite: operation.check,
        ),
        throwsA(isA<SessionOperationCancelled>()),
      );
      final refused = expectLater(
        other.send(),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 402)),
      );
      await pending.opening.future;
      await other.opening.future;
      operation.invalidate();
      pending.opened.complete();
      other.opened.complete();
      await cancelled;
      await refused;
      expect(pending.aborts, greaterThan(0));
      expect(pending.bytes, 0);
      expect(pending.requestsClosed, 0);
      expect(other.bytes, greaterThan(0));
      expect(other.requestsClosed, 1);
    },
  );

  test(
    'an invalidated DELETE aborts before close without a deadline',
    () async {
      final operation = SessionOperation();
      final opening = Completer<HttpClientRequest>();
      final outgoing = MemoryHttpRequest(
        () => throw StateError('must not send'),
      );
      final transport = IoApiHttpTransport(
        client: MemoryHttpClient(() => opening.future),
      );
      addTearDown(transport.close);
      final client = ApiClient(
        transport: transport,
        baseUri: Uri.parse('https://fixture.invalid/'),
      );
      final cancelled = expectLater(
        ApiRequestDeadline.guarded(
          () => client.revokeOpenVpnProfile(token: 'test', deviceId: 'device'),
          beforeWrite: operation.check,
        ),
        throwsA(isA<SessionOperationCancelled>()),
      );
      operation.invalidate();
      opening.complete(outgoing);
      await cancelled;
      expect(outgoing.aborts, greaterThan(0));
      expect(outgoing.bytes, isEmpty);
      expect(outgoing.closeCalls, 0);
    },
  );

  for (final when in ['opening', 'commit', 'sent']) {
    test('audit9 registration intent and cancellation during $when', () async {
      final operation = SessionOperation();
      final opening = DelayedHttpOpening();
      final marking = Completer<void>();
      final committed = Completer<void>();
      final request = opening.sendWith(
        (api) => ApiRequestDeadline.guarded(
          () => ApiRequestDeadline.prepareBeforeWrite(
            api,
            () => api.registerDevice(
              token: 'test',
              name: 'fixture',
              publicKey: 'fixture',
              locationId: 'frankfurt-02',
            ),
            prepare: () async {
              marking.complete();
              await committed.future;
            },
          ),
          beforeWrite: operation.check,
        ),
      );
      final finished = expectLater(
        request,
        throwsA(
          when == 'sent'
              ? isA<ApiException>()
              : isA<SessionOperationCancelled>(),
        ),
      );
      await opening.opening.future;
      expect(marking.isCompleted, isFalse);
      if (when == 'opening') operation.invalidate();
      opening.opened.complete();
      if (when != 'opening') {
        await marking.future;
        expect(opening.bytes, 0);
        if (when == 'commit') operation.invalidate();
      }
      committed.complete();
      await finished;
      expect(marking.isCompleted, when != 'opening');
      expect(opening.requestsClosed, when == 'sent' ? 1 : 0);
      expect(opening.bytes, when == 'sent' ? greaterThan(0) : equals(0));
    });
  }

  test('nested guards run exactly once before a successful POST', () async {
    final response = MemoryHttpResponse();
    unawaited(response.controller.close());
    final outgoing = MemoryHttpRequest(() async => response);
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async => outgoing),
    );
    addTearDown(transport.close);
    final calls = <String>[];
    await ApiRequestDeadline.guarded(
      () => ApiRequestDeadline.run(
        const Duration(seconds: 10),
        () => transport.send(_post()),
        beforeWrite: () => calls.add('inner'),
      ),
      beforeWrite: () => calls.add('outer'),
    );
    expect(calls, ['outer', 'inner']);
    expect(outgoing.closeCalls, 1);
    expect(utf8.decode(outgoing.bytes), _post().body);
  });

  testWidgets('a shorter deadline preserves an incomplete refusal', (
    tester,
  ) async {
    final response = MemoryHttpResponse(statusCode: 429);
    response.headers.set('Retry-After', '300');
    final outgoing = MemoryHttpRequest(() async => response);
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async => outgoing),
    );
    addTearDown(transport.close);
    final result = ApiRequestDeadline.run(
      const Duration(seconds: 10),
      () async {
        await Future<void>.value();
        return transport.send(_post());
      },
    );
    await tester.pump(const Duration(seconds: 10));
    expect(response.cancelled, isTrue);
    final refusal = await result;
    expect(refusal.statusCode, 429);
    expect(refusal.header('retry-after'), '300');
    expect(outgoing.closeCalls, 1);
    await response.controller.close();
  });

  testWidgets('an expired call cannot start IO after the fallback', (
    tester,
  ) async {
    var opens = 0;
    final delayed = Completer<void>();
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async {
        opens++;
        throw StateError('too late');
      }),
    );
    addTearDown(transport.close);
    final settled = Completer<ApiHttpResponse>();
    final result = ApiRequestDeadline.run(
      const Duration(seconds: 10),
      () async {
        await delayed.future;
        settled.complete(transport.send(_post()));
      },
    );
    final timeout = expectLater(result, _timeout);
    await tester.pump(const Duration(seconds: 10));
    await timeout;
    final late = expectLater(
      settled.future,
      _timedOut(definitelyNotSent: true),
    );
    delayed.complete();
    await tester.pump();
    await late;
    expect(opens, 0);
  });

  testWidgets('a shorter deadline is isolated from other requests', (
    tester,
  ) async {
    final first = MemoryHttpResponse();
    final second = MemoryHttpResponse();
    var opens = 0;
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async {
        final response = opens++ == 0 ? first : second;
        return MemoryHttpRequest(() async => response);
      }),
    );
    addTearDown(transport.close);
    final limited = expectLater(
      ApiRequestDeadline.run(
        const Duration(seconds: 10),
        () => transport.send(_post()),
      ),
      _timedOut(definitelyNotSent: false),
    );
    final normal = transport.send(_post());
    await tester.pump(const Duration(seconds: 11));
    await limited;
    expect(first.cancelled, isTrue);
    expect(second.cancelled, isFalse);
    second.controller.add(utf8.encode('ok'));
    await second.controller.close();
    expect((await normal).body, 'ok');
    await first.controller.close();
  });

  test(
    'slow failing cancellation cannot postpone or escape the timeout',
    () async {
      final cleanup = Completer<void>();
      final response = MemoryHttpResponse(cleanup: () => cleanup.future);
      final outgoing = MemoryHttpRequest(() async => response);
      final transport = IoApiHttpTransport(
        client: MemoryHttpClient(() async => outgoing),
        requestTimeout: const Duration(milliseconds: 40),
      );
      try {
        await expectLater(transport.send(_post()), _timeout);
        expect(response.cancelled, isTrue);
        expect(cleanup.isCompleted, isFalse);
        cleanup.completeError(StateError('fixture cleanup failure'));
        await Future<void>.delayed(Duration.zero);
      } finally {
        await response.controller.close();
        transport.close();
      }
    },
  );

  test(
    'one expired request does not close an independent concurrent request',
    () async {
      final first = MemoryHttpResponse();
      final second = MemoryHttpResponse();
      var calls = 0;
      final client = MemoryHttpClient(() async {
        calls++;
        if (calls == 1) return MemoryHttpRequest(() async => first);
        return MemoryHttpRequest(() async {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          second.controller.add(utf8.encode('ok'));
          unawaited(second.controller.close());
          return second;
        });
      });
      final transport = IoApiHttpTransport(
        client: client,
        requestTimeout: const Duration(milliseconds: 180),
      );
      try {
        final firstResult = expectLater(transport.send(_post()), _timeout);
        await Future<void>.delayed(const Duration(milliseconds: 90));
        final secondResult = transport.send(_post());
        await firstResult;
        expect((await secondResult).body, 'ok');
        expect(client.closed, isFalse);
        expect(calls, 2);
      } finally {
        await first.controller.close();
        await second.controller.close();
        transport.close();
      }
    },
  );

  test('successful UTF-8 response has no later deadline abort', () async {
    final response = MemoryHttpResponse();
    final body = utf8.encode('été🔒');
    response.controller.add(body.sublist(0, 2));
    response.controller.add(body.sublist(2));
    unawaited(response.controller.close());
    final outgoing = MemoryHttpRequest(() async => response);
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async => outgoing),
      requestTimeout: const Duration(milliseconds: 80),
    );
    try {
      expect((await transport.send(_post())).body, 'été🔒');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(outgoing.aborts, 0);
      expect(outgoing.closeCalls, 1);
    } finally {
      await response.controller.close();
      transport.close();
    }
  });

  test('a reused byte buffer preserves a split UTF-8 sequence', () async {
    final response = MemoryHttpResponse();
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(
        () async => MemoryHttpRequest(() async => response),
      ),
    );
    addTearDown(transport.close);
    final pending = transport.send(_post());
    final buffer = utf8.encode('AB');
    buffer[1] = 0xc3;
    response.controller.add(buffer);
    // Let the reader consume the first fragment before reusing its storage.
    await Future<void>.delayed(Duration.zero);
    buffer[0] = 0xa9;
    buffer[1] = 0x42;
    response.controller.add(buffer);
    await response.controller.close();
    expect((await pending).body, 'AéB');
  });

  test('the byte limit spans chunks and discards a partial refusal', () async {
    final response = MemoryHttpResponse(statusCode: 429);
    response.headers.set('Retry-After', '60');
    response.controller
      ..add(utf8.encode('{"error":"rate_limited"}'))
      ..add(List<int>.filled(1024 * 1024, 32));
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(
        () async => MemoryHttpRequest(() async => response),
      ),
    );
    try {
      final result = await transport.send(_post());
      expect(result.statusCode, 429);
      expect(result.header('retry-after'), '60');
      expect(result.body, isEmpty);
      expect(response.cancelled, isTrue);
    } finally {
      await response.controller.close();
      transport.close();
    }
  });

  for (final size in [1024 * 1024, 1024 * 1024 + 1]) {
    test('response byte limit boundary: $size', () async {
      final response = MemoryHttpResponse();
      response.controller.add(List<int>.filled(size, 32));
      unawaited(response.controller.close());
      final transport = IoApiHttpTransport(
        client: MemoryHttpClient(
          () async => MemoryHttpRequest(() async => response),
        ),
      );
      try {
        if (size == 1024 * 1024) {
          expect((await transport.send(_post())).body.length, size);
        } else {
          await expectLater(
            transport.send(_post()),
            throwsA(isA<ApiProtocolException>()),
          );
          expect(response.cancelled, isTrue);
        }
      } finally {
        await response.controller.close();
        transport.close();
      }
    });
  }

  // A04-transport-01: an error body over the budget is not a payload. Reading
  // stops at the budget (the stream below never ends) and the status stays.
  for (final status in [302, 429, 503]) {
    test('a $status body over the byte limit keeps its status', () async {
      final response = MemoryHttpResponse(statusCode: status);
      response.controller.add(List<int>.filled(1024 * 1024 + 1, 32));
      final transport = IoApiHttpTransport(
        client: MemoryHttpClient(
          () async => MemoryHttpRequest(() async => response),
        ),
        requestTimeout: const Duration(seconds: 5),
      );
      try {
        final result = await transport.send(_post());
        expect(result.statusCode, status);
        expect(result.body, isEmpty);
        expect(response.cancelled, isTrue);
      } finally {
        await response.controller.close();
        transport.close();
      }
    });

    // Review round 2: a framing or connection failure of an error body, or
    // an error body still pending at the deadline, keeps the status as well.
    test('a $status body failing mid-stream keeps its status', () async {
      final response = MemoryHttpResponse(statusCode: status);
      response.controller
        ..add(ascii.encode('{"error":"rate_limited"'))
        ..addError(
          const HttpException('Connection closed while receiving data'),
        );
      final transport = IoApiHttpTransport(
        client: MemoryHttpClient(
          () async => MemoryHttpRequest(() async => response),
        ),
        requestTimeout: const Duration(seconds: 5),
      );
      try {
        final result = await transport.send(_post());
        expect(result.statusCode, status);
        expect(result.body, isEmpty);
      } finally {
        await response.controller.close();
        transport.close();
      }
    });

    test('a $status body pending at the deadline keeps its status', () async {
      final response = MemoryHttpResponse(statusCode: status);
      response.controller.add(ascii.encode('{"error":'));
      final transport = IoApiHttpTransport(
        client: MemoryHttpClient(
          () async => MemoryHttpRequest(() async => response),
        ),
        requestTimeout: const Duration(milliseconds: 150),
      );
      final watch = Stopwatch()..start();
      try {
        final result = await transport.send(_post());
        expect(result.statusCode, status);
        expect(result.body, isEmpty);
        expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(140));
        expect(watch.elapsedMilliseconds, lessThan(700));
        expect(response.cancelled, isTrue);
      } finally {
        await response.controller.close();
        transport.close();
      }
    });
  }

  test('a 200 body failing mid-stream stays a network failure', () async {
    final response = MemoryHttpResponse();
    response.controller
      ..add(ascii.encode('{"limit":2'))
      ..addError(const HttpException('Connection closed while receiving data'));
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(
        () async => MemoryHttpRequest(() async => response),
      ),
      requestTimeout: const Duration(seconds: 5),
    );
    try {
      await expectLater(
        transport.send(_post()),
        throwsA(
          isA<ApiNetworkException>()
              .having((e) => e.code, 'code', 'network_unavailable')
              .having((e) => e.statusCode, 'status', isNull),
        ),
      );
    } finally {
      await response.controller.close();
      transport.close();
    }
  });

  test('error headers after the deadline stay a timeout', () async {
    final headers = Completer<HttpClientResponse>();
    final response = MemoryHttpResponse(statusCode: 503);
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(
        () async => MemoryHttpRequest(() => headers.future),
      ),
      requestTimeout: const Duration(milliseconds: 60),
    );
    try {
      await expectLater(transport.send(_post()), _timeout);
      headers.complete(response);
      await Future<void>.delayed(Duration.zero);
      expect(response.cancelled, isTrue);
    } finally {
      await response.controller.close();
      transport.close();
    }
  });

  // Final review R1: close() blocks the isolate past the deadline, so the
  // error headers are handled before the global timeout can fire. Only the
  // deadline check made when the headers arrive keeps them a timeout.
  test('late error headers after a blocking close stay a timeout', () async {
    const requestTimeout = Duration(milliseconds: 200);
    final response = MemoryHttpResponse(statusCode: 503);
    final outgoing = MemoryHttpRequest(() {
      sleep(requestTimeout + const Duration(milliseconds: 50));
      return Future<HttpClientResponse>.value(response);
    });
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async => outgoing),
      requestTimeout: requestTimeout,
    );
    try {
      await expectLater(transport.send(_post()), _timeout);
      expect(response.cancelled, isTrue);
      expect(outgoing.closeCalls, 1);
    } finally {
      await response.controller.close();
      transport.close();
    }
  });
}
