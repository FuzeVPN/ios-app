import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'api_exception.dart';

final Object _attemptKey = Object();

/// Failure of an owned opening, reduced to the layer it reached and the
/// address family. Host, address, port and message are never retained: they
/// would reach exported diagnostics. It stays an [IOException] so that route
/// fallback treats it as before.
final class _ApiSocketOpenFailure implements IOException {
  const _ApiSocketOpenFailure(this.stage, [this.family]);

  /// Before a TCP connection exists, the SDK reports a failed host lookup
  /// without an address and a failed connection with the address attempted.
  factory _ApiSocketOpenFailure.beforeConnection(
    Object error, {
    required bool resolving,
  }) => switch (error) {
    SocketException(address: null) when resolving =>
      const _ApiSocketOpenFailure('dns'),
    SocketException(:final address) => _ApiSocketOpenFailure(
      'connect',
      apiAddressFamily(address),
    ),
    _ => const _ApiSocketOpenFailure('connect'),
  };

  final String stage;
  final String? family;

  @override
  String toString() => 'ApiSocketOpenFailure(stage: $stage, family: $family)';
}

/// `ipv4` or `ipv6` for diagnostics, never the address itself.
String? apiAddressFamily(InternetAddress? address) => switch (address?.type) {
  InternetAddressType.IPv4 => 'ipv4',
  InternetAddressType.IPv6 => 'ipv6',
  _ => null,
};

/// The layer an API connection opening reached when it failed, or `null` when
/// it cannot be told reliably. The owned factory reports its own layer. For an
/// injected client, only SDK failures that carry their own evidence are
/// classified: an attempted address (connect), an OS host lookup error (dns)
/// or a TLS error (tls).
ApiNetworkException? apiSocketOpenFailure(Object error) => switch (error) {
  _ApiSocketOpenFailure(:final stage, :final family) => ApiNetworkException(
    stage: stage,
    family: family,
  ),
  SocketException(address: final InternetAddress address) =>
    ApiNetworkException(stage: 'connect', family: apiAddressFamily(address)),
  SocketException(osError: OSError(), :final message)
      when message.startsWith('Failed host lookup') =>
    const ApiNetworkException(stage: 'dns'),
  TlsException() => const ApiNetworkException(stage: 'tls'),
  _ => null,
};

/// Owns only connections being opened by one attempt, never pooled sockets.
class ApiSocketOpenAttempt {
  final Set<void Function()> _cancellations = {};
  var _cancelled = false;

  Future<T> run<T>(Future<T> Function() action) =>
      runZoned(action, zoneValues: {_attemptKey: this});

  void _register(void Function() cancel) {
    if (_cancelled) {
      cancel();
    } else {
      _cancellations.add(cancel);
    }
  }

  void release() => _cancellations.clear();

  void cancel() {
    _cancelled = true;
    for (final cancel in _cancellations.toList()) {
      try {
        cancel();
      } catch (_) {
        // Cancellation of one socket cannot prevent the remaining cleanup.
      }
    }
    _cancellations.clear();
  }
}

/// Factory for the transport's default IO client. Proxy TCP connections retain
/// the SDK's HTTP forwarding, CONNECT, authentication and TLS verification.
Future<ConnectionTask<Socket>> openApiSocket(
  Uri uri,
  String? proxyHost,
  int? proxyPort,
) async {
  final attempt = Zone.current[_attemptKey] as ApiSocketOpenAttempt?;
  if (uri.scheme != 'https' && uri.scheme != 'http') {
    throw ArgumentError('An HTTP API socket is required.');
  }
  if (uri.scheme == 'http' || proxyHost != null) {
    final task = await Socket.startConnect(
      proxyHost ?? uri.host,
      proxyPort ?? uri.port,
    );
    Socket? socket;
    var cancelled = false;
    void cancel() {
      cancelled = true;
      task.cancel();
      socket?.destroy();
    }

    attempt?._register(cancel);
    return ConnectionTask.fromSocket(
      task.socket.then((value) {
        socket = value;
        if (cancelled) {
          value.destroy();
          throw const SocketException('API socket opening cancelled');
        }
        return value;
      }),
      cancel,
    );
  }

  return openApiSocketWithProxyConfiguration(uri, 'DIRECT');
}

/// HTTPS routing for the owned transport. The SDK resolves its environment;
/// this factory retains the raw socket across CONNECT and TLS so cancellation
/// can close either phase. A direct fallback requires an explicit DIRECT item.
/// With [ipv4Only], a direct route connects to the IPv4 addresses of the host
/// only (its A records), each in turn.
Future<ConnectionTask<Socket>> openApiSocketWithProxyConfiguration(
  Uri uri,
  String configuration, {
  bool ipv4Only = false,
}) async {
  if (uri.scheme != 'https') {
    throw ArgumentError('An HTTPS API socket is required.');
  }
  final routes = _ApiProxyRoute.parse(configuration);
  final attempt = Zone.current[_attemptKey] as ApiSocketOpenAttempt?;
  ConnectionTask<RawSocket>? task;
  RawSocket? raw;
  Socket? established;
  var cancelled = false;
  // A local close during the TLS handshake never completes the SDK's pending
  // handshake, so cancellation completes that phase itself.
  final cancellation = Completer<RawSecureSocket?>();
  void cancel() {
    cancelled = true;
    if (!cancellation.isCompleted) cancellation.complete(null);
    task?.cancel();
    established?.destroy();
    final pending = raw;
    if (pending != null) {
      unawaited(pending.close().then<void>((_) {}, onError: (Object _) {}));
    }
  }

  attempt?._register(cancel);
  void checkCancelled() {
    if (cancelled) throw const SocketException('API socket opening cancelled');
  }

  Future<Socket> connect() async {
    for (var index = 0; index < routes.length; index++) {
      checkCancelled();
      final route = routes[index];
      // Diagnostics keep only the layer reached and the address family.
      var resolving = false;
      String? reached;
      String? family;
      try {
        if (route.port != null && (route.port! < 1 || route.port! > 65535)) {
          throw const SocketException('Invalid API proxy port');
        }
        resolving = true;
        final RawSocket value;
        if (ipv4Only && route.host == null) {
          final addresses = await _ipv4Addresses(uri.host);
          resolving = false;
          value = raw = await _connectToFirst(
            addresses,
            uri.port,
            checkCancelled,
            (pending) => task = pending,
          );
        } else {
          task = await RawSocket.startConnect(
            route.host ?? uri.host,
            route.port ?? uri.port,
          );
          if (cancelled) task!.cancel();
          value = raw = await task!.socket;
        }
        reached = 'connect';
        family = _remoteFamily(value);
        checkCancelled();
        // Ownership is transferred to RawSecureSocket.secure below.
        // ignore: cancel_subscriptions
        final subscription = route.host == null
            ? null
            : await _connectApiProxyTunnel(value, uri, route);
        checkCancelled();
        reached = 'tls';
        // This is always the destination host, never the proxy. No permissive
        // certificate callback or alternate trust context is installed.
        final handshake = RawSecureSocket.secure(
          value,
          subscription: subscription,
          host: uri.host,
        );
        final secure = await Future.any<RawSecureSocket?>([
          handshake,
          cancellation.future,
        ]);
        if (secure == null) {
          // Cancelled during the handshake: a late secure socket is closed.
          unawaited(
            handshake.then<void>(
              (orphan) =>
                  orphan.close().then<void>((_) {}, onError: (Object _) {}),
              onError: (Object _) {},
            ),
          );
          throw const SocketException('API socket opening cancelled');
        }
        if (cancelled) {
          await secure.close();
          checkCancelled();
        }
        return established = _ApiSecureSocket(secure);
      } catch (error) {
        // Classified before the socket is closed and forgotten.
        final failure = reached == null
            ? _ApiSocketOpenFailure.beforeConnection(
                error,
                resolving: resolving,
              )
            : _ApiSocketOpenFailure(reached, family);
        await raw?.close();
        raw = null;
        // An OS error still ends the routes at once, with its layer kept.
        if (error is OSError) throw failure;
        if (error is! IOException) rethrow;
        checkCancelled();
        if (index == routes.length - 1) throw failure;
      }
    }
    throw const HttpException('No API proxy route configured');
  }

  final socket = connect();
  // A local route error can complete before the async factory has delivered
  // its ConnectionTask. Observe it immediately; the unchanged future still
  // delivers the same error to the SDK once it attaches its own listener.
  socket.ignore();
  return ConnectionTask.fromSocket(socket, cancel);
}

/// The IPv4 addresses of [host]. A host without one fails like a lookup that
/// found nothing: no IPv6 address is ever returned in its place.
Future<List<InternetAddress>> _ipv4Addresses(String host) async {
  final literal = InternetAddress.tryParse(host);
  final addresses = literal != null
      ? <InternetAddress>[literal]
      : await InternetAddress.lookup(host, type: InternetAddressType.IPv4);
  final ipv4 = addresses
      .where((address) => address.type == InternetAddressType.IPv4)
      .toList(growable: false);
  if (ipv4.isEmpty) throw const SocketException('No IPv4 address');
  return ipv4;
}

/// Connects to [addresses] in turn and returns the first socket; the failure
/// of the last address is reported. [started] receives each pending task so
/// that a cancellation reaches it.
Future<RawSocket> _connectToFirst(
  List<InternetAddress> addresses,
  int port,
  void Function() checkCancelled,
  void Function(ConnectionTask<RawSocket> pending) started,
) async {
  for (var index = 0; ; index++) {
    checkCancelled();
    try {
      final pending = await RawSocket.startConnect(addresses[index], port);
      started(pending);
      try {
        checkCancelled();
      } on SocketException {
        pending.cancel();
        rethrow;
      }
      return await pending.socket;
    } on SocketException {
      checkCancelled();
      if (index == addresses.length - 1) rethrow;
    }
  }
}

/// The family of a connected socket, or `null` once it is closed.
String? _remoteFamily(RawSocket socket) {
  try {
    return apiAddressFamily(socket.remoteAddress);
  } catch (_) {
    return null;
  }
}

class _ApiProxyRoute {
  const _ApiProxyRoute(this.host, this.port, this.credentials);
  final String? host;
  final int? port;
  final String? credentials;

  // Match the installed SDK's PROXY host:port / user:password@host:port list.
  // Configuration or credentials must never appear in public errors.
  static List<_ApiProxyRoute> parse(String configuration) {
    final routes = <_ApiProxyRoute>[];
    for (var item in configuration.split(';')) {
      item = item.trim();
      if (item.isEmpty) continue;
      if (item == 'DIRECT') {
        routes.add(const _ApiProxyRoute(null, null, null));
        continue;
      }
      if (!item.startsWith('PROXY ')) {
        throw const HttpException('Invalid API proxy configuration');
      }
      item = item.substring(6).trim();
      String? credentials;
      final at = item.lastIndexOf('@');
      if (at >= 0) {
        final userInfo = item.substring(0, at).trim();
        item = item.substring(at + 1).trim();
        final colon = userInfo.indexOf(':');
        if (colon <= 0 || colon == userInfo.length - 1) {
          throw const HttpException('Invalid API proxy configuration');
        }
        credentials =
            '${userInfo.substring(0, colon).trim()}:'
            '${userInfo.substring(colon + 1).trim()}';
      }
      final colon = item.lastIndexOf(':');
      if (colon <= 0 || colon == item.length - 1) {
        throw const HttpException('Invalid API proxy configuration');
      }
      var host = item.substring(0, colon).trim();
      if (host.startsWith('[') && host.endsWith(']')) {
        host = host.substring(1, host.length - 1);
      }
      final port = int.tryParse(item.substring(colon + 1).trim());
      if (host.isEmpty || port == null) {
        throw const HttpException('Invalid API proxy configuration');
      }
      routes.add(_ApiProxyRoute(host, port, credentials));
    }
    if (routes.isEmpty) {
      throw const HttpException('No API proxy route configured');
    }
    return routes;
  }

  @override
  String toString() => 'ApiProxyRoute(redacted: true)';
}

Future<StreamSubscription<RawSocketEvent>> _connectApiProxyTunnel(
  RawSocket raw,
  Uri destination,
  _ApiProxyRoute route,
) {
  const maximumHeaders = 16 * 1024;
  const maximumInterimResponses = 4;
  final authority = Uri(
    host: destination.host,
    port: destination.port,
  ).authority;
  final credentials = route.credentials;
  final request = utf8.encode(
    'CONNECT $authority HTTP/1.1\r\nHost: $authority\r\n'
    '${credentials == null ? '' : 'Proxy-Authorization: Basic ${base64Encode(utf8.encode(credentials))}\r\n'}'
    '\r\n',
  );
  if (request.length > maximumHeaders) {
    throw const HttpException('API proxy request headers too large');
  }
  final result = Completer<StreamSubscription<RawSocketEvent>>();
  late final StreamSubscription<RawSocketEvent> subscription;
  final received = <int>[];
  var totalHeaders = 0;
  var interimResponses = 0;
  var written = 0;

  void fail() {
    if (!result.isCompleted) {
      result.completeError(const HttpException('Invalid API proxy response'));
    }
  }

  void write() {
    if (result.isCompleted) return;
    written += raw.write(request, written, request.length - written);
    raw.writeEventsEnabled = written < request.length;
  }

  // Length of the first complete header block (start line, fields and the
  // empty line), or -1. Like the SDK parser, a line ends with LF and an
  // optional CR before it (RFC 9112 §2.2); a bare CR is never a terminator.
  int headerBlockLength() {
    var lineStart = 0;
    for (var index = 0; index < received.length; index++) {
      if (received[index] != 0x0a) continue;
      final lineEnd = index > lineStart && received[index - 1] == 0x0d
          ? index - 1
          : index;
      if (lineEnd == lineStart) return index + 1;
      lineStart = index + 1;
    }
    return -1;
  }

  void read() {
    // RawSocket.read() already drains every available byte. Another call
    // with nothing available trips the SDK's debug assertion, which closes
    // the socket, so read only while bytes are available.
    while (!result.isCompleted && raw.available() > 0) {
      final chunk = raw.read();
      if (chunk == null) return;
      if (totalHeaders + received.length + chunk.length > maximumHeaders) {
        fail();
        return;
      }
      received.addAll(chunk);
      var headerLength = headerBlockLength();
      while (headerLength >= 0) {
        final lines = latin1
            .decode(received.sublist(0, headerLength))
            .split('\n')
            .map(
              (line) => line.endsWith('\r')
                  ? line.substring(0, line.length - 1)
                  : line,
            )
            .toList();
        // Drop the empty line that ends the block and the split remainder.
        lines.removeRange(lines.length - 2, lines.length);
        final status = lines.isEmpty
            ? null
            : RegExp(
                r'^HTTP/1\.[01] ([0-9]{3})(?: [\x09\x20-\x7e\x80-\xff]*)?$',
              ).firstMatch(lines.first);
        if (status == null) {
          fail();
          return;
        }
        var field = false;
        for (final line in lines.skip(1)) {
          // obs-fold continues the previous field value (RFC 9112 §5.2), as
          // in the SDK; it is refused before the first field.
          final folded = line.startsWith(' ') || line.startsWith('\t');
          final colon = folded ? 0 : line.indexOf(':');
          if ((folded && !field) ||
              (!folded &&
                  (colon <= 0 ||
                      !RegExp(
                        r"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$",
                      ).hasMatch(line.substring(0, colon)))) ||
              line
                  .substring(colon + 1)
                  .contains(RegExp(r'[\x00-\x08\x0a-\x1f\x7f]'))) {
            fail();
            return;
          }
          field = true;
        }
        totalHeaders += headerLength;
        received.removeRange(0, headerLength);
        final code = int.parse(status.group(1)!);
        if (code >= 100 && code < 200 && code != 101) {
          if (++interimResponses > maximumInterimResponses) {
            fail();
            return;
          }
          headerLength = headerBlockLength();
          continue;
        }
        // A successful CONNECT switches protocols immediately. In particular,
        // Content-Length and Transfer-Encoding do not frame a response body.
        if (code != 200 || received.isNotEmpty || written != request.length) {
          fail();
          return;
        }
        // RawSecureSocket takes over this active, unpaused subscription. Stop
        // raw reads until its handlers have replaced these CONNECT handlers.
        raw.readEventsEnabled = false;
        raw.writeEventsEnabled = false;
        result.complete(subscription);
        return;
      }
    }
  }

  raw.readEventsEnabled = true;
  raw.writeEventsEnabled = false;
  subscription = raw.listen(
    (event) {
      try {
        if (event == RawSocketEvent.write) write();
        if (event == RawSocketEvent.read) read();
        if (event == RawSocketEvent.readClosed ||
            event == RawSocketEvent.closed) {
          fail();
        }
      } on IOException {
        fail();
      }
    },
    onError: (Object _) => fail(),
    onDone: fail,
  );
  try {
    write();
  } on IOException {
    fail();
  }
  return result.future;
}

/// [ended]: the raw socket finished by itself (closed or failed) and takes no
/// more writes; [destroyed]: released by its owner.
enum _ApiSocketState { open, ended, destroyed }

/// Adapts the public raw TLS API to the Socket stream/sink used by HttpClient.
/// The underlying IO client still owns keep-alive pooling and HTTP parsing.
class _ApiSecureSocket extends Stream<Uint8List> implements SecureSocket {
  _ApiSecureSocket(this._raw) {
    _reads = StreamController<Uint8List>(
      sync: true,
      onListen: () => _raw.readEventsEnabled = true,
      onPause: () => _raw.readEventsEnabled = false,
      onResume: () => _raw.readEventsEnabled = true,
      onCancel: destroy,
    );
    _sink = IOSink(_ApiSocketWriter(this));
    _raw.readEventsEnabled = false;
    _raw.writeEventsEnabled = false;
    _events = _raw.listen(_onEvent, onError: _onError, onDone: _onDone);
  }

  final RawSecureSocket _raw;
  late final StreamController<Uint8List> _reads;
  late final IOSink _sink;
  late final StreamSubscription<RawSocketEvent> _events;
  Completer<void>? _writable;
  var _state = _ApiSocketState.open;

  void _onEvent(RawSocketEvent event) {
    if (event == RawSocketEvent.read) {
      while (!_reads.isPaused && !_reads.isClosed) {
        final bytes = _raw.read();
        if (bytes == null) break;
        _reads.add(bytes);
      }
    } else if (event == RawSocketEvent.write) {
      _raw.writeEventsEnabled = false;
      _writable?.complete();
      _writable = null;
    } else if (event == RawSocketEvent.readClosed) {
      if (!_reads.isClosed) unawaited(_reads.close());
    }
  }

  void _onError(Object error, StackTrace stack) {
    if (!_reads.isClosed) _reads.addError(error, stack);
    _failWriter(error, stack);
  }

  void _failWriter(Object error, StackTrace stack) {
    _writable?.completeError(error, stack);
    _writable = null;
  }

  void _onDone() {
    // The raw socket refuses any further write with a Dart error, not an
    // IOException: writes end here, although destroy() still has to run.
    if (_state == _ApiSocketState.open) _state = _ApiSocketState.ended;
    if (!_reads.isClosed) unawaited(_reads.close());
    _failWriter(const SocketException('API socket closed'), StackTrace.current);
  }

  Future<void> _write(List<int> bytes) async {
    var offset = 0;
    while (offset < bytes.length) {
      if (_state != _ApiSocketState.open) {
        throw const SocketException('API socket closed');
      }
      final written = _raw.write(bytes, offset, bytes.length - offset);
      offset += written;
      if (offset < bytes.length) {
        final ready = _writable ??= Completer<void>();
        _raw.writeEventsEnabled = true;
        await ready.future;
      }
    }
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _reads.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  void destroy() {
    if (_state == _ApiSocketState.destroyed) return;
    _state = _ApiSocketState.destroyed;
    _failWriter(const SocketException('API socket closed'), StackTrace.current);
    unawaited(_events.cancel());
    unawaited(_raw.close().then<void>((_) {}, onError: (Object _) {}));
    if (!_reads.isClosed) unawaited(_reads.close());
  }

  @override
  InternetAddress get address => _raw.address;
  @override
  int get port => _raw.port;
  @override
  InternetAddress get remoteAddress => _raw.remoteAddress;
  @override
  int get remotePort => _raw.remotePort;
  @override
  X509Certificate? get peerCertificate => _raw.peerCertificate;
  @override
  String? get selectedProtocol => _raw.selectedProtocol;
  // SecureSocket documents renegotiate as a deprecated no-op; the SDK's own
  // SecureSocket implementation also leaves it empty (unlike its raw layer).
  // Preserve that public Socket behavior rather than initiating a new handshake.
  @override
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) {}
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _raw.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _raw.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _raw.setRawOption(option);
  @override
  Encoding get encoding => _sink.encoding;
  @override
  set encoding(Encoding value) => _sink.encoding = value;
  @override
  void add(List<int> data) => _sink.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _sink.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) => _sink.addStream(stream);
  @override
  Future<void> flush() => _sink.flush();
  @override
  Future<void> close() => _sink.close();
  @override
  Future<void> get done => _sink.done;
  @override
  void write(Object? object) => _sink.write(object);
  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _sink.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _sink.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _sink.writeln(object);
}

class _ApiSocketWriter implements StreamConsumer<List<int>> {
  _ApiSocketWriter(this.socket);
  final _ApiSecureSocket socket;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final bytes in stream) {
      await socket._write(bytes);
    }
  }

  @override
  Future<void> close() async => socket._raw.shutdown(SocketDirection.send);
}
