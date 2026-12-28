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
  ApiSocketOpenAttempt({this.firstAddress = 0});

  /// Index of the address an IPv4-only route tries first. The alternate
  /// opening of a request starts from another address than the primary.
  final int firstAddress;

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
/// With [ipv4Only], a direct route reaches the host in IPv4 only, as
/// [connectApiIpv4Route] describes.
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
  void Function()? cancelIpv4Route;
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
    cancelIpv4Route?.call();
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
          value = raw = await connectApiIpv4Route<RawSocket>(
            uri.host,
            start: (Object target) async {
              final pending = await RawSocket.startConnect(target, uri.port);
              return (connection: pending.socket, cancel: pending.cancel);
            },
            discard: (RawSocket orphan) => unawaited(
              orphan.close().then<void>((_) {}, onError: (Object _) {}),
            ),
            register: (void Function() cancelRoute) {
              cancelIpv4Route = cancelRoute;
              if (cancelled) cancelRoute();
            },
            resolved: () => resolving = false,
            firstAddress: attempt?.firstAddress ?? 0,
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

/// Delay after which an IPv4-only route tries its next address while the
/// previous attempt is still pending.
const Duration apiAddressStagger = Duration(milliseconds: 250);

/// Time left to the addresses an IPv4-only route synthesizes from a
/// discovered NAT64 prefix before it goes through the host name.
const Duration apiSynthesizedAddressBound = Duration(seconds: 5);

/// Resolves a host name: [InternetAddress.lookup] outside tests.
typedef ApiAddressLookup =
    Future<List<InternetAddress>> Function(
      String host, {
      InternetAddressType type,
    });

/// One pending connection of [connectApiIpv4Route] and its cancellation.
typedef ApiPendingConnection<T> = ({
  Future<T> connection,
  void Function() cancel,
});

/// Opens the connection of an IPv4-only request (SmartDNS): the service must
/// see the public IPv4 of the network. [host] is resolved for both families
/// and only the addresses that reach it in IPv4 are kept: its IPv4 addresses
/// and the IPv6 addresses a NAT64 gateway translates, whose source the
/// service sees as the gateway's IPv4. Each one is tried [stagger] after the
/// previous attempt, or as soon as it fails, without cancelling it; the first
/// connection established is kept and the others are closed with [discard].
///
/// When no such address is usable, either because the host publishes native
/// IPv6 addresses (a DNS64 then synthesizes none, RFC 6147 §5.1.1) or because
/// every IPv4 attempt is refused for lack of an IPv4 route, the NAT64 prefixes
/// of the network are discovered (RFC 7050). The IPv4 addresses of [host] are
/// then embedded in each prefix (RFC 6052 §2.2) and tried the same way. TLS
/// still verifies [host] itself, whatever address the connection reaches.
///
/// Without any of these, or when they all fail too, whatever the error, or
/// none connects within [synthesizedBound] (an IPv6-only network without a
/// working NAT64), the connection goes through the host name: the service
/// then reads an IPv6 source and answers that SmartDNS requires IPv4. A
/// literal [host] is used as given.
///
/// [start] opens one connection to an [InternetAddress] or a host name;
/// [register] receives the cancellation of the whole route at once;
/// [resolved] is called once addresses are known, unless the system resolves
/// the host name itself; [firstAddress] rotates the order of the addresses.
Future<T> connectApiIpv4Route<T>(
  String host, {
  required Future<ApiPendingConnection<T>> Function(Object target) start,
  required void Function(T connection) discard,
  required void Function(void Function() cancel) register,
  void Function()? resolved,
  ApiAddressLookup lookup = InternetAddress.lookup,
  int firstAddress = 0,
  Duration stagger = apiAddressStagger,
  Duration synthesizedBound = apiSynthesizedAddressBound,
}) async {
  final race = _ApiConnectionRace<T>(start, discard, stagger);
  register(race.cancel);
  final InternetAddress? literal = InternetAddress.tryParse(host);
  if (literal != null) {
    if (!_reachesIpv4(literal, const <_Nat64Prefix>[_wellKnownNat64])) {
      throw const SocketException('No IPv4 address');
    }
    race.checkCancelled();
    resolved?.call();
    return race.run(<Object>[literal]);
  }

  // Tries [addresses] in turn; `null` when they all failed for lack of a
  // route, so that the next way of reaching the host is tried. Addresses the
  // client synthesized itself fall back on any failure, and after [bound]:
  // a discovered prefix may have no working gateway behind it.
  Future<({T connection})?> tryAddresses(
    List<InternetAddress> addresses, {
    Duration? bound,
  }) async {
    resolved?.call();
    final int first = firstAddress % addresses.length;
    final Timer? deadline = bound == null ? null : Timer(bound, race.abandon);
    try {
      return (
        connection: await race.run(<Object>[
          ...addresses.skip(first),
          ...addresses.take(first),
        ]),
      );
    } on SocketException catch (error) {
      race.checkCancelled();
      if (bound == null && !_noIpv4Route(error)) rethrow;
      return null;
    } finally {
      deadline?.cancel();
    }
  }

  final resolution = _ApiIpv4Resolution(host, (
    name, {
    type = InternetAddressType.any,
  }) {
    race.checkCancelled();
    return lookup(name, type: type);
  });
  final List<InternetAddress> candidates = await resolution.candidates();
  race.checkCancelled();
  if (candidates.isNotEmpty) {
    final ({T connection})? reached = await tryAddresses(candidates);
    if (reached != null) return reached.connection;
  }
  // When an address NAT64 already translates failed for lack of a route,
  // another synthesized address would fail the same way.
  if (!candidates.any((address) => address.type == InternetAddressType.IPv6)) {
    final List<InternetAddress> synthesized = await resolution.synthesized();
    race.checkCancelled();
    if (synthesized.isNotEmpty) {
      final ({T connection})? reached = await tryAddresses(
        synthesized,
        bound: synthesizedBound,
      );
      if (reached != null) return reached.connection;
    }
  }
  return race.run(<Object>[host]);
}

/// Resolution of the host of an IPv4-only route; the NAT64 prefixes of the
/// network are discovered at most once.
final class _ApiIpv4Resolution {
  _ApiIpv4Resolution(this.host, this.lookup);

  final String host;
  final ApiAddressLookup lookup;
  List<InternetAddress> _addresses = const <InternetAddress>[];
  Future<List<_Nat64Prefix>>? _discovery;

  Future<List<_Nat64Prefix>> _prefixes() =>
      _discovery ??= _discoveredNat64Prefixes(lookup);

  /// The addresses of [host] that reach it in IPv4, in the resolver's order.
  /// A network-specific NAT64 prefix is looked for only when no address
  /// qualifies otherwise; a native IPv6 address never does.
  Future<List<InternetAddress>> candidates() async {
    final List<InternetAddress> addresses = _addresses = await lookup(
      host,
      type: InternetAddressType.any,
    );
    var prefixes = const <_Nat64Prefix>[_wellKnownNat64];
    var kept = addresses
        .where((address) => _reachesIpv4(address, prefixes))
        .toList(growable: false);
    if (kept.isEmpty &&
        addresses.any((address) => address.type == InternetAddressType.IPv6)) {
      prefixes = await _prefixes();
      kept = addresses
          .where((address) => _reachesIpv4(address, prefixes))
          .toList(growable: false);
    }
    return kept;
  }

  /// The IPv4 addresses of [host] embedded in each NAT64 prefix of the
  /// network (RFC 6052 §2.2), by prefix then in the resolver's order. None
  /// when the network has no NAT64 prefix or the host no IPv4 address.
  Future<List<InternetAddress>> synthesized() async {
    final List<_Nat64Prefix> prefixes = await _prefixes();
    if (prefixes.isEmpty) return const <InternetAddress>[];
    var ipv4 = _addresses
        .where((address) => address.type == InternetAddressType.IPv4)
        .toList(growable: false);
    if (ipv4.isEmpty) {
      // The system resolver may leave A records out of an unspecified query
      // on a network without IPv4; ask for them explicitly.
      try {
        ipv4 =
            (await lookup(
                  host,
                  type: InternetAddressType.IPv4,
                ).timeout(_nat64LookupTimeout))
                .where((address) => address.type == InternetAddressType.IPv4)
                .toList(growable: false);
      } on IOException {
        return const <InternetAddress>[];
      } on TimeoutException {
        return const <InternetAddress>[];
      }
    }
    final seen = <String>{};
    final synthesized = <InternetAddress>[];
    for (final prefix in prefixes) {
      for (final address in ipv4) {
        final InternetAddress? embedded = prefix.synthesize(address);
        if (embedded != null && seen.add(embedded.address)) {
          synthesized.add(embedded);
        }
      }
    }
    return synthesized;
  }
}

/// Bound on a lookup made only to reach NAT64.
const Duration _nat64LookupTimeout = Duration(seconds: 2);

/// A NAT64 prefix (RFC 6052): its leading bytes and its length in bits.
final class _Nat64Prefix {
  const _Nat64Prefix(this.bytes, this.length);

  final List<int> bytes;
  final int length;

  bool contains(List<int> raw) {
    if (raw.length != 16) return false;
    for (var index = 0; index < bytes.length; index++) {
      if (raw[index] != bytes[index]) return false;
    }
    // Bits 64 to 71 are zero in a synthesized address (RFC 6052 §2.2).
    return length == 96 || raw[8] == 0;
  }

  /// The IPv4-embedded IPv6 address of [ipv4] (RFC 6052 §2.2): the prefix,
  /// then the IPv4 bytes around bits 64 to 71, which stay zero, and a zero
  /// suffix. `null` for an address that is not IPv4 or an unknown length.
  InternetAddress? synthesize(InternetAddress ipv4) {
    final List<int>? positions = _nat64Ipv4Bytes[length];
    final Uint8List source = ipv4.rawAddress;
    if (positions == null ||
        ipv4.type != InternetAddressType.IPv4 ||
        source.length != 4 ||
        bytes.length != length ~/ 8) {
      return null;
    }
    final raw = Uint8List(16)..setRange(0, bytes.length, bytes);
    for (var index = 0; index < 4; index++) {
      raw[positions[index]] = source[index];
    }
    return InternetAddress.fromRawAddress(raw, type: InternetAddressType.IPv6);
  }
}

/// The well-known prefix 64:ff9b::/96.
const _Nat64Prefix _wellKnownNat64 = _Nat64Prefix(<int>[
  0x00, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0, //
], 96);

/// Where each prefix length places the IPv4 bytes (RFC 6052 §2.2).
const Map<int, List<int>> _nat64Ipv4Bytes = <int, List<int>>{
  96: <int>[12, 13, 14, 15],
  64: <int>[9, 10, 11, 12],
  56: <int>[7, 9, 10, 11],
  48: <int>[6, 7, 9, 10],
  40: <int>[5, 6, 7, 9],
  32: <int>[4, 5, 6, 7],
};

bool _reachesIpv4(InternetAddress address, List<_Nat64Prefix> prefixes) =>
    address.type == InternetAddressType.IPv4 ||
    (address.type == InternetAddressType.IPv6 &&
        prefixes.any((prefix) => prefix.contains(address.rawAddress)));

/// The NAT64 prefixes of the network (RFC 7050): the addresses its DNS64
/// synthesizes for ipv4only.arpa embed 192.0.0.170 or 192.0.0.171. None
/// when that name has no IPv6 address or cannot be resolved in time.
Future<List<_Nat64Prefix>> _discoveredNat64Prefixes(
  ApiAddressLookup lookup,
) async {
  final List<InternetAddress> synthesized;
  try {
    synthesized = await lookup(
      'ipv4only.arpa',
      type: InternetAddressType.IPv6,
    ).timeout(_nat64LookupTimeout);
  } on IOException {
    return const <_Nat64Prefix>[];
  } on TimeoutException {
    return const <_Nat64Prefix>[];
  }
  final prefixes = <_Nat64Prefix>[];
  for (final address in synthesized) {
    final Uint8List raw = address.rawAddress;
    if (address.type != InternetAddressType.IPv6 || raw.length != 16) continue;
    for (final MapEntry(key: length, value: positions)
        in _nat64Ipv4Bytes.entries) {
      final int last = raw[positions[3]];
      if (raw[positions[0]] == 192 &&
          raw[positions[1]] == 0 &&
          raw[positions[2]] == 0 &&
          (last == 170 || last == 171) &&
          (length == 96 || raw[8] == 0)) {
        prefixes.add(_Nat64Prefix(raw.sublist(0, length ~/ 8), length));
        break;
      }
    }
  }
  return prefixes;
}

/// A connection refused locally because the device has no IPv4 address or
/// route: ENETUNREACH, EADDRNOTAVAIL or EAFNOSUPPORT of the running system.
bool _noIpv4Route(Object error) {
  final int? code = error is SocketException ? error.osError?.errorCode : null;
  return code != null && _noIpv4RouteCodes.contains(code);
}

final Set<int> _noIpv4RouteCodes = Platform.isWindows
    ? const <int>{10051, 10049, 10047}
    : Platform.isLinux || Platform.isAndroid
    ? const <int>{101, 99, 97}
    : const <int>{51, 49, 47};

/// Staggered connection attempts of one route; [cancel] reaches every
/// pending attempt, including those of a later [run].
class _ApiConnectionRace<T> {
  _ApiConnectionRace(this._start, this._discard, this._stagger);

  final Future<ApiPendingConnection<T>> Function(Object target) _start;
  final void Function(T connection) _discard;
  final Duration _stagger;
  final Set<void Function()> _pending = {};
  Timer? _timer;
  Completer<T>? _result;
  var _cancelled = false;

  void checkCancelled() {
    if (_cancelled) throw const SocketException('API socket opening cancelled');
  }

  void cancel() {
    _cancelled = true;
    _cancelPending();
    final Completer<T>? result = _result;
    if (result != null && !result.isCompleted) {
      result.completeError(
        const SocketException('API socket opening cancelled'),
      );
    }
  }

  /// Ends the current [run] with a failure: its pending attempts are
  /// cancelled, no further one starts and a late connection is discarded.
  void abandon() {
    final Completer<T>? result = _result;
    if (result == null || result.isCompleted) return;
    result.completeError(
      const SocketException('API address attempts timed out'),
    );
    _cancelPending();
  }

  void _cancelPending() {
    _timer?.cancel();
    for (final cancel in _pending.toList()) {
      try {
        cancel();
      } catch (_) {
        // One attempt cannot prevent the cancellation of the others.
      }
    }
    _pending.clear();
  }

  /// Connects to the first of [targets] that accepts. When all fail, a
  /// failure for lack of an IPv4 route is reported only if every attempt
  /// failed that way; otherwise the last other failure is.
  Future<T> run(List<Object> targets) {
    checkCancelled();
    final result = _result = Completer<T>();
    var next = 0;
    var active = 0;
    Object? failure;
    StackTrace? failureStack;

    Future<T> attempt(Object target) async {
      final ApiPendingConnection<T> pending = await _start(target);
      final void Function() cancelAttempt = pending.cancel;
      if (result.isCompleted) {
        cancelAttempt();
      } else {
        _pending.add(cancelAttempt);
      }
      try {
        return await pending.connection;
      } finally {
        _pending.remove(cancelAttempt);
      }
    }

    void launch() {
      if (result.isCompleted || next >= targets.length) return;
      _timer?.cancel();
      final Object target = targets[next++];
      active++;
      if (next < targets.length) _timer = Timer(_stagger, launch);
      attempt(target).then(
        (T connection) {
          active--;
          if (result.isCompleted) {
            try {
              _discard(connection);
            } catch (_) {
              // A late connection is released at best effort.
            }
            return;
          }
          _cancelPending();
          result.complete(connection);
        },
        onError: (Object error, StackTrace stack) {
          active--;
          if (result.isCompleted) return;
          final Object? previous = failure;
          if (previous == null ||
              _noIpv4Route(previous) ||
              !_noIpv4Route(error)) {
            failure = error;
            failureStack = stack;
          }
          if (next < targets.length) {
            launch();
          } else if (active == 0) {
            _timer?.cancel();
            result.completeError(failure!, failureStack);
          }
        },
      );
    }

    launch();
    return result.future;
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
