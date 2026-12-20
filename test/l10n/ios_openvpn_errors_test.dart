import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_languages.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

import '../session/support/session_harness.dart';

void main() {
  const errors = {
    'openvpn_no_server_response': 'openvpn_connection_timeout',
    'openvpn_transport_failed': 'transport_failed',
    'openvpn_client_certificate_rejected': 'tls_alert_bad_certificate',
    'openvpn_tls_handshake_failed': 'tls_handshake_failed',
  };

  for (final entry in errors.entries) {
    test('iOS localizes ${entry.key} and keeps its diagnostic code', () async {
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
          protocol: VpnProtocol.openVpn,
          messageCode: entry.key,
        ),
      );
      await pumpEventQueue();

      final notice = h.controller.notice!;
      expect(notice.arguments['code'], entry.value);
      expect(notice.diagnosticCode, endsWith(' · ${entry.key}'));
      for (final language in AppLanguages.all) {
        final local = lookupAppLocalizations(language.locale);
        for (final key in [notice.titleKey, notice.messageKey]) {
          final text = AppCopy.resolve(local, key, arguments: notice.arguments);
          final fallback = AppCopy.resolve(
            local,
            key,
            arguments: {...notice.arguments, 'code': '__unknown__'},
          );
          expect(text, isNotEmpty, reason: '${language.tag} $key');
          expect(text, isNot(fallback), reason: '${language.tag} $key');
        }
      }
    });
  }
}
