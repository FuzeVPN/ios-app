// In-memory request doubles are closed by the transport; every response
// controller is closed in the owning test's finally block.
// ignore_for_file: close_sinks

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fuzevpn_ios/core/api_client.dart';

class MemoryHttpClient implements HttpClient {
  MemoryHttpClient(this.openRequest);
  final Future<HttpClientRequest> Function() openRequest;
  bool closed = false;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => openRequest();

  @override
  void close({bool force = false}) => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryHttpRequest implements HttpClientRequest {
  MemoryHttpRequest(this.respond);
  final Future<HttpClientResponse> Function() respond;
  final List<int> bytes = [];
  int closeCalls = 0;
  int aborts = 0;

  @override
  bool followRedirects = true;

  @override
  bool persistentConnection = true;

  @override
  final MemoryHttpHeaders headers = MemoryHttpHeaders();

  @override
  void add(List<int> data) => bytes.addAll(data);

  @override
  Future<HttpClientResponse> close() {
    closeCalls++;
    return respond();
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) => aborts++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> values = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = [value.toString()];
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    values.forEach(action);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  MemoryHttpResponse({
    this.statusCode = 200,
    Future<void> Function()? cleanup,
  }) {
    controller = StreamController<List<int>>(
      onCancel: () {
        cancelled = true;
        return cleanup?.call();
      },
    );
    // Create done in the test zone. On cancellation before the first read
    // of done, the SDK otherwise returns a root-zone future from close().
    unawaited(controller.done);
  }

  late final StreamController<List<int>> controller;
  bool cancelled = false;

  @override
  final int statusCode;

  @override
  final HttpHeaders headers = MemoryHttpHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The response status and a prefix of the body reach the transport. Only the
/// first response waits. Any duplicate POST gets a complete refusal at once.
class HeldHttpRefusal {
  HeldHttpRefusal(this.status) {
    transport = IoApiHttpTransport(
      client: MemoryHttpClient(
        () async => MemoryHttpRequest(() async {
          requestsClosed++;
          final response = MemoryHttpResponse(statusCode: status);
          if (status == 429) response.headers.set('retry-after', '300');
          response.controller.add(utf8.encode('{'));
          if (requestsClosed == 1) {
            _held = response;
          } else {
            response.controller.add(utf8.encode('}'));
            unawaited(response.controller.close());
          }
          return response;
        }),
      ),
    );
  }
  final int status;
  int requestsClosed = 0;
  late final MemoryHttpResponse _held;
  late final IoApiHttpTransport transport;
  bool get reading => _held.controller.hasListener;

  Future<void> send() async {
    await ApiClient(
      transport: transport,
      baseUri: Uri.parse('https://fixture.invalid/'),
    ).renewOpenVpnProfile(
      token: 'test',
      deviceId: 'device-current',
      csrPem: 'test-csr',
    );
  }

  Future<void> release() async {
    _held.controller.add(utf8.encode('}'));
    await _held.controller.close();
    transport.close();
  }
}

/// A pending HTTP opening for the controller's mutation tests. Track body
/// writes even on a request that was aborted before close().
class DelayedHttpOpening {
  final opening = Completer<void>();
  final opened = Completer<void>();
  final _requests = <MemoryHttpRequest>[];
  int requestsClosed = 0;
  int get bytes => _requests.fold(0, (n, request) => n + request.bytes.length);
  int get aborts => _requests.fold(0, (n, request) => n + request.aborts);

  Future<void> send() async {
    await sendWith(
      (api) => api.renewOpenVpnProfile(
        token: 'test',
        deviceId: 'device-current',
        csrPem: 'test-csr',
      ),
    );
  }

  Future<T> sendWith<T>(Future<T> Function(ApiClient api) request) async {
    final transport = IoApiHttpTransport(
      client: MemoryHttpClient(() async {
        if (!opening.isCompleted) opening.complete();
        await opened.future;
        final outbound = MemoryHttpRequest(() async {
          requestsClosed++;
          final response = MemoryHttpResponse(statusCode: 402);
          response.controller.add(utf8.encode('{}'));
          unawaited(response.controller.close());
          return response;
        });
        _requests.add(outbound);
        return outbound;
      }),
    );
    try {
      return await request(
        ApiClient(
          transport: transport,
          baseUri: Uri.parse('https://fixture.invalid/'),
        ),
      );
    } finally {
      transport.close();
    }
  }
}
