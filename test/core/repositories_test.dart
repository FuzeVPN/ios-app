import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

void main() {
  test('lit le statut natif publié par le canal Android', () {
    final VpnRuntimeState state = VpnRuntimeState.fromWire(<Object?, Object?>{
      'status': 'connected',
      'protocol': 'wireguard',
      'message_code': 'connected',
      'connected_at': 1726000000000,
      'location_id': 'frankfurt-01',
      'location_name': 'Frankfurt 01',
      'received_bytes': 1024,
      'sent_bytes': 2048,
      'latest_handshake': 1726000005000,
    });

    expect(state.phase, VpnRuntimePhase.connected);
    expect(state.isConnected, isTrue);
    expect(state.protocol?.apiValue, 'wireguard');
    expect(state.messageCode, 'connected');
    expect(state.connectedAt?.millisecondsSinceEpoch, 1726000000000);
    expect(state.locationId, 'frankfurt-01');
    expect(state.locationName, 'Frankfurt 01');
    expect(state.receivedBytes, 1024);
    expect(state.sentBytes, 2048);
    expect(state.latestHandshake?.millisecondsSinceEpoch, 1726000005000);
  });

  test('lit le transport furtif du tunnel WireGuard courant', () {
    VpnRuntimeState state(Map<Object?, Object?> extra) =>
        VpnRuntimeState.fromWire(<Object?, Object?>{
          'status': 'connected',
          'protocol': 'wireguard',
          ...extra,
        });

    expect(
      state(const {'transport': 'stealth'}).transport,
      VpnTransport.stealth,
    );
    expect(
      state(const {'transport': 'stealth'}).copyWith().transport,
      VpnTransport.stealth,
    );
    // Un pont plus ancien ne dit rien : le tunnel est direct.
    expect(state(const {}).transport, VpnTransport.direct);
    for (final Object? other in <Object?>[
      'direct',
      'STEALTH',
      'auto',
      1,
      null,
    ]) {
      expect(
        state(<Object?, Object?>{'transport': other}).transport,
        VpnTransport.direct,
        reason: '$other',
      );
    }
    // Le furtif n'existe que pour WireGuard.
    expect(
      VpnRuntimeState.fromWire(const <Object?, Object?>{
        'status': 'connected',
        'protocol': 'openvpn',
        'transport': 'stealth',
      }).transport,
      VpnTransport.direct,
    );
    expect(
      state(const {'transport': 'stealth'}).toString(),
      contains('transport: stealth'),
    );
  });

  test('AmneziaWG direct conserve ses métriques et ses deux familles IP', () {
    final state = VpnRuntimeState.fromWire(const {
      'status': 'connected',
      'protocol': 'amneziawg',
      'transport': 'stealth',
      'location_id': 'test-01',
      'ip_families': ['ipv4', 'ipv6'],
      'received_bytes': 120,
      'sent_bytes': 225,
      'latest_handshake': 1726000005000,
      'parameters': {'HeaderProtectionKey': 'opaque'},
    }).copyWith();
    expect(state.protocol, VpnProtocol.amneziaWg);
    expect(state.transport, VpnTransport.direct);
    expect(state.connectedIpFamilies, ['ipv4', 'ipv6']);
    expect(state.receivedBytes, 120);
    expect(state.sentBytes, 225);
    expect(state.latestHandshake?.millisecondsSinceEpoch, 1726000005000);
    expect(state.toString(), isNot(contains('opaque')));
  });

  test('AmneziaWG reprend le tunnel direct sans passer en Stealth', () {
    VpnRuntimeState recovering(String code) => VpnRuntimeState.fromWire({
      'status': 'connecting',
      'protocol': 'amneziawg',
      'message_code': code,
      'ip_families': ['ipv4', 'ipv6'],
      'system_protection': {'resume_state': 'waiting_network'},
    });

    final waiting = recovering('wireguard_waiting_network');
    expect(waiting.isReconnecting, isTrue);
    expect(waiting.isWaitingForNetwork, isTrue);
    expect(waiting.connectedIpFamilies, isEmpty);
    final reconnecting = recovering('wireguard_recovering');
    expect(reconnecting.isWireGuardRecovery, isTrue);
    expect(reconnecting.isReconnecting, isTrue);
    expect(reconnecting.isWaitingForNetwork, isFalse);
    expect(recovering('system_vpn_restoring').isWaitingForNetwork, isTrue);
    final stalled = recovering(VpnRuntimeState.stealthRecoveryStalledCode);
    expect(stalled.isStealthRecoveryStalled, isFalse);
    expect(stalled.isReconnecting, isFalse);
  });

  test('ne relaie pas de détail natif non stable comme message', () {
    final VpnRuntimeState state = VpnRuntimeState.fromWire(<Object?, Object?>{
      'phase': 'error',
      'messageCode': 'tls-key=secret endpoint=198.51.100.10',
    });

    expect(state.phase, VpnRuntimePhase.error);
    expect(state.messageCode, isNull);
    expect(state.toString(), isNot(contains('tls-key')));
  });

  test('rejette les métriques et emplacements natifs mal formés', () {
    final VpnRuntimeState state = VpnRuntimeState.fromWire(<Object?, Object?>{
      'status': 'connected',
      'location_id': '../secret',
      'location_name': 'Frankfurt\nsecret',
      'received_bytes': -1,
      'sent_bytes': '2048',
      'latest_handshake': 0,
    });

    expect(state.locationId, isNull);
    expect(state.locationName, isNull);
    expect(state.receivedBytes, isNull);
    expect(state.sentBytes, isNull);
    expect(state.latestHandshake, isNull);
  });

  test('lit la protection système sans confondre inconnu et inactif', () {
    final VpnRuntimeState protected = VpnRuntimeState.fromWire(
      <Object?, Object?>{
        'phase': 'connected',
        'system_protection': <Object?, Object?>{
          'always_on': true,
          'lockdown': true,
          'resume_state': 'ready',
        },
      },
    );
    final VpnRuntimeState unknown = VpnRuntimeState.fromWire(<Object?, Object?>{
      'phase': 'idle',
      'system_protection': <Object?, Object?>{},
    });

    expect(protected.systemProtection.isActive, isTrue);
    expect(
      protected.systemProtection.resumeState,
      SystemProtectionResumeState.ready,
    );
    expect(unknown.systemProtection.alwaysOn, isNull);
    expect(unknown.systemProtection.lockdown, isNull);
    expect(unknown.systemProtection.isActive, isFalse);
  });

  // Revue du 26/11/2026 : le code natif ne nomme l'emplacement et le début
  // d'un tunnel que tant qu'il reste son tunnel actif. Une erreur qui les
  // nomme encore (échec avant son arrêt, arrêt non confirmé) le laisse.
  test('distingue une erreur native qui laisse son tunnel actif', () {
    VpnRuntimeState error([Map<Object?, Object?> extra = const {}]) =>
        VpnRuntimeState.fromWire(<Object?, Object?>{
          'status': 'error',
          'protocol': 'openvpn',
          'message_code': 'openvpn_identity_cleanup_pending',
          ...extra,
        });

    expect(error().noTunnelLeft, isTrue);
    expect(error({'location_id': 'frankfurt-01'}).noTunnelLeft, isFalse);
    expect(error({'location_name': 'Frankfurt 01'}).noTunnelLeft, isFalse);
    expect(error({'connected_at': 1726000000000}).noTunnelLeft, isFalse);
    // Même mal formé, un emplacement nommé garde le tunnel.
    expect(error({'location_id': '../secret'}).noTunnelLeft, isFalse);
    expect(
      error().copyWith(systemProtection: const SystemVpnProtection()),
      isA<VpnRuntimeState>().having(
        (s) => s.noTunnelLeft,
        'noTunnelLeft',
        true,
      ),
    );
    for (final String status in <String>['connecting', 'idle', 'inconnu']) {
      expect(
        VpnRuntimeState.fromWire(<Object?, Object?>{
          'status': status,
        }).noTunnelLeft,
        isFalse,
      );
    }
    expect(
      const VpnRuntimeState(phase: VpnRuntimePhase.error).noTunnelLeft,
      isFalse,
    );
  });

  // Campagne VM du 28/11/2026, E2 : une erreur native qui garde un service VPN
  // de l'app sans tunnel le dit (`host_without_tunnel`), et seulement elle.
  test('lit le service VPN gardé sans tunnel d’une erreur native', () {
    VpnRuntimeState state(String status, [Object? kept = true]) =>
        VpnRuntimeState.fromWire(<Object?, Object?>{
          'status': status,
          'message_code': 'system_vpn_resume_unavailable',
          if (kept != null) 'host_without_tunnel': kept,
        });

    expect(state('error').hostWithoutTunnel, isTrue);
    expect(state('error', null).hostWithoutTunnel, isFalse);
    expect(state('error', false).hostWithoutTunnel, isFalse);
    expect(state('error', 'true').hostWithoutTunnel, isFalse);
    expect(state('error', 1).hostWithoutTunnel, isFalse);
    for (final String status in <String>[
      'idle',
      'connecting',
      'connected',
      'disconnecting',
    ]) {
      expect(state(status).hostWithoutTunnel, isFalse, reason: status);
    }
    expect(
      state(
        'error',
      ).copyWith(systemProtection: const SystemVpnProtection()).hostWithoutTunnel,
      isTrue,
    );
    expect(
      const VpnRuntimeState(phase: VpnRuntimePhase.error).hostWithoutTunnel,
      isFalse,
    );
  });

  test('traite la reprise système comme une reconnexion visible', () {
    final VpnRuntimeState state = VpnRuntimeState.fromWire(<Object?, Object?>{
      'phase': 'connecting',
      'message_code': 'system_vpn_restoring',
    });

    expect(state.isReconnecting, isTrue);
  });

  // Audit du 9/12/2026, B11 : une reprise système sans tunnel qui attend un
  // réseau (resume_state waiting_network) attend comme une reprise
  // WireGuard, ainsi que le disent déjà la notification et la tuile
  // (VpnState.isWaitingForNetwork).
  test('lit l’attente de réseau d’une reprise système', () {
    VpnRuntimeState state(
      String code, {
      String status = 'connecting',
      String protocol = 'openvpn',
      String? resume = 'waiting_network',
    }) => VpnRuntimeState.fromWire(<Object?, Object?>{
      'status': status,
      'protocol': protocol,
      'message_code': code,
      if (resume != null)
        'system_protection': <Object?, Object?>{'resume_state': resume},
    });

    final VpnRuntimeState waiting = state('system_vpn_restoring');
    expect(waiting.isSystemRestore, isTrue);
    expect(waiting.isWaitingForNetwork, isTrue);
    expect(waiting.isReconnecting, isTrue);
    expect(waiting.isWireGuardRecovery, isFalse);
    expect(
      state('system_vpn_restoring', protocol: 'wireguard').isWaitingForNetwork,
      isTrue,
    );
    for (final String? resume in <String?>[
      null,
      'ready',
      'restoring',
      'blocked',
      'inconnu',
    ]) {
      final VpnRuntimeState restoring = state(
        'system_vpn_restoring',
        resume: resume,
      );
      expect(restoring.isSystemRestore, isTrue, reason: resume);
      expect(restoring.isWaitingForNetwork, isFalse, reason: resume);
    }
    // Seule une reprise en cours attend : ni une autre phase, ni un autre
    // code avec le même relevé.
    for (final String status in <String>['error', 'idle', 'connected']) {
      final VpnRuntimeState other = state(
        'system_vpn_restoring',
        status: status,
      );
      expect(other.isSystemRestore, isFalse, reason: status);
      expect(other.isWaitingForNetwork, isFalse, reason: status);
    }
    expect(state('openvpn_reconnecting').isWaitingForNetwork, isFalse);
    // La reprise WireGuard garde sa propre règle.
    expect(
      state(
        'wireguard_waiting_network',
        protocol: 'wireguard',
        resume: null,
      ).isWaitingForNetwork,
      isTrue,
    );
    expect(
      state(
        VpnRuntimeState.stealthRecoveryStalledCode,
        protocol: 'wireguard',
      ).isWaitingForNetwork,
      isFalse,
    );
  });
}
