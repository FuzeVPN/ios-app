import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _source(String path) => File(path).readAsStringSync();

String _body(String source, String start, {String end = '\n    }\n'}) {
  final index = source.indexOf(start);
  expect(index, greaterThanOrEqualTo(0), reason: start);
  final stop = source.indexOf(end, index);
  expect(stop, greaterThan(index), reason: start);
  return source.substring(index, stop);
}

void main() {
  const core = 'ios/PacketTunnel/OpenVPN/FZOpenVPNCore.cpp';

  test('an established OpenVPN session has no Core connection timeout', () {
    final source = _source(core);
    expect(source, contains('config.connTimeout = 0;'));
    expect(source, isNot(contains('connTimeout = 30')));
    // The first attempt stays bounded by the provider's own deadline.
    expect(
      source,
      contains(
        'constexpr auto kConnectionDeadline = std::chrono::seconds(25);',
      ),
    );
    expect(
      source,
      contains(
        'const auto deadline = std::chrono::steady_clock::now() + kConnectionDeadline;',
      ),
    );
    expect(source, contains('bool connected = connecting->Wait('));
  });

  test('OpenVPN reaches its IPv4 endpoint through NAT64 only', () {
    final source = _source(core);
    final profile = _source('ios/PacketTunnel/OpenVPN/FZOpenVPNProfile.hpp');
    final contract = _source(
      'ios/PacketTunnel/OpenVPN/FZActivationContract.hpp',
    );
    expect(
      profile,
      contains(r'"client\ndev tun\n" + TransportDirectives(a.endpoint)'),
    );
    expect(contract, contains(r'"proto udp\nremote " + endpoint'));
    expect(profile, isNot(contains('proto udp4')));
    expect(contract, isNot(contains('proto udp4')));
    expect(source, contains('config.protoVersionOverride = 0;'));
    expect(source, isNot(contains('protoVersionOverride = 4')));
    final rule = _body(
      contract,
      'inline bool TransportReachesEndpoint(',
      end: '\n}\n',
    );
    expect(rule, contains('std::memcmp(bytes + 12, &origin.s_addr, 4) == 0'));
    expect(rule, contains('bytes + 10'));
    expect(rule, contains('remote.s_addr == origin.s_addr'));
    // Asio's "%<scope id>" suffix is removed before inet_pton.
    final host = rule.indexOf('TransportHostText(address, &host)');
    expect(host, greaterThanOrEqualTo(0));
    expect(
      rule.indexOf('inet_pton(AF_INET6, host.c_str(), &remote)'),
      greaterThan(host),
    );
    expect(source, isNot(contains('bool TransportReachesEndpoint(')));
    final remote = _body(source, 'bool tun_builder_set_remote_address(');
    expect(
      remote,
      contains('return TransportReachesEndpoint(address, ipv6, endpoint_);'),
    );
    final protect = _body(source, 'bool socket_protect(');
    expect(
      protect,
      contains(
        'if (!TransportReachesEndpoint(remote, ipv6, endpoint_)) return false;',
      ),
    );
    // IPv6 transport sockets are bound to the physical interface too.
    expect(
      _source('ios/PacketTunnel/OpenVPN/FZOpenVPNClient.mm'),
      contains('setsockopt(descriptor, IPPROTO_IPV6, IPV6_BOUND_IF'),
    );
  });

  test('the Go engine refreshes NAT64 at start, path change and retry', () {
    final tunnel = _source('ios/engine/tunnel.go');
    final start = _body(tunnel, 'func openTunnel(', end: '\n}\n');
    final resolve = start.indexOf(
      'endpoint, resolved := resolveTransport(config.origin, config.endpoint)',
    );
    expect(resolve, greaterThanOrEqualTo(0));
    final assign = start.indexOf('config.endpoint = endpoint');
    expect(assign, greaterThan(resolve));
    expect(start.indexOf('config.uapi()'), greaterThan(assign));
    expect(start, contains('go t.watchPaths(resolved)'));
    final worker = _body(
      tunnel,
      'func (t *tunnel) watchPaths(resolved bool)',
      end: '\n}\n',
    );
    final retry = worker.indexOf('case <-retry:');
    expect(retry, greaterThanOrEqualTo(0));
    final refresh = worker.indexOf('resolved = t.refreshEndpoint()');
    expect(refresh, greaterThan(retry));
    expect(worker.indexOf('t.dev.BindUpdate()'), greaterThan(refresh));
    expect(worker, contains('if needsBind || !resolved {'));
    expect(
      _body(tunnel, 'func (t *tunnel) refreshEndpoint()', end: '\n}\n'),
      contains('resolveTransport(t.origin, t.endpoint)'),
    );
    expect(
      _source('ios/engine/stealth_dialer.go'),
      contains('remote := nat64Transport(t.remote.Addr(), t.remote)'),
    );
    final darwin = _source('ios/engine/nat64_darwin.go');
    expect(darwin, contains('hints.ai_family = AF_UNSPEC;'));
    expect(darwin, isNot(contains('AI_ADDRCONFIG;')));
  });

  test('OpenVPN reconnects on wake only after a change of network', () {
    final controller = _source(
      'ios/PacketTunnel/OpenVPN/OpenVpnController.swift',
    );
    final wake = _body(controller, 'func systemDidWake()');
    expect(
      wake,
      contains(
        'path.requiresWakeReconnect(observed: observedPath, boundIndex: bound)',
      ),
    );
    // The observed path moves only with a scheduled reconnect.
    expect(wake, contains('if moved { observedPath = path }'));
    expect(wake, isNot(contains('\n        observedPath = path\n')));
    final path = _body(controller, 'func defaultPathDidChange()');
    expect(
      path,
      contains(
        'if let previous = previous, previous.sameAttachment(as: path) { return }',
      ),
    );
    expect(controller, contains('self?.transportInterfaceIndex() ?? 0'));
    final state = _source('ios/PacketTunnel/Core/PathObserver.swift');
    final attachment = _body(
      state,
      'func sameAttachment(as other: State)',
      end: '\n        }\n',
    );
    expect(attachment, isNot(contains('supportsIPv6')));
    // Another network on the same interface is another attachment.
    expect(attachment, contains('supportsIPv4 == other.supportsIPv4'));
    expect(attachment, contains('gateways == other.gateways'));
    expect(
      state,
      contains('next.gateways = PathObserver.gatewaySignature(path.gateways)'),
    );
    final rebind = _body(
      state,
      'func requiresWakeReconnect(',
      end: '\n        }\n',
    );
    expect(rebind, contains('guard satisfied else { return false }'));
    expect(rebind, contains('!observed.sameAttachment(as: self)'));
    expect(
      _source('tools/tests/packet-tunnel.sh'),
      contains(RegExp(r'[,{\s]PathObserver[,}]')),
    );
  });
}
