import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

import '../session/support/session_harness.dart';

/// Every OpenVPN code the extension can end an attempt or a session with
/// (FZOpenVPNFailure.hpp, FZOpenVPNProfile.hpp, FZOpenVPNCore.cpp,
/// FZOpenVPNClient.mm, OpenVpnController.swift), with the message code its
/// notice uses. The Runner relays any `openvpn_*` code as it is
/// (TunnelModule.failure); the other controller codes (invalid_configuration,
/// tunnel_active, network_protection_failed...) reach Flutter as
/// openvpn_start_failed.
const _errors = <String, String>{
  // ClassifyOpenVpnCoreEvent.
  'openvpn_auth_failed': 'openvpn_auth_failed',
  'openvpn_connection_timeout': 'openvpn_connection_timeout',
  'openvpn_inactive_timeout': 'openvpn_inactive_timeout',
  'openvpn_client_restart': 'openvpn_client_restart',
  'openvpn_client_setup_failed': 'openvpn_client_setup_failed',
  'openvpn_client_halted': 'openvpn_client_halted',
  'openvpn_session_expired': 'openvpn_session_expired',
  'openvpn_credentials_required': 'openvpn_credentials_required',
  'openvpn_dynamic_challenge_required': 'openvpn_credentials_required',
  'openvpn_proxy_credentials_required': 'openvpn_credentials_required',
  'openvpn_proxy_failed': 'openvpn_proxy_failed',
  'openvpn_relay_failed': 'openvpn_proxy_failed',
  'openvpn_compression_failed': 'openvpn_compression_failed',
  'openvpn_ntlm_crypto_unavailable': 'openvpn_ntlm_crypto_unavailable',
  'openvpn_feature_unsupported': 'openvpn_feature_unsupported',
  'openvpn_profile_crypto_failed': 'openvpn_profile_rejected',
  'openvpn_local_identity_mismatch': 'openvpn_identity_inconsistent',
  'openvpn_certificate_expired': 'openvpn_certificate_expired',
  'openvpn_client_certificate_rejected': 'tls_alert_bad_certificate',
  'openvpn_certificate_validation_failed': 'certificate_validation_failed',
  'openvpn_tls_handshake_failed': 'tls_handshake_failed',
  'openvpn_adapter_failed': 'tun_interface_create_failed',
  'openvpn_client_config_failed': 'openvpn_profile_rejected',
  'openvpn_transport_failed': 'transport_failed',
  'openvpn_connection_failed': 'openvpn_connection_failed',
  // ClassifyOpenVpnAttemptFailure and the liveness check.
  'openvpn_dns_configuration_failed': 'tun_dns_missing',
  'openvpn_network_configuration_failed': 'tun_configuration_rejected',
  'openvpn_no_server_response': 'openvpn_connection_timeout',
  'openvpn_core_stalled': 'openvpn_core_status_error',
  // Stop of Core (FZOpenVPNCore.cpp), named in the diagnostic vocabulary.
  'openvpn_stop_timeout': 'openvpn_stop_timeout',
  // Profile checks (FZOpenVPNProfile.hpp, OpenVpnController.swift).
  'openvpn_tls_verification_required': 'openvpn_tls_verification_required',
  'openvpn_cipher_invalid': 'openvpn_cipher_invalid',
  'openvpn_profile_rejected': 'openvpn_profile_rejected',
  'openvpn_local_identity_failed': 'openvpn_identity_inconsistent',
  // Any other controller code, as TunnelModule.failure relays it.
  'openvpn_start_failed': 'openvpn_start_failed',
};

/// Quoted codes of these sources that are no end of an attempt.
const _notEnds = <String>{
  // Progress markers: an attempt that ends on one reports
  // openvpn_connection_failed (IsProgressCode) or a classified failure.
  'openvpn_transport_started',
  'openvpn_adapter_opened',
  // Diagnostic vocabulary only (SafeOpenVpnFailure): nothing records it.
  'openvpn_cleanup_failed',
  // Stage of a failed start (FZOpenVPNClient.mm), whose code is
  // openvpn_connection_failed.
  'openvpn_native_exception',
};

/// Every source that names a code of the OpenVPN engine: a code added to one
/// of them must be listed above.
const _sources = <String>[
  'ios/PacketTunnel/OpenVPN/FZOpenVPNFailure.hpp',
  'ios/PacketTunnel/OpenVPN/FZOpenVPNProfile.hpp',
  'ios/PacketTunnel/OpenVPN/FZOpenVPNCore.cpp',
  'ios/PacketTunnel/OpenVPN/FZOpenVPNClient.mm',
  'ios/PacketTunnel/OpenVPN/OpenVpnController.swift',
];

/// Builds the notice of [code] in a signed-in session, as the tunnel stream
/// reports it, and checks that its title and message are its own in every
/// language, never those of the unclassified branch.
Future<void> _expectLocalized(
  String code,
  String localizationCode, {
  VpnProtocol protocol = VpnProtocol.openVpn,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final h = SessionHarness.guest(
    session('guest-token'),
    tunnel: const VpnRuntimeState(phase: VpnRuntimePhase.idle),
  );
  addTearDown(h.close);
  await h.controller.initialize();
  h.tunnel.emit(
    VpnRuntimeState(
      phase: VpnRuntimePhase.error,
      protocol: protocol,
      messageCode: code,
    ),
  );
  await pumpEventQueue();

  final notice = h.controller.notice!;
  expect(notice.titleKey, 'notice.native.title');
  expect(notice.arguments['code'], localizationCode);
  // The diagnostic keeps the code native code reported.
  expect(notice.diagnosticCode, endsWith(' · $code'));
  for (final language in AppLanguages.all) {
    final local = lookupAppLocalizations(language.locale);
    for (final key in [notice.titleKey, notice.messageKey]) {
      final text = AppCopy.resolve(local, key, arguments: notice.arguments);
      final fallback = AppCopy.resolve(
        local,
        key,
        arguments: {...notice.arguments, 'code': '__unknown__'},
      );
      expect(text, isNotEmpty, reason: '${language.tag} $key $code');
      expect(text, isNot(fallback), reason: '${language.tag} $key $code');
    }
  }
}

void main() {
  // AUDIT-IOS-4 07: nine of these codes showed the unclassified branch.
  test('the list covers every OpenVPN code the extension produces', () {
    final quoted = RegExp(r'"(openvpn_[a-z0-9_]+)"');
    final produced = <String>{
      for (final path in _sources)
        for (final match in quoted.allMatches(File(path).readAsStringSync()))
          match.group(1)!,
    }.difference(_notEnds);
    expect(produced, isNotEmpty);
    expect(produced.difference(_errors.keys.toSet()), isEmpty);
  });

  for (final entry in _errors.entries) {
    test('iOS localizes ${entry.key} and keeps its diagnostic code', () async {
      await _expectLocalized(entry.key, entry.value);
    });
  }

  // AUDIT-IOS-4 08: an identity call that meets a running provider without
  // a record, or a stop that cannot load the configuration.
  for (final protocol in VpnProtocol.values) {
    test('iOS localizes tunnel_stop_failed (${protocol.name})', () async {
      await _expectLocalized(
        'tunnel_stop_failed',
        'tunnel_stop_failed',
        protocol: protocol,
      );
    });
  }

  test('tunnel_stop_failed keeps the meaning of the controller text', () {
    for (final language in AppLanguages.all) {
      final local = lookupAppLocalizations(language.locale);
      expect(
        local.notice_native_message('tunnel_stop_failed', 'VPN'),
        local.notice_controller_message('tunnel_stop_failed', ''),
        reason: language.tag,
      );
      expect(
        local.notice_native_title('tunnel_stop_failed', 'VPN'),
        isNot(local.notice_native_title('other', 'VPN')),
        reason: language.tag,
      );
    }
  });
}
