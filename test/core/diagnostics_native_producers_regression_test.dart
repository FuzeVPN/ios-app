import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/diagnostic_codes.dart';
import 'package:fuzevpn_ios/core/diagnostic_schema.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

// Expected wire categories are independent of diagnosticCodeAliases. Keep the
// native producer inventory separate so a missing alias cannot hide itself.
const _eventCategories = <String, String>{
  'openvpn_external_pki_failed': 'openvpn_external_pki_failed',
  'tls_alert_unknown_ca': 'tls_alert_unknown_ca',
  'tls_alert_bad_certificate': 'tls_alert_bad_certificate',
  'tls_alert_unsupported_certificate': 'tls_alert_unsupported_certificate',
  'tls_signature_algorithm_rejected': 'tls_signature_algorithm_rejected',
  'tls_handshake_rejected': 'tls_handshake_rejected',
  'tls_client_certificate_required': 'tls_client_certificate_required',
  'tls_alert_misc': 'tls_alert_misc',
  'tls_version_rejected': 'tls_version_rejected',
  'tls_certificate_expired': 'tls_certificate_expired',
  'tls_certificate_revoked': 'tls_certificate_revoked',
  'certificate_validation_failed': 'certificate_validation_failed',
  'openvpn_auth_failed': 'openvpn_auth_failed',
  'tls_handshake_failed': 'tls_handshake_failed',
  'tun_setup_failed': 'tun_setup_failed',
  'tun_interface_create_failed': 'tun_interface_create_failed',
  'tun_interface_disabled': 'tun_interface_disabled',
  'tun_halted': 'tun_halted',
  'tun_failed': 'tun_failed',
  'profile_rejected': 'profile_rejected',
  'transport_failed': 'openvpn_transport_failed',
  'openvpn_connection_timeout': 'openvpn_connection_timeout',
  'openvpn_inactive_timeout': 'request_timeout',
  'openvpn_client_restart': 'openvpn_connection_failed',
  'openvpn_client_setup_failed': 'openvpn_client_setup_failed',
  'openvpn_client_halted': 'openvpn_client_halted',
  'openvpn_session_expired': 'session_expired',
  'openvpn_credentials_required': 'openvpn_auth_failed',
  'openvpn_dynamic_challenge_required': 'openvpn_auth_failed',
  'openvpn_proxy_credentials_required': 'proxy_authentication_failed',
  'openvpn_proxy_failed': 'proxy_unavailable',
  'openvpn_relay_failed': 'openvpn_transport_failed',
  'openvpn_compression_failed': 'openvpn_profile_rejected',
  'openvpn_ntlm_crypto_unavailable': 'openvpn_profile_crypto_failed',
  'openvpn_feature_unsupported': 'openvpn_profile_rejected',
  'connection_failed': 'openvpn_connection_failed',
};

// All TUN literals in the entire adapter, including the establishment return
// code switch outside FailureForEvent, must retain an existing v1 category.
const _tunCategories = <String, String>{
  'tun_setup_failed': 'tun_setup_failed',
  'tun_interface_create_failed': 'tun_interface_create_failed',
  'tun_interface_disabled': 'tun_interface_disabled',
  'tun_halted': 'tun_halted',
  'tun_failed': 'tun_failed',
  'tun_establish_failed': 'tun_failed',
  'tun_addresses_missing': 'openvpn_network_configuration_failed',
  'tun_dns_missing': 'openvpn_dns_configuration_failed',
  'tun_routes_missing': 'openvpn_network_configuration_failed',
  'tun_network_mismatch': 'tun_network_mismatch',
  'tun_already_established': 'tun_failed',
  'tun_plan_rejected': 'openvpn_network_configuration_failed',
  'tun_permission_revoked': 'permission_denied',
  'tun_establish_returned_null': 'tun_establish_returned_null',
  'tun_establish_exception': 'tun_establish_exception',
};

// Keep existing wire categories for the shared controller even when the
// platform doesn't expose the corresponding Android-specific service.
const _nativeFailureCategories = <String, String>{
  // VPN authorization: the user's consent or the permission dialog.
  'activity_destroyed': 'vpn_permission_request_failed',
  'permission_request_in_progress': 'vpn_permission_request_failed',
  'vpn_disclosure_required': 'permission_denied',
  'vpn_permission_denied': 'permission_denied',
  // Refused because another app's VPN is active (its permanent VPN, 20/11/2026).
  'vpn_permission_other_vpn': 'permission_denied',
  'vpn_permission_required': 'permission_denied',
  // Local arguments and identifiers rejected before any tunnel effect.
  'invalid_account_id': 'invalid_configuration',
  'invalid_arguments': 'invalid_configuration',
  'invalid_device_id': 'invalid_configuration',
  'invalid_guest_credential': 'invalid_configuration',
  // OpenVPN profile validation (C++ ProfileValidator and Kotlin activation).
  'invalid_identity_alias': 'profile_rejected',
  'openvpn_cipher_invalid': 'profile_invalid_cipher',
  'openvpn_tls_verification_required': 'profile_missing_required_directive',
  'profile_invalid_dns': 'profile_rejected',
  'profile_invalid_encoding': 'profile_rejected',
  'profile_invalid_identity_alias': 'profile_rejected',
  'profile_too_large': 'profile_rejected',
  // OpenVPN identity, signer and native engine.
  'core_unavailable': 'openvpn_core_unavailable',
  'openvpn_csr_required': 'openvpn_identity_unavailable',
  'openvpn_identity_in_use': 'openvpn_operation_pending',
  'openvpn_profile_revoked_cleaned': 'device_identity_revoked',
  // A renewal held by the API's 429 until its Retry-After (16/11/2026).
  'openvpn_renewal_rate_limited': 'rate_limited',
  'openvpn_renewal_required': 'openvpn_certificate_expired',
  'platform_callback_failed': 'openvpn_external_pki_failed',
  'platform_identity_unavailable': 'openvpn_identity_unavailable',
  'platform_signature_failed': 'openvpn_external_pki_failed',
  'session_busy': 'openvpn_operation_pending',
  // OpenVPN connection and recovery.
  'openvpn_connection_proof_missing': 'openvpn_connection_failed',
  'openvpn_reconnect_required': 'openvpn_transport_failed',
  'openvpn_recovery_failed': 'openvpn_connection_failed',
  // Tunnel start and end, both protocols.
  'quick_tile_operation_failed': 'native_operation_failed',
  'quick_tile_profile_unavailable': 'tunnel_start_failed',
  'tunnel_active_for_another_account': 'tunnel_start_failed',
  'tunnel_already_active': 'tunnel_start_failed',
  'tunnel_disconnected': 'tunnel_failure',
  'wireguard_identity_in_use': 'cleanup_failed',
  'wireguard_operation_pending': 'tunnel_start_failed',
  // Review round 2: a user stop under always-on opens Android's VPN settings
  // (disconnectByUser); when they cannot open, the controller records the
  // code through _nativeNotice. The user's stop request failed. Since the VM
  // campaign of 11/12/2026, disconnectByUser stops in the app instead and
  // only openVpnSettings answers this code, which the controller swallows:
  // the category stays for a native stop that would still answer it.
  'vpn_settings_unavailable': 'tunnel_stop_failed',
  // Stealth mode: the Xray engine, the cached entries, the handshake through
  // the envelope, and the saved profile of a start without the API.
  'cached_profile_unavailable': 'tunnel_start_failed',
  'stealth_engine_unavailable': 'runtime_unavailable',
  'stealth_entries_invalid': 'invalid_configuration',
  'stealth_entries_unavailable': 'tunnel_start_failed',
  'stealth_handshake_timeout': 'handshake_timeout',
  // System VPN resume record and its saved session.
  'system_vpn_resume_blocked': 'system_vpn_resume_failed',
  'system_vpn_resume_error_invalid': 'system_vpn_resume_corrupt',
  'system_vpn_resume_unavailable': 'system_vpn_resume_failed',
};

String _swift(String path) => File('ios/$path.swift').readAsStringSync();

String _failureHeader() =>
    File('ios/PacketTunnel/OpenVPN/FZOpenVPNFailure.hpp').readAsStringSync();

Set<String> _failureCodes(String text) => RegExp(
  r'return "(openvpn_[a-z0-9_]+)"',
).allMatches(text).map((match) => match[1]!).toSet();

Map<String, Set<String>> _bridgeErrors() {
  final inventory = <String, Set<String>>{};
  for (final entity in Directory('ios/Runner').listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.swift')) continue;
    final path = entity.path.replaceAll(r'\', '/');
    if (!RegExp(
      r'/(Bridge|Tunnel|Storage|Session)/|/PlatformModule\.swift$|/DiagnosticExporter\.swift$',
    ).hasMatch(path)) {
      continue;
    }
    for (final match in RegExp(
      r'\bBridgeError\(\s*"([a-z0-9_]+)"',
    ).allMatches(entity.readAsStringSync())) {
      inventory.putIfAbsent(match[1]!, () => <String>{}).add(path);
    }
  }
  return inventory;
}

void main() {
  test('Core events map to public v1 diagnostic categories', () {
    final header = _failureHeader();
    final codes = _failureCodes(
      header.substring(
        header.indexOf('ClassifyOpenVpnCoreEvent('),
        header.indexOf('enum class TunApplyFailure'),
      ),
    );
    expect(codes, {
      'openvpn_auth_failed',
      'openvpn_connection_timeout',
      'openvpn_inactive_timeout',
      'openvpn_client_restart',
      'openvpn_client_setup_failed',
      'openvpn_client_halted',
      'openvpn_session_expired',
      'openvpn_credentials_required',
      'openvpn_dynamic_challenge_required',
      'openvpn_proxy_credentials_required',
      'openvpn_proxy_failed',
      'openvpn_relay_failed',
      'openvpn_compression_failed',
      'openvpn_ntlm_crypto_unavailable',
      'openvpn_feature_unsupported',
      'openvpn_adapter_failed',
      'openvpn_profile_crypto_failed',
      'openvpn_local_identity_mismatch',
      'openvpn_certificate_expired',
      'openvpn_client_certificate_rejected',
      'openvpn_certificate_validation_failed',
      'openvpn_tls_handshake_failed',
      'openvpn_client_config_failed',
      'openvpn_transport_failed',
      'openvpn_connection_failed',
    });
    for (final code in codes) {
      expect(
        diagnosticCode(code),
        code == 'openvpn_client_certificate_rejected'
            ? 'certificate_invalid'
            : _eventCategories[code] ?? code,
        reason: code,
      );
    }
    for (final entry in {..._eventCategories, ..._tunCategories}.entries) {
      expect(diagnosticCodes, contains(entry.value), reason: entry.key);
      expect(diagnosticCode(entry.key), entry.value, reason: entry.key);
    }
  });

  test('every TUN apply failure is explicitly handled by OpenVPN Core', () {
    final header = _failureHeader();
    final cases = RegExp(
      r'enum class TunApplyFailure\s*\{([^}]+)\}',
    ).firstMatch(header)![1]!.split(',').map((name) => name.trim()).toSet();
    final classifier = header.substring(
      header.indexOf('ClassifyOpenVpnAttemptFailure('),
      header.indexOf('struct OpenVpnConnectionState'),
    );
    final branches = RegExp(
      r'case TunApplyFailure::([a-z_]+):',
    ).allMatches(classifier).map((match) => match[1]!).toSet();
    expect(cases, {'none', 'addresses', 'routes', 'dns', 'settings_apply'});
    expect(branches, cases);
    expect(_failureCodes(classifier), {
      'openvpn_network_configuration_failed',
      'openvpn_dns_configuration_failed',
      'openvpn_no_server_response',
      'openvpn_core_stalled',
    });
    for (final code in _failureCodes(classifier)) {
      expect(diagnosticCode(code), code);
    }
  });

  for (final entry in {..._eventCategories, ..._tunCategories}.entries) {
    test(
      'real controller retains ${entry.key} in error, events and checks',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        fixture.emit(entry.key);
        if (entry.key == 'tun_plan_rejected' ||
            entry.key == 'tun_establish_failed') {
          expect(
            fixture.controller.notice!.arguments['code'],
            'tun_configuration_rejected',
          );
        }
        fixture.expectReport(entry.key, entry.value);
      },
    );
  }

  test(
    'arbitrary native strings stay unknown through the real controller',
    () async {
      for (final code in [
        'tun_plan_rejected_private_fixture',
        'tun_establish_failed private@example.invalid',
        'TUN_PLAN_REJECTED',
        ' tun_plan_rejected',
        'tun_plan_rejected ',
        'https://private.invalid/fixture',
        'private_key_synthetic_0123456789',
      ]) {
        final fixture = _Fixture();
        try {
          fixture.emit(code);
          fixture.expectReport(code, 'unknown_error');
          expect(fixture.service.preparedReport!.json, isNot(contains(code)));
        } finally {
          await fixture.dispose();
        }
      }
      for (final value in <Object?>[
        null,
        7,
        <String>[],
        {'code': 'tun_plan_rejected'},
      ]) {
        expect(diagnosticCode(value), 'unknown_error');
      }
    },
  );

  test('every typed VPN bridge failure has a category or a local handler', () {
    final errors = _bridgeErrors();
    // These are consumed by the report export, renewal or session lifecycle
    // state machines and do not describe a tunnel failure.
    const local = {
      'diagnostic_export_in_progress',
      'diagnostic_export_failed',
      'diagnostic_export_invalid',
      'diagnostic_metadata_unavailable',
      'diagnostic_snapshot_unavailable',
      'session_operation_cancelled',
      'session_ending',
      'session_logout_pending',
      'session_renewal_invalid',
      'session_renewal_unavailable',
      'session_refresh_expired',
      'session_unauthorized',
    };
    expect(
      errors.keys,
      containsAll([
        'invalid_arguments',
        'secure_storage_corrupt',
        'secure_storage_read_failed',
        'vpn_permission_denied',
        'session_operation_cancelled',
        'vpn_settings_unavailable',
      ]),
    );
    final unmapped = <String, Set<String>>{};
    for (final entry in errors.entries) {
      if (!local.contains(entry.key) &&
          diagnosticCode(entry.key) == 'unknown_error') {
        unmapped[entry.key] = entry.value;
      }
    }
    expect(unmapped, isEmpty);
  });

  test('the native diagnostic snapshot only projects cached public fields', () {
    final module = _swift('Runner/Platform/PlatformModule');
    final snapshot = module.substring(module.indexOf('private func snapshot('));
    expect(snapshot, contains('state.currentStateMap()'));
    for (final field in [
      'status',
      'system_protection',
      'sent_bytes',
      'received_bytes',
      'message_code',
      'latest_handshake',
      'ip_families',
    ]) {
      expect(snapshot, contains('"$field"'));
    }
    for (final field in [
      'account_id',
      'device_id',
      'location_id',
      'location_name',
      'access_token',
      'private_key',
      'openvpn_revocation',
      'session_termination',
    ]) {
      expect(snapshot, isNot(contains(field)));
    }
    expect(snapshot, isNot(contains('sendProviderMessage')));
    for (final path in [
      'lib/billing_controller.dart',
      'lib/play_billing_bridge.dart',
      'lib/core/play_billing.dart',
      'lib/google_auth_controller.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, isNot(contains('DiagnosticService')), reason: path);
      expect(source, isNot(contains('recordError(')), reason: path);
      expect(source, isNot(contains('diagnostics.dart')), reason: path);
    }
  });

  test('native failure details cannot replace a typed public code', () {
    final support = _swift('Runner/Bridge/BridgeReply');
    final failure = support.substring(
      support.indexOf('func failure(_ error: Error)'),
    );
    expect(
      failure,
      contains('error as? BridgeError ?? BridgeError.operationFailed'),
    );
    expect(failure, contains('code: failure.code, message: failure.code'));
    expect(failure, isNot(contains('localizedDescription')));
    expect(failure, isNot(contains('String(describing:')));
    // The text of a Core event is only searched: each code is a literal.
    final native = _failureHeader();
    final classifier = native.substring(
      native.indexOf('ClassifyOpenVpnCoreEvent('),
      native.indexOf('enum class TunApplyFailure'),
    );
    expect(
      RegExp(r'\breturn ([^;]+);')
          .allMatches(classifier)
          .map((match) => match[1]!)
          .where((value) => !RegExp(r'^"openvpn_[a-z_]+"$').hasMatch(value)),
      ['text.find(part) != std::string_view::npos'],
    );
    for (final code in [
      'invalid_token',
      'invalid_profile',
      'storage_value_too_large',
      'session_transport_failed',
      'openvpn_native_state_unavailable',
    ]) {
      expect(diagnosticCode(code), 'unknown_error');
    }
  });

  test('A13-03 aliases only target existing v1 categories', () {
    expect(diagnosticCodes, hasLength(206));
    for (final entry in diagnosticCodeAliases.entries) {
      expect(diagnosticCodes, isNot(contains(entry.key)), reason: entry.key);
      expect(diagnosticCodes, contains(entry.value), reason: entry.key);
      expect(diagnosticCodeAliases, isNot(contains(entry.value)));
    }
    for (final entry in _nativeFailureCategories.entries) {
      expect(entry.value, isNot('unknown_error'), reason: entry.key);
      expect(diagnosticCodes, contains(entry.value), reason: entry.key);
      expect(diagnosticCode(entry.key), entry.value, reason: entry.key);
    }
    // Near misses of the new codes still stay unknown.
    for (final code in [
      'profile_too_large ',
      'PROFILE_TOO_LARGE',
      'tunnel_disconnected_private',
      'vpn-permission-denied',
      'session_busy\n',
    ]) {
      expect(diagnosticCode(code), 'unknown_error', reason: code);
    }
  });

  for (final entry in _nativeFailureCategories.entries) {
    test(
      'A13-03 real controller retains ${entry.key} as ${entry.value}',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        fixture.emit(entry.key);
        fixture.expectReport(entry.key, entry.value);
        expect(
          fixture.service.preparedReport!.json,
          isNot(contains('"${entry.key}"')),
        );
      },
    );
  }

  // Review round 2 (probe D1): the only path that records this native code is
  // a user stop under always-on, when Android's VPN settings cannot open.
  // Native code now stops in the app there (VM campaign of 11/12/2026): this
  // double keeps the former answer, to pin how the controller records it.
  test('A13-03 a user stop whose VPN settings cannot open is recorded as '
      'tunnel_stop_failed by the real controller', () async {
    final transport = _OfflineTransport();
    final service = DiagnosticService(
      transport: transport,
      baseUri: Uri.parse('https://synthetic.invalid'),
      scheduleRetries: false,
    );
    service.setMetadata({'app_version': '1.2.3'});
    final tunnel = _SystemTunnel();
    final controller = VpnAppController(
      api: _NoData(),
      sessionStore: _NoData(),
      preferences: _NoData(),
      tunnel: tunnel,
      diagnostics: service,
    );
    addTearDown(() async {
      controller.dispose();
      await tunnel.close();
    });
    await controller.disconnect(userRequested: true, forceNativeStop: true);
    expect(tunnel.userStops, 1);
    expect(controller.tunnelState.messageCode, 'vpn_settings_unavailable');
    final report = service
        .prepareFull(
          snapshot: const {},
          state: 'error',
          protocol: 'wireguard',
          checks: const [],
        )
        .toJson();
    expect((report['error'] as Map)['code'], 'tunnel_stop_failed');
    final coded = (report['events'] as List)
        .cast<Map<String, dynamic>>()
        .where((event) => event.containsKey('code'))
        .toList();
    expect(coded, isNotEmpty);
    for (final event in coded) {
      expect(event['code'], 'tunnel_stop_failed');
    }
    expect(jsonEncode(report), isNot(contains('vpn_settings_unavailable')));
    expect(transport.requests, 0);
  });

  test('A13-03 profile refusals regain automatic reports, user refusals '
      'stay manual', () async {
    Future<List<Map<String, dynamic>>> automatic(String code) async {
      final transport = _RecordingTransport();
      final service = DiagnosticService(
        transport: transport,
        baseUri: Uri.parse('https://synthetic.invalid'),
        scheduleRetries: false,
      );
      addTearDown(service.dispose);
      service.setMetadata({'app_version': '1.2.3'});
      service.setSession(
        accountId: 'synthetic-account',
        token: 'synthetic-token',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      );
      service.setAutomaticConsent(true);
      service.recordError(code, operation: 'connect', domain: 'tunnel');
      await service.retryPending();
      return transport.bodies;
    }

    for (final entry in {
      'profile_invalid_dns': 'profile_rejected',
      'profile_too_large': 'profile_rejected',
      'profile_invalid_encoding': 'profile_rejected',
      'openvpn_cipher_invalid': 'profile_invalid_cipher',
      'openvpn_tls_verification_required': 'profile_missing_required_directive',
      'profile_invalid_ca': 'profile_invalid_ca',
      // A user who cannot stop the VPN from the app is reported too.
      'vpn_settings_unavailable': 'tunnel_stop_failed',
    }.entries) {
      final bodies = await automatic(entry.key);
      expect(bodies, hasLength(1), reason: entry.key);
      expect((bodies.single['error'] as Map)['code'], entry.value);
      if (entry.key != entry.value) {
        expect(jsonEncode(bodies.single), isNot(contains('"${entry.key}"')));
      }
    }
    for (final code in [
      'vpn_permission_denied',
      // Another app's VPN refused the permission: not an app failure (20/11/2026).
      'vpn_permission_other_vpn',
      'vpn_permission_required',
      'vpn_disclosure_required',
      'tunnel_disconnected',
      'wireguard_operation_pending',
      'openvpn_identity_in_use',
      'session_operation_cancelled',
    ]) {
      expect(await automatic(code), isEmpty, reason: code);
    }
  });
}

class _RecordingTransport extends ApiHttpTransport {
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    final body = jsonDecode(request.body!) as Map<String, dynamic>;
    bodies.add(body);
    return ApiHttpResponse(
      statusCode: 201,
      headers: const {},
      body: jsonEncode({
        'status': 'received',
        'duplicate': false,
        'report_id': 'a1000000-0000-4000-8000-000000000099',
        'client_report_id': body['report_id'],
        'received_at': '2026-09-23T00:00:00Z',
        'expires_at': '2026-10-23T00:00:00Z',
      }),
    );
  }
}

class _Fixture {
  _Fixture() {
    service.setMetadata({'app_version': '1.2.3'});
    controller = VpnAppController(
      api: _NoData(),
      sessionStore: _NoData(),
      preferences: _NoData(),
      tunnel: tunnel,
      diagnostics: service,
    );
  }

  final transport = _OfflineTransport();
  final tunnel = _Tunnel();
  late final service = DiagnosticService(
    transport: transport,
    baseUri: Uri.parse('https://synthetic.invalid'),
    scheduleRetries: false,
  );
  late final VpnAppController controller;

  void emit(String code) => tunnel.events.add(
    VpnRuntimeState(
      phase: VpnRuntimePhase.error,
      protocol: VpnProtocol.openVpn,
      messageCode: code,
    ),
  );

  void expectReport(String sourceCode, String expectedCode) {
    final report = service
        .prepareFull(
          snapshot: const {},
          state: 'error',
          protocol: 'openvpn',
          checks: [
            {'id': 'tunnel_connection', 'result': 'failed', 'code': sourceCode},
          ],
        )
        .toJson();
    expect((report['error'] as Map)['code'], expectedCode);
    expect(((report['checks'] as List).single as Map)['code'], expectedCode);
    final events = report['events'] as List;
    expect(events, hasLength(2));
    expect(events.where((event) => event['source'] == 'native'), hasLength(1));
    expect(
      events.where((event) => event['source'] == 'controller'),
      hasLength(1),
    );
    for (final event in events) {
      expect((event as Map)['code'], expectedCode);
    }
    expect(transport.requests, 0);
  }

  Future<void> dispose() async {
    controller.dispose();
    await tunnel.close();
  }
}

class _OfflineTransport extends ApiHttpTransport {
  int requests = 0;

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests++;
    throw StateError('No diagnostic must be submitted');
  }
}

class _Tunnel implements VpnTunnelGateway {
  final events = StreamController<VpnRuntimeState>.broadcast(sync: true);

  Future<void> close() => events.close();

  @override
  Stream<VpnRuntimeState> get states => events.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A tunnel whose user stop asks Android's VPN settings, which cannot open.
class _SystemTunnel extends _Tunnel implements VpnSystemProtectionGateway {
  int userStops = 0;

  @override
  Future<void> disconnectByUser() async {
    userStops++;
    throw const NativeVpnException('vpn_settings_unavailable');
  }
}

class _NoData
    implements VpnApiRepository, SecureSessionStore, AppPreferenceStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
