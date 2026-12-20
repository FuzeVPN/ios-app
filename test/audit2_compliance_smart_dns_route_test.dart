// SmartDNS reaches the API in IPv4 only (the service reads the public IPv4
// of the request). On an IPv6-only network with NAT64, the synthesized
// addresses are such a route; without any, the host name is used so that the
// service answers that IPv4 is required instead of a network error. The
// addresses are tried with a stagger, not one after the other.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_socket_open.dart';

const String _host = 'api.example';
const Duration _stagger = Duration(milliseconds: 20);

/// ENETUNREACH of the running system: IPv4 has no route on this network.
final int _unreachable = Platform.isWindows
    ? 10051
    : Platform.isLinux || Platform.isAndroid
    ? 101
    : 51;

SocketException _osFailure(int code) =>
    SocketException('Connection failed', osError: OSError('failed', code));

/// Fake connections by target: an address string, or the host name.
class _Connections {
  final List<String> started = <String>[];
  final List<String> cancelled = <String>[];
  final List<String> discarded = <String>[];
  final Map<String, Completer<String>> pending = <String, Completer<String>>{};

  /// Settled as soon as started: a value connects, an error fails.
  final Map<String, Object> outcomes = <String, Object>{};

  Future<ApiPendingConnection<String>> start(Object target) async {
    final String name = target is InternetAddress
        ? target.address
        : target as String;
    started.add(name);
    final Completer<String> completer = pending[name] = Completer<String>();
    final Object? outcome = outcomes[name];
    // Like a socket, the outcome arrives on a later event.
    if (outcome != null) {
      Timer.run(() {
        if (completer.isCompleted) return;
        if (outcome is String) {
          completer.complete(outcome);
        } else {
          completer.completeError(outcome);
        }
      });
    }
    return (
      connection: completer.future,
      cancel: () {
        cancelled.add(name);
        if (!completer.isCompleted) {
          completer.completeError(const SocketException('cancelled'));
        }
      },
    );
  }

  Future<void> waitStarted(String name) async {
    final Stopwatch elapsed = Stopwatch()..start();
    while (!started.contains(name)) {
      if (elapsed.elapsed > const Duration(seconds: 5)) {
        fail('$name was never started');
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }
}

ApiAddressLookup _lookup(
  List<String> addresses, {
  List<String>? ipv4onlyArpa,
  List<String>? queries,
}) =>
    (String host, {InternetAddressType type = InternetAddressType.any}) async {
      queries?.add('$host ${type.name}');
      if (host == 'ipv4only.arpa') {
        if (ipv4onlyArpa == null) {
          throw const SocketException('Failed host lookup: ipv4only.arpa');
        }
        return ipv4onlyArpa.map(InternetAddress.new).toList();
      }
      expect(host, _host);
      return addresses.map(InternetAddress.new).toList();
    };

Future<String> _connect(
  _Connections connections,
  ApiAddressLookup lookup, {
  String host = _host,
  int firstAddress = 0,
  Duration stagger = _stagger,
  void Function(void Function() cancel)? register,
}) => connectApiIpv4Route<String>(
  host,
  start: connections.start,
  discard: connections.discarded.add,
  register: register ?? (_) {},
  lookup: lookup,
  firstAddress: firstAddress,
  stagger: stagger,
);

void main() {
  group('IPv4 route of SmartDNS on an IPv6-only network', () {
    test('resolves both families and keeps well-known NAT64 addresses, '
        'never a native IPv6 one', () async {
      final connections = _Connections()
        ..outcomes['64:ff9b::5133:45a0'] = 'nat64';
      final queries = <String>[];
      final String connection = await _connect(
        connections,
        _lookup(<String>[
          '2001:db8::1',
          '64:ff9b::5133:45a0',
        ], queries: queries),
      );
      expect(connection, 'nat64');
      expect(connections.started, <String>['64:ff9b::5133:45a0']);
      // AF_UNSPEC: a DNS64 network answers with synthesized AAAA records.
      expect(queries, <String>['$_host ${InternetAddressType.any.name}']);
    });

    test('recognizes a network-specific NAT64 prefix found through '
        'ipv4only.arpa (RFC 7050)', () async {
      final connections = _Connections()
        ..outcomes['2001:db8:1:2:51:3345:a000:0'] = 'nat64';
      final String connection = await _connect(
        connections,
        _lookup(
          <String>['2001:db8::1', '2001:db8:1:2:51:3345:a000:0'],
          // 192.0.0.170 behind the /64 prefix 2001:db8:1:2::/64.
          ipv4onlyArpa: <String>['2001:db8:1:2:c0:0:aa00:0'],
        ),
      );
      expect(connection, 'nat64');
      expect(connections.started, <String>['2001:db8:1:2:51:3345:a000:0']);
    });

    test('recognizes a discovered /96 prefix', () async {
      final connections = _Connections()
        ..outcomes['2001:db8:64::5133:45a0'] = 'nat64';
      await _connect(
        connections,
        _lookup(
          <String>['2001:db8:64::5133:45a0'],
          ipv4onlyArpa: <String>['2001:db8:64::c000:ab'],
        ),
      );
      expect(connections.started, <String>['2001:db8:64::5133:45a0']);
    });

    test('without any IPv4 route, goes through the host name so that the '
        'service can answer that IPv4 is required', () async {
      final connections = _Connections()..outcomes[_host] = 'by-name';
      final String connection = await _connect(
        connections,
        _lookup(<String>['2001:db8::1']),
      );
      expect(connection, 'by-name');
      expect(connections.started, <String>[_host]);
    });

    test('IPv4 addresses that all fail for lack of an IPv4 route fall back '
        'to the host name', () async {
      final connections = _Connections()
        ..outcomes['192.0.2.1'] = _osFailure(_unreachable)
        ..outcomes['192.0.2.2'] = _osFailure(_unreachable)
        ..outcomes[_host] = 'by-name';
      final String connection = await _connect(
        connections,
        _lookup(<String>['192.0.2.1', '192.0.2.2']),
      );
      expect(connection, 'by-name');
      expect(connections.started, <String>['192.0.2.1', '192.0.2.2', _host]);
    });

    test(
      'any other failure is reported and never falls back to IPv6',
      () async {
        final SocketException refused = _osFailure(9999);
        final connections = _Connections()
          ..outcomes['192.0.2.1'] = _osFailure(_unreachable)
          ..outcomes['192.0.2.2'] = refused;
        await expectLater(
          _connect(connections, _lookup(<String>['192.0.2.1', '192.0.2.2'])),
          throwsA(same(refused)),
        );
        expect(connections.started, <String>['192.0.2.1', '192.0.2.2']);
      },
    );

    test('a literal host is used as given, NAT64 included', () async {
      final connections = _Connections()
        ..outcomes['64:ff9b::c000:201'] = 'nat64'
        ..outcomes['192.0.2.1'] = _osFailure(_unreachable);
      expect(
        await _connect(
          connections,
          _lookup(const <String>[]),
          host: '64:ff9b::c000:201',
        ),
        'nat64',
      );
      await expectLater(
        _connect(connections, _lookup(const <String>[]), host: '192.0.2.1'),
        throwsA(isA<SocketException>()),
      );
      await expectLater(
        _connect(connections, _lookup(const <String>[]), host: '2001:db8::1'),
        throwsA(
          isA<SocketException>().having(
            (SocketException e) => e.message,
            'message',
            'No IPv4 address',
          ),
        ),
      );
      expect(connections.started, <String>['64:ff9b::c000:201', '192.0.2.1']);
    });
  });

  group('staggered IPv4 attempts', () {
    test('the next address starts after the stagger without cancelling the '
        'previous one; the first connection is kept', () async {
      final connections = _Connections();
      final Future<String> connection = _connect(
        connections,
        _lookup(<String>['192.0.2.1', '192.0.2.2']),
      );
      await connections.waitStarted('192.0.2.2');
      expect(connections.cancelled, isEmpty);
      expect(connections.pending['192.0.2.1']!.isCompleted, isFalse);
      connections.pending['192.0.2.2']!.complete('second');
      expect(await connection, 'second');
      // The attempt still pending is released.
      expect(connections.cancelled, <String>['192.0.2.1']);
    });

    test('a failure starts the next address at once', () async {
      final connections = _Connections()
        ..outcomes['192.0.2.1'] = _osFailure(9999)
        ..outcomes['192.0.2.2'] = 'second';
      final String connection = await _connect(
        connections,
        _lookup(<String>['192.0.2.1', '192.0.2.2']),
        stagger: const Duration(hours: 1),
      ).timeout(const Duration(seconds: 5));
      expect(connection, 'second');
    });

    test('a connection established after the winner is discarded', () async {
      final connections = _Connections();
      final Future<String> connection = _connect(
        connections,
        _lookup(<String>['192.0.2.1', '192.0.2.2']),
      );
      await connections.waitStarted('192.0.2.2');
      connections.pending['192.0.2.1']!.complete('first');
      // Connected before its cancellation could take effect.
      connections.pending['192.0.2.2']!.complete('second');
      expect(await connection, 'first');
      await Future<void>.delayed(Duration.zero);
      expect(connections.discarded, <String>['second']);
    });

    test('the alternate opening starts from another address', () async {
      final connections = _Connections()..outcomes['192.0.2.2'] = 'second';
      final String connection = await _connect(
        connections,
        _lookup(<String>['192.0.2.1', '192.0.2.2']),
        firstAddress: 1,
      );
      expect(connection, 'second');
      expect(connections.started.first, '192.0.2.2');
      expect(ApiSocketOpenAttempt().firstAddress, 0);
    });

    test('cancellation reaches every pending attempt', () async {
      final connections = _Connections();
      void Function()? cancel;
      final Future<String> connection = _connect(
        connections,
        _lookup(<String>['192.0.2.1', '192.0.2.2', '192.0.2.3']),
        register: (void Function() value) => cancel = value,
      );
      await connections.waitStarted('192.0.2.2');
      cancel!();
      await expectLater(connection, throwsA(isA<SocketException>()));
      expect(connections.cancelled, <String>['192.0.2.1', '192.0.2.2']);
      await Future<void>.delayed(_stagger * 3);
      // No further address is started once cancelled.
      expect(connections.started, <String>['192.0.2.1', '192.0.2.2']);
    });

    test('a cancellation during the lookup starts no connection', () async {
      final connections = _Connections();
      final Completer<List<InternetAddress>> answer =
          Completer<List<InternetAddress>>();
      void Function()? cancel;
      final Future<String> connection = _connect(
        connections,
        (String host, {InternetAddressType type = InternetAddressType.any}) =>
            answer.future,
        register: (void Function() value) => cancel = value,
      );
      cancel!();
      answer.complete(<InternetAddress>[InternetAddress('192.0.2.1')]);
      await expectLater(connection, throwsA(isA<SocketException>()));
      expect(connections.started, isEmpty);
    });
  });
}
