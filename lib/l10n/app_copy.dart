import 'package:flutter/widgets.dart';

import '../core/platform_features.dart';
import 'generated/app_localizations.dart';

part 'app_copy.g.dart';

extension AppCopyContext on BuildContext {
  String copy(
    String key, {
    Map<String, Object?> arguments = const <String, Object?>{},
  }) => AppCopy.resolve(AppLocalizations.of(this), key, arguments: arguments);

  String get billingDeleteAccountWarning =>
      copy('billing.deleteAccountWarning');
  String get billingDeleteAccountContinue =>
      copy('billing.deleteAccountContinue');
}

abstract final class AppCopy {
  static String resolve(
    AppLocalizations localizations,
    String key, {
    Map<String, Object?> arguments = const <String, Object?>{},
  }) {
    final text = switch (key) {
      'google.conflict' ||
      'google.identityConflict' => localizations.google_conflict,
      // The captive portal text of a notice, which needs no title.
      'guest.captivePortal' => localizations.notice_api_message(
        'network_captive_portal',
      ),
      // What native code sees of the phone's network after an account
      // action failed outside a notice (Google, subscription): the texts of
      // the guest and notice messages, which need no title.
      'network.offline' => localizations.guest_networkOffline,
      'network.captivePortal' => localizations.notice_api_message(
        'network_captive_portal',
      ),
      'network.unvalidated' => localizations.notice_api_message(
        'network_unvalidated',
      ),
      'network.apiUnreachable' => localizations.guest_apiUnreachable,
      'guest.webCheckoutPending' => localizations.notice_api_message(
        'guest_checkout_pending',
      ),
      'guest.webClaimPending' => localizations.notice_api_message(
        'guest_claim_pending',
      ),
      'guest.deviceLimit' => localizations.guest_deviceLimit(
        arguments['limit'] ?? '',
      ),
      'billing.trialDays' => localizations.billing_trialDays(
        arguments['days'] as String? ?? '',
      ),
      'billing.trialFirstCharge' => localizations.billing_trialFirstCharge(
        arguments['date'] as String? ?? '',
      ),
      'billing.trialTerms' =>
        PlatformFeatures.isIos
            ? localizations.billing_iosTrialTerms
            : localizations.billing_trialTerms,
      'billing.trialThenMonthly' => localizations.billing_trialThenMonthly(
        arguments['price'] as String? ?? '',
      ),
      'billing.trialThenYearly' => localizations.billing_trialThenYearly(
        arguments['price'] as String? ?? '',
      ),
      // App Store terms name the 24-hour cancellation deadline.
      'billing.renewalMonthly' =>
        PlatformFeatures.isIos
            ? localizations.billing_iosRenewalMonthly
            : localizations.billing_renewalMonthly,
      'billing.renewalYearly' =>
        PlatformFeatures.isIos
            ? localizations.billing_iosRenewalYearly
            : localizations.billing_renewalYearly,
      'billing.accessUntil' => localizations.billing_accessUntil(
        arguments['date'] as String? ?? '',
      ),
      'locations.viewCities' => localizations.locations_viewCities(
        arguments['name'] as String? ?? '',
      ),
      'locations.viewServers' => localizations.locations_viewServers(
        arguments['name'] as String? ?? '',
      ),
      'locations.countryCount' => localizations.locations_countryCount(
        arguments['count'] as int? ?? 0,
      ),
      'locations.cityCount' => localizations.locations_cityCount(
        arguments['count'] as int? ?? 0,
      ),
      'locations.serverCount' => localizations.locations_serverCount(
        arguments['count'] as int? ?? 0,
      ),
      'locations.backToCities' => localizations.locations_backToCities(
        arguments['name'] as String? ?? '',
      ),
      'locations.chooseCountry' => localizations.locations_chooseCountry(
        arguments['name'] as String? ?? '',
      ),
      'locations.chooseCity' => localizations.locations_chooseCity(
        arguments['name'] as String? ?? '',
      ),
      'smartDns.nextChange' => localizations.smartDns_nextChange(
        arguments['date'] as String? ?? '',
      ),
      'locations.changeActive' => localizations.locations_changeActive(
        arguments['name'] as String? ?? '',
      ),
      'locations.changeIdle' => localizations.locations_changeIdle(
        arguments['name'] as String? ?? '',
      ),
      'devices.profileStatus' => localizations.devices_profileStatus(
        arguments['status'] as String? ?? '',
      ),
      'locations.results' => localizations.locations_results(
        arguments['count'] as int? ?? 0,
      ),
      'locations.addFavorite' => localizations.locations_addFavorite(
        arguments['name'] as String? ?? '',
      ),
      'locations.removeFavorite' => localizations.locations_removeFavorite(
        arguments['name'] as String? ?? '',
      ),
      'diagnostics.receipt' => localizations.diagnostics_receipt(
        arguments['id'] ?? '',
      ),
      'diagnostics.received' => localizations.diagnostics_received(
        arguments['date'] ?? '',
      ),
      'diagnostics.expires' => localizations.diagnostics_expires(
        arguments['date'] ?? '',
      ),
      'diagnostics.eventCount' => localizations.diagnostics_eventCount(
        arguments['count'] as int? ?? 0,
      ),
      'diagnostics.checkName' => localizations.diagnostics_checkName(
        arguments['id'] as String? ?? '',
      ),
      'diagnostics.checkResult' => localizations.diagnostics_checkResult(
        arguments['result'] as String? ?? '',
      ),
      'auth.step.account' => localizations.auth_stepAccount,
      'auth.step.identity' => localizations.auth_stepIdentity,
      'auth.step.address' => localizations.auth_stepAddress,
      'auth.step.progress' => localizations.auth_stepProgress(
        arguments['current'] ?? '',
        arguments['total'] ?? '',
      ),
      'connection.locationUnavailable' =>
        localizations.connection_locationUnavailable(
          arguments['name'] as String? ?? '',
        ),
      'connection.unavailable' => localizations.connection_unavailable(
        arguments['protocol'] ?? '',
      ),
      'connection.handshakeAgo' => localizations.connection_handshakeAgo(
        arguments['duration'] ?? '',
      ),
      'migration.retryDelay' => localizations.migration_retryDelay(
        arguments['seconds'] ?? '',
      ),
      'devices.used' => localizations.devices_used(
        arguments['count'] ?? '',
        arguments['limit'] ?? '',
      ),
      'devices.added' => localizations.devices_added(arguments['date'] ?? ''),
      'settings.licensesLegalese' => localizations.settings_licensesLegalese(
        (arguments['url'] ?? '').toString(),
      ),
      'dialog.removeOther' => localizations.dialog_removeOther(
        arguments['name'] ?? '',
      ),
      'notice.diagnosticCode' => localizations.notice_diagnosticCode(
        arguments['code'] ?? '',
      ),
      'notice.controller.title' => localizations.notice_controller_title(
        (arguments['code'] ?? '').toString(),
      ),
      'notice.controller.message' => localizations.notice_controller_message(
        (arguments['code'] ?? '').toString(),
        (arguments['target'] ?? '').toString(),
      ),
      'notice.native.title' => _nativeTitle(
        localizations,
        (arguments['code'] ?? '').toString(),
        (arguments['protocol'] ?? 'VPN').toString(),
      ),
      'notice.native.message' => _nativeMessage(
        localizations,
        (arguments['code'] ?? '').toString(),
        (arguments['protocol'] ?? 'VPN').toString(),
      ),
      'notice.api.title' => localizations.notice_api_title(
        (arguments['code'] ?? '').toString(),
      ),
      'notice.api.message' => localizations.notice_api_message(
        (arguments['code'] ?? '').toString(),
      ),
      'notice.retryAfter' => _retryAfter(
        localizations,
        _wholeNumber(arguments['seconds']),
      ),
      _ => _plainCopy(localizations, key),
    };
    // These messages contain platform names. Keep interpolated values such
    // as a location, diagnostic reference, or price exactly as supplied.
    if (!PlatformFeatures.isIos || text == key) return text;
    if (key == 'status.otherVpnDetail') {
      return PlatformFeatures.brandText(
        localizations.status_vpnRevokedDetail,
        localeName: localizations.localeName,
      );
    }
    if ((key == 'notice.native.message' ||
            key == 'notice.controller.message') &&
        arguments['code'] == 'vpn_permission_other_vpn') {
      return PlatformFeatures.brandText(
        localizations.notice_permissionDenied_message,
        localeName: localizations.localeName,
      );
    }
    if (key == 'notice.native.message' &&
        const {
          'openvpn_key_generation_failed',
          'openvpn_service_start_failed',
          'openvpn_start_failed',
        }.contains(arguments['code'])) {
      return localizations.notice_openvpnStart_message;
    }
    if (arguments.isEmpty ||
        key == 'notice.native.title' ||
        key == 'notice.native.message' ||
        key == 'diagnostics.checkName' ||
        (key == 'notice.controller.message' &&
            const {
              'vpn_permission_denied',
              'flutter_disconnect_timeout',
              'stealth_update_required',
            }.contains(arguments['code']))) {
      return PlatformFeatures.brandText(
        text,
        localeName: localizations.localeName,
      );
    }
    return text;
  }

  /// Plural messages need an integer; stored notices may carry another type.
  static int _wholeNumber(Object? value) => switch (value) {
    final int number => number,
    final num number when number.isFinite => number.round(),
    final String text => int.tryParse(text.trim()) ?? 0,
    _ => 0,
  };

  /// Server delays reach 24 hours: beyond 120 seconds they read in minutes,
  /// beyond 120 minutes in hours, rounded up so that the message never invites
  /// a retry before the server allows it.
  static String _retryAfter(AppLocalizations localizations, int seconds) {
    if (seconds <= 120) return localizations.notice_retryAfter(seconds);
    if (seconds <= 7200) {
      return localizations.notice_retryAfterMinutes((seconds + 59) ~/ 60);
    }
    return localizations.notice_retryAfterHours((seconds + 3599) ~/ 3600);
  }

  static String _nativeTitle(
    AppLocalizations localizations,
    String code,
    String protocol,
  ) => switch (code) {
    'permission_request_in_progress' =>
      localizations.notice_permissionRequestInProgress_title,
    'vpn_permission_request_interrupted' =>
      localizations.notice_permissionRequestInterrupted_title,
    'openvpn_connection_proof_missing' =>
      localizations.notice_openvpnProofMissing_title,
    'tun_network_mismatch' ||
    'invalid_tunnel_network' => localizations.network_rejectedTitle,
    'openvpn_network_metadata_invalid' => localizations.network_unreadableTitle,
    _ => localizations.notice_native_title(code, protocol),
  };

  static String _nativeMessage(
    AppLocalizations localizations,
    String code,
    String protocol,
  ) => switch (code) {
    'permission_request_in_progress' =>
      localizations.notice_permissionRequestInProgress_message,
    'vpn_permission_request_interrupted' =>
      localizations.notice_permissionRequestInterrupted_message,
    'openvpn_connection_proof_missing' =>
      localizations.notice_openvpnProofMissing_message,
    'tun_network_mismatch' ||
    'invalid_tunnel_network' => localizations.network_rejectedMessage,
    'openvpn_network_metadata_invalid' =>
      localizations.network_unreadableMessage,
    _ => localizations.notice_native_message(code, protocol),
  };
}
